# TÜBİTAK 2204-A Lise Öğrencileri Araştırma Projeleri Yarışması

## Proje Adı
**Ruhu Bile Duymadan (`AcousticCore`): Wi-Fi ve Bluetooth'un Yasak Olduğu Ortamlar İçin Yüksek Frekanslı Ses Dalgalarıyla Hata Düzeltmeli Metin ve Dosya Aktarımı**

**Alan:** Teknolojik Tasarım / Bilgisayar / Bilgi ve İletişim Teknolojileri

---

## 1. Özet

Bazı ortamlarda güvenlik ya da cihaz hassasiyeti yüzünden Wi-Fi, Bluetooth ve mobil veri kullanılamaz. İnternete tamamen kapalı bu yerlere *air-gapped* (hava boşluklu) ortamlar deniyor. Böyle yerlerde iki cihaz arasında kısa bir şifre, doğrulama kodu ya da küçük bir dosya taşımak gerektiğinde insanlar hâlâ USB bellek kullanmak zorunda kalıyor. Fakat USB bellekler hem virüs taşıma riski barındırıyor hem de birçok kurumda portlar fiziksel olarak kilitli oluyor.

Bu projede telefonların zaten içinde bulunan hoparlör ve mikrofonu kullanarak, insan kulağının büyük ölçüde duyamadığı **18.000 Hz ile 19.500 Hz** arasındaki tiz ses dalgalarıyla metin ve küçük dosya aktaran bir mobil uygulama geliştirdik. Uygulamanın en önemli tarafı, `ggwave`, `minimodem` ya da `quiet-js` gibi hazır bir sesli veri iletim kütüphanesi kullanmamamız. Tüm ses işleme ve hata düzeltme kodlarını `AcousticCore` adını verdiğimiz kendi modüler kütüphanemizde, temel matematik fonksiyonlarıyla (`sin`, `cos`, XOR gibi) sıfırdan yazdık.

Sistemimiz 48.000 Hz örnekleme hızında çalışıyor. Veriyi bitlere ayırıp 2-FSK, 4-FSK ve 8-FSK modlarıyla farklı tiz frekanslara dönüştürüyoruz. Karşı tarafta ortamdaki gürültüyü süzen bir bant geçiren filtre, hangi frekansın çaldığını bulan Goertzel ve FFT algoritmaları, gürültüde bozulan bitleri tekrar istemeden onaran Hamming(8,4) ile Reed-Solomon hata düzeltme modülleri var. Paket bütünlüğü için CRC-32, dosyanın tamamı için ise SHA-256 kontrolü ekledik. Ayrıca uygulamanın içine 16–22 kHz arasını canlı gösteren bir spektrum ekranı koyduk; bu ekran hem verinin nasıl taşındığını görmemizi sağlıyor hem de aynı ortamda izinsiz bir ultrasonik sinyal yayılıp yayılmadığını fark etmemize yardımcı oluyor.

Yaptığımız gürültülü ve yankılı kanal testlerinde, özellikle zor koşullarda (-19 dB sinyal-gürültü oranında) hata düzeltmesiz 4-FSK modunda paketlerin **%83,3'ü** bozulurken, sıfırdan yazdığımız Reed-Solomon katmanıyla paket kaybı **%6,7'ye** düştü ve kullanılabilir aktarım hızı yaklaşık 4 kat arttı.

---

## 2. Amaç

Bu çalışmada dört temel hedef belirledik:

1. Hazır bir modem kütüphanesine bağlı kalmadan, çalışma mantığını baştan sona bildiğimiz özgün bir sesli veri iletim kütüphanesi (`AcousticCore`) yazmak.
2. Wi-Fi, Bluetooth ve USB kullanımının kısıtlandığı ortamlarda, sıradan akıllı telefonlarla rahatsız edici ses çıkarmadan metin ve küçük dosya aktarabilmek.
3. 2-FSK, 4-FSK ve 8-FSK yöntemlerini; korumasız, Hamming(8,4) korumalı ve Reed-Solomon korumalı hâlleriyle aynı deney düzeninde karşılaştırmak.
4. Geliştirdiğimiz canlı spektrum analizörünü güvenlik amacıyla da kullanarak, kapalı bir odada gizli ultrasonik sinyal (akustik sızıntı) olup olmadığını gözlemleyebilmek.

