import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruhu_bile_duymadan/acoustic_core/acoustic_core.dart';
import 'package:ruhu_bile_duymadan/protocol/arq_session.dart';
import 'package:ruhu_bile_duymadan/protocol/crc32.dart';
import 'package:ruhu_bile_duymadan/protocol/meta_payload.dart';
import 'package:ruhu_bile_duymadan/protocol/packet.dart';

void main() {
  group('CRC-32', () {
    test('IEEE 802.3 standart test vektörünü doğrular', () {
      final input = Uint8List.fromList(utf8.encode('123456789'));
      expect(Crc32.compute(input), equals(0xCBF43926));
    });

    test('Tek bit değişimini tespit eder', () {
      final original = Uint8List.fromList(utf8.encode('RuhuBileDuymadan'));
      final corrupted = Uint8List.fromList(original)..[5] ^= 0x01;
      expect(Crc32.compute(original), isNot(equals(Crc32.compute(corrupted))));
    });
  });

  group('AcousticCore FFT & BitPacker', () {
    test('Radix-2 FFT hedef ultrasonik frekans tepelerini doğru bulur', () {
      const fftSize = 2048;
      const fs = AcousticConfig.sampleRate;
      const binHz = fs / fftSize;

      for (final targetHz in [18000.0, 18500.0, 19000.0, 19500.0]) {
        final signal = Float64List.fromList(
          List<double>.generate(
            fftSize,
            (i) => 0.7 * math.sin(2.0 * math.pi * targetHz * i / fs),
          ),
        );
        final snap = Fft.analyzeBand(
          signal,
          fftSize: fftSize,
          sampleRate: fs,
        );
        expect((snap.peakFreqHz - targetHz).abs(), lessThanOrEqualTo(binHz));
        expect(snap.ultrasonicActivityDetected, isTrue);
      }
    });

    test('BitPacker + Gray kod + interleaver tam geri dönüş sağlar', () {
      final data = Uint8List.fromList(
        List<int>.generate(29, (i) => (i * 41 + 13) & 0xFF),
      );
      for (final bps in [1, 2, 3]) {
        final intl = BitPacker.interleaveBytes(data, 4);
        final syms = BitPacker.packBytesToSymbols(intl, bps, useGrayCode: true);
        final rxIntl = BitPacker.unpackSymbolsToBytes(
          syms,
          bps,
          intl.length,
          useGrayCode: true,
        );
        final restored = BitPacker.deinterleaveBytes(rxIntl, 4);
        expect(restored, equals(data));
      }
    });
  });

  group('AcousticCore FEC (Hamming & Reed-Solomon)', () {
    test('Hamming(8,4) tüm tek bit hatalarını onarır ve çift biti yakalar', () {
      for (int nibble = 0; nibble < 16; nibble++) {
        final encoded = Hamming84.encodeNibble(nibble);
        for (int b1 = 0; b1 < 8; b1++) {
          final repaired = Hamming84.decodeNibble(encoded ^ (1 << b1));
          expect(repaired.uncorrectable, isFalse);
          expect(repaired.corrected, isTrue);
          expect(repaired.nibble, equals(nibble));

          for (int b2 = b1 + 1; b2 < 8; b2++) {
            final detected =
                Hamming84.decodeNibble(encoded ^ (1 << b1) ^ (1 << b2));
            expect(detected.uncorrectable, isTrue);
          }
        }
      }
    });

    test('Reed-Solomon GF(2^8) 4 bayta kadar tüm bozulmaları onarır', () {
      final data = Uint8List.fromList(utf8.encode('TUBITAK-2204A-AcousticCore'));
      final cw = ReedSolomon.encode(data, parityBytes: 8);

      for (final errCount in [0, 1, 2, 3, 4]) {
        final corrupted = Uint8List.fromList(cw);
        for (int i = 0; i < errCount; i++) {
          corrupted[i * 5 + 1] ^= (0x5A + i * 17) & 0xFF;
        }
        final res = ReedSolomon.decode(corrupted, parityBytes: 8);
        expect(res.uncorrectable, isFalse);
        expect(res.correctedErrors, equals(errCount));
        expect(res.data, equals(data));
      }

      // 5 bozuk bayt (t = 4 sınırının üzeri) kurtarılamaz olarak işaretlenmeli.
      final tooDamaged = Uint8List.fromList(cw);
      for (int i = 0; i < 5; i++) {
        tooDamaged[i * 4] ^= 0xA5;
      }
      final failRes = ReedSolomon.decode(tooDamaged, parityBytes: 8);
      expect(failRes.uncorrectable, isTrue);
    });
  });

  group('PacketCodec & MetaPayload', () {
    test('Tüm paket tiplerinde encode/decode round-trip çalışır', () {
      for (final type in PacketType.values) {
        final payload = Uint8List.fromList([1, 2, 3, 4, 5, type.code]);
        final pkt = AcousticPacket(
          type: type,
          packetNo: 3,
          totalPackets: 10,
          payload: payload,
        );
        final encoded = PacketCodec.encode(pkt);
        final decoded = PacketCodec.decode(encoded);
        expect(decoded.isValid, isTrue);
        expect(decoded.packet!.type, equals(type));
        expect(decoded.packet!.packetNo, equals(3));
        expect(decoded.packet!.totalPackets, equals(10));
        expect(decoded.packet!.payload, equals(payload));
      }
    });

    test('Bozuk CRC-32 paketini reddeder', () {
      final encoded = PacketCodec.encode(
        AcousticPacket(
          type: PacketType.data,
          packetNo: 0,
          totalPackets: 1,
          payload: Uint8List.fromList(utf8.encode('selam')),
        ),
      );
      encoded[PacketCodec.headerSize + 1] ^= 0xFF;
      final decoded = PacketCodec.decode(encoded);
      expect(decoded.isValid, isFalse);
      expect(decoded.error, contains('CRC-32'));
    });

    test('Dosya meta bilgisini ve SHA-256 doğrulamasını korur', () {
      final content = Uint8List.fromList(
        List<int>.generate(250, (i) => (i * 37) & 0xFF),
      );
      final meta = MetaPayload.fromData(
        kind: TransferKind.file,
        fileName: 'test_dosya.bin',
        data: content,
        totalPackets: 11,
      );
      final roundTrip = MetaPayload.decode(meta.encode());
      expect(roundTrip, isNotNull);
      expect(roundTrip!.kind, equals(TransferKind.file));
      expect(roundTrip.fileName, equals('test_dosya.bin'));
      expect(roundTrip.fileSize, equals(250));
      expect(roundTrip.totalPackets, equals(11));
      expect(roundTrip.verifyData(content), isTrue);

      final tampered = Uint8List.fromList(content)..[0] ^= 0x01;
      expect(roundTrip.verifyData(tampered), isFalse);
    });
  });

  group('AcousticCore MFSK Loopback', () {
    test('Bandpass filtre 18000/19500 Hz geçip 1 kHz gürültüyü bastırır', () {
      final filter = BandpassFilter.bfsk();
      expect(filter.magnitudeAtHz(18000.0), greaterThan(0.75));
      expect(filter.magnitudeAtHz(19500.0), greaterThan(0.75));
      expect(filter.magnitudeAtHz(1000.0), lessThan(0.01));
    });

    test('2-FSK, 4-FSK ve 8-FSK gürültülü + yankılı kanalda hatasız çözülür', () {
      final schemes = [
        ModulationScheme.bfsk,
        ModulationScheme.mfsk4,
        ModulationScheme.mfsk8,
      ];

      for (final scheme in schemes) {
        final config = AcousticConfig(
          modulation: scheme,
          fecMode: FecMode.reedSolomon,
        );
        final modulator = AcousticModulator(config: config);
        final events = <DecodedFrameEvent>[];
        final demodulator = AcousticDemodulator(
          config: config,
          onFrameDecoded: events.add,
        );

        final pkt = AcousticPacket(
          type: PacketType.data,
          packetNo: 2,
          totalPackets: 5,
          payload: Uint8List.fromList(utf8.encode('AirGap-${scheme.label}')),
        );
        final pcm = modulator.modulateFrame(PacketCodec.encode(pkt));

        final rng = math.Random(42 + scheme.index);
        const echoDelay = AcousticConfig.sampleRate * 4 ~/ 1000;
        final noisy = Float64List(pcm.length + echoDelay + 4800);
        for (int i = 0; i < noisy.length; i++) {
          final s = i < pcm.length ? pcm[i] / 32768.0 : 0.0;
          final eIdx = i - echoDelay;
          final echo = (eIdx >= 0 && eIdx < pcm.length)
              ? (pcm[eIdx] / 32768.0) * 0.25
              : 0.0;
          final t = i / AcousticConfig.sampleRate;
          final lowFreq = 0.25 * math.sin(2.0 * math.pi * 1000.0 * t) +
              0.15 * math.sin(2.0 * math.pi * 4000.0 * t);
          final white = (rng.nextDouble() * 2.0 - 1.0) * 0.04;
          noisy[i] = (s + echo + lowFreq + white).clamp(-1.0, 1.0);
        }

        demodulator.processSamples(noisy);

        expect(events.length, equals(1), reason: scheme.label);
        expect(events.first.result.isValid, isTrue, reason: scheme.label);
        expect(
          utf8.decode(events.first.result.packet!.payload),
          equals('AirGap-${scheme.label}'),
        );
      }
    });

    test('Kanal bozulmasında Reed-Solomon 2 sembollük hatayı onarır', () {
      const config = AcousticConfig(
        modulation: ModulationScheme.mfsk4,
        fecMode: FecMode.reedSolomon,
        rsParityBytes: 8,
      );
      final modulator = AcousticModulator(config: config);
      final events = <DecodedFrameEvent>[];
      final demodulator = AcousticDemodulator(
        config: config,
        onFrameDecoded: events.add,
      );

      final pkt = AcousticPacket(
        type: PacketType.data,
        packetNo: 1,
        totalPackets: 3,
        payload: Uint8List.fromList(utf8.encode('RS-OnarimTest')),
      );
      final pcm = modulator.modulateFrame(PacketCodec.encode(pkt));

      // Header: 40 ms sessizlik + 80 ms chirp + 20 ms guard + 24*40 ms header
      const payloadSampleStart = AcousticConfig.leadSilenceSamples +
          AcousticConfig.chirpSamples +
          AcousticConfig.chirpGuardSamples +
          24 * AcousticConfig.symbolTotalSamples;

      // 2 farklı veri sembolünü deterministik olarak komşu yanlış taşıyıcıyla değiştir.
      final damaged = Int16List.fromList(pcm);
      final bank = GoertzelBank.forModulation(ModulationScheme.mfsk4);
      final carriers = ModulationScheme.mfsk4.carrierFrequenciesHz;
      final sampleDoubles = pcm.map((v) => v / 32768.0).toList(growable: false);
      final win = Windowing.tukeyWindow(
        AcousticConfig.symbolActiveSamples,
        alpha: AcousticConfig.toneTukeyAlpha,
      );
      for (final sIdx in [0, 8]) {
        final start =
            payloadSampleStart + sIdx * AcousticConfig.symbolTotalSamples;
        final origSym = bank.detectSymbol(sampleDoubles, start).symbolIndex;
        final wrongFreq = carriers[(origSym + 1) % carriers.length];
        for (int i = 0; i < AcousticConfig.symbolActiveSamples; i++) {
          final v = math.sin(
                2.0 * math.pi * wrongFreq * i / AcousticConfig.sampleRate,
              ) *
              win[i] *
              AcousticConfig.txAmplitude;
          damaged[start + i] = (v * 32767.0).round().clamp(-32767, 32767);
        }
      }

      demodulator.processSamples(
        damaged.map((v) => v / 32768.0).toList(growable: false),
      );

      expect(events.length, equals(1));
      expect(events.first.result.isValid, isTrue);
      expect(events.first.fecCorrectedErrors, equals(2));
      expect(
        utf8.decode(events.first.result.packet!.payload),
        equals('RS-OnarimTest'),
      );
    });

    test('AcousticBenchmark geçerli CSV üretir', () {
      final results = AcousticBenchmark.runSuite(
        modulations: const [ModulationScheme.mfsk4],
        fecModes: const [FecMode.reedSolomon],
        snrDbLevels: const [0.0],
        trials: 2,
        payloadBytes: 12,
      );
      expect(results.length, equals(1));
      final csv = AcousticBenchmark.toCsv(results);
      expect(csv, contains('Modulasyon,FEC,SNR_dB'));
      expect(csv, contains('4-FSK,RS,0'));
    });
  });

  group('ArqSession E2E', () {
    test('Ping/Pong eşleşmesi ve kayıp DATA paketi NACK ile kurtarılır',
        () async {
      late ArqSession sender;
      late ArqSession receiver;

      var dropPacketOnce = true;
      CompletedTransferEvent? receivedTransfer;
      String? senderPeer;
      String? receiverPeer;

      sender = ArqSession(
        deviceName: 'Cihaz-A',
        turnAroundDelay: Duration.zero,
        pingTimeout: const Duration(seconds: 2),
        arqWaitTimeout: const Duration(seconds: 2),
        rxInactivityTimeout: const Duration(seconds: 2),
        chunkSize: 16,
        transmitFrame: (frame) async {
          final decoded = PacketCodec.decode(frame);
          if (decoded.isValid &&
              decoded.packet!.type == PacketType.data &&
              decoded.packet!.packetNo == 1 &&
              dropPacketOnce) {
            dropPacketOnce = false;
            return;
          }
          await receiver.handleDecodeResult(decoded);
        },
        onConnectionChanged: (state, peer) {
          if (state == PeerConnectionState.connected) senderPeer = peer;
        },
        onProgress: (_) {},
        onTransferCompleted: (_) {},
        onLog: (_) {},
      );

      receiver = ArqSession(
        deviceName: 'Cihaz-B',
        turnAroundDelay: Duration.zero,
        pingTimeout: const Duration(seconds: 2),
        arqWaitTimeout: const Duration(seconds: 2),
        rxInactivityTimeout: const Duration(seconds: 2),
        chunkSize: 16,
        transmitFrame: (frame) async {
          final decoded = PacketCodec.decode(frame);
          await sender.handleDecodeResult(decoded);
        },
        onConnectionChanged: (state, peer) {
          if (state == PeerConnectionState.connected) receiverPeer = peer;
        },
        onProgress: (_) {},
        onTransferCompleted: (evt) {
          receivedTransfer = evt;
        },
        onLog: (_) {},
      );

      final foundPeer = await sender.sendPing();
      expect(foundPeer, equals('Cihaz-B'));
      expect(senderPeer, equals('Cihaz-B'));
      expect(receiverPeer, equals('Cihaz-A'));

      final fileBytes = Uint8List.fromList(
        List<int>.generate(60, (i) => (i * 13 + 7) & 0xFF),
      );
      final ok = await sender.sendFile(fileName: 'deneme.bin', bytes: fileBytes);

      expect(ok, isTrue);
      expect(dropPacketOnce, isFalse);
      expect(receivedTransfer, isNotNull);
      expect(receivedTransfer!.checksumVerified, isTrue);
      expect(receivedTransfer!.name, equals('deneme.bin'));
      expect(receivedTransfer!.data, equals(fileBytes));

      sender.dispose();
      receiver.dispose();
    });
  });
}
