import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:provider/provider.dart';

import '../../style.dart';
import '../providers/company_provider.dart';
import 'mobo_checkbox.dart';

/// Compact company selector widget with dropdown/popover behavior.
///
/// Displays current company name (or loading/empty state).
/// Supports single company selection or multi-company allowed list (checkboxes).
///
/// Adapts UI:
/// • Desktop → popover dropdown positioned under button
/// • Mobile (<1000px) → bottom sheet
class CompanySelectorWidget extends StatelessWidget {
  final bool showMultiSelect;

  /// Called after successful company switch / allowed companies update.
  final VoidCallback? onCompanyChanged;

  const CompanySelectorWidget({
    super.key,
    this.showMultiSelect = false,
    this.onCompanyChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<CompanyProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading && provider.companies.isEmpty) {
          return _buildLoadingState(context);
        }

        if (provider.companies.isEmpty) {
          return _buildEmptyState(context);
        }

        return _buildCompactDropdown(context, provider);
      },
    );
  }

  Widget _buildLoadingState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(
                isDark ? Colors.white70 : Colors.black54,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Loading...',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // This can show up if CompanyProvider's very first initialize() call (at
    // raw app startup, before login) came up empty - nothing else retries it
    // automatically, so make this tappable to let the user recover instead
    // of it being a permanent dead end.
    return InkWell(
      onTap: () => context.read<CompanyProvider>().initialize(),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.apartment_rounded,
              size: 14,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
            const SizedBox(width: 8),
            Text(
              'No companies',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.refresh_rounded,
              size: 14,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactDropdown(BuildContext context, CompanyProvider provider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white70 : Colors.black87;
    final rawName = provider.selectedCompany?['name']?.toString() ?? 'Select Company';
    final displayName = formatCompanyName(rawName);

    return InkWell(
      onTap: () => _showDropdownMenu(context, provider),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.apartment_rounded, size: 16, color: textColor),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                displayName,
                style: TextStyle(
                  fontSize: 13,
                  color: textColor,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            if (provider.isLoading || provider.isSwitching) ...[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    isDark ? Colors.white60 : Colors.black45,
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Icon(Icons.keyboard_arrow_down_rounded, color: textColor, size: 18),
          ],
        ),
      ),
    );
  }

  /// Shows appropriate UI for selecting company:
  /// • Bottom sheet on small screens
  /// • Positioned popover on larger screens
  void _showDropdownMenu(BuildContext context, CompanyProvider provider) async {
    provider.initialize();
    final screenSize = MediaQuery.of(context).size;
    if (screenSize.width < 1000) {
      final isLandscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: isLandscape,
        backgroundColor: Colors.transparent,
        constraints:
            isLandscape ? const BoxConstraints(maxWidth: 560) : null,
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[900] : Colors.white,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              padding: const EdgeInsets.only(top: 8, bottom: 16),
              child: _CompanyDropdownContent(
                provider: provider,
                onCompanyChanged: onCompanyChanged,
                width: screenSize.width,
                maxHeight: 480,
              ),
            ),
          );
        },
      );
      return;
    }

    final RenderBox button = context.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;

    final buttonPosition = button.localToGlobal(Offset.zero, ancestor: overlay);
    final buttonSize = button.size;

    final double popoverWidth = math.min(360, screenSize.width - 24);
    final double left = math.max(
      12,
      math.min(buttonPosition.dx, screenSize.width - popoverWidth - 12),
    );
    final double top = math.max(
      8,
      math.min(
        buttonPosition.dy + buttonSize.height + 4,
        screenSize.height - 16 - 300,
      ),
    );
    final double popoverMaxHeight = math.min(350, screenSize.height - top - 12);

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: popoverWidth),
                  child: _CompanyDropdownContent(
                    provider: provider,
                    onCompanyChanged: onCompanyChanged,
                    width: popoverWidth,
                    maxHeight: popoverMaxHeight,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }

  /// Extracts name inside parentheses if present, otherwise returns full name.
  ///
  /// Example: "My Company (FR)" → "FR"
  String formatCompanyName(String name) {
    final match = RegExp(r'\(([^)]+)\)').firstMatch(name);
    return match != null ? match.group(1)! : name;
  }
}

/// Content of the company selection popover or bottom sheet.
class _CompanyDropdownContent extends StatefulWidget {
  final CompanyProvider provider;
  final VoidCallback? onCompanyChanged;
  final double? width;
  final double maxHeight;

  const _CompanyDropdownContent({
    required this.provider,
    this.onCompanyChanged,
    this.width,
    this.maxHeight = 350,
  });

  @override
  State<_CompanyDropdownContent> createState() => _CompanyDropdownContentState();
}

class _CompanyDropdownContentState extends State<_CompanyDropdownContent> {
  /// Height of the Reset/Confirm footer (12 + 48 + 16).
  static const double _footerHeight = 76;

