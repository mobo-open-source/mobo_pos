/// Lets the web view tell the app when Odoo answers one of its calls the way
/// it does for a session it no longer has.
///
/// Two answers count:
/// - "session expired" (Devices → Log out, "Log out from all devices");
/// - "404 Not Found", which Odoo gives once a changed `db_name` has moved the
///   server to another database, so the session belongs to none.
///
/// Odoo itself only shows its own dialog for these, so without this the app
/// would not notice. The script watches the page's JSON-RPC answers
/// (`XMLHttpRequest`, as Odoo's `rpc` uses, and `fetch`) and calls
/// [sessionExpiredHandlerName] with the error's name, once per name and page
/// load.
library;

/// The JavaScript handler [sessionExpiredWatchScript] calls.
const String sessionExpiredHandlerName = 'moboSessionExpired';

/// Odoo's error name for a session it no longer knows.
const String odooSessionExpiredError =
    'odoo.http.session.SessionExpiredException';

/// Odoo's error name for "404 Not Found"; a live session can get one too, so
/// the server is asked before signing out.
const String odooNotFoundError = 'werkzeug.exceptions.NotFound';

/// Injected at document start, in the main frame only.
const String sessionExpiredWatchScript = r'''
(function () {
  if (window.__moboSessionWatch) return;
  window.__moboSessionWatch = true;
  var NAMES = [
    'odoo.http.session.SessionExpiredException',
    'werkzeug.exceptions.NotFound'
  ];
  var reported = {};
  function check(text) {
    if (typeof text !== 'string') return;
    var name = null;
    for (var i = 0; i < NAMES.length; i++) {
      if (!reported[NAMES[i]] && text.indexOf(NAMES[i]) !== -1) {
        name = NAMES[i];
      }
    }
    if (!name) return;
    try {
      var body = JSON.parse(text);
      var data = body && body.error && body.error.data;
      if (!data || data.name !== name) return;
    } catch (e) {
      return;
    }
    reported[name] = true;
    var bridge = window.flutter_inappwebview;
    if (bridge && bridge.callHandler) {
      bridge.callHandler('moboSessionExpired', name);
    }
  }
  var send = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function () {
    this.addEventListener('load', function () {
      try {
        if (this.responseType === '' || this.responseType === 'text') {
          check(this.responseText);
        }
      } catch (e) {}
    });
    return send.apply(this, arguments);
  };
  if (window.fetch) {
    var fetchOriginal = window.fetch;
    window.fetch = function () {
      return fetchOriginal.apply(this, arguments).then(function (response) {
        try {
          var type = response.headers.get('content-type') || '';
          if (type.indexOf('json') !== -1) {
            response.clone().text().then(check, function () {});
          }
        } catch (e) {}
        return response;
      });
    };
  }
})();
''';
