import 'dart:async';

import 'package:flutter/material.dart';

import '../core/navigation/global_keys.dart';
import '../screens/biometric_auth_screen.dart';
import 'biometric_service.dart';
import 'session_renewal.dart';
import 'session_store.dart';

/// Re-locks the app behind biometric authentication when it comes back to
/// the foreground after having been in the background for a while, and
/// checks then that the server has not ended the session meanwhile.
class AppLockObserver with WidgetsBindingObserver {
  AppLockObserver._();
  static final AppLockObserver instance = AppLockObserver._();

  /// How long the app may stay in the background before it re-locks.
  static const Duration lockAfter = Duration(seconds: 30);

  DateTime? _pausedAt;
  bool _locked = false;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // Keep the earliest timestamp; inactive/hidden/paused can repeat.
        _pausedAt ??= DateTime.now();
        break;
      case AppLifecycleState.resumed:
        final pausedAt = _pausedAt;
        _pausedAt = null;
        if (pausedAt != null) unawaited(SessionRenewal.verifySession());
        if (pausedAt != null &&
            DateTime.now().difference(pausedAt) >= lockAfter) {
          _lockIfNeeded();
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        // `inactive` also fires while the system biometric dialog is shown,
        // so it must not start the background timer.
        break;
    }
  }

  Future<void> _lockIfNeeded() async {
    if (_locked) return;
    final sessionId = await SessionStore.read();
    if (sessionId == null || sessionId.isEmpty) return;
    if (!await BiometricService.shouldPromptBiometric()) return;

    final navigator = navigatorKey.currentState;
    if (navigator == null) return;

    _locked = true;
    navigator
        .push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (routeContext) => PopScope(
              canPop: false,
              child: BiometricAuthScreen(
                onAuthenticationSuccess: () => Navigator.of(routeContext).pop(),
              ),
            ),
          ),
        )
        .whenComplete(() => _locked = false);
  }
}
