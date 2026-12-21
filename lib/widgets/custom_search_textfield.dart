import 'package:flutter/material.dart';

import '../core/style.dart';

/// Search bar with a matching square filter button, styled exactly like the
/// Mobo Events app's `MoboSearchField`: two separate 48px surfaces, 10px
/// radius, soft shared drop shadow, and a brand-coloured focus ring on the
/// field only. The filter button is always shown (decorative without
/// [onFilterTap]) so the toolbar never changes shape.
class CustomSearchTextField extends StatefulWidget {
  final TextEditingController controller;
  final bool readOnly;
  final void Function(String)? onChanged;
  final VoidCallback? onFilterTap;
  final String? hintText;

  const CustomSearchTextField({
    super.key,
    required this.controller,
    required this.readOnly,
    this.onChanged,
    this.onFilterTap,
    this.hintText,
  });

  @override
  State<CustomSearchTextField> createState() => _CustomSearchTextFieldState();
}

class _CustomSearchTextFieldState extends State<CustomSearchTextField> {
  static const double _height = 48;
  static const double _radius = 10;

  /// Soft shadow, black @ 4%.
  static const List<BoxShadow> _shadow = [
    BoxShadow(
      color: Color(0x0A000000),
      offset: Offset(3, 11),
      blurRadius: 8.5,
      spreadRadius: -3,
    ),
  ];

  final FocusNode _focusNode = FocusNode();
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChange);
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(CustomSearchTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChange);
      widget.controller.addListener(_onControllerChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChange);
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _onControllerChange() {
    if (mounted) setState(() {});
  }

  void _onFocusChange() {
    if (mounted) setState(() => _hasFocus = _focusNode.hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: _buildField(isDark)),
        const SizedBox(width: 12),
        _buildFilterButton(isDark),
      ],
    );
  }

  Widget _buildField(bool isDark) {
    final hasText = widget.controller.text.isNotEmpty;
    final Color hint = isDark ? Colors.grey[400]! : Colors.grey[600]!;
    final Color fill = isDark ? Colors.grey[850]! : Colors.white;
    final Color restingBorder = isDark ? Colors.grey[700]! : Colors.transparent;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_radius),
        boxShadow: _shadow,
      ),
      child: SizedBox(
        height: _height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(_radius),
            border: Border.all(
              color: _hasFocus ? AppStyle.primaryColor : restingBorder,
              width: _hasFocus ? 2 : 1,
            ),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.readOnly ? null : _focusNode.requestFocus,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(width: 14),
                Icon(Icons.search, size: 22, color: hint),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focusNode,
                    readOnly: widget.readOnly,
                    onChanged: widget.onChanged,
                    textInputAction: TextInputAction.search,
                    cursorColor: AppStyle.primaryColor,
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF1E1E1E),
                      fontWeight: FontWeight.w400,
                      fontSize: 15,
                      letterSpacing: 0,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.hintText ?? 'Search...',
                      hintStyle: TextStyle(
                        color: hint,
                        fontWeight: FontWeight.w400,
                        fontSize: 15,
                        letterSpacing: 0,
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      isCollapsed: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                if (hasText)
                  IconButton(
                    icon: Icon(Icons.clear_rounded, color: hint, size: 18),
                    tooltip: 'Clear search',
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 40),
                    padding: EdgeInsets.zero,
                    onPressed: widget.readOnly
                        ? null
                        : () {
                            widget.controller.clear();
                            widget.onChanged?.call('');
                          },
                  ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterButton(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_radius),
        boxShadow: _shadow,
      ),
      child: Material(
        color: isDark ? Colors.grey[850] : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_radius),
          side: isDark
              ? BorderSide(color: Colors.grey[700]!)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: widget.readOnly ? null : widget.onFilterTap,
          borderRadius: BorderRadius.circular(_radius),
          child: SizedBox(
            width: _height,
            height: _height,
            child: Icon(
              Icons.filter_alt_outlined,
              size: 22,
              color: isDark ? Colors.white70 : const Color(0xFF5F5F5F),
            ),
          ),
        ),
      ),
    );
  }
}
