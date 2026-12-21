import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'audio_engine_interface.dart';

/// Android (Kotlin) ve iOS (Swift) ile MethodChannel/EventChannel üzerinden
/// haberleşen yerel 48 kHz ses ve dosya köprüsü.
class NativeAudioBridge implements AudioBridgeInterface {
  static const String methodChannelName = 'com.ruhubileduymadan/audio';
  static const String eventChannelName = 'com.ruhubileduymadan/audio_stream';

  final MethodChannel _methodChannel = const MethodChannel(methodChannelName);
  final EventChannel _eventChannel = const EventChannel(eventChannelName);

  Stream<Uint8List>? _cachedStream;

  @override
  Future<bool> requestMicrophonePermission() async {
    final granted =
        await _methodChannel.invokeMethod<bool>('requestMicrophonePermission');
    return granted ?? false;
  }

  @override
  Future<String> getDeviceName() async {
    final name = await _methodChannel.invokeMethod<String>('getDeviceName');
    if (name == null || name.trim().isEmpty) {
      return 'Telefon';
    }
    return name.trim();
  }

  @override
  Future<bool> startListening() async {
    final started = await _methodChannel.invokeMethod<bool>('startListening');
    return started ?? false;
  }

  @override
  Future<void> stopListening() async {
    await _methodChannel.invokeMethod<void>('stopListening');
  }

  @override
  Future<void> playPcm(Uint8List pcmBytes, {int sampleRate = 48000}) async {
    await _methodChannel.invokeMethod<bool>('playPcm', <String, dynamic>{
      'pcmBytes': pcmBytes,
      'sampleRate': sampleRate,
    });
  }

  @override
  Stream<Uint8List> get pcmStream {
    _cachedStream ??= _eventChannel.receiveBroadcastStream().map((dynamic event) {
      if (event is Uint8List) return event;
      if (event is List<int>) return Uint8List.fromList(event);
      return Uint8List(0);
    }).where((chunk) => chunk.isNotEmpty);
    return _cachedStream!;
  }

  @override
  Future<PickedFileData?> pickFile() async {
    final result =
        await _methodChannel.invokeMapMethod<String, dynamic>('pickFile');
    if (result == null) return null;

    final name = result['name'] as String?;
    final rawBytes = result['bytes'];
    Uint8List? bytes;
    if (rawBytes is Uint8List) {
      bytes = rawBytes;
    } else if (rawBytes is List<int>) {
      bytes = Uint8List.fromList(rawBytes);
    }

    if (name == null || bytes == null) return null;
    return PickedFileData(name: name, bytes: bytes);
  }

  @override
  Future<String> saveFile({
    required String name,
    required Uint8List bytes,
  }) async {
    final location = await _methodChannel.invokeMethod<String>(
      'saveFile',
      <String, dynamic>{
        'name': name,
        'bytes': bytes,
      },
    );
    return location ?? name;
  }
}
