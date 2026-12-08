import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/auth_service.dart';
import '../services/currency_service.dart';
import '../services/timezone_service.dart';
import '../services/theme_service.dart';
import '../theme/duo_theme.dart';
import '../services/notification_service.dart';
import 'notification_screen.dart';
import 'topup_screen.dart';
import '../services/run_history_service.dart';
import '../services/blockchain_service.dart';
import 'run_history_screen.dart';
import 'blockchain_certificate_screen.dart';
import 'race_standings_screen.dart';
import '../utils/human_error.dart';

class ProfileScreen extends StatefulWidget {
  final VoidCallback onLogout;

  /// Opsional. Jika null dipakai BlockchainService() (singleton).
  final BlockchainService? blockchainService;
  final ValueListenable<int>? refreshListenable;

  const ProfileScreen({
    super.key,
    required this.onLogout,
    this.blockchainService,
    this.refreshListenable,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  int _calculateAthleteLevel(double totalKm) {
    if (totalKm >= 50.0) return 5;
    if (totalKm >= 30.0) return 4;
    if (totalKm >= 15.0) return 3;
    if (totalKm >= 5.0) return 2;
    return 1;
  }

  final AuthService _authService = AuthService();
  final NotificationService _notificationService = NotificationService();
  final GlobalKey _biometricSectionKey = GlobalKey();

  Map<String, dynamic>? _userProfile;
  bool _isLoading = true;
  bool _isBiometricActive = false;
  bool _isBiometricHighlighted = false;
  RunStats _stats = RunStats.empty;

  @override
  void initState() {
    super.initState();
    widget.refreshListenable?.addListener(_loadProfile);
    _loadProfile();
  }

  @override
  void dispose() {
    widget.refreshListenable?.removeListener(_loadProfile);
    super.dispose();
  }

  Future<void> _loadProfile() async {
    final profile = await _authService.getUserProfile();
    final bioEnabled = await _authService.isBiometricEnabledForCurrentUser();
    final stats = await RunHistoryService().computeStats(
      blockchainService: widget.blockchainService ?? BlockchainService(),
    );
    if (mounted) {
      setState(() {
        _userProfile = profile;
        _isBiometricActive = bioEnabled;
        _stats = stats;
        _isLoading = false;
      });
    }
  }

  /// Membuka layar Top Up Saldo, lalu memuat ulang saldo jika ada perubahan.
  Future<void> _openTopUp() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const TopUpScreen()),
    );
    if (changed == true) _loadProfile();
  }

  /// Statistik Kompetisi -> Riwayat Lari
  Future<void> _openRunHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RunHistoryScreen(
          blockchainService: widget.blockchainService ?? BlockchainService(),
        ),
      ),
    );
    if (mounted) _loadProfile(); // lari bisa dihapus di riwayat -> perbarui statistik
  }

  /// Statistik Kompetisi -> Sertifikat & Medali NFT
  Future<void> _openMedals() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BlockchainCertificateScreen(
          blockchainService: widget.blockchainService ?? BlockchainService(),
        ),
      ),
    );
    if (mounted) _loadProfile();
  }

  /// Statistik Kompetisi -> Klasemen & Peringkat Lomba Saya
  Future<void> _openRaceStandings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const RaceStandingsScreen(),
      ),
    );
    if (mounted) _loadProfile();
  }

  /// Mengarahkan dan scroll halus ke kartu pengaturan sidik jari di halaman profil
  void _scrollToBiometricSetting() {
    final targetContext = _biometricSectionKey.currentContext;
    if (targetContext != null) {
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeInOutCubic,
      );
      setState(() => _isBiometricHighlighted = true);

      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              Icon(Icons.touch_app_rounded, color: DuoColors.primaryBlue),
              SizedBox(width: 8),
              Expanded(child: Text('Mengarahkan ke menu pengaturan sidik jari...')),
            ],
          ),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );

      Future.delayed(const Duration(milliseconds: 2200), () {
        if (mounted) setState(() => _isBiometricHighlighted = false);
      });
    }
  }

  Future<void> _handleToggleBiometric(bool value) async {
    final palette = DuoColors.of(context);
    try {
      if (value) {
        final res = await _authService.setBiometricEnabledDetail(true);
        if (!mounted) return;
        if (res.success) {
          setState(() => _isBiometricActive = true);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.white),
                  SizedBox(width: 8),
                  Expanded(child: Text('Login sidik jari berhasil diaktifkan!')),
                ],
              ),
              backgroundColor: palette.questGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        } else {
          setState(() => _isBiometricActive = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.errorMessage ?? 'Verifikasi sidik jari dibatalkan.'),
              backgroundColor: palette.heartRed,
              behavior: SnackBarBehavior.floating,
              action: res.notEnrolled
                  ? SnackBarAction(
                      label: 'Buka Pengaturan',
                      textColor: Colors.white,
                      onPressed: () => _authService.openDeviceSecuritySettings(),
                    )
                  : null,
            ),
          );
        }
      } else {
        await _authService.setBiometricEnabled(false);
        if (!mounted) return;
        setState(() => _isBiometricActive = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Login sidik jari dinonaktifkan.'),
            backgroundColor: palette.surface,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBiometricActive = !value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(HumanError.toMessage(
            e,
            defaultMessage: 'Gagal mengubah pengaturan sidik jari.',
          )),
          backgroundColor: palette.heartRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  
  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
      );
      if (picked != null) {
        final syncRes = await _authService.updateProfile(photoPath: picked.path);
        await _loadProfile();
        if (mounted) {
          final isCloudSynced = syncRes['cloudSynced'] == true;
          final warningMsg = syncRes['warning'] as String?;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: isCloudSynced ? DuoColors.questGreen : DuoColors.streakGold,
              content: Row(
                children: [
                  Icon(
                    isCloudSynced ? Icons.check_circle_rounded : Icons.cloud_off_rounded,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isCloudSynced
                          ? 'Foto profil berhasil diperbarui & tersinkron ke cloud!'
                          : (warningMsg ?? 'Foto tersimpan di perangkat ini (sinkronisasi cloud tertunda).'),
                    ),
                  ),
                ],
              ),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: DuoColors.heartRed,
            content: Text(HumanError.toMessage(e, defaultMessage: 'Tidak dapat mengambil foto. Pastikan izin kamera dan galeri telah diaktifkan.')),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showPhotoPickerBottomSheet() {
    final palette = DuoColors.of(context);
    final currentPhoto = _userProfile?['photo'] as String? ?? '';

    showModalBottomSheet(
      context: context,
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: palette.surfaceBorder, width: 2),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44,
                  height: 5,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: palette.surfaceBorder,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Text(
                  'FOTO PROFIL ATLET',
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.primaryBlue.withOpacity(palette.isDark ? 0.2 : 0.12),
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.primaryBlue, width: 1.5),
                    ),
                    child: Icon(Icons.camera_alt_rounded, color: palette.primaryBlue, size: 22),
                  ),
                  title: Text(
                    'Ambil Foto Langsung (Kamera)',
                    style: TextStyle(color: palette.textPrimary, fontWeight: FontWeight.w900, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Gunakan kamera HP untuk swafoto langsung',
                    style: TextStyle(color: palette.textSecondary, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickImage(ImageSource.camera);
                  },
                ),
                const SizedBox(height: 6),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.streakGold.withOpacity(palette.isDark ? 0.2 : 0.12),
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.streakGold, width: 1.5),
                    ),
                    child: Icon(Icons.photo_library_rounded, color: palette.streakGold, size: 22),
                  ),
                  title: Text(
                    'Pilih dari Galeri',
                    style: TextStyle(color: palette.textPrimary, fontWeight: FontWeight.w900, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Pilih foto dari penyimpanan galeri HP',
                    style: TextStyle(color: palette.textSecondary, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickImage(ImageSource.gallery);
                  },
                ),
                if (currentPhoto.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: palette.heartRed.withOpacity(palette.isDark ? 0.2 : 0.12),
                        shape: BoxShape.circle,
                        border: Border.all(color: palette.heartRed, width: 1.5),
                      ),
                      child: Icon(Icons.delete_outline_rounded, color: palette.heartRed, size: 22),
                    ),
                    title: Text(
                      'Hapus Foto Profil',
                      style: TextStyle(color: palette.heartRed, fontWeight: FontWeight.w900, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Gunakan avatar default sistem',
                      style: TextStyle(color: palette.textSecondary, fontSize: 12),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        await _authService.updateProfile(photoPath: '');
                        await _loadProfile();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Foto profil berhasil dihapus.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(HumanError.toMessage(
                                e,
                                defaultMessage: 'Gagal menghapus foto profil.',
                              )),
                              backgroundColor: palette.heartRed,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openEditProfileDialog() {
    final palette = DuoColors.of(context);
    final currentName = _userProfile?['name'] as String? ?? '';
    final nameController = TextEditingController(text: currentName);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final photoPath = _userProfile?['photo'] as String? ?? '';
            final bool hasPhoto = photoPath.isNotEmpty;
            final bool isLocalFile = hasPhoto && !photoPath.startsWith('http');
            final bool fileExists = isLocalFile ? File(photoPath).existsSync() : false;

            return AlertDialog(
              backgroundColor: palette.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(color: palette.surfaceBorder, width: 2),
              ),
              title: Row(
                children: [
                  Icon(Icons.edit_rounded, color: palette.primaryBlue, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'EDIT PROFIL',
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Photo preview with click to change
                    GestureDetector(
                      onTap: () {
                        Navigator.pop(ctx);
                        _showPhotoPickerBottomSheet();
                      },
                      child: Stack(
                        children: [
                          Container(
                            width: 80,
                            height: 80,
                            decoration: BoxDecoration(
                              color: palette.background,
                              shape: BoxShape.circle,
                              border: Border.all(color: palette.primaryBlue, width: 3),
                              boxShadow: [
                                BoxShadow(
                                  color: palette.primaryBlueShadow,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: (hasPhoto && (fileExists || photoPath.startsWith('http')))
                                  ? (isLocalFile
                                      ? Image.file(
                                          File(photoPath),
                                          width: 80,
                                          height: 80,
                                          fit: BoxFit.cover,
                                        )
                                      : Image.network(
                                          photoPath,
                                          width: 80,
                                          height: 80,
                                          fit: BoxFit.cover,
                                        ))
                                  : Icon(Icons.person_rounded, size: 48, color: palette.primaryBlue),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            right: 0,
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: palette.primaryBlue,
                                shape: BoxShape.circle,
                                border: Border.all(color: palette.surface, width: 2),
                              ),
                              child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 14),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () async {
                            Navigator.pop(ctx);
                            _pickImage(ImageSource.camera);
                          },
                          icon: const Icon(Icons.camera_alt_rounded, size: 16),
                          label: const Text('Kamera', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            Navigator.pop(ctx);
                            _pickImage(ImageSource.gallery);
                          },
                          icon: const Icon(Icons.photo_library_rounded, size: 16),
                          label: const Text('Galeri', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'NAMA LENGKAP',
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameController,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: palette.backgroundAlt,
                        hintText: 'Masukkan nama atlet...',
                        hintStyle: TextStyle(color: palette.textMuted),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: palette.surfaceBorder, width: 2),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: palette.surfaceBorder, width: 2),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: palette.primaryBlue, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Batal', style: TextStyle(color: palette.textMuted, fontWeight: FontWeight.bold)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.primaryBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  onPressed: () async {
                    final newName = nameController.text.trim();
                    if (newName.isNotEmpty) {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await _authService.updateProfile(name: newName);
                        await _loadProfile();
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                        }
                        messenger.showSnackBar(
                          SnackBar(
                            backgroundColor: DuoColors.questGreen,
                            content: const Row(
                              children: [
                                Icon(Icons.check_circle_rounded, color: Colors.white),
                                SizedBox(width: 8),
                                Expanded(child: Text('Profil berhasil diperbarui!')),
                              ],
                            ),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(
                            backgroundColor: DuoColors.heartRed,
                            content: Text(HumanError.toMessage(
                              e,
                              defaultMessage: 'Gagal memperbarui nama profil.',
                            )),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                  child: const Text('Simpan', style: TextStyle(fontWeight: FontWeight.w900)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = DuoColors.of(context);

    if (_isLoading) {
      return Scaffold(
        backgroundColor: palette.background,
        body: const Center(child: CircularProgressIndicator(color: DuoColors.primaryBlue)),
      );
    }

    final currencyService = context.watch<CurrencyService>();
    final timezoneService = context.watch<TimezoneService>();
    final themeService = context.watch<ThemeService>();

    final selectedCurrency = currencyService.selectedCurrency;
    final selectedTimezone = timezoneService.selectedTimezone;

    final photoPath = _userProfile?['photo'] as String? ?? '';
    final name = (_userProfile?['name'] != null && _userProfile!['name'].toString().isNotEmpty)
        ? _userProfile!['name']
        : 'Atlet Global';
    final email = (_userProfile?['email'] != null && _userProfile!['email'].toString().isNotEmpty)
        ? _userProfile!['email']
        : 'email@kompetisi.com';
    // Cast aman: saldo bisa tersimpan sebagai int atau double
    final walletUsd = ((_userProfile?['wallet'] ?? 0.0) as num).toDouble();
    final walletFormatted = currencyService.formatCurrency(walletUsd, selectedCurrency);

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: Text(
          'PROFIL ATLET',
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
          AnimatedBuilder(
            animation: _notificationService,
            builder: (context, _) {
              final unread = _notificationService.unreadCount;
              return Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    icon: Icon(Icons.notifications_rounded, color: palette.textPrimary),
                    tooltip: 'Notifikasi Mobile',
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => NotificationScreen(
                            blockchainService: widget.blockchainService ?? BlockchainService(),
                          ),
                        ),
                      );
                    },
                  ),
                  if (unread > 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: palette.heartRed,
                          shape: BoxShape.circle,
                        ),
                        constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                        child: Text(
                          '$unread',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadProfile,
        color: palette.primaryBlue,
        backgroundColor: palette.surface,
        child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: Column(
          children: [
            // 1. Athlete Card Header
            DuoCard(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  Stack(
                    children: [
                      GestureDetector(
                        onTap: _showPhotoPickerBottomSheet,
                        child: Container(
                          width: 90,
                          height: 90,
                          decoration: BoxDecoration(
                            color: palette.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: palette.primaryBlue, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: palette.primaryBlueShadow,
                                offset: const Offset(0, 4),
                                blurRadius: 0,
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: (photoPath.isNotEmpty && (!photoPath.startsWith('http') ? File(photoPath).existsSync() : true))
                                ? (!photoPath.startsWith('http')
                                    ? Image.file(
                                        File(photoPath),
                                        width: 90,
                                        height: 90,
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stackTrace) => Icon(Icons.person_rounded, size: 54, color: palette.primaryBlue),
                                      )
                                    : Image.network(
                                        photoPath,
                                        width: 90,
                                        height: 90,
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stackTrace) => Icon(Icons.person_rounded, size: 54, color: palette.primaryBlue),
                                      ))
                                : Icon(Icons.person_rounded, size: 54, color: palette.primaryBlue),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: GestureDetector(
                          onTap: _showPhotoPickerBottomSheet,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: palette.primaryBlue,
                              shape: BoxShape.circle,
                              border: Border.all(color: palette.surface, width: 2.5),
                              boxShadow: [
                                BoxShadow(
                                  color: palette.primaryBlueShadow,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 14),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    name.toUpperCase(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    email,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      DuoChip(
                        label: 'LEVEL ${_calculateAthleteLevel(_stats.totalKm)} ATLET',
                        borderColor: palette.streakGold.withOpacity(0.5),
                        backgroundColor: palette.background,
                        textColor: palette.streakGold,
                      ),
                      // Chip Status Sidik Jari (Bisa diklik untuk mengarahkan ke menu sidik jari)
                      DuoChip(
                        icon: Icon(
                          _isBiometricActive ? Icons.fingerprint_rounded : Icons.lock_outline_rounded,
                          color: _isBiometricActive ? palette.questGreen : palette.textMuted,
                          size: 16,
                        ),
                        label: _isBiometricActive ? 'SIDIK JARI AKTIF' : 'SIDIK JARI MATI',
                        borderColor: _isBiometricActive ? palette.questGreen.withOpacity(0.5) : palette.surfaceBorder,
                        backgroundColor: palette.background,
                        textColor: _isBiometricActive ? palette.questGreen : palette.textMuted,
                        onTap: _scrollToBiometricSetting,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: DuoButton(
                      text: 'EDIT PROFIL',
                      height: 44,
                      backgroundColor: palette.secondaryButton,
                      shadowColor: palette.secondaryButtonShadow,
                      textColor: palette.secondaryButtonText,
                      icon: Icon(Icons.edit_rounded, color: palette.secondaryButtonText, size: 18),
                      onPressed: _openEditProfileDialog,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // 2. STATISTIK KOMPETISI
            DuoCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'STATISTIK KOMPETISI',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildStatColumn('Total Jarak', '${_stats.totalKm.toStringAsFixed(2)} KM',
                          Icons.route_rounded, palette.primaryBlue, palette,
                          onTap: _openRunHistory),
                      _buildStatColumn('Race Diikuti', '${_stats.raceCount} Acara',
                          Icons.emoji_events_rounded, palette.streakGold, palette,
                          onTap: _openRaceStandings),
                      _buildStatColumn('Medali NFT', '${_stats.medalCount} Dicetak',
                          Icons.military_tech_rounded, palette.neonCyan, palette,
                          onTap: _openMedals),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.touch_app_rounded, size: 14, color: palette.textMuted),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Ketuk untuk melihat riwayat lari, klasemen, & medali NFT',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: palette.textMuted, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // 3. DOMPET DIGITAL (Race Wallet)
            DuoCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'DOMPET DIGITAL (RACE WALLET)',
                          style: TextStyle(
                            color: palette.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: palette.primaryBlue.withOpacity(palette.isDark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.primaryBlue, width: 1.5),
                        ),
                        child: Text(
                          selectedCurrency,
                          style: TextStyle(
                            color: palette.primaryBlue,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(Icons.account_balance_wallet_rounded, color: palette.streakGold, size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                walletFormatted,
                                maxLines: 1,
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            if (selectedCurrency != 'USD')
                              Text(
                                '≈ \$${walletUsd.toStringAsFixed(2)} USD',
                                style: TextStyle(
                                  color: palette.textMuted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  DuoButton(
                    text: 'TOP UP SALDO',
                    height: 46,
                    backgroundColor: palette.streakGold,
                    shadowColor: palette.streakGoldShadow,
                    textColor: Colors.white,
                    icon: const Icon(Icons.add_card_rounded, color: Colors.white, size: 20),
                    onPressed: _openTopUp,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // 4. PENGATURAN MATA UANG & ZONA WAKTU
            DuoCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: palette.primaryBlue.withOpacity(palette.isDark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.primaryBlue, width: 1.5),
                        ),
                        child: Icon(Icons.currency_exchange_rounded, color: palette.primaryBlue, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'MATA UANG & ZONA WAKTU',
                              style: TextStyle(
                                color: palette.textPrimary,
                                fontWeight: FontWeight.w900,
                                fontSize: 13,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Sinkronisasi API global kompetisi',
                              style: TextStyle(color: palette.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: currencyService.hasApiData ? palette.questGreen : palette.streakGold,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Pilihan Mata Uang
                  Text(
                    'MATA UANG AKTIF',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: palette.background,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.surfaceBorder, width: 2),
                    ),
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: selectedCurrency,
                      dropdownColor: palette.surface,
                      underline: const SizedBox(),
                      style: TextStyle(color: palette.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
                      items: currencyService.currencies.keys.map((c) {
                        final rate = currencyService.currencies[c]!;
                        return DropdownMenuItem(
                          value: c,
                          child: Row(
                            children: [
                              Text(
                                rate.symbol,
                                style: TextStyle(color: palette.primaryBlue, fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${rate.code} — ${rate.name}',
                                  style: TextStyle(color: palette.textPrimary, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          currencyService.setSelectedCurrency(val);
                        }
                      },
                    ),
                  ),

                  if (currencyService.hasApiData)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        currencyService.getRateLabel(selectedCurrency),
                        style: TextStyle(color: palette.questGreen, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),

                  const SizedBox(height: 14),

                  // Pilihan Zona Waktu
                  Text(
                    'ZONA WAKTU AKTIF',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: palette.background,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.surfaceBorder, width: 2),
                    ),
                    child: DropdownButton<TimezoneModel>(
                      isExpanded: true,
                      value: selectedTimezone,
                      dropdownColor: palette.surface,
                      underline: const SizedBox(),
                      style: TextStyle(color: palette.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
                      items: timezoneService.supportedZones.map((z) {
                        return DropdownMenuItem(
                          value: z,
                          child: Row(
                            children: [
                              Text(z.flag, style: const TextStyle(fontSize: 18)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${z.code} (${timezoneService.getOffsetLabel(z)})',
                                  style: TextStyle(color: palette.textPrimary, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          timezoneService.setSelectedTimezone(val);
                        }
                      },
                    ),
                  ),

                  if (timezoneService.hasApiData)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${selectedTimezone.label} • ${timezoneService.getOffsetLabel(selectedTimezone)}',
                        style: TextStyle(color: palette.questGreen, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),

                  const SizedBox(height: 16),

                  // Refresh Button 3D
                  DuoButton(
                    text: (currencyService.isLoading || timezoneService.isLoading)
                        ? 'MEMPERBARUI DARI API...'
                        : 'PERBARUI KURS & ZONA WAKTU',
                    backgroundColor: palette.secondaryButton,
                    shadowColor: palette.secondaryButtonShadow,
                    textColor: palette.primaryBlue,
                    height: 46,
                    isLoading: (currencyService.isLoading || timezoneService.isLoading),
                    icon: Icon(Icons.refresh_rounded, color: palette.primaryBlue, size: 20),
                    onPressed: (currencyService.isLoading || timezoneService.isLoading)
                        ? null
                        : () async {
                            await currencyService.fetchRatesFromApi();
                            await timezoneService.fetchTimezonesFromApi();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Row(
                                    children: [
                                      Icon(
                                        currencyService.hasApiData
                                            ? Icons.check_circle_rounded
                                            : Icons.warning_rounded,
                                        color: currencyService.hasApiData
                                            ? palette.questGreen
                                            : palette.streakGold,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          currencyService.hasApiData
                                              ? 'Kurs & zona waktu berhasil diperbarui!'
                                              : 'Gagal memperbarui. Menggunakan data offline.',
                                        ),
                                      ),
                                    ],
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          },
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // 5. PENGATURAN TEMA APLIKASI (LIGHT MODE / DARK MODE)
            DuoCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: themeService.isDarkMode
                                ? DuoColors.streakGold.withOpacity(0.18)
                                : palette.primaryBlue.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: themeService.isDarkMode ? DuoColors.streakGold : palette.primaryBlue,
                              width: 1.5,
                            ),
                          ),
                          child: Icon(
                            themeService.isDarkMode ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                            color: themeService.isDarkMode ? DuoColors.streakGold : palette.primaryBlue,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'TEMA TAMPILAN',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                themeService.isDarkMode ? 'Mode Gelap (Dark Mode)' : 'Mode Terang (Light Mode)',
                                style: TextStyle(
                                  color: themeService.isDarkMode ? DuoColors.streakGold : palette.primaryBlue,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: themeService.isDarkMode,
                    activeColor: palette.streakGold,
                    inactiveThumbColor: palette.primaryBlue,
                    inactiveTrackColor: palette.primaryBlue.withOpacity(0.3),
                    onChanged: (bool isDark) {
                      themeService.setDarkMode(isDark);
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // 6. PENGATURAN BIOMETRIK FINGERPRINT
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                boxShadow: _isBiometricHighlighted
                    ? [
                        BoxShadow(
                          color: palette.primaryBlue.withOpacity(0.5),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ]
                    : [],
              ),
              child: DuoCard(
                key: _biometricSectionKey, // Key untuk Scrollable.ensureVisible
                borderColor: _isBiometricHighlighted ? palette.primaryBlue : palette.surfaceBorder,
                shadowColor: _isBiometricHighlighted ? palette.primaryBlueShadow : palette.surfaceShadow,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_isBiometricHighlighted) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: palette.primaryBlue.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.primaryBlue, width: 1.5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.touch_app_rounded, color: palette.primaryBlue, size: 14),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'PENGATURAN SIDIK JARI TERPILIH',
                                style: TextStyle(
                                  color: palette.primaryBlue,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 10,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: _isBiometricActive
                                      ? palette.primaryBlue.withOpacity(palette.isDark ? 0.18 : 0.12)
                                      : palette.background,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: _isBiometricActive ? palette.primaryBlue : palette.surfaceBorder,
                                    width: 1.5,
                                  ),
                                ),
                                child: Icon(
                                  Icons.fingerprint_rounded,
                                  color: _isBiometricActive ? palette.primaryBlue : palette.textMuted,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'LOGIN SIDIK JARI',
                                      style: TextStyle(
                                        color: palette.textPrimary,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _isBiometricActive ? 'Status: Aktif' : 'Status: Nonaktif',
                                      style: TextStyle(
                                        color: _isBiometricActive ? palette.questGreen : palette.textMuted,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          value: _isBiometricActive,
                          activeColor: palette.primaryBlue,
                          onChanged: (bool value) => _handleToggleBiometric(value),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _isBiometricActive
                          ? 'Aktif — Anda dapat login langsung menggunakan sidik jari yang terdaftar di HP Anda.'
                          : 'Nonaktif — Nyalakan saklar untuk mengaktifkan login cepat dengan sidik jari.',
                      style: TextStyle(color: palette.textSecondary, fontSize: 12, height: 1.4),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 24),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildStatColumn(
    String label,
    String value,
    IconData icon,
    Color color,
    DuoColorPalette palette, {
    VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            children: [
              Icon(icon, color: color, size: 28),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  maxLines: 1,
                  style: TextStyle(
                      color: palette.textPrimary, fontSize: 16, fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label.toUpperCase(),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

}
