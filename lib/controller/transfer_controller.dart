import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../acoustic_core/acoustic_core.dart';
import '../audio/audio_engine_interface.dart';
import '../protocol/arq_session.dart';
import '../protocol/meta_payload.dart';

/// Arayüzde gösterilen mesaj / dosya aktarımı / sistem kaydı.
class FeedItem {
  final TransferDirection? direction;
  final TransferKind? kind;
  final String title;
  final String body;
  final DateTime timestamp;
  final bool? checksumVerified;
  final String? sha256Short;
  final String? savedPath;
  final int retransmittedCount;
  final int fecRepairedErrors;

  const FeedItem({
    this.direction,
    this.kind,
    required this.title,
    required this.body,
    required this.timestamp,
    this.checksumVerified,
    this.sha256Short,
    this.savedPath,
    this.retransmittedCount = 0,
    this.fecRepairedErrors = 0,
  });

  bool get isSystem => direction == null;
}

/// AcousticCore DSP motoru, FEC telemetrisi, ARQ oturumu ve platform ses
/// köprüsünü arayüze bağlayan kontrolcü.
class TransferController extends ChangeNotifier {
  final AudioBridgeInterface _audioBridge;

  AcousticConfig _acousticConfig = const AcousticConfig();
  late AcousticModulator _modulator;
  late AcousticDemodulator _demodulator;

  ArqSession? _session;
  StreamSubscription<Uint8List>? _pcmSubscription;

  String _deviceName = 'Telefon';
  PeerConnectionState _connectionState = PeerConnectionState.disconnected;
  String? _peerName;
  bool _isListening = false;
  bool _isTransmitting = false;
  bool _initialized = false;
  String? _statusMessage;

  SpectrumSnapshot? _latestSpectrum;
  int _totalFecRepairs = 0;
  int _pendingRxFecRepairs = 0;
  double _lastSnrRatio = 0.0;
  double _lastChirpCorrelation = 0.0;
  int _leakageAlertCount = 0;
  DateTime _lastSpectrumUiNotify = DateTime.fromMillisecondsSinceEpoch(0);

  TransferProgressEvent? _activeTransfer;
  final List<FeedItem> _items = <FeedItem>[];

  TransferController({
    required AudioBridgeInterface audioBridge,
    AcousticConfig initialConfig = const AcousticConfig(),
  })  : _audioBridge = audioBridge,
        _acousticConfig = initialConfig {
    _rebuildAcousticEngines();
  }

  AcousticConfig get acousticConfig => _acousticConfig;
  String get deviceName => _deviceName;
  PeerConnectionState get connectionState => _connectionState;
  String? get peerName => _peerName;
  bool get isListening => _isListening;
  bool get isTransmitting => _isTransmitting;
  bool get isBusy => _isTransmitting || (_session?.isSending ?? false);
  String? get statusMessage => _statusMessage;
  TransferProgressEvent? get activeTransfer => _activeTransfer;
  List<FeedItem> get items => List.unmodifiable(_items);

  SpectrumSnapshot? get latestSpectrum => _latestSpectrum;
  int get totalFecRepairs => _totalFecRepairs;
  double get lastSnrRatio => _lastSnrRatio;
  double get lastChirpCorrelation => _lastChirpCorrelation;
  int get leakageAlertCount => _leakageAlertCount;

  /// Üst bardaki bağlantı durum metni.
  String get connectionLabel {
    switch (_connectionState) {
      case PeerConnectionState.disconnected:
        return 'Bağlı değil';
      case PeerConnectionState.searching:
        return 'Cihaz aranıyor...';
      case PeerConnectionState.connected:
        return 'Bağlandı: ${_peerName ?? 'Cihaz'}';
    }
  }

  void _rebuildAcousticEngines() {
    _modulator = AcousticModulator(config: _acousticConfig);
    _demodulator = AcousticDemodulator(
      config: _acousticConfig,
      onFrameDecoded: _handleDecodedFrame,
      onSpectrumUpdated: _handleSpectrumUpdate,
    );
  }

