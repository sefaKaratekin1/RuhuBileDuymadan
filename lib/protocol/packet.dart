import 'dart:typed_data';

import 'crc32.dart';

/// Desteklenen protokol çerçeve tipleri.
enum PacketType {
  ping(0x01),
  pong(0x02),
  meta(0x03),
  data(0x04),
  ackAll(0x05),
  nack(0x06);

  final int code;
  const PacketType(this.code);

  static PacketType? fromCode(int code) {
    for (final value in PacketType.values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Akustik haberleşme çerçevesi:
/// `[Header(2B: 0xAA 0x55)] + [Tip(1B)] + [PaketNo(2B)] + [ToplamPaket(2B)] +
/// [VeriUzunlugu(2B)] + [Veri(N)] + [CRC32(4B)]`
class AcousticPacket {
  final PacketType type;
  final int packetNo;
  final int totalPackets;
  final Uint8List payload;

  AcousticPacket({
    required this.type,
    required this.packetNo,
    required this.totalPackets,
    Uint8List? payload,
  }) : payload = payload ?? Uint8List(0);
}

/// Paket çözümleme sonucu.
class PacketDecodeResult {
  final AcousticPacket? packet;
  final bool isValid;
  final String? error;
  final int? expectedCrc;
  final int? actualCrc;

  const PacketDecodeResult.ok(AcousticPacket this.packet)
      : isValid = true,
        error = null,
        expectedCrc = null,
        actualCrc = null;

  const PacketDecodeResult.fail(
    this.error, {
    this.packet,
    this.expectedCrc,
    this.actualCrc,
  }) : isValid = false;
}

/// Paket kodlama / çözümleme ve CRC-32 doğrulama katmanı.
class PacketCodec {
  const PacketCodec._();

  static const int magic0 = 0xAA;
  static const int magic1 = 0x55;
  static const int headerSize = 9;
  static const int crcSize = 4;
  static const int maxPayloadBytes = 128;

  /// Bir [AcousticPacket] nesnesini ham bayt çerçevesine dönüştürür.
  static Uint8List encode(AcousticPacket packet) {
    if (packet.payload.length > maxPayloadBytes) {
      throw ArgumentError.value(
        packet.payload.length,
        'payload.length',
        'Veri uzunluğu en fazla $maxPayloadBytes bayt olabilir.',
      );
    }

    final payloadLen = packet.payload.length;
    final frame = Uint8List(headerSize + payloadLen + crcSize);
    final bd = ByteData.sublistView(frame);

    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, packet.type.code);
    bd.setUint16(3, packet.packetNo & 0xFFFF, Endian.big);
    bd.setUint16(5, packet.totalPackets & 0xFFFF, Endian.big);
    bd.setUint16(7, payloadLen, Endian.big);

    if (payloadLen > 0) {
      frame.setRange(headerSize, headerSize + payloadLen, packet.payload);
    }

    final crc = Crc32.compute(frame, 0, headerSize + payloadLen);
    bd.setUint32(headerSize + payloadLen, crc, Endian.big);
    return frame;
  }

  /// Ham bayt dizisinden çerçeveyi çözer ve CRC-32 bütünlüğünü doğrular.
  static PacketDecodeResult decode(Uint8List frame) {
    if (frame.length < headerSize + crcSize) {
      return const PacketDecodeResult.fail('Çerçeve çok kısa.');
    }

    final bd = ByteData.sublistView(frame);
    if (bd.getUint8(0) != magic0 || bd.getUint8(1) != magic1) {
      return const PacketDecodeResult.fail('Geçersiz başlık (Magic).');
    }

    final type = PacketType.fromCode(bd.getUint8(2));
    if (type == null) {
      return const PacketDecodeResult.fail('Bilinmeyen paket tipi.');
    }

    final packetNo = bd.getUint16(3, Endian.big);
    final totalPackets = bd.getUint16(5, Endian.big);
    final dataLen = bd.getUint16(7, Endian.big);

    if (dataLen > maxPayloadBytes) {
      return const PacketDecodeResult.fail('Veri uzunluğu sınırı aştı.');
    }

    if (frame.length != headerSize + dataLen + crcSize) {
      return const PacketDecodeResult.fail('Çerçeve uzunluğu başlıkla uyuşmuyor.');
    }

    final payload = Uint8List.fromList(
      frame.sublist(headerSize, headerSize + dataLen),
    );
    final expectedCrc = bd.getUint32(headerSize + dataLen, Endian.big);
    final actualCrc = Crc32.compute(frame, 0, headerSize + dataLen);

    final partialPacket = AcousticPacket(
      type: type,
      packetNo: packetNo,
      totalPackets: totalPackets,
      payload: payload,
    );

    if (expectedCrc != actualCrc) {
      return PacketDecodeResult.fail(
        'CRC-32 hatası (beklenen: ${expectedCrc.toRadixString(16)}, '
        'hesaplanan: ${actualCrc.toRadixString(16)}).',
        packet: partialPacket,
        expectedCrc: expectedCrc,
        actualCrc: actualCrc,
      );
    }

    return PacketDecodeResult.ok(partialPacket);
  }

  /// Eksik paket numaralarını NACK yükü (2B big-endian liste) olarak kodlar.
  static Uint8List encodeNackPayload(List<int> missingPackets) {
    final maxItems = maxPayloadBytes ~/ 2;
    final count = missingPackets.length > maxItems ? maxItems : missingPackets.length;
    final bytes = Uint8List(count * 2);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < count; i++) {
      bd.setUint16(i * 2, missingPackets[i] & 0xFFFF, Endian.big);
    }
    return bytes;
  }

  /// NACK yükünü eksik paket numarası listesine çözer.
  static List<int> decodeNackPayload(Uint8List payload) {
    final count = payload.length ~/ 2;
    final bd = ByteData.sublistView(payload);
    final result = <int>[];
    for (int i = 0; i < count; i++) {
      result.add(bd.getUint16(i * 2, Endian.big));
    }
    return result;
  }
}
