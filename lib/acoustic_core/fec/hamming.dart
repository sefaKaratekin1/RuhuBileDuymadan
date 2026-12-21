import 'dart:typed_data';

import 'fec_codec.dart';

/// Tek bir Hamming(8,4) nibble çözümleme sonucu.
class HammingNibbleResult {
  final int nibble;
  final bool corrected;
  final bool uncorrectable;

  const HammingNibbleResult({
    required this.nibble,
    required this.corrected,
    required this.uncorrectable,
  });
}

/// Tek bayt için Hamming(8,4) çözümleme sonucu.
class HammingByteResult {
  final int value;
  final int correctedBits;
  final bool uncorrectable;

  const HammingByteResult({
    required this.value,
    required this.correctedBits,
    required this.uncorrectable,
  });
}

/// Sıfırdan yazılmış Genişletilmiş Hamming(8,4) SECDED (Single Error Correction,
/// Double Error Detection) modülü.
///
/// Her 4-bitlik nibble, 8-bitlik bir kod sözcüğüne eşlenir:
/// bit pozisyonu (1-tabanlı): `[1:p1, 2:p2, 3:d1, 4:p3, 5:d2, 6:d3, 7:d4, 8:p0]`
/// Burada `p0` genel çiftlik (overall parity) bitidir.
class Hamming84 {
  const Hamming84._();

  /// 4-bitlik [nibble] (0..15) değerini 8-bit Hamming(8,4) koduna çevirir.
  static int encodeNibble(int nibble) {
    final d1 = (nibble >> 3) & 1;
    final d2 = (nibble >> 2) & 1;
    final d3 = (nibble >> 1) & 1;
    final d4 = nibble & 1;

    final p1 = d1 ^ d2 ^ d4;
    final p2 = d1 ^ d3 ^ d4;
    final p3 = d2 ^ d3 ^ d4;
    final p0 = p1 ^ p2 ^ d1 ^ p3 ^ d2 ^ d3 ^ d4;

    return (p1 << 7) |
        (p2 << 6) |
        (d1 << 5) |
        (p3 << 4) |
        (d2 << 3) |
        (d3 << 2) |
        (d4 << 1) |
        p0;
  }

  /// 8-bit Hamming(8,4) kod sözcüğünü çözer; tek bit hatasını onarır,
  /// çift bit hatasını tespit eder.
  static HammingNibbleResult decodeNibble(int codeword) {
    final b = List<int>.generate(8, (i) => (codeword >> (7 - i)) & 1);
    final p1 = b[0];
    final p2 = b[1];
    final d1 = b[2];
    final p3 = b[3];
    final d2 = b[4];
    final d3 = b[5];
    final d4 = b[6];

    final s1 = p1 ^ d1 ^ d2 ^ d4;
    final s2 = p2 ^ d1 ^ d3 ^ d4;
    final s3 = p3 ^ d2 ^ d3 ^ d4;
    final syndrome = (s3 << 2) | (s2 << 1) | s1; // 1..7 arası hatalı bit pozisyonu

    var overallParity = 0;
    for (int i = 0; i < 8; i++) {
      overallParity ^= b[i];
    }

    var corrected = false;
    var uncorrectable = false;

    if (syndrome != 0) {
      if (overallParity == 1) {
        // Tek bit hatası: 1..7 arasındaki bit çevrilir.
        b[syndrome - 1] ^= 1;
        corrected = true;
      } else {
        // Çift bit hatası: tespit edildi ama tek başına onarılamaz.
        uncorrectable = true;
      }
    } else if (overallParity == 1) {
      // Yalnızca genel çiftlik biti (bit 8) bozulmuş; veri bitleri sağlam.
      b[7] ^= 1;
      corrected = true;
    }

    final value = (b[2] << 3) | (b[4] << 2) | (b[5] << 1) | b[6];
    return HammingNibbleResult(
      nibble: value,
      corrected: corrected,
      uncorrectable: uncorrectable,
    );
  }

  /// Tek bir baytı (8 bit) 2 adet Hamming(8,4) baytına kodlar.
  static Uint8List encodeSingleByte(int value) {
    return Uint8List.fromList([
      encodeNibble((value >> 4) & 0x0F),
      encodeNibble(value & 0x0F),
    ]);
  }

  /// 2 adet Hamming(8,4) baytını tek bayta çözer.
  static HammingByteResult decodeSingleByte(int highCode, int lowCode) {
    final hi = decodeNibble(highCode);
    final lo = decodeNibble(lowCode);
    return HammingByteResult(
      value: (hi.nibble << 4) | lo.nibble,
      correctedBits: (hi.corrected ? 1 : 0) + (lo.corrected ? 1 : 0),
      uncorrectable: hi.uncorrectable || lo.uncorrectable,
    );
  }

  /// Bayt dizisini Hamming(8,4) ile kodlar (uzunluk 2 katına çıkar).
  static Uint8List encodeBytes(Uint8List data) {
    final out = Uint8List(data.length * 2);
    for (int i = 0; i < data.length; i++) {
      out[i * 2] = encodeNibble((data[i] >> 4) & 0x0F);
      out[i * 2 + 1] = encodeNibble(data[i] & 0x0F);
    }
    return out;
  }

  /// Hamming(8,4) kodlu bayt dizisini çözer ve onarılan bit sayısını raporlar.
  static FecDecodeResult decodeBytes(Uint8List wireData) {
    if (wireData.length.isOdd) {
      return FecDecodeResult(
        data: Uint8List(0),
        correctedErrors: 0,
        uncorrectable: true,
      );
    }

    final byteCount = wireData.length ~/ 2;
    final out = Uint8List(byteCount);
    var corrected = 0;
    var uncorrectable = false;

    for (int i = 0; i < byteCount; i++) {
      final res = decodeSingleByte(wireData[i * 2], wireData[i * 2 + 1]);
      out[i] = res.value;
      corrected += res.correctedBits;
      if (res.uncorrectable) {
        uncorrectable = true;
      }
    }

    return FecDecodeResult(
      data: out,
      correctedErrors: corrected,
      uncorrectable: uncorrectable,
    );
  }
}
