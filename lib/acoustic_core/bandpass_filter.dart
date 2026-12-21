import 'dart:math' as math;
import 'dart:typed_data';

import 'config.dart';

/// Filtre kutup hesabı için karmaşık sayı yardımcısı.
class _Complex {
  final double re;
  final double im;

  const _Complex(this.re, this.im);

  _Complex operator +(_Complex o) => _Complex(re + o.re, im + o.im);
  _Complex operator -(_Complex o) => _Complex(re - o.re, im - o.im);
  _Complex operator *(_Complex o) =>
      _Complex(re * o.re - im * o.im, re * o.im + im * o.re);

  _Complex operator /(_Complex o) {
    final denom = o.re * o.re + o.im * o.im;
    return _Complex(
      (re * o.re + im * o.im) / denom,
      (im * o.re - re * o.im) / denom,
    );
  }

  _Complex scale(double s) => _Complex(re * s, im * s);

  _Complex sqrt() {
    final r = math.sqrt(re * re + im * im);
    final theta = math.atan2(im, re) / 2.0;
    final sr = math.sqrt(r);
    return _Complex(sr * math.cos(theta), sr * math.sin(theta));
  }

  double get abs2 => re * re + im * im;
}

/// Direct Form II Transposed 2. derece biquad bölümü.
class _BiquadSection {
  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;

  double _z1 = 0.0;
  double _z2 = 0.0;

  _BiquadSection({
    required this.b0,
    required this.b1,
    required this.b2,
    required this.a1,
    required this.a2,
  });

  double process(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }

  void reset() {
    _z1 = 0.0;
    _z2 = 0.0;
  }

  double magnitudeAt(double omega) {
    final cos1 = math.cos(omega);
    final sin1 = math.sin(omega);
    final cos2 = math.cos(2.0 * omega);
    final sin2 = math.sin(2.0 * omega);

    final numRe = b0 + b1 * cos1 + b2 * cos2;
    final numIm = -(b1 * sin1 + b2 * sin2);
    final denRe = 1.0 + a1 * cos1 + a2 * cos2;
    final denIm = -(a1 * sin1 + a2 * sin2);

    return math.sqrt((numRe * numRe + numIm * numIm) /
        (denRe * denRe + denIm * denIm));
  }
}

/// Bilinear dönüşüm ve frekans ön-eğme (pre-warping) ile tasarlanmış
/// 4. dereceden Butterworth Bandpass filtresi (2 kaskad biquad bölümü).
class BandpassFilter {
  final List<_BiquadSection> _sections;
  final double sampleRate;
  final double lowCutHz;
  final double highCutHz;

  BandpassFilter._({
    required List<_BiquadSection> sections,
    required this.sampleRate,
    required this.lowCutHz,
    required this.highCutHz,
  }) : _sections = sections;

  factory BandpassFilter({
    required double sampleRate,
    required double lowCutHz,
    required double highCutHz,
  }) {
    assert(lowCutHz > 0 && lowCutHz < highCutHz && highCutHz < sampleRate / 2);

    final w1 = 2.0 * math.tan(math.pi * lowCutHz / sampleRate);
    final w2 = 2.0 * math.tan(math.pi * highCutHz / sampleRate);
    final w0 = math.sqrt(w1 * w2);
    final bw = w2 - w1;
    final w0Sq = w0 * w0;

    const invSqrt2 = 0.7071067811865476;
    const protoPole = _Complex(-invSqrt2, invSqrt2);

    final bpTerm = protoPole.scale(bw);
    final disc = (bpTerm * bpTerm - _Complex(4.0 * w0Sq, 0.0)).sqrt();
    final sPoleA = (bpTerm + disc).scale(0.5);
    final sPoleB = (bpTerm - disc).scale(0.5);

    final omegaCenter = 2.0 * math.atan(w0 / 2.0);

    _BiquadSection makeBandpassBiquad(_Complex sPole) {
      final zPole =
          (const _Complex(2.0, 0.0) + sPole) / (const _Complex(2.0, 0.0) - sPole);
      final a1 = -2.0 * zPole.re;
      final a2 = zPole.abs2;

      final raw = _BiquadSection(
        b0: 1.0,
        b1: 0.0,
        b2: -1.0,
        a1: a1,
        a2: a2,
      );
      final b0 = 1.0 / raw.magnitudeAt(omegaCenter);

      return _BiquadSection(
        b0: b0,
        b1: 0.0,
        b2: -b0,
        a1: a1,
        a2: a2,
      );
    }

    return BandpassFilter._(
      sections: [
        makeBandpassBiquad(sPoleA),
        makeBandpassBiquad(sPoleB),
      ],
      sampleRate: sampleRate,
      lowCutHz: lowCutHz,
      highCutHz: highCutHz,
    );
  }

  /// MFSK veri alımı için standart 17600 Hz – 19900 Hz bandpass filtre.
  factory BandpassFilter.bfsk() => BandpassFilter(
        sampleRate: AcousticConfig.sampleRate.toDouble(),
        lowCutHz: AcousticConfig.bandpassLowHz,
        highCutHz: AcousticConfig.bandpassHighHz,
      );

  /// Senkronizasyon chirp algılaması için 16500 Hz – 21000 Hz bandpass filtre.
  factory BandpassFilter.chirp() => BandpassFilter(
        sampleRate: AcousticConfig.sampleRate.toDouble(),
        lowCutHz: AcousticConfig.chirpBandpassLowHz,
        highCutHz: AcousticConfig.chirpBandpassHighHz,
      );

  double processSample(double x) {
    var y = x;
    for (int i = 0; i < _sections.length; i++) {
      y = _sections[i].process(y);
    }
    return y;
  }

  Float64List processBlock(List<double> input) {
    final out = Float64List(input.length);
    for (int i = 0; i < input.length; i++) {
      out[i] = processSample(input[i]);
    }
    return out;
  }

  double magnitudeAtHz(double freqHz) {
    final omega = 2.0 * math.pi * freqHz / sampleRate;
    var mag = 1.0;
    for (final s in _sections) {
      mag *= s.magnitudeAt(omega);
    }
    return mag;
  }

  void reset() {
    for (final s in _sections) {
      s.reset();
    }
  }
}
