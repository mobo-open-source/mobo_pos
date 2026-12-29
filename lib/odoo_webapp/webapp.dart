import '../services/database_expiry.dart';
import 'pos_popup_screen.dart';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:isar_community/isar.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_pos/Isarmodel/user_profile.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../Isarmodel/Isar.dart';
import 'profile.dart';
import '../Loginpage/server_setup_screen.dart';
import '../core/two_factor_auth.dart';
import '../services/review_service.dart';
import '../services/session_renewal.dart';
import '../core/image_utils.dart';
import '../core/utils/odoo_url.dart';
import '../core/utils/session_expired_watch.dart';
import '../services/session_store.dart';
import '../services/password_store.dart';
import '../services/storage_service.dart';
import '../shared/widgets/dialogs/app_update_alert.dart';
import '../core/network/odoo_http_client.dart';
import '../core/network/device_user_agent.dart';

/// Odoo's own POS screen, shown in a web view.
class WebViewApp extends StatefulWidget {
  const WebViewApp({Key? key}) : super(key: key);

  @override
  State<WebViewApp> createState() => _WebViewAppState();
}

// Odoo's POS "Switch to Dark/Light Mode" (pos_enterprise navbar) only does
// `document.cookie = "pos_color_scheme=dark; path=/; max-age=..."` followed by
// `location.reload()`; the *server* then picks the dark or light asset bundle
// from that request cookie (point_of_sale/views/pos_assets_index.xml). Inside
// the WebView that JS-written cookie is not reliably committed to the native
// cookie jar before the immediate reload, so the reload goes out without it
// and the server renders the previous theme again. This hook mirrors the
// cookie into the native CookieManager (awaited on the Flutter side) and then
// reloads, so the next request is guaranteed to carry it.
const String _colorSchemeCookieHookJs = """
(function() {
  if (window.__moboColorSchemeHook) return;
  window.__moboColorSchemeHook = true;
  var desc = Object.getOwnPropertyDescriptor(Document.prototype, 'cookie');
  if (!desc || !desc.configurable) return;
  Object.defineProperty(document, 'cookie', {
    configurable: true,
    get: function() { return desc.get.call(document); },
    set: function(value) {
      desc.set.call(document, value);
      try {
        var m = /^\\s*pos_color_scheme=([^;]*)/.exec(String(value));
        if (m && window.flutter_inappwebview) {
          window.flutter_inappwebview.callHandler('moboColorScheme', m[1]);
        }
      } catch (e) {}
    }
  });
})();
""";

// Newer Odoo POS bundles use the ES2024 Set methods (difference/union/
// intersection/...) to diff IndexedDB tables for their offline order/product
// cache. Android's System WebView only gained these (via its underlying
// Chromium) in version 122 (early 2024) - on any device still on an older
// WebView, calling e.g. `set.difference(...)` throws
// "TypeError: ... .difference is not a function" deep inside that IndexedDB
// step, which Odoo's error service catches but cannot recover from, leaving
// the POS's own boot sequence stuck on its "Loading" screen forever (this
// WebView's onLoadStop still fires fine, since the page itself did load -
// it's the app's internal data-loading step that never completes). Injected
// at document-start so it's defined before that code runs, and only adds
// methods that are actually missing so a WebView that already has them is
// untouched.
const String _setMethodsPolyfillJs = """
(function() {
  if (typeof Set === 'undefined' || typeof Set.prototype.difference === 'function') return;
  function toSet(other) { return other instanceof Set ? other : new Set(other); }
  Set.prototype.union = function(other) {
    var result = new Set(this);
    toSet(other).forEach(function(v) { result.add(v); });
    return result;
  };
  Set.prototype.intersection = function(other) {
    var o = toSet(other), result = new Set();
    this.forEach(function(v) { if (o.has(v)) result.add(v); });
    return result;
  };
  Set.prototype.difference = function(other) {
    var result = new Set(this);
    toSet(other).forEach(function(v) { result.delete(v); });
    return result;
  };
  Set.prototype.symmetricDifference = function(other) {
    var result = new Set(this);
    toSet(other).forEach(function(v) {
      if (result.has(v)) result.delete(v); else result.add(v);
    });
    return result;
  };
  Set.prototype.isSubsetOf = function(other) {
    var o = toSet(other), ok = true;
    this.forEach(function(v) { if (!o.has(v)) ok = false; });
    return ok;
  };
  Set.prototype.isSupersetOf = function(other) {
    var self = this, ok = true;
    toSet(other).forEach(function(v) { if (!self.has(v)) ok = false; });
    return ok;
  };
  Set.prototype.isDisjointFrom = function(other) {
    var o = toSet(other), ok = true;
    this.forEach(function(v) { if (o.has(v)) ok = false; });
    return ok;
  };
})();
""";

class _WebViewAppState extends State<WebViewApp> {
  final GlobalKey webViewKey = GlobalKey();
  late String sessionID = '';
  late var currentUrl;
  String Domain = '';
  late CookieManager cookieManager;
  late String posUrl;
  String? downloadid;
  String? model;
  var serverUrl;
  String? filename;
  String? profilePictureBase64;
  Uint8List? profilePictureBytes;
  InAppWebViewController? webViewController;
  bool isInitialLoad = true;
  bool _retriedFirstLoad = false;
  bool isLoading = true;
  bool showBarcodeScanner = false;
  bool _isLoggingOut = false;
  double loadingProgress = 0.0;
  String? dbName;
  bool _isLoadingProfilePicture = false;
  bool _renewingSession = false;
  DateTime? _lastRenewal;
  // Safety net for the loading overlay: onLoadStart/onLoadStop are expected
  // to pair up, but a WebView navigation event that starts a load without a
  // matching "finished" callback (e.g. a client-side redirect the WebView
  // coalesces oddly) would otherwise leave isLoading stuck true forever,
  // hiding an already-working POS page behind the spinner indefinitely.
  Timer? _loadingSafetyTimer;

