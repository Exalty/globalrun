import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_auth/local_auth.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/human_error.dart';


class BiometricAuthResult {
  final bool success;
  final String? errorMessage;
  final bool notEnrolled;
  final bool lockedOut;

  const BiometricAuthResult({
    required this.success,
    this.errorMessage,
    this.notEnrolled = false,
    this.lockedOut = false,
  });
}

class AuthService {
  static const String _keyIsLoggedIn = 'is_logged_in';
  static const String _keyUserEmail = 'user_email';
  static const String _keyUserName = 'user_name';
  static const String _keyPasswordHash = 'user_pwd_hash';
  static const String _keyBiometricEnabled = 'biometric_enabled';
  static const String _keyUserPhoto = 'user_photo';
  static const String _keyUserWallet = 'user_wallet_balance';
  static const String _keyJwtToken = 'jwt_token';
  static const String _keyUserId = 'user_id';
  static const String _keyBiometricUserId = 'biometric_user_id';
  static const String _keyBiometricUserEmail = 'biometric_user_email';
  static const String _keyUserIdByEmailPrefix = 'user_id_by_email_';

  static const MethodChannel _settingsChannel = MethodChannel('com.globalrun.app/settings');

  // Base URL backend Node.js REST API (Vercel Cloud Serverless)
  static String get baseUrl => dotenv.env['API_BASE_URL'] ?? 'http://192.168.110.5:5000';
  static String get cloudTunnelUrl =>
      dotenv.env['PUBLIC_TUNNEL_URL'] ?? 'https://globalrun.vercel.app';
  static const String emulatorUrl = 'http://10.0.2.2:5000';
  static const String localhostUrl = 'http://localhost:5000';
  static const String loopbackUrl = 'http://127.0.0.1:5000';

  static Set<String> get localCandidates => {
        cloudTunnelUrl,
        loopbackUrl,
        localhostUrl,
        baseUrl,
        emulatorUrl,
      };

  final LocalAuthentication _localAuth = LocalAuthentication();

  // Ambil ID Akun Saat Ini (Supabase UUID atau Lokal Key)
  Future<String?> getCurrentUserId() async {
    try {
      final supaUser = Supabase.instance.client.auth.currentUser;
      if (supaUser != null) return supaUser.id;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyUserId) ?? prefs.getString(_keyUserEmail);
  }

  // Helper hashing SHA-256 (Otentikasi mandiri non-Firebase)
  static String hashPassword(String password) {
    final bytes = utf8.encode(password);
    return sha256.convert(bytes).toString();
  }

  // Buka menu Pengaturan Keamanan / Sidik Jari di Android
  Future<void> openDeviceSecuritySettings() async {
    try {
      await _settingsChannel.invokeMethod('openSecuritySettings');
    } catch (_) {}
  }

  // Cek ketersediaan hardware sensor biometrik (Fingerprint/FaceID)
  Future<bool> canCheckBiometrics() async {
    try {
      final canAuthenticateWithBiometrics = await _localAuth.canCheckBiometrics;
      final canAuthenticate = canAuthenticateWithBiometrics || await _localAuth.isDeviceSupported();
      return canAuthenticate;
    } catch (_) {
      return false;
    }
  }

  // Pemicu pemindaian sidik jari
  Future<bool> authenticateWithBiometrics({String? reason}) async {
    final res = await authenticateWithBiometricsDetail(reason: reason);
    return res.success;
  }

