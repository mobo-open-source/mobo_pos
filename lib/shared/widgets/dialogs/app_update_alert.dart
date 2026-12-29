import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:upgrader/upgrader.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/colors/app_colors.dart';

/// Testing switches, set with `--dart-define` and off in every normal build:
///
/// - `UPGRADER_DEBUG=true` shows the dialog on every launch even when the
///   installed version is current, and logs the store lookup.
/// - `UPGRADER_MIN_VERSION=9.9.9` treats the installed version as below the
///   minimum supported one, which shows the forced variant.
/// - `UPGRADER_LOG=true` only logs the store lookup (`upgrader:` lines), so the
///   real decision can be watched without forcing the dialog.
const bool _debugUpdateDialog = bool.fromEnvironment('UPGRADER_DEBUG');
const bool _logUpdateCheck = bool.fromEnvironment('UPGRADER_LOG');
const String _debugMinVersion = String.fromEnvironment('UPGRADER_MIN_VERSION');

/// The one [Upgrader] for the app, so the store lookup runs once per launch
/// however often [AppUpdateAlert] is rebuilt.
///
/// It compares the installed version name (the `1.0.4` in `1.0.4+23`, not the
/// build number) with the Play Store listing on Android and the App Store
/// listing on iOS, found from the package / bundle ID. No server of ours or
/// Odoo setting is involved.
///
/// A forced update is set from the store listing itself: the line
/// `[Minimum supported app version: 1.2.3]` in the Play Store description, or
/// `[:mav: 1.2.3]` in the App Store description.
final Upgrader appUpgrader = Upgrader(
  durationUntilAlertAgain: const Duration(days: 3),
  debugDisplayAlways: _debugUpdateDialog,
  debugLogging: _debugUpdateDialog || _logUpdateCheck,
  minAppVersion: _debugMinVersion.isEmpty ? null : _debugMinVersion,
);

/// Shows the update dialog over [child] once the store has a newer version
/// than the one installed: the animated update graphic, "Update Required",
/// Update Now and Maybe Later (shown again after three days).
///
/// When the installed version is below the store's minimum supported version
/// the same dialog loses Maybe Later and can't be dismissed.
///
/// [upgrader] defaults to [appUpgrader]; tests pass one with a fake store.
class AppUpdateAlert extends UpgradeAlert {
  AppUpdateAlert({super.key, Upgrader? upgrader, super.child})
    : super(
        upgrader: upgrader ?? appUpgrader,
        showIgnore: false,
        barrierDismissible: false,
      );

  @override
  UpgradeAlertState createState() => _AppUpdateAlertState();
}

/// Draws the update dialog in the app's own style.
class _AppUpdateAlertState extends UpgradeAlertState {
  /// Hands the link to the App Store app on iOS. The package opens it in a
  /// Safari sheet inside this app, which can't show an App Store page.
  @override
  void onUserUpdated(BuildContext context, bool shouldPop) {
    final url = widget.upgrader.currentAppStoreListingURL;
    if (!widget.upgrader.state.upgraderOS.isIOS || url == null) {
      super.onUserUpdated(context, shouldPop);
      return;
    }
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).ignore();
    if (shouldPop) popNavigator(context);
  }

  @override
  bool onCanPop() => !widget.upgrader.blocked();

  @override
  Widget alertDialog(
    Key? key,
    String title,
    String message,
    String? releaseNotes,
    BuildContext context,
    bool cupertino,
    UpgraderMessages messages,
  ) {
    final forced = widget.upgrader.blocked();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.dialogDark : AppColors.surface;
    final isShortScreen = MediaQuery.sizeOf(context).height < 500;

    return Dialog(
      key: key,
      backgroundColor: surface,
      surfaceTintColor: surface,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: EdgeInsets.symmetric(
        horizontal: 32,
        vertical: isShortScreen ? 8 : 24,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
        // Scrolls only when it can't fit, e.g. a phone in landscape.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(36, 40, 36, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/updategif.gif',
                width: 100,
                height: 100,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 32),
              Text(
                'Update Required',
                key: const Key('upgrader.dialog.title'),
                textAlign: TextAlign.center,
                // GoogleFonts loads Manrope's real heavy weight.
                style: GoogleFonts.manrope(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'A new version of Mobo is available with improved '
                'performance, bug fixes and new features.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textOnPrimary,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  // In the forced variant the dialog stays up, so a user who
                  // comes back from the store without updating still can't
                  // reach the app.
                  onPressed: () => onUserUpdated(context, !forced),
                  child: Text(
                    'Update Now',
                    style: GoogleFonts.manrope(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (!forced) ...[
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => onUserLater(context, true),
                    child: Text(
                      'Maybe Later',
                      style: GoogleFonts.manrope(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
