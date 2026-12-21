import 'dart:math' as math;
import 'dart:typed_data';

import '../protocol/packet.dart';
import 'bandpass_filter.dart';
import 'bit_packer.dart';
import 'config.dart';
import 'fec/fec_codec.dart';
import 'fec/hamming.dart';
import 'fft.dart';
import 'goertzel.dart';
import 'modulator.dart';
import 'windowing.dart';

/// Demodülatör tarafından üretilen çözülmüş çerçeve ve telemetri olayı.
class DecodedFrameEvent {
  final PacketDecodeResult result;
  final double chirpCorrelation;
  final double averageSnr;
  final int fecCorrectedErrors;
  final bool fecUncorrectable;
  final int headerLengthBitsRepaired;

  const DecodedFrameEvent({
    required this.result,
    required this.chirpCorrelation,
    required this.averageSnr,
    this.fecCorrectedErrors = 0,
    this.fecUncorrectable = false,
    this.headerLengthBitsRepaired = 0,
  });
}

/// 48 kHz ham ses akışını gerçek zamanlı işleyen AcousticCore alıcı motoru:
/// - Canlı 16–22 kHz FFT spektrum analizi
/// - Quadrature Chirp senkronizasyon kilitleme
/// - BFSK Sync + Hamming(8,4) korumalı uzunluk çözümleme
/// - MFSK Goertzel bankası + ters Gray kodlama + de-interleaving
/// - Reed-Solomon / Hamming(8,4) ileri hata düzeltme + CRC-32 doğrulama
class AcousticDemodulator {
  final AcousticConfig config;
  final void Function(DecodedFrameEvent event) onFrameDecoded;
  final void Function(SpectrumSnapshot snapshot)? onSpectrumUpdated;

  final BandpassFilter _chirpFilter = BandpassFilter.chirp();
  final BandpassFilter _bfskFilter = BandpassFilter.bfsk();
  final GoertzelBank _headerGoertzel = GoertzelBank.headerBfsk();
  late final GoertzelBank _payloadGoertzel;

  late final Float64List _refCos;
  late final Float64List _refSin;
  late final double _refNorm;

  final List<double> _chirpBuf = <double>[];
  final List<double> _bfskBuf = <double>[];
  final List<double> _fftRing = <double>[];

  int _searchIdx = 0;
  int _samplesSinceSpectrum = 0;
  double _noiseFloorRms = 1e-4;

  static const int _fftSize = 2048;
  static const int _maxBufferSamples = AcousticConfig.sampleRate * 5;
  static const int _coarseStep = 16;
  static const int _fineStep = 2;
  static const int _peakLookaheadSamples = 1920; // 40 ms

  int? _lockedChirpStart;
  double _lockedChirpScore = 0.0;
  int? _expectedWireBytes;
  int _syncOffsetAdjust = 0;
  int _headerLengthBitsRepaired = 0;

  AcousticDemodulator({
    this.config = const AcousticConfig(),
    required this.onFrameDecoded,
    this.onSpectrumUpdated,
  }) {
    _payloadGoertzel = GoertzelBank.forModulation(config.modulation);

    final n = AcousticConfig.chirpSamples;
    final win = Windowing.tukeyWindow(n, alpha: AcousticConfig.chirpTukeyAlpha);
    _refCos = Float64List(n);
    _refSin = Float64List(n);

    final duration = n / AcousticConfig.sampleRate;
    final k =
        (AcousticConfig.chirpEndHz - AcousticConfig.chirpStartHz) / duration;
    var energy = 0.0;

    for (int i = 0; i < n; i++) {
      final t = i / AcousticConfig.sampleRate;
      final phase = 2.0 *
          math.pi *
          (AcousticConfig.chirpStartHz * t + 0.5 * k * t * t);
      final w = win[i];
      final c = math.cos(phase) * w;
      final s = math.sin(phase) * w;
      _refCos[i] = c;
      _refSin[i] = s;
      energy += c * c + s * s;
    }
    _refNorm = math.sqrt(energy * 0.5);
  }

  /// Little-endian PCM16 bayt chunk'ını işler.
  void processPcmBytes(Uint8List pcmBytes) {
    final doubles = AcousticModulator.pcmBytesToDoubles(pcmBytes);
    processSamples(doubles);
  }

  /// Normalize edilmiş [-1.0, 1.0] ses örneklerini işler.
  void processSamples(List<double> samples) {
    final emitSpectrum = onSpectrumUpdated != null;

    for (int i = 0; i < samples.length; i++) {
      final x = samples[i];
      _chirpBuf.add(_chirpFilter.processSample(x));
      _bfskBuf.add(_bfskFilter.processSample(x));

      if (emitSpectrum) {
        _fftRing.add(x);
        _samplesSinceSpectrum++;
        if (_fftRing.length > _fftSize * 2) {
          _fftRing.removeRange(0, _fftRing.length - _fftSize);
        }
        if (_samplesSinceSpectrum >= _fftSize && _fftRing.length >= _fftSize) {
          _samplesSinceSpectrum = 0;
          onSpectrumUpdated!(Fft.analyzeBand(_fftRing, fftSize: _fftSize));
        }
      }
    }

    _processStateMachine();
    _trimBuffersIfNeeded();
  }