  late int _tempSelectedCompanyId;
  late Set<int> _tempAllowedCompanyIds;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _tempSelectedCompanyId = widget.provider.selectedCompanyId ?? -1;
    _tempAllowedCompanyIds = widget.provider.selectedAllowedCompanyIds.toSet();
  }

  /// Applies temporary selection:
  /// • Switches active company if changed
  /// • Updates allowed companies list if changed
  /// • Calls [onCompanyChanged] callback if any real change occurred
  void _onConfirm() async {
    final noActiveChange = _tempSelectedCompanyId == widget.provider.selectedCompanyId;
    final noAllowedChange =
        _setEquals(_tempAllowedCompanyIds, widget.provider.selectedAllowedCompanyIds.toSet());
    if (noActiveChange && noAllowedChange) {
      if (mounted) Navigator.pop(context);
      return;
    }

    setState(() => _applying = true);
    bool changed = false;

    try {
      if (!noActiveChange) {
        await widget.provider.switchCompany(_tempSelectedCompanyId);
        changed = true;
      }

      if (!noAllowedChange) {
        await widget.provider.setAllowedCompanies(_tempAllowedCompanyIds.toList());
        changed = true;
      }

      if (changed) {
        widget.onCompanyChanged?.call();
      }
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        Navigator.pop(context);
      }
    }
  }

  bool _setEquals(Set<int> a, Set<int> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = AppStyle.primaryColor;

    Widget buildRow(int index) {
      final company = widget.provider.companies[index];
      final companyId = company['id'] as int;
      final companyName = company['name']?.toString() ?? '-';
      final isActive = companyId == _tempSelectedCompanyId;
      final isAllowed = _tempAllowedCompanyIds.contains(companyId);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Material(
          // The selected row is a brand tint in both themes.
          color: isActive
              ? primaryColor.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _applying
                ? null
                : () {
                    setState(() {
                      _tempSelectedCompanyId = companyId;

                      /// Odoo behavior: When you switch active company, it must be in allowed list
                      _tempAllowedCompanyIds.add(companyId);
                    });
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      companyName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isActive
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Sized as in mobo Billing's company sheet: a larger tick
                  // in a 28dp slot, kept a little in from the row's edge.
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: MoboCheckbox(
                      value: isAllowed,
                      onChanged: _applying
                          ? null
                          : (companyId == _tempSelectedCompanyId)
                          ? null
                          /// active company cannot be unchecked
                          : (val) {
                              setState(() {
                                if (val == true) {
                                  _tempAllowedCompanyIds.add(companyId);
                                } else {
                                  _tempAllowedCompanyIds.remove(companyId);
                                }
                              });
                            },
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final footer = Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton(
                onPressed: _applying
                    ? null
                    : () {
                        setState(() {
                          _tempSelectedCompanyId =
                              widget.provider.selectedCompanyId ?? -1;
                          _tempAllowedCompanyIds = widget
                              .provider
                              .selectedAllowedCompanyIds
                              .toSet();
                        });
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: primaryColor,
                  side: BorderSide(color: primaryColor, width: 1.2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: Text(
                  'Reset',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppStyle.primaryColor,
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: () {
                  final noActiveChange =
                      _tempSelectedCompanyId ==
                      widget.provider.selectedCompanyId;
                  final noAllowedChange = _setEquals(
                    _tempAllowedCompanyIds,
                    widget.provider.selectedAllowedCompanyIds.toSet(),
                  );
                  final disabled =
                      _applying ||
                      widget.provider.isSwitching ||
                      (noActiveChange && noAllowedChange);
                  if (!disabled) {
                    _onConfirm();
                  }
                },
                style: ElevatedButton.styleFrom(
                  elevation: 0,
                  backgroundColor: primaryColor,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: _applying
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Colors.white,
                              ),
                            ),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Applying...',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      )
                    : const Text(
                        'Confirm',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      width: widget.width ?? 280,
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2D2D2D) : Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
      // The footer stays pinned under the list — unless the window (a phone in
      // landscape with the keyboard up) leaves too little height for both, when
      // it scrolls with the list instead of being squeezed out.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pinFooter = constraints.maxHeight >= _footerHeight + 96;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              /// Error banner (if any)
              if (widget.provider.error != null)
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.red,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.provider.error!,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),

              /// Company list
              Flexible(
                child: pinFooter
                    ? ListView.builder(
                        key: Key("listview"),
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: widget.provider.companies.length,
                        itemBuilder: (context, index) => buildRow(index),
                      )
                    : ListView(
                        key: Key("listview"),
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        children: [
                          for (
                            var i = 0;
                            i < widget.provider.companies.length;
                            i++
                          )
                            buildRow(i),
                          footer,
                        ],
                      ),
              ),

              /// Action Buttons
              if (pinFooter) footer,
            ],
          );
        },
      ),
    );
  }
}
