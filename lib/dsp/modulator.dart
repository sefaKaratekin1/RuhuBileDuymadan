import 'dart:math' as math;
import 'dart:typed_data';

import 'dsp_config.dart';
import 'windowing.dart';

/// Protokol çerçevelerini 48 kHz yüksek frekanslı BFSK + Chirp ses sinyaline
/// dönüştüren modülatör.
class UltrasonicModulator {
  late final Float64List _tone0;
  late final Float64List _tone1;
  late final Float64List _chirp;

  final double amplitude;

  UltrasonicModulator({this.amplitude = DspConfig.txAmplitude}) {
    _tone0 = _buildTone(DspConfig.freqBit0, DspConfig.bitActiveSamples);
    _tone1 = _buildTone(DspConfig.freqBit1, DspConfig.bitActiveSamples);
    _chirp = _buildChirp(
      startHz: DspConfig.chirpStartHz,
      endHz: DspConfig.chirpEndHz,
      length: DspConfig.chirpSamples,
    );
  }

  Float64List _buildTone(double freqHz, int length) {
    final win = Windowing.tukeyWindow(length, alpha: DspConfig.toneTukeyAlpha);
    final out = Float64List(length);
    const twoPiOverFs = 2.0 * math.pi / DspConfig.sampleRate;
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
    final win = Windowing.tukeyWindow(length, alpha: DspConfig.chirpTukeyAlpha);
    final out = Float64List(length);
    final duration = length / DspConfig.sampleRate;
    final k = (endHz - startHz) / duration;
    for (int i = 0; i < length; i++) {
      final t = i / DspConfig.sampleRate;
      final phase = 2.0 * math.pi * (startHz * t + 0.5 * k * t * t);
      out[i] = math.sin(phase) * win[i] * amplitude;
    }
    return out;
  }

  /// Verilen bayt dizisini (Header + Tip + Meta/Data + CRC-32) senkronizasyon
  /// chirp'i ve `10101011` sync baytı ekleyerek 16-bit PCM dizisine çevirir.
  Int16List modulateFrame(Uint8List frameBytes) {
    final totalBits = 8 + frameBytes.length * 8; // 8 sync biti + çerçeve
    final totalSamples = DspConfig.leadSilenceSamples +
        DspConfig.chirpSamples +
        DspConfig.chirpGuardSamples +
        totalBits * DspConfig.bitTotalSamples +
        DspConfig.tailSilenceSamples;

    final pcm = Int16List(totalSamples);
    var cursor = DspConfig.leadSilenceSamples;

    // 1. Senkronizasyon Chirp (17000 Hz -> 20500 Hz)
    for (int i = 0; i < _chirp.length; i++) {
      pcm[cursor++] = (_chirp[i] * 32767.0).round().clamp(-32767, 32767);
    }
    cursor += DspConfig.chirpGuardSamples;

    // 2. Sync bit dizisi (10101011)
    for (final bit in DspConfig.syncBits) {
      cursor = _writeBit(pcm, cursor, bit);
    }

    // 3. Çerçeve baytları (MSB-first)
    for (final byte in frameBytes) {
      for (int bitPos = 7; bitPos >= 0; bitPos--) {
        final bit = (byte >> bitPos) & 1;
        cursor = _writeBit(pcm, cursor, bit);
      }
    }

    return pcm;
  }

  int _writeBit(Int16List pcm, int cursor, int bit) {
    final tone = bit == 1 ? _tone1 : _tone0;
    for (int i = 0; i < tone.length; i++) {
      pcm[cursor++] = (tone[i] * 32767.0).round().clamp(-32767, 32767);
    }
    // 10 ms guard interval (sessizlik / oda yankısı için)
    return cursor + DspConfig.bitGuardSamples;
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

  /// Little-endian PCM16 bayt dizisini [-1.0, 1.0] aralığında double listesine
  /// dönüştürür.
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
