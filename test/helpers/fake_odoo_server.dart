import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Odoo's answer to `/web/database/list` with `list_db = False`.
const accessDeniedList =
    '{"jsonrpc": "2.0", "id": 1, "error": {"code": 200, '
    '"message": "Odoo Server Error", "data": '
    '{"name": "odoo.exceptions.AccessDenied", "message": '
    '"Database management functions blocked, admin disabled database '
    'listing."}}}';

/// Odoo's sign-in form, as `/web/login` renders it when the server can settle
/// on one database by itself.
const loginForm =
    '<form method="post"><input type="hidden" name="csrf_token" '
    'value="token"/></form>';

/// One answer of a [FakeOdooServer].
class FakeReply {
  const FakeReply(this.status, [this.body = '', this.headers = const {}]);

  /// A JSON-RPC result.
  FakeReply.result(Object? result)
    : this(200, jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result}));

  /// A JSON-RPC error, as Odoo raises [name] with [message].
  FakeReply.error(String name, String message, {int code = 200})
    : this(
        200,
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'error': {
            'code': code,
            'message': 'Odoo Server Error',
            'data': {'name': name, 'message': message},
          },
        }),
      );

  final int status;
  final String body;
  final Map<String, String> headers;
}

/// A request made to a [FakeOdooServer], with the headers the app set on it.
class FakeRequest {
  FakeRequest(this.method, this.url);

  final String method;
  final Uri url;

  /// Lower-cased header names to values.
  final Map<String, String> headers = {};

  /// The `session_id` cookie the request was sent with, if any.
  String? get sessionId => RegExp(
    r'session_id=([^;\s]+)',
  ).firstMatch(headers['cookie'] ?? '')?.group(1);
}

/// Answers one request; throwing stands for a server that can't be reached.
typedef FakeHandler = FutureOr<FakeReply> Function(String method, Uri url);

/// A fake Odoo server for every HTTP client the app opens while installed
/// with [serve]: `package:http`, odoo_rpc and plain [HttpClient] alike.
class FakeOdooServer extends HttpOverrides {
  FakeOdooServer(this.handler);

  final FakeHandler handler;

  /// The paths asked for, in order.
  final List<String> paths = [];

  /// The requests made, in order.
  final List<FakeRequest> requests = [];

  /// Installs this server until the test ends.
  void serve() {
    final previous = HttpOverrides.current;
    HttpOverrides.global = this;
    _restore = () => HttpOverrides.global = previous;
  }

  static void Function()? _restore;

  /// Puts back the overrides [serve] replaced.
  static void restore() {
    _restore?.call();
    _restore = null;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  Future<FakeReply> _answer(String method, Uri url) async {
    paths.add(url.path);
    return handler(method, url);
  }
}

class _Client implements HttpClient {
  _Client(this.server);

  final FakeOdooServer server;

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = FakeRequest(method, url);
    server.requests.add(request);
    return _Request(await server._answer(method, url), request.headers);
  }

  // The rest is property setters and close(), none of which matter here.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.reply, Map<String, String> headers)
    : headers = _Headers(headers);

  final FakeReply reply;

  @override
  final HttpHeaders headers;

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async => _Response(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  _Headers(this.values);

  final Map<String, String> values;

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  List<String>? operator [](String name) {
    final value = values[name.toLowerCase()];
    return value == null ? null : [value];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach((name, value) => action(name, [value]));
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = '$value';
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    set(name, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.reply) : headers = _Headers(reply.headers);

  final FakeReply reply;

  @override
  final HttpHeaders headers;

  @override
  int get statusCode => reply.status;

  @override
  String get reasonPhrase => '';

  @override
  int get contentLength => -1;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.value(utf8.encode(reply.body)).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
