import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:isar_community/isar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../Isarmodel/Isar.dart';
import '../Isarmodel/user_profile.dart';

/// Keeps Odoo account passwords in the platform keystore (Android Keystore /
/// iOS Keychain) through [FlutterSecureStorage] instead of plaintext
/// `SharedPreferences` or the Isar database.
///
/// There is one secret per *place* a password used to be written:
///
/// * the active login ([read] / [write] / [clear]),
/// * each saved account in `StorageService` (keyed `userId|uri|dbName`),
/// * each Isar account row (keyed `username@database`).
///
/// URL-history suggestions never keep passwords.
///
/// Passwords written by older app versions are moved here by
/// [migrateLegacyPasswords], and the plaintext copies are deleted.
class PasswordStore {
  PasswordStore._();

  static const _storage = FlutterSecureStorage();
  static const _activeKey = 'password';

  /// Secure-storage names for the keyed password maps.
  static const accountsMap = 'account_passwords';
  static const isarMap = 'isar_account_passwords';
  /// Legacy only: no longer written, deleted on startup and logout.
  static const urlHistoryMap = 'url_history_passwords';

  static const _migratedFlag = 'passwords_secured_v1';

  // Keeps the login usable for the life of the process even if the keystore
  // is temporarily unavailable.
  static String? _cached;
  static bool _cacheLoaded = false;

  /// Simulates a fresh process: forgets the in-memory copy.
  @visibleForTesting
  static void resetCache() {
    _cached = null;
    _cacheLoaded = false;
  }

  // ---------------------------------------------------------------- active

  /// The active login's password, or null when logged out.
  static Future<String?> read() async {
    if (_cacheLoaded) return _cached;
    String? value;
    try {
      value = await _storage.read(key: _activeKey);
    } catch (_) {
      value = null;
    }
    if (value == null || value.isEmpty) {
      final legacy = await _takeLegacyActive();
      if (legacy != null) {
        value = legacy;
        await _safeWrite(_activeKey, legacy);
      }
    }
    _cached = (value == null || value.isEmpty) ? null : value;
    _cacheLoaded = true;
    return _cached;
  }

  static Future<void> write(String password) async {
    _cached = password.isEmpty ? null : password;
    _cacheLoaded = true;
    await _removeLegacyActive();
    if (password.isEmpty) {
      await _safeDelete(_activeKey);
    } else {
      await _safeWrite(_activeKey, password);
    }
  }

  /// Forgets the active login's password (logout).
  static Future<void> clear() async {
    _cached = null;
    _cacheLoaded = true;
    await _removeLegacyActive();
    await _safeDelete(_activeKey);
  }

  /// Forgets every stored password, including any URL-history passwords left
  /// by older app versions.
  static Future<void> clearAll() async {
    await clear();
    await _safeDelete(accountsMap);
    await _safeDelete(isarMap);
    await _safeDelete(urlHistoryMap);
  }

  /// Removes the keyed secrets of one signed-in account (logout): its entry in
  /// the Isar-account map (`username@database`) and the saved-accounts map
  /// (`userId|uri|dbName`), plus the active login password.
  static Future<void> removeAccount({
    required String isarKey,
    String? savedAccountKey,
  }) async {
    final isarSecrets = await readMap(isarMap);
    if (isarSecrets.remove(isarKey) != null) {
      await writeMap(isarMap, isarSecrets);
    }
    if (savedAccountKey != null) {
      final saved = await readMap(accountsMap);
      if (saved.remove(savedAccountKey) != null) {
        await writeMap(accountsMap, saved);
      }
    }
    await clear();
  }

  // ----------------------------------------------------------- keyed maps

  static Future<Map<String, String>> readMap(String name) async {
    try {
      final raw = await _storage.read(key: name);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return {};
    }
  }

  static Future<void> writeMap(String name, Map<String, String> values) async {
    if (values.isEmpty) {
      await _safeDelete(name);
    } else {
      await _safeWrite(name, jsonEncode(values));
    }
  }

  /// Passwords of the Isar account rows, keyed `username@database`.
  static Future<Map<String, String>> readIsarPasswords() => readMap(isarMap);

  static Future<void> saveIsarPassword(String accountKey, String password) async {
    if (accountKey.isEmpty) return;
    final map = await readMap(isarMap);
    if (password.isEmpty) {
      map.remove(accountKey);
    } else {
      map[accountKey] = password;
    }
    await writeMap(isarMap, map);
  }

  // ------------------------------------------------------------ URL history

  /// URL suggestions never keep passwords. Strips any `password` field that
  /// older app versions saved into the `urlHistory` entries, and deletes the
  /// url-history secret map. Safe to call repeatedly.
  static Future<void> migrateUrlHistory() async {
    await _safeDelete(urlHistoryMap);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('urlHistory');
      if (raw == null || raw.isEmpty) return;

      var changed = false;
      final cleaned = <String>[];
      for (final entry in raw) {
        try {
          final decoded = jsonDecode(entry);
          if (decoded is Map<String, dynamic> &&
              decoded.containsKey('password')) {
            decoded.remove('password');
            cleaned.add(jsonEncode(decoded));
            changed = true;
            continue;
          }
        } catch (_) {}
        cleaned.add(entry);
      }
      if (changed) await prefs.setStringList('urlHistory', cleaned);
    } catch (_) {}
  }

  // -------------------------------------------------------------- migration

  /// One-time startup migration of every plaintext password left by older
  /// app versions: the active login, the saved-accounts list (done lazily by
  /// `StorageService.getAccounts`), the URL history, and the Isar tables.
  static Future<void> migrateLegacyPasswords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_migratedFlag) == true) return;

      await read(); // moves the active login's password
      await migrateUrlHistory();
      await _migrateIsar();

      await prefs.setBool(_migratedFlag, true);
    } catch (_) {}
  }

  static Future<void> _migrateIsar() async {
    final isar = await IsarService.instance;
    final secrets = await readMap(isarMap);
    var moved = false;

    String keyOf(String? accountKey, String? username, String? database) =>
        accountKey ?? '${username ?? ''}@${database ?? ''}';

    await isar.writeTxn(() async {
      for (final a in await isar.signedAccounts.where().findAll()) {
        final pw = a.password;
        if (pw == null) continue;
        if (pw.isNotEmpty) {
          secrets[keyOf(a.accountKey, a.username, a.database)] = pw;
          moved = true;
        }
        a.password = null;
        await isar.signedAccounts.put(a);
      }
      for (final a in await isar.signedAccountListings.where().findAll()) {
        final pw = a.password;
        if (pw == null) continue;
        if (pw.isNotEmpty) {
          secrets.putIfAbsent(keyOf(a.accountKey, a.username, a.database), () => pw);
          moved = true;
        }
        a.password = null;
        await isar.signedAccountListings.put(a);
      }
      for (final p in await isar.userProfiles.where().findAll()) {
        final pw = p.password;
        if (pw == null) continue;
        if (pw.isNotEmpty) {
          secrets.putIfAbsent(keyOf(p.accountKey, p.username, p.dbName), () => pw);
          moved = true;
        }
        p.password = null;
        await isar.userProfiles.put(p);
      }
    });
    if (moved) await writeMap(isarMap, secrets);
  }

  // ---------------------------------------------------------------- helpers

  static Future<String?> _takeLegacyActive() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getString('password');
      if (legacy == null || legacy.isEmpty) return null;
      await _removeLegacyActive();
      return legacy;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _removeLegacyActive() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('password');
    } catch (_) {}
  }

  static Future<void> _safeWrite(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }

  static Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }
}
