import 'dart:math' as math;
import 'dart:typed_data';

import 'bit_packer.dart';
import 'config.dart';
import 'fec/fec_codec.dart';
import 'fec/hamming.dart';
import 'windowing.dart';

/// Hibrit modülasyonlu AcousticCore verici motoru:
/// `[Sessizlik] + [Chirp 17-20.5 kHz] + [Guard] + [BFSK Sync 0xAB] +`
/// `[BFSK Hamming(8,4) Uzunluk (2B)] + [MFSK Gray-Kodlu Interleaved FEC Veri] + [Sessizlik]`
class AcousticModulator {
  final AcousticConfig config;
  final double amplitude;

  late final Float64List _chirp;
  late final List<Float64List> _headerTones;
  late final List<Float64List> _payloadTones;

  AcousticModulator({
    this.config = const AcousticConfig(),
    this.amplitude = AcousticConfig.txAmplitude,
  }) {
    _chirp = _buildChirp(
      startHz: AcousticConfig.chirpStartHz,
      endHz: AcousticConfig.chirpEndHz,
      length: AcousticConfig.chirpSamples,
    );
    _headerTones = [
      _buildTone(AcousticConfig.headerFreqBit0, AcousticConfig.symbolActiveSamples),
      _buildTone(AcousticConfig.headerFreqBit1, AcousticConfig.symbolActiveSamples),
    ];
    _payloadTones = config.modulation.carrierFrequenciesHz
        .map((freq) => _buildTone(freq, AcousticConfig.symbolActiveSamples))
        .toList(growable: false);
  }

  Float64List _buildTone(double freqHz, int length) {
    final win = Windowing.tukeyWindow(length, alpha: AcousticConfig.toneTukeyAlpha);
    final out = Float64List(length);
    const twoPiOverFs = 2.0 * math.pi / AcousticConfig.sampleRate;
    for (int i = 0; i < length; i++) {
      out[i] = math.sin(twoPiOverFs * freqHz * i) * win[i] * amplitude;
    }
    return out;
  }

  Float64List _buildChirp({
    required double startHz,
    required double endHz,
    required int length,
  }) {
    final win = Windowing.tukeyWindow(length, alpha: AcousticConfig.chirpTukeyAlpha);
    final out = Float64List(length);
    final duration = length / AcousticConfig.sampleRate;
    final k = (endHz - startHz) / duration;
    for (int i = 0; i < length; i++) {
      final t = i / AcousticConfig.sampleRate;
      final phase = 2.0 * math.pi * (startHz * t + 0.5 * k * t * t);
      out[i] = math.sin(phase) * win[i] * amplitude;
    }
    return out;
  }

  /// Protokol çerçevesini [config] ayarlarına göre FEC kodlayıp interleaved
  /// MFSK sembollerine ve 48 kHz 16-bit PCM dalga formuna dönüştürür.
  Int16List modulateFrame(Uint8List frameBytes) {
    final fecBytes = FecCodec.encode(
      frameBytes,
      config.fecMode,
      rsParityBytes: config.rsParityBytes,
    );
    final wireBytes = BitPacker.interleaveBytes(fecBytes, config.interleaveDepth);
    if (wireBytes.length > 255) {
      throw ArgumentError.value(
        wireBytes.length,
        'wireBytes.length',
        'FEC kodlu çerçeve boyutu en fazla 255 bayt olabilir.',
      );
    }

    final protectedLen = Hamming84.encodeSingleByte(wireBytes.length);
    final payloadSymbols = BitPacker.packBytesToSymbols(
      wireBytes,
      config.modulation.bitsPerSymbol,
      useGrayCode: true,
    );

    const headerSymbolCount = 8 + 16; // 1B Sync + 2B Hamming uzunluk (BFSK)
    final totalSymbols = headerSymbolCount + payloadSymbols.length;

    final totalSamples = AcousticConfig.leadSilenceSamples +
        AcousticConfig.chirpSamples +
        AcousticConfig.chirpGuardSamples +
        totalSymbols * AcousticConfig.symbolTotalSamples +
        AcousticConfig.tailSilenceSamples;

    final pcm = Int16List(totalSamples);
    var cursor = AcousticConfig.leadSilenceSamples;

    // 1. Senkronizasyon Chirp (17000 Hz -> 20500 Hz)
    for (int i = 0; i < _chirp.length; i++) {
      pcm[cursor++] = (_chirp[i] * 32767.0).round().clamp(-32767, 32767);
    }
    cursor += AcousticConfig.chirpGuardSamples;

    // 2. Sync baytı (10101011) — dayanıklı BFSK
    for (final bit in AcousticConfig.syncBits) {
      cursor = _writeTone(pcm, cursor, _headerTones[bit]);
    }

    // 3. Hamming(8,4) korumalı tel uzunluğu (2 bayt = 16 bit) — dayanıklı BFSK
    for (final b in protectedLen) {
      for (int bitPos = 7; bitPos >= 0; bitPos--) {
        cursor = _writeTone(pcm, cursor, _headerTones[(b >> bitPos) & 1]);
      }
    }

    // 4. Gray-kodlu MFSK veri sembolleri (FEC + Interleaved)
    for (final sym in payloadSymbols) {
      cursor = _writeTone(pcm, cursor, _payloadTones[sym]);
    }

    return pcm;
  }

  int _writeTone(Int16List pcm, int cursor, Float64List tone) {
    for (int i = 0; i < tone.length; i++) {
      pcm[cursor++] = (tone[i] * 32767.0).round().clamp(-32767, 32767);
    }
    return cursor + AcousticConfig.symbolGuardSamples;
  }

  /// [Int16List] dizisini little-endian PCM16 bayt dizisine dönüştürür.
  static Uint8List int16ToPcmBytes(Int16List samples) {
    final bytes = Uint8List(samples.length * 2);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < samples.length; i++) {
      bd.setInt16(i * 2, samples[i], Endian.little);
    }
    return bytes;
  }

  /// Little-endian PCM16 bayt dizisini [-1.0, 1.0] aralığında double dizisine çevirir.
  static Float64List pcmBytesToDoubles(Uint8List pcmBytes) {
    final count = pcmBytes.length ~/ 2;
    final out = Float64List(count);
    final bd = ByteData.sublistView(pcmBytes);
    for (int i = 0; i < count; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
}
