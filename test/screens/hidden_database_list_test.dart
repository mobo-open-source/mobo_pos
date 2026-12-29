import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/Loginpage/login.dart';
import 'package:mobo_pos/Loginpage/login_layout.dart';
import 'package:mobo_pos/Loginpage/server_setup_screen.dart';
import 'package:mobo_pos/Loginpage/switch_account_screen.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_odoo_server.dart';
import '../helpers/test_helpers.dart';

const _odooText = 'The database manager has been disabled by the administrator';
const _emptyList = '{"jsonrpc": "2.0", "id": 1, "result": []}';

/// A server whose `/web/database/list` answers [list], and whose
/// `/web/login` shows the sign-in form for the hosts [picks] names, else
/// redirects to the database selector. [beforeLogin] can hold that answer
/// back.
FakeOdooServer _server({
  required String list,
  bool Function(String host)? picks,
  Future<void>? Function(Uri url)? beforeLogin,
}) {
  return FakeOdooServer((method, url) async {
    if (url.path == '/web/database/list') return FakeReply(200, list);
    if (url.path == '/web/login') {
      await beforeLogin?.call(url);
      return (picks?.call(url.host) ?? false)
          ? const FakeReply(200, loginForm)
          : const FakeReply(303, '', {'location': '/web/database/selector'});
    }
    return const FakeReply(404, 'Not Found');
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'lastUrl': 'https://erp.example.com',
    });
    FlutterSecureStorage.setMockInitialValues({});
    MockFontLoader.setup();
  });

  tearDown(FakeOdooServer.restore);

  group('Server step on a server that hides its database list', () {
    /// Opens the server step, which looks up the last used address.
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: ServerSetupScreen()));
      await _settle(tester);
    }

    bool nextEnabled(WidgetTester tester) =>
        tester.widget<LoginButton>(find.byType(LoginButton)).isEnabled;

    /// Taps Next and returns the sign-in page it opens.
    Future<LoginPage> next(WidgetTester tester) async {
      await tester.tap(find.text('Next'));
      await _settle(tester);
      return tester.widget<LoginPage>(find.byType(LoginPage));
    }

    testWidgets('that picks its own database: no field, Next enabled', (
      tester,
    ) async {
      _server(list: accessDeniedList, picks: (_) => true).serve();

      await open(tester);

      expect(find.byType(LoginDropdownField), findsNothing);
      expect(find.text(_odooText), findsNothing);
      expect(nextEnabled(tester), isTrue);
      final login = await next(tester);
      expect(login.serverPicksDatabase, isTrue);
      expect(login.database, isEmpty);
    });

    testWidgets('with a database signed into before: that one is used', (
      tester,
    ) async {
      _server(list: accessDeniedList).serve();
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );

      await open(tester);

      expect(find.byType(LoginDropdownField), findsNothing);
      expect(find.text(_odooText), findsNothing);
      expect(nextEnabled(tester), isTrue);
      final login = await next(tester);
      expect(login.serverPicksDatabase, isFalse);
      expect(login.database, 'main');
    });

    testWidgets('a server that picks wins over a remembered database', (
      tester,
    ) async {
      _server(list: accessDeniedList, picks: (_) => true).serve();
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );

      await open(tester);

      final login = await next(tester);
      expect(login.serverPicksDatabase, isTrue);
      expect(login.database, isEmpty);
    });

    testWidgets("with nothing to fall back on: Odoo's words, Next disabled", (
      tester,
    ) async {
      _server(list: accessDeniedList).serve();

      await open(tester);

      expect(find.text(_odooText), findsOneWidget);
      expect(find.byType(LoginDropdownField), findsNothing);
      // The server address is the only text field: no typed-in database.
      expect(find.byType(TextFormField), findsOneWidget);
      expect(nextEnabled(tester), isFalse);
    });

    testWidgets('a reply that is not JSON counts as hidden too', (
      tester,
    ) async {
      _server(list: '<html>blocked</html>', picks: (_) => true).serve();

      await open(tester);

      expect(find.text(_odooText), findsNothing);
      final login = await next(tester);
      expect(login.serverPicksDatabase, isTrue);
    });

    testWidgets('an empty list keeps its own message', (tester) async {
      _server(list: _emptyList).serve();

      await open(tester);

      expect(find.text('No databases found on this server.'), findsOneWidget);
      expect(find.text(_odooText), findsNothing);
      expect(find.byType(LoginDropdownField), findsNothing);
    });

    testWidgets('a listing server shows its database field', (tester) async {
      _server(
        list: '{"jsonrpc": "2.0", "id": 1, "result": ["a", "b"]}',
        picks: (_) => true,
      ).serve();

      await open(tester);

      expect(find.byType(LoginDropdownField), findsOneWidget);
      expect(find.text(_odooText), findsNothing);
    });

    testWidgets('an older lookup never overwrites a newer one', (tester) async {
      SharedPreferences.setMockInitialValues({
        'lastUrl': 'https://a.example.com',
      });
      await OdooServerDatabase.rememberDatabase('https://a.example.com', 'old');
      final release = Completer<void>();
      _server(
        list: accessDeniedList,
        picks: (host) => host == 'b.example.com',
        beforeLogin:
            (url) => url.host == 'a.example.com' ? release.future : null,
      ).serve();

      await open(tester);
      // a.example.com's lookup still waits on its login page when the
      // address changes.
      await tester.enterText(find.byType(TextFormField), 'b.example.com');
      await tester.pump(const Duration(milliseconds: 1300));
      await _settle(tester);
      release.complete();
      await _settle(tester);

      expect(nextEnabled(tester), isTrue);
      final login = await next(tester);
      expect(login.serverPicksDatabase, isTrue);
      expect(login.database, isEmpty);
    });

    testWidgets('the message it was opened with stays up while settling', (
      tester,
    ) async {
      _server(list: accessDeniedList, picks: (_) => true).serve();

      await tester.pumpWidget(
        const MaterialApp(
          home: ServerSetupScreen(initialMessage: 'Signed out'),
        ),
      );
      await _settle(tester);

      expect(find.text('Signed out'), findsOneWidget);
      expect(nextEnabled(tester), isTrue);
    });
  });

  group('Add Account on a server that hides its database list', () {
    Future<void> open(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'uri': 'https://erp.example.com',
      });
      await tester.pumpWidget(const MaterialApp(home: SwitchAccountScreen()));
      await _settle(tester);
    }

    VoidCallback? nextButton(WidgetTester tester) =>
        tester
            .widget<ElevatedButton>(
              find.ancestor(
                of: find.text('Next'),
                matching: find.byType(ElevatedButton),
              ),
            )
            .onPressed;

    testWidgets('that picks its own database: no field, Next enabled', (
      tester,
    ) async {
      _server(list: accessDeniedList, picks: (_) => true).serve();

      await open(tester);

      expect(find.byType(LoginDropdownField), findsNothing);
      expect(find.text(_odooText), findsNothing);
      expect(nextButton(tester), isNotNull);
    });

    testWidgets("with nothing to fall back on: Odoo's words, Next disabled", (
      tester,
    ) async {
      _server(list: accessDeniedList).serve();

      await open(tester);

      expect(find.text(_odooText), findsOneWidget);
      expect(find.byType(LoginDropdownField), findsNothing);
      expect(nextButton(tester), isNull);
    });

    testWidgets('an empty list says so', (tester) async {
      _server(list: _emptyList).serve();

      await open(tester);

      expect(find.text('No databases found on this server.'), findsOneWidget);
      expect(find.text(_odooText), findsNothing);
    });
  });
}
