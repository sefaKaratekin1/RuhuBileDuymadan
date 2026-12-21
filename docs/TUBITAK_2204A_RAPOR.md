# TÜBİTAK 2204-A Lise Öğrencileri Araştırma Projeleri Yarışması — Proje Raporu

**Proje Adı:** *Ruhu Bile Duymadan (`AcousticCore`)*: Hava Boşluklu (Air-Gapped) ve RF-Yasaklı Ortamlar İçin Sıfırdan Geliştirilmiş, Reed-Solomon Hata Düzeltmeli, İnsan Kulağının Duyamayacağı (18,0–19,5 kHz) Çok Taşıyıcılı Akustik Veri İletim Kütüphanesi ve Mobil Uygulaması

**Alan:** Teknolojik Tasarım / Bilgisayar / Bilgi ve İletişim Teknolojileri  
**Bağımlılık İlkesi:** Projede `ggwave`, `minimodem`, `quiet-js` veya benzeri **hiçbir hazır akustik modem, DSP veya FEC kütüphanesi kullanılmamıştır.** Tüm sinyal işleme ve kodlama algoritmaları yalnızca dilin yerleşik temel matematik fonksiyonlarıyla (`dart:math`, `dart:typed_data`) sıfırdan geliştirilmiştir.

---

## 1. Özet

Wi-Fi, Bluetooth ve hücresel bağlantının güvenlik nedeniyle yasaklandığı veya fiziksel olarak bulunmadığı hava boşluklu (*air-gapped*) ortamlarda, cihazlar arası düşük hacimli kritik veri aktarımı (tek kullanımlık şifre, doğrulama anahtarı, kimlik belirteci, küçük metin/belge) hâlâ USB bellek gibi fiziksel risk taşıyan yöntemlere dayanmaktadır. Bu projede, yalnızca standart akıllı telefon hoparlörü ve mikrofonu kullanılarak **18,0–19,5 kHz** yakın-ultrasonik bandında çalışan, tamamen özgün **`AcousticCore`** modüler kütüphanesi ve çapraz platformlu (Android APK / iOS 16+ & Güncel iOS) mobil uygulama geliştirilmiştir.

`AcousticCore`; (1) Gray kodlu ve interleaving destekli **bit paketleyici**, (2) **2-FSK / 4-FSK / 8-FSK** uyarlanabilir **MFSK modülatörü**, (3) sıfırdan yazılmış iteratif **Radix-2 Cooley-Tukey FFT** spektrum analizörü ve **Goertzel** enerji algılayıcı bankası, (4) $GF(2^8)$ sonlu cismi üzerinde **Berlekamp-Massey + Chien + Forney** algoritmalı **Reed-Solomon** ile **Genişletilmiş Hamming(8,4) SECDED** ileri hata düzeltme (FEC) katmanını içermektedir. Geliştirilen prototip ayrıca uygulama içinde canlı **16–22 kHz FFT sızıntı monitörü** ve tekrarlanabilir **BER/SNR deney laboratuvarı** sunmaktadır.

Gerçekleştirilen çoklu yol yankılı (4 ms) ve AWGN gürültülü kanal simülasyonlarında **-19 dB SNR** altında **4-FSK** modülasyonu; hata düzeltmesiz durumda **%83,3 paket kaybı (PER = 0,833; 8,3 bps etkin hız)** verirken, sıfırdan geliştirilen **Reed-Solomon $GF(2^8)$** katmanı ile paket kaybı **%6,7'ye (PER = 0,067; 33,3 bps etkin hız — 4× artış)** düşürülmüştür.

**Anahtar Kelimeler:** Hava boşluklu (air-gapped) sistemler, yakın-ultrasonik iletişim, MFSK, Radix-2 FFT, Goertzel algoritması, Reed-Solomon $GF(2^8)$, Hamming(8,4), akustik güvenlik.

---

## 2. Amaç

