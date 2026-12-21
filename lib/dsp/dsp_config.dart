/// Sabit akustik DSP yapılandırması.
class DspConfig {
  const DspConfig._();

  /// Örnekleme hızı (Hz). Nyquist sınırı 24000 Hz'dir.
  static const int sampleRate = 48000;

  /// BFSK '0' biti frekansı (Hz).
  static const double freqBit0 = 18000.0;

  /// BFSK '1' biti frekansı (Hz).
  static const double freqBit1 = 19500.0;

  /// Gürültü referans frekansı (Hz) — 18000 ve 19500 Hz'in tam ortası.
  static const double freqNoiseRef = 18750.0;

  /// Alıcı bandpass filtre alt kesim frekansı (Hz).
  static const double bandpassLowHz = 17600.0;

  /// Alıcı bandpass filtre üst kesim frekansı (Hz).
  static const double bandpassHighHz = 19900.0;

  /// Chirp algılama için genişletilmiş bandpass filtre sınırları (Hz).
  static const double chirpBandpassLowHz = 16500.0;
  static const double chirpBandpassHighHz = 21000.0;

  /// Senkronizasyon chirp başlangıç ve bitiş frekansları (Hz).
  static const double chirpStartHz = 17000.0;
  static const double chirpEndHz = 20500.0;

  /// Chirp süresi (ms) ve örnek sayısı.
  static const int chirpDurationMs = 80;
  static const int chirpSamples = sampleRate * chirpDurationMs ~/ 1000; // 3840

  /// Chirp sonrası oda yankısını söndürmek için koruma aralığı (ms / örnek).
  static const int chirpGuardMs = 20;
  static const int chirpGuardSamples = sampleRate * chirpGuardMs ~/ 1000; // 960

  /// Toplam bit süresi (40 ms = 30 ms aktif + 10 ms guard interval).
  static const int bitTotalMs = 40;
  static const int bitActiveMs = 30;
  static const int bitGuardMs = 10;

  static const int bitTotalSamples = sampleRate * bitTotalMs ~/ 1000; // 1920
  static const int bitActiveSamples = sampleRate * bitActiveMs ~/ 1000; // 1440
  static const int bitGuardSamples = sampleRate * bitGuardMs ~/ 1000; // 480

  /// Çerçeve öncesi ve sonrası kısa sessizlik tamponları (örnek).
  static const int leadSilenceSamples = 1920; // 40 ms
  static const int tailSilenceSamples = 2880; // 60 ms

  /// Senkronizasyon baytı: 10101011 (0xAB).
  static const int syncByte = 0xAB;
  static const List<int> syncBits = [1, 0, 1, 0, 1, 0, 1, 1];

  /// İletim genliği (hoparlörde doğrusal olmayan bozulmayı önlemek için %75).
  static const double txAmplitude = 0.75;

  /// Goertzel göreli eşik parametreleri.
  static const double minNoiseFloorRatio = 3.5;
  static const double minToneContrastRatio = 1.8;

  /// Chirp korelasyon eşiği (normalize edilmiş zarf korelasyonu).
  static const double chirpCorrelationThreshold = 0.35;

  /// Aktif tonda pencereleme parametresi (Tukey alpha).
  static const double toneTukeyAlpha = 0.25;
  static const double chirpTukeyAlpha = 0.20;
}
