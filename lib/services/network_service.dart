import 'dart:convert';
import 'dart:io';
import '../core/utils/server_url_policy.dart';
import '../core/network/device_user_agent.dart';

/// Service for handling low-level network operations and database discovery.
class NetworkService {
  /// Fetches the list of available databases from the given Odoo server URL.
  ///
  /// Gives up after 15 seconds: an address with nothing behind it would
  /// otherwise keep the caller waiting for over a minute.
  Future<List<String>> fetchDatabaseList(String url) async {
    final httpClient = HttpClient();
    try {
      return await _fetchDatabaseList(
        httpClient,
        url,
      ).timeout(const Duration(seconds: 15));
    } finally {
      httpClient.close(force: true);
    }
  }

  Future<List<String>> _fetchDatabaseList(
    HttpClient httpClient,
    String url,
  ) async {
    try {
      String normalizedUrl = url.trim();
      if (!normalizedUrl.startsWith('http://') &&
          !normalizedUrl.startsWith('https://')) {
        normalizedUrl = 'https://$normalizedUrl';
      }
      if (normalizedUrl.endsWith('/')) {
        normalizedUrl = normalizedUrl.substring(0, normalizedUrl.length - 1);
      }
      if (ServerUrlPolicy.violation(normalizedUrl) != null) {
        throw const InsecureServerException();
      }

      final request =
          await httpClient.postUrl(Uri.parse('$normalizedUrl/web/database/list'));
      request.headers.set('Content-Type', 'application/json');
      request.headers.set(HttpHeaders.userAgentHeader, DeviceUserAgent.value);
      request.write(
          jsonEncode({'jsonrpc': '2.0', 'method': 'call', 'params': {}, 'id': 1}));

      final response = await request.close();
      final responseBody = await response.transform(utf8.decoder).join();
      final jsonResponse = jsonDecode(responseBody);
      if (jsonResponse is Map && jsonResponse.containsKey('error')) {
        final error = jsonResponse['error'];
        final message = (error is Map) ? (error['message'] ?? '').toString() : '';
        final data = (error is Map) ? error['data'] : null;
        final dataMessage =
            (data is Map) ? (data['message'] ?? '').toString() : '';
        // How list_db = False answers: odoo.exceptions.AccessDenied, with
        // its own message.
        final dataName = (data is Map) ? (data['name'] ?? '').toString() : '';

        if (message.contains('Access Denied') ||
            dataMessage.contains('Access Denied') ||
            dataName.endsWith('AccessDenied') ||
            message.contains('Forbidden')) {
          throw Exception('DATABASE_MANAGER_DISABLED');
        }
      }
      if (jsonResponse['result'] is List) {
        return (jsonResponse['result'] as List).map((db) => db.toString()).toList();
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }
}