---

## 3. Giriş ve Kullanım Senaryoları

Günümüzde telefonlar arasında dosya göndermek deyince aklımıza hep Wi-Fi ya da Bluetooth geliyor. Ancak günlük hayatın dışındaki bazı kritik alanlarda bu radyo dalgaları istenmiyor. Örneğin enerji santrallerinde, sunucu odalarında ya da savunma amaçlı bilgisayarlarda siber saldırı riskine karşı cihazlar ağdan tamamen koparılıyor. Hastanelerin bazı bölümlerinde (özellikle MR ve yoğun bakım çevresinde) elektromanyetik girişim endişesiyle kablosuz yayınlar sınırlanıyor.

Araştırmamızda `Guri` ve ekibinin yaptığı çalışmalarla da karşılaştık; ses dalgalarının aslında iki bilgisayar arasında radyo sinyali olmadan veri taşıyabileceğini, hatta kötü niyetli yazılımların bunu gizli veri sızdırmak için kullanabileceğini öğrendik. Öte yandan piyasadaki `ggwave` gibi hazır araçlar işin nasıl yapıldığını bir nevi kara kutu gibi saklıyor. Biz hem bu sistemin arkasındaki matematiği gerçekten öğrenmek hem de üzerinde istediğimiz deneyi yapabilmek için kendi motorumuzu sıfırdan yazmaya karar verdik.

Uygulamanın gerçek hayatta işe yarayabileceği başlıca yerleri şöyle özetleyebiliriz:

| Kullanım Yeri | Neden Wi-Fi / Bluetooth Sorunlu? | Uygulamamız Ne Sağlıyor? |
| :--- | :--- | :--- |
| **USB kilitli ve ağa kapalı (air-gapped) odalar** | Dışarıdan ağ ve USB bellek yasak. | Kısa şifre, doğrulama kodu, anahtar parmak izi veya küçük metin/dosya aktarımı. |
| **Enerji, fabrika ve kontrol merkezleri** | Siber güvenlik ve radyo paraziti riski var. | İnternetsiz, iki cihaz arasında onaylı kısa kayıt aktarımı. |
| **Hastane laboratuvarları / hassas cihaz odaları** | Tıbbi cihazlara radyo sinyali yaklaştırılmıyor. | Sadece ses dalgasıyla, kimseyi rahatsız etmeden kısa bilgi paylaşımı. |
| **Afet alanları, yeraltı, uçak içi** | Baz istasyonu ve internet yok. | Yakındaki iki telefonun "Ping At" ile birbirini bulup mesajlaşması. |

Buna ek olarak uygulamadaki **canlı 16–22 kHz spektrum ekranı**, bu işin güvenlik boyutunu da kapsıyor. Yani bir odada Wi-Fi kapalı olduğu hâlde bir cihaz ses üzerinden gizlice veri sızdırmaya çalışırsa ekranda 18–19,5 kHz bandındaki ani tepe ve uyarı mesajıyla bunu görmek mümkün oluyor.

---

## 4. Yöntem

Uygulamanın mobil arayüzünü hem Android (APK) hem iOS (iOS 16 ve güncel iOS) üzerinde çalışacak şekilde Flutter ile hazırladık. Telefon mikrofonundan işletim sisteminin ses filtrelerine takılmamış ham 48.000 Hz veri alabilmek için Android tarafında Kotlin (`AudioRecord` / `UNPROCESSED`), iOS tarafında Swift (`AVAudioEngine` / `.measurement` modu) ile küçük köprü kodları yazdık. Asıl haberleşme işini ise tamamen kendi yazdığımız **`AcousticCore`** modülü yapıyor.

Verinin göndericiden alıcıya yolculuğu kısaca şöyle ilerliyor:

