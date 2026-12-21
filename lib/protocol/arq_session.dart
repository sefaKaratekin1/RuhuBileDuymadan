import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'meta_payload.dart';
import 'packet.dart';

/// Bağlantı durumu.
enum PeerConnectionState {
  disconnected,
  searching,
  connected,
}

/// Aktarım yönü.
enum TransferDirection {
  outgoing,
  incoming,
}

/// Aktif aktarım ilerleme bilgisi.
class TransferProgressEvent {
  final TransferDirection direction;
  final TransferKind kind;
  final String name;
  final int completedPackets;
  final int totalPackets;
  final String statusText;
  final bool? checksumOk;

  const TransferProgressEvent({
    required this.direction,
    required this.kind,
    required this.name,
    required this.completedPackets,
    required this.totalPackets,
    required this.statusText,
    this.checksumOk,
  });

  double get progress =>
      totalPackets <= 0 ? 0.0 : (completedPackets / totalPackets).clamp(0.0, 1.0);
}

/// Tamamlanan gelen veya giden aktarım kaydı.
class CompletedTransferEvent {
  final TransferDirection direction;
  final TransferKind kind;
  final String name;
  final Uint8List data;
  final String sha256Hex;
  final bool checksumVerified;
  final int retransmittedCount;

  const CompletedTransferEvent({
    required this.direction,
    required this.kind,
    required this.name,
    required this.data,
    required this.sha256Hex,
    required this.checksumVerified,
    this.retransmittedCount = 0,
  });
}

/// Eşleşme, paketleme, CRC-32 kontrolü, SHA-256 doğrulaması ve seçici ARQ
/// (NACK / ACK_ALL) akışını yöneten durum makinesi.
class ArqSession {
  final String deviceName;
  final Future<void> Function(Uint8List frameBytes) transmitFrame;
  final void Function(PeerConnectionState state, String? peerName)
      onConnectionChanged;
  final void Function(TransferProgressEvent event) onProgress;
  final void Function(CompletedTransferEvent event) onTransferCompleted;
  final void Function(String message) onLog;

  /// Her `DATA` paketinde taşınacak ham veri boyutu (bayt).
  final int chunkSize;

  /// Maksimum NACK/tekrar gönderim turu.
  final int maxArqRounds;

  /// Gönderici-alıcı yön değişimi (turn-around) bekleme süresi.
  final Duration turnAroundDelay;

  /// Ping cevap zaman aşımı.
  final Duration pingTimeout;

  /// Göndericinin ACK_ALL / NACK bekleme süresi.
  final Duration arqWaitTimeout;

  /// Alıcının eksik paketleri raporlamadan önce bekleyeceği sessizlik süresi.
  final Duration rxInactivityTimeout;

  PeerConnectionState _connectionState = PeerConnectionState.disconnected;
  String? _peerName;

  PeerConnectionState get connectionState => _connectionState;
  String? get peerName => _peerName;

  // Ping / Pong bekleyicisi
  Completer<String?>? _pongCompleter;
  Timer? _pingTimer;

  // Gönderici durumu
  bool _isSending = false;
  Completer<_TxFeedback?>? _txFeedbackCompleter;
  Timer? _txFeedbackTimer;

  // Alıcı durumu
  MetaPayload? _rxMeta;
  final Map<int, Uint8List> _rxChunks = <int, Uint8List>{};
  int _rxNackRounds = 0;
  Timer? _rxInactivityTimer;

  bool _disposed = false;

  ArqSession({
    required this.deviceName,
    required this.transmitFrame,
    required this.onConnectionChanged,
    required this.onProgress,
    required this.onTransferCompleted,
    required this.onLog,
    this.chunkSize = 24,
    this.maxArqRounds = 5,
    this.turnAroundDelay = const Duration(milliseconds: 400),
    this.pingTimeout = const Duration(seconds: 12),
    this.arqWaitTimeout = const Duration(seconds: 18),
    this.rxInactivityTimeout = const Duration(seconds: 14),
  });

  bool get isSending => _isSending;

  void _setConnection(PeerConnectionState state, String? peer) {
    _connectionState = state;
    _peerName = peer;
    onConnectionChanged(state, peer);
  }

