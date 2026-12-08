import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:runcompete/models/run_record.dart';
import 'package:runcompete/services/ai_coach_service.dart';
import 'package:runcompete/services/auth_service.dart';
import 'package:runcompete/services/blockchain_service.dart';
import 'package:runcompete/services/notification_service.dart';
import 'package:runcompete/services/run_history_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    dotenv.loadFromString(
      envString: 'API_BASE_URL=http://127.0.0.1:59999\nPUBLIC_TUNNEL_URL=http://127.0.0.1:59999',
    );
  });

  group('Cross-account isolation & cache consistency', () {
    test('profile name, photo, and biometric enrollment do not leak between accounts', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-a',
        'user_email': 'a@example.com',
        'user_name': 'Runner A',
        'user_photo': '/tmp/photo_a.jpg',
        'user_photo_uid-a': '/tmp/photo_a.jpg',
        'biometric_enabled': true,
        'biometric_user_id': 'uid-a',
        'biometric_user_email': 'a@example.com',
      });

      final auth = AuthService();
      expect(await auth.isBiometricEnabledForCurrentUser(), isTrue);

      await auth.logout();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('user_name'), isNull);
      expect(prefs.getString('user_photo'), isNull);

      // Akun B masuk via cache lokal tanpa foto profil
      await prefs.setString('user_email', 'b@example.com');
      await prefs.setString('user_pwd_hash', AuthService.hashPassword('passB123'));
      await prefs.setString('user_id_by_email_b@example.com', 'uid-b');

      final loginB = await auth.login(email: 'b@example.com', password: 'passB123');
      expect(loginB['success'], isTrue);

      final profileB = await auth.getUserProfile();
      expect(profileB['photo'], '');
      expect(profileB['isBiometricEnabled'], isFalse);
      expect(await auth.isBiometricEnabledForCurrentUser(), isFalse);

      // Logout Akun B, lalu Akun A masuk lagi via biometrik -> foto & nama Akun A kembali
      await auth.logout();
      final restoredA = await auth.restoreBiometricSession();
      expect(restoredA, isTrue);

      final profileA = await auth.getUserProfile();
      expect(profileA['name'], 'Runner A');
      expect(profileA['photo'], '/tmp/photo_a.jpg');
      expect(profileA['isBiometricEnabled'], isTrue);
    });

    test('BlockchainService isolates chains per account and migrates legacy ledger only once', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-a',
        'user_email': 'a@example.com',
        'global_race_blockchain_ledger': <String>[],
      });

      final chainService = BlockchainService();
      chainService.clearMemoryCache();
      await chainService.reloadForUser();
      expect(chainService.medalCount, 0);

      await chainService.mintMedalBlock(
        raceId: 'ev-1',
        raceTitle: 'Tokyo 10K',
        participantName: 'Runner A',
        distanceKm: 10.0,
        durationSeconds: 3000,
        stepsCount: 11000,
        avgSpeedKmh: 12.0,
      );
      expect(chainService.medalCount, 1);

      // Ganti ke Akun B tanpa memanggil reloadForUser lebih dulu -> mint harus otomatis reload untuk Akun B
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_id', 'uid-b');
      await prefs.setString('user_email', 'b@example.com');

      await chainService.mintMedalBlock(
        raceId: 'ev-2',
        raceTitle: 'Berlin 5K',
        participantName: 'Runner B',
        distanceKm: 5.0,
        durationSeconds: 1500,
        stepsCount: 5500,
        avgSpeedKmh: 12.0,
      );
      expect(chainService.medalCount, 1);
      expect(chainService.chain.last.participantName, 'Runner B');

      // Kembali ke Akun A -> medali Akun A tetap hanya miliknya sendiri
      await prefs.setString('user_id', 'uid-a');
      await chainService.reloadForUser();
      expect(chainService.medalCount, 1);
      expect(chainService.chain.last.participantName, 'Runner A');
    });

    test('RunHistoryService migrates legacy run history once and does not leak to second account', () async {
      final legacyRecord = RunRecord(
        id: 'r-legacy-1',
        eventId: 'ev-1',
        eventTitle: 'Legacy Run',
        startedAt: DateTime.utc(2026, 1, 1),
        durationSeconds: 1800,
        distanceKm: 5.0,
        targetKm: 5.0,
        steps: 6000,
        completed: true,
        isSimulated: true,
        points: const [],
      );

      SharedPreferences.setMockInitialValues({
        'user_id': 'uid-first',
        'run_history_ids': ['r-legacy-1'],
        'run_record_r-legacy-1': jsonEncode(legacyRecord.toJson()),
      });

      final history = RunHistoryService();
      final firstRuns = await history.loadAll();
      expect(firstRuns.length, 1);
      expect(firstRuns.first.id, 'r-legacy-1');

      // Pindah ke akun kedua -> key legacy sudah dihapus jadi akun kedua mulai bersih
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_id', 'uid-second');

      final secondRuns = await history.loadAll();
      expect(secondRuns, isEmpty);
    });

    test('NotificationService stores and reloads notifications per account', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-n1',
        'user_email': 'n1@example.com',
      });

      final notif = NotificationService();
      await notif.reloadForUser();
      await notif.clearAll();
      await notif.showNotification(
        title: 'Notif Akun 1',
        body: 'Khusus akun 1',
        type: 'system',
      );
      expect(notif.notifications.any((n) => n.title == 'Notif Akun 1'), isTrue);

      // Logout & ganti ke Akun 2
      notif.clearMemoryCache();
      expect(notif.notifications, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_id', 'uid-n2');
      await prefs.setString('user_email', 'n2@example.com');
      await notif.reloadForUser();
      expect(notif.notifications.any((n) => n.title == 'Notif Akun 1'), isFalse);

      // Kembali ke Akun 1
      await prefs.setString('user_id', 'uid-n1');
      await notif.reloadForUser();
      expect(notif.notifications.any((n) => n.title == 'Notif Akun 1'), isTrue);
    });

    test('AiCoachService clearHistory resets error state cleanly', () {
      final coach = AiCoachService();
      coach.lastApiError = 'previous error';
      coach.clearHistory();
      expect(coach.lastApiError, isNull);
    });
  });
}