  void _armLoadingSafetyTimer() {
    _loadingSafetyTimer?.cancel();
    _loadingSafetyTimer = Timer(const Duration(seconds: 15), () {
      if (mounted && isLoading) {
        setState(() => isLoading = false);
      }
    });
  }

  void _disarmLoadingSafetyTimer() {
    _loadingSafetyTimer?.cancel();
    _loadingSafetyTimer = null;
  }

  Future<void> fetchProfilePicture() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var serverUrl = prefs.getString("uri");
      var sessionId = (await SessionStore.read());
      var partnerId = prefs.getString("partnerId");
      var dbName = prefs.getString("dbName");
      var username = prefs.getString("username");

      if (serverUrl == null ||
          sessionId == null ||
          partnerId == null ||
          dbName == null ||
          username == null) {
        return;
      }

      final session = OdooSession(
        id: sessionId,
        userId: int.parse(prefs.getString("userId") ?? "0"),
        partnerId: int.parse(partnerId),
        userLogin: prefs.getString("userLogin") ?? "",
        userName: prefs.getString("userName") ?? "",
        userLang: prefs.getString("userLang") ?? "",
        userTz: prefs.getString("userTz") ?? "",
        isSystem: prefs.getBool("isSystem") ?? false,
        dbName: dbName,
        serverVersion: prefs.getString("serverVersion") ?? "",
        companyId: int.parse(prefs.getString("companyId") ?? "0"),
        allowedCompanies: [],
      );

      final response = await SessionRenewal.withSession(
        serverUrl,
        session,
        (client) => client.callKw({
          'model': 'res.partner',
          'method': 'read',
          'args': [
            [int.parse(partnerId)],
            ['image_1920'],
          ],
          'kwargs': {},
        }),
      );