  void _handleDecodedFrame(DecodedFrameEvent event) {
    _lastSnrRatio = event.averageSnr;
    _lastChirpCorrelation = event.chirpCorrelation;
    if (event.fecCorrectedErrors > 0 || event.headerLengthBitsRepaired > 0) {
      final repaired = event.fecCorrectedErrors + event.headerLengthBitsRepaired;
      _totalFecRepairs += repaired;
      _pendingRxFecRepairs += repaired;
    }
    _session?.handleDecodeResult(event.result);
  }

  void _handleSpectrumUpdate(SpectrumSnapshot snapshot) {
    _latestSpectrum = snapshot;
    if (snapshot.ultrasonicActivityDetected) {
      _leakageAlertCount++;
    }
    // Arayüzü yormamak için spektrum bildirimini ~12 Hz ile sınırla.
    final now = DateTime.now();
    if (now.difference(_lastSpectrumUiNotify).inMilliseconds >= 80) {
      _lastSpectrumUiNotify = now;
      notifyListeners();
    }
  }

  /// Modülasyon (2/4/8-FSK) ve FEC (Reed-Solomon / Hamming(8,4) / Kapalı)
  /// ayarlarını canlı olarak değiştirir.
  void updateAcousticConfig({
    ModulationScheme? modulation,
    FecMode? fecMode,
  }) {
    final next = _acousticConfig.copyWith(
      modulation: modulation,
      fecMode: fecMode,
    );
    if (next.modulation == _acousticConfig.modulation &&
        next.fecMode == _acousticConfig.fecMode) {
      return;
    }
    _acousticConfig = next;
    _rebuildAcousticEngines();
    _statusMessage = 'Profil güncellendi: ${next.profileLabel}';
    notifyListeners();
  }

  /// Kontrolcüyü başlatır, cihaz adını alır ve otomatik dinlemeyi açar.
  Future<void> initialize({bool autoListen = true}) async {
    if (_initialized) return;
    _initialized = true;

    try {
      _deviceName = await _audioBridge.getDeviceName();
    } catch (_) {
      _deviceName = 'Telefon';
    }

    _session = ArqSession(
      deviceName: _deviceName,
      transmitFrame: _transmitFrameHalfDuplex,
      onConnectionChanged: (state, peer) {
        _connectionState = state;
        _peerName = peer;
        notifyListeners();
      },
      onProgress: (event) {
        _activeTransfer = event;
        notifyListeners();
      },
      onTransferCompleted: _handleTransferCompleted,
      onLog: (msg) {
        _statusMessage = msg;
        notifyListeners();
      },
    );

    notifyListeners();

    if (autoListen) {
      await startListening();
    }
  }

  /// Mikrofon izni isteyip 48 kHz dinleme modunu başlatır.
  Future<void> startListening() async {
    if (_isListening) return;

    final granted = await _audioBridge.requestMicrophonePermission();
    if (!granted) {
      _addSystemItem('Mikrofon izni verilmedi. Dinleme başlatılamadı.');
      return;
    }

    await _pcmSubscription?.cancel();
    _demodulator.reset();
    _pcmSubscription = _audioBridge.pcmStream.listen(
      (chunk) {
        if (!_isTransmitting) {
          _demodulator.processPcmBytes(chunk);
        }
      },
      onError: (Object err) {
        _statusMessage = 'Mikrofon hatası: $err';
        notifyListeners();
      },
    );

    try {
      final started = await _audioBridge.startListening();
      _isListening = started;
      _statusMessage = started
          ? 'Dinleniyor (${_acousticConfig.profileLabel} @ 48 kHz)'
          : 'Mikrofon başlatılamadı.';
    } catch (e) {
      _isListening = false;
      _statusMessage = 'Dinleme hatası: $e';
    }
    notifyListeners();
  }

  /// Dinleme modunu kapatır.
  Future<void> stopListening() async {
    if (!_isListening) return;
    _isListening = false;
    await _pcmSubscription?.cancel();
    _pcmSubscription = null;
    try {
      await _audioBridge.stopListening();
    } catch (_) {}
    _statusMessage = 'Dinleme durduruldu.';
    notifyListeners();
  }

  /// Dinleme modunu açıp kapatır.
  Future<void> toggleListening() async {
    if (_isListening) {
      await stopListening();
    } else {
      await startListening();
    }
  }

