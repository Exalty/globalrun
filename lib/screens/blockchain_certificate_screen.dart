import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/blockchain_record.dart';
import '../services/blockchain_service.dart';
import '../theme/duo_theme.dart';
import 'finisher_certificate_screen.dart';
import 'certificate_scanner_screen.dart';
import '../utils/human_error.dart';
import '../utils/safe_url_launcher.dart';

class BlockchainCertificateScreen extends StatefulWidget {
  final BlockchainService blockchainService;
  final Block? highlightBlock;

  const BlockchainCertificateScreen({
    super.key,
    required this.blockchainService,
    this.highlightBlock,
  });

  @override
  State<BlockchainCertificateScreen> createState() => _BlockchainCertificateScreenState();
}

class _BlockchainCertificateScreenState extends State<BlockchainCertificateScreen> {

  Future<void> _mintBlockToPolygon(Block block) async {
    final palette = DuoColors.of(context);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: palette.surfaceBorder, width: 2),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: palette.primaryBlue),
            const SizedBox(height: 18),
            Text(
              'Mencetak ke Polygon Amoy...',
              style: TextStyle(color: palette.textPrimary, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Text(
              'Menghubungkan ke smart contract on-chain...',
              style: TextStyle(color: palette.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );

    final res = await widget.blockchainService.mintToPolygonOnline(block);
    if (!mounted) return;
    Navigator.pop(context);

    if (res != null && res['success'] == true) {
      setState(_revalidate);
      final alreadyMinted = res['alreadyMinted'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: palette.questGreen,
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  alreadyMinted
                      ? 'Medali ini sudah tercatat on-chain di Polygon Amoy!'
                      : 'Medali berhasil dicetak on-chain di Polygon Amoy!',
                ),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      final rawErr = res?['error']?.toString() ?? '';
      String friendlyMsg = 'Gagal mencetak on-chain.';
      if (rawErr.toLowerCase().contains('insufficient funds') || rawErr.toLowerCase().contains('gas')) {
        friendlyMsg = 'Saldo wallet relayer tidak mencukupi untuk gas fee Polygon Amoy.';
      } else if (rawErr.contains('SocketException') ||
          rawErr.contains('Connection refused') ||
          rawErr.contains('tidak dapat dijangkau')) {
        friendlyMsg = 'Server backend belum terhubung. Pastikan server lokal berjalan.';
      } else if (rawErr.contains('TimeoutException')) {
        friendlyMsg = 'Koneksi ke Polygon RPC timeout saat menunggu blok. Coba beberapa saat lagi.';
      } else if (rawErr.isNotEmpty) {
        friendlyMsg = HumanError.toMessage(
          rawErr,
          defaultMessage: 'Gagal mencatat transaksi ke jaringan blockchain. Pastikan koneksi internet stabil.',
        );
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: palette.heartRed,
          content: Row(
            children: [
              const Icon(Icons.error_outline_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(child: Text(friendlyMsg)),
            ],
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool _loaded = false;
  bool isLedgerValid = true;
  int? _invalidIndex;

  @override
  void initState() {
    super.initState();
    // Muat ulang ledger terisolasi untuk akun yang sedang login
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      await widget.blockchainService.reloadForUser();
    } catch (e) {
      debugPrint('Error loading ledger: $e');
    } finally {
      if (mounted) {
        setState(() {
          _loaded = true;
          _revalidate();
        });
      }
    }
  }


  Future<void> _confirmClearLedger() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = DuoColors.of(ctx);
        return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: p.surfaceBorder, width: 2),
          ),
          title: Text('Kosongkan Medali?', style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w900)),
          content: Text(
            'Seluruh koleksi medali lokal akun ini akan dikosongkan.',
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Batal', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.bold)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: DuoColors.heartRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kosongkan', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      );
    },
    );
    if (ok == true) {
      await widget.blockchainService.clearLedger();
      if (mounted) {
        setState(_revalidate);
      }
    }
  }

  void _revalidate() {
    _invalidIndex = widget.blockchainService.findInvalidBlockIndex();
    isLedgerValid = _invalidIndex == null;
  }

  Color _tierColor(String tier, DuoColorPalette palette) {
    final isDark = palette.isDark;
    switch (tier) {
      case 'GOLD':
        return isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
      case 'SILVER':
        return isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B);
      case 'BRONZE':
        return isDark ? const Color(0xFFFB923C) : const Color(0xFFC2410C);
      default:
        return palette.textSecondary;
    }
  }

  void _showBlockDetail(Block block) {
    final palette = DuoColors.of(context);
    final tierColor = _tierColor(block.tier, palette);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: palette.surfaceBorder, width: 2),
      ),
      builder: (context) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: palette.surfaceBorder,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Icon(Icons.verified_rounded, color: palette.primaryBlue, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        block.isGenesis
                            ? 'Genesis Block #0'
                            : 'Blok #${block.index} Verified NFT Certificate',
                        style: TextStyle(
                            color: palette.textPrimary, fontWeight: FontWeight.w900, fontSize: 17),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (!block.isGenesis) ...[
                  _buildInfoRow(palette, 'Token ID', block.tokenId),
                  _buildInfoRow(palette, 'Tier Medali', block.tier, valueColor: tierColor),
                ],
                _buildInfoRow(palette, 'Participant', block.participantName),
                _buildInfoRow(palette, 'Event', block.raceTitle),
                _buildInfoRow(palette, 'Distance', '${block.distanceKm.toStringAsFixed(2)} km'),
                _buildInfoRow(palette, 'Steps Count', '${block.stepsCount} langkah (Pedometer verified)'),
                _buildInfoRow(palette, 'Duration', '${(block.durationSeconds / 60).toStringAsFixed(1)} menit'),
                _buildInfoRow(palette, 'Avg Speed', '${block.avgSpeedKmh.toStringAsFixed(1)} km/h'),
                _buildInfoRow(palette, 'Minted At', block.timestamp.replaceFirst('T', ' ').split('.').first),
                Divider(color: palette.surfaceBorder, height: 24),
                Text('Cryptographic SHA-256 Hash:',
                    style: TextStyle(color: palette.textMuted, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                SelectableText(
                  block.hash,
                  style: TextStyle(
                      color: palette.primaryBlue, fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Text('Previous Block Hash:',
                    style: TextStyle(color: palette.textMuted, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                SelectableText(
                  block.previousHash,
                  style: TextStyle(
                      color: palette.textSecondary, fontFamily: 'monospace', fontSize: 12),
                ),
                const SizedBox(height: 20),
                if (block.polygonTxHash != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: palette.questGreen.withOpacity(palette.isDark ? 0.2 : 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: palette.questGreen.withOpacity(0.4), width: 1.5),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.public_rounded, color: palette.questGreen, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'TERCATAT DI POLYGON AMOY TESTNET',
                                style: TextStyle(
                                  color: palette.questGreen,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 10,
                                ),
                              ),
                              Text(
                                'Tx: ${block.polygonTxHash!.substring(0, 14)}...',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  DuoButton(
                    text: '📜 LIHAT DOKUMEN PIAGAM',
                    height: 48,
                    backgroundColor: palette.streakGold,
                    shadowColor: palette.streakGoldShadow,
                    textColor: Colors.white,
                    icon: const Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 20),
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FinisherCertificateScreen(
                            block: block,
                            blockchainService: widget.blockchainService,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  DuoButton(
                    text: 'LIHAT DI POLYGONSCAN',
                    height: 48,
                    backgroundColor: palette.questGreen,
                    shadowColor: palette.questGreenShadow,
                    textColor: Colors.white,
                    icon: const Icon(Icons.open_in_browser_rounded, color: Colors.white, size: 18),
                    onPressed: () async {
                      String targetUrl;
                      if (block.polygonscanUrl != null &&
                          !block.polygonscanUrl!.contains('/verify') &&
                          block.polygonscanUrl!.isNotEmpty) {
                        targetUrl = block.polygonscanUrl!;
                      } else if (block.polygonTxHash != null && block.polygonTxHash!.isNotEmpty) {
                        targetUrl = 'https://amoy.polygonscan.com/tx/${block.polygonTxHash}';
                      } else {
                        targetUrl =
                            'https://amoy.polygonscan.com/address/${BlockchainService.medalContractAddress}';
                      }

                      try {
                        final uri = Uri.parse(targetUrl);
                        final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
                        if (!launched && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: palette.heartRed,
                              content: const Text('Tidak dapat membuka browser untuk melihat transaksi.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: palette.heartRed,
                              content: Text(HumanError.toMessage(e, defaultMessage: 'Tidak dapat membuka penjelajah transaksi Polygonscan.')),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                ] else if (!block.isGenesis) ...[
                  DuoButton(
                    text: 'CETAK KE POLYGON ONLINE',
                    height: 48,
                    backgroundColor: palette.streakGold,
                    shadowColor: palette.streakGoldShadow,
                    textColor: Colors.white,
                    icon: const Icon(Icons.cloud_upload_rounded, color: Colors.white, size: 18),
                    onPressed: () {
                      Navigator.pop(context);
                      _mintBlockToPolygon(block);
                    },
                  ),
                  const SizedBox(height: 10),
                  DuoButton(
                    text: '🔍 CEK KEASLIAN DI POLYGON',
                    height: 48,
                    backgroundColor: palette.primaryBlue,
                    shadowColor: palette.primaryBlueShadow,
                    textColor: Colors.white,
                    icon: const Icon(Icons.verified_user_rounded, color: Colors.white, size: 18),
                    onPressed: () async {
                      Navigator.pop(context);
                      final check = await widget.blockchainService.verifyHashOnPolygon(block.hash);
                      if (!context.mounted) return;
                      if (check['isMinted'] == true) {
                        setState(_revalidate);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: palette.questGreen,
                            content: const Text('Medali ini terbukti sudah tercatat on-chain di Polygon Amoy!'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: palette.primaryBlue,
                            content: const Text('Medali sah di Ledger Lokal (SHA-256). Belum dicetak ke Polygon on-chain.'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                DuoButton(
                  text: 'SALIN HASH SERTIFIKAT',
                  height: 48,
                  backgroundColor: palette.primaryBlue,
                  shadowColor: palette.primaryBlueShadow,
                  textColor: Colors.white,
                  icon: const Icon(Icons.copy_rounded, color: Colors.white, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: block.hash));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: palette.surface,
                        content: Text('Hash medali berhasil disalin ke clipboard!',
                            style: TextStyle(color: palette.textPrimary, fontWeight: FontWeight.bold)),
                        behavior: SnackBarBehavior.floating,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: palette.surfaceBorder, width: 1.5),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInfoRow(DuoColorPalette palette, String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: palette.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                  color: valueColor ?? palette.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = DuoColors.of(context);

    if (!_loaded) {
      return Scaffold(
        backgroundColor: palette.background,
        appBar: AppBar(
          iconTheme: IconThemeData(color: palette.textPrimary),
          backgroundColor: palette.surface,
          title: Text('SERTIFIKAT & MEDALI',
              style: TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  fontSize: 18,
                  color: palette.textPrimary)),
        ),
        body: Center(child: CircularProgressIndicator(color: palette.primaryBlue)),
      );
    }

    final chain = widget.blockchainService.chain;
    final medalCount = widget.blockchainService.medalCount;

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        iconTheme: IconThemeData(color: palette.textPrimary),
        title: Text(
          'SERTIFIKAT & MEDALI',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
            fontSize: 18,
            color: palette.textPrimary,
          ),
        ),
        backgroundColor: palette.surface,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: palette.surfaceBorder, width: 2)),
        actions: [
          IconButton(
            icon: Icon(Icons.qr_code_scanner_rounded, color: palette.questGreen),
            tooltip: 'Pindai Sertifikat Fisik',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CertificateScannerScreen(
                    blockchainService: widget.blockchainService,
                  ),
                ),
              );
            },
          ),
          if (medalCount > 0)
            IconButton(
              icon: Icon(Icons.delete_sweep_rounded, color: palette.textPrimary),
              onPressed: _confirmClearLedger,
              tooltip: 'Kosongkan Medali',
            ),
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: palette.textPrimary),
            onPressed: () => setState(_revalidate),
            tooltip: 'Validasi Ulang Ledger',
          )
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Ledger Integrity Status Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isLedgerValid
                      ? [const Color(0xFF065F46), const Color(0xFF047857)]
                      : [const Color(0xFF7F1D1D), const Color(0xFF991B1B)],
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: (isLedgerValid ? Colors.green : Colors.red).withValues(alpha: 0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  )
                ],
              ),
              child: Row(
                children: [
                  Icon(
                    isLedgerValid ? Icons.security_rounded : Icons.gpp_bad_rounded,
                    color: Colors.white,
                    size: 36,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isLedgerValid ? 'Proof-of-Athletics Valid' : 'Ledger Tampered!',
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isLedgerValid
                              ? 'Seluruh sertifikat & medali aman terenkripsi SHA-256 tanpa kecurangan data GPS/Sensor.'
                              : 'Integritas rantai hash rusak mulai dari Blok #$_invalidIndex. Data telah dimodifikasi secara tidak sah.',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Koleksi Medali Digital (NFT)',
                  style: TextStyle(
                      color: palette.textPrimary, fontSize: 18, fontWeight: FontWeight.w900),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: palette.primaryBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.primaryBlue.withValues(alpha: 0.25), width: 1.5),
                  ),
                  child: Text(
                    '$medalCount Medali',
                    style: TextStyle(
                        color: palette.primaryBlue, fontWeight: FontWeight.w900, fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (medalCount == 0)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.surfaceBorder, width: 1.5),
                  boxShadow: [
                    BoxShadow(color: palette.surfaceShadow, offset: const Offset(0, 3)),
                  ],
                ),
                child: Column(
                  children: [
                    Icon(Icons.military_tech_outlined, color: palette.textMuted, size: 44),
                    const SizedBox(height: 10),
                    Text(
                      'Belum ada medali. Selesaikan sebuah race untuk mencetak medali NFT pertamamu.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.textSecondary, fontSize: 13, fontWeight: FontWeight.bold, height: 1.4),
                    ),
                  ],
                ),
              ),

            // Certificates / Blocks List
            if (medalCount > 0)
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: medalCount,
                separatorBuilder: (context, i) => Center(
                  child: Container(
                    height: 20,
                    width: 2,
                    decoration: BoxDecoration(
                      color: palette.surfaceBorder,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
                itemBuilder: (context, index) {
                  final earned = chain.where((b) => !b.isGenesis).toList();
                  final block = earned[earned.length - 1 - index]; // latest first
                  final isGenesis = block.isGenesis;
                  final isHighlighted = widget.highlightBlock != null &&
                      widget.highlightBlock!.index == block.index;
                  final tierColor = _tierColor(block.tier, palette);
                  final isBroken = _invalidIndex != null && block.index >= _invalidIndex!;

                  return GestureDetector(
                    onTap: () => _showBlockDetail(block),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isBroken
                              ? palette.heartRed
                              : isHighlighted
                                  ? palette.streakGold
                                  : palette.surfaceBorder,
                          width: isHighlighted ? 2.5 : 2,
                        ),
                        boxShadow: isHighlighted
                            ? [
                                BoxShadow(
                                  color: Colors.amber.withValues(alpha: 0.35),
                                  blurRadius: 16,
                                  spreadRadius: 1,
                                )
                              ]
                            : [
                                BoxShadow(
                                  color: palette.surfaceShadow,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: isGenesis
                                    ? [Colors.blueGrey, Colors.grey]
                                    : [tierColor, tierColor.withValues(alpha: 0.75)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: tierColor.withValues(alpha: 0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Icon(
                              isGenesis ? Icons.hub_rounded : Icons.military_tech_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              isGenesis
                                                  ? 'Genesis Block #0'
                                                  : '${block.tokenId} • ${block.tier}',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: isGenesis ? palette.textSecondary : tierColor,
                                                fontWeight: FontWeight.w900,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          if (block.polygonTxHash != null) ...[
                                            const SizedBox(width: 6),
                                            GestureDetector(
                                              onTap: () {
                                                String targetUrl;
                                                if (block.polygonscanUrl != null &&
                                                    !block.polygonscanUrl!.contains('/verify') &&
                                                    block.polygonscanUrl!.isNotEmpty) {
                                                  targetUrl = block.polygonscanUrl!;
                                                } else if (block.polygonTxHash != null &&
                                                    block.polygonTxHash!.isNotEmpty) {
                                                  targetUrl =
                                                      'https://amoy.polygonscan.com/tx/${block.polygonTxHash}';
                                                } else {
                                                  targetUrl =
                                                      'https://amoy.polygonscan.com/address/${BlockchainService.medalContractAddress}';
                                                }
                                                SafeUrlLauncher.open(
                                                  context,
                                                  targetUrl,
                                                  errorMessage: 'Tidak dapat membuka penjelajah transaksi Polygonscan.',
                                                );
                                              },
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: palette.questGreen.withOpacity(palette.isDark ? 0.2 : 0.12),
                                                  borderRadius: BorderRadius.circular(6),
                                                  border: Border.all(color: palette.questGreen, width: 1),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(Icons.public_rounded, color: palette.questGreen, size: 11),
                                                    const SizedBox(width: 3),
                                                    Text(
                                                      'Polygonscan',
                                                      style: TextStyle(
                                                        color: palette.questGreen,
                                                        fontSize: 9,
                                                        fontWeight: FontWeight.w900,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                          if (isHighlighted) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.amber,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text('BARU',
                                                  style: TextStyle(
                                                      color: Colors.black,
                                                      fontSize: 9,
                                                      fontWeight: FontWeight.w900)),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      block.timestamp.split('T').first,
                                      style: TextStyle(
                                          color: palette.textMuted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  block.raceTitle,
                                  style: TextStyle(
                                      color: palette.textPrimary,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Peserta: ${block.participantName} • ${block.distanceKm.toStringAsFixed(1)} KM • ${block.stepsCount} langkah',
                                  style: TextStyle(
                                      color: palette.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: palette.backgroundAlt,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: palette.surfaceBorder, width: 1.5),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.tag_rounded,
                                          size: 13, color: palette.textMuted),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Hash: ${block.hash.substring(0, 16)}...',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              color: palette.textMuted,
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                              fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
