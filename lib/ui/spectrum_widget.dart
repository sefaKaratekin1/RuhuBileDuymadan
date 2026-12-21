// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../acoustic_core/acoustic_core.dart';

/// 16–22 kHz arası canlı Radix-2 FFT spektrum görselleştiricisi.
///
/// Hem veri aktarımı sırasında taşıyıcı sinyalleri gösterir hem de
/// air-gapped ortamlarda ultrasonik sızıntı/gizli kanal monitörü görevi görür.
class SpectrumWidget extends StatelessWidget {
  final SpectrumSnapshot? snapshot;
  final ModulationScheme modulation;
  final double height;
  final bool compact;

  const SpectrumWidget({
    super.key,
    required this.snapshot,
    required this.modulation,
    this.height = 140,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final snap = snapshot;
    final alert = snap?.ultrasonicActivityDetected ?? false;
    final borderColor =
        alert ? const Color(0xFFF5A623) : const Color(0xFF232A36);

    return Container(
      height: height,
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
        color: const Color(0xFF12161E),
        borderRadius: BorderRadius.circular(compact ? 8 : 12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                alert ? Icons.warning_amber_rounded : Icons.ssid_chart_rounded,
                size: compact ? 13 : 15,
                color: alert
                    ? const Color(0xFFF5A623)
                    : const Color(0xFF4DA3FF),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  alert
                      ? 'Ultrasonik aktivite algılandı (${snap!.peakFreqHz.round()} Hz)'
                      : '16–22 kHz FFT Spektrum (${modulation.label})',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11 : 12,
                    fontWeight: FontWeight.w600,
                    color: alert
                        ? const Color(0xFFF5A623)
                        : const Color(0xFF94A3B8),
                  ),
                ),
              ),
              Text(
                snap == null
                    ? 'Bekleniyor'
                    : 'Tepe: ${(snap.peakFreqHz / 1000).toStringAsFixed(2)} kHz • SNR: ${snap.estimatedSnrDb.toStringAsFixed(1)} dB',
                style: TextStyle(
                  fontSize: compact ? 10 : 11,
                  color: const Color(0xFFCBD5E1),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 5 : 8),
          Expanded(
            child: CustomPaint(
              size: Size.infinite,
              painter: _SpectrumPainter(
                snapshot: snap,
                carriersHz: modulation.carrierFrequenciesHz,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  final SpectrumSnapshot? snapshot;
  final List<double> carriersHz;

  _SpectrumPainter({
    required this.snapshot,
    required this.carriersHz,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final minFreq = snapshot?.minFreqHz ?? 16000.0;
    final maxFreq = snapshot?.maxFreqHz ?? 22000.0;
    final span = (maxFreq - minFreq) <= 0 ? 6000.0 : (maxFreq - minFreq);

    // 18.0–19.5 kHz hedef veri bandı vurgusu
    final bandStart = ((18000.0 - minFreq) / span).clamp(0.0, 1.0) * size.width;
    final bandEnd = ((19500.0 - minFreq) / span).clamp(0.0, 1.0) * size.width;
    final bandPaint = Paint()..color = const Color(0xFF2563EB).withAlpha(24);
    canvas.drawRect(
      Rect.fromLTRB(bandStart, 0, bandEnd, size.height),
      bandPaint,
    );

    // Taşıyıcı frekans çizgileri
    final markerPaint = Paint()
      ..color = const Color(0xFF60A5FA).withAlpha(90)
      ..strokeWidth = 1.0;
    for (final freq in carriersHz) {
      final x = ((freq - minFreq) / span).clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), markerPaint);
    }

    // FFT sütunları
    final mags = snapshot?.normalizedMagnitudes;
    if (mags == null || mags.isEmpty) {
      final basePaint = Paint()
        ..color = const Color(0xFF334155)
        ..strokeWidth = 1.2;
      canvas.drawLine(
        Offset(0, size.height - 2),
        Offset(size.width, size.height - 2),
        basePaint,
      );
      return;
    }

    final barWidth = size.width / mags.length;
    final barPaint = Paint();
    for (int i = 0; i < mags.length; i++) {
      final val = mags[i];
      final freq = minFreq + (i / mags.length) * span;
      final inBand = freq >= 17900.0 && freq <= 19600.0;
      barPaint.color = inBand
          ? (val > 0.55 ? const Color(0xFF2ECC71) : const Color(0xFF38BDF8))
          : const Color(0xFF475569);
      final h = (val * size.height).clamp(1.0, size.height);
      canvas.drawRect(
        Rect.fromLTWH(
          i * barWidth,
          size.height - h,
          barWidth > 1.5 ? barWidth - 0.8 : barWidth,
          h,
        ),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) {
    return oldDelegate.snapshot != snapshot ||
        oldDelegate.carriersHz != carriersHz;
  }
}
