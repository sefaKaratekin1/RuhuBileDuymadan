# Ruhu Bile Duymadan — `AcousticCore`

Hava boşluklu (*air-gapped*) ve Wi-Fi/Bluetooth'un güvenlik nedeniyle yasaklandığı ortamlar için **hiçbir hazır akustik modem, DSP veya FEC kütüphanesi kullanmadan sıfırdan geliştirilmiş**, insan kulağının duyamayacağı (`18,0–19,5 kHz`) ses dalgalarıyla metin ve dosya aktarımı yapan çift platformlu (Android APK & iOS 16+/Güncel iOS) mobil uygulama.

> 📄 **TÜBİTAK 2204-A Proje Raporu:** Detaylı literatür, matematiksel model, air-gapped kullanım senaryoları ve doğrulanmış BER/SNR deney tabloları için [docs/TUBITAK_2204A_RAPOR.md](docs/TUBITAK_2204A_RAPOR.md) dosyasına bakın.

---

## Sıfırdan Geliştirilen `AcousticCore` Özellikleri

Projede `ggwave`, `minimodem`, `quiet-js` veya benzeri **hiçbir harici akustik veri iletim/modem kütüphanesi yoktur.** Yalnızca `flutter` SDK ve dosya bütünlüğü için saf Dart `crypto` (`SHA-256`) paketi kullanılır.

| Katman | Modül | Özgün Uygulama |
| :--- | :--- | :--- |
| **Paketleyici & Interleaver** | `lib/acoustic_core/bit_packer.dart` | Bit/sembol paketleme, **Gray kodlama**, burst-gürültü dağıtıcı matris interleaver (`depth=4`) |
| **Hibrit MFSK Modülatör** | `lib/acoustic_core/modulator.dart` | Chirp (`17–20.5 kHz`) + BFSK dayanıklı başlık (`0xAB` + Hamming uzunluk) + uyarlanabilir **2-FSK / 4-FSK / 8-FSK** (`18.0–19.5 kHz`) |
| **Frekans Analizi (FFT & Goertzel)** | `fft.dart`, `goertzel.dart`, `bandpass_filter.dart` | Sıfırdan iteratif **Radix-2 Cooley-Tukey FFT**, 4. derece Butterworth Bandpass (`17600–19900 Hz`) ve çoklu taşıyıcı **Goertzel bankası** |
| **Hata Düzeltme (FEC)** | `fec/reed_solomon.dart`, `fec/hamming.dart` | **$GF(2^8)$ Reed-Solomon** (Berlekamp-Massey + Chien + Forney, `t=4` bayt onarım) ve **Genişletilmiş Hamming(8,4) SECDED** |
| **ARQ & Doğrulama** | `lib/protocol/` | `CRC-32`, seçici `NACK`, `ACK_ALL` ve uçtan uca `SHA-256` doğrulama |
| **Ölçüm Laboratuvarı** | `lib/ui/lab_screen.dart`, `benchmark.dart` | Canlı `16–22 kHz` FFT sızıntı monitörü, canlı modülasyon/FEC değiştirici ve CSV dışa aktarımlı **BER/SNR deney aracı** |

---

## Ses ve Haberleşme Parametreleri

| Parametre | Değer |
| :--- | :--- |
| Örnekleme Hızı (Sample Rate) | `48000 Hz` (Nyquist: `24000 Hz`) |
| Varsayılan Modülasyon | `4-FSK` (`[18000, 18500, 19000, 19500] Hz`, `50 bps` ham) |
| Alternatif Modlar | `2-FSK` (`25 bps`, maksimum dayanıklılık) / `8-FSK` (`75 bps`, yüksek hız) |
| Varsayılan FEC | `Reed-Solomon GF(2⁸)` (`parityBytes=8`, 4 bozuk bayta kadar onarım) |
| Sembol Süresi | `40 ms` (`30 ms` Tukey pencereli aktif ton + `10 ms` guard interval) |
| Senkronizasyon | Chirp (`17000 Hz → 20500 Hz`, `80 ms`) + `10101011` (`0xAB`) + Hamming(8,4) uzunluk |

