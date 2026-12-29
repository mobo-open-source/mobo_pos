import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/Loginpage/login.dart';
import 'package:mobo_pos/services/auth_service.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:mobo_pos/services/password_store.dart';
import 'package:mobo_pos/services/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_odoo_server.dart';
import '../helpers/test_helpers.dart';

/// A server with `list_db = False` that picks its own database is signed into
/// once, through its login form, and the app keeps that session: a second
/// sign-in by name would leave a second device in Odoo's Devices list.

const _url = 'https://erp.example.com';

/// Odoo's `get_session_info` for the session the login form signed in.
final _sessionInfo = FakeReply.result({
  'uid': 2,
  'partner_id': 3,
  'username': 'admin',
  'name': 'Admin',
  'is_system': true,
  'db': 'picked',
  'company_id': 1,
  'user_context': {'lang': 'en_US', 'tz': 'Europe/Brussels'},
  'server_version_info': [18, 0],
  'user_companies': {
    'current_company': 1,
    'allowed_companies': {
      '1': {'id': 1, 'name': 'My Company'},
    },
  },
});

/// The form re-rendered with Odoo's reason for refusing the sign-in.
const _refusedForm =
    '<form method="post"><p class="alert alert-danger">Too many login '
    'failures, please wait a little before trying again.</p></form>';

/// A server that picks its own database. Its login form signs in as
/// `form-session` (or answers [loginPost] when given), and the rest of
/// Odoo answers like an ordinary server.
FakeOdooServer _server({FakeReply? loginPost}) {
  return FakeOdooServer((method, url) {
    switch (url.path) {
      case '/web/login':
        if (method == 'GET') {
          return const FakeReply(200, loginForm, {
            'set-cookie': 'session_id=page-session; Path=/',
          });
        }
        return loginPost ??
            const FakeReply(303, '', {
              'location': '/odoo',
              'set-cookie': 'session_id=form-session; Path=/; HttpOnly',
            });
      case '/web/session/get_session_info':
        return _sessionInfo;
      case '/web/session/authenticate':
        return _sessionInfo;
      case '/web/session/destroy':
        return FakeReply.result(null);
    }
    return const FakeReply(404, 'Not Found');
  });
}

int _count(FakeOdooServer server, String method, String path) =>
    server.requests
        .where((r) => r.method == method && r.url.path == path)
        .length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    SessionStore.resetCache();
    PasswordStore.resetCache();
    MockFontLoader.setup();
  });

  tearDown(FakeOdooServer.restore);

  test(
    'signs in once, through the login form, and keeps that session',
    () async {
      final server = _server()..serve();

      final session = await AuthService().signInOnServerDatabase(
        url: _url,
        login: 'admin',
        password: 'pw',
      );

      expect(session.id, 'form-session');
      expect(session.dbName, 'picked');
      expect(session.userId, 2);
      expect(session.partnerId, 3);
      expect(session.userLogin, 'admin');
      expect(session.userName, 'Admin');
      expect(session.userTz, 'Europe/Brussels');
      expect(session.isSystem, isTrue);
      expect(session.companyId, 1);
      expect(_count(server, 'POST', '/web/login'), 1);
      expect(server.paths, isNot(contains('/web/session/authenticate')));
      expect(server.paths, isNot(contains('/web/session/destroy')));
      final infoReads = server.requests.where(
        (r) => r.url.path == '/web/session/get_session_info',
      );
      expect(infoReads.map((r) => r.sessionId).toSet(), {'form-session'});
    },
  );

  test('the saved sign-in is the login-form session on its database', () async {
    final server = _server()..serve();

    final session = await AuthService().signInOnServerDatabase(
      url: _url,
      login: 'admin',
      password: 'pw',
    );
    try {
      await AuthService().saveAuthenticatedSession(
        url: _url,
        database: session.dbName,
        username: 'admin',
        password: 'pw',
        sessionId: session.id,
        userId: session.userId,
      );
    } catch (_) {
      // Isar can't open under flutter test; the session and the record are
      // written before the account rows it would hold.
    }

    expect(await SessionStore.read(), 'form-session');
    expect(await OdooServerDatabase.rememberedDatabase(_url), 'picked');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('dbName'), 'picked');
    expect(_count(server, 'POST', '/web/login'), 1);
    expect(server.paths, isNot(contains('/web/session/authenticate')));
    expect(server.paths, isNot(contains('/web/session/destroy')));
  });

  test('an account with two-factor authentication still asks for it', () async {
    _server(
      loginPost: const FakeReply(303, '', {
        'location': '/web/login/totp',
        'set-cookie': 'session_id=half-session; Path=/',
      }),
    ).serve();

    await expectLater(
      AuthService().signInOnServerDatabase(
        url: _url,
        login: 'admin',
        password: 'pw',
      ),
      throwsA(isA<ServerDatabaseTwoFactorRequired>()),
    );
  });

  testWidgets("the sign-in page shows Odoo's reason for a refusal", (
    tester,
  ) async {
    final server = _server(loginPost: const FakeReply(200, _refusedForm))
      ..serve();

    await tester.pumpWidget(
      const MaterialApp(
        home: LoginPage(serverUrl: _url, serverPicksDatabase: true),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).at(0), 'admin');
    await tester.enterText(find.byType(TextFormField).at(1), 'wrong');
    await tester.pump();
    await tester.tap(find.text('Sign In').last);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.text(
        'Too many login failures, please wait a little before trying again.',
      ),
      findsOneWidget,
    );
    expect(server.paths, isNot(contains('/web/session/authenticate')));
  });
}
