// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../controller/transfer_controller.dart';
import '../protocol/arq_session.dart';
import '../protocol/meta_payload.dart';
import 'lab_screen.dart';
import 'spectrum_widget.dart';

/// Tek ekranlı, minimalist ultrasonik metin ve dosya aktarım arayüzü.
class HomeScreen extends StatefulWidget {
  final TransferController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _messageController = TextEditingController();

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _onSendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    _messageController.clear();
    FocusScope.of(context).unfocus();
    await widget.controller.sendTextMessage(text);
  }

  void _openLab() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LabScreen(controller: widget.controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        return Scaffold(
          backgroundColor: const Color(0xFF0E1116),
          body: SafeArea(
            child: Column(
              children: [
                _buildTopBar(ctrl),
                const Divider(height: 1, color: Color(0xFF232833)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: SpectrumWidget(
                    snapshot: ctrl.latestSpectrum,
                    modulation: ctrl.acousticConfig.modulation,
                    height: 68,
                    compact: true,
                  ),
                ),
                if (ctrl.activeTransfer != null)
                  _buildProgressBanner(ctrl.activeTransfer!),
                Expanded(child: _buildFeed(ctrl)),
                const Divider(height: 1, color: Color(0xFF232833)),
                _buildBottomControls(ctrl),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(TransferController ctrl) {
    final Color badgeColor;
    final IconData badgeIcon;
    switch (ctrl.connectionState) {
      case PeerConnectionState.connected:
        badgeColor = const Color(0xFF2ECC71);
        badgeIcon = Icons.check_circle_rounded;
        break;
      case PeerConnectionState.searching:
        badgeColor = const Color(0xFFF5A623);
        badgeIcon = Icons.radar_rounded;
        break;
      case PeerConnectionState.disconnected:
        badgeColor = const Color(0xFF7B8794);
        badgeIcon = Icons.link_off_rounded;
        break;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(badgeIcon, size: 18, color: badgeColor),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        ctrl.connectionLabel,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: ctrl.isBusy ? null : ctrl.toggleListening,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        ctrl.isListening
                            ? Icons.hearing_rounded
                            : Icons.hearing_disabled_rounded,
                        size: 13,
                        color: ctrl.isListening
                            ? const Color(0xFF4DA3FF)
                            : const Color(0xFF6B7280),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          ctrl.statusMessage ??
                              '${ctrl.acousticConfig.profileLabel} • '
                              '${ctrl.isListening ? 'Dinleme açık' : 'Kapalı'}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9AA5B1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Spektrum & Deney Laboratuvarı',
            onPressed: _openLab,
            icon: const Icon(
              Icons.science_outlined,
              color: Color(0xFF94A3B8),
              size: 21,
            ),
          ),
          const SizedBox(width: 2),
          FilledButton.tonalIcon(
            onPressed: ctrl.isBusy ? null : ctrl.pingDevices,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1E293B),
              foregroundColor: const Color(0xFF60A5FA),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
            label: const Text('Ping At'),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBanner(TransferProgressEvent event) {
    final percent = (event.progress * 100).round();
    final Color barColor;
    if (event.checksumOk == true) {
      barColor = const Color(0xFF2ECC71);
    } else if (event.checksumOk == false) {
      barColor = const Color(0xFFE74C3C);
    } else {
      barColor = const Color(0xFF4DA3FF);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: const Color(0xFF151A23),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                event.direction == TransferDirection.outgoing
                    ? Icons.upload_rounded
                    : Icons.download_rounded,
                size: 16,
                color: barColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${event.name} • ${event.statusText}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                ),
              ),
              Text(
                '%$percent',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: barColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: event.progress,
              minHeight: 5,
              backgroundColor: const Color(0xFF232A36),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeed(TransferController ctrl) {
    if (ctrl.items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.graphic_eq_rounded,
                size: 42,
                color: Color(0xFF334155),
              ),
              SizedBox(height: 12),
              Text(
                'Henüz mesaj veya dosya aktarımı yok',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFCBD5E1),
                ),
              ),
              SizedBox(height: 6),
              Text(
                'AcousticCore (18.0–19.5 kHz MFSK + FEC) hazır. '
                'Cihaz bulmak için "Ping At" butonuna dokunun.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: ctrl.items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _buildFeedCard(ctrl.items[index]),
    );
  }

  Widget _buildFeedCard(FeedItem item) {
    final isOut = item.direction == TransferDirection.outgoing;
    final cardColor = item.isSystem
        ? const Color(0xFF161B22)
        : isOut
            ? const Color(0xFF162235)
            : const Color(0xFF182026);

    final timeStr =
        '${item.timestamp.hour.toString().padLeft(2, '0')}:'
        '${item.timestamp.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF262D3B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                item.isSystem
                    ? Icons.info_outline_rounded
                    : item.kind == TransferKind.file
                        ? Icons.insert_drive_file_rounded
                        : Icons.chat_bubble_outline_rounded,
                size: 15,
                color: const Color(0xFF94A3B8),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ),
              Text(
                timeStr,
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.body,
            style: const TextStyle(
              fontSize: 14.5,
              color: Colors.white,
              height: 1.35,
            ),
          ),
          if (item.checksumVerified != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                _buildChecksumChip(item.checksumVerified!, item.sha256Short),
                if (item.fecRepairedErrors > 0)
                  Text(
                    'FEC onarım: ${item.fecRepairedErrors}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF38BDF8),
                    ),
                  ),
                if (item.retransmittedCount > 0)
                  Text(
                    'ARQ tekrar: ${item.retransmittedCount}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFFF5A623),
                    ),
                  ),
              ],
            ),
          ],
          if (item.savedPath != null) ...[
            const SizedBox(height: 6),
            Text(
              'Kaydedildi: ${item.savedPath}',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF60A5FA)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChecksumChip(bool ok, String? shortHash) {
    final color = ok ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C);
    final label = ok
        ? 'SHA-256 doğrulandı${shortHash != null ? ' ($shortHash)' : ''}'
        : 'SHA-256 başarısız';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(36),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.verified_rounded : Icons.error_outline_rounded,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomControls(TransferController ctrl) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _messageController,
            enabled: !ctrl.isBusy,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _onSendMessage(),
            style: const TextStyle(color: Colors.white, fontSize: 14.5),
            decoration: InputDecoration(
              hintText: 'Mesajınızı yazın...',
              hintStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: const Color(0xFF161B22),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF262D3B)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF262D3B)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF4DA3FF)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: ctrl.isBusy ? null : _onSendMessage,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: const Text(
                    'Mesaj Gönder',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: ctrl.isBusy ? null : ctrl.pickAndSendFile,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFE2E8F0),
                    side: const BorderSide(color: Color(0xFF334155)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.attach_file_rounded, size: 18),
                  label: const Text(
                    'Dosya Gönder',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
