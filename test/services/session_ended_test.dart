import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/Loginpage/server_setup_screen.dart';
import 'package:mobo_pos/core/motion_provider.dart';
import 'package:mobo_pos/core/navigation/global_keys.dart';
import 'package:mobo_pos/providers/theme_provider.dart';
import 'package:mobo_pos/services/auth_service.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:mobo_pos/services/password_store.dart';
import 'package:mobo_pos/services/session_renewal.dart';
import 'package:mobo_pos/services/session_store.dart';
import 'package:mobo_pos/services/storage_service.dart';
import 'package:mobo_pos/widgets/logout_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_odoo_server.dart';
import '../helpers/test_helpers.dart';

/// A session Odoo has ended must stay ended in the app.
///
/// Odoo's Preferences → Devices → Log out deletes the device's session, and
/// a new `db_name` makes the server drop the old database's sessions. The
/// app used to answer the failure by signing in again with the saved
/// password, so the browser was logged out and the app carried on.

const _url = 'https://erp.example.com';
const _otherUrl = 'https://x.example.com';

final _sessionExpired = FakeReply.error(
  'odoo.http.SessionExpiredException',
  'Session expired',
  code: 100,
);

const _notFoundPage = FakeReply(404, '<html><body>Not Found</body></html>');

/// Odoo's `get_session_info` for a session of user [uid].
FakeReply _sessionInfo(int uid) =>
    FakeReply.result({'uid': uid, 'db': 'A', 'username': 'admin'});

/// A password sign-in that would succeed: it must never be asked for.
final _signedInAgain = FakeReply.result({
  'uid': 2,
  'partner_id': 3,
  'username': 'admin',
  'name': 'Admin',
  'is_system': true,
  'db': 'A',
  'user_context': {'lang': 'en_US', 'tz': 'UTC'},
  'server_version_info': [18, 0],
});

/// Odoo answering `call_kw` with [callKw] and `get_session_info` with
/// [sessionInfo]; the rest is what the login screen asks for.
FakeHandler _odoo({
  required FutureOr<FakeReply> Function() callKw,
  FutureOr<FakeReply> Function()? sessionInfo,
}) {
  return (method, url) {
    switch (url.path) {
      case '/web/dataset/call_kw':
        return callKw();
      case '/web/session/get_session_info':
        return (sessionInfo ?? () => _sessionInfo(2))();
      case '/web/session/authenticate':
        return _signedInAgain;
      case '/web/session/destroy':
        return FakeReply.result(null);
      case '/web/database/list':
        return const FakeReply(200, accessDeniedList);
      case '/web/login':
        return const FakeReply(200, loginForm);
      case '/web/health':
        return const FakeReply(200, '{"status": "pass"}');
    }
    return const FakeReply(404, 'Not Found');
  };
}

/// Counts the routes pushed on the app's navigator.
class _Pushes extends NavigatorObserver {
  int count = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
}

/// Signed in as admin (user 2) on database A of [_url] with a saved
/// password, so a quiet sign-in would be possible, and a second saved
/// account on another server.
Future<void> _signedIn() async {
  SharedPreferences.setMockInitialValues({
    'uri': _url,
    'lastUrl': _url,
    'dbName': 'A',
    'database': 'A',
    'username': 'admin',
    'userLogin': 'admin',
    'userId': '2',
    'isLoggedIn': true,
    'signed_accounts': ['admin@A', 'other@X'],
  });
  FlutterSecureStorage.setMockInitialValues({});
  SessionStore.resetCache();
  PasswordStore.resetCache();
  await SessionStore.write('sid-live');
  await PasswordStore.write('pw');
  await StorageService().saveAccount({
    'userId': 5,
    'uri': _otherUrl,
    'dbName': 'X',
    'userLogin': 'other',
    'sessionId': 'sid-other',
  });
  await OdooServerDatabase.rememberDatabase(_url, 'A');
}

Future<_Pushes> _openApp(WidgetTester tester) async {
  final pushes = _Pushes();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      navigatorObservers: [pushes],
      home: const Scaffold(body: Text('POS')),
    ),
  );
  pushes.count = 0;
  return pushes;
}

