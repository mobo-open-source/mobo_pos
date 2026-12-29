import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/core/motion_provider.dart';
import 'package:mobo_pos/providers/theme_provider.dart';
import 'package:mobo_pos/services/auth_service.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:mobo_pos/services/password_store.dart';
import 'package:mobo_pos/services/session_store.dart';
import 'package:mobo_pos/services/storage_service.dart';
import 'package:mobo_pos/widgets/logout_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_odoo_server.dart';
import '../helpers/test_helpers.dart';

const _url = 'https://erp.example.com';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    SessionStore.resetCache();
    PasswordStore.resetCache();
    MockFontLoader.setup();
    // No expiry date and no logout endpoint on this server.
    FakeOdooServer((method, url) => const FakeReply(404, 'Not Found')).serve();
  });

  tearDown(FakeOdooServer.restore);

  test('a sign-in records the database it went into', () async {
    try {
      await AuthService().saveAuthenticatedSession(
        url: _url,
        database: 'main',
        username: 'admin',
        password: 'pw',
        sessionId: 'fresh',
        userId: 2,
      );
    } catch (_) {
      // Isar can't open under flutter test; the record is written before the
      // account rows it would hold.
    }

    expect(await OdooServerDatabase.rememberedDatabase(_url), 'main');
  });

  testWidgets('logging out keeps the remembered database', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uri': _url,
      'dbName': 'main',
      'username': 'admin',
      'hasSeenGetStarted': true,
    });
    await SessionStore.write('live');
    await OdooServerDatabase.rememberDatabase(_url, 'main');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => MotionProvider()),
        ],
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed:
                        () => showDialog(
                          context: context,
                          builder:
                              (_) => LogoutDialog(
                                storageService: StorageService(),
                              ),
                        ),
                    child: const Text('open'),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Log Out'));
    // The dialog waits two seconds before it logs out.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('uri'), isNull);
    expect(prefs.getBool('hasSeenGetStarted'), isTrue);
    expect(await SessionStore.read(), isNull);
    expect(await OdooServerDatabase.rememberedDatabase(_url), 'main');
  });
}