  /// Yakındaki cihazları keşfetmek için `PING` sinyali gönderir.
  Future<void> pingDevices() async {
    if (_session == null) await initialize(autoListen: false);
    if (!_isListening) {
      await startListening();
    }
    await _session!.sendPing();
  }

  /// Metin mesajını yüksek frekanslı ses dalgalarıyla gönderir.
  Future<void> sendTextMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (_session == null) await initialize(autoListen: false);
    if (!_isListening) {
      await startListening();
    }
    await _session!.sendText(trimmed);
  }

  /// Cihazdan dosya seçip SHA-256 doğrulamalı olarak gönderir.
  Future<void> pickAndSendFile() async {
    if (_session == null) await initialize(autoListen: false);
    try {
      final picked = await _audioBridge.pickFile();
      if (picked == null) return;

      if (!_isListening) {
        await startListening();
      }
      _addSystemItem(
        'Dosya gönderimi başlatıldı: ${picked.name} (${_formatBytes(picked.bytes.length)})',
      );
      await _session!.sendFile(fileName: picked.name, bytes: picked.bytes);
    } catch (e) {
      _addSystemItem('Dosya seçilemedi: $e');
    }
  }

  /// Deneysel BER/SNR benchmark sonuçlarını CSV olarak cihaza kaydeder.
  Future<String> exportBenchmarkCsv(String csvContent) {
    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return _audioBridge.saveFile(
      name: 'acoustic_core_benchmark_$stamp.csv',
      bytes: bytes,
    );
  }

  /// Yarı-çift yönlü (half-duplex) iletim.
  Future<void> _transmitFrameHalfDuplex(Uint8List frameBytes) async {
    final pcm16 = _modulator.modulateFrame(frameBytes);
    final pcmBytes = AcousticModulator.int16ToPcmBytes(pcm16);

    final wasListening = _isListening;
    _isTransmitting = true;
    notifyListeners();

    try {
      if (wasListening) {
        await _audioBridge.stopListening();
      }
      await _audioBridge.playPcm(pcmBytes, sampleRate: AcousticConfig.sampleRate);
    } finally {
      _demodulator.reset();
      _isTransmitting = false;
      if (wasListening && _isListening) {
        try {
          await _audioBridge.startListening();
        } catch (_) {}
      }
      notifyListeners();
    }
  }

  Future<void> _handleTransferCompleted(CompletedTransferEvent event) async {
    final shortHash = event.sha256Hex.length >= 12
        ? event.sha256Hex.substring(0, 12)
        : event.sha256Hex;

    String? savedPath;
    if (event.direction == TransferDirection.incoming &&
        event.kind == TransferKind.file &&
        event.checksumVerified) {
      try {
        savedPath = await _audioBridge.saveFile(
          name: event.name,
          bytes: event.data,
        );
      } catch (e) {
        _statusMessage = 'Dosya kaydedilemedi: $e';
      }
    }

    final repaired =
        event.direction == TransferDirection.incoming ? _pendingRxFecRepairs : 0;
    if (event.direction == TransferDirection.incoming) {
      _pendingRxFecRepairs = 0;
    }

    final body = event.kind == TransferKind.text
        ? utf8.decode(event.data, allowMalformed: true)
        : '${event.name} (${_formatBytes(event.data.length)})';

    final title = event.kind == TransferKind.text
        ? (event.direction == TransferDirection.outgoing
            ? 'Gönderilen Mesaj'
            : 'Alınan Mesaj')
        : (event.direction == TransferDirection.outgoing
            ? 'Gönderilen Dosya'
            : 'Alınan Dosya');

    _items.insert(
      0,
      FeedItem(
        direction: event.direction,
        kind: event.kind,
        title: title,
        body: body,
        timestamp: DateTime.now(),
        checksumVerified: event.checksumVerified,
        sha256Short: shortHash,
        savedPath: savedPath,
        retransmittedCount: event.retransmittedCount,
        fecRepairedErrors: repaired,
      ),
    );
    notifyListeners();
  }

  void _addSystemItem(String message) {
    _items.insert(
      0,
      FeedItem(
        title: 'Sistem',
        body: message,
        timestamp: DateTime.now(),
      ),
    );
    notifyListeners();
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  void dispose() {
    _pcmSubscription?.cancel();
    _session?.dispose();
    _audioBridge.stopListening();
    super.dispose();
  }
}
