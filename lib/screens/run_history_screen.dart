import 'package:flutter/material.dart';
import '../models/run_record.dart';
import '../services/blockchain_service.dart';
import '../services/run_history_service.dart';
import 'run_summary_screen.dart';
import '../theme/duo_theme.dart';
import '../utils/human_error.dart';

/// Daftar riwayat lari. Dibuka dari kotak Statistik Kompetisi di ProfileScreen:
/// Navigator.push(context, MaterialPageRoute(builder: (_) => RunHistoryScreen(blockchainService: ...)));
class RunHistoryScreen extends StatefulWidget {
  /// Opsional. Jika null, dipakai BlockchainService() (singleton).
  final BlockchainService? blockchainService;

  const RunHistoryScreen({super.key, this.blockchainService});

  @override
  State<RunHistoryScreen> createState() => _RunHistoryScreenState();
}

class _RunHistoryScreenState extends State<RunHistoryScreen> {
  late Future<List<RunRecord>> _future;

  @override
  void initState() {
    super.initState();
    _future = RunHistoryService().loadAll();
  }

  void _reload() => setState(() => _future = RunHistoryService().loadAll());

  @override
  Widget build(BuildContext context) {
    final palette = DuoColors.of(context);
    final bc = widget.blockchainService ?? BlockchainService();

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        iconTheme: IconThemeData(color: palette.textPrimary),
        backgroundColor: palette.surface,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: palette.surfaceBorder, width: 2)),
        title: Text(
          'RIWAYAT LARI',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
            fontSize: 18,
            color: palette.textPrimary,
          ),
        ),
      ),
      body: FutureBuilder<List<RunRecord>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      HumanError.toMessage(
                        snap.error,
                        defaultMessage: 'Gagal memuat riwayat lari.',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _reload,
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            );
          }
          final runs = snap.data ?? [];
          if (runs.isEmpty) {
            return Center(
              child: Text('Belum ada riwayat lari.', style: TextStyle(color: palette.textSecondary)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: runs.length,
            separatorBuilder: (context, index) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final r = runs[i];
              return Dismissible(
                key: ValueKey(r.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  decoration: BoxDecoration(
                      color: Colors.redAccent, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.delete_rounded, color: Colors.white),
                ),
                onDismissed: (_) async {
                  final messenger = ScaffoldMessenger.of(context);
                  try {
                    await RunHistoryService().delete(r.id);
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(HumanError.toMessage(
                            e,
                            defaultMessage: 'Gagal menghapus riwayat lari.',
                          )),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  }
                  if (mounted) _reload();
                },
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RunSummaryScreen(record: r, blockchainService: bc),
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: palette.surfaceBorder, width: 1.5),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          r.completed ? Icons.emoji_events_rounded : Icons.directions_run_rounded,
                          color: r.completed ? palette.streakGold : palette.primaryBlue,
                          size: 30,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.eventTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: palette.textPrimary, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 2),
                              Text(RunFormat.date(r.startedAt),
                                  style: TextStyle(color: palette.textSecondary, fontSize: 11)),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('${r.distanceKm.toStringAsFixed(2)} km',
                                style: TextStyle(
                                    color: palette.primaryBlue, fontWeight: FontWeight.bold)),
                            Text(
                              '${RunFormat.duration(r.durationSeconds)} • ${RunFormat.pace(r.avgPaceSecPerKm)}/km',
                              style: TextStyle(color: palette.textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}