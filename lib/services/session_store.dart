import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps Odoo session ids in the platform keystore (Android Keystore / iOS
/// Keychain) through [FlutterSecureStorage] instead of plaintext
/// `SharedPreferences`.
///
/// * [read] / [write] / [clear] handle the active login's `session_id`.
/// * [readAccountSessions] / [writeAccountSessions] handle the session ids of
///   the saved (switchable) accounts, keyed by `userId|uri|dbName`.
///
/// Values written by older app versions to `SharedPreferences` are moved into
/// secure storage the first time they are read, then deleted from prefs.
class SessionStore {
  SessionStore._();

  static const _storage = FlutterSecureStorage();
  static const _sessionKey = 'session_id';
  static const _accountSessionsKey = 'account_sessions';

  // Keeps the session usable for the life of the process even if the
  // keystore is temporarily unavailable.
  static String? _cached;
  static bool _cacheLoaded = false;

  /// Simulates a fresh process: forgets the in-memory copy.
  @visibleForTesting
  static void resetCache() {
    _cached = null;
    _cacheLoaded = false;
  }

  /// The active session id, or null when logged out.
  static Future<String?> read() async {
    if (_cacheLoaded) return _cached;
    String? value;
    try {
      value = await _storage.read(key: _sessionKey);
    } catch (_) {
      value = null;
    }
    if (value == null || value.isEmpty) {
      final legacy = await _takeLegacy();
      if (legacy != null) {
        value = legacy;
        await _safeWrite(_sessionKey, legacy);
      }
    }
    _cached = (value == null || value.isEmpty) ? null : value;
    _cacheLoaded = true;
    return _cached;
  }

  static Future<void> write(String sessionId) async {
    _cached = sessionId.isEmpty ? null : sessionId;
    _cacheLoaded = true;
    await _removeLegacy();
    if (sessionId.isEmpty) {
      await _safeDelete(_sessionKey);
    } else {
      await _safeWrite(_sessionKey, sessionId);
    }
  }

  /// Forgets the active session id (logout).
  static Future<void> clear() async {
    _cached = null;
    _cacheLoaded = true;
    await _removeLegacy();
    await _safeDelete(_sessionKey);
  }

  /// Forgets every stored session id, including the saved accounts'.
  static Future<void> clearAll() async {
    await clear();
    await _safeDelete(_accountSessionsKey);
  }

  static Future<Map<String, String>> readAccountSessions() async {
    try {
      final raw = await _storage.read(key: _accountSessionsKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return {};
    }
  }

  static Future<void> writeAccountSessions(Map<String, String> sessions) async {
    if (sessions.isEmpty) {
      await _safeDelete(_accountSessionsKey);
    } else {
      await _safeWrite(_accountSessionsKey, jsonEncode(sessions));
    }
  }

  static Future<String?> _takeLegacy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getString('session_id');
      if (legacy == null || legacy.isEmpty) return null;
      await _removeLegacy();
      return legacy;
    } catch (_) {
      return null;
    }
  }

  /// Deletes the plaintext copies left by older app versions.
  static Future<void> _removeLegacy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('session_id');
      await prefs.remove('sessionId');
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
