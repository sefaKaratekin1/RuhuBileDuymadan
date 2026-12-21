import 'dart:math' as math;
import 'dart:typed_data';

import 'dsp_config.dart';
import 'windowing.dart';

/// Tek bir bit aralığının Goertzel analiz sonucu.
class BitDetectionResult {
  final int bit;
  final double e0;
  final double e1;
  final double eNoise;
  final double snrRatio;
  final bool isConfident;

  const BitDetectionResult({
    required this.bit,
    required this.e0,
    required this.e1,
    required this.eNoise,
    required this.snrRatio,
    required this.isConfident,
  });
}

/// Goertzel algoritması kullanarak 18000 Hz ('0'), 19500 Hz ('1') ve
/// 18750 Hz (gürültü referansı) enerjilerini göreli eşikle karşılaştırır.
class GoertzelDetector {
  final int sampleRate;
  final double freqBit0;
  final double freqBit1;
  final double freqNoiseRef;
  final int windowLength;

  late final double _coeff0;
  late final double _coeff1;
  late final double _coeffNoise;
  late final Float64List _analysisWindow;

  GoertzelDetector({
    this.sampleRate = DspConfig.sampleRate,
    this.freqBit0 = DspConfig.freqBit0,
    this.freqBit1 = DspConfig.freqBit1,
    this.freqNoiseRef = DspConfig.freqNoiseRef,
    this.windowLength = DspConfig.bitActiveSamples,
  }) {
    _coeff0 = 2.0 * math.cos(2.0 * math.pi * freqBit0 / sampleRate);
    _coeff1 = 2.0 * math.cos(2.0 * math.pi * freqBit1 / sampleRate);
    _coeffNoise = 2.0 * math.cos(2.0 * math.pi * freqNoiseRef / sampleRate);
    // Spektral sızıntıyı bastırıp 18750 Hz referansının temiz kalmasını sağlar.
    _analysisWindow = Windowing.hannWindow(windowLength);
  }

  /// [samples] dizisindeki [offset] konumundan başlayarak [windowLength] örnek
  /// üzerinde tek bir Goertzel frekans gücünü hesaplar.
  double computePower(
    List<double> samples,
    int offset,
    double coeff,
  ) {
    var s1 = 0.0;
    var s2 = 0.0;
    for (int i = 0; i < windowLength; i++) {
      final windowed = samples[offset + i] * _analysisWindow[i];
      final s0 = windowed + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    final rawPower = s1 * s1 + s2 * s2 - coeff * s1 * s2;
    return rawPower < 0.0 ? 0.0 : rawPower / (windowLength * windowLength);
  }

  /// Bir bitin aktif penceresini çözümleyip göreli eşik sonucunu döndürür.
  BitDetectionResult detectBit(List<double> samples, int offset) {
    final e0 = computePower(samples, offset, _coeff0);
    final e1 = computePower(samples, offset, _coeff1);
    final eNoise = computePower(samples, offset, _coeffNoise);

    final bit = e1 > e0 ? 1 : 0;
    final winner = bit == 1 ? e1 : e0;
    final loser = bit == 1 ? e0 : e1;

    final safeNoise = eNoise < 1e-12 ? 1e-12 : eNoise;
    final safeLoser = loser < 1e-12 ? 1e-12 : loser;

    final snrRatio = winner / safeNoise;
    final contrastRatio = winner / safeLoser;

    final isConfident = snrRatio >= DspConfig.minNoiseFloorRatio &&
        contrastRatio >= DspConfig.minToneContrastRatio;

    return BitDetectionResult(
      bit: bit,
      e0: e0,
      e1: e1,
      eNoise: eNoise,
      snrRatio: snrRatio,
      isConfident: isConfident,
    );
  }
}