  /// Çevreyi aramak için `PING` paketi gönderir ve `PONG` bekler.
  Future<String?> sendPing() async {
    if (_disposed || _isSending) return null;

    _pingTimer?.cancel();
    _pongCompleter?.complete(null);
    final completer = Completer<String?>();
    _pongCompleter = completer;

    _setConnection(PeerConnectionState.searching, null);
    onLog('Ping sinyali gönderiliyor...');

    final payload = _encodeDeviceName(deviceName);
    final packet = AcousticPacket(
      type: PacketType.ping,
      packetNo: 0,
      totalPackets: 1,
      payload: payload,
    );

    await transmitFrame(PacketCodec.encode(packet));

    _pingTimer = Timer(pingTimeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
        if (_connectionState == PeerConnectionState.searching) {
          _setConnection(PeerConnectionState.disconnected, null);
          onLog('Ping zaman aşımına uğradı, cihaz bulunamadı.');
        }
      }
    });

    return completer.future;
  }

  /// Kısa metin mesajını akustik kanal üzerinden SHA-256 korumalı olarak gönderir.
  Future<bool> sendText(String text) {
    final bytes = Uint8List.fromList(utf8.encode(text));
    return _sendPayload(
      kind: TransferKind.text,
      name: 'Mesaj',
      data: bytes,
    );
  }

  /// Seçilen dosyayı parçalayarak ve SHA-256 doğrulamalı olarak gönderir.
  Future<bool> sendFile({
    required String fileName,
    required Uint8List bytes,
  }) {
    return _sendPayload(
      kind: TransferKind.file,
      name: fileName,
      data: bytes,
    );
  }

  Future<bool> _sendPayload({
    required TransferKind kind,
    required String name,
    required Uint8List data,
  }) async {
    if (_disposed || _isSending) return false;
    _isSending = true;

    try {
      final chunks = _splitChunks(data, chunkSize);
      final totalPackets = chunks.length;
      final meta = MetaPayload.fromData(
        kind: kind,
        fileName: name,
        data: data,
        totalPackets: totalPackets,
      );

      onProgress(TransferProgressEvent(
        direction: TransferDirection.outgoing,
        kind: kind,
        name: name,
        completedPackets: 0,
        totalPackets: totalPackets,
        statusText: 'META paketi gönderiliyor...',
      ));

      // 1. META paketini gönder.
      final metaPacket = AcousticPacket(
        type: PacketType.meta,
        packetNo: 0,
        totalPackets: totalPackets,
        payload: meta.encode(),
      );
      await transmitFrame(PacketCodec.encode(metaPacket));

      // 2. Tüm DATA paketlerini sırayla gönder.
      var toSend = List<int>.generate(totalPackets, (i) => i);
      var sentSet = <int>{};
      var retransmitted = 0;

      for (int round = 0; round <= maxArqRounds; round++) {
        // Yanıt dinleyicisini paketleri göndermeden önce hazırla ki anında gelen
        // NACK / ACK_ALL paketleri (ve loopback testleri) asla kaçırılmasın.
        final feedbackCompleter = Completer<_TxFeedback?>();
        _txFeedbackCompleter = feedbackCompleter;

        for (final idx in toSend) {
          if (_disposed) return false;
          if (round > 0) retransmitted++;

          final dataPacket = AcousticPacket(
            type: PacketType.data,
            packetNo: idx,
            totalPackets: totalPackets,
            payload: chunks[idx],
          );
          await transmitFrame(PacketCodec.encode(dataPacket));
          sentSet.add(idx);

          onProgress(TransferProgressEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            completedPackets: sentSet.length,
            totalPackets: totalPackets,
            statusText: round == 0
                ? 'Gönderiliyor (${sentSet.length}/$totalPackets)...'
                : 'Eksik paket tekrar gönderiliyor (#${idx + 1})...',
          ));
        }

        // 3. Alıcıdan ACK_ALL veya NACK bekle.
        final feedback = await _awaitTxFeedback(feedbackCompleter);
        if (feedback == null) {
          onLog('Alıcıdan yanıt alınamadı (zaman aşımı).');
          onProgress(TransferProgressEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            completedPackets: sentSet.length,
            totalPackets: totalPackets,
            statusText: 'Yanıt alınamadı (zaman aşımı)',
            checksumOk: false,
          ));
          onTransferCompleted(CompletedTransferEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            data: data,
            sha256Hex: meta.sha256Hex,
            checksumVerified: false,
            retransmittedCount: retransmitted,
          ));
          return false;
        }

        if (feedback.type == PacketType.ackAll) {
          final verified = feedback.ackOk;
          onProgress(TransferProgressEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            completedPackets: totalPackets,
            totalPackets: totalPackets,
            statusText: verified
                ? 'Tamamlandı (SHA-256 doğrulandı)'
                : 'Tamamlandı (SHA-256 başarısız)',
            checksumOk: verified,
          ));
          onTransferCompleted(CompletedTransferEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            data: data,
            sha256Hex: meta.sha256Hex,
            checksumVerified: verified,
            retransmittedCount: retransmitted,
          ));
          return verified;
        }

        // NACK alındı: yalnızca eksik paket numaralarını tekrar gönder.
        final missing = feedback.missingPackets
            .where((i) => i >= 0 && i < totalPackets)
            .toSet()
            .toList()
          ..sort();

        if (missing.isEmpty) {
          onProgress(TransferProgressEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            completedPackets: totalPackets,
            totalPackets: totalPackets,
            statusText: 'Tamamlandı',
            checksumOk: true,
          ));
          onTransferCompleted(CompletedTransferEvent(
            direction: TransferDirection.outgoing,
            kind: kind,
            name: name,
            data: data,
            sha256Hex: meta.sha256Hex,
            checksumVerified: true,
            retransmittedCount: retransmitted,
          ));
          return true;
        }

        onLog('NACK alındı (${missing.length} eksik paket tekrar yollanıyor).');
        toSend = missing;
        if (turnAroundDelay > Duration.zero) {
          await Future<void>.delayed(turnAroundDelay);
        }
      }

      onLog('Maksimum tekrar sayısına ulaşıldı.');
      onTransferCompleted(CompletedTransferEvent(
        direction: TransferDirection.outgoing,
        kind: kind,
        name: name,
        data: data,
        sha256Hex: meta.sha256Hex,
        checksumVerified: false,
        retransmittedCount: retransmitted,
      ));
      return false;
    } finally {
      _isSending = false;
      _txFeedbackTimer?.cancel();
      _txFeedbackCompleter = null;
    }
  }

  Future<_TxFeedback?> _awaitTxFeedback(Completer<_TxFeedback?> completer) {
    _txFeedbackTimer?.cancel();
    if (completer.isCompleted) {
      return completer.future;
    }
    _txFeedbackTimer = Timer(arqWaitTimeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });
    return completer.future;
  }

  /// Demodülatörden gelen her çözülmüş çerçeveyi işler.
  Future<void> handleDecodeResult(PacketDecodeResult result) async {
    if (_disposed) return;

    if (!result.isValid || result.packet == null) {
      onLog('Bozuk paket atıldı: ${result.error ?? 'CRC-32 hatası'}');
      // Aktif bir alım varsa zaman aşımı sayacını sıfırlama ki eksik paketler NACK istesin.
      return;
    }

    final packet = result.packet!;
    switch (packet.type) {
      case PacketType.ping:
        final remoteName = _decodeDeviceName(packet.payload);
        _setConnection(PeerConnectionState.connected, remoteName);
        onLog('Ping alındı ($remoteName), Pong yanıtı gönderiliyor...');
        if (turnAroundDelay > Duration.zero) {
          await Future<void>.delayed(turnAroundDelay);
        }
        if (!_disposed && !_isSending) {
          final pong = AcousticPacket(
            type: PacketType.pong,
            packetNo: 0,
            totalPackets: 1,
            payload: _encodeDeviceName(deviceName),
          );
          await transmitFrame(PacketCodec.encode(pong));
        }
        break;

      case PacketType.pong:
        final remoteName = _decodeDeviceName(packet.payload);
        _pingTimer?.cancel();
        _setConnection(PeerConnectionState.connected, remoteName);
        onLog('Bağlandı: $remoteName');
        if (_pongCompleter != null && !_pongCompleter!.isCompleted) {
          _pongCompleter!.complete(remoteName);
        }
        break;

      case PacketType.meta:
        final meta = MetaPayload.decode(packet.payload);
        if (meta == null) {
          onLog('Geçersiz META paketi.');
          return;
        }
        _rxMeta = meta;
        _rxChunks.clear();
        _rxNackRounds = 0;
        onLog('Yeni aktarım başladı: ${meta.fileName} '
            '(${meta.fileSize} bayt, ${meta.totalPackets} paket)');
        onProgress(TransferProgressEvent(
          direction: TransferDirection.incoming,
          kind: meta.kind,
          name: meta.fileName,
          completedPackets: 0,
          totalPackets: meta.totalPackets,
          statusText: 'Alınıyor (0/${meta.totalPackets})...',
        ));
        if (meta.totalPackets == 0) {
          await _finalizeIncomingTransfer();
        } else {
          _restartRxInactivityTimer();
        }
        break;

      case PacketType.data:
        final meta = _rxMeta;
        if (meta == null) {
          onLog('META olmadan DATA paketi alındı (#${packet.packetNo}).');
          return;
        }
        if (packet.packetNo >= meta.totalPackets) return;

        _rxChunks[packet.packetNo] = packet.payload;
        onProgress(TransferProgressEvent(
          direction: TransferDirection.incoming,
          kind: meta.kind,
          name: meta.fileName,
          completedPackets: _rxChunks.length,
          totalPackets: meta.totalPackets,
          statusText: 'Alınıyor (${_rxChunks.length}/${meta.totalPackets})...',
        ));

        if (_rxChunks.length == meta.totalPackets) {
          _rxInactivityTimer?.cancel();
          await _finalizeIncomingTransfer();
        } else if (packet.packetNo == meta.totalPackets - 1) {
          // Son paket geldi ama arada eksikler var: hemen NACK iste.
          _rxInactivityTimer?.cancel();
          await _sendMissingNackIfNeeded();
        } else {
          _restartRxInactivityTimer();
        }
        break;

      case PacketType.nack:
        final missing = PacketCodec.decodeNackPayload(packet.payload);
        _txFeedbackTimer?.cancel();
        if (_txFeedbackCompleter != null && !_txFeedbackCompleter!.isCompleted) {
          _txFeedbackCompleter!.complete(
            _TxFeedback(type: PacketType.nack, missingPackets: missing),
          );
        }
        break;

      case PacketType.ackAll:
        final ok = packet.payload.isEmpty ? true : packet.payload[0] == 1;
        _txFeedbackTimer?.cancel();
        if (_txFeedbackCompleter != null && !_txFeedbackCompleter!.isCompleted) {
          _txFeedbackCompleter!.complete(
            _TxFeedback(type: PacketType.ackAll, ackOk: ok),
          );
        }
        break;
    }
  }

  void _restartRxInactivityTimer() {
    _rxInactivityTimer?.cancel();
    _rxInactivityTimer = Timer(rxInactivityTimeout, () {
      _sendMissingNackIfNeeded();
    });
  }

  Future<void> _sendMissingNackIfNeeded() async {
    final meta = _rxMeta;
    if (_disposed || meta == null) return;

    final missing = <int>[];
    for (int i = 0; i < meta.totalPackets; i++) {
      if (!_rxChunks.containsKey(i)) {
        missing.add(i);
      }
    }

    if (missing.isEmpty) {
      await _finalizeIncomingTransfer();
      return;
    }

    if (_rxNackRounds >= maxArqRounds) {
      onLog('Eksik paketler kurtarılamadı (${missing.length} paket eksik).');
      onProgress(TransferProgressEvent(
        direction: TransferDirection.incoming,
        kind: meta.kind,
        name: meta.fileName,
        completedPackets: _rxChunks.length,
        totalPackets: meta.totalPackets,
        statusText: 'Başarısız (eksik paketler)',
        checksumOk: false,
      ));
      _rxMeta = null;
      _rxChunks.clear();
      return;
    }

    _rxNackRounds++;
    onLog('NACK gönderiliyor (${missing.length} eksik paket isteniyor)...');
    if (turnAroundDelay > Duration.zero) {
      await Future<void>.delayed(turnAroundDelay);
    }
    if (_disposed) return;

    final nack = AcousticPacket(
      type: PacketType.nack,
      packetNo: _rxNackRounds,
      totalPackets: meta.totalPackets,
      payload: PacketCodec.encodeNackPayload(missing),
    );
    await transmitFrame(PacketCodec.encode(nack));
    _restartRxInactivityTimer();
  }

  Future<void> _finalizeIncomingTransfer() async {
    final meta = _rxMeta;
    if (meta == null) return;

    final builder = BytesBuilder(copy: false);
    for (int i = 0; i < meta.totalPackets; i++) {
      final part = _rxChunks[i];
      if (part != null) builder.add(part);
    }
    final assembled = builder.takeBytes();
    final verified = meta.verifyData(assembled);

    onLog(verified
        ? 'Tüm paketler alındı ve SHA-256 doğrulandı.'
        : 'Tüm paketler alındı fakat SHA-256 başarısız!');

    onProgress(TransferProgressEvent(
      direction: TransferDirection.incoming,
      kind: meta.kind,
      name: meta.fileName,
      completedPackets: meta.totalPackets,
      totalPackets: meta.totalPackets,
      statusText: verified
          ? 'Tamamlandı (SHA-256 doğrulandı)'
          : 'Tamamlandı (SHA-256 başarısız)',
      checksumOk: verified,
    ));

    onTransferCompleted(CompletedTransferEvent(
      direction: TransferDirection.incoming,
      kind: meta.kind,
      name: meta.fileName,
      data: assembled,
      sha256Hex: meta.sha256Hex,
      checksumVerified: verified,
    ));

    _rxMeta = null;
    _rxChunks.clear();

    if (turnAroundDelay > Duration.zero) {
      await Future<void>.delayed(turnAroundDelay);
    }
    if (_disposed) return;

    final ack = AcousticPacket(
      type: PacketType.ackAll,
      packetNo: 0,
      totalPackets: meta.totalPackets,
      payload: Uint8List.fromList([verified ? 1 : 0]),
    );
    await transmitFrame(PacketCodec.encode(ack));
  }

  List<Uint8List> _splitChunks(Uint8List data, int size) {
    if (data.isEmpty) return <Uint8List>[Uint8List(0)];
    final chunks = <Uint8List>[];
    for (int offset = 0; offset < data.length; offset += size) {
      final end = (offset + size < data.length) ? offset + size : data.length;
      chunks.add(Uint8List.fromList(data.sublist(offset, end)));
    }
    return chunks;
  }

  Uint8List _encodeDeviceName(String name) {
    final encoded = utf8.encode(name.trim().isEmpty ? 'Telefon' : name.trim());
    return Uint8List.fromList(
      encoded.length > 32 ? encoded.sublist(0, 32) : encoded,
    );
  }

  String _decodeDeviceName(Uint8List payload) {
    if (payload.isEmpty) return 'Bilinmeyen Cihaz';
    final decoded = utf8.decode(payload, allowMalformed: true).trim();
    return decoded.isEmpty ? 'Bilinmeyen Cihaz' : decoded;
  }

  void dispose() {
    _disposed = true;
    _pingTimer?.cancel();
    _txFeedbackTimer?.cancel();
    _rxInactivityTimer?.cancel();
    if (_pongCompleter != null && !_pongCompleter!.isCompleted) {
      _pongCompleter!.complete(null);
    }
    if (_txFeedbackCompleter != null && !_txFeedbackCompleter!.isCompleted) {
      _txFeedbackCompleter!.complete(null);
    }
  }
}

class _TxFeedback {
  final PacketType type;
  final bool ackOk;
  final List<int> missingPackets;

  const _TxFeedback({
    required this.type,
    this.ackOk = false,
    this.missingPackets = const [],
  });
}
