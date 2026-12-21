import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruhu_bile_duymadan/dsp/bandpass_filter.dart';
import 'package:ruhu_bile_duymadan/dsp/demodulator.dart';
import 'package:ruhu_bile_duymadan/dsp/dsp_config.dart';
import 'package:ruhu_bile_duymadan/dsp/modulator.dart';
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

  group('PacketCodec', () {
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

    test('NACK eksik paket listesini doğru taşır', () {
      final missing = [0, 4, 17, 255];
      final encoded = PacketCodec.encodeNackPayload(missing);
      expect(PacketCodec.decodeNackPayload(encoded), equals(missing));
    });
  });

  group('MetaPayload', () {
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

  group('DSP Loopback', () {
    test('Bandpass filtre 18000/19500 Hz geçip 1 kHz gürültüyü bastırır', () {
      final filter = BandpassFilter.bfsk();
      expect(filter.magnitudeAtHz(18000.0), greaterThan(0.75));
      expect(filter.magnitudeAtHz(19500.0), greaterThan(0.75));
      expect(filter.magnitudeAtHz(1000.0), lessThan(0.01));
    });

    test('Gürültülü ve yankılı akustik kanaldan çerçeve hatasız çözülür', () {
      final modulator = UltrasonicModulator();
      final decodedEvents = <DecodedFrameEvent>[];
      final demodulator = UltrasonicDemodulator(
        onFrameDecoded: decodedEvents.add,
      );

      final originalPacket = AcousticPacket(
        type: PacketType.data,
        packetNo: 2,
        totalPackets: 5,
        payload: Uint8List.fromList(utf8.encode('Merhaba18k')),
      );
      final rawFrame = PacketCodec.encode(originalPacket);
      final pcm = modulator.modulateFrame(rawFrame);

      // Gerçekçi ortam: düşük frekanslı konuşma/gürültü + beyaz gürültü + hafif yankı.
      final rng = math.Random(42);
      final echoDelay = DspConfig.sampleRate * 4 ~/ 1000; // 4 ms
      final noisy = Float64List(pcm.length + echoDelay + 4800);
      for (int i = 0; i < noisy.length; i++) {
        final s = i < pcm.length ? pcm[i] / 32768.0 : 0.0;
        final echoIdx = i - echoDelay;
        final echo = (echoIdx >= 0 && echoIdx < pcm.length)
            ? (pcm[echoIdx] / 32768.0) * 0.25
            : 0.0;
        final t = i / DspConfig.sampleRate;
        final lowFreqNoise =
            0.25 * math.sin(2.0 * math.pi * 1000.0 * t) +
            0.15 * math.sin(2.0 * math.pi * 4000.0 * t);
        final whiteNoise = (rng.nextDouble() * 2.0 - 1.0) * 0.04;
        noisy[i] = (s + echo + lowFreqNoise + whiteNoise).clamp(-1.0, 1.0);
      }

      demodulator.processSamples(noisy);

      expect(decodedEvents.length, equals(1));
      expect(decodedEvents.first.result.isValid, isTrue);
      final rx = decodedEvents.first.result.packet!;
      expect(rx.type, equals(PacketType.data));
      expect(rx.packetNo, equals(2));
      expect(rx.totalPackets, equals(5));
      expect(utf8.decode(rx.payload), equals('Merhaba18k'));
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
            // 1 numaralı paketi bilerek düşür -> alıcı NACK göndermeli.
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

      // 1. Ping / Pong keşfi.
      final foundPeer = await sender.sendPing();
      expect(foundPeer, equals('Cihaz-B'));
      expect(senderPeer, equals('Cihaz-B'));
      expect(receiverPeer, equals('Cihaz-A'));

      // 2. Dosya aktarımı (1. paket kaybolacak, NACK ile tekrar alınacak).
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
