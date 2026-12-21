import 'dart:typed_data';

import 'fec_codec.dart';

/// Sıfırdan yazılmış sistematik Reed-Solomon hata düzeltme modülü (GF(2^8)).
///
/// İlkel polinom: x^8 + x^4 + x^3 + x^2 + 1 (0x11D).
/// Varsayılan `parityBytes = 8` ayarı, çerçeve içindeki rastgele veya
/// dağıtılmış en fazla `t = 4` bozuk **baytı** (32 bite kadar!) tamamen onarır.
///
/// Kullanılan algoritmalar:
/// 1. Sendrom hesabı ($S_j = r(\alpha^j)$)
/// 2. Berlekamp-Massey hata konumlandırıcı polinomu ($\Lambda(x)$)
/// 3. Chien araması ile kök / hata konumu tespiti
/// 4. Forney algoritması ile hata büyüklüğü hesabı ve onarım
/// 5. Sessiz yanlış düzeltmeyi (miscorrection) önlemek için son sendrom doğrulaması
class ReedSolomon {
  const ReedSolomon._();

  static const int _primitivePoly = 0x11D;
  static const int _fieldOrder = 255;

  static final Uint8List _exp = _buildExpTable();
  static final Uint8List _log = _buildLogTable(_exp);

  static Uint8List _buildExpTable() {
    final table = Uint8List(512);
    var x = 1;
    for (int i = 0; i < _fieldOrder; i++) {
      table[i] = x;
      x <<= 1;
      if ((x & 0x100) != 0) {
        x ^= _primitivePoly;
      }
    }
    for (int i = _fieldOrder; i < 512; i++) {
      table[i] = table[i - _fieldOrder];
    }
    return table;
  }

  static Uint8List _buildLogTable(Uint8List exp) {
    final table = Uint8List(256);
    for (int i = 0; i < _fieldOrder; i++) {
      table[exp[i]] = i;
    }
    return table;
  }

  static int _gfMul(int a, int b) {
    if (a == 0 || b == 0) return 0;
    return _exp[_log[a] + _log[b]];
  }

  static int _gfInv(int a) {
    if (a == 0) {
      throw ArgumentError('GF(2^8) içinde 0\'ın tersi yoktur.');
    }
    return _exp[_fieldOrder - _log[a]];
  }

  /// Generator polinomu: g(x) = Π (x - α^j), j = 0..parityBytes-1 (azalan derece).
  static List<int> _generatorPoly(int parityBytes) {
    var g = <int>[1];
    for (int i = 0; i < parityBytes; i++) {
      final root = _exp[i];
      final next = List<int>.filled(g.length + 1, 0);
      for (int j = 0; j < g.length; j++) {
        next[j] ^= g[j];
        next[j + 1] ^= _gfMul(g[j], root);
      }
      g = next;
    }
    return g;
  }

  /// Azalan dereceli polinomu Horner yöntemiyle [x] noktasında değerlendirir.
  static int _evalPolyDesc(List<int> poly, int x) {
    var y = poly[0];
    for (int i = 1; i < poly.length; i++) {
      y = _gfMul(y, x) ^ poly[i];
    }
    return y;
  }

  /// Artan dereceli polinomu [x] noktasında değerlendirir.
  static int _evalPolyAsc(List<int> poly, int x) {
    var y = 0;
    var xPow = 1;
    for (int i = 0; i < poly.length; i++) {
      y ^= _gfMul(poly[i], xPow);
      xPow = _gfMul(xPow, x);
    }
    return y;
  }

  static List<int> _polyScale(List<int> p, int scalar) {
    return List<int>.generate(p.length, (i) => _gfMul(p[i], scalar));
  }

  static List<int> _polyAddAsc(List<int> a, List<int> b) {
    final maxLen = a.length > b.length ? a.length : b.length;
    final out = List<int>.filled(maxLen, 0);
    for (int i = 0; i < a.length; i++) {
      out[i] ^= a[i];
    }
    for (int i = 0; i < b.length; i++) {
      out[i] ^= b[i];
    }
    return out;
  }

  /// [data] dizisinin sonuna [parityBytes] adet RS parite baytı ekler.
  static Uint8List encode(Uint8List data, {int parityBytes = 8}) {
    if (parityBytes <= 0 || parityBytes.isOdd) {
      throw ArgumentError('parityBytes pozitif çift sayı olmalıdır.');
    }
    if (data.length + parityBytes > _fieldOrder) {
      throw ArgumentError(
        'Kod sözcüğü uzunluğu GF(2^8) sınırı olan $_fieldOrder baytı aşamaz.',
      );
    }

    final gen = _generatorPoly(parityBytes);
    final out = Uint8List(data.length + parityBytes);
    out.setRange(0, data.length, data);

    for (int i = 0; i < data.length; i++) {
      final coef = out[i];
      if (coef != 0) {
        for (int j = 1; j < gen.length; j++) {
          out[i + j] ^= _gfMul(gen[j], coef);
        }
      }
    }

    // Sistematik kod: veri baytlarını başa geri yaz, parite sonda kalsın.
    out.setRange(0, data.length, data);
    return out;
  }

