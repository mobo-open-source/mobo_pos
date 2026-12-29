import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/Loginpage/login_layout.dart';
import 'package:mobo_pos/Loginpage/server_setup_screen.dart';
import 'package:mobo_pos/core/navigation/global_keys.dart';
import 'package:mobo_pos/services/auth_service.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:mobo_pos/services/password_store.dart';
import 'package:mobo_pos/services/session_renewal.dart';
import 'package:mobo_pos/services/session_store.dart';
import 'package:mobo_pos/services/storage_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_odoo_server.dart';
import '../helpers/test_helpers.dart';

const _url = 'https://erp.example.com';
const _otherUrl = 'https://x.example.com';

/// Odoo after its `db_name` moved from A to B: sessions of A are gone, a new
/// sign-in to A is refused, and the server now picks B by itself.
FakeReply _databaseChanged(String method, Uri url) {
  switch (url.path) {
    case '/web/dataset/call_kw':
      return FakeReply.error(
        'odoo.http.SessionExpiredException',
        'Session expired',
        code: 100,
      );
    case '/web/session/authenticate':
      return FakeReply.error(
        'odoo.exceptions.AccessError',
        'Database not found.',
      );
    case '/web/database/list':
      return const FakeReply(200, accessDeniedList);
    case '/web/login':
      return const FakeReply(200, loginForm);
    case '/web/health':
      return const FakeReply(200, '{"status": "pass"}');
  }
  return const FakeReply(404, 'Not Found');
}

/// [_databaseChanged], with the saved password turned down.
FakeReply _passwordRefused(String method, Uri url) =>
    url.path == '/web/session/authenticate'
        ? FakeReply.error('odoo.exceptions.AccessDenied', 'Access Denied')
        : _databaseChanged(method, url);

/// Counts the routes pushed on the app's navigator.
class _Pushes extends NavigatorObserver {
  int count = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
}

/// Signed in as admin on database A of [_url], with a second saved account
/// on another server.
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
    'loggedInAccounts': jsonEncode([
      {'userId': 2, 'uri': _url, 'dbName': 'A', 'userLogin': 'admin'},
      {'userId': 5, 'uri': _otherUrl, 'dbName': 'X', 'userLogin': 'other'},
    ]),
  });
  FlutterSecureStorage.setMockInitialValues({});
  SessionStore.resetCache();
  PasswordStore.resetCache();
  await SessionStore.write('dead');
  await PasswordStore.write('pw');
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

