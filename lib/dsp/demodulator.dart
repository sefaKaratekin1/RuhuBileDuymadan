import 'dart:math' as math;
import 'dart:typed_data';

import '../protocol/packet.dart';
import 'bandpass_filter.dart';
import 'dsp_config.dart';
import 'goertzel.dart';
import 'modulator.dart';
import 'windowing.dart';

/// Demodülatör tarafından üretilen çözülmüş çerçeve olayı.
class DecodedFrameEvent {
  final PacketDecodeResult result;
  final double chirpCorrelation;
  final double averageSnr;

  const DecodedFrameEvent({
    required this.result,
    required this.chirpCorrelation,
    required this.averageSnr,
  });
}

/// 48 kHz ham ses akışını gerçek zamanlı olarak işleyip chirp algılaması,
/// bandpass filtreleme ve Goertzel BFSK demodülasyonu yapan alıcı motor.
class UltrasonicDemodulator {
  final void Function(DecodedFrameEvent event) onFrameDecoded;

  final BandpassFilter _chirpFilter = BandpassFilter.chirp();
  final BandpassFilter _bfskFilter = BandpassFilter.bfsk();
  final GoertzelDetector _goertzel = GoertzelDetector();

  late final Float64List _refCos;
  late final Float64List _refSin;
  late final double _refNorm;

  /// Sürekli filtrelenmiş örnek tamponları.
  final List<double> _chirpBuf = <double>[];
  final List<double> _bfskBuf = <double>[];

  /// Arama imleci (chirp başlangıç adayı).
  int _searchIdx = 0;

  /// Adaptif gürültü tabanı (RMS tahmini).
  double _noiseFloorRms = 1e-4;

  /// Bellek taşmasını önlemek için üst tampon sınırı (~4 saniye).
  static const int _maxBufferSamples = DspConfig.sampleRate * 4;

  /// Kaba tarama ve ince hizalama adımları.
  static const int _coarseStep = 16;
  static const int _fineStep = 2;

  /// Tepe değerinin yerel maksimum olduğunu doğrulamak için ileri bakış penceresi.
  static const int _peakLookaheadSamples = 1920; // 40 ms

  /// Sabit çerçeve başlık boyutu: magic(2) + type(1) + pktNo(2) + total(2) + len(2).
  static const int _headerByteCount = 9;
  static const int _crcByteCount = 4;
  static const int _maxPayloadLen = 128;

  /// Eşleşme kilidi sırasında bekleme durumu.
  int? _lockedChirpStart;
  double _lockedChirpScore = 0.0;
  int? _expectedFrameBytes; // header + payload + crc
  int _syncOffsetAdjust = 0;

  UltrasonicDemodulator({required this.onFrameDecoded}) {
    final n = DspConfig.chirpSamples;
    final win = Windowing.tukeyWindow(n, alpha: DspConfig.chirpTukeyAlpha);
    _refCos = Float64List(n);
    _refSin = Float64List(n);

    final duration = n / DspConfig.sampleRate;
    final k = (DspConfig.chirpEndHz - DspConfig.chirpStartHz) / duration;
    var energy = 0.0;

    for (int i = 0; i < n; i++) {
      final t = i / DspConfig.sampleRate;
      final phase = 2.0 *
          math.pi *
          (DspConfig.chirpStartHz * t + 0.5 * k * t * t);
      final w = win[i];
      final c = math.cos(phase) * w;
      final s = math.sin(phase) * w;
      _refCos[i] = c;
      _refSin[i] = s;
      // Karmaşık eşlenik enerji = |c + js|^2; tekil reel sinyal için ortalama 0.5*E.
      energy += c * c + s * s;
    }
    _refNorm = math.sqrt(energy * 0.5);
  }

  /// Little-endian PCM16 bayt chunk'ını işler.
  void processPcmBytes(Uint8List pcmBytes) {
    final doubles = UltrasonicModulator.pcmBytesToDoubles(pcmBytes);
    processSamples(doubles);
  }