  /// Tüm tamponları ve filtre durumlarını sıfırlar.
  void reset() {
    _chirpFilter.reset();
    _bfskFilter.reset();
    _chirpBuf.clear();
    _bfskBuf.clear();
    _fftRing.clear();
    _searchIdx = 0;
    _samplesSinceSpectrum = 0;
    _noiseFloorRms = 1e-4;
    _resetLock();
  }

  void _resetLock() {
    _lockedChirpStart = null;
    _lockedChirpScore = 0.0;
    _expectedWireBytes = null;
    _syncOffsetAdjust = 0;
    _headerLengthBitsRepaired = 0;
  }

  void _processStateMachine() {
    const chirpLen = AcousticConfig.chirpSamples;
    const guardLen = AcousticConfig.chirpGuardSamples;
    const symTotal = AcousticConfig.symbolTotalSamples;

    while (true) {
      if (_lockedChirpStart == null) {
        final maxSearchStart =
            _chirpBuf.length - chirpLen - _peakLookaheadSamples;
        if (_searchIdx > maxSearchStart) {
          break;
        }

        final blockRms = _rms(_chirpBuf, _searchIdx, chirpLen);
        if (blockRms < _noiseFloorRms * 1.4 && blockRms < 0.004) {
          _noiseFloorRms = 0.98 * _noiseFloorRms + 0.02 * blockRms;
          _searchIdx += chirpLen ~/ 4;
          continue;
        }

        final coarseScore = _quadratureCorrelation(_searchIdx, step: 4);
        if (coarseScore < AcousticConfig.chirpCorrelationThreshold) {
          _searchIdx += _coarseStep;
          continue;
        }

        var bestPos = _searchIdx;
        var bestScore = coarseScore;
        final peakEnd = math.min(
          _searchIdx + _peakLookaheadSamples,
          _chirpBuf.length - chirpLen,
        );
        for (int p = _searchIdx; p <= peakEnd; p += _coarseStep) {
          final score = _quadratureCorrelation(p, step: 4);
          if (score > bestScore) {
            bestScore = score;
            bestPos = p;
          }
        }

        final refineStart = math.max(0, bestPos - _coarseStep);
        final refineEnd =
            math.min(bestPos + _coarseStep, _chirpBuf.length - chirpLen);
        for (int p = refineStart; p <= refineEnd; p += _fineStep) {
          final score = _quadratureCorrelation(p, step: 2);
          if (score > bestScore) {
            bestScore = score;
            bestPos = p;
          }
        }

        _lockedChirpStart = bestPos;
        _lockedChirpScore = bestScore;
        _expectedWireBytes = null;
        _syncOffsetAdjust = 0;
        _headerLengthBitsRepaired = 0;
      }

      final startPos = _lockedChirpStart!;
      final baseDataStart = startPos + chirpLen + guardLen;

      // 1. BFSK Sync (8 bit) + Hamming(8,4) Uzunluk (16 bit)
      if (_expectedWireBytes == null) {
        final neededForHeader = baseDataStart + 240 + 24 * symTotal;
        if (_bfskBuf.length < neededForHeader) {
          break;
        }

        const candidateOffsets = [0, -120, 120, -240, 240];
        int? matchedOffset;
        for (final adj in candidateOffsets) {
          final syncStart = baseDataStart + adj;
          if (syncStart < 0) continue;
          final syncVal = _readBfskByte(syncStart).byteValue;
          if (syncVal == AcousticConfig.syncByte) {
            matchedOffset = adj;
            break;
          }
        }

        if (matchedOffset == null) {
          _searchIdx = startPos + 120;
          _resetLock();
          continue;
        }

        _syncOffsetAdjust = matchedOffset;
        final lenStart = baseDataStart + _syncOffsetAdjust + 8 * symTotal;
        final lenHiCode = _readBfskByte(lenStart).byteValue;
        final lenLoCode = _readBfskByte(lenStart + 8 * symTotal).byteValue;
        final lenRes = Hamming84.decodeSingleByte(lenHiCode, lenLoCode);

        const minWireLen = PacketCodec.headerSize + PacketCodec.crcSize;
        if (lenRes.uncorrectable ||
            lenRes.value < minWireLen ||
            lenRes.value > 255) {
          _searchIdx = startPos + 240;
          _resetLock();
          continue;
        }

        _expectedWireBytes = lenRes.value;
        _headerLengthBitsRepaired = lenRes.correctedBits;
      }

      // 2. Gray-kodlu MFSK sembollerini oku, de-interleave ve FEC onarımı yap
      final wireByteCount = _expectedWireBytes!;
      final bitsPerSym = config.modulation.bitsPerSymbol;
      final payloadSymbolCount =
          BitPacker.symbolCountForBytes(wireByteCount, bitsPerSym);
      final payloadStart = baseDataStart + _syncOffsetAdjust + 24 * symTotal;
      final payloadEnd = payloadStart + payloadSymbolCount * symTotal;

      if (_bfskBuf.length < payloadEnd) {
        break;
      }

      final symbols = List<int>.filled(payloadSymbolCount, 0);
      var snrSum = 0.0;
      for (int s = 0; s < payloadSymbolCount; s++) {
        final det =
            _payloadGoertzel.detectSymbol(_bfskBuf, payloadStart + s * symTotal);
        symbols[s] = det.symbolIndex;
        snrSum += det.snrRatio;
      }

      final avgSnr =
          payloadSymbolCount == 0 ? 0.0 : snrSum / payloadSymbolCount;
      final interleavedWire = BitPacker.unpackSymbolsToBytes(
        symbols,
        bitsPerSym,
        wireByteCount,
        useGrayCode: true,
      );
      final fecWire =
          BitPacker.deinterleaveBytes(interleavedWire, config.interleaveDepth);
      final fecResult = FecCodec.decode(
        fecWire,
        config.fecMode,
        rsParityBytes: config.rsParityBytes,
      );

      final decodeResult = fecResult.uncorrectable
          ? PacketDecodeResult.fail(
              'FEC hata kapasitesi aşıldı (${config.fecMode.label}).',
            )
          : PacketCodec.decode(fecResult.data);

      onFrameDecoded(
        DecodedFrameEvent(
          result: decodeResult,
          chirpCorrelation: _lockedChirpScore,
          averageSnr: avgSnr,
          fecCorrectedErrors: fecResult.correctedErrors,
          fecUncorrectable: fecResult.uncorrectable,
          headerLengthBitsRepaired: _headerLengthBitsRepaired,
        ),
      );

      _consumeSamples(payloadEnd);
      _resetLock();
    }
  }

