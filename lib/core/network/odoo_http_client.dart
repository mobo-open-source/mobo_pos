import 'package:http/http.dart' as http;

import 'device_user_agent.dart';

/// The [http.Client] for requests to the Odoo server: it sends
/// [DeviceUserAgent.value] as `User-Agent`, so Odoo's Devices list names this
/// phone instead of "Unknown Unknown" (Dart's default `Dart/3.x (dart:io)`).
///
/// Give one to every `OdooClient` (`httpClient: OdooHttpClient()`); without
/// it odoo_rpc uses a bare `http.Client()`. Like that default, each instance
/// owns its inner client, and [close] (which `OdooClient.close()` calls)
/// closes it.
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
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
