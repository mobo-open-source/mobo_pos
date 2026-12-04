import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import '../core/style.dart';
import 'pinned_footer_layout.dart';

/// Represents a single filter option (chip / radio choice).
class FilterOption {
  final String title;

  /// One line shown under the title in the Group By tab.
  final String? description;
  bool value;

  FilterOption({required this.title, required this.value, this.description});
}

/// Logical grouping of related filter options (e.g. "Status").
class FilterGroup {
  final String title;
  final List<FilterOption> options;

  FilterGroup({required this.title, required this.options});
}

/// Filter & Group By bottom sheet — pixel-matched to the Mobo Events app's
/// `showFilterGroupBySheet`: drag handle, title with a close button, a
/// segmented Filter/Group By tab bar, chip filter options with an "Active
/// Filters" summary, a radio Group By list (with a "None" option) and a pinned
/// Clear All / Apply footer.
class PremiumFilterBottomSheet extends StatefulWidget {
  final List<FilterGroup> filterGroups;
  final List<FilterGroup> groupByOptions;
  final Function(Map<String, dynamic>) onApply;
  final String title;
  final Color primaryColor;

  const PremiumFilterBottomSheet({
    super.key,
    required this.filterGroups,
    this.groupByOptions = const [],
    required this.onApply,
    this.title = 'Filters',
    this.primaryColor = AppStyle.primaryColor,
  });

  /// Convenience method to show the bottom sheet
  static void show({
    required BuildContext context,
    required List<FilterGroup> filterGroups,
    List<FilterGroup> groupByOptions = const [],
    required Function(Map<String, dynamic>) onApply,
    String title = 'Filters',
    Color primaryColor = AppStyle.primaryColor,
  }) {
    final size = MediaQuery.sizeOf(context);
    final short = size.height < 500;
    showModalBottomSheet(
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      context: context,
      constraints: BoxConstraints(
        minWidth: size.width,
        maxHeight: size.height * (short ? 1 : 0.85),
      ),
      builder:
          (context) => PremiumFilterBottomSheet(
            filterGroups: filterGroups,
            groupByOptions: groupByOptions,
            onApply: onApply,
            title: title,
            primaryColor: primaryColor,
          ),
    );
  }

  @override
  State<PremiumFilterBottomSheet> createState() =>
      _PremiumFilterBottomSheetState();
}