  /// RS kod sözcüğünü çözer, en fazla `parityBytes ~/ 2` bayt hatasını onarır.
  static FecDecodeResult decode(Uint8List codeword, {int parityBytes = 8}) {
    if (parityBytes <= 0 || parityBytes.isOdd) {
      throw ArgumentError('parityBytes pozitif çift sayı olmalıdır.');
    }
    if (codeword.length <= parityBytes || codeword.length > _fieldOrder) {
      return FecDecodeResult(
        data: Uint8List(0),
        correctedErrors: 0,
        uncorrectable: true,
      );
    }

    final n = codeword.length;
    final dataLen = n - parityBytes;
    final work = Uint8List.fromList(codeword);

    // 1. Sendrom hesabı
    final syndromes = List<int>.filled(parityBytes, 0);
    var hasError = false;
    for (int j = 0; j < parityBytes; j++) {
      final s = _evalPolyDesc(work, _exp[j]);
      syndromes[j] = s;
      if (s != 0) hasError = true;
    }

    if (!hasError) {
      return FecDecodeResult(
        data: Uint8List.fromList(work.sublist(0, dataLen)),
        correctedErrors: 0,
        uncorrectable: false,
      );
    }

    // 2. Berlekamp-Massey algoritması (artan dereceli Λ(x))
    var errLoc = <int>[1];
    var oldLoc = <int>[1];
    for (int i = 0; i < parityBytes; i++) {
      var delta = syndromes[i];
      for (int j = 1; j < errLoc.length; j++) {
        delta ^= _gfMul(errLoc[j], syndromes[i - j]);
      }

      oldLoc.insert(0, 0);

      if (delta != 0) {
        final newLoc = _polyAddAsc(errLoc, _polyScale(oldLoc, delta));
        if (oldLoc.length > errLoc.length) {
          oldLoc = _polyScale(errLoc, _gfInv(delta));
        }
        errLoc = newLoc;
      }
    }

    while (errLoc.length > 1 && errLoc.last == 0) {
      errLoc.removeLast();
    }

    final errCount = errLoc.length - 1;
    if (errCount <= 0 || errCount * 2 > parityBytes) {
      return FecDecodeResult(
        data: Uint8List.fromList(work.sublist(0, dataLen)),
        correctedErrors: 0,
        uncorrectable: true,
      );
    }

    // 3. Chien araması: Λ(X_k^-1) == 0 olan konumları bul
    final errIndices = <int>[];
    final errX = <int>[];
    final errXInv = <int>[];

    for (int i = 0; i < n; i++) {
      final power = n - 1 - i;
      final xInv = _exp[(_fieldOrder - power) % _fieldOrder];
      if (_evalPolyAsc(errLoc, xInv) == 0) {
        errIndices.add(i);
        errX.add(_exp[power]);
        errXInv.add(xInv);
      }
    }

    if (errIndices.length != errCount) {
      return FecDecodeResult(
        data: Uint8List.fromList(work.sublist(0, dataLen)),
        correctedErrors: 0,
        uncorrectable: true,
      );
    }

    // 4. Forney algoritması: Ω(x) = S(x) * Λ(x) mod x^parityBytes
    final omega = List<int>.filled(parityBytes, 0);
    for (int i = 0; i < parityBytes; i++) {
      for (int j = 0; j < errLoc.length && i + j < parityBytes; j++) {
        omega[i + j] ^= _gfMul(syndromes[i], errLoc[j]);
      }
    }

    // Λ'(x) yalnızca tek dereceli terimleri içerir (GF(2^8) karakteristiği = 2)
    final errLocDeriv = List<int>.filled(errLoc.length > 1 ? errLoc.length - 1 : 1, 0);
    for (int j = 1; j < errLoc.length; j += 2) {
      errLocDeriv[j - 1] = errLoc[j];
    }

    for (int k = 0; k < errIndices.length; k++) {
      final xInv = errXInv[k];
      final denom = _evalPolyAsc(errLocDeriv, xInv);
      if (denom == 0) {
        return FecDecodeResult(
          data: Uint8List.fromList(work.sublist(0, dataLen)),
          correctedErrors: 0,
          uncorrectable: true,
        );
      }
      final num = _evalPolyAsc(omega, xInv);
      final magnitude = _gfMul(errX[k], _gfMul(num, _gfInv(denom)));
      work[errIndices[k]] ^= magnitude;
    }

    // 5. Son sendrom kontrolü: onarım sonrası tüm sendromlar 0 olmalı.
    for (int j = 0; j < parityBytes; j++) {
      if (_evalPolyDesc(work, _exp[j]) != 0) {
        return FecDecodeResult(
          data: Uint8List.fromList(codeword.sublist(0, dataLen)),
          correctedErrors: 0,
          uncorrectable: true,
        );
      }
    }

    return FecDecodeResult(
      data: Uint8List.fromList(work.sublist(0, dataLen)),
      correctedErrors: errIndices.length,
      uncorrectable: false,
    );
  }
}
