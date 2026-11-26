import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clivora/core/auth/auth_service.dart';
import 'package:clivora/core/services/backup_crypto.dart';
import 'package:clivora/core/services/backup_restore_service.dart';
import 'package:clivora/data/database/database.dart';
import 'package:clivora/data/database/user_scoped_queries.dart';
import 'package:clivora/data/providers/app_providers.dart';

class _FakeAuthNotifier extends StateNotifier<AsyncValue<User?>>
    implements AuthNotifier {
  _FakeAuthNotifier(User user) : super(AsyncData(user));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnlimitedPlanLimitService implements PlanLimitService {
  @override
  Future<bool> canAddCustomer() async => true;

  @override
  Future<bool> canAddProject() async => true;

  @override
  Future<bool> canAddInvoice() async => true;

  @override
  Future<bool> canAddTemplate() async => true;

  @override
  Future<String> currentPlan() async => 'pro_plus';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _hexToBytes(String hex) {
  final clean = hex.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BackupCrypto', () {
    test('matches NIST FIPS-197 Appendix C.3 AES-256 known-answer vector', () {
      final key = _hexToBytes(
        '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f',
      );
      final plaintext = _hexToBytes('00112233445566778899aabbccddeeff');
      final expected = _hexToBytes('8ea2b7ca516745bfeafc49904b496089');

      final actual = BackupCrypto.encryptBlockForTest(key, plaintext);
      expect(actual, orderedEquals(expected));
    });

    test('round-trips v2 encrypted envelope and rejects wrong password or tampering', () {
      expect(BackupCrypto.defaultIterations, 100000);

      const secret = 'StrongPass!2026';
      const payload = '{"hello":"world","count":42}';
      final env = BackupCrypto.encryptJson(payload, secret, iterations: 10000);

      expect(env['v'], 2);
      expect(env['alg'], 'aes-256-ctr+hmac-sha256');
      expect(BackupCrypto.decryptEnvelope(env, secret), payload);

      expect(
        () => BackupCrypto.decryptEnvelope(env, 'WrongPass'),
        throwsFormatException,
      );

      final tampered = Map<String, dynamic>.from(env);
      final cipherBytes = base64Decode(tampered['cipher'] as String);
      cipherBytes[0] ^= 0xff;
      tampered['cipher'] = base64Encode(cipherBytes);
      expect(
        () => BackupCrypto.decryptEnvelope(tampered, secret),
        throwsFormatException,
      );

      final weakIter = Map<String, dynamic>.from(env)..['iter'] = 10;
      expect(
        () => BackupCrypto.decryptEnvelope(weakIter, secret),
        throwsFormatException,
      );
    });

    test('decodes legacy v1 backups cleanly for backward compatibility', () {
      const password = 'LegacyPassword1';
      const rawJson = '{"legacy":true}';
      final key = sha256.convert(utf8.encode(password)).bytes;
      final plainBytes = utf8.encode(rawJson);
      final obfuscated = List<int>.generate(
        plainBytes.length,
        (i) => plainBytes[i] ^ key[i % key.length],
      );
      final env = {
        'encrypted': true,
        'payload': base64Encode(obfuscated),
      };

      expect(BackupCrypto.decryptEnvelope(env, password), rawJson);
    });
  });

  group('BackupRestoreService', () {
    late AppDatabase db;
    late User owner;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final uid = await db.insertUser(
        UsersCompanion.insert(
          email: 'owner@clivora.test',
          passwordHash: const Value('hash'),
          name: 'Test Owner',
        ),
      );
      owner = await (db.select(db.users)..where((t) => t.id.equals(uid))).getSingle();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          authStateProvider.overrideWith((ref) => _FakeAuthNotifier(owner)),
          planLimitServiceProvider.overrideWithValue(_UnlimitedPlanLimitService()),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('validateBackup verifies SHA-256 integrity and owner', () async {
      final svc = container.read(backupRestoreServiceProvider);
      final exported = await svc.exportWorkspace();

      expect((exported['checksum'] as String).length, 64);
      svc.validateBackup(exported, currentUserId: owner.id);

      expect(
        () => svc.validateBackup(exported, currentUserId: owner.id + 99),
        throwsFormatException,
      );

      final tampered = Map<String, dynamic>.from(exported)..['customers'] = [
        {'id': 999, 'contactPerson': 'Attacker'},
      ];
      expect(
        () => svc.validateBackup(tampered, currentUserId: owner.id),
        throwsFormatException,
      );
    });

    test('importWorkspace maps exported customerIds across multiple customers without first-customer corruption', () async {
      // Pre-existing unrelated customer must NOT swallow restored projects/invoices.
      final existingCid = await db.insertCustomer(
        CustomersCompanion.insert(
          ownerUserId: owner.id,
          contactPerson: 'Preexisting Client',
        ),
      );

      final svc = container.read(backupRestoreServiceProvider);
      final backup = <String, dynamic>{
        'schemaVersion': 1,
        'ownerUserId': owner.id,
        'customers': [
          {'id': 101, 'contactPerson': 'Alpha Studio', 'company': 'Alpha LLC'},
          {'id': 202, 'contactPerson': 'Beta Corp', 'company': 'Beta Inc'},
        ],
        'projects': [
          {
            'customerId': 202,
            'customerName': 'Beta Corp',
            'name': 'Beta Redesign',
            'status': 'active',
            'budget': 2500.0,
            'currency': 'USD',
          },
        ],
        'invoices': [
          {
            'customerId': 202,
            'customerName': 'Beta Corp',
            'invoiceNumber': 'INV-BETA-202',
            'status': 'sent',
            'total': 1250.0,
            'currency': 'USD',
          },
        ],
        'contracts': [
          {
            'customerId': 202,
            'customerName': 'Beta Corp',
            'title': 'Beta Master MSA',
            'status': 'active',
          },
        ],
      };

      final count = await svc.importWorkspace(backup);
      expect(count, 5);

      final customers = await db.watchCustomersForUser(owner.id).first;
      final alpha = customers.firstWhere((c) => c.contactPerson == 'Alpha Studio');
      final beta = customers.firstWhere((c) => c.contactPerson == 'Beta Corp');

      final projects = await db.watchProjectsForUser(owner.id).first;
      final invoices = await db.watchInvoicesForUser(owner.id).first;
      final contracts = await db.watchContractsForUser(owner.id).first;

      expect(projects.single.customerId, beta.id);
      expect(projects.single.customerId, isNot(existingCid));
      expect(projects.single.customerId, isNot(alpha.id));
      expect(invoices.single.customerId, beta.id);
      expect(contracts.single.customerId, beta.id);
    });
  });
}
