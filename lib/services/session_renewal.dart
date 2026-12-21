import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:isar_community/isar.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../Isarmodel/Isar.dart';
import '../Isarmodel/user_profile.dart';
import '../Loginpage/server_setup_screen.dart';
import '../core/navigation/global_keys.dart';
import '../core/utils/server_url_policy.dart';
import '../providers/theme_provider.dart';
import 'database_expiry.dart';
import 'odoo_server_database.dart';
import 'password_store.dart';
import 'session_store.dart';
import 'storage_service.dart';
import '../core/network/odoo_http_client.dart';
import '../core/network/device_user_agent.dart';

/// Thrown by [SessionRenewal.renew] once the server has refused to renew a
/// session, and by [SessionRenewal.confirmSession] once it has said the
/// session ended, after the account has been signed out. The login screen
/// already says why, so callers stop without showing anything.
class SessionRejectedException implements Exception {
  const SessionRejectedException();

  @override
  String toString() => SessionRenewal.message;
}

/// A saved account whose session the server refused to renew.
class RefusedAccount {
  const RefusedAccount({
    required this.url,
    required this.database,
    required this.username,
    this.userId,
  });

  final String url;
  final String database;

  /// The login the account signs in with.
  final String username;
  final int? userId;
}

/// Keeps the app's Odoo session in step with the server, and signs the
/// account out once the server has ended it.
///
/// A call that fails the way a dead session does is checked with the server
/// ([confirmSession]); the saved password is never used to get past it, so
/// Odoo's "Log out" of the device, or a `db_name` / `dbfilter` change that
/// drops the old database's sessions, signs the app out too. [renew] is the
/// password sign-in of an explicit account switch, which signs that account
/// out when the server refuses it. A server that can't be reached only fails
/// the call: the session is kept.
class SessionRenewal {
  SessionRenewal._();

  /// Shown on the login screen once the server has refused or ended the
  /// session.
  static const message = 'Your session has expired. Please sign in again.';

  /// Counts sign-outs, so renewals that were in flight when another one
  /// signed out don't sign out again.
  static int _signOuts = 0;
  static Future<void>? _signingOut;

  /// The server check in flight, shared by the calls that find the session
  /// dead at the same time.
  static Future<String>? _check;

  /// Whether [error] is how a call fails on a session the server may have
  /// ended: "session expired", or a page (a 404, a login form) where JSON
  /// was due.
  static bool mayBeEnded(Object error) =>
      error is OdooSessionExpiredException || error is FormatException;

