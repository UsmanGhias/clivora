import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clivora/core/services/biometric_service.dart';
import 'package:clivora/core/services/secure_storage_service.dart';
import 'package:clivora/core/services/vault_service.dart';

class _FakeSecureStorageService implements SecureStorageService {
  _FakeSecureStorageService({this.biometricEnabled = false});

  bool biometricEnabled;
  final Map<String, String> store = {};

  @override
  Future<bool> isBiometricLockEnabled() async => biometricEnabled;

  @override
  Future<void> setBiometricLock(bool enabled) async {
    biometricEnabled = enabled;
  }

  @override
  Future<void> write(String key, String value) async {
    store[key] = value;
  }

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> delete(String key) async {
    store.remove(key);
  }

  @override
  Future<void> clearAll() async {
    store.clear();
    biometricEnabled = false;
  }
}

class _FakeLocalAuthentication implements LocalAuthentication {
  _FakeLocalAuthentication({
    this.supported = true,
    this.canCheck = true,
    this.authResult = true,
  });

  bool supported;
  bool canCheck;
  bool authResult;
  int authenticateCalls = 0;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    authenticateCalls++;
    return authResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BiometricService fail-closed security', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('fails closed when biometric lock is enabled but hardware is unsupported', () async {
      final storage = _FakeSecureStorageService(biometricEnabled: true);
      final localAuth = _FakeLocalAuthentication(supported: false, canCheck: false);
      late BiometricService bio;
      final testProvider = Provider<BiometricService>((ref) {
        bio = BiometricService(ref, localAuth);
        return bio;
      });
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(testProvider);
      expect(await service.shouldPromptUnlock(), isTrue);
      expect(await service.authenticate(reason: 'Unlock'), isFalse);
      expect(localAuth.authenticateCalls, 0);
    });

    test('tracks session unlock timestamps without bypassing lock checks', () async {
      final storage = _FakeSecureStorageService(biometricEnabled: true);
      final localAuth = _FakeLocalAuthentication(supported: true, canCheck: true, authResult: true);
      final testProvider = Provider<BiometricService>(
        (ref) => BiometricService(ref, localAuth),
      );
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(testProvider);
      expect(await service.shouldPromptUnlock(), isTrue);

      await service.markSessionUnlocked();
      expect(await service.shouldPromptUnlock(), isFalse);
      expect(await service.authenticate(reason: 'Unlock'), isTrue);
    });
  });

  group('VaultService.isAllowedArchiveUrl', () {
    test('allows only public HTTPS origins and rejects localhost/private IPs', () {
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://cdn.example.com/img.png')), isTrue);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('http://cdn.example.com/img.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://localhost/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://127.0.0.1/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://[::1]/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://10.0.0.8/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://192.168.1.10/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://172.16.0.1/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(Uri.parse('https://nas.local/file.png')), isFalse);
      expect(VaultService.isAllowedArchiveUrl(null), isFalse);
    });
  });
}
