import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/services/password_store.dart';
import 'package:mobo_pos/services/session_store.dart';
import 'package:mobo_pos/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String?> secure(String key) =>
    const FlutterSecureStorage().read(key: key);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    // The stores cache the active value for the life of the process.
    await SessionStore.clear();
    await PasswordStore.clear();
  });

  group('active login', () {
    test('password and session id are written to secure storage only', () async {
      await PasswordStore.write('s3cret');
      await SessionStore.write('abc123');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('password'), isNull);
      expect(prefs.getString('session_id'), isNull);
      expect(await secure('password'), 's3cret');
      expect(await secure('session_id'), 'abc123');
      expect(await PasswordStore.read(), 's3cret');
      expect(await SessionStore.read(), 'abc123');
    });

    test('clear removes them from secure storage', () async {
      await PasswordStore.write('s3cret');
      await SessionStore.write('abc123');
      await PasswordStore.clear();
      await SessionStore.clear();
      expect(await secure('password'), isNull);
      expect(await secure('session_id'), isNull);
      expect(await PasswordStore.read(), isNull);
    });
  });

  group('migration from plaintext prefs', () {
    test('moves legacy password and session id, then deletes the prefs copy',
        () async {
      SharedPreferences.setMockInitialValues({
        'password': 'oldpw',
        'session_id': 'oldsid',
        'sessionId': 'oldsid',
      });
      FlutterSecureStorage.setMockInitialValues({});
      // Fresh process: nothing cached yet.
      PasswordStore.resetCache();
      SessionStore.resetCache();

      expect(await PasswordStore.read(), 'oldpw');
      expect(await SessionStore.read(), 'oldsid');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('password'), isNull);
      expect(prefs.getString('session_id'), isNull);
      expect(await secure('password'), 'oldpw');
      expect(await secure('session_id'), 'oldsid');
    });
  });

  group('saved accounts', () {
    final account = {
      'username': 'Alice',
      'userId': 7,
      'uri': 'https://odoo.example.com',
      'dbName': 'prod',
      'sessionId': 'sid-1',
      'password': 'pw-1',
    };

    test('saveAccount keeps secrets out of prefs, getAccounts restores them',
        () async {
      final storage = StorageService();
      await storage.saveAccount(Map<String, dynamic>.from(account));

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('loggedInAccounts')!;
      expect(raw.contains('pw-1'), isFalse);
      expect(raw.contains('sid-1'), isFalse);

      final accounts = await storage.getAccounts();
      expect(accounts, hasLength(1));
      expect(accounts.first['password'], 'pw-1');
      expect(accounts.first['sessionId'], 'sid-1');
      expect(accounts.first['username'], 'Alice');
    });

    test('plaintext accounts from older versions are migrated on read',
        () async {
      SharedPreferences.setMockInitialValues({
        'loggedInAccounts': jsonEncode([account]),
      });
      final storage = StorageService();

      final accounts = await storage.getAccounts();
      expect(accounts.first['password'], 'pw-1');
      expect(accounts.first['sessionId'], 'sid-1');

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('loggedInAccounts')!;
      expect(raw.contains('pw-1'), isFalse);
      expect(raw.contains('sid-1'), isFalse);
    });

    test('removeAccount also drops its secrets', () async {
      final storage = StorageService();
      await storage.saveAccount(Map<String, dynamic>.from(account));
      await storage.removeAccount(account);
      expect(await storage.getAccounts(), isEmpty);
      expect(await PasswordStore.readMap(PasswordStore.accountsMap), isEmpty);
      expect(await SessionStore.readAccountSessions(), isEmpty);
    });
  });

  group('URL history', () {
    test('migrateUrlHistory strips passwords and deletes the secret map',
        () async {
      SharedPreferences.setMockInitialValues({
        'urlHistory': [
          jsonEncode({
            'protocol': 'https://',
            'url': 'odoo.example.com',
            'db': 'prod',
            'username': 'alice',
            'password': 'hist-pw',
          }),
          'https://plain.example.com',
        ],
      });
      await PasswordStore.writeMap(
        PasswordStore.urlHistoryMap,
        {'https://odoo.example.com': 'old-secret'},
      );

      await PasswordStore.migrateUrlHistory();

      final prefs = await SharedPreferences.getInstance();
      final history = prefs.getStringList('urlHistory')!;
      expect(history.join().contains('hist-pw'), isFalse);
      expect(history.first.contains('alice'), isTrue);
      expect(history.last, 'https://plain.example.com');
      expect(await PasswordStore.readMap(PasswordStore.urlHistoryMap), isEmpty);

      // Idempotent.
      await PasswordStore.migrateUrlHistory();
      expect(prefs.getStringList('urlHistory'), history);
    });
  });

  group('removeAccount', () {
    test('drops only that account\'s keyed secrets and the active password',
        () async {
      await PasswordStore.write('active');
      await PasswordStore.writeMap(
        PasswordStore.isarMap,
        {'a@db': '1', 'b@db': '2'},
      );
      await PasswordStore.writeMap(
        PasswordStore.accountsMap,
        {'1|https://x|db': '1', '2|https://x|db': '2'},
      );

      await PasswordStore.removeAccount(
        isarKey: 'a@db',
        savedAccountKey: '1|https://x|db',
      );

      expect(await PasswordStore.read(), isNull);
      expect(await PasswordStore.readMap(PasswordStore.isarMap), {'b@db': '2'});
      expect(
        await PasswordStore.readMap(PasswordStore.accountsMap),
        {'2|https://x|db': '2'},
      );
    });
  });

  group('clearAll', () {
    test('wipes every password map, including URL history', () async {
      await PasswordStore.write('pw');
      await PasswordStore.writeMap(PasswordStore.accountsMap, {'a': '1'});
      await PasswordStore.writeMap(PasswordStore.isarMap, {'b': '2'});
      await PasswordStore.writeMap(PasswordStore.urlHistoryMap, {'c': '3'});

      await PasswordStore.clearAll();

      expect(await PasswordStore.read(), isNull);
      expect(await PasswordStore.readMap(PasswordStore.accountsMap), isEmpty);
      expect(await PasswordStore.readMap(PasswordStore.isarMap), isEmpty);
      expect(await PasswordStore.readMap(PasswordStore.urlHistoryMap), isEmpty);
    });
  });
}
