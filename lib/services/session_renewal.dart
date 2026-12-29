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

  /// The server checks in flight, by session, each shared by the calls that
  /// find that session dead at the same time.
  static final Map<String, Future<String>> _checks = {};

  /// An id the session may have been rotated to, seen while the server could
  /// not be asked about it. [_confirm] tries it before it gives a session up.
  static String? _unconfirmed;

  /// Whether [error] is how a call fails on a session the server may have
  /// ended: "session expired", a page (a 404, a login form) where JSON was
  /// due, or Odoo's own 404 once its database is gone.
  static bool mayBeEnded(Object error) {
    if (error is OdooSessionExpiredException || error is FormatException) {
      return true;
    }
    final fault = error is OdooException ? error.error : null;
    if (fault is! Map) return false;
    final data = fault['data'];
    return fault['code'] == 404 ||
        (data is Map && data['name'] == 'werkzeug.exceptions.NotFound');
  }

  /// Whether [error] means the server could not be reached.
  static bool isNetworkError(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException ||
      error is TlsException ||
      error is http.ClientException;

  /// Whether the session [sessionId] at [url] is still signed in as
  /// [userId] (any user when unknown), in [database] when one is given, asked
  /// of the server through [sessionInfoOf].
  ///
  /// Throws an error that [isNetworkError] knows when the server can't tell.
  static Future<bool> isSessionLive(
    String url,
    String sessionId,
    int userId, {
    String database = '',
  }) async {
    final info = await sessionInfoOf(url, sessionId);
    final uid = info?['uid'];
    if (uid is! int || uid <= 0 || (userId > 0 && uid != userId)) return false;
    final db = info?['db'];
    return database.isEmpty || db is! String || db == database;
  }

  /// What Odoo at [url] says of [sessionId], or null once it no longer has
  /// that session: its session-expired fault, or a 404 for a database it no
  /// longer serves.
  ///
  /// Throws an error that [isNetworkError] knows when that can't be told: the
  /// server can't be reached, a proxy or Wi-Fi login page answers in its
  /// place, or Odoo reports a fault of its own. None of those ends a session.
  static Future<Map<String, dynamic>?> sessionInfoOf(
    String url,
    String sessionId,
  ) async {
    final server = Uri.parse(Uri.parse(url).origin);
    final client = OdooHttpClient();
    try {
      var response = await _askForSession(client, server, sessionId);
      if (response.statusCode == 404) {
        // Odoo 16 and later also answer 404 while PostgreSQL is down. Asked
        // again after the health check, in case it came back in between.
        await _checkDatabaseServer(client, server);
        response = await _askForSession(client, server, sessionId);
        if (response.statusCode == 404) return null;
      }
      if (response.statusCode != 200) throw _serverFailed();

      final answer = _decode(response.body);
      final error = answer is Map ? answer['error'] : null;
      if (error is Map && (error['code'] == 100 || error['code'] == 404)) {
        return null;
      }
      final result = answer is Map ? answer['result'] : null;
      if (result is! Map) throw _serverFailed();
      return Map<String, dynamic>.from(result);
    } finally {
      client.close();
    }
  }

  static Future<http.Response> _askForSession(
    http.Client client,
    Uri server,
    String sessionId,
  ) => _post(client, server.replace(path: '/web/session/get_session_info'), {
    'Cookie': 'session_id=$sessionId',
  });

  static Future<http.Response> _post(
    http.Client client,
    Uri address, [
    Map<String, String> headers = const {},
  ]) => client
      .post(
        address,
        headers: {
          'Content-Type': 'application/json',
          'ngrok-skip-browser-warning': 'true',
          ...headers,
        },
        body: jsonEncode({
          'jsonrpc': '2.0',
          'method': 'call',
          'params': const {},
          'id': 1,
        }),
      )
      .timeout(const Duration(seconds: 20));

  /// Throws while Odoo at [server] reports that it can't reach PostgreSQL, and
  /// while it is not Odoo that answers: a proxy or tunnel can give a 404 for
  /// every page as long as Odoo is stopped.
  ///
  /// Odoo 15 and older have no health page (404), but they end the session
  /// themselves when PostgreSQL is down.
  static Future<void> _checkDatabaseServer(
    http.Client client,
    Uri server,
  ) async {
    final health = await client
        .get(
          server.replace(
            path: '/web/health',
            queryParameters: const {'db_server_status': '1'},
          ),
        )
        .timeout(const Duration(seconds: 20));
    if (health.statusCode == 200) {
      // A website that answers in Odoo's place can give a 200 for every
      // address.
      final answer = _decode(health.body);
      if (answer is Map && answer['status'] != null) return;
    }
    if (health.statusCode == 404) {
      // Every Odoo has this page, with or without a database.
      final version = await _post(
        client,
        server.replace(path: '/web/webclient/version_info'),
      );
      final answer = _decode(version.body);
      final result = answer is Map ? answer['result'] : null;
      if (result is Map && result['server_version'] != null) return;
    }
    throw _serverFailed();
  }

  static dynamic _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static HttpException _serverFailed() =>
      const HttpException('The server is not answering.');

  /// Confirms with the server that the signed-in session [sessionId] at
  /// [url] is still [userId]'s, and returns the session id to use from now
  /// on.
  ///
  /// When the server has ended it, the account is signed out (see
  /// [signOut]) and [SessionRejectedException] is thrown. Network errors
  /// pass through and keep the session. Calls made while a check of the same
  /// session runs share it.
  static Future<String> confirmSession({
    required String url,
    required String sessionId,
    required int userId,
  }) {
    final key = '$url|$sessionId|$userId';
    return _checks[key] ??= _confirm(
      url,
      sessionId,
      userId,
    ).whenComplete(() {
      // Not returned: whenComplete would wait for the check it is part of.
      _checks.remove(key);
    });
  }

  static Future<String> _confirm(
    String url,
    String sessionId,
    int userId,
  ) async {
    final signOuts = _signOuts;
    if (await isSessionLive(url, sessionId, userId)) return sessionId;

    final signedIn = await _signedIn();
    if (signedIn.sessionId.isEmpty) throw const SessionRejectedException();
    // The answer is about the account that was in use when it was asked for.
    if (_origin(signedIn.url) != _origin(url) ||
        (userId > 0 && signedIn.userId != userId)) {
      throw _serverFailed();
    }
    // The id may only be the one Odoo has replaced: the app may have stored
    // the new one since, and the POS web view follows the rotation by itself.
    final others = {
      signedIn.sessionId,
      await _webViewSessionId(url),
      _unconfirmed,
    }..removeAll([null, '', sessionId]);
    for (final other in others.cast<String>()) {
      if (await isSessionLive(
        url,
        other,
        userId,
        database: signedIn.database,
      )) {
        await _adopt(sessionId, other);
        return other;
      }
    }
    // Nor does it say anything about a sign-in made since.
    if (await _signedIn() != signedIn) throw _serverFailed();
    throw await _refused(signOuts, null);
  }

  /// The account in use, as it is stored now.
  static Future<({String url, String database, int userId, String sessionId})>
  _signedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      url: prefs.getString('uri') ?? '',
      database: prefs.getString('dbName') ?? '',
      userId: int.tryParse(prefs.getString('userId') ?? '') ?? 0,
      sessionId: await SessionStore.read() ?? '',
    );
  }

  static String _origin(String url) {
    try {
      return Uri.parse(url.trim()).origin;
    } catch (_) {
      return url;
    }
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
      final prefs = await SharedPreferences.getInstance();
      if (!await isSessionLive(
        url,
        webView,
        userId,
        database: prefs.getString('dbName') ?? '',
      )) {
        return sessionId;
      }
    } catch (_) {
      _unconfirmed = webView;
      return sessionId;
    }
    await _adopt(sessionId, webView);
    return webView;
  }

  /// The session of the saved [account], when it has one the server still
  /// knows, or null. Throws when the server can't tell.
  static Future<OdooSession?> savedSession(RefusedAccount account) async {
    for (final saved in await StorageService().getAccounts()) {
      final sessionId = saved['sessionId']?.toString() ?? '';
      if (sessionId.isEmpty || !_isAccount(saved, account)) continue;
      final info = await sessionInfoOf(account.url, sessionId);
      if (info == null || info['db'] != account.database) continue;
      try {
        final session = OdooSession.fromSessionInfo({...info, 'id': sessionId});
        if (session.userId.toString() == saved['userId']?.toString()) {
          return session;
        }
      } on TypeError {
        // No user any more.
      }
    }
    return null;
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
      httpClient: OdooHttpClient(JsonCookiesClient()),
    );
    var keep = false;
    try {
      final result = await call(client);
      keep = identical(result, client);
      final id = await _adoptRotated(client, session.id);
      if (keep) _followRotation(url, client, session.userId, id);
      return result;
    } catch (e) {
      // The session is live, only the call failed: its answer can still be
      // the one that carried a new id.
      if (!mayBeEnded(e)) await _adoptRotated(client, session.id);
      rethrow;
    } finally {
      if (!keep) client.close();
    }
  }

  /// Stores the id Odoo rotated [client]'s session [previous] to, if it did,
  /// and returns the current one.
  static Future<String> _adoptRotated(
    OdooClient client,
    String previous,
  ) async {
    final id = client.sessionId?.id ?? '';
    if (id.isEmpty || id == previous) return previous;
    await _adopt(previous, id);
    return id;
  }

  /// Stores the ids Odoo rotates the session [id] to while its caller keeps
  /// using [client]. An answer that is not about a live session carries an
  /// anonymous one, so the server is asked first.
  static void _followRotation(
    String url,
    OdooClient client,
    int userId,
    String id,
  ) {
    var stored = id;
    client.sessionStream.listen((_) async {
      final current = client.sessionId?.id ?? '';
      if (current.isEmpty || current == stored) return;
      final previous = stored;
      stored = current;
      try {
        if (await isSessionLive(url, current, userId)) {
          await _adopt(previous, current);
        }
      } catch (_) {
        _unconfirmed = current;
      }
    });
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
      httpClient: OdooHttpClient(JsonCookiesClient()),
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
  /// When the server refuses the sign-in ("Access Denied", or the
  /// `uid: None` answer for an account with two-factor authentication, which
  /// odoo_rpc fails to read) [account] is signed out, or the current one when
  /// null, and [SessionRejectedException] is thrown. Network errors and
  /// faults of the server itself pass through unchanged.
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
    } on OdooException catch (e) {
      if (!_isRefusal(e)) rethrow;
      throw await _refused(signOuts, account);
    } on TypeError {
      throw await _refused(signOuts, account);
    }
    await OdooServerDatabase.rememberDatabase(client.baseURL, database);
    return session;
  }

  /// Whether Odoo turned the login or password down, rather than failing to
  /// check them (its database is down, for one).
  static bool _isRefusal(OdooException error) {
    final fault = error.error;
    if (fault is! Map) return error.message.contains('Authentication failed');
    final data = fault['data'];
    return data is Map && '${data['name']}'.endsWith('AccessDenied');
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