```text
Metin veya Dosya
  -> Küçük paketlere bölme ve CRC-32 kontrol kodu ekleme
  -> Hata düzeltme kodu ekleme (Reed-Solomon veya Hamming(8,4))
  -> Anlık gürültüye karşı baytların sırasını geçici karıştırma (Interleaving)
  -> Bitlere ayırma ve Gray kodlama
  -> Ses sinyaline çevirme:
       [Başlangıç Chirp Sesi: 17.000 -> 20.500 Hz]
       [Tanışma Kodu (10101011) + Uzunluk Bilgisi]
       [Asıl Veri Tonları: 18.000 - 19.500 Hz]
```

### 4.1 Neden 18.000 – 19.500 Hz Aralığını Seçtik?
İnsan kulağı teoride 20 Hz ile 20.000 Hz arasını duyar ama yaş ilerledikçe üst sınır hızla düşer; çoğu yetişkin 17–18 kHz üzerini duymaz. Diğer taraftan telefon hoparlörleri müzik ve konuşma için tasarlandığından 20.000 Hz'in üstünde ses şiddeti çok sert düşüyor ve paketler kayboluyor. Bu yüzden donanımın hâlâ rahat üretebildiği ama insanların duymadığı **18.000 – 19.500 Hz** aralığını en dengeli bölge olarak seçtik.

Ayrıca 44.100 Hz yerine **48.000 Hz** örnekleme hızı kullandık. Nyquist kuralına göre bir ses sisteminin sorunsuz işleyebileceği en yüksek frekans örnekleme hızının yarısıdır (48.000 / 2 = 24.000 Hz). Böylece 19.500 Hz'deki tonlar sınıra yapışmadan daha temiz taşındı.

### 4.2 Tiz Tonlarla Veri Gönderme (2-FSK, 4-FSK ve 8-FSK)
Bitleri farklı tiz notalar gibi düşündük ve üç farklı mod yazdık:
- **2-FSK (25 bps):** Sadece 2 ton var (18.000 Hz = `0`, 19.500 Hz = `1`). En yavaş ama en sağlam mod.
- **4-FSK (50 bps, varsayılan):** 4 farklı ton kullanıyor (18.000, 18.500, 19.000 ve 19.500 Hz). Tek bir seste 2 bit taşıdığı için hız iki katına çıkıyor.
- **8-FSK (75 bps):** 18.000 ile 19.400 Hz arasında 200 Hz aralıklarla 8 ton kullanıyor. Tek seste 3 bit taşıyor; en hızlısı ama gürültüye daha duyarlı.

Her sembol toplam **40 ms** sürüyor: **30 ms** aktif ton ve **10 ms** boşluk. Başta bu boşluğu koymadan denediğimizde odadaki duvarlardan dönen yankı bir sonraki bitin içine karışıyordu; 10 ms boşluk yankının sönmesine yetti. Ayrıca tonu aniden başlatıp kesmek kulağa duyulan küçük bir "tık" sesi çıkarıyordu. Bunu çözmek için her tonun başını ve sonunu yumuşakça açıp kapattık (Tukey pencereleme) ve hoparlör sesini bozulma olmasın diye %75 sınırında tuttuk.

### 4.3 Gürültüyü Süzme ve Frekans Okuma (Filtre, Goertzel, FFT)
Oda içinde konuşma, kapı sesi, rüzgâr gibi sürüyle ses var. Alıcı tarafta önce **17.600 – 19.900 Hz** dışındaki frekansları bastıran 4. dereceden bir bant geçiren filtre (Butterworth) yazdık. Bu filtre 1.000 Hz civarındaki konuşma gürültüsünü yaklaşık **78 dB** aşağı çekiyor, yani neredeyse tamamen susturuyor.

Sonrasında mikrofon verisinden iki şekilde frekans bilgisi çıkarıyoruz:
1. **Goertzel Algoritması:** Tüm ses yelpazesini hesaplamak yerine sadece ilgilendiğimiz tonların enerjisini ve aralarındaki boş frekanslardaki gürültüyü ölçüyor. En güçlü tonun gürültüden belirgin şekilde (en az 3,5 kat) yüksek olmasına bakıyoruz; bu sayede anlık gürültülerde yanlış bit okunmuyor.
2. **Radix-2 FFT (Hızlı Fourier Dönüşümü):** 2048 örnekli bir pencere üzerinde 16–22 kHz arasının tamamını tarayıp uygulamadaki canlı spektrum grafiğini çiziyor ve ortamda şüpheli bir ultrasonik sinyal varsa uyarı veriyor.

