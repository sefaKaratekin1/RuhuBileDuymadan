import 'dart:typed_data';

/// Bayt ↔ bit akışı, MFSK sembol paketleme, Gray kodlama ve burst-gürültü
/// dağıtıcı (interleaver) modülü.
class BitPacker {
  const BitPacker._();

  /// İkili sayıyı Gray koda dönüştürür (komşu frekans geçişinde tek bit hatası).
  static int binaryToGray(int value) => value ^ (value >> 1);

  /// Gray kodu tekrar ikili sayıya dönüştürür.
  static int grayToBinary(int gray) {
    var value = gray;
    var shift = gray >> 1;
    while (shift != 0) {
      value ^= shift;
      shift >>= 1;
    }
    return value;
  }

  /// Bayt dizisini MSB-first bit listesine (0/1) böler.
  static List<int> bytesToBits(Uint8List bytes) {
    final bits = List<int>.filled(bytes.length * 8, 0);
    var pos = 0;
    for (int i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      for (int bitPos = 7; bitPos >= 0; bitPos--) {
        bits[pos++] = (b >> bitPos) & 1;
      }
    }
    return bits;
  }

  /// MSB-first bit listesini [byteCount] baytlık diziye dönüştürür.
  static Uint8List bitsToBytes(List<int> bits, int byteCount) {
    final out = Uint8List(byteCount);
    for (int i = 0; i < byteCount; i++) {
      var val = 0;
      for (int b = 0; b < 8; b++) {
        final idx = i * 8 + b;
        final bit = idx < bits.length ? (bits[idx] & 1) : 0;
        val = (val << 1) | bit;
      }
      out[i] = val;
    }
    return out;
  }

  /// Belirtilen bayt uzunluğu için gereken MFSK sembol sayısını hesaplar.
  static int symbolCountForBytes(int byteCount, int bitsPerSymbol) {
    final totalBits = byteCount * 8;
    return (totalBits + bitsPerSymbol - 1) ~/ bitsPerSymbol;
  }

  /// Bayt dizisini Gray-kodlu MFSK sembol indeksleri listesine dönüştürür.
  static List<int> packBytesToSymbols(
    Uint8List bytes,
    int bitsPerSymbol, {
    bool useGrayCode = true,
  }) {
    final bits = bytesToBits(bytes);
    final symbolCount = symbolCountForBytes(bytes.length, bitsPerSymbol);
    final symbols = List<int>.filled(symbolCount, 0);

    for (int s = 0; s < symbolCount; s++) {
      var value = 0;
      for (int k = 0; k < bitsPerSymbol; k++) {
        final bitIdx = s * bitsPerSymbol + k;
        final bit = bitIdx < bits.length ? bits[bitIdx] : 0;
        value = (value << 1) | bit;
      }
      symbols[s] = useGrayCode ? binaryToGray(value) : value;
    }
    return symbols;
  }

  /// Gray-kodlu MFSK sembol indekslerini tekrar [byteCount] baytlık diziye çözer.
  static Uint8List unpackSymbolsToBytes(
    List<int> symbols,
    int bitsPerSymbol,
    int byteCount, {
    bool useGrayCode = true,
  }) {
    final bits = <int>[];
    for (final sym in symbols) {
      final raw = useGrayCode ? grayToBinary(sym) : sym;
      for (int k = bitsPerSymbol - 1; k >= 0; k--) {
        bits.add((raw >> k) & 1);
      }
    }
    return bitsToBytes(bits, byteCount);
  }

  /// Matris tabanlı bayt interleaver.
  ///
  /// Ardışık akustik bozulmaları (burst noise) farklı konumlara dağıtarak
  /// hata düzeltme kodunun başarımını artırır.
  static Uint8List interleaveBytes(Uint8List input, int depth) {
    final n = input.length;
    if (depth <= 1 || n <= depth) return Uint8List.fromList(input);

    final out = Uint8List(n);
    var writeIdx = 0;
    for (int col = 0; col < depth; col++) {
      for (int idx = col; idx < n; idx += depth) {
        out[writeIdx++] = input[idx];
      }
    }
    return out;
  }

  /// [interleaveBytes] işleminin tersini uygular.
  static Uint8List deinterleaveBytes(Uint8List input, int depth) {
    final n = input.length;
    if (depth <= 1 || n <= depth) return Uint8List.fromList(input);

    final out = Uint8List(n);
    var readIdx = 0;
    for (int col = 0; col < depth; col++) {
      for (int idx = col; idx < n; idx += depth) {
        out[idx] = input[readIdx++];
      }
    }
    return out;
  }
}
