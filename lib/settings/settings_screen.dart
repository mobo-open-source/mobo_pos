import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../shared/widgets/snackbar.dart';
import 'package:provider/provider.dart';
import '../services/biometric_service.dart';
import '../services/setting_service.dart';
import '../core/motion_provider.dart';
import '../providers/theme_provider.dart';
import '../screens/company_profile_screen.dart';
import '../ui/dialogs/app_dialogs.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _biometricEnabled = false;
  bool _biometricAvailable = false;
  List<String> _availableBiometrics = [];

  String? _userId;
  String _language = 'English (US)';
  String _languageCode = 'en_US';
  String _currency = 'United States dollar';
  String _timezone = 'UTC';
  List<Map<String, dynamic>> _languages = [];
  List<Map<String, dynamic>> _currencies = [];
  List<Map<String, dynamic>> _timezones = [];
  bool _isLanguageLoading = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _checkBiometricAvailability();
    _loadLanguageAndRegion();
  }

  Future<void> _loadLanguageAndRegion() async {
    setState(() => _isLanguageLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      _userId = prefs.getString('userId');

      final settingService = SettingService();
      await settingService.initializeClient();

      final languages = await settingService.fetchLanguage();
      final currencies = await settingService.fetchCurrency();
      final timezones = await settingService.fetchTimezones();

      if (mounted) {
        setState(() {
          if (languages != null) {
            _languages = List<Map<String, dynamic>>.from(languages);
          }
          if (currencies != null) {
            _currencies = List<Map<String, dynamic>>.from(currencies);
          }
          _timezones = timezones;
        });
      }
    } catch (e) {
    } finally {
      if (mounted) {
        setState(() => _isLanguageLoading = false);
      }
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _biometricEnabled = prefs.getBool('biometric_enabled') ?? false;
      // Restore the last locally-chosen Language & Region selections, so
      // they survive navigating away/restarting the app rather than
      // resetting to the hardcoded defaults every time this screen opens.
      _language = prefs.getString('settings_language') ?? _language;
      _currency = prefs.getString('settings_currency') ?? _currency;
      _timezone = prefs.getString('settings_timezone') ?? _timezone;
    });
  }

  Future<void> _checkBiometricAvailability() async {
    try {
      final isAvailable = await BiometricService.isBiometricAvailable();
      final availableBiometrics =
          await BiometricService.getAvailableBiometricNames();

      if (mounted) {
        setState(() {
          _biometricAvailable = isAvailable;
          _availableBiometrics = availableBiometrics;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _biometricAvailable = false;
          _availableBiometrics = [];
        });
      }
    }
  }

  Future<void> _saveSettings() async {
    await BiometricService.setBiometricEnabled(_biometricEnabled);
  }

  // Future<void> _launchUrl(String url) async {
  //   try {
  //     final Uri uri = Uri.parse(url);
  //     if (await canLaunchUrl(uri)) {
  //       await launchUrl(uri, mode: LaunchMode.externalApplication);
  //     } else {
  //       if (mounted) {
  //         ScaffoldMessenger.of(context).showSnackBar(
  //           SnackBar(
  //             content: Text('Could not launch $url'),
  //             backgroundColor: Colors.red,
  //           ),
  //         );
  //       }
  //     }
  //   } catch (e) {
  //     if (mounted) {
  //       ScaffoldMessenger.of(context).showSnackBar(
  //         SnackBar(
  //           content: Text('Error launching URL: $e'),
  //           backgroundColor: Colors.red,
  //         ),
  //       );
  //     }
  //   }
  // }

  Future<void> _launchUrl(String url) async {
    try {
      final Uri uri = Uri.parse(url);

      // Special handling for mailto URLs
      if (url.startsWith('mailto:')) {
        try {
          // Try to launch directly without canLaunchUrl check
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (e) {
          // If launch fails, offer to copy the email address
          if (mounted) {
            final email = url.replaceFirst('mailto:', '');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Could not open email app. Email: $email'),
                backgroundColor: Colors.orange,
                action: SnackBarAction(
                  label: 'Copy',
                  textColor: Colors.white,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: email));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Email copied to clipboard!'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                ),
                duration: const Duration(seconds: 5),
              ),
            );
          }
        }
      } else {
        // Handle other URLs normally
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Could not launch $url'),
                backgroundColor: Colors.red,
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error launching URL: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _toggleBiometric(bool value) async {
    if (value) {
      // Check if biometric is available first
      if (!_biometricAvailable) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Biometric authentication is not available on this device. '
                'Please ensure you have set up fingerprint, face recognition, or PIN in your device settings.',
              ),
              backgroundColor: Colors.red,
              duration: Duration(seconds: 5),
            ),
          );
        }
        return;
      }

      try {
        // Show loading indicator
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text('Testing biometric authentication...'),
                ],
              ),
              duration: Duration(seconds: 3),
            ),
          );
        }

        // Test biometric authentication before enabling
        final bool authenticated =
            await BiometricService.authenticateWithBiometrics(
              reason:
                  'Please authenticate to enable biometric login for Odoo POS',
            );

        if (!authenticated) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Biometric authentication failed. Please try again.',
                ),
                backgroundColor: Colors.red,
                duration: Duration(seconds: 3),
              ),
            );
          }
          return;
        }

        // Authentication successful, enable biometric
        setState(() {
          _biometricEnabled = true;
        });

        await _saveSettings();

        if (mounted) {
          final biometricTypes =
              _availableBiometrics.isNotEmpty
                  ? _availableBiometrics.join(', ')
                  : 'Biometric';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '$biometricTypes authentication enabled successfully!',
              ),
              backgroundColor: const Color(0xFFC03355),
              duration: Duration(seconds: 3),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Error setting up biometric authentication: ${e.toString()}',
              ),
              backgroundColor: Colors.red,
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    } else {
      // Disable biometric
      setState(() {
        _biometricEnabled = false;
      });

      await _saveSettings();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Biometric authentication disabled'),
            backgroundColor: const Color(0xFFC03355),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? Colors.grey[900]! : Colors.grey[50]!;

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        forceMaterialTransparency: true,
        title: Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        backgroundColor: backgroundColor,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Appearance Section
            _buildSectionCard(context, 'Appearance', [
              _buildSwitchTile(
                context,
                'Dark Mode',
                isDark ? 'Dark theme is active' : 'Light theme is active',
                HugeIcons.strokeRoundedSun02,
                context.watch<ThemeProvider>().isDarkMode,
                (value) {
                  context.read<ThemeProvider>().toggleTheme();
                  CustomSnackbar.showSuccess(
                    context,
                    'Theme changed to ${value ? 'dark' : 'light'} mode',
                  );
                },
              ),
              _buildSwitchTile(
                context,
                'Reduce Motion',
                'Minimize animations and motion effect',
                Icons.visibility_off,
                context.watch<MotionProvider>().reduceMotion,
                (value) {
                  context.read<MotionProvider>().setReduceMotion(value);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        value
                            ? 'Motion effects reduced'
                            : 'Motion effects restored',
                      ),
                      duration: const Duration(seconds: 2),
                      backgroundColor: Theme.of(context).primaryColor,
                    ),
                  );
                },
              ),
            ]),

            // Security Section
            _buildSectionCard(context, 'Security', [
              _buildSwitchTile(
                context,
                'App Lock',
                _biometricAvailable
                    ? (_biometricEnabled
                        ? 'Biometric lock is enabled'
                        : 'Enable biometric lock to keep your app secure')
                    : 'Biometric authentication is not available on this device',
                _biometricAvailable
                    ? HugeIcons.strokeRoundedFingerPrint
                    : HugeIcons.strokeRoundedLockPassword,
                _biometricEnabled,
                (value) {
                  if (_biometricAvailable) {
                    _toggleBiometric(value);
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Biometric authentication not available on this device',
                        ),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                },
              ),
            ], bottomPadding: _biometricAvailable ? 0 : 14),

            // Language & Region Section
            _buildLanguageRegionCard(context),

            // Account Section
            _buildSectionCard(context, 'Account', [
              _buildActionTile(
                context,
                'Company Profile',
                'View and edit company information',
                HugeIcons.strokeRoundedBuilding06,
                () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const CompanyProfileScreen(),
                  ),
                ),
              ),
            ]),

            // Help & Support Section
            _buildSectionCard(context, 'Help & Support', [
              _buildActionTile(
                context,
                'Odoo Help Center',
                'Documentation, guides and resources',
                HugeIcons.strokeRoundedHelpCircle,
                () => _launchUrl('https://www.odoo.com/documentation'),
              ),
              _buildActionTile(
                context,
                'Odoo Support',
                'Create a ticket with Odoo Support',
                HugeIcons.strokeRoundedCustomerSupport,
                () => _launchUrl('https://www.odoo.com/help'),
              ),
              _buildActionTile(
                context,
                'Odoo Community Forum',
                'Ask the community for help',
                HugeIcons.strokeRoundedQuestion,
                () => _launchUrl('https://www.odoo.com/forum/help-1'),
              ),
            ]),

            // About Section
            _buildSectionCard(context, 'About', [_buildAboutContent(context)]),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context,
    String title,
    List<Widget> children, {
    Widget? headerTrailing,
    // Extra space under the last row so every card's bottom gap matches the
    // ~20px gap above its title (rows differ in how much they pad themselves).
    double bottomPadding = 0,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final borderColor = isDark ? Colors.grey[800]! : Colors.grey[200]!;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 0.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  if (headerTrailing != null) headerTrailing,
                ],
              ),
            ),
            ...children,
            if (bottomPadding > 0) SizedBox(height: bottomPadding),
          ],
        ),
      ),
    );
  }

  Widget _buildLanguageRegionCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final currencyItems =
        _currencies
            .map((e) => e['full_name'].toString())
            .toSet()
            .map((e) => {'full_name': e})
            .toList();

    return _buildSectionCard(
      context,
      'Language & Region',
      bottomPadding: 23,
      headerTrailing: IconButton(
        tooltip: 'Refresh',
        icon: Icon(
          Icons.refresh,
          color: isDark ? Colors.grey[300] : Colors.grey[600],
          size: 18,
        ),
        onPressed: _isLanguageLoading ? null : _loadLanguageAndRegion,
      ),
      [
        _buildDropdownTile(
          context,
          'Language',
          'Select your preferred language',
          HugeIcons.strokeRoundedTranslate,
          _language,
          _languages,
          'name',
          (selectedName) async {
            if (selectedName == null) return;
            final selectedLang = _languages.firstWhere(
              (lang) => lang['name'] == selectedName,
              orElse: () => {},
            );
            if (selectedLang.isEmpty) return;

            setState(() => _language = selectedName);
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('settings_language', selectedName);
            final settingService = SettingService();
            await settingService.initializeClient();
            final success = await settingService.updateLanguage(
              int.tryParse(_userId ?? '') ?? 0,
              {'lang': selectedLang['code']},
            );
            if (!mounted) return;
            _languageCode = (selectedLang['code'] ?? _languageCode).toString();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  success
                      ? 'Language updated successfully'
                      : 'Failed to update language. Please try again later.',
                ),
                backgroundColor:
                    success ? Theme.of(context).primaryColor : Colors.red,
              ),
            );
          },
        ),
        _buildDropdownTile(
          context,
          'Currency',
          'Default currency for transactions',
          HugeIcons.strokeRoundedDollar01,
          _currency,
          currencyItems,
          'full_name',
          (selected) async {
            if (selected == null) return;
            setState(() => _currency = selected);
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('settings_currency', selected);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Currency updated successfully'),
                backgroundColor: Theme.of(context).primaryColor,
              ),
            );
          },
        ),
        _buildDropdownTile(
          context,
          'Timezone',
          'Your local timezone',
          HugeIcons.strokeRoundedClock01,
          _timezone,
          _timezones,
          'name',
          (selectedName) async {
            if (selectedName == null) return;
            final selectedTz = _timezones.firstWhere(
              (tz) => tz['name'] == selectedName,
              orElse: () => {},
            );
            if (selectedTz.isEmpty) return;

            setState(() => _timezone = selectedName);
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('settings_timezone', selectedName);
            final settingService = SettingService();
            await settingService.initializeClient();
            final success = await settingService.updateLanguage(
              int.tryParse(_userId ?? '') ?? 0,
              {'tz': selectedTz['code']},
            );
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  success
                      ? 'Timezone updated successfully'
                      : 'Failed to update timezone. Please try again later.',
                ),
                backgroundColor:
                    success ? Theme.of(context).primaryColor : Colors.red,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildDropdownTile(
    BuildContext context,
    String title,
    String subtitle,
    List<List<dynamic>> icon,
    String value,
    List<Map<String, dynamic>> items,
    String displayKey,
    ValueChanged<String?> onChanged,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final triggerWidth = (width * 0.34).clamp(110.0, 160.0);
    final popupMenuWidth = (width * 0.75).clamp(240.0, 320.0);

    final names = <String>[];
    for (final e in items) {
      final n = e[displayKey].toString();
      if (!names.contains(n)) names.add(n);
    }
    final String? current = names.contains(value) ? value : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HugeIcon(
            icon: icon,
            color: isDark ? Colors.grey[400] : Colors.black,
            size: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _isLanguageLoading
                        ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                        : SizedBox(
                          width: triggerWidth,
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              isDense: true,
                              value: current,
                              onChanged: onChanged,
                              dropdownColor:
                                  isDark
                                      ? const Color(0xFF2C2C2C)
                                      : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              menuMaxHeight: 320,
                              menuWidth: popupMenuWidth,
                              icon: Icon(
                                Icons.arrow_drop_down,
                                color:
                                    isDark
                                        ? Colors.grey[400]
                                        : Colors.grey[700],
                              ),
                              hint: Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  value,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color:
                                        isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                              ),
                              selectedItemBuilder:
                                  (context) =>
                                      names
                                          .map(
                                            (n) => Align(
                                              alignment: Alignment.centerRight,
                                              child: Text(
                                                n,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w500,
                                                  color:
                                                      isDark
                                                          ? Colors.white
                                                          : Colors.black87,
                                                ),
                                              ),
                                            ),
                                          )
                                          .toList(),
                              items:
                                  names
                                      .map(
                                        (n) => DropdownMenuItem<String>(
                                          value: n,
                                          child: Text(
                                            n,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              color:
                                                  isDark
                                                      ? Colors.white
                                                      : Colors.black87,
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                            ),
                          ),
                        ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile(
    BuildContext context,
    String title,
    String subtitle,
    List<List<dynamic>> icon,
    VoidCallback? onTap, {
    bool isDestructive = false,
    Widget? trailing,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor =
        isDestructive
            ? const Color(0xFFD32F2F)
            : (isDark ? Colors.white : Colors.black87);
    final iconColor =
        isDestructive
            ? const Color(0xFFD32F2F)
            : (isDark ? Colors.grey[400]! : Colors.grey[600]!);

    return ListTile(
      leading: HugeIcon(icon: icon, color: iconColor),
      title: Text(
        title,
        style: TextStyle(
          color: titleColor,
          fontWeight: isDestructive ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      subtitle:
          subtitle.isNotEmpty
              ? Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                ),
              )
              : null,
      trailing: trailing ?? const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }

  Widget _buildSwitchTile(
    BuildContext context,
    String title,
    String subtitle,
    // Either a HugeIcons `List<List<dynamic>>` or a plain Material `IconData`.
    dynamic icon,
    bool value,
    Function(bool)? onChanged,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark ? Colors.grey[400] : Colors.grey[600];

    return ListTile(
      leading:
          icon is IconData
              ? Icon(icon, color: iconColor)
              : HugeIcon(icon: icon as List<List<dynamic>>, color: iconColor),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white : Colors.black87,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 13,
          color: isDark ? Colors.grey[400] : Colors.grey[600],
        ),
      ),
      trailing: _MoboToggle(value: value, onChanged: onChanged),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }

  Widget _buildAboutContent(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : Colors.black;
    final textSecondary = isDark ? Colors.grey[400] : Colors.grey[600];

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildActionTile(
            context,
            'Visit Website',
            'www.cybrosys.com',
            HugeIcons.strokeRoundedGlobe02,
            () => _launchUrl('https://www.cybrosys.com/'),
          ),
          _buildActionTile(
            context,
            'Contact Us',
            'info@cybrosys.com',
            HugeIcons.strokeRoundedMail01,
            () => _launchUrl('mailto:info@cybrosys.com'),
          ),
          _buildActionTile(
            context,
            'More Apps',
            'View our other apps',
            HugeIcons.strokeRoundedGridView,
            () {
              if (Platform.isIOS) {
                _launchUrl(
                  'https://apps.apple.com/us/developer/cybrosys-technologies/id1805306445',
                );
              } else if (Platform.isAndroid) {
                _launchUrl(
                  'https://play.google.com/store/apps/developer?id=Cybrosys',
                );
              }
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 16),
                Divider(color: isDark ? Colors.grey[800] : Colors.grey[200]),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    'Follow Us',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildSocialButton(
                      context,
                      'assets/facebook.png',
                      const Color(0xFF1877F2),
                      'Facebook',
                      () => _launchUrl(
                        'https://www.facebook.com/cybrosystechnologies',
                      ),
                    ),
                    _buildSocialButton(
                      context,
                      'assets/linkedin.png',
                      const Color(0xFF0077B5),
                      'LinkedIn',
                      () => _launchUrl(
                        'https://www.linkedin.com/company/cybrosys/',
                      ),
                    ),
                    _buildSocialButton(
                      context,
                      'assets/instagram.png',
                      const Color(0xFFE4405F),
                      'Instagram',
                      () =>
                          _launchUrl('https://www.instagram.com/cybrosystech/'),
                    ),
                    _buildSocialButton(
                      context,
                      'assets/youtube.png',
                      const Color(0xFFFF0000),
                      'YouTube',
                      () => _launchUrl(
                        'https://www.youtube.com/channel/UCKjWLm7iCyOYINVspCSanjg',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Center(
                  child: Text(
                    '© ${DateTime.now().year} Cybrosys Technologies',
                    style: TextStyle(fontSize: 12, color: textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSocialButton(
    BuildContext context,
    String imagePath,
    Color underlineColor,
    String label,
    VoidCallback onPressed,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onPressed,
          child: Container(
            width: 46,
            height: 46,
            padding: const EdgeInsets.all(12),
            child: Image.asset(
              imagePath,
              width: 24,
              height: 24,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) {
                // Fallback to icons if images are not available
                List<List<dynamic>> fallbackIcon;
                switch (label) {
                  case 'LinkedIn':
                    fallbackIcon = HugeIcons.strokeRoundedLinkedin01;
                    break;
                  case 'YouTube':
                    fallbackIcon = HugeIcons.strokeRoundedYoutube;
                    break;
                  case 'Instagram':
                    fallbackIcon = HugeIcons.strokeRoundedInstagram;
                    break;
                  case 'Facebook':
                    fallbackIcon = HugeIcons.strokeRoundedFacebook01;
                    break;
                  default:
                    fallbackIcon = HugeIcons.strokeRoundedGlobe02;
                }
                return HugeIcon(
                  icon: fallbackIcon,
                  size: 24,
                  color: underlineColor,
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: 48,
          height: 3,
          decoration: BoxDecoration(
            color: underlineColor,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
      ],
    );
  }

  Future<void> _showLogoutDialog(BuildContext context) async {
    final confirmed = await AppDialogs.showConfirm(
      context,
      title: 'Confirm Logout',
      message: 'Are you sure you want to log out? Your session will be ended.',
      confirmText: 'Log Out',
      cancelText: 'Cancel',
      isDestructive: true,
    );

    if (confirmed == true && context.mounted) {
      // Here you would implement the actual logout functionality
      // For now, just show a message and navigate back
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logout functionality would be implemented here'),
          backgroundColor: const Color(0xFFC03355),
        ),
      );
      Navigator.of(context).pop(); // Go back to previous screen
    }
  }
}

/// Brand toggle used on the Settings switches — same as the Mobo Events
/// app's `MoboToggle`: a 56×32 pill with a 24px thumb.
class _MoboToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _MoboToggle({required this.value, this.onChanged});

  static const Color _primary = Color(0xFFC03355);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Semantics(
      button: true,
      toggled: value,
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          width: 56,
          height: 32,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color:
                value
                    ? _primary
                    : (isDark
                        ? Colors.transparent
                        : _primary.withValues(alpha: 0.06)),
            border: Border.all(
              color: value ? _primary : (isDark ? Colors.grey[400]! : _primary),
              width: 2,
            ),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              width: 24,
              height: 24,
              margin: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? Colors.white : _primary,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
