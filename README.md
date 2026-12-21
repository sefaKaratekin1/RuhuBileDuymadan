# Ruhu Bile Duymadan

Telefon hoparlörü ve mikrofonu kullanarak yüksek frekanslı (`18000 Hz` / `19500 Hz`) ses dalgaları üzerinden metin ve dosya aktarımı yapan, çift platformlu (Android APK & iOS) sade bir mobil uygulama.

---

## Ses ve Haberleşme Parametreleri

| Parametre | Değer |
| :--- | :--- |
| Örnekleme Hızı (Sample Rate) | `48000 Hz` (Nyquist: `24000 Hz`) |
| Modülasyon | BFSK (`0` = `18000 Hz`, `1` = `19500 Hz`) |
| Gürültü Referans Frekansı | `18750 Hz` |
| Bandpass Filtre | 4. derece Butterworth (`17600 Hz – 19900 Hz`) |
| Bit Süresi | `40 ms` (`30 ms` aktif Tukey pencereli ton + `10 ms` guard interval) |
| Senkronizasyon | Chirp (`17000 Hz → 20500 Hz`, `80 ms`) + Sync bit dizisi (`10101011`) |
| Hata Kontrolü | Paket başına `CRC-32`, aktarım sonunda `SHA-256` |
| Kurtarma (ARQ) | Seçici `NACK` (yalnızca eksik/bozuk paket tekrar gönderilir) + `ACK_ALL` |

---

## Proje Yapısı

```text
lib/
├── audio/
│   ├── audio_engine_interface.dart   # Platform bağımsız ses/dosya arayüzü
│   └── audio_bridge.dart             # MethodChannel / EventChannel köprüsü
├── dsp/
│   ├── dsp_config.dart               # Frekans ve zamanlama sabitleri
│   ├── windowing.dart                # Hann ve Tukey pencereleme
│   ├── bandpass_filter.dart          # 4. derece Butterworth bandpass filtre
│   ├── goertzel.dart                 # Goertzel enerji ve göreli eşik algılama
│   ├── modulator.dart                # Chirp + BFSK PCM16 modülatör
│   └── demodulator.dart              # Chirp kilitlemeli akış demodülatör
├── protocol/
│   ├── crc32.dart                    # IEEE 802.3 CRC-32
│   ├── packet.dart                   # Çerçeve formatı (PING/PONG/META/DATA/ACK_ALL/NACK)
│   ├── meta_payload.dart             # Dosya adı, boyut, paket sayısı, SHA-256
│   └── arq_session.dart              # Eşleşme ve seçici ARQ durum makinesi
├── controller/
│   └── transfer_controller.dart      # Yarı-çift yönlü (half-duplex) orkestrasyon
├── ui/
│   └── home_screen.dart              # Tek ekranlı minimalist arayüz
└── main.dart
android/app/src/main/
├── AndroidManifest.xml               # Mikrofon ve dosya izinleri
└── kotlin/.../
    ├── MainActivity.kt               # Kanal bağlantıları, dosya seçme/kaydetme
    └── UltrasonicAudioEngine.kt      # 48 kHz UNPROCESSED AudioRecord & AudioTrack
ios/Runner/
├── Info.plist                        # Mikrofon ve Dosyalar uygulaması izinleri
└── AppDelegate.swift                 # 48 kHz .measurement AVAudioEngine köprüsü
```

> Uygulama, üçüncü parti native eklenti çakışmalarını önlemek için yalnızca `flutter` SDK ve saf Dart `crypto` paketini kullanır. Ham 48 kHz ses erişimi ve dosya seçimi doğrudan Kotlin/Swift köprüleriyle yapılır.

---

## Kullanım

1. Uygulamayı iki telefona kurup açın (mikrofon izni verin).
2. Bir cihazda üstteki **Ping At** butonuna dokunun; dinleme modundaki diğer cihaz otomatik olarak **Pong** yanıtı gönderir ve ekranda **`Bağlandı: <Cihaz Adı>`** görünür.
3. Alt kısımdan:
   - **Mesaj Gönder:** Yazdığınız metni SHA-256 doğrulamalı gönderir.
   - **Dosya Gönder:** Cihazdan seçtiğiniz dosyayı `META` + `DATA` + `NACK/ACK_ALL` akışıyla gönderir.
4. Alınan dosyalar doğrulama sonrası:
   - **Android:** `İndirilenler/RuhuBileDuymadan/`
   - **iOS:** `Dosyalar / Ruhu Bile Duymadan` klasörüne kaydedilir.

> İpucu: En düşük paket kaybı için cihaz hoparlör sesini `%65–80` aralığında tutun ve telefonları birbirine `20 cm – 2 m` mesafede konumlandırın.

---

## Yerel Kurulum ve Derleme

Projede platform klasörleri yalnızca özelleştirilmiş izin ve yerel kod dosyalarını içerir. İlk derleme öncesi eksik Gradle / Xcode iskelet dosyalarını Flutter CLI ile oluşturun (mevcut dosyalarınız korunur):

```bash
flutter create . --platforms=android,ios --org com.ruhubileduymadan --project-name ruhu_bile_duymadan
flutter pub get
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

# iOS 16.0 hedefiyle derlemek için:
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
4. **iOS 16.0 İmzasız IPA** (`RuhuBileDuymadan-ios16-unsigned-ipa`) üretip artifact olarak yükler (`MinimumOSVersion` değeri `16.0` olarak doğrulanır).

İndirmek için GitHub → **Actions** → ilgili çalıştırma → **Artifacts** bölümünü kullanın.