class _PremiumFilterBottomSheetState extends State<PremiumFilterBottomSheet>
    with SingleTickerProviderStateMixin {
  static const Color _dark = Color(0xFF101010);
  static const Color _darkSurface = Color(0xFF1E1E1E);
  static const Color _primary = AppStyle.primaryColor;

  late List<FilterGroup> _tempFilterGroups;
  late List<FilterGroup> _tempGroupByOptions;
  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
  )..addListener(_rebuild);

  @override
  void initState() {
    super.initState();
    List<FilterGroup> copy(List<FilterGroup> src) =>
        src
            .map(
              (g) => FilterGroup(
                title: g.title,
                options:
                    g.options
                        .map(
                          (o) => FilterOption(
                            title: o.title,
                            value: o.value,
                            description: o.description,
                          ),
                        )
                        .toList(),
              ),
            )
            .toList();
    _tempFilterGroups = copy(widget.filterGroups);
    _tempGroupByOptions = copy(widget.groupByOptions);
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_rebuild)
      ..dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Color _secondary(bool isDark) =>
      isDark ? Colors.grey[400]! : Colors.grey[600]!;

  Map<String, dynamic> _collectValues() {
    final result = <String, dynamic>{};
    for (final group in [..._tempFilterGroups, ..._tempGroupByOptions]) {
      final prefix = '${group.title.toLowerCase().replaceAll(' ', '_')}_';
      for (final option in group.options) {
        result['$prefix${option.title.toLowerCase().replaceAll(' ', '_')}'] =
            option.value;
      }
    }
    return result;
  }

  void _clearAll() {
    for (final group in [..._tempFilterGroups, ..._tempGroupByOptions]) {
      for (final option in group.options) {
        option.value = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final short = media.size.height < 500;
    final keyboard = media.viewInsets.bottom;
    final shortCap = (media.size.height - keyboard) * (keyboard > 0 ? 1 : 0.92);

    final content = PinnedFooterLayout(
      expandBody: !short,
      crossAxisAlignment: CrossAxisAlignment.start,
      scrollAllBelow: short ? 140 : 280,
      header: _header(isDark, short),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child:
            _tabController.index == 0
                ? KeyedSubtree(
                  key: const ValueKey('filter'),
                  child: _filterTab(isDark, short),
                )
                : KeyedSubtree(
                  key: const ValueKey('groupBy'),
                  child: _groupByTab(isDark),
                ),
      ),
      footer: _footer(isDark, short),
    );

    // The events app sets Manrope app-wide; apply it to the whole sheet.
    final base = Theme.of(context);
    return Theme(
      data: base.copyWith(
        textTheme: GoogleFonts.manropeTextTheme(base.textTheme),
        primaryTextTheme: GoogleFonts.manropeTextTheme(base.primaryTextTheme),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontFamily: GoogleFonts.manrope().fontFamily),
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: short ? shortCap : double.infinity,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? _darkSurface : Colors.grey[50],
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child:
                  short
                      ? SafeArea(
                        top: false,
                        bottom: false,
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 640),
                            child: content,
                          ),
                        ),
                      )
                      : content,
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ header

  Widget _header(bool isDark, bool short) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: EdgeInsets.only(top: short ? 6 : 12, bottom: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[700] : Colors.grey[300],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title == 'Filters' ? 'Filter & Group By' : widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : _dark,
                ),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedCancel01,
                color: isDark ? Colors.white : _dark,
              ),
            ),
          ],
        ),
        SizedBox(height: short ? 4 : 8),
        _tabBar(isDark),
      ],
    );
  }

  Widget _tabBar(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.grey[100],
        borderRadius: BorderRadius.circular(12),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          color: _primary,
          borderRadius: BorderRadius.circular(10),
        ),
        indicatorPadding: const EdgeInsets.all(4),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        labelColor: Colors.white,
        unselectedLabelColor: isDark ? Colors.grey[400] : Colors.grey[600],
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        tabs: const [
          Tab(height: 48, text: 'Filter'),
          Tab(height: 48, text: 'Group By'),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- filter tab

  Widget _sectionTitle(
    String text,
    bool isDark, {
    Color? color,
    double top = 24,
  }) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: color ?? _secondary(isDark),
        ),
      ),
    );
  }

  Widget _filterTab(bool isDark, bool short) {
    final active = <FilterOption>[
      for (final g in _tempFilterGroups) ...g.options.where((o) => o.value),
    ];
    final firstTop = short ? 8.0 : 16.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (active.isNotEmpty) ...[
          _sectionTitle(
            'Active Filters',
            isDark,
            color: _primary,
            top: firstTop,
          ),
          _activeList(active, isDark),
        ],
        for (var g = 0; g < _tempFilterGroups.length; g++) ...[
          _sectionTitle(
            _tempFilterGroups[g].title,
            isDark,
            top: (g == 0 && active.isEmpty) ? firstTop : 24,
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in _tempFilterGroups[g].options)
                _optionChip(option, isDark),
            ],
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _optionChip(FilterOption option, bool isDark) {
    final Color fill;
    final Color outline;
    final Color text;
    if (option.value) {
      fill = _primary;
      outline = _primary;
      text = Colors.white;
    } else if (isDark) {
      fill = Colors.grey[700]!;
      outline = Colors.grey[600]!;
      text = Colors.white;
    } else {
      fill = Color.alphaBlend(const Color(0x14C03355), Colors.white);
      outline = Colors.grey[300]!;
      text = Colors.black87;
    }

    return GestureDetector(
      onTap: () => setState(() => option.value = !option.value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 11),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: outline),
        ),
        child: Text(
          option.title,
          style: TextStyle(
            color: text,
            fontSize: 13,
            fontWeight:
                option.value || isDark ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  Widget _activeList(List<FilterOption> active, bool isDark) {
    final fill =
        isDark
            ? Color.alphaBlend(_primary.withValues(alpha: 0.3), _darkSurface)
            : Color.alphaBlend(const Color(0x14C03355), Colors.white);
    final outline =
        isDark
            ? _primary.withValues(alpha: 0.6)
            : _primary.withValues(alpha: 0.3);
    final text =
        isDark
            ? HSLColor.fromColor(_primary).withLightness(0.62).toColor()
            : _primary;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children:
          active.map((option) {
            return GestureDetector(
              onTap: () => setState(() => option.value = false),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: outline, width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      option.title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: text,
                      ),
                    ),
                    const SizedBox(width: 6),
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedMultiplicationSign,
                      color: text,
                      size: 14,
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
    );
  }

  // ------------------------------------------------------------ group-by tab

  Widget _groupByTab(bool isDark) {
    final divider = isDark ? Colors.grey[700] : Colors.grey[300];
    final noneSelected = _tempGroupByOptions.every(
      (g) => g.options.every((o) => !o.value),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Text(
          'Group by',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.grey[200] : Colors.grey[800],
          ),
        ),
        const SizedBox(height: 20),
        _groupOption(
          title: 'None',
          description: 'Display as a simple list',
          selected: noneSelected,
          isDark: isDark,
          onTap: () => setState(_clearGroupBy),
        ),
        const SizedBox(height: 10),
        Divider(height: 1, thickness: 1, color: divider),
        const SizedBox(height: 10),
        for (final group in _tempGroupByOptions)
          for (final option in group.options)
            _groupOption(
              title: option.title,
              description: option.description,
              selected: option.value,
              isDark: isDark,
              onTap:
                  () => setState(() {
                    _clearGroupBy();
                    option.value = true;
                  }),
            ),
        const SizedBox(height: 20),
      ],
    );
  }

  void _clearGroupBy() {
    for (final g in _tempGroupByOptions) {
      for (final o in g.options) {
        o.value = false;
      }
    }
  }

  Widget _groupOption({
    required String title,
    required String? description,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            children: [
              _radioMark(selected, isDark),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: 12,
                          color: _secondary(isDark),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _radioMark(bool selected, bool isDark) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeInOut,
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? _primary : _secondary(isDark),
          width: selected ? 2 : 1.5,
        ),
      ),
      child: AnimatedScale(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeInOut,
        scale: selected ? 1 : 0,
        child: Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: _primary,
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ footer

  Widget _footer(bool isDark, bool short) {
    const label = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    const minSize = Size(0, 48);
    const pad = EdgeInsets.symmetric(horizontal: 20, vertical: 12);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          thickness: 1,
          color: isDark ? Colors.grey[800] : Colors.grey.shade200,
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: short ? 8 : 16),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () {
                      setState(_clearAll);
                      Navigator.pop(context);
                      widget.onApply(_collectValues());
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _primary,
                      backgroundColor: Colors.transparent,
                      minimumSize: minSize,
                      padding: pad,
                      side: const BorderSide(color: _primary, width: 1.5),
                      shape: shape,
                    ),
                    child: const Text('Clear All', maxLines: 1, style: label),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onApply(_collectValues());
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      minimumSize: minSize,
                      padding: pad,
                      shape: shape,
                    ),
                    child: const Text('Apply', maxLines: 1, style: label),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: short ? 4 : 16),
      ],
    );
  }
}
