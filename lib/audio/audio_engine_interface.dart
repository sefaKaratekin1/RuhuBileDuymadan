import 'dart:typed_data';

/// Yerel cihazdan seçilen dosya bilgisi.
class PickedFileData {
  final String name;
  final Uint8List bytes;

  const PickedFileData({
    required this.name,
    required this.bytes,
  });
}

/// Platform bağımsız 48 kHz ham ses ve dosya erişim arayüzü.
///
/// Birim ve widget testlerinde sahte (mock) implementasyonlarla
/// kolayca değiştirilebilir.
abstract class AudioBridgeInterface {
  /// Mikrofon çalışma zamanı iznini ister.
  Future<bool> requestMicrophonePermission();

  /// Ekranda ve PING/PONG paketlerinde kullanılacak cihaz adını döndürür.
  Future<String> getDeviceName();

  /// 48 kHz mono PCM16 ham mikrofon dinlemeyi başlatır.
  Future<bool> startListening();

  /// Mikrofon dinlemeyi durdurur.
  Future<void> stopListening();

  /// 48 kHz mono little-endian PCM16 verisini hoparlörden oynatır.
  Future<void> playPcm(Uint8List pcmBytes, {int sampleRate = 48000});

  /// Mikrofondan gelen ham PCM16 bayt blokları akışı.
  Stream<Uint8List> get pcmStream;

  /// Kullanıcıya sistem dosya seçicisini açar. İptal edilirse `null` döner.
  Future<PickedFileData?> pickFile();

  /// Alınan dosyayı cihaza kaydeder ve okunabilir konum/yol bilgisini döndürür.
  Future<String> saveFile({required String name, required Uint8List bytes});
}
