import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/services/reset_password_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ResetPasswordService.isValidEmail', () {
    test('returns true for valid email addresses', () {
      expect(ResetPasswordService.isValidEmail('test@example.com'), true);
      expect(ResetPasswordService.isValidEmail('user.name@domain.co.uk'), true);
      expect(ResetPasswordService.isValidEmail('first+last@company.com'), true);
      expect(ResetPasswordService.isValidEmail('test@test.com'), true);
    });

    test('returns false for invalid email addresses', () {
      expect(ResetPasswordService.isValidEmail(''), false);
      expect(ResetPasswordService.isValidEmail('notanemail'), false);
      expect(ResetPasswordService.isValidEmail('@example.com'), false);
      expect(ResetPasswordService.isValidEmail('user@'), false);
      expect(ResetPasswordService.isValidEmail('user @example.com'), false);
      expect(ResetPasswordService.isValidEmail('user@.com'), false);
    });

    test('requires a domain with a top-level domain', () {
      expect(ResetPasswordService.isValidEmail('admin@localhost'), false);
      expect(ResetPasswordService.isValidEmail('a@b.c'), false);
      expect(ResetPasswordService.isValidEmail('a@b.co'), true);
    });

    test('rejects blank input', () {
      expect(ResetPasswordService.isValidEmail('   '), false);
    });
  });

  // sendResetPasswordEmail talks to a real Odoo server and has no HTTP client
  // injection point, so it is not unit tested here; tests that hit live
  // servers are slow and depend on the network.
}