      if (response.isNotEmpty) {
        final imageData = ImageUtils.base64Of(response[0]['image_1920']);
        if (imageData.isNotEmpty && mounted) {
          final bytes = base64Decode(imageData);
          if (ImageUtils.isValidImage(bytes)) {
            setState(() {
              profilePictureBase64 = imageData;
              profilePictureBytes = bytes;
            });
          } else {}
        }
      }
    } catch (e) {
      if (mounted) {}
    }
  }

  Future<void> _loadProfilePicture() async {
    // Prevent multiple simultaneous loads
    if (_isLoadingProfilePicture || !mounted) return;
    _isLoadingProfilePicture = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final serverUrl = prefs.getString("uri");
      final dbName = prefs.getString("dbName");
      final username = prefs.getString("username");

      if (serverUrl == null || dbName == null || username == null || !mounted) {
        _isLoadingProfilePicture = false;
        return;
      }

      final sessionId = (await SessionStore.read());
      final userIdInt = int.tryParse(prefs.getString('userId') ?? '0');
      final partnerIdInt = int.tryParse(prefs.getString('partnerId') ?? '0');
      final companyIdStored = int.tryParse(prefs.getString('companyId') ?? '0');

      if (sessionId == null || userIdInt == null || companyIdStored == null)
        return;

      final session = OdooSession(
        id: sessionId,
        userId: userIdInt,
        partnerId: partnerIdInt ?? 0,
        userLogin: prefs.getString('userLogin') ?? username,
        userName: prefs.getString('userName') ?? '',
        userLang: prefs.getString('userLang') ?? 'en_US',
        userTz: prefs.getString('userTz') ?? 'UTC',
        isSystem: prefs.getBool('isSystem') ?? false,
        dbName: dbName,
        serverVersion: prefs.getString('serverVersion') ?? '',
        companyId: companyIdStored,
        allowedCompanies: [],
      );

      // Reuse the already-active session instead of re-authenticating with
      // the stored password: a password-only authenticate() call can never
      // succeed for a 2FA-enabled account, which silently aborted this whole
      // fetch (the surrounding catch swallows it) every time this ran -
      // i.e. on every fresh POS session, since profilePictureBytes lives on
      // this widget's state and doesn't carry over to the next one. The
      // webview is already using this exact session, so there's no need to
      // authenticate again at all.
      final client = OdooClient(
        serverUrl,
        sessionId: session,
        httpClient: OdooHttpClient(JsonCookiesClient()),
      );
      try {
        final response = await client.callKw({
          'model': 'res.users',
          'method': 'read',
          'args': [
            [userIdInt],
            ['image_1920'],
          ],
          'kwargs': {},
        });

        if (response.isNotEmpty) {
          final imageData = ImageUtils.base64Of(response[0]['image_1920']);
          if (imageData.isNotEmpty && mounted) {
            try {
              final bytes = base64Decode(imageData);
              if (ImageUtils.isValidImage(bytes)) {
                setState(() {
                  profilePictureBytes = bytes;
                });
              } else {
                setState(() {
                  profilePictureBytes = null;
                });
              }
            } catch (e) {
              setState(() {
                profilePictureBytes = null;
              });
            }
          }
        }
      } catch (e) {
        if (mounted) {}
      } finally {
        client.close();
      }
    } catch (e) {
      if (mounted) {}
    } finally {
      _isLoadingProfilePicture = false;
    }
  }

  void _updateProfilePicture(Uint8List newPictureBytes) {
    setState(() {
      profilePictureBytes = newPictureBytes;
    });
    _refreshWebProfile();
  }

  Future<void> _refreshWebProfile() async {
    if (webViewController != null && profilePictureBytes != null) {
      String jsCode = """
          var profileImg = document.querySelector('.o_user_menu .o_user_avatar, .o_main_navbar .oe_topbar_avatar');
          if (profileImg) {
            profileImg.src = 'data:${ImageUtils.isSvg(profilePictureBytes) ? 'image/svg+xml' : 'image/jpeg'};base64,${base64Encode(profilePictureBytes!)}';
            profileImg.onerror = function() {
              console.error('Failed to load profile image');
            };
          } else {
            console.warn('Profile image element not found');
          }
        """;
      await webViewController!.evaluateJavascript(source: jsCode);
    }
  }

  @override
  void initState() {
    super.initState();
    posUrl = '';
    getLink().then((_) {
      // Try to set cookie again after getLink completes
      if (webViewController != null) {
        setCookieHeader();
      }
    });
    // Load profile picture after a delay to not block initial load
    Future.delayed(Duration(seconds: 2), () {
      if (mounted) {
        _loadProfilePicture();
      }
    });

    // Check and show rating if criteria met
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ReviewService().checkAndShowRating(context);
    });
  }

  @override
  void dispose() {
    // Cancel any pending async operations
    _isLoadingProfilePicture = false;
    _disarmLoadingSafetyTimer();
    super.dispose();
  }

  // The POS navbar's "Install App" item just calls window.open() to a PWA
  // install-helper URL (point_of_sale/navbar.xml) - inside this embedded
  // WebView that either does nothing or, per Android's popup-window
  // handling, leaves a "pending popup" that blocks any later window.open
  // call. It isn't useful here (the app is already installed), so hide it
  // instead of trying to make window.open work inside a WebView. Odoo's
  // dropdown menu content is only mounted into the DOM when opened, so a
  // MutationObserver is needed rather than a single pass right after load.
  Future<void> _hideInstallAppMenuItem() async {
    if (webViewController == null) return;
    const jsCode = """
      (function() {
        if (window.__moboHideInstallAppObserver) return;
        function hide() {
          document.querySelectorAll('.dropdown-item, .o-dropdown-item, [role="menuitem"]').forEach(function(el) {
            if (el.textContent && /install\\s*app/i.test(el.textContent)) {
              el.style.display = 'none';
            }
          });
        }
        hide();
        window.__moboHideInstallAppObserver = new MutationObserver(hide);
        window.__moboHideInstallAppObserver.observe(document.body, { childList: true, subtree: true });
      })();
    """;
    try {
      await webViewController!.evaluateJavascript(source: jsCode);
    } catch (_) {}
  }

  Future<void> getLink() async {
    setState(() {
      isLoading = true;
    });
    final prefs = await SharedPreferences.getInstance();
    var serverUrl = prefs.getString("uri");
    var session_id = (await SessionStore.read());
    var pos_id = prefs.getInt("pos_id");
    var dbName = prefs.getString("dbName");

    if (serverUrl == null || session_id == null) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const ServerSetupScreen()),
        (Route<dynamic> route) => false,
      );
      return;
    }

    // Check if POS configuration is selected
    if (pos_id == null) {
      if (mounted) {
        Navigator.of(context).pushReplacementNamed('/backend');
      }
      return;
    }

    String completeUrl = '$serverUrl/web';
    String pos_url =
        '${serverUrl.replaceAll(RegExp(r'/+$'), '')}/pos/ui?config_id=$pos_id';
    Uri hostUrl = Uri.parse(serverUrl);
    String domain_host = hostUrl.host;

    setState(() {
      posUrl = pos_url;
      currentUrl = completeUrl;
      sessionID = session_id;
      Domain = domain_host;
      this.serverUrl = serverUrl;
      this.dbName = dbName;
    });
  }

  Future<bool> validateSession() async {
    try {
      final response = await http.get(
        Uri.parse('$serverUrl/web/session/check'),
        headers: {
          'Cookie': 'session_id=$sessionID',
          'Content-Type': 'application/json',
          'User-Agent': DeviceUserAgent.value,
          ...skipSessionRotationHeader,
        },
      );

      if (response.statusCode == 200) {
        return true;
      } else {
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  // Commits the POS theme cookie to the native cookie jar, drops the cached
  // pages (HTTP cache) and reloads so the server re-renders with the chosen
  // asset bundle. See [_colorSchemeCookieHookJs].
  Future<void> _applyColorSchemeCookie(String scheme) async {
    if (scheme != 'dark' && scheme != 'light') return;
    try {
      await CookieManager.instance().setCookie(
        url: WebUri(posUrl),
        name: 'pos_color_scheme',
        value: scheme,
        path: '/',
        expiresDate:
            DateTime.now()
                .add(const Duration(days: 365))
                .millisecondsSinceEpoch,
        isHttpOnly: false,
      );
      await InAppWebViewController.clearAllCache();
      await webViewController?.reload();
    } catch (_) {}
  }

  Future<void> clearCookies() async {
    try {
      await cookieManager.deleteAllCookies();
    } catch (e) {}
  }

  Future<void> setCookieHeader() async {
    try {
      // Check if Domain is initialized
      if (Domain.isEmpty) {
        return;
      }

      cookieManager = CookieManager.instance();
      // The web view's own id is newer when Odoo rotated it there after it was
      // last stored: the old one must not replace it.
      final prefs = await SharedPreferences.getInstance();
      sessionID = await SessionRenewal.followWebViewSession(
        serverUrl,
        sessionID,
        int.tryParse(prefs.getString('userId') ?? '') ?? 0,
      );
      final expiresDate =
          DateTime.now().add(Duration(days: 3)).millisecondsSinceEpoch;

      // After switching/adding an account, the WebView cookie jar still
      // holds the previous account's cookies. On iOS a session_id with
      // different attributes (host-only vs domain, HttpOnly set by Odoo) is
      // kept alongside the new one instead of being replaced, and stale
      // Odoo cookies such as `cids` (the old user's company ids) make the
      // server reject the POS for the new user. Drop every cookie of the old
      // session first, keeping only the app's own theme cookie.
      try {
        final existing = await cookieManager.getCookies(url: WebUri(posUrl));
        final stale = existing.any(
          (c) => c.name == 'session_id' && c.value != sessionID,
        );
        if (stale) {
          for (final c in existing) {
            if (c.name == 'pos_color_scheme') continue;
            await cookieManager.deleteCookie(
              url: WebUri(posUrl),
              name: c.name,
              domain: c.domain,
              path: c.path ?? '/',
            );
          }
        }
      } catch (e) {
      }

      await cookieManager.setCookie(
        url: WebUri(posUrl),
        name: "session_id",
        value: sessionID,
        expiresDate: expiresDate,
        domain: Domain,
        isHttpOnly: false,
        path: '/',
      );

      if (isInitialLoad) {
        isInitialLoad = false;
        // Read the cookie back so it is committed before the first request.
        await cookieManager.getCookie(url: WebUri(posUrl), name: "session_id");
        await webViewController?.loadUrl(
          urlRequest: URLRequest(url: WebUri(posUrl)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cookie Error: $e\nThis may cause authentication issues.',
            ),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 5),
          ),
        );
      }

      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  Future<void> _switchAccount(Map<String, String> account) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => Container(
            color: Colors.black.withOpacity(0.5),
            child: Center(
              child: LoadingAnimationWidget.staggeredDotsWave(
                color: Color(0xFFC03355),
                size: 40,
              ),
            ),
          ),
    );

    try {
      await cookieManager.deleteAllCookies();
      await InAppWebViewController.clearAllCache();

      final client = OdooClient(
        account['serverAddress']!,
        httpClient: OdooHttpClient(JsonCookiesClient()),
      );
      final target = RefusedAccount(
        url: account['serverAddress']!,
        database: account['database']!,
        username: account['username']!,
      );
      final response =
          await SessionRenewal.savedSession(target) ??
          await SessionRenewal.renew(
            client,
            database: account['database']!,
            login: account['username']!,
            password: account['password']!,
            account: target,
          );
      if (await DatabaseExpiry.isExpired(
        serverUrl: account['serverAddress']!,
        sessionId: response.id,
      )) {
        await DatabaseExpiry.markExpired(
          account['serverAddress']!,
          account['database']!,
        );
        throw const DatabaseExpiredException();
      }
      final prefs = await SharedPreferences.getInstance();

      await SessionStore.write(response.id);
      await prefs.setString("username", account['username']!);
      await PasswordStore.write(account['password']!);
      await prefs.setString("uri", account['serverAddress']!);
      await prefs.setString("dbName", account['database']!);
      await prefs.setBool("logoutAction", true);
      await prefs.setString("userId", response.userId.toString());
      await prefs.setString("userLogin", response.userLogin);
      await prefs.setString("userName", response.userName);
      await prefs.setString("partnerId", response.partnerId.toString());
      await prefs.setString("userLang", response.userLang);
      await prefs.setString("userTz", response.userTz);
      await prefs.setBool("isSystem", response.isSystem);
      await prefs.setString("serverVersion", response.serverVersion);
      await prefs.setString("companyId", response.companyId.toString());
      await prefs.setString(
        "allowedCompanies",
        response.allowedCompanies.toString(),
      );

      if (mounted) {
        Navigator.pop(context);
        Navigator.pushNamedAndRemoveUntil(
          context,
          '/webapp',
          (route) => false,
          arguments: {
            'serverUrl': account['serverAddress'],
            'dbName': account['database'],
            'username': account['username'],
            'password': account['password'],
            'sessionId': response.id,
          },
        );
      }
    } catch (e) {
      // Signed out: the login screen says why.
      if (e is SessionRejectedException) return;
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is DatabaseExpiredException
                  ? DatabaseExpiredException.message
                  : 'Failed to switch account: $e',
            ),
          ),
        );
      }
    }
  }

  Future<List<Map<String, String>>> _getSignedAccountsWithCredentials() async {
    final isar = await IsarService.instance;
    final accounts = await isar.signedAccounts.where().findAll();
    final passwords = await PasswordStore.readIsarPasswords();
    final accountDetails =
        accounts
            .map(
              (account) => {
                'account': account.accountKey ?? '',
                'username': account.username ?? '',
                'password':
                    passwords[account.accountKey ??
                        '${account.username ?? ''}@${account.database ?? ''}'] ??
                    '',
                'serverAddress': account.serverAddress ?? '',
                'database': account.database ?? '',
                'userNameDisplay':
                    account.userNameDisplay ?? account.username ?? '',
                'profileImage': account.profileImage ?? '',
              },
            )
            .toList();

    return accountDetails;
  }

  /// The web view's session is gone: Odoo sent it to its login page or
  /// database selector (e.g. after the server's database changed), or the
  /// POS root no longer has a user.
  ///
  /// Asks the server whether the session is still alive: a live one (the
  /// web view only lost its cookie, or holds an id Odoo rotated away) is
  /// put back and the POS reloaded. When the server has ended it,
  /// [SessionRenewal] signs the account out to the login screen; the saved
  /// password is never used to sign in again. A server that can't be
  /// reached keeps the session. A live session that is lost again within a
  /// minute goes back to the shop list.
  Future<void> _handleDeadSession() async {
    // A two-factor sign-in for this server is completed in its own page.
    if (_renewingSession || TwoFactorAuth.activeServer == serverUrl) return;
    _renewingSession = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final sessionId = await SessionStore.read() ?? '';
      final last = _lastRenewal;
      // Putting the session back did not help a moment ago.
      final looping =
          last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 1);
      if (sessionId.isEmpty) {
        await SessionRenewal.signOut();
        return;
      }
      final live = await SessionRenewal.confirmSession(
        url: serverUrl,
        sessionId: sessionId,
        userId: int.tryParse(prefs.getString('userId') ?? '') ?? 0,
      );
      _lastRenewal = DateTime.now();
      sessionID = live;
      if (looping) {
        // The account is still signed in, only this page keeps losing it.
        await _leavePosForBackend();
        return;
      }
      isInitialLoad = true;
      await setCookieHeader();
    } on SessionRejectedException {
      // Signed out: the login screen says why.
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to reach the server. Please check your connection.',
            ),
          ),
        );
      }
    } finally {
      _renewingSession = false;
    }
  }

  /// Checks the session after Odoo answered a POS call with "404 Not Found",
  /// as it does once a changed `db_name` has moved the server to another
  /// database.
  ///
  /// When the server has ended the session, [SessionRenewal] signs the
  /// account out to the login screen. A live session (a real missing page)
  /// or a server that can't be reached is left to Odoo's own dialog.
  Future<void> _checkSessionAfterNotFound() async {
    if (_renewingSession || TwoFactorAuth.activeServer == serverUrl) return;
    final sessionId = await SessionStore.read() ?? '';
    if (sessionId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      sessionID = await SessionRenewal.confirmSession(
        url: serverUrl,
        sessionId: sessionId,
        userId: int.tryParse(prefs.getString('userId') ?? '') ?? 0,
      );
    } catch (_) {
      // Signed out (the login screen says why), or the server can't be
      // reached.
    }
  }

  Future<void> handleLogout() async {
    setState(() => _isLoggingOut = true);

    try {
      await webViewController?.stopLoading();
      final prefs = await SharedPreferences.getInstance();
      final serverUrl = prefs.getString("uri") ?? '';
      final database = prefs.getString("dbName") ?? '';
      final username = prefs.getString("username") ?? '';
      final accountKey = "$username@$database";

      List<String> signedAccounts =
          prefs.getStringList("signed_accounts") ?? [];
      signedAccounts.remove(accountKey);
      await prefs.setStringList("signed_accounts", signedAccounts);

      await prefs.remove("cred_${accountKey}_username");
      await prefs.remove("cred_${accountKey}_password");
      await prefs.remove("cred_${accountKey}_server");
      await prefs.remove("cred_${accountKey}_db");

      final isar = await IsarService.instance;
      await isar.writeTxn(() async {
        await isar.userProfiles
            .filter()
            .accountKeyEqualTo(accountKey)
            .deleteAll();
        await isar.signedAccounts
            .where()
            .accountIdentifierEqualTo(accountKey)
            .deleteAll();
      });

      final userId = int.tryParse(prefs.getString("userId") ?? '') ?? 0;
      await StorageService().removeAccount({
        'userId': userId,
        'uri': serverUrl,
        'dbName': database,
      });
      await PasswordStore.removeAccount(
        isarKey: accountKey,
        savedAccountKey: '$userId|$serverUrl|$database',
      );

      await clearCookies();
      await clearSharedPref();

      final remainingAccounts = await _getSignedAccountsWithCredentials();
      if (remainingAccounts.isNotEmpty && mounted) {
        final nextAccount = remainingAccounts.first;
        await _switchAccount(nextAccount);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        if (mounted) {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (context) => const ServerSetupScreen()),
            (Route<dynamic> route) => false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error during logout: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoggingOut = false);
      }
    }
  }

  Future<bool> isUserLoggedIn(OdooClient client) async {
    try {
      await client.checkSession();
      return true;
    } on OdooSessionExpiredException {
      return false;
    } catch (e) {
      return false;
    }
  }

  Future<void> convertBlobUrlToBase64(String blobUrl) async {
    String jsCode = """
          async function convertBlobToBase64(blobUrl) {
              try {
                  const response = await fetch(blobUrl);
                  const blob = await response.blob();
                  const reader = new FileReader();
                  reader.onloadend = () => window.flutter_inappwebview.callHandler('blobToBase64Handler', reader.result.split(',')[1]);
                  reader.readAsDataURL(blob);
              } catch (error) {
                  console.error('Error converting Blob to Base64:', error);
              }
          }
          convertBlobToBase64('$blobUrl');
      """;
    await webViewController?.evaluateJavascript(source: jsCode);
  }

  // Report downloads in the POS (e.g. the closing screen's "Daily Sale"
  // report) go through Odoo's download.js: it fetches the report as a Blob,
  // then creates a hidden `<a download href="blob:...">` and clicks it
  // (web/static/src/core/network/download.js). A real browser turns that
  // into a save/open prompt, but a WebView has no such UI for it, and
  // "blob:" URLs can't be resolved outside the page anyway (there's nothing
  // for Android's onDownloadStartRequest to fetch), so the click silently
  // did nothing. This intercepts exactly that click, reads the blob back to
  // base64 in JS, and hands it to Flutter to save and open.
  Future<void> _installDownloadInterceptor() async {
    if (webViewController == null) return;
    const jsCode = """
      (function() {
        if (window.__moboDownloadInterceptorInstalled) return;
        window.__moboDownloadInterceptorInstalled = true;
        document.addEventListener('click', function(event) {
          var anchor = event.target && event.target.closest ? event.target.closest('a[download]') : null;
          if (!anchor || !anchor.href || anchor.href.indexOf('blob:') !== 0) return;
          event.preventDefault();
          event.stopPropagation();
          var filename = anchor.getAttribute('download') || 'download';
          fetch(anchor.href)
            .then(function(res) { return res.blob(); })
            .then(function(blob) {
              var reader = new FileReader();
              reader.onloadend = function() {
                if (window.flutter_inappwebview) {
                  window.flutter_inappwebview.callHandler(
                    'moboPosDownload', filename, reader.result.split(',')[1]
                  );
                }
              };
              reader.readAsDataURL(blob);
            })
            .catch(function(err) { console.error('mobo download intercept failed', err); });
        }, true);
      })();
    """;
    try {
      await webViewController!.evaluateJavascript(source: jsCode);
    } catch (_) {}
  }

  Future<void> _saveAndOpenDownload(String filename, String base64Data) async {
    try {
      final bytes = base64Decode(base64Data);
      final dir = await getApplicationDocumentsDirectory();
      final safeName = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File('${dir.path}/$safeName');
      await file.writeAsBytes(bytes);
      await OpenFile.open(file.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open downloaded file: $e')),
        );
      }
    }
  }

  Future<void> clearSharedPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await SessionStore.clear();
      await prefs.remove('username');
      await PasswordStore.clear();
      await prefs.remove('logoutAction');
      await prefs.remove('userId');
      await prefs.remove('userLogin');
      await prefs.remove('userName');
      await prefs.remove('partnerId');
      await prefs.remove('userLang');
      await prefs.remove('userTz');
      await prefs.remove('isSystem');
      await prefs.remove('companyId');
      await prefs.remove('allowedCompanies');
      await prefs.remove('serverVersion');
      await prefs.remove('dbName');
      await prefs.remove('uri');
      await prefs.remove('database');
      await prefs.remove('signed_account');
    } catch (e) {}
  }

  /// The page under the update dialog, which shows once the store has a
  /// newer version.
  @override
  Widget build(BuildContext context) =>
      AppUpdateAlert(child: _buildPage(context));

  /// The page itself.
  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return WillPopScope(
      onWillPop: () async {
        SystemNavigator.pop();
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          actions: [
            // Hidden while the POS page is still loading; it appears once the
            // WebView has finished loading.
            if (!isLoading && !_isLoggingOut)
              IconButton(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (context) => ProfilePage(
                            profileImageBytes: profilePictureBytes,
                            onProfilePictureUpdated: _updateProfilePicture,
                          ),
                    ),
                  );
                  _refreshWebProfile();
                },
                icon:
                    profilePictureBytes != null
                        ? Container(
                          width: 32,
                          height: 32,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                          ),
                          child: ClipOval(
                            child:
                                (profilePictureBytes != null &&
                                        ImageUtils.isValidImage(
                                          profilePictureBytes,
                                        ))
                                    ? ImageUtils.memory(
                                      profilePictureBytes!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (
                                        context,
                                        error,
                                        stackTrace,
                                      ) {
                                        return Icon(
                                          Icons.person,
                                          color:
                                              isDark
                                                  ? Colors.grey[300]
                                                  : Colors.grey[700],
                                        );
                                      },
                                    )
                                    : Icon(
                                      Icons.person,
                                      color:
                                          isDark
                                              ? Colors.grey[300]
                                              : Colors.grey[700],
                                    ),
                          ),
                        )
                        : Icon(
                          Icons.person,
                          color: isDark ? Colors.grey[300] : Colors.grey[700],
                        ),
              ),
          ],
          // Matches the app's own theme (see ThemeProvider), not the
          // WebView content's color scheme.
          backgroundColor: isDark ? const Color(0xFF1B1D26) : Colors.grey[50],
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: Stack(
            children: [
              InAppWebView(
                key: webViewKey,
                // The POS navbar's "Install App" item calls plain
                // `window.open(...)` (point_of_sale/navbar.xml) to open a
                // "/scoped_app" install-helper URL - it doesn't use the PWA
                // beforeinstallprompt API. A WebView silently drops
                // window.open unless javaScriptCanOpenWindowsAutomatically /
                // supportMultipleWindows are enabled and onCreateWindow is
                // implemented, which is why tapping it did nothing.
                initialSettings: InAppWebViewSettings(
                  javaScriptCanOpenWindowsAutomatically: true,
                  supportMultipleWindows: true,
                  useOnDownloadStart: true,
                  useShouldOverrideUrlLoading: true,
                  // The POS beeps (Audio.play) when a barcode adds a product.
                  // A camera/scanner scan isn't a user tap, so iOS WKWebView
                  // blocks that audio unless gesture-gating is off; inline
                  // playback keeps it from going fullscreen.
                  mediaPlaybackRequiresUserGesture: false,
                  allowsInlineMediaPlayback: true,
                ),
                initialUserScripts: UnmodifiableListView<UserScript>([
                  UserScript(
                    source: _setMethodsPolyfillJs,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                  UserScript(
                    source: _colorSchemeCookieHookJs,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                  UserScript(
                    source: sessionExpiredWatchScript,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                ]),
                // Fallback for a real (non-blob) download URL, in case
                // anything else in the POS ever triggers one directly -
                // hand it to the system browser/download manager, since
                // this WebView has no download UI of its own.
                onDownloadStartRequest: (
                  controller,
                  downloadStartRequest,
                ) async {
                  try {
                    await launchUrl(
                      Uri.parse(downloadStartRequest.url.toString()),
                      mode: LaunchMode.externalApplication,
                    );
                  } catch (_) {}
                },
                // The POS menu's "Backend" item navigates this WebView to
                // '/odoo/action-point_of_sale.action_client_pos_menu'. Odoo's
                // own backend client then bounces straight back into the
                // open POS session, so the user never actually reaches the
                // backend. Intercept it here and hand over to the app's
                // native backend (Shop list) screen instead.
                shouldOverrideUrlLoading: (controller, action) async {
                  final target = action.request.url?.toString() ?? '';
                  // Odoo sends a session it dropped (e.g. its database
                  // changed) to the database selector.
                  if (action.isForMainFrame &&
                      isOdooDatabaseSelectorUrl(target)) {
                    unawaited(_handleDeadSession());
                    return NavigationActionPolicy.CANCEL;
                  }
                  if (action.isForMainFrame && isOdooBackendUrl(target)) {
                    _leavePosForBackend();
                    return NavigationActionPolicy.CANCEL;
                  }
                  // A same-server page that is neither the POS, the backend
                  // nor the login page (e.g. an invoice report the POS
                  // navigates to) would make onLoadStart think the user left
                  // the POS. Show it in a popup screen instead.
                  final uri = Uri.tryParse(target);
                  final server = Uri.tryParse('${serverUrl ?? ''}');
                  if (action.isForMainFrame &&
                      uri != null &&
                      (uri.scheme == 'http' || uri.scheme == 'https') &&
                      server != null &&
                      uri.host == server.host &&
                      !_isPosUiUrl(target) &&
                      !isOdooLoginUrl(target) &&
                      uri.path.replaceAll('/', '').isNotEmpty) {
                    final u = action.request.url;
                    if (u != null) _openPopup(u);
                    return NavigationActionPolicy.CANCEL;
                  }
                  return NavigationActionPolicy.ALLOW;
                },
                onCreateWindow: (controller, createWindowAction) async {
                  final url = createWindowAction.request.url;
                  if (url != null && isOdooBackendUrl(url.toString())) {
                    _leavePosForBackend();
                    return false;
                  }
                  // "Install App" (PWA add-to-home-screen) makes no sense in
                  // this app, and the system browser has no session/db, so it
                  // only ever showed Odoo's "Not Found" page. Swallow it.
                  if (url != null && url.toString().contains('/scoped_app')) {
                    return false;
                  }
                  // Payment/invoice pages (and any other http(s) link) open
                  // in an in-app screen, not the system browser: the system browser has no
                  // session/db cookie, so a multi-db server answers "Not
                  // Found - No database is selected". Only the PWA install
                  // helper needs a real browser.
                  if (url != null &&
                      (url.scheme == 'http' || url.scheme == 'https') &&
                      !url.toString().contains('/scoped_app')) {
                    await _openPopup(url);
                    return false;
                  }
                  // PWA "Add to Home Screen" only works in a real browser
                  // tab, not inside this embedded WebView, so hand it off
                  // to the system browser instead of trying to open it here.
                  if (url != null) {
                    try {
                      await launchUrl(
                        Uri.parse(url.toString()),
                        mode: LaunchMode.externalApplication,
                      );
                    } catch (_) {}
                  }
                  return false;
                },
                // Granting at the WebView level only works once the OS-level
                // runtime permission is held, so request CAMERA/RECORD_AUDIO
                // first — otherwise getUserMedia() (the POS barcode scanner)
                // fails and the camera never opens.
                onPermissionRequest: (controller, request) async {
                  final needed = <Permission>[];
                  for (final r in request.resources) {
                    if (r == PermissionResourceType.CAMERA) {
                      needed.add(Permission.camera);
                    } else if (r == PermissionResourceType.MICROPHONE) {
                      needed.add(Permission.microphone);
                    }
                  }
                  final statuses =
                      needed.isNotEmpty
                          ? await needed.request()
                          : <Permission, PermissionStatus>{};
                  final granted =
                      request.resources.where((r) {
                        if (r == PermissionResourceType.CAMERA) {
                          return statuses[Permission.camera]?.isGranted ??
                              false;
                        }
                        if (r == PermissionResourceType.MICROPHONE) {
                          return statuses[Permission.microphone]?.isGranted ??
                              false;
                        }
                        return true;
                      }).toList();
                  return PermissionResponse(
                    resources: granted,
                    action:
                        granted.isNotEmpty
                            ? PermissionResponseAction.GRANT
                            : PermissionResponseAction.DENY,
                  );
                },
                onWebViewCreated: (controller) {
                  webViewController = controller;
                  setCookieHeader();
                  controller.addJavaScriptHandler(
                    handlerName: sessionExpiredHandlerName,
                    callback: (args) {
                      if (_isLoggingOut) return null;
                      if (args.isNotEmpty &&
                          args.first == odooNotFoundError) {
                        unawaited(_checkSessionAfterNotFound());
                      } else {
                        unawaited(_handleDeadSession());
                      }
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'moboColorScheme',
                    callback: (args) async {
                      if (args.isEmpty || posUrl.isEmpty) return;
                      await _applyColorSchemeCookie(args[0].toString());
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'moboPosDownload',
                    callback: (args) {
                      if (args.length < 2) return;
                      final filename = args[0] as String;
                      final base64Data = args[1] as String;
                      _saveAndOpenDownload(filename, base64Data);
                    },
                  );
                },
                onLoadStart: (controller, url) async {
                  if (!mounted) return;
                  setState(() {
                    isLoading = true;
                    loadingProgress = 0.0;
                  });
                  _armLoadingSafetyTimer();

                  final urlStr = url.toString();
                  final prefs = await SharedPreferences.getInstance();

                  // A redirect to the login page or the database selector
                  // means the session died server-side (expired, its
                  // database changed, server restarted...), not that the
                  // user navigated away from the POS. Handle it here - via
                  // _handleDeadSession's renewal, or a sign-out when the
                  // server refuses - BEFORE the generic "left the POS" check
                  // below, which would otherwise always win for a
                  // '/web/login' URL (it never starts with the POS path) and
                  // just clear pos_id + bounce to the Shop list without ever
                  // recovering the session, leaving a stale/broken session
                  // the next attempt would hit again.
                  if (isOdooLoginUrl(urlStr) ||
                      isOdooDatabaseSelectorUrl(urlStr)) {
                    await _handleDeadSession();
                    return;
                  }

                  // Redirect if we've genuinely left the POS app. Odoo's POS
                  // router (pos_router_service.js) uses history.pushState for
                  // in-app screens (product/payment/receipt/...), so the
                  // WebView's current URL drifts away from the exact
                  // `posUrl` ('.../pos/ui?config_id=X') the moment the user
                  // navigates anywhere inside the POS - e.g. to
                  // '.../pos/ui/1/product/<uuid>?config_id=1'. Comparing
                  // against that literal string meant ANY later real
                  // navigation event (a reload, or any server-triggered
                  // redirect) on such a drifted URL looked like "left the
                  // POS" and bounced back to the Shop list, even though the
                  // user was still inside the same POS session. Compare
                  // against just the '.../pos/ui' path instead so any URL
                  // still under the POS app is recognized as such.
                  // Compare by path: the stored server URL may end with '/',
                  // which would make a string prefix like '//pos/ui'
                  // never match the real '.../pos/ui/...' URL.
                  final scheme = url?.scheme ?? '';
                  if (_popupOpen || (scheme != 'http' && scheme != 'https')) {
                    return;
                  }
                  if (!_isPosUiUrl(urlStr)) {
                    // The session is no longer open in this webview, so clear
                    // the persisted pos_id too - otherwise a later cold start
                    // would still see a (now stale) pos_id and route straight
                    // back into WebViewApp instead of the Shop list, even
                    // though the user was actually left on the Shop list.
                    await prefs.remove('pos_id');
                    if (mounted) {
                      Navigator.popAndPushNamed(context, '/backend');
                    }
                    return;
                  }

                  final userId = prefs.getString("userId");
                  final userLogin = prefs.getString("userLogin");
                  final userName = prefs.getString("userName");
                  final partnerId = prefs.getString("partnerId");
                  final userLang = prefs.getString("userLang");
                  final userTz = prefs.getString("userTz");
                  final isSystem = prefs.getBool("isSystem");
                  final dbName = prefs.getString("dbName");
                  final serverVersion = prefs.getString("serverVersion");
                  final companyId = prefs.getString("companyId");

                  // Odoo rotates the session id in the web view; keep it.
                  sessionID = await SessionRenewal.followWebViewSession(
                    serverUrl,
                    sessionID,
                    int.tryParse(userId ?? '') ?? 0,
                  );

                  final session = OdooSession(
                    id: sessionID,
                    userId: int.parse(userId ?? '0'),
                    partnerId: int.parse(partnerId ?? '0'),
                    userLogin: userLogin ?? '',
                    userName: userName ?? '',
                    userLang: userLang ?? '',
                    userTz: userTz ?? '',
                    isSystem: isSystem ?? false,
                    dbName: dbName ?? '',
                    serverVersion: serverVersion ?? '',
                    companyId: int.parse(companyId ?? '0'),
                    allowedCompanies: [],
                  );

                  // The web view's own session, never a password sign-in: that
                  // would start a new server session on every page load.
                  final client = OdooClient(
                    serverUrl,
                    sessionId: session,
                    httpClient: OdooHttpClient(JsonCookiesClient()),
                  );
                  try {
                    bool isLoggedIn = await isUserLoggedIn(client);

                    if (url.toString() == '$serverUrl/' ||
                        url.toString() == '$serverUrl') {
                      if (!isLoggedIn) await _handleDeadSession();
                    }
                  } catch (e) {
                  } finally {
                    client.close();
                  }
                },
                onProgressChanged: (controller, progress) async {
                  if (!mounted) return;
                  setState(() {
                    loadingProgress = progress / 100;
                  });
                },
                // First launch after install: the first request can still go
                // out before the WebView has picked up the session cookie and
                // come back as the website 404 page. Re-apply the cookie and
                // retry the POS URL once; later loads are fine.
                onReceivedHttpError: (
                  controller,
                  request,
                  errorResponse,
                ) async {
                  if (request.isForMainFrame != true ||
                      errorResponse.statusCode != 404 ||
                      _retriedFirstLoad ||
                      posUrl.isEmpty ||
                      !_isPosUiUrl(request.url.toString())) {
                    return;
                  }
                  _retriedFirstLoad = true;
                  isInitialLoad = true;
                  await setCookieHeader();
                },
                onLoadStop: (controller, url) async {
                  _disarmLoadingSafetyTimer();
                  await Future.delayed(const Duration(milliseconds: 500));
                  if (!mounted) return;
                  setState(() {
                    isLoading = false;
                  });
                  _refreshWebProfile();
                  _hideInstallAppMenuItem();
                  _installDownloadInterceptor();
                },
                onLoadError: (controller, url, code, message) {
                  // -999 (NSURLErrorCancelled) just means this load was
                  // superseded by another one, e.g. the page reload that
                  // follows a dark-mode toggle. The replacement load drives
                  // the loading state, so it is not an error to show.
                  if (code == -999) return;
                  _disarmLoadingSafetyTimer();
                  if (!mounted) return;
                  setState(() {
                    isLoading = false;
                  });
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Loading error: $message')),
                  );
                },
              ),
              if (isLoading || _isLoggingOut) _buildModernLoading(),
            ],
          ),
        ),
      ),
    );
  }

  // True while a [PosPopupScreen] (invoice/payment page) is on top of the
  // POS. The POS WebView stays alive underneath it, so navigation events
  // seen meanwhile must not be mistaken for the user leaving the POS.
  bool _popupOpen = false;

  String? _lastPopupUrl;
  DateTime? _lastPopupClosedAt;

  Future<void> _openPopup(WebUri url) async {
    if (!mounted || _popupOpen) return;
    // The POS re-fires the same open request right after the popup is
    // closed, which brought the same page back and needed a second tap to
    // dismiss. Ignore a repeat of the URL that was just closed.
    final closedAt = _lastPopupClosedAt;
    if (_lastPopupUrl == url.toString() &&
        closedAt != null &&
        DateTime.now().difference(closedAt) < const Duration(seconds: 3)) {
      return;
    }
    _popupOpen = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          settings: const RouteSettings(name: PosPopupScreen.routeName),
          builder: (_) => PosPopupScreen(request: URLRequest(url: url)),
        ),
      );
    } finally {
      _popupOpen = false;
      _lastPopupUrl = url.toString();
      _lastPopupClosedAt = DateTime.now();
    }
  }

  bool _isPosUiUrl(String url) {
    // Collapse repeated slashes: a stored server URL ending in '/' yields
    // '//pos/ui' for the initial load.
    final path = (Uri.tryParse(url)?.path ?? '').replaceAll(
      RegExp(r'/{2,}'),
      '/',
    );
    return path == '/pos/ui' || path.startsWith('/pos/ui/');
  }

  Future<void> _leavePosForBackend() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('pos_id');
    if (mounted) {
      Navigator.popAndPushNamed(context, '/backend');
    }
  }

  Widget _buildModernLoading() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? Colors.grey[900] : Colors.grey[50],
      child: Center(
        child: LoadingAnimationWidget.staggeredDotsWave(
          color: const Color(0xFFC03355),
          size: 40,
        ),
      ),
    );
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(home: WebViewApp(), debugShowCheckedModeBanner: false),
  );
}