  /// Normalize edilmiş [-1.0, 1.0] ses örneklerini işler.
  void processSamples(List<double> samples) {
    for (int i = 0; i < samples.length; i++) {
      final x = samples[i];
      _chirpBuf.add(_chirpFilter.processSample(x));
      _bfskBuf.add(_bfskFilter.processSample(x));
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
    _searchIdx = 0;
    _noiseFloorRms = 1e-4;
    _resetLock();
  }

  void _resetLock() {
    _lockedChirpStart = null;
    _lockedChirpScore = 0.0;
    _expectedFrameBytes = null;
    _syncOffsetAdjust = 0;
  }

  void _processStateMachine() {
    final chirpLen = DspConfig.chirpSamples;
    const guardLen = DspConfig.chirpGuardSamples;
    const bitTotal = DspConfig.bitTotalSamples;

    while (true) {
      if (_lockedChirpStart == null) {
        // Chirp aramak için yeterli örnek + tepe doğrulama penceresi gerekli.
        final maxSearchStart =
            _chirpBuf.length - chirpLen - _peakLookaheadSamples;
        if (_searchIdx > maxSearchStart) {
          break;
        }

        // Hızlı enerji kapısı: gürültü seviyesindeki blokları doğrudan atla.
        final blockRms = _rms(_chirpBuf, _searchIdx, chirpLen);
        if (blockRms < _noiseFloorRms * 1.4 && blockRms < 0.004) {
          _noiseFloorRms = 0.98 * _noiseFloorRms + 0.02 * blockRms;
          _searchIdx += chirpLen ~/ 4;
          continue;
        }

        final coarseScore = _quadratureCorrelation(_searchIdx, step: 4);
        if (coarseScore < DspConfig.chirpCorrelationThreshold) {
          _searchIdx += _coarseStep;
          continue;
        }

        // İnce tepe araması (ilerideki _peakLookaheadSamples içinde en yüksek korelasyon).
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

        // Bulunan adayın ±_coarseStep çevresinde tam hizalama.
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
        _expectedFrameBytes = null;
        _syncOffsetAdjust = 0;
      }

      final startPos = _lockedChirpStart!;
      final baseDataStart = startPos + chirpLen + guardLen;

      // 1. Sync baytı (8 bit = 10101011) çöz.
      if (_expectedFrameBytes == null) {
        final neededForSyncAndHeader =
            baseDataStart + 120 + (1 + _headerByteCount) * 8 * bitTotal;
        if (_bfskBuf.length < neededForSyncAndHeader) {
          break;
        }

        const candidateOffsets = [0, -120, 120, -240, 240];
        int? matchedOffset;
        for (final adj in candidateOffsets) {
          final syncStart = baseDataStart + adj;
          if (syncStart < 0) continue;
          final byteVal = _readByte(syncStart).byteValue;
          if (byteVal == DspConfig.syncByte) {
            matchedOffset = adj;
            break;
          }
        }

        if (matchedOffset == null) {
          // Yanlış chirp tetiklemesi; kilidi bırakıp aramaya devam et.
          _searchIdx = startPos + 120;
          _resetLock();
          continue;
        }

        _syncOffsetAdjust = matchedOffset;
        final headerStart = baseDataStart + _syncOffsetAdjust + 8 * bitTotal;
        final headerBytes = Uint8List(_headerByteCount);
        for (int i = 0; i < _headerByteCount; i++) {
          headerBytes[i] = _readByte(headerStart + i * 8 * bitTotal).byteValue;
        }

        // Magic ve uzunluk ön kontrolü.
        final magicOk = headerBytes[0] == PacketCodec.magic0 &&
            headerBytes[1] == PacketCodec.magic1;
        final typeOk = PacketType.fromCode(headerBytes[2]) != null;
        final dataLen = (headerBytes[7] << 8) | headerBytes[8];

        if (!magicOk || !typeOk || dataLen > _maxPayloadLen) {
          _searchIdx = startPos + 240;
          _resetLock();
          continue;
        }

        _expectedFrameBytes = _headerByteCount + dataLen + _crcByteCount;
      }

      // 2. Tüm çerçeve baytları tampona girdiğinde çöz ve CRC-32 kontrol et.
      final frameByteCount = _expectedFrameBytes!;
      final frameStart = baseDataStart + _syncOffsetAdjust + 8 * bitTotal;
      final frameEnd = frameStart + frameByteCount * 8 * bitTotal;
      if (_bfskBuf.length < frameEnd) {
        break;
      }

      final frameBytes = Uint8List(frameByteCount);
      var snrSum = 0.0;
      for (int i = 0; i < frameByteCount; i++) {
        final decoded = _readByte(frameStart + i * 8 * bitTotal);
        frameBytes[i] = decoded.byteValue;
        snrSum += decoded.avgSnr;
      }

      final avgSnr = snrSum / frameByteCount;
      final decodeResult = PacketCodec.decode(frameBytes);

      onFrameDecoded(
        DecodedFrameEvent(
          result: decodeResult,
          chirpCorrelation: _lockedChirpScore,
          averageSnr: avgSnr,
        ),
      );

      // Tamponu tüketilen çerçevenin sonrasına ilerlet.
      _consumeSamples(frameEnd);
      _resetLock();
    }
  }

  _DecodedByte _readByte(int bitStreamStart) {
    var value = 0;
    var snrSum = 0.0;
    for (int i = 0; i < 8; i++) {
      final bitStart = bitStreamStart + i * DspConfig.bitTotalSamples;
      final res = _goertzel.detectBit(_bfskBuf, bitStart);
      value = (value << 1) | res.bit;
      snrSum += res.snrRatio;
    }
    return _DecodedByte(value, snrSum / 8.0);
  }

  double _quadratureCorrelation(int start, {int step = 1}) {
    var sumI = 0.0;
    var sumQ = 0.0;
    var sigEnergy = 0.0;
    var refEnergy = 0.0;
    final n = DspConfig.chirpSamples;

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
    // adım faktörünü koruyarak normalize korelasyon döndür.
    final score = envelope / denom;
    return _refNorm > 0 ? score.clamp(0.0, 1.0) : 0.0;
  }

  double _rms(List<double> buf, int start, int length) {
    var sum = 0.0;
    // Hızlı enerji kapısı için 4'er atlayarak örnekle.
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

    final keepFrom = math.max(0, _searchIdx - DspConfig.chirpSamples);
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
