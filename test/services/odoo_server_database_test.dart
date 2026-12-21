import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/services/odoo_server_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('OdooServerDatabase remembered database', () {
    test('is null for a server never signed into', () async {
      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        isNull,
      );
    });

    test('is the database last signed into on that server', () async {
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'first',
      );
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'second',
      );

      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        'second',
      );
    });

    test('finds the server however its address is typed', () async {
      await OdooServerDatabase.rememberDatabase(
        'https://ERP.example.com/odoo/',
        'main',
      );

      for (final url in [
        'erp.example.com',
        'http://erp.example.com',
        'https://erp.example.com/',
        'https://erp.example.com/odoo',
      ]) {
        expect(
          await OdooServerDatabase.rememberedDatabase(url),
          'main',
          reason: url,
        );
      }
    });

    test('keeps servers apart, ports included', () async {
      await OdooServerDatabase.rememberDatabase('http://10.0.0.5:8069', 'a');
      await OdooServerDatabase.rememberDatabase('http://10.0.0.5:8070', 'b');

      expect(await OdooServerDatabase.rememberedDatabase('10.0.0.5:8069'), 'a');
      expect(await OdooServerDatabase.rememberedDatabase('10.0.0.5:8070'), 'b');
      expect(await OdooServerDatabase.rememberedDatabase('10.0.0.5'), isNull);
    });

    test('records nothing for an empty address or database', () async {
      await OdooServerDatabase.rememberDatabase('', 'main');
      await OdooServerDatabase.rememberDatabase('https://erp.example.com', ' ');

      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        isNull,
      );
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });

    test('keeps the 20 servers signed into most recently', () async {
      for (var i = 0; i < 20; i++) {
        await OdooServerDatabase.rememberDatabase('https://s$i.example', 'd$i');
      }
      // Signing in again makes s0 the most recent, so s1 is the oldest now.
      await OdooServerDatabase.rememberDatabase('https://s0.example', 'd0');
      await OdooServerDatabase.rememberDatabase('https://new.example', 'new');

      expect(await OdooServerDatabase.rememberedDatabase('s0.example'), 'd0');
      expect(await OdooServerDatabase.rememberedDatabase('s1.example'), isNull);
      expect(await OdooServerDatabase.rememberedDatabase('s2.example'), 'd2');
      expect(await OdooServerDatabase.rememberedDatabase('new.example'), 'new');
    });

    test('reads an unreadable record as empty and replaces it', () async {
      SharedPreferences.setMockInitialValues({
        'odoo_server_database_remembered': 'not json',
      });

      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        isNull,
      );

      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );
      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        'main',
      );
    });

    test('survives a wipe of the preferences on logout', () async {
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('session', 'x');

      await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);

      expect(prefs.getString('session'), isNull);
      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        'main',
      );
    });

    test('ignores an entry that is not a name', () async {
      SharedPreferences.setMockInitialValues({
        'odoo_server_database_remembered': '{"erp.example.com": 5}',
      });

      expect(
        await OdooServerDatabase.rememberedDatabase('https://erp.example.com'),
        isNull,
      );
    });
  });
}