Başlangıçta paketin tam nerede başladığını yakalamak için 17.000 Hz'den 20.500 Hz'e yükselen 80 ms'lik bir *chirp* sesi ve ardından `10101011` senkronizasyon bitlerini gönderiyoruz. Çerçevenin uzunluk bilgisini de her modda en dayanıklı şekilde (2-FSK + Hamming(8,4) korumasıyla) yolluyoruz ki veri hızı yükselse bile alıcı paketin başını ve sonunu şaşırmasın.

### 4.4 Hata Düzeltme (Hamming, Reed-Solomon) ve Interleaving
Sesle veri yollarken bazen ortamda bir gürültü olur ve birkaç bit yanlış okunabilir. Her seferinde "baştan yolla" demek yerine hataları alıcıda düzeltmek için iki farklı yöntemi sıfırdan kodladık:
- **Hamming(8,4):** Her 4 bitlik verinin yanına 4 kontrol biti ekler. Bir blokta 1 bit bozulduysa onu kendisi düzeltir, 2 bit bozulduysa "burada hata var" diye haber verir. Boyutu iki katına çıkardığı için hızı yarıya düşürür ama yapısı sade ve güvenilirdir.
- **Reed-Solomon (8 parite baytı):** Sonlu cisim ($GF(2^8)$) matematiğini kullanarak (sendrom hesabı, Berlekamp-Massey, Chien araması ve Forney formülleri) her paketin sonuna 8 kontrol baytı ekler. Bu sayede paket içindeki rastgele **4 bozuk bayta (32 bite) kadar** hatayı tamamen onarır. Hata sınırı aşılırsa da sessizce yanlış veri üretmez, hatayı yakalar.

Ayrıca yan yana duran birkaç ton aynı anda bozulursa hepsi tek bir yere yığılmasın diye baytların sırasını geçici olarak karıştırıp (4 derinlikli interleaving) gönderiyoruz, alıcıda tekrar eski sırasına diziyoruz.

### 4.5 Cihaz Bulma, CRC-32, Eksik Paket İsteme ve SHA-256
- Kullanıcı üstteki **Ping At** butonuna basınca telefon bir `PING` sesi yayar; dinleyen diğer cihaz bunu duyunca kendi adıyla `PONG` cevabı yollar ve ekranda **"Bağlandı"** yazar.
- Her paketin sonunda **CRC-32** kontrol kodu vardır. Hata düzeltme katmanından sonra bile paket bozuk çıkarsa çöpe atılır.
- Dosya gönderilmeden önce adını, boyutunu, paket sayısını ve tüm dosyanın **SHA-256** özetini içeren bir `META` paketi gider. Eksik paket kalırsa alıcı sadece eksik numaraları `NACK` ile geri ister; gönderici tüm dosyayı değil yalnızca o paketleri tekrar yollar. Dosya bitince son kez SHA-256 karşılaştırması yapılır ve dosya cihaza kaydedilir.

---

## 5. Bulgular ve Test Sonuçları

Geliştirdiğimiz `AcousticCore` kütüphanesini önce birim testlerle, sonra gürültülü ve yankılı kanal simülasyonuyla test ettik. Aşağıdaki sonuçların tamamı sıfırdan yazdığımız kodların gerçek çıktılarıdır.

