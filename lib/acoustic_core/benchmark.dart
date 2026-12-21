import 'dart:math' as math;
import 'dart:typed_data';

import 'bit_packer.dart';
import 'config.dart';
import 'fec/fec_codec.dart';
import 'goertzel.dart';

/// Tek bir deney noktasının BER/PER ölçüm sonucu.
class BenchmarkResult {
  final ModulationScheme modulation;
  final FecMode fecMode;
  final double snrDb;
  final int trials;
  final int totalBits;
  final int bitErrors;
  final int packetErrors;
  final int totalCorrectedErrors;
  final double effectiveBps;

  const BenchmarkResult({
    required this.modulation,
    required this.fecMode,
    required this.snrDb,
    required this.trials,
    required this.totalBits,
    required this.bitErrors,
    required this.packetErrors,
    required this.totalCorrectedErrors,
    required this.effectiveBps,
  });

  double get ber => totalBits == 0 ? 0.0 : bitErrors / totalBits;
  double get per => trials == 0 ? 0.0 : packetErrors / trials;
  double get avgCorrectedPerPacket =>
      trials == 0 ? 0.0 : totalCorrectedErrors / trials;

  String toCsvRow() =>
      '${modulation.label},${fecMode.shortLabel},${snrDb.toStringAsFixed(0)},'
      '$trials,${ber.toStringAsFixed(5)},${per.toStringAsFixed(3)},'
      '${avgCorrectedPerPacket.toStringAsFixed(2)},'
      '${effectiveBps.toStringAsFixed(1)}';
}

/// TÜBİTAK 2204-A deneysel değerlendirmesi için tekrarlanabilir BER/PER
/// kanal simülasyonu ve CSV dışa aktarma modülü.
class AcousticBenchmark {
  const AcousticBenchmark._();

  /// Varsayılan karşılaştırmalı deney matrisini çalıştırır.
  static List<BenchmarkResult> runSuite({
    List<ModulationScheme> modulations = const [
      ModulationScheme.bfsk,
      ModulationScheme.mfsk4,
      ModulationScheme.mfsk8,
    ],
    List<FecMode> fecModes = const [
      FecMode.none,
      FecMode.hamming84,
      FecMode.reedSolomon,
    ],
    List<double> snrDbLevels = const [-22.0, -19.0, -16.0],
    int trials = 16,
    int payloadBytes = 20,
    int seed = 2204,
  }) {
    final results = <BenchmarkResult>[];
    for (final mod in modulations) {
      for (final fec in fecModes) {
        for (final snr in snrDbLevels) {
          results.add(
            runSingle(
              modulation: mod,
              fecMode: fec,
              snrDb: snr,
              trials: trials,
              payloadBytes: payloadBytes,
              seed: seed + mod.index * 100 + fec.index * 17 + snr.round(),
            ),
          );
        }
      }
    }
    return results;
  }