1. Hazır modem veya sinyal işleme kütüphanelerine bağımlı kalmadan, bilimsel temelleri şeffaf ve incelenebilir **sıfırdan geliştirilmiş** bir akustik iletişim kütüphanesi (`AcousticCore`) oluşturmak.
2. Wi-Fi/Bluetooth/RF sinyallerinin yasak olduğu **air-gapped** ve hassas ortamlarda, standart akıllı telefon donanımıyla insan kulağının büyük ölçüde duyamadığı **18,0–19,5 kHz** bandında güvenilir metin ve küçük dosya aktarımı sağlamak.
3. Farklı modülasyon yoğunlukları (**2-FSK, 4-FSK, 8-FSK**) ve ileri hata düzeltme kodlarını (**Hamming(8,4) SECDED**, **Reed-Solomon $GF(2^8)$**) aynı deney ortamında nicel olarak karşılaştırmak.
4. Aynı spektrum analizörünü **savunma/güvenlik** amacıyla da kullanarak, air-gapped ortamlarda yetkisiz ultrasonik veri sızıntısı (acoustic covert channel) aktivitesini gerçek zamanlı tespit edebilmek.

---

## 3. Giriş ve Kullanım Senaryoları

### 3.1 Literatür ve Problem Tanımı
Hava boşluklu ağlarda RF arayüzlerinin kapatılması ağ tabanlı sızmaları önlese de, kritik kimlik bilgilerinin veya yapılandırma anahtarlarının güvenli aktarımı pratik bir darboğaz yaratmaktadır. Guri ve ark. (2015–2020) akustik kanalların air-gapped ortamlarda hem iletişim hem de gizli kanal riski oluşturabileceğini göstermiştir. Endüstriyel çözümler (ör. Google Nearby, Chirp, `ggwave`) çoğunlukla kapalı kaynaklı veya tek tip modülasyon/FEC yapılandırmalı kara kutu kütüphaneler olarak sunulmaktadır.

### 3.2 Gerçek Dünya Kullanım Senaryoları (Air-Gapped & RF-Yasaklı Ortamlar)
| Senaryo | Neden RF Kullanılamaz? | `AcousticCore` Çözümü |
| :--- | :--- | :--- |
| **Kritik Altyapı / SCADA / Enerji Tesisleri** | Elektromanyetik girişim (EMI) ve siber saldırı riski nedeniyle Wi-Fi/Bluetooth yasaktır. | USB kullanmadan kısa doğrulama kodu, anahtar veya bakım kaydı aktarımı. |
| **Hastane Yoğun Bakım / MR ve Hassas Laboratuvarlar** | Tıbbi cihazların RF duyarlılığı nedeniyle kablosuz iletişim kısıtlıdır. | Personel cihazları arasında sessiz, RF üretmeyen kısa metin/rapor paylaşımı. |
| **Finans / Savunma / Kurumsal Air-Gapped Odalar** | Fiziksel USB portları mühürlüdür; ağ bağlantısı yoktur. | Çevrimdışı OTP, PGP parmak izi veya kısa yapılandırma dosyası aktarımı + **16–22 kHz sızıntı izleme**. |
| **Uçak İçi / Yeraltı Maden / Afet Alanları** | Baz istasyonu ve internet erişimi yoktur. | Yakın mesafe (`0,2–2 m`) bağımsız cihazlar arası eşleşme (`PING/PONG`) ve doğrulamalı mesajlaşma. |

> **Etik ve Çift Kullanım (Dual-Use) Değerlendirmesi:** Proje yalnızca kullanıcı onaylı iki cihaz arasında **açıkça görünen** güvenli aktarımı hedefler. Aynı zamanda uygulama içindeki **16–22 kHz canlı FFT Spektrum Monitörü**, air-gapped odalarda izinsiz ultrasonik sinyal/sızıntı tespitine yönelik **savunma aracı** olarak çalışır.

---

## 4. Yöntem ve Matematiksel Model (`AcousticCore`)

Tüm sistem **`48000 Hz`** örnekleme hızında (Nyquist sınırı `24000 Hz`) ve sıfır harici DSP/FEC bağımlılığıyla aşağıdaki modüler mimariyle tasarlanmıştır:

