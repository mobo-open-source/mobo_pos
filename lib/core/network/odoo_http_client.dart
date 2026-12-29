import 'package:http/http.dart' as http;

import 'device_user_agent.dart';

/// Keeps a request with the session cookie from being the one that makes Odoo
/// 19 and 20 replace the session id, which they do every three hours, deleting
/// the old id two minutes later. The POS web view shares the session and would
/// be left with the dead id. Goes with every request the app itself sends;
/// the web view follows the replacement on its own.
const Map<String, String> skipSessionRotationHeader = {
  'X-Odoo-Skip-Session-Rotation-Interval': '1',
};

/// The [http.Client] for requests to the Odoo server: it sends
/// [DeviceUserAgent.value] as `User-Agent`, so Odoo's Devices list names this
/// phone instead of "Unknown Unknown" (Dart's default `Dart/3.x (dart:io)`),
/// and [skipSessionRotationHeader].
///
/// Give one to every `OdooClient`
/// (`httpClient: OdooHttpClient(JsonCookiesClient())`); without it odoo_rpc
/// uses a bare `http.Client()`. Like that default, each instance owns its
/// inner client, and [close] (which `OdooClient.close()` calls) closes it.
class OdooHttpClient extends http.BaseClient {
  /// Creates a client that sends through [inner], a new `http.Client()` when
  /// omitted.
  OdooHttpClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  /// Runs [body] with a new client and closes it afterwards, for helpers that
  /// take a client and leave closing it to the caller (such as
  /// `OdooServerDatabase`).
  static Future<T> withClient<T>(
    Future<T> Function(OdooHttpClient client) body,
  ) async {
    final client = OdooHttpClient();
    try {
      return await body(client);
    } finally {
      client.close();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.putIfAbsent('User-Agent', () => DeviceUserAgent.value);
    request.headers.addAll(skipSessionRotationHeader);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// Drops the cookies of answers that are not Odoo's JSON, for the client
/// `odoo_rpc` sends its calls through.
///
/// `odoo_rpc` takes any `session_id` cookie for the user's new session. A
/// proxy's error page or a Wi-Fi login page can set one of its own, and the
/// app would then lose the real one.
class JsonCookiesClient extends http.BaseClient {
  JsonCookiesClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    final headers = response.headers;
    if (headers.containsKey('set-cookie') &&
        !(headers['content-type'] ?? '').contains('json')) {
      headers.remove('set-cookie');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
