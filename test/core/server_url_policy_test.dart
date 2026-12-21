import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/core/utils/server_url_policy.dart';

void main() {
  group('ServerUrlPolicy.violation', () {
    test('HTTPS is always allowed', () {
      expect(ServerUrlPolicy.violation('https://odoo.example.com'), isNull);
      expect(ServerUrlPolicy.violation('https://8.8.8.8'), isNull);
      expect(ServerUrlPolicy.violation('HTTPS://Odoo.Example.com'), isNull);
    });

    test('HTTP to public hosts is rejected', () {
      for (final url in [
        'http://odoo.example.com',
        'http://demo.odoo.com:8069',
        'http://8.8.8.8',
        'http://172.32.0.1', // just outside 172.16.0.0/12
        'http://172.15.0.1',
        'http://192.169.1.1',
        'http://11.0.0.1',
        'http://[2001:db8::1]:8069',
        'HTTP://Odoo.Example.com',
      ]) {
        expect(ServerUrlPolicy.violation(url), isNotNull, reason: url);
      }
    });

    test('HTTP to private-network hosts is allowed', () {
      for (final url in [
        'http://localhost:8069',
        'http://127.0.0.1:8069',
        'http://10.0.2.2:8069',
        'http://10.20.30.40',
        'http://172.16.0.5',
        'http://172.31.255.254',
        'http://192.168.1.20:8069',
        'http://169.254.10.10',
        'http://100.100.1.1', // CGNAT / Tailscale
        'http://odoo-server:8069',
        'http://odoo.local',
        'http://[::1]:8069',
        'http://[fd12:3456::1]:8069',
        'http://[fe80::1]',
      ]) {
        expect(ServerUrlPolicy.violation(url), isNull, reason: url);
      }
    });

    test('hostnames that merely look private are treated as public', () {
      expect(ServerUrlPolicy.violation('http://localhost.evil.com'), isNotNull);
      expect(
        ServerUrlPolicy.violation('http://192.168.1.1.evil.com'),
        isNotNull,
      );
      expect(ServerUrlPolicy.violation('http://evil.com/.local'), isNotNull);
    });
  });

  group('ServerUrlPolicy.isHttp', () {
    test('detects plain http only', () {
      expect(ServerUrlPolicy.isHttp('http://a.b'), isTrue);
      expect(ServerUrlPolicy.isHttp('  HTTP://a.b'), isTrue);
      expect(ServerUrlPolicy.isHttp('https://a.b'), isFalse);
      expect(ServerUrlPolicy.isHttp(''), isFalse);
    });
  });
}
