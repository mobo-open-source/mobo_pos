import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Service for handling biometric authentication using local authentication.
class BiometricService {
  static LocalAuthentication? _localAuth;
  static bool _isInitialized = false;

  /// Initialize the biometric service
  static Future<void> _ensureInitialized() async {
    if (!_isInitialized) {
      _localAuth = LocalAuthentication();
      _isInitialized = true;
      _isInitialized = true;
    }
  }

  /// Check if biometric authentication is available on the device
  static Future<bool> isBiometricAvailable() async {
    try {
      await _ensureInitialized();

      if (_localAuth == null) {
        return false;
      }

      final bool isDeviceSupported = await _localAuth!.isDeviceSupported();

      if (!isDeviceSupported) {
        return false;
      }

      final bool canCheckBiometrics = await _localAuth!.canCheckBiometrics;

      return canCheckBiometrics;

    } on PlatformException catch (e) {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Get available biometric types
  static Future<List<BiometricType>> getAvailableBiometrics() async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) return [];

      return await _localAuth!.getAvailableBiometrics();
    } catch (e) {
      return [];
    }
  }

  /// Check if biometric authentication is enabled in settings
  static Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('biometric_enabled') ?? false;
  }

  /// Enable or disable biometric authentication
  static Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('biometric_enabled', enabled);
  }

  /// Authenticate using biometrics
  static Future<bool> authenticateWithBiometrics({
    String reason = 'Please authenticate to access the app',
  }) async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) {
        return false;
      }

      final bool isAvailable = await isBiometricAvailable();
      if (!isAvailable) {
        return false;
      }

      final bool didAuthenticate = await _localAuth!.authenticate(
        localizedReason: reason,
      );

      return didAuthenticate;
    } on PlatformException catch (e) {

      // Handle specific error cases
      switch (e.code) {
        case 'NotAvailable':
          break;
        case 'NotEnrolled':
          break;
        case 'LockedOut':
          break;
        case 'PermanentlyLockedOut':
          break;
        default:
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Get biometric type display name
  /// Maps a [BiometricType] to a user-friendly display name.
  static String getBiometricTypeName(BiometricType type) {
    switch (type) {
      case BiometricType.face:
        return 'Face ID';
      case BiometricType.fingerprint:
        return 'Fingerprint';
      case BiometricType.iris:
        return 'Iris';
      case BiometricType.weak:
        return 'PIN/Pattern';
      case BiometricType.strong:
        return 'Strong Biometric';
    }
  }

  /// Get available biometric types as display names
  /// Returns a list of all available biometric types as display names.
  static Future<List<String>> getAvailableBiometricNames() async {
    final types = await getAvailableBiometrics();
    return types.map((type) => getBiometricTypeName(type)).toList();
  }

  /// Check if user should be prompted for biometric authentication
  static Future<bool> shouldPromptBiometric() async {
    try {
      final isEnabled = await isBiometricEnabled();
      if (!isEnabled) return false;

      final isAvailable = await isBiometricAvailable();
      return isAvailable;
    } catch (e) {
      return false;
    }
  }

  /// Initialize biometric service (call this in main.dart if needed)
  static Future<void> initialize() async {
    try {
      await _ensureInitialized();
      // Pre-initialize the local auth instance
      await _localAuth?.isDeviceSupported();
    } catch (e) {
    }
  }

  /// Get user-friendly error message for biometric errors
  /// Returns a user-friendly error message based on the provided [PlatformException].
  static String getErrorMessage(PlatformException e) {
    switch (e.code) {
      case 'NotAvailable':
        return 'Biometric authentication is not available on this device';
      case 'NotEnrolled':
        return 'No biometrics are enrolled. Please set up fingerprint or face recognition in your device settings';
      case 'LockedOut':
        return 'Biometric authentication is temporarily locked. Please try again later';
      case 'PermanentlyLockedOut':
        return 'Biometric authentication is permanently locked. Please use your device PIN or password';
      case 'UserCancel':
        return 'Authentication was cancelled by user';
      case 'InvalidContext':
        return 'Authentication context is invalid';
      case 'BiometricOnlyNotSupported':
        return 'Biometric-only authentication is not supported';
      case 'no_fragment_activity':
        return 'App configuration error. Please restart the app and try again';
      default:
        return 'An error occurred during biometric authentication: ${e.message ?? 'Unknown error'}';
    }
  }
}