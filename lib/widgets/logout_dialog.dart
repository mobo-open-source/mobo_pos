import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../Loginpage/server_setup_screen.dart';
import '../core/motion_provider.dart';
import '../core/style.dart';
import '../providers/theme_provider.dart';
import '../shared/widgets/snackbar.dart';
import '../services/storage_service.dart';
import '../services/session_store.dart';
import '../services/password_store.dart';

class LogoutDialog extends StatefulWidget {
  final StorageService storageService;

  const LogoutDialog({required this.storageService});

  @override
  _LogoutDialogState createState() => _LogoutDialogState();
}

class _LogoutDialogState extends State<LogoutDialog> {
  bool isLogoutLoading = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const primary = AppStyle.primaryColor;
    final short = MediaQuery.sizeOf(context).height < 500;

    // Mirrors the mobo events app's CommonDialog.confirm layout.
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
      insetPadding: short
          ? const EdgeInsets.symmetric(horizontal: 40, vertical: 8)
          : null,
      child: Padding(
        padding: EdgeInsets.all(short ? 16 : 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Confirm Logout',
                style: AppStyle.font(
                  size: 18,
                  weight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Are you sure you want to log out? Your session will be ended.',
                style: AppStyle.font(
                  size: 14,
                  color: isDark ? Colors.grey[300] : Colors.grey[700],
                ).copyWith(height: 1.35),
              ),
              SizedBox(height: short ? 12 : 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primary,
                        backgroundColor: Colors.transparent,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        side: const BorderSide(color: primary, width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppStyle.font(
                          size: 16,
                          weight: FontWeight.bold,
                          color: primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () async {
                        await _performLogout(context);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Log Out',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppStyle.font(
                          size: 16,
                          weight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _performLogout(BuildContext context) async {
    // Close the "Confirm Logout" dialog first. Left open underneath, its
    // wider card showed as grey slabs on both sides of the loading popup.
    final navigator = Navigator.of(context, rootNavigator: true);
    final rootContext = navigator.context;
    final themeProvider = Provider.of<ThemeProvider>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = context.read<MotionProvider>().reduceMotion;
    navigator.pop();

    showDialog(
      context: rootContext,
      barrierDismissible: false,
      builder: (_) {
        final color = AppStyle.primaryColor;
        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: isDark ? Colors.grey[900] : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            // No elevation / shadow: the default Dialog elevation painted a
            // grey halo around the card.
            elevation: 0,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            insetPadding:
                MediaQuery.sizeOf(rootContext).height < 500
                    ? const EdgeInsets.symmetric(horizontal: 40, vertical: 8)
                    : null,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 28,
                vertical: MediaQuery.sizeOf(rootContext).height < 500 ? 20 : 32,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(16),
                      child:
                          reduceMotion
                              ? Icon(
                                Icons.hourglass_empty_rounded,
                                color: color,
                                size: 50,
                              )
                              : LoadingAnimationWidget.fourRotatingDots(
                                color: color,
                                size: 50,
                              ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      "Logging out...",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Please wait while we process your request.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.grey[300] : Colors.grey[700],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    await Future.delayed(const Duration(seconds: 2));

    final prefs = await SharedPreferences.getInstance();

    final serverUrl = prefs.getString('uri');
    final sessionId = (await SessionStore.read());
    final dbName = prefs.getString('dbName');

    // Best-effort: end the session server-side and clear the WebView's
    // cookies before wiping local state. Failures here shouldn't block
    // logging out locally.
    if (serverUrl != null &&
        serverUrl.isNotEmpty &&
        sessionId != null &&
        sessionId.isNotEmpty &&
        dbName != null) {
      OdooClient? client;
      try {
        client = OdooClient(
          serverUrl,
          sessionId: OdooSession(
            id: sessionId,
            userId: int.tryParse(prefs.getString('userId') ?? '0') ?? 0,
            partnerId: int.tryParse(prefs.getString('partnerId') ?? '0') ?? 0,
            userLogin: prefs.getString('userLogin') ?? '',
            userName: prefs.getString('userName') ?? '',
            userLang: prefs.getString('userLang') ?? 'en_US',
            userTz: prefs.getString('userTz') ?? 'UTC',
            isSystem: prefs.getBool('isSystem') ?? false,
            dbName: dbName,
            serverVersion: prefs.getString('serverVersion') ?? '',
            companyId: int.tryParse(prefs.getString('companyId') ?? '1') ?? 1,
            allowedCompanies: const [],
          ),
        );
        await client.callRPC('/web/session/logout', 'call', {});
      } catch (_) {
      } finally {
        client?.close();
      }

      try {
        await CookieManager.instance().deleteAllCookies();
      } catch (_) {}
    }

    // Preserve device-level preferences that shouldn't reset on logout —
    // the user's saved server suggestions, the one-time onboarding flag,
    // and their biometric preference — everything else (session, account
    // credentials) is cleared.
    final urlHistory = prefs.getStringList('urlHistory') ?? [];
    final isGetStarted = prefs.getBool('hasSeenGetStarted') ?? false;
    final biometricEnabled = prefs.getBool('biometric_enabled') ?? false;

    await prefs.clear();
    // Secrets live in the keystore, so prefs.clear() does not reach them.
    await SessionStore.clearAll();
    await PasswordStore.clearAll(keepUrlHistory: true);
    await prefs.setStringList('urlHistory', urlHistory);
    await prefs.setBool('hasSeenGetStarted', isGetStarted);
    await prefs.setBool('biometric_enabled', biometricEnabled);

    if (rootContext.mounted) {
      // Dark mode is a per-login preference, not a device-level one - it
      // shouldn't carry over into the next login on any server, and
      // prefs.clear() above already dropped the persisted 'theme_mode', but
      // the in-memory ThemeProvider still needs resetting so the UI itself
      // switches back to light immediately instead of only on next app start.
      themeProvider.setThemeMode(ThemeMode.light);
      navigator.pop(); // Close loading dialog
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ServerSetupScreen()),
        (route) => false,
      );
      CustomSnackbar.showSuccess(rootContext, 'Logged out successfully');
    }
  }
}
