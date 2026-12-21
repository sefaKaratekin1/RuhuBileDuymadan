import 'dart:typed_data';

/// IEEE 802.3 standardında CRC-32 (polinom: 0xEDB88320) hesaplayıcısı.
class Crc32 {
  const Crc32._();

  static final Uint32List _table = _buildTable();

  static Uint32List _buildTable() {
    final table = Uint32List(256);
    for (int i = 0; i < 256; i++) {
      var c = i;
      for (int bit = 0; bit < 8; bit++) {
        if ((c & 1) != 0) {
          c = 0xEDB88320 ^ (c >>> 1);
        } else {
          c = c >>> 1;
        }
      }
      table[i] = c;
    }
    return table;
  }

  /// [data] dizisinin [start]..[end] aralığı için CRC-32 değerini döndürür.
  static int compute(Uint8List data, [int start = 0, int? end]) {
    final limit = end ?? data.length;
    var crc = 0xFFFFFFFF;
    for (int i = start; i < limit; i++) {
      crc = _table[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}