### 5.1 Algoritma Doğrulama Testleri
- **CRC-32:** Standart `"123456789"` testinde beklenen `0xCBF43926` değerini birebir verdi.
- **Bant Geçiren Filtre:** 18.000 Hz ve 19.500 Hz'i kayıpsıza yakın geçirirken (`-0,92 dB` ve `-0,49 dB`), 1.000 Hz gürültüyü **`-78,09 dB`** bastırdı.
- **Radix-2 FFT:** 18.000, 18.500, 19.000 ve 19.500 Hz test tonlarında en fazla **7,8 Hz** sapmayla doğru tepeyi buldu (2048 örnekte bir adım zaten 23,4 Hz).
- **Hamming(8,4):** Olası tüm 1-bit hatalarının **128/128'ini** onardı, tüm 2-bit hatalarının **448/448'ini** tespit etti.
- **Reed-Solomon (8 parite baytı):** Her hata sayısı için 200 rastgele deneme yaptık. 0, 1, 2, 3 ve 4 bayt bozulduğunda **1000/1000** oranında veriyi eksiksiz kurtardı. Kapasitesini aşan 5 bozuk bayt verildiğinde ise **200/200** oranında "onarım mümkün değil" uyarısı verdi ve tek bir sessiz hata bile geçirmedi.
- **Gürültülü + Yankılı Loopback:** 1 kHz ve 4 kHz gürültü, beyaz gürültü ve 4 ms oda yankısı eklenmiş sinyalde chirp başlangıcını yalnızca 4 örnek (0,08 ms) farkla yakalayıp paketi CRC-32 onaylı çözdü.

