/// Desteklenen çoklu frekans kaydırmalı anahtarlama (MFSK) modülasyonları.
enum ModulationScheme {
  bfsk(
    id: 'bfsk',
    label: '2-FSK',
    bitsPerSymbol: 1,
    carrierFrequenciesHz: [18000.0, 19500.0],
    noiseReferenceFrequenciesHz: [18750.0],
  ),
  mfsk4(
    id: 'mfsk4',
    label: '4-FSK',
    bitsPerSymbol: 2,
    carrierFrequenciesHz: [18000.0, 18500.0, 19000.0, 19500.0],
    noiseReferenceFrequenciesHz: [18250.0, 18750.0, 19250.0],
  ),
  mfsk8(
    id: 'mfsk8',
    label: '8-FSK',
    bitsPerSymbol: 3,
    carrierFrequenciesHz: [
      18000.0,
      18200.0,
      18400.0,
      18600.0,
      18800.0,
      19000.0,
      19200.0,
      19400.0,
    ],
    noiseReferenceFrequenciesHz: [18100.0, 18700.0, 19500.0],
  );

  final String id;
  final String label;
  final int bitsPerSymbol;
  final List<double> carrierFrequenciesHz;
  final List<double> noiseReferenceFrequenciesHz;

  const ModulationScheme({
    required this.id,
    required this.label,
    required this.bitsPerSymbol,
    required this.carrierFrequenciesHz,
    required this.noiseReferenceFrequenciesHz,
  });

  /// Ham veri hızı (bps) — 40 ms sembol süresine göre.
  double get rawBitRateBps => bitsPerSymbol * (1000.0 / AcousticConfig.symbolTotalMs);
}

/// İleri hata düzeltme (FEC) algoritması seçimi.
enum FecMode {
  none(id: 'none', shortLabel: 'Yok', label: 'Kapalı'),
  hamming84(id: 'hamming84', shortLabel: 'H(8,4)', label: 'Hamming(8,4) SECDED'),
  reedSolomon(id: 'rs', shortLabel: 'RS', label: 'Reed-Solomon GF(2⁸)');

  final String id;
  final String shortLabel;
  final String label;

  const FecMode({
    required this.id,
    required this.shortLabel,
    required this.label,
  });
}

/// AcousticCore sıfır-bağımlılıklı akustik haberleşme yapılandırması.
class AcousticConfig {
  final ModulationScheme modulation;
  final FecMode fecMode;

  /// Reed-Solomon parite baytı sayısı (2t). Varsayılan 8 -> t = 4 bayt onarır.
  final int rsParityBytes;

  /// Byte interleaver derinliği (patlama/burst gürültüsünü dağıtmak için).
  final int interleaveDepth;

  const AcousticConfig({
    this.modulation = ModulationScheme.mfsk4,
    this.fecMode = FecMode.reedSolomon,
    this.rsParityBytes = 8,
    this.interleaveDepth = 4,
  });

  AcousticConfig copyWith({
    ModulationScheme? modulation,
    FecMode? fecMode,
    int? rsParityBytes,
    int? interleaveDepth,
  }) {
    return AcousticConfig(
      modulation: modulation ?? this.modulation,
      fecMode: fecMode ?? this.fecMode,
      rsParityBytes: rsParityBytes ?? this.rsParityBytes,
      interleaveDepth: interleaveDepth ?? this.interleaveDepth,
    );
  }

  /// Kısa profil etiketi (örn. `4-FSK • RS`).
  String get profileLabel => '${modulation.label} • ${fecMode.shortLabel}';

  // --- Temel Fiziksel Katman Sabitleri ---

  /// Örnekleme hızı (Hz). Nyquist sınırı 24000 Hz'dir.
  static const int sampleRate = 48000;

  /// Dayanıklı başlık (Sync + Hamming uzunluk) için BFSK taşıyıcıları (Hz).
  static const double headerFreqBit0 = 18000.0;
  static const double headerFreqBit1 = 19500.0;
  static const double headerFreqNoiseRef = 18750.0;

  /// Alıcı bandpass filtre alt/üst kesim frekansları (Hz).
  static const double bandpassLowHz = 17600.0;
  static const double bandpassHighHz = 19900.0;

  /// Chirp algılama bandpass filtre sınırları (Hz).
  static const double chirpBandpassLowHz = 16500.0;
  static const double chirpBandpassHighHz = 21000.0;

  /// Senkronizasyon chirp frekans taraması (Hz).
  static const double chirpStartHz = 17000.0;
  static const double chirpEndHz = 20500.0;

  /// Chirp süresi (ms) ve örnek sayısı.
  static const int chirpDurationMs = 80;
  static const int chirpSamples = sampleRate * chirpDurationMs ~/ 1000; // 3840

  /// Chirp sonrası oda yankısı koruma aralığı (ms / örnek).
  static const int chirpGuardMs = 20;
  static const int chirpGuardSamples = sampleRate * chirpGuardMs ~/ 1000; // 960

  /// Toplam sembol süresi (40 ms = 30 ms aktif + 10 ms guard interval).
  static const int symbolTotalMs = 40;
  static const int symbolActiveMs = 30;
  static const int symbolGuardMs = 10;

  static const int symbolTotalSamples = sampleRate * symbolTotalMs ~/ 1000; // 1920
  static const int symbolActiveSamples = sampleRate * symbolActiveMs ~/ 1000; // 1440
  static const int symbolGuardSamples = sampleRate * symbolGuardMs ~/ 1000; // 480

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
  static const double minToneContrastRatio = 1.6;

  /// Chirp korelasyon eşiği (normalize edilmiş zarf korelasyonu).
  static const double chirpCorrelationThreshold = 0.35;

  /// Pencereleme parametreleri (Tukey alpha).
  static const double toneTukeyAlpha = 0.25;
  static const double chirpTukeyAlpha = 0.20;
}