  /// Whether [error] means the server could not be reached.
  static bool isNetworkError(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException ||
      error is TlsException ||
      error is http.ClientException;

  /// Whether the session [sessionId] at [url] is still signed in as
  /// [userId] (any user when unknown), asked of the server through
  /// `/web/session/get_session_info`.
  ///
  /// Any other answer (a "session expired" error, another or no user, a page
  /// instead of JSON) means the session has ended. Network errors, and a
  /// gateway answering for a server that is down, are thrown.
  static Future<bool> isSessionLive(
    String url,
    String sessionId,
    int userId,
  ) async {
    final response = await http
        .post(
          Uri.parse('${Uri.parse(url).origin}/web/session/get_session_info'),
          headers: {
            'Content-Type': 'application/json',
            'Cookie': 'session_id=$sessionId',
            'User-Agent': DeviceUserAgent.value,
          },
          body: jsonEncode({
            'jsonrpc': '2.0',
            'method': 'call',
            'params': {},
            'id': 1,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (const {502, 503, 504}.contains(response.statusCode)) {
      throw HttpException(
        'The server is not answering (${response.statusCode}).',
      );
    }
    try {
      final body = jsonDecode(response.body);
      final result = body is Map ? body['result'] : null;
      final uid = result is Map ? result['uid'] : null;
      return uid is int && uid > 0 && (userId <= 0 || uid == userId);
    } on FormatException {
      return false;
    }
  }

  /// Confirms with the server that the signed-in session [sessionId] at
  /// [url] is still [userId]'s, and returns the session id to use from now
  /// on.
  ///
  /// When the server has ended it, the account is signed out (see
  /// [signOut]) and [SessionRejectedException] is thrown. Network errors
  /// pass through and keep the session. Calls made while a check runs share
  /// it.
  static Future<String> confirmSession({
    required String url,
    required String sessionId,
    required int userId,
  }) =>
      _check ??= _confirm(
        url,
        sessionId,
        userId,
      ).whenComplete(() => _check = null);

  static Future<String> _confirm(
    String url,
    String sessionId,
    int userId,
  ) async {
    final signOuts = _signOuts;
    if (await isSessionLive(url, sessionId, userId)) return sessionId;
    // The POS web view follows Odoo's rotation of the session id by itself:
    // the stored id may only be the one it replaced.
    final webView = await _webViewSessionId(url);
    if (webView != null &&
        webView != sessionId &&
        await isSessionLive(url, webView, userId)) {
      await _adopt(sessionId, webView);
      return webView;
    }
    throw await _refused(signOuts, null);
  }

  /// Returns the session id to use for the signed-in [sessionId] at [url]:
  /// the POS web view's when it holds a different, live session of [userId]
  /// (Odoo rotated the id there), which is then stored.
  static Future<String> followWebViewSession(
    String url,
    String sessionId,
    int userId,
  ) async {
    final webView = await _webViewSessionId(url);
    if (webView == null || webView == sessionId) return sessionId;
    try {
      if (!await isSessionLive(url, webView, userId)) return sessionId;
    } catch (_) {
      return sessionId;
    }
    await _adopt(sessionId, webView);
    return webView;
  }

  /// Runs [call] with a client of the stored [session] at [url], and keeps
  /// the id Odoo rotated the session to. The client is closed afterwards,
  /// unless [call] returns it.
  ///
  /// When the call fails the way a dead session does, the server decides
  /// ([confirmSession]): a live session is retried once, an ended one signs
  /// the account out and throws [SessionRejectedException]. A server that
  /// can't be reached fails the call and keeps the session.
  static Future<T> withSession<T>(
    String url,
    OdooSession session,
    Future<T> Function(OdooClient client) call,
  ) async {
    try {
      return await _callOnce(url, session, call);
    } catch (e) {
      if (!mayBeEnded(e)) rethrow;
    }
    final live = await confirmSession(
      url: url,
      sessionId: session.id,
      userId: session.userId,
    );
    return _callOnce(url, session.updateSessionId(live), call);
  }

  static Future<T> _callOnce<T>(
    String url,
    OdooSession session,
    Future<T> Function(OdooClient client) call,
  ) async {
    final client = OdooClient(
      url,
      sessionId: session,
      httpClient: OdooHttpClient(),
    );
    var keep = false;
    try {
      final result = await call(client);
      keep = identical(result, client);
      final rotated = client.sessionId?.id ?? '';
      if (rotated.isNotEmpty && rotated != session.id) {
        await _adopt(session.id, rotated);
      }
      return result;
    } finally {
      if (!keep) client.close();
    }
  }

  /// Stores [current], the id Odoo rotated the session [previous] to (Odoo
  /// 19 and 20 rotate it every three hours and delete the old one two
  /// minutes later), wherever [previous] was stored, so later calls, the
  /// next launch, a switch back to the account and logout use a live id.
  /// Only a live session gets here: a dead one's reply carries an anonymous
  /// cookie.
  static Future<void> _adopt(String previous, String current) async {
    if (await SessionStore.read() == previous) {
      await SessionStore.write(current);
    }
    final storage = StorageService();
    for (final account in await storage.getAccounts()) {
      if (account['sessionId'] == previous) {
        await storage.saveAccount(account..['sessionId'] = current);
      }
    }
  }

  /// The `session_id` cookie the POS web view holds for [url], if any.
  static Future<String?> _webViewSessionId(String url) async {
    try {
      final cookie = await CookieManager.instance()
          .getCookie(url: WebUri(url), name: 'session_id')
          .timeout(const Duration(seconds: 2));
      final value = cookie?.value?.toString() ?? '';
      return value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// Checks the signed-in session with the server, as the app comes back
  /// to the foreground. An ended one is signed out like a failed call;
  /// network errors are ignored, and nothing happens when no one is signed
  /// in.
  static Future<void> verifySession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final url = prefs.getString('uri') ?? '';
      final sessionId = await SessionStore.read() ?? '';
      if (url.isEmpty || sessionId.isEmpty) return;
      await confirmSession(
        url: url,
        sessionId: sessionId,
        userId: int.tryParse(prefs.getString('userId') ?? '') ?? 0,
      );
    } catch (_) {}
  }

  /// Ends the signed-in session on the server, under the stored id and the
  /// POS web view's, which Odoo may have rotated it to. Fire and forget: the
  /// ids are read before this returns, so the caller can forget them.
  static Future<void> endActiveSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final url = prefs.getString('uri') ?? '';
      if (url.isEmpty) return;
      final stored = await SessionStore.read();
      final webView = await _webViewSessionId(url);
      endServerSession(url, stored);
      if (webView != stored) endServerSession(url, webView);
    } catch (_) {}
  }

  /// Ends, on the server, every session a logout forgets: the signed-in one
  /// (see [endActiveSession]) and those of the saved accounts. Fire and
  /// forget.
  static Future<void> endSessionsOnLogout() async {
    await endActiveSession();
    try {
      final active = await SessionStore.read();
      for (final account in await StorageService().getAccounts()) {
        final sessionId = account['sessionId']?.toString();
        if (sessionId == active) continue;
        endServerSession(account['uri']?.toString() ?? '', sessionId);
      }
    } catch (_) {}
  }

  /// Ends [sessionId] on the server at [url] (`/web/session/destroy`), so it
  /// leaves Odoo's Devices list. Fire and forget: a slow or unreachable
  /// server never holds anything up, and a failure is ignored.
  static void endServerSession(String url, String? sessionId) {
    if (url.isEmpty || sessionId == null || sessionId.isEmpty) return;
    if (ServerUrlPolicy.violation(url) != null) return;
    unawaited(_destroy(url, sessionId));
  }

  static Future<void> _destroy(String url, String sessionId) async {
    final client = OdooClient(
      url,
      sessionId: OdooSession(
        id: sessionId,
        userId: 0,
        partnerId: 0,
        userLogin: '',
        userName: '',
        userLang: '',
        userTz: '',
        isSystem: false,
        dbName: '',
        serverVersion: '',
        companyId: 0,
        allowedCompanies: const [],
      ),
      httpClient: OdooHttpClient(),
    );
    try {
      await client.destroySession().timeout(const Duration(seconds: 10));
    } catch (_) {
    } finally {
      client.close();
    }
  }

  /// Signs [client] in to [database] again with [login] and [password].
  ///
  /// When the server refuses (any [OdooException], or the `uid: None`
  /// answer for an account with two-factor authentication, which odoo_rpc
  /// fails to read) [account] is signed out, or the current one when null,
  /// and [SessionRejectedException] is thrown. Network errors pass through
  /// unchanged.
  static Future<OdooSession> renew(
    OdooClient client, {
    required String database,
    required String login,
    required String password,
    RefusedAccount? account,
  }) async {
    final signOuts = _signOuts;
    final OdooSession session;
    try {
      session = await client.authenticate(database, login, password);
    } on OdooException {
      throw await _refused(signOuts, account);
    } on TypeError {
      throw await _refused(signOuts, account);
    }
    await OdooServerDatabase.rememberDatabase(client.baseURL, database);
    return session;
  }

  static Future<SessionRejectedException> _refused(
    int signOuts,
    RefusedAccount? account,
  ) async {
    if (signOuts == _signOuts) await signOut(account: account);
    return const SessionRejectedException();
  }

  /// Signs [account] (the current account when null) out like a logout,
  /// keeping the other saved accounts and the remembered databases, and
  /// opens the server step with [message]. Calls made while one is running
  /// share it. The server has already ended the session, so it is not asked
  /// to end it.
  static Future<void> signOut({RefusedAccount? account}) =>
      _signingOut ??= _signOut(account).whenComplete(() => _signingOut = null);

  static Future<void> _signOut(RefusedAccount? account) async {
    _signOuts++;
    final prefs = await SharedPreferences.getInstance();
    final refused = account ?? await _currentAccount(prefs);
    if (refused != null) await _forget(prefs, refused);

    await DatabaseExpiry.clearStoredSession();
    for (final key in const [
      'dbName',
      'database',
      'twoFactorRequired',
      'theme_mode',
    ]) {
      await prefs.remove(key);
    }
    try {
      await CookieManager.instance().deleteAllCookies();
    } catch (_) {}
    // Leaves the POS web view's full-screen mode; not worth waiting for.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();

    final context = navigatorKey.currentContext;
    if (context != null && context.mounted) {
      try {
        Provider.of<ThemeProvider>(
          context,
          listen: false,
        ).setThemeMode(ThemeMode.light);
      } catch (_) {}
    }
    unawaited(
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const ServerSetupScreen(initialMessage: message),
        ),
        (_) => false,
      ),
    );
  }

