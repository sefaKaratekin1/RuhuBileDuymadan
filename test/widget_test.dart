import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruhu_bile_duymadan/audio/audio_engine_interface.dart';
import 'package:ruhu_bile_duymadan/main.dart';

class _FakeAudioBridge implements AudioBridgeInterface {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();

  @override
  Future<String> getDeviceName() async => 'Test Telefon';

  @override
  Stream<Uint8List> get pcmStream => _controller.stream;

  @override
  Future<PickedFileData?> pickFile() async => null;

  @override
  Future<void> playPcm(Uint8List pcmBytes, {int sampleRate = 48000}) async {}

  @override
  Future<bool> requestMicrophonePermission() async => true;

  @override
  Future<String> saveFile({
    required String name,
    required Uint8List bytes,
  }) async =>
      '/tmp/$name';

  @override
  Future<bool> startListening() async => true;

  @override
  Future<void> stopListening() async {}
}

void main() {
  testWidgets('Ana ekran sade butonları ve durum etiketini gösterir',
      (WidgetTester tester) async {
    final bridge = _FakeAudioBridge();
    await tester.pumpWidget(
      RuhuBileDuymadanApp(audioBridge: bridge, autoListen: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bağlı değil'), findsOneWidget);
    expect(find.text('Ping At'), findsOneWidget);
    expect(find.text('Mesaj Gönder'), findsOneWidget);
    expect(find.text('Dosya Gönder'), findsOneWidget);
  });
}