```text
[Ham Veri / Dosya]
   └─► Paketleyici (Header 0xAA55 + Tip + No + Toplam + Uzunluk + Veri + CRC-32)
   └─► İleri Hata Düzeltme (Reed-Solomon GF(2^8) [2t=8] veya Hamming(8,4) SECDED)
   └─► Matris Bayt Interleaver (depth = 4, burst gürültü dağıtımı)
   └─► BitPacker + Gray Kodlama (komşu taşıyıcı geçişinde maks. 1 bit hatası)
   └─► Hibrit Modülatör:
         • Senkronizasyon Chirp (17000 → 20500 Hz, 80 ms Tukey + 20 ms guard)
         • Dayanıklı BFSK Başlık: Sync (0xAB) + Hamming(8,4) Korumalı Uzunluk (2B)
         • Uyarlanabilir MFSK Veri: 2-FSK / 4-FSK / 8-FSK (18,0–19,5 kHz, 30 ms aktif + 10 ms guard)
```

### 4.1 4. Derece Butterworth Bandpass Filtre
Bilinear dönüşüm ($z = \frac{2 + s}{2 - s}$) ve frekans ön-eğme ($\omega = 2 \tan(\pi f / f_s)$) ile iki kaskad *Direct Form II Transposed* biquad bölümü tasarlanmıştır.
* `17600–19900 Hz` veri bandı filtresinde ölçülen kutup yarıçapları **`[0.8862, 0.9121]`** (kararlı).
* `1000 Hz` insan konuşma/ortam gürültüsü **`-78,09 dB`** bastırılır.
* `18000 Hz`: `-0,92 dB`, `18750 Hz`: `0,00 dB`, `19500 Hz`: `-0,49 dB` (taşıyıcılar arası fark yalnızca `0,43 dB`).

### 4.2 Radix-2 Cooley-Tukey FFT ve Goertzel Algılama
* **FFT (`fft.dart`):** $N = 2048$ boyutlu, bit-reversal permütasyonlu ve iteratif kelebek aşamalı Cooley-Tukey FFT; frekans çözünürlüğü $\Delta f = 48000 / 2048 = 23,44\text{ Hz}$.
* **Goertzel Bankası (`goertzel.dart`):** Sembol penceresi $N_s = 1440$ örnek (`30 ms`, bin aralığı `33,33 Hz`).
  * `2-FSK`: `[18000, 19500] Hz` (45 bin aralık, `25 bps`)
  * `4-FSK`: `[18000, 18500, 19000, 19500] Hz` (15 bin aralık, `50 bps`)
  * `8-FSK`: `[18000, 18200, 18400, 18600, 18800, 19000, 19200, 19400] Hz` (6 bin aralık, `75 bps`)
* Göreli eşikleme: kazanan taşıyıcının gürültü referans ortalamasına oranı `≥ 3,5×` ve ikinci en güçlü taşıyıcıya oranı `≥ 1,6×` olmalıdır.

### 4.3 İleri Hata Düzeltme (FEC) ve Çerçeve Bütünlüğü
1. **Genişletilmiş Hamming(8,4) SECDED (`hamming.dart`):** Her 4-bitlik nibble için `[p1, p2, d1, p3, d2, d3, d4, p0]` üretilir; tek bit hatalarını onarır, çift bit hatalarını tespit eder. Ayrıca çerçevenin uzunluk alanı her modda Hamming(8,4) ile korunur.
2. **Reed-Solomon $GF(2^8)$ (`reed_solomon.dart`):** İlkel polinom $x^8 + x^4 + x^3 + x^2 + 1$ (`0x11D`). `parityBytes = 8` ile çerçeve başına $t = 4$ bozuk bayt (32 bite kadar patlama hatası) **sendrom hesabı → Berlekamp-Massey → Chien araması → Forney algoritması → son sendrom doğrulaması** adımlarıyla onarılır.
3. **ARQ ve Uçtan Uca Doğrulama (`arq_session.dart`):** Paket başına `CRC-32`, kayıp paketler için seçici `NACK`, dosya sonunda `ACK_ALL` ve `SHA-256` bütünlük doğrulaması.

