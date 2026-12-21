import 'dart:math' as math;
import 'dart:typed_data';

import 'config.dart';
import 'windowing.dart';

/// Tek bir sembol aralığının Goertzel frekans bankası çözümleme sonucu.
class SymbolDetectionResult {
  /// Seçilen taşıyıcının Gray-kodlu indeks değeri (0..M-1).
  final int symbolIndex;

  /// En güçlü taşıyıcının enerji değeri.
  final double peakEnergy;

  /// Referans gürültü frekanslarının ortalama enerjisi.
  final double noiseEnergy;

  /// En güçlü taşıyıcı / gürültü referansı oranı (doğrusal).
  final double snrRatio;

  /// En güçlü taşıyıcı / ikinci en güçlü taşıyıcı oranı.
  final double contrastRatio;

  /// Göreli eşik güvenilirlik koşulunu sağlıyor mu?
  final bool isConfident;

  const SymbolDetectionResult({
    required this.symbolIndex,
    required this.peakEnergy,
    required this.noiseEnergy,
    required this.snrRatio,
    required this.contrastRatio,
    required this.isConfident,
  });
}

/// Çoklu frekans (2-FSK, 4-FSK, 8-FSK) Goertzel enerji algılayıcı bankası.
class GoertzelBank {
  final int sampleRate;
  final List<double> carrierFrequenciesHz;
  final List<double> noiseReferenceFrequenciesHz;
  final int windowLength;

  late final Float64List _carrierCoeffs;
  late final Float64List _noiseCoeffs;
  late final Float64List _analysisWindow;

  GoertzelBank({
    this.sampleRate = AcousticConfig.sampleRate,
    required this.carrierFrequenciesHz,
    required this.noiseReferenceFrequenciesHz,
    this.windowLength = AcousticConfig.symbolActiveSamples,
  }) {
    _carrierCoeffs = Float64List(carrierFrequenciesHz.length);
    for (int i = 0; i < carrierFrequenciesHz.length; i++) {
      _carrierCoeffs[i] =
          2.0 * math.cos(2.0 * math.pi * carrierFrequenciesHz[i] / sampleRate);
    }

    _noiseCoeffs = Float64List(noiseReferenceFrequenciesHz.length);
    for (int i = 0; i < noiseReferenceFrequenciesHz.length; i++) {
      _noiseCoeffs[i] = 2.0 *
          math.cos(2.0 * math.pi * noiseReferenceFrequenciesHz[i] / sampleRate);
    }

    // Spektral sızıntıyı bastırmak için Hann penceresi.
    _analysisWindow = Windowing.hannWindow(windowLength);
  }

  /// Dayanıklı BFSK başlık (Sync + Hamming uzunluk) algılayıcısı.
  factory GoertzelBank.headerBfsk({
    int sampleRate = AcousticConfig.sampleRate,
    int windowLength = AcousticConfig.symbolActiveSamples,
  }) {
    return GoertzelBank(
      sampleRate: sampleRate,
      carrierFrequenciesHz: const [
        AcousticConfig.headerFreqBit0,
        AcousticConfig.headerFreqBit1,
      ],
      noiseReferenceFrequenciesHz: const [
        AcousticConfig.headerFreqNoiseRef,
      ],
      windowLength: windowLength,
    );
  }

  /// Seçili MFSK modülasyon şeması için algılayıcı bankası.
  factory GoertzelBank.forModulation(
    ModulationScheme scheme, {
    int sampleRate = AcousticConfig.sampleRate,
    int windowLength = AcousticConfig.symbolActiveSamples,
  }) {
    return GoertzelBank(
      sampleRate: sampleRate,
      carrierFrequenciesHz: scheme.carrierFrequenciesHz,
      noiseReferenceFrequenciesHz: scheme.noiseReferenceFrequenciesHz,
      windowLength: windowLength,
    );
  }

  /// [samples] dizisindeki [offset] konumundan başlayarak [windowLength] örnek
  /// üzerinde tek bir Goertzel frekans gücünü hesaplar.
  double computePower(List<double> samples, int offset, double coeff) {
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

  /// Bir sembol penceresindeki tüm taşıyıcı ve gürültü enerjilerini karşılaştırır.
  SymbolDetectionResult detectSymbol(List<double> samples, int offset) {
    var bestIdx = 0;
    var bestEnergy = -1.0;
    var secondEnergy = 0.0;

    for (int i = 0; i < _carrierCoeffs.length; i++) {
      final power = computePower(samples, offset, _carrierCoeffs[i]);
      if (power > bestEnergy) {
        secondEnergy = bestEnergy < 0.0 ? 0.0 : bestEnergy;
        bestEnergy = power;
        bestIdx = i;
      } else if (power > secondEnergy) {
        secondEnergy = power;
      }
    }

    var noiseSum = 0.0;
    for (int i = 0; i < _noiseCoeffs.length; i++) {
      noiseSum += computePower(samples, offset, _noiseCoeffs[i]);
    }
    final noiseAvg =
        _noiseCoeffs.isEmpty ? 1e-12 : noiseSum / _noiseCoeffs.length;

    final safeNoise = noiseAvg < 1e-12 ? 1e-12 : noiseAvg;
    final safeSecond = secondEnergy < 1e-12 ? 1e-12 : secondEnergy;

    final snrRatio = bestEnergy / safeNoise;
    final contrastRatio = bestEnergy / safeSecond;

    final isConfident = snrRatio >= AcousticConfig.minNoiseFloorRatio &&
        contrastRatio >= AcousticConfig.minToneContrastRatio;

    return SymbolDetectionResult(
      symbolIndex: bestIdx,
      peakEnergy: bestEnergy,
      noiseEnergy: noiseAvg,
      snrRatio: snrRatio,
      contrastRatio: contrastRatio,
      isConfident: isConfident,
    );
  }
}
