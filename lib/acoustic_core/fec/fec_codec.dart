import 'dart:typed_data';

import '../config.dart';
import 'hamming.dart';
import 'reed_solomon.dart';

/// İleri hata düzeltme (FEC) çözümleme sonucu.
class FecDecodeResult {
  /// Çözülen (ve mümkünse onarılan) veri baytları.
  final Uint8List data;

  /// Onarılan bit (Hamming) veya bayt/sembol (Reed-Solomon) sayısı.
  final int correctedErrors;

  /// Hata kapasitesi aşıldığı için kurtarılamayan blok tespit edildi mi?
  final bool uncorrectable;

  const FecDecodeResult({
    required this.data,
    this.correctedErrors = 0,
    this.uncorrectable = false,
  });
}

/// Tüm FEC algoritmalarını tek arayüzde toplayan kodlayıcı/çözücü.
class FecCodec {
  const FecCodec._();

  /// [data] baytlarını seçili [mode] ile kodlar.
  static Uint8List encode(
    Uint8List data,
    FecMode mode, {
    int rsParityBytes = 8,
  }) {
    switch (mode) {
      case FecMode.none:
        return Uint8List.fromList(data);
      case FecMode.hamming84:
        return Hamming84.encodeBytes(data);
      case FecMode.reedSolomon:
        return ReedSolomon.encode(data, parityBytes: rsParityBytes);
    }
  }

  /// Kodlanmış [wireData] dizisini çözer ve bozuk bit/sembolleri onarır.
  static FecDecodeResult decode(
    Uint8List wireData,
    FecMode mode, {
    int rsParityBytes = 8,
  }) {
    switch (mode) {
      case FecMode.none:
        return FecDecodeResult(data: Uint8List.fromList(wireData));
      case FecMode.hamming84:
        return Hamming84.decodeBytes(wireData);
      case FecMode.reedSolomon:
        return ReedSolomon.decode(wireData, parityBytes: rsParityBytes);
    }
  }
}
