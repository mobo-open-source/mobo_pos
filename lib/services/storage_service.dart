import 'dart:convert';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'password_store.dart';
import 'session_store.dart';
import 'session_store.dart';
import 'password_store.dart';

/// Service for persisting session data, login states, and account information using SharedPreferences.
class StorageService {
  /// Saves the provided [OdooSession] details to local storage.
  Future<void> saveSession(OdooSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('username', session.userName);
    await prefs.setString('userLogin', session.userLogin);
    await prefs.setString('userId', session.userId.toString());
    await SessionStore.write(session.id);
    await prefs.setString("userName", session.userName);
    await prefs.setString("partnerId", session.partnerId.toString());
    await prefs.setString("userLang", session.userLang);
    await prefs.setString("userTz", session.userTz);
    await prefs.setBool("isSystem", session.isSystem);
    await prefs.setString("serverVersion", session.serverVersion);
    await prefs.setString("companyId", session.companyId.toString());
    await prefs.setString(
      "allowedCompanies",
      session.allowedCompanies.toString(),
    );
  }

  /// Saves the login state, database name, server URL, and password to persistent storage.
  Future<void> saveLoginState({
    required bool isLoggedIn,
    required String database,
    required String url,
    required String password,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isLoggedIn', isLoggedIn);
    await prefs.setString('dbName', database);
    await prefs.setString('database', database);
    await prefs.setString('uri', url);
    await PasswordStore.write(password);
  }

  /// Retrieves the current login status and saved credentials.
  Future<Map<String, dynamic>> getLoginStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'isLoggedIn': prefs.getBool('isLoggedIn') ?? false,
      'logoutAction': prefs.getBool('logoutAction') ?? false,
      'dbName': prefs.getString('dbName') ?? '',
      'uri': prefs.getString('uri') ?? '',
      'password': (await PasswordStore.read()) ?? '',
    };
  }

  static const _accountsKey = 'loggedInAccounts';

  static String _accountKey(Map<String, dynamic> a) =>
      '${a['userId']}|${a['uri']}|${a['dbName']}';

  /// Saves or updates an account in the list of logged-in accounts.
  ///
  /// The account's `sessionId` and `password` are kept in secure storage
  /// ([SessionStore], [PasswordStore]), never in the plaintext accounts list.
  Future<void> saveAccount(Map<String, dynamic> account) async {
    final accounts = await getAccounts();
    final key = _accountKey(account);
    accounts.removeWhere((a) => _accountKey(a) == key);
    accounts.add(Map<String, dynamic>.from(account));
    await _persistAccounts(accounts);
  }

  /// Returns the saved accounts, with each `sessionId` and `password` read
  /// back from secure storage. Values left in plaintext by older app versions
  /// are moved into secure storage on the way.
  Future<List<Map<String, dynamic>>> getAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final accountsJson = prefs.getString(_accountsKey);
    if (accountsJson == null) return [];
    final accounts =
        (jsonDecode(accountsJson) as List<dynamic>)
            .cast<Map<String, dynamic>>();

    final sessions = await SessionStore.readAccountSessions();
    final passwords = await PasswordStore.readMap(PasswordStore.accountsMap);
    var migrated = false;
    for (final a in accounts) {
      final key = _accountKey(a);
      final legacySession = (a['sessionId'] ?? '').toString();
      if (legacySession.isNotEmpty) {
        sessions[key] = legacySession;
        migrated = true;
      }
      final legacyPassword = (a['password'] ?? '').toString();
      if (legacyPassword.isNotEmpty) {
        passwords[key] = legacyPassword;
        migrated = true;
      }
      a['sessionId'] = sessions[key] ?? '';
      a['password'] = passwords[key] ?? '';
    }
    if (migrated) await _persistAccounts(accounts);
    return accounts;
  }

  /// Writes the accounts list with session ids split out into secure storage.
  Future<void> _persistAccounts(List<Map<String, dynamic>> accounts) async {
    final prefs = await SharedPreferences.getInstance();
    final sessions = <String, String>{};
    final passwords = <String, String>{};
    final stripped = <Map<String, dynamic>>[];
    for (final a in accounts) {
      final id = (a['sessionId'] ?? '').toString();
      if (id.isNotEmpty) sessions[_accountKey(a)] = id;
      final pw = (a['password'] ?? '').toString();
      if (pw.isNotEmpty) passwords[_accountKey(a)] = pw;
      stripped.add(
        Map<String, dynamic>.from(a)
          ..remove('sessionId')
          ..remove('password'),
      );
    }
    await SessionStore.writeAccountSessions(sessions);
    await PasswordStore.writeMap(PasswordStore.accountsMap, passwords);
    await prefs.setString(_accountsKey, jsonEncode(stripped));
  }

  Future<void> clearAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accountsKey);
    await SessionStore.writeAccountSessions({});
    await PasswordStore.writeMap(PasswordStore.accountsMap, {});
  }

  /// Removes a single account from the list of logged-in accounts, matched
  /// the same way [saveAccount] dedupes: by `(userId, uri, dbName)`.
  Future<void> removeAccount(Map<String, dynamic> account) async {
    final accounts = await getAccounts();
    final key = _accountKey(account);
    accounts.removeWhere((a) => _accountKey(a) == key);
    await _persistAccounts(accounts);
  }
}
