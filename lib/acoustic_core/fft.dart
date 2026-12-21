import 'dart:math' as math;
import 'dart:typed_data';

import 'config.dart';
import 'windowing.dart';

/// Belirli bir frekans aralığındaki (örn. 16–22 kHz) anlık FFT spektrum özeti.
class SpectrumSnapshot {
  final double minFreqHz;
  final double maxFreqHz;

  /// Her bin için normalize genlik [0.0, 1.0] (arayüz çizimi için).
  final List<double> normalizedMagnitudes;

  /// Her bin için ham dBFS değeri.
  final List<double> magnitudesDb;

  /// Aralıktaki en yüksek enerjili frekans (Hz) ve gücü (dB).
  final double peakFreqHz;
  final double peakDb;

  /// Medyan tabanlı gürültü tabanı (dB) ve kestirilen SNR (dB).
  final double noiseFloorDb;
  final double estimatedSnrDb;

  /// Akustik taşıyıcı bandında (17.8–19.7 kHz) şüpheli sızıntı/sinyal tespit edildi mi?
  final bool ultrasonicActivityDetected;

  const SpectrumSnapshot({
    required this.minFreqHz,
    required this.maxFreqHz,
    required this.normalizedMagnitudes,
    required this.magnitudesDb,
    required this.peakFreqHz,
    required this.peakDb,
    required this.noiseFloorDb,
    required this.estimatedSnrDb,
    required this.ultrasonicActivityDetected,
  });
}

/// Sıfırdan yazılmış iteratif Radix-2 Cooley-Tukey Hızlı Fourier Dönüşümü (FFT).
///
/// Hiçbir harici DSP kütüphanesi kullanmadan yalnızca temel trigonometri ile
/// zaman alanı örneklerini frekans alanına dönüştürür.
class Fft {
  const Fft._();

  /// [real] ve [imag] dizileri üzerinde yerinde (in-place) ileri FFT uygular.
  ///
  /// Dizi uzunluğu 2'nin kuvveti olmalıdır.
  static void forward(Float64List real, Float64List imag) {
    final n = real.length;
    if (n != imag.length || n <= 1 || (n & (n - 1)) != 0) {
      throw ArgumentError('FFT boyutu 2\'nin pozitif kuvveti olmalıdır.');
    }

    // 1. Bit-reversal permütasyonu
    var j = 0;
    for (int i = 1; i < n; i++) {
      var bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final tr = real[i];
        real[i] = real[j];
        real[j] = tr;

        final ti = imag[i];
        imag[i] = imag[j];
        imag[j] = ti;
      }
    }

    // 2. Kelebek (butterfly) aşamaları
    for (int size = 2; size <= n; size <<= 1) {
      final halfSize = size >> 1;
      final angleStep = -2.0 * math.pi / size;
      final wStepRe = math.cos(angleStep);
      final wStepIm = math.sin(angleStep);

      for (int start = 0; start < n; start += size) {
        var wRe = 1.0;
        var wIm = 0.0;

        for (int k = 0; k < halfSize; k++) {
          final evenIdx = start + k;
          final oddIdx = evenIdx + halfSize;

          final tRe = wRe * real[oddIdx] - wIm * imag[oddIdx];
          final tIm = wRe * imag[oddIdx] + wIm * real[oddIdx];

          real[oddIdx] = real[evenIdx] - tRe;
          imag[oddIdx] = imag[evenIdx] - tIm;
          real[evenIdx] += tRe;
          imag[evenIdx] += tIm;

          final nextWRe = wRe * wStepRe - wIm * wStepIm;
          wIm = wRe * wStepIm + wIm * wStepRe;
          wRe = nextWRe;
        }
      }
    }
  }

  /// Ham ses örneklerinden belirtilen frekans penceresi için Hann-pencereli
  /// genlik spektrumu ve akustik aktivite analizi üretir.
  static SpectrumSnapshot analyzeBand(
    List<double> samples, {
    int fftSize = 2048,
    int sampleRate = AcousticConfig.sampleRate,
    double minFreqHz = 16000.0,
    double maxFreqHz = 22000.0,
  }) {
    final real = Float64List(fftSize);
    final imag = Float64List(fftSize);
    final win = Windowing.hannWindow(fftSize);

    final start = samples.length > fftSize ? samples.length - fftSize : 0;
    final copyLen = samples.length - start;
    for (int i = 0; i < copyLen; i++) {
      real[i] = samples[start + i] * win[i];
    }

    forward(real, imag);

    final binHz = sampleRate / fftSize;
    final minBin = (minFreqHz / binHz).floor().clamp(0, fftSize ~/ 2 - 1);
    final maxBin = (maxFreqHz / binHz).ceil().clamp(minBin + 1, fftSize ~/ 2);

    final magsDb = <double>[];
    var peakDb = -120.0;
    var peakFreqHz = minFreqHz;

    for (int b = minBin; b <= maxBin; b++) {
      // Hann penceresi koherent kazanç düzeltmesi (~0.5)
      final mag = math.sqrt(real[b] * real[b] + imag[b] * imag[b]) * 4.0 / fftSize;
      final db = (20.0 * math.log(mag < 1e-6 ? 1e-6 : mag) / math.ln10)
          .clamp(-120.0, 0.0);
      magsDb.add(db);
      final freq = b * binHz;
      if (db > peakDb) {
        peakDb = db;
        peakFreqHz = freq;
      }
    }

    final sorted = List<double>.from(magsDb)..sort();
    final noiseFloorDb = sorted[sorted.length ~/ 2];
    final estimatedSnrDb = math.max(0.0, peakDb - noiseFloorDb);

    // Görüntüleme için -95 dBFS .. -10 dBFS aralığını [0, 1]'e eşle.
    final normalized = magsDb
        .map((db) => ((db + 95.0) / 85.0).clamp(0.0, 1.0))
        .toList(growable: false);

    final inDataBand = peakFreqHz >= 17800.0 && peakFreqHz <= 19700.0;
    final activity = inDataBand && estimatedSnrDb >= 12.0 && peakDb > -65.0;

    return SpectrumSnapshot(
      minFreqHz: minBin * binHz,
      maxFreqHz: maxBin * binHz,
      normalizedMagnitudes: normalized,
      magnitudesDb: magsDb,
      peakFreqHz: peakFreqHz,
      peakDb: peakDb,
      noiseFloorDb: noiseFloorDb,
      estimatedSnrDb: estimatedSnrDb,
      ultrasonicActivityDetected: activity,
    );
  }
}