---

## 5. Bulgular (Doğrulanmış Deneysel Sonuçlar)

### 5.1 Matematiksel Birim Doğrulamaları
| Test | Kapsam | Sonuç |
| :--- | :--- | :--- |
| **CRC-32 (IEEE 802.3)** | `"123456789"` standart test vektörü | `0xCBF43926` (**PASS**) |
| **Radix-2 FFT Tepe Tespiti** | `18000, 18500, 19000, 19500 Hz` | Maks. sapma `7,8 Hz` (`< Δf = 23,4 Hz`, **PASS**) |
| **Hamming(8,4) SECDED** | Tüm 1-bit ve 2-bit hata desenleri | 1-bit onarım: **128/128**, 2-bit tespit: **448/448** (**PASS**) |
| **Reed-Solomon $GF(2^8)$** | `0–5` bozuk bayt × 200 rastgele deneme | `0–4` bayt: **1000/1000 tam onarım**, `5` bayt (`>t`): **200/200 doğru tespit, 0 sessiz yanlış düzeltme** |
| **Gürültülü + Yankılı Loopback** | `1 kHz + 4 kHz` gürültü, beyaz gürültü, `4 ms` yankı | Chirp korelasyon `0,9667`, sapma `0,08 ms`, **CRC-32 PASS** |

### 5.2 Modülasyon × FEC × SNR Karşılaştırmalı Kanal Deneyi
*Koşullar: 20 bayt rastgele yük, 40/30 tekrar (`seed = 2204`), AWGN gürültü + 4 ms %20 yankı, bayt interleaver derinliği = 4.*

| Modülasyon | FEC | SNR (dB) | BER | PER (Paket Kaybı) | Ort. Onarım | Etkin Hız (bps) |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **2-FSK** | Yok | -22 | 0,06062 | 1,000 | 0,00 | 0,0 |
| **2-FSK** | Yok | -19 | 0,00729 | 0,633 | 0,00 | 9,2 |
| **2-FSK** | Yok | -16 | 0,00000 | 0,000 | 0,00 | 25,0 |
| **2-FSK** | H(8,4) | -22 | 0,02000 | 0,900 | 12,33 bit | 1,2 |
| **2-FSK** | H(8,4) | -19 | 0,00042 | 0,100 | 1,93 bit | 11,3 |
| **2-FSK** | **RS(8)** | **-19** | **0,00000** | **0,000** | **1,77 bayt** | **17,9** |
| **4-FSK** | Yok | -19 | 0,01083 | 0,833 | 0,00 | 8,3 |
| **4-FSK** | Yok | -16 | 0,00042 | 0,033 | 0,00 | 48,3 |
| **4-FSK** | H(8,4) | -19 | 0,00771 | 0,733 | 1,53 bit | 6,7 |
| **4-FSK** | **RS(8)** | **-19** | **0,00187** | **0,067** | **1,33 bayt** | **33,3** |
| **4-FSK** | **RS(8)** | **-16** | **0,00000** | **0,000** | **0,07 bayt** | **35,7** |
| **8-FSK** | Yok | -16 | 0,00875 | 0,500 | 0,00 | 37,0 |
| **8-FSK** | H(8,4) | -16 | 0,00750 | 0,567 | 0,73 bit | 16,2 |
| **8-FSK** | **RS(8)** | **-16** | **0,00146** | **0,033** | **1,53 bayt** | **51,6** |

> **Önemli Bilimsel Bulgu:** `30 ms` aktif pencere (`1440` örnek) sayesinde Goertzel dedektörü yaklaşık **~26,8 dB işleme kazancı** sağlar; bu nedenle `-12 dB` SNR ve üzerinde tüm modülasyonlarda (`2/4/8-FSK`) **BER = 0,00000** elde edilmiştir. Kritik eşik bölgesinde (`-19 dB` ve `-16 dB`) **Reed-Solomon $GF(2^8)$**, Hamming(8,4)'ün %50 sabit bant genişliği maliyetine kıyasla hem daha düşük paket kaybı hem de belirgin biçimde daha yüksek etkin veri hızı (goodput) sunmuştur.