/// Renews the signed-in session and returns what it threw, if anything.
Future<Object?> Function() _renew() {
  Object? error;
  var done = false;
  SessionRenewal.renew(
    OdooClient(_url),
    database: 'A',
    login: 'admin',
    password: 'pw',
  ).then<void>((_) => done = true, onError: (Object e) => error = e);
  return () async => done ? null : error;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(MockFontLoader.setup);
  tearDown(FakeOdooServer.restore);

  testWidgets('a refused renewal signs out once, with the message', (
    tester,
  ) async {
    await _signedIn();
    FakeOdooServer(_passwordRefused).serve();
    final pushes = await _openApp(tester);

    // Several calls find the session dead at the same time.
    final calls = [_renew(), _renew(), _renew()];
    await _settle(tester);

    for (final call in calls) {
      expect(await call(), isA<SessionRejectedException>());
    }
    expect(pushes.count, 1);
    expect(find.text('POS'), findsNothing);
    expect(find.byType(ServerSetupScreen), findsOneWidget);
    expect(find.text(SessionRenewal.message), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(await SessionStore.read(), isNull);
    expect(prefs.getBool('isLoggedIn'), isFalse);
    expect(prefs.getStringList('signed_accounts'), ['other@X']);
    final saved = await StorageService().getAccounts();
    expect(saved.map((a) => a['uri']), [_otherUrl]);
    expect(await OdooServerDatabase.rememberedDatabase(_url), 'A');

    // The same address now settles on the database the server picks.
    expect(find.byType(LoginDropdownField), findsNothing);
    expect(
      tester.widget<LoginButton>(find.byType(LoginButton)).isEnabled,
      isTrue,
    );
  });

  testWidgets('a sign-in to a database that is gone keeps the account', (
    tester,
  ) async {
    await _signedIn();
    FakeOdooServer(_databaseChanged).serve();
    final pushes = await _openApp(tester);

    final call = _renew();
    await _settle(tester);

    expect(await call(), isA<OdooException>());
    expect(pushes.count, 0);
    expect(find.text('POS'), findsOneWidget);
    final saved = await StorageService().getAccounts();
    expect(saved.map((a) => a['uri']), containsAll([_url, _otherUrl]));
  });

  testWidgets('a dead stored session whose database is gone signs out', (
    tester,
  ) async {
    await _signedIn();
    FakeOdooServer(_databaseChanged).serve();
    await _openApp(tester);

    Object? error;
    AuthService()
        .getAuthenticatedClient(
          url: _url,
          database: 'A',
          username: 'admin',
          password: 'pw',
          sessionId: 'dead',
          userId: 2,
        )
        .then<void>((_) {}, onError: (Object e) => error = e);
    // The stored session is tried three times, 600 ms apart.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 700));
    }
    await _settle(tester);

    expect(error, isA<SessionRejectedException>());
    expect(find.text(SessionRenewal.message), findsOneWidget);
    expect(await SessionStore.read(), isNull);
  });

  testWidgets('an account that needs its second factor signs out too', (
    tester,
  ) async {
    await _signedIn();
    FakeOdooServer((method, url) {
      if (url.path == '/web/session/authenticate') {
        // Odoo's answer to a password-only sign-in of a 2FA account.
        return FakeReply.result({'uid': null});
      }
      return _databaseChanged(method, url);
    }).serve();
    final pushes = await _openApp(tester);

    final call = _renew();
    await _settle(tester);

    expect(await call(), isA<SessionRejectedException>());
    expect(pushes.count, 1);
    expect(find.text(SessionRenewal.message), findsOneWidget);
  });

  testWidgets('a server that cannot be reached keeps the session', (
    tester,
  ) async {
    await _signedIn();
    FakeOdooServer(
      (method, url) => throw const SocketException('Network is unreachable'),
    ).serve();
    final pushes = await _openApp(tester);

    final call = _renew();
    await _settle(tester);

    final error = await call();
    expect(error, isNotNull);
    expect(error, isNot(isA<SessionRejectedException>()));
    expect(pushes.count, 0);
    expect(find.text('POS'), findsOneWidget);
    expect(await SessionStore.read(), 'dead');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('signed_accounts'), ['admin@A', 'other@X']);
  });

  testWidgets('a proxy error page keeps the session', (tester) async {
    await _signedIn();
    FakeOdooServer(
      (method, url) => const FakeReply(502, '<html>Bad Gateway</html>'),
    ).serve();
    final pushes = await _openApp(tester);

    final call = _renew();
    await _settle(tester);

    expect(await call(), isA<FormatException>());
    expect(pushes.count, 0);
    expect(await SessionStore.read(), 'dead');
  });

  testWidgets('a renewed session records its database', (tester) async {
    await _signedIn();
    FakeOdooServer((method, url) {
      if (url.path != '/web/session/authenticate') {
        return const FakeReply(404, 'Not Found');
      }
      return FakeReply.result({
        'uid': 2,
        'partner_id': 3,
        'username': 'admin',
        'name': 'Admin',
        'is_system': true,
        'db': 'B',
        'user_context': {'lang': 'en_US', 'tz': 'UTC'},
        'server_version_info': [18, 0],
      });
    }).serve();
    await _openApp(tester);

    Object? session;
    SessionRenewal.renew(
      OdooClient(_url),
      database: 'B',
      login: 'admin',
      password: 'pw',
    ).then<void>((s) => session = s);
    await _settle(tester);

    expect(session, isA<OdooSession>());
    expect(await OdooServerDatabase.rememberedDatabase(_url), 'B');
    expect(find.text('POS'), findsOneWidget);
  });
}
