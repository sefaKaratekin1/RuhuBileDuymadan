import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../acoustic_core/acoustic_core.dart';
import '../controller/transfer_controller.dart';
import 'spectrum_widget.dart';

List<BenchmarkResult> _runBenchmarkIsolate(int trials) {
  return AcousticBenchmark.runSuite(
    modulations: const [
      ModulationScheme.bfsk,
      ModulationScheme.mfsk4,
      ModulationScheme.mfsk8,
    ],
    fecModes: const [
      FecMode.none,
      FecMode.hamming84,
      FecMode.reedSolomon,
    ],
    snrDbLevels: const [-22.0, -19.0, -16.0],
    trials: trials,
  );
}

/// TÜBİTAK 2204-A Ölçüm, Spektrum Analiz ve Karşılaştırmalı BER/SNR Deney Ekranı.
class LabScreen extends StatefulWidget {
  final TransferController controller;

  const LabScreen({super.key, required this.controller});

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  bool _runningBenchmark = false;
  List<BenchmarkResult> _results = const [];
  String? _exportMessage;

  Future<void> _startBenchmark() async {
    if (_runningBenchmark) return;
    setState(() {
      _runningBenchmark = true;
      _exportMessage = null;
    });
    try {
      final results = await compute(_runBenchmarkIsolate, 12);
      if (!mounted) return;
      setState(() {
        _results = results;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exportMessage = 'Deney hatası: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _runningBenchmark = false;
        });
      }
    }
  }

  Future<void> _exportCsv() async {
    if (_results.isEmpty) return;
    try {
      final csv = AcousticBenchmark.toCsv(_results);
      final location = await widget.controller.exportBenchmarkCsv(csv);
      if (!mounted) return;
      setState(() {
        _exportMessage = 'CSV kaydedildi: $location';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exportMessage = 'CSV kaydedilemedi: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final cfg = ctrl.acousticConfig;
        return Scaffold(
          backgroundColor: const Color(0xFF0E1116),
          appBar: AppBar(
            backgroundColor: const Color(0xFF12161E),
            elevation: 0,
            title: const Text(
              'AcousticCore Laboratuvar',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SpectrumWidget(
                snapshot: ctrl.latestSpectrum,
                modulation: cfg.modulation,
                height: 170,
              ),
              const SizedBox(height: 12),
              _buildTelemetryRow(ctrl),
              const SizedBox(height: 16),
              _buildSectionTitle('Modülasyon Şeması (18.0–19.5 kHz)'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: ModulationScheme.values.map((scheme) {
                  final selected = cfg.modulation == scheme;
                  return ChoiceChip(
                    selected: selected,
                    label: Text(
                      '${scheme.label} (${scheme.rawBitRateBps.round()} bps)',
                    ),
                    onSelected: ctrl.isBusy
                        ? null
                        : (_) => ctrl.updateAcousticConfig(modulation: scheme),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              _buildSectionTitle('İleri Hata Düzeltme (FEC)'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: FecMode.values.map((mode) {
                  final selected = cfg.fecMode == mode;
                  return ChoiceChip(
                    selected: selected,
                    label: Text(mode.label),
                    onSelected: ctrl.isBusy
                        ? null
                        : (_) => ctrl.updateAcousticConfig(fecMode: mode),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              _buildSectionTitle('Karşılaştırmalı BER / SNR Deneyi'),
              const SizedBox(height: 6),
              const Text(
                'Sıfırdan yazılmış AcousticCore üzerinde 2/4/8-FSK ve '
                'FEC modlarını (-22, -19, -16 dB SNR + 4 ms yankı) karşılaştırır.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _runningBenchmark ? null : _startBenchmark,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: _runningBenchmark
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.science_rounded, size: 18),
                      label: Text(
                        _runningBenchmark ? 'Hesaplanıyor...' : 'Deneyi Başlat',
                      ),
                    ),
                  ),
                  if (_results.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _exportCsv,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('CSV'),
                    ),
                  ],
                ],
              ),
              if (_exportMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _exportMessage!,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF60A5FA)),
                ),
              ],
              if (_results.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildResultsTable(),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTelemetryRow(TransferController ctrl) {
    return Row(
      children: [
        Expanded(
          child: _metricCard(
            'FEC Onarım',
            '${ctrl.totalFecRepairs}',
            const Color(0xFF2ECC71),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _metricCard(
            'Son SNR',
            ctrl.lastSnrRatio <= 0
                ? '-'
                : '${ctrl.lastSnrRatio.toStringAsFixed(1)}x',
            const Color(0xFF38BDF8),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _metricCard(
            'Sızıntı Uyarısı',
            '${ctrl.leakageAlertCount}',
            const Color(0xFFF5A623),
          ),
        ),
      ],
    );
  }

  Widget _metricCard(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF151A23),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF232A36)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    );
  }

  Widget _buildResultsTable() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF12161E),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF232A36)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 32,
          dataRowMaxHeight: 36,
          columnSpacing: 14,
          horizontalMargin: 12,
          columns: const [
            DataColumn(label: Text('Mod', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('FEC', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('SNR', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('BER', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('PER', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('Onarım', style: TextStyle(fontSize: 12))),
            DataColumn(label: Text('bps', style: TextStyle(fontSize: 12))),
          ],
          rows: _results.map((r) {
            final good = r.per == 0.0;
            return DataRow(
              cells: [
                DataCell(Text(r.modulation.label,
                    style: const TextStyle(fontSize: 11.5))),
                DataCell(Text(r.fecMode.shortLabel,
                    style: const TextStyle(fontSize: 11.5))),
                DataCell(Text('${r.snrDb.toStringAsFixed(0)} dB',
                    style: const TextStyle(fontSize: 11.5))),
                DataCell(Text(r.ber.toStringAsFixed(4),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: good
                          ? const Color(0xFF2ECC71)
                          : const Color(0xFFF5A623),
                    ))),
                DataCell(Text(r.per.toStringAsFixed(2),
                    style: const TextStyle(fontSize: 11.5))),
                DataCell(Text(r.avgCorrectedPerPacket.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 11.5))),
                DataCell(Text(r.effectiveBps.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 11.5))),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}
