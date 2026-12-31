import 'package:flutter/material.dart';

import '../theme.dart';

/// The category index: Newsreader words with a superscript count, pinned
/// under the "See all" title. Bordered 1px ink on top, 1px rule beneath.
class CategoryIndexDelegate extends SliverPersistentHeaderDelegate {
  final int total;
  final List<String> categories;
  final Map<String, int> counts;
  final String? active;
  final ValueChanged<String?> onSelect;

  CategoryIndexDelegate({
    required this.total,
    required this.categories,
    required this.counts,
    required this.active,
    required this.onSelect,
  });

  static const double _height = 54;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  bool shouldRebuild(CategoryIndexDelegate old) => true;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.paper,
        border: Border(
          top: BorderSide(color: context.colors.ink),
          bottom: BorderSide(color: context.colors.rule),
        ),
      ),
      child: _CategoryRow(
        total: total,
        categories: categories,
        counts: counts,
        active: active,
        onSelect: onSelect,
      ),
    );
  }
}

class _CategoryRow extends StatefulWidget {
  final int total;
  final List<String> categories;
  final Map<String, int> counts;
  final String? active;
  final ValueChanged<String?> onSelect;

  const _CategoryRow({
    required this.total,
    required this.categories,
    required this.counts,
    required this.active,
    required this.onSelect,
  });

  @override
  State<_CategoryRow> createState() => _CategoryRowState();
}

class _CategoryRowState extends State<_CategoryRow> {
  final _activeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Arriving from a home block, the selected word may sit past the right
    // edge. Only this row scrolls: Scrollable.ensureVisible would move the
    // page as well.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final word = _activeKey.currentContext;
      if (!mounted || word == null) return;
      Scrollable.of(
        word,
      ).position.ensureVisible(word.findRenderObject()!, alignment: .5);
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget word(String label, int count, String? value) => _CategoryWord(
      key: value == widget.active ? _activeKey : null,
      label: label,
      count: count,
      selected: value == widget.active,
      onTap: () => widget.onSelect(value),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.margin),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          word('All', widget.total, null),
          for (final c in widget.categories) word(c, widget.counts[c] ?? 0, c),
        ],
      ),
    );
  }
}

class _CategoryWord extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryWord({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? context.colors.ink : context.colors.stone;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(right: 24),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Container(
              padding: const EdgeInsets.only(bottom: 9),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: selected ? context.colors.ink : Colors.transparent,
                  ),
                ),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: label),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.top,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 3),
                        child: Text(
                          '$count',
                          style: AppType.sans(
                            11,
                            color: selected
                                ? context.colors.rouge
                                : context.colors.stone,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                style: AppType.category.copyWith(color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