  static Future<RefusedAccount?> _currentAccount(
    SharedPreferences prefs,
  ) async {
    final sessionId = await SessionStore.read() ?? '';
    final url = prefs.getString('uri') ?? '';
    final username = prefs.getString('username') ?? '';
    if (sessionId.isEmpty || url.isEmpty || username.isEmpty) return null;
    return RefusedAccount(
      url: url,
      database: prefs.getString('dbName') ?? prefs.getString('database') ?? '',
      username: username,
      userId: int.tryParse(prefs.getString('userId') ?? ''),
    );
  }

  /// Removes [account] from every saved-account store, as logging it out
  /// does.
  static Future<void> _forget(
    SharedPreferences prefs,
    RefusedAccount account,
  ) async {
    final key = '${account.username}@${account.database}';
    final signed = prefs.getStringList('signed_accounts') ?? [];
    if (signed.remove(key)) {
      await prefs.setStringList('signed_accounts', signed);
    }
    for (final part in const ['username', 'password', 'server', 'db']) {
      await prefs.remove('cred_${key}_$part');
    }

    final passwords = await PasswordStore.readIsarPasswords();
    if (passwords.remove(key) != null) {
      await PasswordStore.writeMap(PasswordStore.isarMap, passwords);
    }

    final storage = StorageService();
    for (final saved in await storage.getAccounts()) {
      if (_isAccount(saved, account)) await storage.removeAccount(saved);
    }

    // Best effort, and never long enough to hold up the sign-out.
    try {
      await _forgetRows(key).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// Deletes the local profile rows of the account [key] names.
  static Future<void> _forgetRows(String key) async {
    final isar = await IsarService.instance;
    await isar.writeTxn(() async {
      await isar.userProfiles.filter().accountKeyEqualTo(key).deleteAll();
      await isar.signedAccounts
          .where()
          .accountIdentifierEqualTo(key)
          .deleteAll();
      await isar.signedAccountListings
          .where()
          .accountIdentifierEqualTo(key)
          .deleteAll();
    });
  }

  static bool _isAccount(Map<String, dynamic> saved, RefusedAccount account) {
    if (saved['uri'] != account.url || saved['dbName'] != account.database) {
      return false;
    }
    final userId = account.userId ?? 0;
    if (userId > 0) return saved['userId']?.toString() == userId.toString();
    return saved['userLogin'] == account.username;
  }
}
