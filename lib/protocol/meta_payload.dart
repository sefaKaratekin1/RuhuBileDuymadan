import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Aktarım türü (Metin veya Dosya).
enum TransferKind {
  text(0),
  file(1);

  final int code;
  const TransferKind(this.code);

  static TransferKind? fromCode(int code) {
    for (final value in TransferKind.values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Dosya/metin aktarımı öncesi gönderilen `META` paketi yükü.
///
/// Format:
/// `[Kind(1B)] + [FileSize(4B BE)] + [TotalPackets(2B BE)] + [SHA256(32B)] +
/// [NameLen(1B)] + [UTF8 FileName]`
class MetaPayload {
  final TransferKind kind;
  final String fileName;
  final int fileSize;
  final int totalPackets;
  final Uint8List sha256Bytes;

  MetaPayload({
    required this.kind,
    required this.fileName,
    required this.fileSize,
    required this.totalPackets,
    required this.sha256Bytes,
  }) {
    if (sha256Bytes.length != 32) {
      throw ArgumentError('SHA-256 özeti tam olarak 32 bayt olmalıdır.');
    }
  }

  /// Verilen ham içerik için SHA-256 özetini hesaplayıp [MetaPayload] oluşturur.
  factory MetaPayload.fromData({
    required TransferKind kind,
    required String fileName,
    required Uint8List data,
    required int totalPackets,
  }) {
    final digest = sha256.convert(data);
    return MetaPayload(
      kind: kind,
      fileName: fileName,
      fileSize: data.length,
      totalPackets: totalPackets,
      sha256Bytes: Uint8List.fromList(digest.bytes),
    );
  }

  /// SHA-256 özetini küçük harf hex dizge olarak döndürür.
  String get sha256Hex {
    final buf = StringBuffer();
    for (final b in sha256Bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  /// [data] baytlarının SHA-256 özetini bu metadata ile karşılaştırır.
  bool verifyData(Uint8List data) {
    final actual = sha256.convert(data).bytes;
    if (actual.length != sha256Bytes.length) return false;
    for (int i = 0; i < 32; i++) {
      if (actual[i] != sha256Bytes[i]) return false;
    }
    return true;
  }

  /// İkili (binary) `META` yükünü üretir.
  Uint8List encode() {
    var nameBytes = utf8.encode(fileName);
    // Paket maksimum 112 bayt; sabit başlık 40 bayt -> dosya adı max 72 bayt.
    if (nameBytes.length > 72) {
      nameBytes = nameBytes.sublist(0, 72);
    }

    final out = Uint8List(40 + nameBytes.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, kind.code);
    bd.setUint32(1, fileSize, Endian.big);
    bd.setUint16(5, totalPackets & 0xFFFF, Endian.big);
    out.setRange(7, 39, sha256Bytes);
    bd.setUint8(39, nameBytes.length);
    if (nameBytes.isNotEmpty) {
      out.setRange(40, 40 + nameBytes.length, nameBytes);
    }
    return out;
  }

  /// İkili (binary) `META` yükünü çözer; hatalıysa `null` döner.
  static MetaPayload? decode(Uint8List bytes) {
    if (bytes.length < 40) return null;
    final bd = ByteData.sublistView(bytes);
    final kind = TransferKind.fromCode(bd.getUint8(0));
    if (kind == null) return null;

    final fileSize = bd.getUint32(1, Endian.big);
    final totalPackets = bd.getUint16(5, Endian.big);
    final hashBytes = Uint8List.fromList(bytes.sublist(7, 39));
    final nameLen = bd.getUint8(39);
    if (bytes.length != 40 + nameLen) return null;

    final name = utf8.decode(
      bytes.sublist(40, 40 + nameLen),
      allowMalformed: true,
    );

    return MetaPayload(
      kind: kind,
      fileName: name,
      fileSize: fileSize,
      totalPackets: totalPackets,
      sha256Bytes: hashBytes,
    );
  }
}
