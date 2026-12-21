import 'dart:math' as math;
import 'dart:typed_data';

import 'dsp_config.dart';

/// Basit karmaşık sayı yardımcısı (filtre kutup hesabı için).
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

/// Direct Form II Transposed 2. dereceden biquad bölümü.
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

  /// Verilen normalize açısal frekanstaki (omega = 2*pi*f/fs) kazanç büyüklüğü.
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
/// 4. dereceden Butterworth Bandpass filtresi (2 adet kaskad biquad).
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

  /// Belirtilen kesim frekansları arasında 4. dereceden Butterworth bandpass
  /// filtresi oluşturur.
  factory BandpassFilter({
    required double sampleRate,
    required double lowCutHz,
    required double highCutHz,
  }) {
    assert(lowCutHz > 0 && lowCutHz < highCutHz && highCutHz < sampleRate / 2);

    // Bilinear dönüşüm için frekans ön-eğme (T = 1 normalize).
    final w1 = 2.0 * math.tan(math.pi * lowCutHz / sampleRate);
    final w2 = 2.0 * math.tan(math.pi * highCutHz / sampleRate);
    final w0 = math.sqrt(w1 * w2);
    final bw = w2 - w1;
    final w0Sq = w0 * w0;

    // 2. dereceden analog Butterworth LPF üst yarı düzlem kutbu:
    // p = exp(j * 3*pi/4) = (-1 + j) / sqrt(2)
    const invSqrt2 = 0.7071067811865476;
    const protoPole = _Complex(-invSqrt2, invSqrt2);

    // LP -> BP dönüşümü: s^2 - (bw * protoPole) * s + w0^2 = 0
    final bpTerm = protoPole.scale(bw);
    final disc = (bpTerm * bpTerm - _Complex(4.0 * w0Sq, 0.0)).sqrt();
    final sPoleA = (bpTerm + disc).scale(0.5);
    final sPoleB = (bpTerm - disc).scale(0.5);

    // Merkez açısal frekans (her biquad'ı 0 dB'ye normalize etmek için).
    final omegaCenter = 2.0 * math.atan(w0 / 2.0);

    _BiquadSection makeBandpassBiquad(_Complex sPole) {
      // Bilinear dönüşüm: z = (2 + s) / (2 - s)
      final zPole = (const _Complex(2.0, 0.0) + sPole) / (const _Complex(2.0, 0.0) - sPole);
      final a1 = -2.0 * zPole.re;
      final a2 = zPole.abs2;

      // Bandpass sıfırları z = +1 ve z = -1 -> H(z) = b0 * (1 - z^-2) / D(z)
      final raw = _BiquadSection(
        b0: 1.0,
        b1: 0.0,
        b2: -1.0,
        a1: a1,
        a2: a2,
      );
      final gainAtCenter = raw.magnitudeAt(omegaCenter);
      final b0 = 1.0 / gainAtCenter;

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

  /// BFSK veri alımı için standart 17600 Hz – 19900 Hz bandpass filtre.
  factory BandpassFilter.bfsk() => BandpassFilter(
        sampleRate: DspConfig.sampleRate.toDouble(),
        lowCutHz: DspConfig.bandpassLowHz,
        highCutHz: DspConfig.bandpassHighHz,
      );

  /// Senkronizasyon chirp algılaması için 16500 Hz – 21000 Hz bandpass filtre.
  factory BandpassFilter.chirp() => BandpassFilter(
        sampleRate: DspConfig.sampleRate.toDouble(),
        lowCutHz: DspConfig.chirpBandpassLowHz,
        highCutHz: DspConfig.chirpBandpassHighHz,
      );

  /// Tek bir örneği filtreler.
  double processSample(double x) {
    var y = x;
    for (int i = 0; i < _sections.length; i++) {
      y = _sections[i].process(y);
    }
    return y;
  }

  /// Bir örnek bloğunu filtreleyip yeni [Float64List] döndürür.
  Float64List processBlock(List<double> input) {
    final out = Float64List(input.length);
    for (int i = 0; i < input.length; i++) {
      out[i] = processSample(input[i]);
    }
    return out;
  }

  /// Belirtilen frekanstaki (Hz) filtre kazanç büyüklüğünü döndürür.
  double magnitudeAtHz(double freqHz) {
    final omega = 2.0 * math.pi * freqHz / sampleRate;
    var mag = 1.0;
    for (final s in _sections) {
      mag *= s.magnitudeAt(omega);
    }
    return mag;
  }

  /// Filtre iç durumlarını sıfırlar.
  void reset() {
    for (final s in _sections) {
      s.reset();
    }
  }
}
