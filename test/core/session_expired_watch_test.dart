import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/core/utils/session_expired_watch.dart';

void main() {
  test('the page script reports Odoo\'s session-expired error by name', () {
    expect(sessionExpiredWatchScript, contains("'$odooSessionExpiredError'"));
    expect(
      sessionExpiredWatchScript,
      contains("callHandler('$sessionExpiredHandlerName', name)"),
    );
  });

  test('the page script also reports Odoo\'s JSON 404 by name', () {
    expect(sessionExpiredWatchScript, contains("'$odooNotFoundError'"));
  });

  test('the page script watches both XMLHttpRequest and fetch answers', () {
    expect(
      sessionExpiredWatchScript,
      contains('XMLHttpRequest.prototype.send'),
    );
    expect(sessionExpiredWatchScript, contains('window.fetch ='));
  });
}