/// Long enough for a sign-out, which gives up on the local profile rows
/// after three seconds (Isar can't open under flutter test).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// What an app call on the stored session ended with: the client, or what
/// it threw.
class _Outcome {
  Object? value;
  Object? error;
}

_Outcome _callOnStoredSession() {
  final outcome = _Outcome();
  SessionStore.read()
      .then((sessionId) {
        return AuthService().getAuthenticatedClient(
          url: _url,
          database: 'A',
          username: 'admin',
          password: 'pw',
          sessionId: sessionId,
          userId: 2,
        );
      })
      .then<void>(
        (v) => outcome.value = v,
        onError: (Object e) {
          outcome.error = e;
        },
      );
  return outcome;
}

int _count(FakeOdooServer server, String path) =>
    server.paths.where((p) => p == path).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(MockFontLoader.setup);
  tearDown(FakeOdooServer.restore);

  group('a session Odoo has ended', () {
    testWidgets('signs out with the message, never signing in again', (
      tester,
    ) async {
      await _signedIn();
      final server = FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo: () => _sessionExpired,
        ),
      )..serve();
      final pushes = await _openApp(tester);

      final call = _callOnStoredSession();
      await _settle(tester);

      expect(call.error, isA<SessionRejectedException>());
      expect(pushes.count, 1);
      expect(find.byType(ServerSetupScreen), findsOneWidget);
      expect(find.text(SessionRenewal.message), findsOneWidget);
      expect(_count(server, '/web/session/authenticate'), 0);
      // The server already ended it: nothing to end.
      expect(_count(server, '/web/session/destroy'), 0);

      final prefs = await SharedPreferences.getInstance();
      expect(await SessionStore.read(), isNull);
      expect(prefs.getStringList('signed_accounts'), ['other@X']);
      final saved = await StorageService().getAccounts();
      expect(saved.map((a) => a['uri']), [_otherUrl]);
      expect(await OdooServerDatabase.rememberedDatabase(_url), 'A');
    });

    testWidgets('a page instead of JSON (404) signs out too', (tester) async {
      await _signedIn();
      final server = FakeOdooServer(
        _odoo(callKw: () => _notFoundPage, sessionInfo: () => _notFoundPage),
      )..serve();
      final pushes = await _openApp(tester);

      final call = _callOnStoredSession();
      await _settle(tester);

      expect(call.error, isA<SessionRejectedException>());
      expect(pushes.count, 1);
      expect(find.text(SessionRenewal.message), findsOneWidget);
      expect(_count(server, '/web/session/authenticate'), 0);
    });

    testWidgets('many calls at once: one check, one sign-out', (tester) async {
      await _signedIn();
      final server = FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo: () async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return _sessionExpired;
          },
        ),
      )..serve();
      final pushes = await _openApp(tester);

      final calls = [
        _callOnStoredSession(),
        _callOnStoredSession(),
        _callOnStoredSession(),
      ];
      await _settle(tester);

      for (final call in calls) {
        expect(call.error, isA<SessionRejectedException>());
      }
      expect(_count(server, '/web/session/get_session_info'), 1);
      expect(pushes.count, 1);
      expect(find.text(SessionRenewal.message), findsOneWidget);
    });

    testWidgets('is found when the app comes back to the foreground', (
      tester,
    ) async {
      await _signedIn();
      final server = FakeOdooServer(
        _odoo(
          callKw: () => _sessionInfo(2),
          sessionInfo: () => _sessionExpired,
        ),
      )..serve();
      final pushes = await _openApp(tester);

      unawaited(SessionRenewal.verifySession());
      await _settle(tester);

      expect(pushes.count, 1);
      expect(find.text(SessionRenewal.message), findsOneWidget);
      expect(_count(server, '/web/session/authenticate'), 0);
    });
  });

  group('a session that is still alive', () {
    testWidgets('is retried once and stays signed in', (tester) async {
      await _signedIn();
      var calls = 0;
      final server = FakeOdooServer(
        _odoo(
          callKw:
              () =>
                  ++calls == 1
                      ? _sessionExpired
                      : FakeReply.result([
                        {'id': 2},
                      ]),
        ),
      )..serve();
      final pushes = await _openApp(tester);

      final call = _callOnStoredSession();
      await _settle(tester);

      expect(call.error, isNull);
      expect(call.value, isNotNull);
      expect(_count(server, '/web/dataset/call_kw'), 2);
      expect(_count(server, '/web/session/get_session_info'), 1);
      expect(
        server.requests
            .where((r) => r.url.path == '/web/session/get_session_info')
            .single
            .sessionId,
        'sid-live',
      );
      expect(_count(server, '/web/session/authenticate'), 0);
      expect(pushes.count, 0);
      expect(await SessionStore.read(), 'sid-live');
    });

    testWidgets('is not checked again on the resume when nobody is signed in', (
      tester,
    ) async {
      await _signedIn();
      await SessionStore.clear();
      final server = FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo: () => _sessionExpired,
        ),
      )..serve();
      final pushes = await _openApp(tester);

      unawaited(SessionRenewal.verifySession());
      await _settle(tester);

      expect(server.paths, isEmpty);
      expect(pushes.count, 0);
    });
  });

  group('a server that cannot be reached keeps the session', () {
    testWidgets('no network', (tester) async {
      await _signedIn();
      FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo:
              () => throw const SocketException('Network is unreachable'),
        ),
      ).serve();
      final pushes = await _openApp(tester);

      final call = _callOnStoredSession();
      await _settle(tester);

      expect(call.error, isA<SocketException>());
      expect(pushes.count, 0);
      expect(find.text('POS'), findsOneWidget);
      expect(await SessionStore.read(), 'sid-live');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('signed_accounts'), ['admin@A', 'other@X']);
    });

    testWidgets('a proxy answering for a server that is down', (tester) async {
      await _signedIn();
      FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo: () => const FakeReply(502, '<html>Bad Gateway</html>'),
        ),
      ).serve();
      final pushes = await _openApp(tester);

      final call = _callOnStoredSession();
      await _settle(tester);

      expect(call.error, isA<HttpException>());
      expect(pushes.count, 0);
      expect(await SessionStore.read(), 'sid-live');
    });

    testWidgets('on the resume as well', (tester) async {
      await _signedIn();
      FakeOdooServer(
        _odoo(
          callKw: () => _sessionExpired,
          sessionInfo:
              () => throw const SocketException('Network is unreachable'),
        ),
      ).serve();
      final pushes = await _openApp(tester);

      unawaited(SessionRenewal.verifySession());
      await _settle(tester);

      expect(pushes.count, 0);
      expect(await SessionStore.read(), 'sid-live');
    });
  });

  testWidgets('logout ends the sessions it forgets on the server, the '
      'active one under the id Odoo rotated it to', (tester) async {
    await _signedIn();
    final server = FakeOdooServer(
      _odoo(
        callKw:
            () => FakeReply(
              200,
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 1,
                'result': [
                  {'id': 2},
                ],
              }),
              {
                'content-type': 'application/json',
                'set-cookie': 'session_id=sid-rotated; Path=/; HttpOnly',
              },
            ),
      ),
    )..serve();
    final pushes = _Pushes();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => MotionProvider()),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [pushes],
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => showDialog<void>(
                        context: context,
                        builder:
                            (_) =>
                                LogoutDialog(storageService: StorageService()),
                      ),
                  child: const Text('Profile'),
                ),
          ),
        ),
      ),
    );

    // An ordinary call: Odoo rotates the session id.
    final call = _callOnStoredSession();
    await _settle(tester);
    expect(call.error, isNull);
    expect(await SessionStore.read(), 'sid-rotated');

    await tester.tap(find.text('Profile'));
    await tester.pump();
    await tester.tap(find.text('Log Out'));
    await _settle(tester);

    expect(find.byType(ServerSetupScreen), findsOneWidget);
    final destroyed = server.requests
        .where((r) => r.url.path == '/web/session/destroy')
        .map((r) => '${r.url.origin} ${r.sessionId}');
    expect(
      destroyed,
      unorderedEquals(['$_url sid-rotated', '$_otherUrl sid-other']),
    );
    expect(await SessionStore.read(), isNull);
  });
}