  // Pemicu pemindaian sidik jari dengan pesan diagnostik detail
  Future<BiometricAuthResult> authenticateWithBiometricsDetail({String? reason}) async {
    try {
      final available = await canCheckBiometrics();
      if (!available) {
        return const BiometricAuthResult(
          success: false,
          errorMessage: 'Perangkat ini tidak memiliki sensor biometrik atau belum didukung.',
        );
      }

      final authenticated = await _localAuth.authenticate(
        localizedReason: reason ?? 'Pindai sidik jari Anda untuk verifikasi identitas',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: true,
        ),
      );

      if (authenticated) {
        return const BiometricAuthResult(success: true);
      } else {
        return const BiometricAuthResult(
          success: false,
          errorMessage: 'Verifikasi sidik jari dibatalkan.',
        );
      }
    } on PlatformException catch (e) {
      debugPrint('Biometric PlatformException: ${e.code} - ${e.message}');
      return BiometricAuthResult(
        success: false,
        notEnrolled: e.code == 'NotEnrolled',
        lockedOut: e.code == 'LockedOut' || e.code == 'PermanentlyLockedOut',
        errorMessage: HumanError.toMessage(e),
      );
    } catch (e) {
      return BiometricAuthResult(
        success: false,
        errorMessage: HumanError.toMessage(e, defaultMessage: 'Sensor sidik jari tidak merespons.'),
      );
    }
  }

  String _walletKeyFor(String accountKey) => '${_keyUserWallet}_$accountKey';

  Future<void> _saveWalletLocal(
    SharedPreferences prefs,
    double amount, {
    String? uid,
    String? email,
  }) async {
    await prefs.setDouble(_keyUserWallet, amount);
    if (uid != null && uid.isNotEmpty) {
      await prefs.setDouble(_walletKeyFor(uid), amount);
    }
    if (email != null && email.trim().isNotEmpty) {
      await prefs.setDouble(_walletKeyFor(email.trim().toLowerCase()), amount);
    }
  }

  double? _readPersistedWallet(
    SharedPreferences prefs, {
    String? uid,
    String? email,
  }) {
    if (uid != null && uid.isNotEmpty) {
      final byUid = prefs.getDouble(_walletKeyFor(uid));
      if (byUid != null) return byUid;
    }
    if (email != null && email.trim().isNotEmpty) {
      final byEmail = prefs.getDouble(_walletKeyFor(email.trim().toLowerCase()));
      if (byEmail != null) return byEmail;
    }
    return prefs.getDouble(_keyUserWallet);
  }

  Future<void> _signOutSupabaseIfDifferentEmail(String cleanEmail) async {
    try {
      final client = Supabase.instance.client;
      final currentUser = client.auth.currentUser;
      if (currentUser != null) {
        final currentEmail = (currentUser.email ?? '').trim().toLowerCase();
        if (currentEmail.isNotEmpty && currentEmail != cleanEmail) {
          await client.auth.signOut();
        }
      }
    } catch (_) {}
  }

  // ─── DUAL DATABASE REGISTRATION (Lokal PostgreSQL + Online Supabase) ────────
  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanEmail = email.trim().toLowerCase();
    final cleanName = name.trim();

    if (password.length < 6) {
      return {
        'success': false,
        'message': 'Kata sandi minimal 6 karakter.',
      };
    }

    await _signOutSupabaseIfDifferentEmail(cleanEmail);

    bool localSuccess = false;
    bool onlineSuccess = false;
    String? token;
    String? registeredUserId;
    bool isNetworkOffline = false;

    // 1. Simpan ke DATABASE ONLINE (Supabase Cloud PostgreSQL)
    try {
      final client = Supabase.instance.client;
      final res = await client.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {'full_name': cleanName},
      ).timeout(const Duration(seconds: 8));

      if (res.user != null) {
        onlineSuccess = true;
        registeredUserId = res.user!.id;
        await prefs.setString('$_keyUserIdByEmailPrefix$cleanEmail', res.user!.id);
        // Simpan data profil ke tabel public.profiles di Supabase
        try {
          await client.from('profiles').upsert({
            'id': res.user!.id,
            'full_name': cleanName,
            'email': cleanEmail,
            'wallet_usd': 0.0,
          });
          await prefs.setString(_keyUserId, res.user!.id);
        } catch (_) {}
      }
    } on AuthException catch (e) {
      if (e.message.toLowerCase().contains('already registered') ||
          e.message.toLowerCase().contains('user already exists')) {
        return {
          'success': false,
          'message': 'Email "$cleanEmail" sudah terdaftar. Silakan langsung login.',
        };
      }
      if (HumanError.isOfflineOrMaintenance(e)) {
        isNetworkOffline = true;
      }
    } on SocketException catch (_) {
      isNetworkOffline = true;
    } catch (e) {
      if (HumanError.isOfflineOrMaintenance(e)) {
        isNetworkOffline = true;
      }
    }

    // 2. Simpan ke DATABASE LOKAL (Node.js REST API + PostgreSQL Lokal - Cepat 1.2s)
    for (final url in localCandidates) {
      try {
        final response = await http.post(
          Uri.parse('$url/api/auth/register'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'full_name': cleanName,
            'email': cleanEmail,
            'password': password,
          }),
        ).timeout(const Duration(milliseconds: 1200));

        if (response.statusCode == 201) {
          final data = jsonDecode(response.body);
          token = data['token'];
          localSuccess = true;
          break;
        } else if (response.statusCode == 409) {
          localSuccess = true;
          break;
        }
      } catch (_) {}
    }

    // 3. Simpan Sesi Pengguna ke Local Storage (Aktif & Siap Pakai)
    if (token != null) {
      await prefs.setString(_keyJwtToken, token);
    }
    final activeUid = registeredUserId ?? cleanEmail;
    await prefs.setString(_keyUserId, activeUid);
    await prefs.setString(_keyUserName, cleanName);
    await prefs.setString('${_keyUserName}_$activeUid', cleanName);
    await prefs.remove(_keyUserPhoto);
    await prefs.setString(_keyUserEmail, cleanEmail);
    await prefs.setString(_keyPasswordHash, hashPassword(password));
    await prefs.setBool(_keyIsLoggedIn, true);
    await _saveWalletLocal(prefs, 0.0, uid: activeUid, email: cleanEmail);

    String message = 'Pendaftaran berhasil! Akun Anda aktif di database.';
    if (onlineSuccess && localSuccess) {
      message = 'Pendaftaran berhasil! Tersimpan di Supabase Cloud & DB Lokal.';
    } else if (onlineSuccess) {
      message = 'Pendaftaran berhasil di Supabase Cloud!';
    } else if (localSuccess) {
      message = 'Pendaftaran berhasil di Database Lokal!';
    } else if (isNetworkOffline) {
      message = 'Pendaftaran offline berhasil! Akun disimpan di perangkat ini.';
    }

    return {
      'success': true,
      'localSaved': localSuccess,
      'onlineSaved': onlineSuccess,
      'message': message,
    };
  }

  // ─── DUAL DATABASE LOGIN (Lokal PostgreSQL + Online Supabase) ───────────────
  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanEmail = email.trim().toLowerCase();

    await _signOutSupabaseIfDifferentEmail(cleanEmail);

    bool isNetworkOffline = false;
    bool isCredentialWrong = false;
    String? supabaseErrorMessage;

    // 1. Coba verifikasi dengan DATABASE ONLINE (Supabase Cloud) terlebih dahulu (langsung via internet publik)
    try {
      final client = Supabase.instance.client;
      final res = await client.auth.signInWithPassword(
        email: cleanEmail,
        password: password,
      ).timeout(const Duration(seconds: 6));

      if (res.session != null && res.user != null) {
        await prefs.setBool(_keyIsLoggedIn, true);
        await prefs.setString(_keyUserEmail, cleanEmail);
        await prefs.setString(_keyUserId, res.user!.id);
        await prefs.setString('$_keyUserIdByEmailPrefix$cleanEmail', res.user!.id);
        // Simpan hash password sebagai cache offline terverifikasi
        await prefs.setString(_keyPasswordHash, hashPassword(password));
        var name = res.user!.userMetadata?['full_name'] ?? prefs.getString('${_keyUserName}_${res.user!.id}') ?? 'Virtual Runner';
        bool walletLoadedFromCloud = false;
        bool avatarLoadedFromCloud = false;

        // Ambil profil & saldo akun asli dari database Supabase
        try {
          final profileData = await client.from('profiles').select().eq('id', res.user!.id).maybeSingle();
          if (profileData != null) {
            final wallet = (profileData['wallet_usd'] as num?)?.toDouble() ?? 0.0;
            await _saveWalletLocal(prefs, wallet, uid: res.user!.id, email: cleanEmail);
            walletLoadedFromCloud = true;
            if (profileData['full_name'] != null && (profileData['full_name'] as String).isNotEmpty) {
              name = profileData['full_name'];
            }
            final profileAvatar = profileData['avatar_url']?.toString().trim();
            if (profileAvatar != null && profileAvatar.isNotEmpty) {
              await prefs.setString(_keyUserPhoto, profileAvatar);
              await prefs.setString('${_keyUserPhoto}_${res.user!.id}', profileAvatar);
              avatarLoadedFromCloud = true;
            }
          }
        } catch (_) {}

        // Cadangan foto profil dari Supabase Auth userMetadata (tetap sinkron antar-HP meski kolom profiles.avatar_url belum dibuat)
        if (!avatarLoadedFromCloud) {
          final metaAvatar = res.user!.userMetadata?['avatar_url']?.toString().trim();
          if (metaAvatar != null && metaAvatar.isNotEmpty) {
            await prefs.setString(_keyUserPhoto, metaAvatar);
            await prefs.setString('${_keyUserPhoto}_${res.user!.id}', metaAvatar);
            avatarLoadedFromCloud = true;
          } else if (metaAvatar == '') {
            await prefs.remove(_keyUserPhoto);
            await prefs.setString('${_keyUserPhoto}_${res.user!.id}', '');
            avatarLoadedFromCloud = true;
          }
        }

        if (!avatarLoadedFromCloud) {
          final savedPhoto = prefs.getString('${_keyUserPhoto}_${res.user!.id}');
          if (savedPhoto != null && savedPhoto.isNotEmpty) {
            await prefs.setString(_keyUserPhoto, savedPhoto);
          } else {
            await prefs.remove(_keyUserPhoto);
          }
        }

        if (!walletLoadedFromCloud) {
          final fallbackWallet = _readPersistedWallet(
            prefs,
            uid: res.user!.id,
            email: cleanEmail,
          ) ?? 0.0;
          await _saveWalletLocal(prefs, fallbackWallet, uid: res.user!.id, email: cleanEmail);
        }

        if ((prefs.getBool(_keyBiometricEnabled) ?? false) &&
            (prefs.getString(_keyBiometricUserEmail) == null ||
                prefs.getString(_keyBiometricUserEmail) == cleanEmail)) {
          await prefs.setString(_keyBiometricUserId, res.user!.id);
          await prefs.setString(_keyBiometricUserEmail, cleanEmail);
        }

        await prefs.setString(_keyUserName, name);
        await prefs.setString('${_keyUserName}_${res.user!.id}', name);
        return {
          'success': true,
          'source': 'online',
          'message': 'Login berhasil via Supabase Cloud!',
        };
      }
    } on AuthException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('invalid login credentials') ||
          msg.contains('invalid') ||
          e.statusCode == '400') {
        isCredentialWrong = true;
      } else if (HumanError.isOfflineOrMaintenance(e)) {
        isNetworkOffline = true;
      } else {
        supabaseErrorMessage = HumanError.toMessage(e);
      }
    } on SocketException catch (_) {
      isNetworkOffline = true;
    } catch (e) {
      if (HumanError.isOfflineOrMaintenance(e)) {
        isNetworkOffline = true;
      } else {
        supabaseErrorMessage = HumanError.toMessage(e);
      }
    }

    // 2. Coba verifikasi dengan DATABASE LOKAL (Node.js REST API + PostgreSQL - Timeout cepat 1.2 detik)
    for (final url in localCandidates) {
      try {
        final response = await http.post(
          Uri.parse('$url/api/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'email': cleanEmail,
            'password': password,
          }),
        ).timeout(const Duration(milliseconds: 1200));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data['token'] != null) {
            await prefs.setString(_keyJwtToken, data['token']);
            final savedUid = prefs.getString('$_keyUserIdByEmailPrefix$cleanEmail') ?? cleanEmail;
            if (data['user'] != null) {
              final localName = data['user']['full_name'] ?? 'Virtual Runner';
              await prefs.setString(_keyUserName, localName);
              await prefs.setString('${_keyUserName}_$savedUid', localName);
              await prefs.setString(_keyUserEmail, data['user']['email'] ?? cleanEmail);
            }
            await prefs.setString(_keyUserId, savedUid);
            final savedPhoto = prefs.getString('${_keyUserPhoto}_$savedUid');
            if (savedPhoto != null && savedPhoto.isNotEmpty) {
              await prefs.setString(_keyUserPhoto, savedPhoto);
            } else {
              await prefs.remove(_keyUserPhoto);
            }
            final savedWallet = _readPersistedWallet(prefs, uid: savedUid, email: cleanEmail) ?? 0.0;
            await _saveWalletLocal(prefs, savedWallet, uid: savedUid, email: cleanEmail);
            await prefs.setString(_keyPasswordHash, hashPassword(password));
            await prefs.setBool(_keyIsLoggedIn, true);
            return {'success': true, 'source': 'local', 'message': 'Login berhasil via Database Lokal!'};
          }
        } else if (response.statusCode == 401) {
          isCredentialWrong = true;
        }
      } catch (_) {}
    }

    // 3. Fallback Offline Cache: verifikasi dari hash kredensial yang pernah tersimpan di perangkat
    final savedEmail = prefs.getString(_keyUserEmail);
    final savedHash = prefs.getString(_keyPasswordHash);

    if (savedEmail != null && savedEmail == cleanEmail && savedHash == hashPassword(password)) {
      final savedUid = prefs.getString('$_keyUserIdByEmailPrefix$cleanEmail') ?? cleanEmail;
      await prefs.setString(_keyUserId, savedUid);
      final savedName = prefs.getString('${_keyUserName}_$savedUid');
      if (savedName != null && savedName.isNotEmpty) {
        await prefs.setString(_keyUserName, savedName);
      }
      final savedPhoto = prefs.getString('${_keyUserPhoto}_$savedUid');
      if (savedPhoto != null && savedPhoto.isNotEmpty) {
        await prefs.setString(_keyUserPhoto, savedPhoto);
      } else {
        await prefs.remove(_keyUserPhoto);
      }
      final savedWallet = _readPersistedWallet(prefs, uid: savedUid, email: cleanEmail) ?? 0.0;
      await _saveWalletLocal(prefs, savedWallet, uid: savedUid, email: cleanEmail);
      await prefs.setBool(_keyIsLoggedIn, true);
      return {
        'success': true,
        'source': 'cache',
        'message': 'Login berhasil (Mode Cache Offline). Server online tidak terjangkau.',
      };
    }

    // 4. Diagnostik Error yang Informatif & Presisi (Bahasa Manusia)
    if (isNetworkOffline) {
      if (savedEmail == null) {
        return {
          'success': false,
          'message': 'Server database sedang tidak dapat dijangkau (offline / pemeliharaan). Pastikan internet aktif atau daftarkan akun baru.',
        };
      } else if (savedEmail == cleanEmail && savedHash != hashPassword(password)) {
        return {
          'success': false,
          'message': 'Mode Offline: Kata sandi yang Anda masukkan tidak cocok dengan data akun lokal.',
        };
      } else {
        return {
          'success': false,
          'message': 'Koneksi ke server terputus. Akun "$cleanEmail" belum pernah masuk di perangkat ini untuk menggunakan Mode Offline.',
        };
      }
    }

    if (isCredentialWrong) {
      return {
        'success': false,
        'message': 'Email atau kata sandi tidak cocok. Silakan periksa kembali.',
      };
    }

    return {
      'success': false,
      'message': supabaseErrorMessage != null
          ? HumanError.toMessage(supabaseErrorMessage)
          : 'Gagal masuk. Periksa kembali email, kata sandi, atau koneksi internet Anda.',
    };
  }

  // Cek Status Koneksi Kedua Database (Untuk Indikator UI Tugas)
  Future<Map<String, dynamic>> checkDatabaseStatus() async {
    bool localConnected = false;
    bool onlineConnected = false;

    // Cek Database Lokal secara paralel (Cepat, max 1.2 detik)
    final localFutures = localCandidates.map((url) async {
      try {
        final res = await http.get(Uri.parse('$url/api/health')).timeout(const Duration(milliseconds: 1200));
        return res.statusCode == 200;
      } catch (_) {
        return false;
      }
    });
    final localResults = await Future.wait(localFutures);
    localConnected = localResults.any((ok) => ok);

    // Cek Database Online (Supabase Cloud)
    try {
      final client = Supabase.instance.client;
      await client.from('profiles').select().limit(1).timeout(const Duration(milliseconds: 1500));
      onlineConnected = true;
    } catch (_) {
      // Jika session auth ready, anggap terhubung
      try {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) onlineConnected = true;
      } catch (_) {}
    }

    return {
      'local': localConnected,
      'online': onlineConnected,
      'localLabel': 'PostgreSQL Lokal (Port 5000)',
      'onlineLabel': 'Supabase Cloud (PostgreSQL)',
    };
  }

  /// Memulihkan sesi pengguna biometrik ke SharedPreferences & menyinkronkan profil.
  @visibleForTesting
  Future<bool> restoreBiometricSession() async {
    final prefs = await SharedPreferences.getInstance();
    final isEnabled = prefs.getBool(_keyBiometricEnabled) ?? false;
    final bioEmail = prefs.getString(_keyBiometricUserEmail) ?? prefs.getString(_keyUserEmail);

    if (!isEnabled || bioEmail == null || bioEmail.trim().isEmpty) {
      return false;
    }

    final cleanEmail = bioEmail.trim().toLowerCase();
    String? bioUid = prefs.getString(_keyBiometricUserId);
    bioUid ??= prefs.getString('$_keyUserIdByEmailPrefix$cleanEmail');
    if (bioUid == null || bioUid.isEmpty) {
      try {
        final supaUser = Supabase.instance.client.auth.currentUser;
        if (supaUser != null && (supaUser.email ?? '').trim().toLowerCase() == cleanEmail) {
          bioUid = supaUser.id;
        }
      } catch (_) {}
    }
    bioUid ??= cleanEmail;

    await prefs.setBool(_keyIsLoggedIn, true);
    await prefs.setString(_keyUserEmail, cleanEmail);
    await prefs.setString(_keyUserId, bioUid);

    final savedName = prefs.getString('${_keyUserName}_$bioUid');
    if (savedName != null && savedName.isNotEmpty) {
      await prefs.setString(_keyUserName, savedName);
    }
    final savedPhoto = prefs.getString('${_keyUserPhoto}_$bioUid');
    if (savedPhoto != null && savedPhoto.isNotEmpty) {
      await prefs.setString(_keyUserPhoto, savedPhoto);
    } else {
      await prefs.remove(_keyUserPhoto);
    }

    final restoredWallet = _readPersistedWallet(prefs, uid: bioUid, email: cleanEmail) ?? 0.0;
    await _saveWalletLocal(prefs, restoredWallet, uid: bioUid, email: cleanEmail);

    // Sinkronkan saldo & profil terbaru dari Supabase Cloud jika online
    try {
      await getUserProfile();
    } catch (_) {}

    return true;
  }

  // Login menggunakan Sidik Jari dengan hasil diagnostik detail
  Future<BiometricAuthResult> loginWithBiometricsDetail() async {
    final prefs = await SharedPreferences.getInstance();
    final isEnabled = prefs.getBool(_keyBiometricEnabled) ?? false;
    final bioEmail = prefs.getString(_keyBiometricUserEmail) ?? prefs.getString(_keyUserEmail);

    if (!isEnabled || bioEmail == null || bioEmail.trim().isEmpty) {
      return const BiometricAuthResult(
        success: false,
        errorMessage: 'Login sidik jari belum diaktifkan untuk akun ini.',
      );
    }

    final res = await authenticateWithBiometricsDetail(
      reason: 'Pindai sidik jari Anda untuk masuk ke Global Virtual Race',
    );

    if (res.success) {
      await restoreBiometricSession();
    }
    return res;
  }

  // Login menggunakan Sidik Jari
  Future<bool> loginWithBiometrics() async {
    final res = await loginWithBiometricsDetail();
    return res.success;
  }

  // Mengatur status Biometrik dari Menu Profil (kompatibilitas)
  Future<bool> setBiometricEnabled(bool enable) async {
    final res = await setBiometricEnabledDetail(enable);
    return res.success;
  }

  // Mengatur status Biometrik dengan hasil detail
  Future<BiometricAuthResult> setBiometricEnabledDetail(bool enable) async {
    final prefs = await SharedPreferences.getInstance();

    if (enable) {
      final res = await authenticateWithBiometricsDetail(
        reason: 'Pindai sidik jari Anda untuk mengaktifkan login biometrik',
      );

      if (res.success) {
        await prefs.setBool(_keyBiometricEnabled, true);
        await prefs.setString('biometric_enrolled_at', DateTime.now().toIso8601String());

        final uid = await getCurrentUserId();
        final email = prefs.getString(_keyUserEmail);
        if (uid != null && uid.isNotEmpty) {
          await prefs.setString(_keyBiometricUserId, uid);
        }
        if (email != null && email.trim().isNotEmpty) {
          await prefs.setString(_keyBiometricUserEmail, email.trim().toLowerCase());
        }
        final currentWallet = prefs.getDouble(_keyUserWallet);
        if (currentWallet != null) {
          await _saveWalletLocal(prefs, currentWallet, uid: uid, email: email);
        }
      }
      return res;
    } else {
      await prefs.setBool(_keyBiometricEnabled, false);
      await prefs.remove('biometric_enrolled_at');
      await prefs.remove(_keyBiometricUserId);
      await prefs.remove(_keyBiometricUserEmail);
      return const BiometricAuthResult(success: true);
    }
  }

  // Hapus Data Sidik Jari dari Aplikasi
  Future<void> removeBiometrics() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyBiometricEnabled, false);
    await prefs.remove('biometric_enrolled_at');
    await prefs.remove(_keyBiometricUserId);
    await prefs.remove(_keyBiometricUserEmail);
  }

  // Cek Status Login Saat Buka Aplikasi
  Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyIsLoggedIn) ?? false;
  }

  // Cek Apakah Biometrik Diaktifkan (global/perangkat untuk layar Login)
  Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyBiometricEnabled) ?? false;
  }

  // Cek Apakah Biometrik Terdaftar untuk Akun yang Sedang Login (untuk layar Profil)
  Future<bool> isBiometricEnabledForCurrentUser() async {
    final prefs = await SharedPreferences.getInstance();
    final isEnabled = prefs.getBool(_keyBiometricEnabled) ?? false;
    if (!isEnabled) return false;

    final bioUid = prefs.getString(_keyBiometricUserId);
    final bioEmail = prefs.getString(_keyBiometricUserEmail);
    if ((bioUid == null || bioUid.isEmpty) && (bioEmail == null || bioEmail.isEmpty)) {
      return true;
    }

    final currentUid = await getCurrentUserId();
    final currentEmail = (prefs.getString(_keyUserEmail) ?? '').trim().toLowerCase();
    final matchesUid = bioUid != null && bioUid.isNotEmpty && bioUid == currentUid;
    final matchesEmail = bioEmail != null && bioEmail.isNotEmpty && bioEmail == currentEmail;
    return matchesUid || matchesEmail;
  }

  // Sinkronisasi saldo akun ke Supabase Cloud
  Future<void> _syncWalletToCloud(double newWallet) async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        await client.from('profiles').update({'wallet_usd': newWallet}).eq('id', user.id);
      }
    } catch (e) {
      // Offline fallback
    }
  }

  // Ambil Data Profil Pengguna (Sinkron Cloud & Cache Lokal)
  Future<Map<String, dynamic>> getUserProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = await getCurrentUserId();
    final email = prefs.getString(_keyUserEmail) ?? '';
    double wallet = prefs.getDouble(_keyUserWallet) ??
        _readPersistedWallet(prefs, uid: uid, email: email) ??
        0.0;
    String name = (uid != null ? prefs.getString('${_keyUserName}_$uid') : null) ??
        prefs.getString(_keyUserName) ??
        '';
    String photo = uid != null
        ? (prefs.getString('${_keyUserPhoto}_$uid') ?? '')
        : (prefs.getString(_keyUserPhoto) ?? '');

    // Tarik saldo & profil terbaru dari Supabase jika online
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      Map<String, dynamic>? data;
      if (user != null) {
        data = await client
            .from('profiles')
            .select()
            .eq('id', user.id)
            .maybeSingle()
            .timeout(const Duration(seconds: 2));
      } else if (email.isNotEmpty) {
        data = await client
            .from('profiles')
            .select()
            .eq('email', email)
            .maybeSingle()
            .timeout(const Duration(seconds: 2));
      }

      if (data != null) {
        final resolvedUid = data['id']?.toString() ?? uid;
        if (resolvedUid != null && resolvedUid.isNotEmpty) {
          await prefs.setString(_keyUserId, resolvedUid);
          if (email.isNotEmpty) {
            await prefs.setString('$_keyUserIdByEmailPrefix$email', resolvedUid);
          }
        }
        if (data['wallet_usd'] != null) {
          wallet = (data['wallet_usd'] as num).toDouble();
          await _saveWalletLocal(prefs, wallet, uid: resolvedUid, email: email);
        }
        if (data['full_name'] != null && (data['full_name'] as String).isNotEmpty) {
          name = data['full_name'];
          await prefs.setString(_keyUserName, name);
          if (resolvedUid != null) await prefs.setString('${_keyUserName}_$resolvedUid', name);
        }
        final profileAvatar = data['avatar_url']?.toString().trim();
        final metaAvatar = user?.userMetadata?['avatar_url']?.toString().trim();
        final cloudPhoto = (profileAvatar != null && profileAvatar.isNotEmpty)
            ? profileAvatar
            : (metaAvatar != null && metaAvatar.isNotEmpty ? metaAvatar : null);
        if (cloudPhoto != null) {
          if (photo.isEmpty || photo.startsWith('http') || !File(photo).existsSync()) {
            photo = cloudPhoto;
            await prefs.setString(_keyUserPhoto, photo);
            if (resolvedUid != null) await prefs.setString('${_keyUserPhoto}_$resolvedUid', photo);
          }
        }
      } else if (user != null) {
        final metaAvatar = user.userMetadata?['avatar_url']?.toString().trim();
        if (metaAvatar != null && metaAvatar.isNotEmpty) {
          if (photo.isEmpty || photo.startsWith('http') || !File(photo).existsSync()) {
            photo = metaAvatar;
            await prefs.setString(_keyUserPhoto, photo);
            await prefs.setString('${_keyUserPhoto}_${user.id}', photo);
          }
        }
      }
    } catch (_) {}

    return {
      'name': name,
      'email': email,
      'wallet': wallet,
      'photo': photo,
      'isBiometricEnabled': await isBiometricEnabledForCurrentUser(),
    };
  }

  // Perbarui Nama dan/atau Foto Profil Pengguna
  Future<Map<String, dynamic>> updateProfile({String? name, String? photoPath}) async {
    final prefs = await SharedPreferences.getInstance();
    final uid = await getCurrentUserId();
    bool cloudSynced = true;
    String? cloudWarning;

    if (name != null && name.trim().isNotEmpty) {
      final cleanName = name.trim();
      await prefs.setString(_keyUserName, cleanName);
      if (uid != null) {
        await prefs.setString('${_keyUserName}_$uid', cleanName);
      }
      try {
        final client = Supabase.instance.client;
        final user = client.auth.currentUser;
        if (user != null) {
          await client.from('profiles').update({'full_name': cleanName}).eq('id', user.id);
          await client.auth.updateUser(UserAttributes(data: {'full_name': cleanName}));
        }
      } catch (e) {
        cloudSynced = false;
        debugPrint('[AuthService] Sync full_name gagal: $e');
      }
    }

    if (photoPath != null) {
      if (photoPath.isEmpty) {
        await prefs.setString(_keyUserPhoto, '');
        if (uid != null) {
          await prefs.setString('${_keyUserPhoto}_$uid', '');
        }
        try {
          final client = Supabase.instance.client;
          final user = client.auth.currentUser;
          if (user != null) {
            try {
              await client.auth.updateUser(UserAttributes(data: {'avatar_url': ''}));
            } catch (e) {
              debugPrint('[AuthService] Clear avatar_url in userMetadata gagal: $e');
            }
            try {
              await client.from('profiles').update({'avatar_url': ''}).eq('id', user.id);
            } catch (e) {
              debugPrint('[AuthService] Clear avatar_url in profiles gagal: $e');
            }
          }
        } catch (e) {
          cloudSynced = false;
          debugPrint('[AuthService] Clear avatar gagal: $e');
        }
      } else {
        // Simpan lokal terlebih dahulu agar UI instan
        await prefs.setString(_keyUserPhoto, photoPath);
        if (uid != null) {
          await prefs.setString('${_keyUserPhoto}_$uid', photoPath);
        }

        // Upload ke Supabase Storage Bucket 'avatars'
        try {
          final client = Supabase.instance.client;
          final user = client.auth.currentUser;
          if (user == null) {
            cloudSynced = false;
            cloudWarning = 'Sesi online belum aktif. Foto tersimpan di perangkat ini saja.';
          } else if (!photoPath.startsWith('http')) {
            final file = File(photoPath);
            if (await file.exists()) {
              final ext = photoPath.split('.').last.toLowerCase();
              final safeExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
              final contentType = safeExt == 'png'
                  ? 'image/png'
                  : (safeExt == 'webp' ? 'image/webp' : 'image/jpeg');
              final fileName = '${user.id}_avatar.$safeExt';

              // Upload ke bucket avatars (upsert = true untuk overwrite)
              await client.storage.from('avatars').upload(
                fileName,
                file,
                fileOptions: FileOptions(
                  cacheControl: '3600',
                  upsert: true,
                  contentType: contentType,
                ),
              );

              // Ambil Public URL CDN
              final publicUrl = client.storage.from('avatars').getPublicUrl(fileName);
              final publicUrlWithTimestamp = '$publicUrl?t=${DateTime.now().millisecondsSinceEpoch}';

              await prefs.setString(_keyUserPhoto, publicUrlWithTimestamp);
              if (uid != null) {
                await prefs.setString('${_keyUserPhoto}_$uid', publicUrlWithTimestamp);
              }

              // 1) Simpan URL ke Supabase Auth userMetadata (selalu tersedia untuk sinkronisasi antar-HP)
              bool savedToAuthMeta = false;
              try {
                await client.auth.updateUser(
                  UserAttributes(data: {'avatar_url': publicUrlWithTimestamp}),
                );
                savedToAuthMeta = true;
              } catch (e) {
                debugPrint('[AuthService] Update avatar_url ke Auth userMetadata gagal: $e');
              }

              // 2) Simpan URL ke tabel public.profiles (jika kolom avatar_url sudah tersedia)
              bool savedToProfiles = false;
              try {
                await client
                    .from('profiles')
                    .update({'avatar_url': publicUrlWithTimestamp})
                    .eq('id', user.id);
                savedToProfiles = true;
              } catch (e) {
                debugPrint('[AuthService] Update profiles.avatar_url gagal (cek kolom avatar_url di Supabase): $e');
              }

              if (!savedToAuthMeta && !savedToProfiles) {
                cloudSynced = false;
                cloudWarning = 'Foto terunggah, tetapi gagal menyimpan tautan profil ke cloud.';
              }
            }
          }
        } catch (e) {
          cloudSynced = false;
          cloudWarning = 'Foto tersimpan lokal, tetapi gagal unggah ke Supabase Storage (${HumanError.toMessage(e)}).';
          debugPrint('[AuthService] Upload avatar ke Supabase gagal: $e');
        }
      }
    }

    return {
      'localSaved': true,
      'cloudSynced': cloudSynced,
      'warning': cloudWarning,
    };
  }

  double _round4(double v) => (v * 10000).round() / 10000;

  Future<double> getWalletUsd() async {
    final profile = await getUserProfile();
    return (profile['wallet'] as num?)?.toDouble() ?? 0.0;
  }

  Future<void> addToWallet(double usd) async {
    final prefs = await SharedPreferences.getInstance();
    final uid = await getCurrentUserId();
    final email = prefs.getString(_keyUserEmail);
    final current = prefs.getDouble(_keyUserWallet) ??
        _readPersistedWallet(prefs, uid: uid, email: email) ??
        0.0;
    final updated = _round4(current + usd);
    await _saveWalletLocal(prefs, updated, uid: uid, email: email);
    await _syncWalletToCloud(updated);
  }

  /// false jika saldo tidak cukup (saldo tidak berubah).
  Future<bool> deductFromWallet(double usd) async {
    final prefs = await SharedPreferences.getInstance();
    final uid = await getCurrentUserId();
    final email = prefs.getString(_keyUserEmail);
    final current = prefs.getDouble(_keyUserWallet) ??
        _readPersistedWallet(prefs, uid: uid, email: email) ??
        0.0;
    if (usd <= 0 || current + 0.0001 < usd) return false;
    final updated = _round4(current - usd);
    await _saveWalletLocal(prefs, updated, uid: uid, email: email);
    await _syncWalletToCloud(updated);
    return true;
  }

  // Logout Saja (Bersihkan cache sesi aktif sambil menjaga cadangan data per-akun)
  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = await getCurrentUserId();
    final email = prefs.getString(_keyUserEmail);
    final currentWallet = prefs.getDouble(_keyUserWallet);
    if (currentWallet != null) {
      await _saveWalletLocal(prefs, currentWallet, uid: uid, email: email);
    }

    if (uid != null && uid.isNotEmpty) {
      final currentName = prefs.getString(_keyUserName);
      if (currentName != null && currentName.isNotEmpty) {
        await prefs.setString('${_keyUserName}_$uid', currentName);
      }
      final currentPhoto = prefs.getString(_keyUserPhoto);
      if (currentPhoto != null && currentPhoto.isNotEmpty) {
        await prefs.setString('${_keyUserPhoto}_$uid', currentPhoto);
      }
    }

    final bioEnabledForCurrent = await isBiometricEnabledForCurrentUser();
    if (bioEnabledForCurrent) {
      if ((prefs.getString(_keyBiometricUserId) ?? '').isEmpty &&
          uid != null &&
          uid.isNotEmpty) {
        await prefs.setString(_keyBiometricUserId, uid);
      }
      if ((prefs.getString(_keyBiometricUserEmail) ?? '').isEmpty &&
          email != null &&
          email.trim().isNotEmpty) {
        await prefs.setString(_keyBiometricUserEmail, email.trim().toLowerCase());
      }
    }

    await prefs.setBool(_keyIsLoggedIn, false);
    await prefs.remove(_keyUserWallet);
    await prefs.remove(_keyUserId);
    await prefs.remove(_keyUserName);
    await prefs.remove(_keyUserPhoto);

    if (!bioEnabledForCurrent) {
      try {
        await Supabase.instance.client.auth.signOut();
      } catch (_) {}
    }
  }

  // Hapus Akun & Bersihkan Seluruh Data Lokal
  Future<void> resetAllAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
  }
}
