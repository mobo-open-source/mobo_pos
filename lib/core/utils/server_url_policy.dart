import 'dart:io';

/// Decides which Odoo server addresses the app may talk to over plain HTTP.
///
/// Credentials are sent to the server on login, so HTTP is only allowed for
/// servers on the user's own network (where on-premise Odoo installs live):
/// loopback, private/link-local IP ranges, `.local` names and single-label
/// hostnames. Anything on the public internet must use HTTPS.
///
/// This mirrors the iOS App Transport Security setting
/// (`NSAllowsLocalNetworking`). Android's network security config cannot match
/// IP ranges, so there the app enforces the rule itself, through this class.
class ServerUrlPolicy {
  ServerUrlPolicy._();

  static const String publicHttpMessage =
      'Plain HTTP is only allowed for servers on your own network. '
      'Please use HTTPS to connect to this server.';

  static const String httpWarning =
      'This connection is not encrypted (HTTP). Your login details can be '
      'seen by others on the network. Use HTTPS when possible.';

  /// True when [url] uses plain HTTP.
  static bool isHttp(String url) =>
      url.trim().toLowerCase().startsWith('http://');

  /// Returns an error message when [url] must not be used, or null when it is
  /// allowed (any HTTPS URL, or HTTP to a private-network host).
  static String? violation(String url) {
    if (!isHttp(url)) return null;
    final host = Uri.tryParse(url.trim())?.host ?? '';
    return isPrivateHost(host) ? null : publicHttpMessage;
  }

  /// Whether [host] is on the user's own network rather than the internet.
  static bool isPrivateHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) {
      h = h.substring(1, h.length - 1);
    }
    if (h.isEmpty) return false;
    if (h == 'localhost' || h.endsWith('.local')) return true;

    final ip = InternetAddress.tryParse(h);
    if (ip != null) return _isPrivateAddress(ip);

    // A single-label name (e.g. "odoo-server") only resolves on a local
    // network; a public hostname always has a dot.
    return !h.contains('.');
  }

  static bool _isPrivateAddress(InternetAddress ip) {
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127); // CGNAT / Tailscale
    }
    // IPv6 unique-local addresses, fc00::/7.
    return (b[0] & 0xfe) == 0xfc;
  }
}

/// Thrown instead of sending credentials over HTTP to a public host.
class InsecureServerException implements Exception {
  const InsecureServerException();

  @override
  String toString() => ServerUrlPolicy.publicHttpMessage;
}