---

## Proje Yapısı

```text
lib/
├── acoustic_core/                   # Sıfırdan yazılmış özgün DSP & FEC kütüphanesi
│   ├── acoustic_core.dart           # Barrel export
│   ├── config.dart                  # 2/4/8-FSK & FEC parametreleri
│   ├── windowing.dart               # Hann ve Tukey pencereleme
│   ├── bandpass_filter.dart         # 4. derece Butterworth bandpass filtre
│   ├── fft.dart                     # Radix-2 Cooley-Tukey FFT & spektrum analizi
│   ├── goertzel.dart                # Çoklu taşıyıcı Goertzel bankası
│   ├── bit_packer.dart              # Bit paketleme, Gray kod, interleaver
│   ├── modulator.dart               # Hibrit MFSK modülatör
│   ├── demodulator.dart             # Chirp kilitlemeli akış demodülatör
│   ├── benchmark.dart               # BER/PER/Goodput simülasyonu + CSV
│   └── fec/
│       ├── fec_codec.dart           # Birleşik FEC arayüzü
│       ├── hamming.dart             # Genişletilmiş Hamming(8,4) SECDED
│       └── reed_solomon.dart        # Reed-Solomon GF(2^8)
├── audio/                           # Android/iOS 48 kHz ham ses & dosya köprüleri
├── protocol/                        # CRC-32, çerçeveleme, SHA-256 META, ARQ
├── controller/                      # Half-duplex aktarım & telemetri kontrolcüsü
├── ui/
│   ├── home_screen.dart             # Sade ana ekran + mini FFT şeridi
│   ├── spectrum_widget.dart         # Canlı 16–22 kHz FFT çizici
│   └── lab_screen.dart              # TÜBİTAK 2204-A Spektrum & BER/SNR Laboratuvarı
└── main.dart
docs/
└── TUBITAK_2204A_RAPOR.md           # Yarışma raporu ve deney tabloları
```

---

## Yerel Kurulum ve Derleme

```bash
flutter create . --platforms=android,ios --org com.ruhubileduymadan --project-name ruhu_bile_duymadan
flutter pub get
flutter analyze
flutter test
```

### Android APK
```bash
flutter build apk --release
# Çıktı: build/app/outputs/flutter-apk/app-release.apk
```

### iOS (macOS + Xcode gerekir, iOS 16.0+ uyumlu)
`AppDelegate.swift`, `AVAudioApplication` (iOS 17+) yanında `AVAudioSession` geri dönüşü (iOS 16 ve öncesi), `UTType` sürüm koruması ve `UIScene` yaşam döngüsü ile **iOS 16.0 ve üzeri** sürümlerde doğrudan çalışır.

```bash
# Güncel iOS SDK hedefiyle:
flutter build ios --release --no-codesign

# iOS 16.0 hedefiyle:
sed -i '' -E 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 16.0;/g' ios/Runner.xcodeproj/project.pbxproj
/usr/libexec/PlistBuddy -c "Set :MinimumOSVersion 16.0" ios/Flutter/AppFrameworkInfo.plist
flutter build ios --release --no-codesign
```

---

## GitHub Actions ile Otomatik Derleme

Depo `main` veya `master` dalına gönderildiğinde [`.github/workflows/build.yml`](.github/workflows/build.yml) otomatik olarak:
1. `flutter analyze` ve `flutter test` çalıştırır.
2. **Android APK** (`RuhuBileDuymadan-android-apk`) üretip artifact olarak yükler.
3. **Güncel iOS İmzasız IPA** (`RuhuBileDuymadan-ios-latest-unsigned-ipa`) üretip artifact olarak yükler.
4. **iOS 16.0 İmzasız IPA** (`RuhuBileDuymadan-ios16-unsigned-ipa`) üretip artifact olarak yükler (`MinimumOSVersion = 16.0` doğrulanır).