  _DecodedByte _readBfskByte(int bitStreamStart) {
    var value = 0;
    var snrSum = 0.0;
    for (int i = 0; i < 8; i++) {
      final res = _headerGoertzel.detectSymbol(
        _bfskBuf,
        bitStreamStart + i * AcousticConfig.symbolTotalSamples,
      );
      value = (value << 1) | res.symbolIndex;
      snrSum += res.snrRatio;
    }
    return _DecodedByte(value, snrSum / 8.0);
  }

  double _quadratureCorrelation(int start, {int step = 1}) {
    var sumI = 0.0;
    var sumQ = 0.0;
    var sigEnergy = 0.0;
    var refEnergy = 0.0;
    const n = AcousticConfig.chirpSamples;

    for (int i = 0; i < n; i += step) {
      final x = _chirpBuf[start + i];
      final rc = _refCos[i];
      final rs = _refSin[i];
      sumI += x * rc;
      sumQ += x * rs;
      sigEnergy += x * x;
      refEnergy += rc * rc + rs * rs;
    }

    if (sigEnergy < 1e-10 || refEnergy < 1e-10) return 0.0;
    final envelope = math.sqrt(sumI * sumI + sumQ * sumQ);
    final denom = math.sqrt(sigEnergy * (refEnergy * 0.5));
    final score = envelope / denom;
    return _refNorm > 0 ? score.clamp(0.0, 1.0) : 0.0;
  }

  double _rms(List<double> buf, int start, int length) {
    var sum = 0.0;
    var count = 0;
    for (int i = 0; i < length; i += 4) {
      final v = buf[start + i];
      sum += v * v;
      count++;
    }
    return count == 0 ? 0.0 : math.sqrt(sum / count);
  }

  void _consumeSamples(int count) {
    if (count <= 0) return;
    if (count >= _chirpBuf.length) {
      _chirpBuf.clear();
      _bfskBuf.clear();
      _searchIdx = 0;
      return;
    }
    _chirpBuf.removeRange(0, count);
    _bfskBuf.removeRange(0, count);
    _searchIdx = 0;
  }

  void _trimBuffersIfNeeded() {
    if (_lockedChirpStart != null) return;
    if (_chirpBuf.length <= _maxBufferSamples) return;

    final keepFrom = math.max(0, _searchIdx - AcousticConfig.chirpSamples);
    if (keepFrom > 0) {
      _consumeSamples(keepFrom);
    }
  }
}

class _DecodedByte {
  final int byteValue;
  final double avgSnr;

  const _DecodedByte(this.byteValue, this.avgSnr);
}