### 5.2 Modülasyon ve Hata Düzeltme Karşılaştırması
30 ms aktif ton süresi Goertzel algoritmasına ciddi bir gürültü bağışıklığı kazandırdı: yaptığımız denemelerde `-12 dB` ve üzerindeki gürültü seviyelerinde tüm modlar sıfır hatayla çalıştı. Farkı net görmek için çok ağır gürültü koşullarında (**-22, -19 ve -16 dB SNR** + 4 ms %20 yankı, 20 baytlık rastgele paketlerle 30'ar deneme) karşılaştırma yaptık:

| Modülasyon | Hata Düzeltme | SNR (dB) | Bit Hatası (BER) | Paket Kaybı (PER) | Ort. Onarım | Etkin Hız (bps) |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| 2-FSK | Yok | -22 | 0,06062 | %100,0 | 0,00 | 0,0 |
| 2-FSK | Yok | -19 | 0,00729 | %63,3 | 0,00 | 9,2 |
| 2-FSK | Yok | -16 | 0,00000 | %0,0 | 0,00 | 25,0 |
| 2-FSK | Hamming(8,4) | -19 | 0,00042 | %10,0 | 1,93 bit | 11,3 |
| **2-FSK** | **Reed-Solomon** | **-19** | **0,00000** | **%0,0** | **1,77 bayt** | **17,9** |
| 4-FSK | Yok | -19 | 0,01083 | %83,3 | 0,00 | 8,3 |
| 4-FSK | Hamming(8,4) | -19 | 0,00771 | %73,3 | 1,53 bit | 6,7 |
| **4-FSK** | **Reed-Solomon** | **-19** | **0,00187** | **%6,7** | **1,33 bayt** | **33,3** |
| 4-FSK | Reed-Solomon | -16 | 0,00000 | %0,0 | 0,07 bayt | 35,7 |
| 8-FSK | Yok | -16 | 0,00875 | %50,0 | 0,00 | 37,0 |
| 8-FSK | Hamming(8,4) | -16 | 0,00750 | %56,7 | 0,73 bit | 16,2 |
| **8-FSK** | **Reed-Solomon** | **-16** | **0,00146** | **%3,3** | **1,53 bayt** | **51,6** |

Bu tablodan çok net bir sonuç çıkıyor:
- **-19 dB** gürültüde **4-FSK** tek başına bırakıldığında paketlerin %83,3'ü gidiyor ama **Reed-Solomon** eklediğimizde kayıp **%6,7'ye** iniyor ve net hız 8,3 bps'den **33,3 bps'ye** çıkıyor.
- **8-FSK** daha sıkışık frekanslarla çalıştığı için gürültüde daha çabuk zorlanıyor ama -16 dB'de Reed-Solomon sayesinde paket kaybı **%50'den %3,3'e** düşüyor ve net hız **51,6 bps** oluyor.
- **Hamming(8,4)** tek tek bit hatalarında işe yarasa da veriyi iki katına çıkardığı için toplam süreyi uzatıyor; özellikle çoklu hatalarda Reed-Solomon açık ara daha verimli kaldı.

### 5.3 Gerçek Cihaz Saha Ölçümleri *(Doldurulacak Bölüm)*
> *Jüri tesliminden önce iki farklı telefonla gerçek odada ölçüm yapıp aşağıdaki tabloyu kendi sonuçlarınızla doldurabilirsiniz (uygulamadaki Laboratuvar → Deneyi Başlat → CSV butonu yardımcı olur).*

| Mesafe | Ortam | Mod / FEC | Başarılı Paket | Tekrar İstenen (NACK) | Gözlem |
| :---: | :--- | :--- | :---: | :---: | :--- |
| 0,3 m | Sessiz oda | 4-FSK / RS | — | — | Örn. tamamı ilk seferde geçti |
| 1,0 m | Normal sınıf / oda | 4-FSK / RS | — | — | — |
| 2,0 m | Yankılı koridor | 2-FSK / RS | — | — | — |

---

## 6. Sonuç ve Tartışma

Bu projede hazır bir sesli modem kütüphanesine ihtiyaç duymadan, yalnızca temel matematik ve telefonun yerleşik hoparlör/mikrofon özellikleriyle 18.000–19.500 Hz bandında çalışan güvenilir bir veri aktarım sistemi kurulabileceğini gösterdik. Hem Android hem iOS (iOS 16 dahil) üzerinde çalışan sade bir uygulama ve deney ekranı ortaya çıkardık.

Testlerimize göre günlük kullanım için en dengeli seçenek **4-FSK + Reed-Solomon**. Çok gürültülü ya da biraz daha uzak mesafelerde **2-FSK + Reed-Solomon** paket kaybını sıfıra en yakın seviyede tutuyor. Daha hızlı aktarım istendiğinde ise sessiz ortamlarda **8-FSK + Reed-Solomon** öne çıkıyor.

Elbette bazı sınırlarımız var: her telefonun hoparlörü 18–20 kHz aralığında aynı güçte ses veremiyor, çok yüksek sese çıkıldığında ise hoparlör bozulma yapıp duyulabilir ince bir vızıltı çıkarabiliyor. Ayrıca bu teknoloji büyük videoları taşımak için değil, ağın olmadığı ortamlarda şifre, anahtar, kısa mesaj ve küçük dosyalar göndermek için mantıklı.

---

## 7. Öneriler

- Farklı oda büyüklükleri ve en az 3 farklı telefon modeliyle saha ölçümleri yapılıp gerçek mesafe/başarı grafikleri eklenebilir.
- Alıcının ölçtüğü sinyal-gürültü oranı `PONG` ve `ACK_ALL` mesajlarıyla göndericiye bildirilerek, ortam sessizken otomatik `8-FSK`'ya, gürültülüyken `2-FSK`'ya geçen uyarlanabilir bir yapı eklenebilir.
- Hassas ortamlarda güvenlik katmanını güçlendirmek için aktarılan veriye gönderim öncesi uçtan uca şifreleme (ör. AES-GCM) eklenebilir.

---

## 8. Kaynaklar

1. Guri, M., Solewicz, Y., Daidakulov, A., & Elovici, Y. (2018). *Mosquito: Covert Ultrasonic Transmissions Between Two Air-Gapped Computers using Speaker-to-Speaker Communication.* IEEE European Symposium on Security and Privacy.
2. Reed, I. S., & Solomon, G. (1960). *Polynomial Codes Over Certain Finite Fields.* Journal of the Society for Industrial and Applied Mathematics, 8(2), 300–304.
3. Hamming, R. W. (1950). *Error Detecting and Error Correcting Codes.* Bell System Technical Journal, 29(2), 147–160.
4. Goertzel, G. (1958). *An Algorithm for the Evaluation of Finite Trigonometric Series.* The American Mathematical Monthly, 65(1), 34–35.
5. Cooley, J. W., & Tukey, J. W. (1965). *An Algorithm for the Machine Calculation of Complex Fourier Series.* Mathematics of Computation, 19(90), 297–301.
6. Massey, J. L. (1969). *Shift-Register Synthesis and BCH Decoding.* IEEE Transactions on Information Theory, 15(1), 122–127.
7. Harris, F. J. (1978). *On the Use of Windows for Harmonic Analysis with the Discrete Fourier Transform.* Proceedings of the IEEE, 66(1), 51–83.
