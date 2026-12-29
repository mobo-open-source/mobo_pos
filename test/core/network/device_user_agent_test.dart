import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/core/network/device_user_agent.dart';
import 'package:mobo_pos/core/network/odoo_http_client.dart';
import 'package:mobo_pos/services/session_renewal.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

void main() {
  group('DeviceUserAgent.build', () {
    test('the moto g45 5G reads as the app, then the phone', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '15',
        model: 'Motorola moto g45 5G',
        appVersion: '1.0.0',
      );
      expect(
        ua,
        'MoboPOS/1.0.0 (Linux; Android 15; Motorola moto g45 5G) '
        'Mozilla/5.0',
      );
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test(
      'Android: app name, then the device; Odoo reads "Android Mozilla"',
      () {
        final ua = DeviceUserAgent.build(
          platform: DevicePlatform.android,
          osVersion: '14',
          model: 'Google Pixel 7',
          appVersion: '2.0.1',
        );
        expect(
          ua,
          'MoboPOS/2.0.1 (Linux; Android 14; Google Pixel 7) Mozilla/5.0',
        );
        expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
      },
    );

    test('iPhone: Odoo reads "Iphone Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.iphone,
        osVersion: '17.5',
        model: 'iPhone 15 Pro',
        appVersion: '2.0.1',
      );
      expect(ua, contains('iPhone 15 Pro'));
      expect(DeviceUserAgent.odooReads(ua), ('iphone', 'mozilla'));
    });

    test('iPad: Odoo reads "Ipad Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.ipad,
        osVersion: '17.5',
        model: 'iPad Air',
      );
      expect(ua, contains('iPad Air'));
      expect(DeviceUserAgent.odooReads(ua), ('ipad', 'mozilla'));
    });

    test('a model Odoo would read as a browser is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '14',
        model: 'Motorola Edge 40',
        appVersion: '2.0.1',
      );
      expect(ua, isNot(contains('Edge')));
      expect(ua, contains('Android 14'));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('a model Odoo would read as another platform is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Studios Phone',
      );
      expect(ua, isNot(contains('Studios')));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('characters that could break the header are removed', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Pixel (7);\r\nX-Evil: 1',
      );
      expect(ua, isNot(contains('\n')));
      expect(ua, isNot(contains(':')));
      expect('('.allMatches(ua).length, 1);
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });
  });

  group('DeviceUserAgent.odooReads matches Odoo on real browsers', () {
    test('Chrome on Linux', () {
      expect(
        DeviceUserAgent.odooReads(
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
        ),
        ('linux', 'chrome'),
      );
    });

    test("Dart's default client is unknown to Odoo", () {
      expect(DeviceUserAgent.odooReads('Dart/3.11 (dart:io)'), (null, null));
    });
  });

  group('every Odoo request carries the device user agent', () {
    late HttpServer server;
    late List<String?> seen;

    setUp(() async {
      seen = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        seen.add(request.headers.value(HttpHeaders.userAgentHeader));
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            request.uri.path == '/web/session/get_session_info'
                ? '{"jsonrpc": "2.0", "id": 1, "result": {"uid": 2}}'
                : '{"jsonrpc": "2.0", "id": 1, "result": []}',
          )
          ..close();
      });
    });

    tearDown(() => server.close(force: true));

    test('an OdooClient built with OdooHttpClient', () async {
      final odoo = OdooClient(
        'http://127.0.0.1:${server.port}',
        httpClient: OdooHttpClient(),
      );
      try {
        await odoo.callKw({
          'model': 'res.partner',
          'method': 'search',
          'args': [],
          'kwargs': {},
        });
      } finally {
        odoo.close();
      }
      expect(seen, [DeviceUserAgent.value]);
      expect(seen.single, startsWith('MoboPOS'));
    });

    test('the session check', () async {
      await SessionRenewal.isSessionLive(
        'http://127.0.0.1:${server.port}',
        'abc',
        0,
      );
      expect(seen, [DeviceUserAgent.value]);
    });

    test('a one-off client for the login-form helpers', () async {
      await OdooHttpClient.withClient(
        (client) =>
            client.get(Uri.parse('http://127.0.0.1:${server.port}/web/login')),
      );
      expect(seen, [DeviceUserAgent.value]);
    });

    test('an explicit User-Agent on a request is kept', () async {
      final client = OdooHttpClient();
      try {
        await client.get(
          Uri.parse('http://127.0.0.1:${server.port}/web/login'),
          headers: {'user-agent': 'Custom/1.0'},
        );
      } finally {
        client.close();
      }
      expect(seen, ['Custom/1.0']);
    });
  });
}
