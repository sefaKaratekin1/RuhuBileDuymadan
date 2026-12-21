import 'dart:math' as math;
import 'dart:typed_data';

/// Pencereleme fonksiyonları (Hann ve Tukey).
///
/// Ani genlik geçişlerinin ürettiği duyulabilir "tık" seslerini ve spektral
/// sızıntıyı (spectral leakage) azaltmak için kullanılır.
class Windowing {
  const Windowing._();

  /// [length] uzunluğunda simetrik Hann penceresi üretir.
  static Float64List hannWindow(int length) {
    final window = Float64List(length);
    if (length <= 0) return window;
    if (length == 1) {
      window[0] = 1.0;
      return window;
    }
    final denom = length - 1;
    for (int i = 0; i < length; i++) {
      window[i] = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / denom));
    }
    return window;
  }

  /// [length] uzunluğunda Tukey (tapered cosine) penceresi üretir.
  ///
  /// [alpha] == 0.0 dikdörtgen, [alpha] == 1.0 Hann penceresine eşittir.
  static Float64List tukeyWindow(int length, {double alpha = 0.25}) {
    final window = Float64List(length);
    if (length <= 0) return window;
    if (length == 1) {
      window[0] = 1.0;
      return window;
    }

    final clampedAlpha = alpha.clamp(0.0, 1.0);
    if (clampedAlpha == 0.0) {
      for (int i = 0; i < length; i++) {
        window[i] = 1.0;
      }
      return window;
    }
    if (clampedAlpha == 1.0) {
      return hannWindow(length);
    }

    final nMinus1 = (length - 1).toDouble();
    final lowEdge = clampedAlpha * nMinus1 / 2.0;
    final highEdge = nMinus1 * (1.0 - clampedAlpha / 2.0);

    for (int i = 0; i < length; i++) {
      if (i < lowEdge) {
        window[i] = 0.5 *
            (1.0 +
                math.cos(
                    math.pi * ((2.0 * i) / (clampedAlpha * nMinus1) - 1.0)));
      } else if (i <= highEdge) {
        window[i] = 1.0;
      } else {
        window[i] = 0.5 *
            (1.0 +
                math.cos(math.pi *
                    ((2.0 * i) / (clampedAlpha * nMinus1) -
                        2.0 / clampedAlpha +
                        1.0)));
      }
    }
    return window;
  }
}