---

## 6. Sonuç ve Tartışma

1. **Özgünlük ve Şeffaflık:** Hiçbir hazır akustik modem kütüphanesi kullanılmadan geliştirilen `AcousticCore`, sıfırdan yazılmış FFT, Goertzel, MFSK, interleaving, Hamming(8,4) ve Reed-Solomon $GF(2^8)$ bileşenleriyle bilimsel olarak doğrulanabilir bir platform sunmaktadır.
2. **En Dengeli Profil:** Standart kullanım için **`4-FSK + Reed-Solomon(8)`**; `-19 dB` gibi aşırı gürültülü koşullarda dahi `%93,3` tek seferde paket başarısı ve `33,3 bps` etkin hız ile hız/güvenilirlik dengesini en iyi şekilde sağlamıştır. Çok yüksek gürültülü uzun mesafe senaryolarında **`2-FSK + RS(8)`** sıfır paket kaybına ulaşmaktadır.
3. **Sınırlılıklar:** Akıllı telefon mikro-hoparlörlerinin 18–20 kHz tepkisi modelden modele farklılık gösterir ve yüksek seste doğrusal olmayan bozulma (fark tonu / intermodülasyon) üretebilir. Bu nedenle iletim genliği `%75` ile sınırlandırılmış ve Tukey pencereleme uygulanmıştır.

---

## 7. Öneriler ve Gelecek Çalışmalar

* **Gerçek Saha Ölçümü:** Farklı oda hacimleri (sessiz ofis, yankılı sınıf, gürültülü koridor) ve mesafelerde (`0,2 m / 0,5 m / 1 m / 2 m`) en az 3 farklı telefon modeliyle uygulama içindeki CSV dışa aktarma özelliğini kullanarak fiziksel ölçüm tablolarının rapora eklenmesi.
* **Uyarlanabilir Modülasyon (AMC):** Alıcının ölçtüğü canlı SNR değerini `PONG` veya `ACK_ALL` çerçevesinde geri bildirerek otomatik olarak `2-FSK ↔ 4-FSK ↔ 8-FSK` geçişi yapılması.
* **Uçtan Uca Şifreleme:** Air-gapped kritik aktarım için X25519 + AES-GCM katmanının çerçeve yüküne entegre edilmesi.

---

## 8. Kaynaklar

1. Guri, M., Solewicz, Y., Daidakulov, A., & Elovici, Y. (2018). *Mosquito: Covert Ultrasonic Transmissions Between Two Air-Gapped Computers using Speaker-to-Speaker Communication*. IEEE European Symposium on Security and Privacy.
2. Reed, I. S., & Solomon, G. (1960). *Polynomial Codes Over Certain Finite Fields*. Journal of the Society for Industrial and Applied Mathematics, 8(2), 300–304.
3. Goertzel, G. (1958). *An Algorithm for the Evaluation of Finite Trigonometric Series*. The American Mathematical Monthly, 65(1), 34–35.
4. Cooley, J. W., & Tukey, J. W. (1965). *An Algorithm for the Machine Calculation of Complex Fourier Series*. Mathematics of Computation, 19(90), 297–301.
5. Hamming, R. W. (1950). *Error Detecting and Error Correcting Codes*. Bell System Technical Journal, 29(2), 147–160.
6. Massey, J. L. (1969). *Shift-Register Synthesis and BCH Decoding*. IEEE Transactions on Information Theory, 15(1), 122–127.
7. Harris, F. J. (1978). *On the Use of Windows for Harmonic Analysis with the Discrete Fourier Transform*. Proceedings of the IEEE, 66(1), 51–83.
8. Proakis, J. G., & Salehi, M. (2008). *Digital Communications* (5th ed.). McGraw-Hill.