  /// Tek bir `(modülasyon, FEC, SNR dB)` noktasında sembol bazlı AWGN +
  /// 4 ms yankı simülasyonu yürütür.
  static BenchmarkResult runSingle({
    required ModulationScheme modulation,
    required FecMode fecMode,
    required double snrDb,
    int trials = 16,
    int payloadBytes = 20,
    int rsParityBytes = 8,
    int interleaveDepth = 4,
    int seed = 2204,
  }) {
    final rng = math.Random(seed);
    final bank = GoertzelBank.forModulation(modulation);

    final activeLen = AcousticConfig.symbolActiveSamples;
    final carrierTones = modulation.carrierFrequenciesHz
        .map((f) => _buildUnitTone(f, activeLen))
        .toList(growable: false);

    // Sinyal gücü ~0.5 * A^2; AWGN standart sapması SNR'dan türetilir.
    const sigAmp = AcousticConfig.txAmplitude;
    final sigPower = 0.5 * sigAmp * sigAmp;
    final snrLinear = math.pow(10.0, snrDb / 10.0).toDouble();
    final noiseStd = math.sqrt(sigPower / snrLinear);
    const echoDelay = AcousticConfig.sampleRate * 4 ~/ 1000;

    var totalBits = 0;
    var bitErrors = 0;
    var packetErrors = 0;
    var totalCorrected = 0;
    var totalWireSymbols = 0;

    final buf = Float64List(activeLen);

    for (int t = 0; t < trials; t++) {
      final original = Uint8List.fromList(
        List<int>.generate(payloadBytes, (_) => rng.nextInt(256)),
      );
      final encoded = FecCodec.encode(
        original,
        fecMode,
        rsParityBytes: rsParityBytes,
      );
      final interleaved = BitPacker.interleaveBytes(encoded, interleaveDepth);
      final txSymbols = BitPacker.packBytesToSymbols(
        interleaved,
        modulation.bitsPerSymbol,
        useGrayCode: true,
      );
      totalWireSymbols += txSymbols.length;

      final rxSymbols = List<int>.filled(txSymbols.length, 0);
      for (int s = 0; s < txSymbols.length; s++) {
        final tone = carrierTones[txSymbols[s]];
        for (int i = 0; i < activeLen; i++) {
          final eIdx = i - echoDelay;
          final echo = eIdx >= 0 ? tone[eIdx] * 0.2 : 0.0;
          final g = _nextGaussian(rng) * noiseStd;
          buf[i] = (tone[i] + echo) * sigAmp + g;
        }
        rxSymbols[s] = bank.detectSymbol(buf, 0).symbolIndex;
      }

      final rxInterleaved = BitPacker.unpackSymbolsToBytes(
        rxSymbols,
        modulation.bitsPerSymbol,
        interleaved.length,
        useGrayCode: true,
      );
      final rxEncoded =
          BitPacker.deinterleaveBytes(rxInterleaved, interleaveDepth);
      final decoded = FecCodec.decode(
        rxEncoded,
        fecMode,
        rsParityBytes: rsParityBytes,
      );

      totalCorrected += decoded.correctedErrors;

      var trialBitErrors = 0;
      if (decoded.data.length == original.length) {
        for (int i = 0; i < original.length; i++) {
          var diff = original[i] ^ decoded.data[i];
          while (diff != 0) {
            trialBitErrors += diff & 1;
            diff >>= 1;
          }
        }
      } else {
        trialBitErrors = original.length * 8;
      }

      totalBits += original.length * 8;
      bitErrors += trialBitErrors;
      if (decoded.uncorrectable || trialBitErrors > 0) {
        packetErrors++;
      }
    }

    final avgDurationSec = (totalWireSymbols / trials) *
        (AcousticConfig.symbolTotalMs / 1000.0);
    final goodputRatio = trials == 0 ? 0.0 : (1.0 - packetErrors / trials);
    final effectiveBps = avgDurationSec <= 0
        ? 0.0
        : (payloadBytes * 8.0 * goodputRatio) / avgDurationSec;

    return BenchmarkResult(
      modulation: modulation,
      fecMode: fecMode,
      snrDb: snrDb,
      trials: trials,
      totalBits: totalBits,
      bitErrors: bitErrors,
      packetErrors: packetErrors,
      totalCorrectedErrors: totalCorrected,
      effectiveBps: effectiveBps,
    );
  }

  /// Deney sonuçlarını Excel/TÜBİTAK raporlarına uygun CSV metnine çevirir.
  static String toCsv(List<BenchmarkResult> results) {
    final buf = StringBuffer()
      ..writeln('Modulasyon,FEC,SNR_dB,Deneme,BER,PER,Ort_Onarim,Etkin_bps');
    for (final r in results) {
      buf.writeln(r.toCsvRow());
    }
    return buf.toString();
  }

  static Float64List _buildUnitTone(double freqHz, int length) {
    final out = Float64List(length);
    const twoPiOverFs = 2.0 * math.pi / AcousticConfig.sampleRate;
    for (int i = 0; i < length; i++) {
      out[i] = math.sin(twoPiOverFs * freqHz * i);
    }
    return out;
  }

  /// Box-Muller dönüşümü ile standart normal dağılımlı (N(0,1)) örnek üretir.
  static double _nextGaussian(math.Random rng) {
    var u1 = rng.nextDouble();
    if (u1 < 1e-12) u1 = 1e-12;
    final u2 = rng.nextDouble();
    return math.sqrt(-2.0 * math.log(u1)) * math.cos(2.0 * math.pi * u2);
  }
}
