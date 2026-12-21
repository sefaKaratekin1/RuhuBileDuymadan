// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'audio/audio_bridge.dart';
import 'audio/audio_engine_interface.dart';
import 'controller/transfer_controller.dart';
import 'ui/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(RuhuBileDuymadanApp(audioBridge: NativeAudioBridge()));
}

/// Ruhu Bile Duymadan — yüksek frekanslı ses üzerinden metin ve dosya aktarımı.
class RuhuBileDuymadanApp extends StatefulWidget {
  final AudioBridgeInterface audioBridge;
  final bool autoListen;

  const RuhuBileDuymadanApp({
    super.key,
    required this.audioBridge,
    this.autoListen = true,
  });

  @override
  State<RuhuBileDuymadanApp> createState() => _RuhuBileDuymadanAppState();
}

class _RuhuBileDuymadanAppState extends State<RuhuBileDuymadanApp> {
  late final TransferController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TransferController(audioBridge: widget.audioBridge);
    _controller.initialize(autoListen: widget.autoListen);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ruhu Bile Duymadan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.dark,
        ),
      ),
      home: HomeScreen(controller: _controller),
    );
  }
}
