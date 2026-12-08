import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:runcompete/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    dotenv.loadFromString(
      envString: 'API_BASE_URL=http://127.0.0.1:59999\nPUBLIC_TUNNEL_URL=http://127.0.0.1:59999',
    );
  });

  group('AuthService wallet & biometric persistence', () {
    test('wallet is preserved across logout and biometric session restore', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-123',
        'user_email': 'runner@example.com',
        'user_name': 'Runner Satu',
        'biometric_enabled': true,
        'biometric_user_id': 'uid-123',
        'biometric_user_email': 'runner@example.com',
      });

      final auth = AuthService();

      await auth.addToWallet(25.5);
      expect(await auth.getWalletUsd(), 25.5);

      final deducted = await auth.deductFromWallet(5.5);
      expect(deducted, isTrue);
      expect(await auth.getWalletUsd(), 20.0);

      await auth.logout();
      expect(await auth.isLoggedIn(), isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('user_wallet_balance'), isNull);
      expect(prefs.getString('user_id'), isNull);

      final restored = await auth.restoreBiometricSession();
      expect(restored, isTrue);
      expect(await auth.isLoggedIn(), isTrue);
      expect(await auth.getCurrentUserId(), 'uid-123');
      expect(await auth.getWalletUsd(), 20.0);
    });

    test('legacy user with biometric enabled preserves wallet across logout and restore', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-legacy',
        'user_email': 'legacy@example.com',
        'user_name': 'Legacy Runner',
        'user_wallet_balance': 42.0,
        'biometric_enabled': true,
      });

      final auth = AuthService();
      await auth.logout();
      expect(await auth.isLoggedIn(), isFalse);

      final restored = await auth.restoreBiometricSession();
      expect(restored, isTrue);
      expect(await auth.isLoggedIn(), isTrue);
      expect(await auth.getCurrentUserId(), 'uid-legacy');
      expect(await auth.getWalletUsd(), 42.0);
    });

    test('cross-account login isolates wallets per user', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-a',
        'user_email': 'a@example.com',
        'user_wallet_balance': 50.0,
        'biometric_enabled': false,
      });

      final auth = AuthService();
      await auth.logout();

      // Simulasikan akun B mendaftar/masuk via cache lokal tanpa saldo sebelumnya
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_email', 'b@example.com');
      await prefs.setString('user_pwd_hash', AuthService.hashPassword('secret123'));

      final loginRes = await auth.login(
        email: 'b@example.com',
        password: 'secret123',
      );
      expect(loginRes['success'], isTrue);
      expect(await auth.getWalletUsd(), 0.0);

      // Pastikan cadangan saldo akun A tetap aman tersimpan di key akun A
      expect(prefs.getDouble('user_wallet_balance_uid-a'), 50.0);
    });

    test('restoreBiometricSession returns false when biometric is disabled', () async {
      SharedPreferences.setMockInitialValues({
        'is_logged_in': true,
        'user_id': 'uid-999',
        'user_email': 'nobio@example.com',
        'user_wallet_balance': 15.0,
        'biometric_enabled': false,
      });

      final auth = AuthService();
      await auth.logout();

      final restored = await auth.restoreBiometricSession();
      expect(restored, isFalse);
      expect(await auth.isLoggedIn(), isFalse);
    });
  });
}
