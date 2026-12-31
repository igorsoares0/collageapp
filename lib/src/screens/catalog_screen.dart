import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api/entitlements.dart';
import '../api/template_api.dart';
import '../api/template_store.dart';
import '../model/asset_record.dart';
import '../model/home_blocks.dart';
import '../rendering/template_canvas.dart';
import '../theme.dart';
import '../widgets/category_index.dart';
import '../widgets/collection_chrome.dart';
import '../widgets/layer_ui.dart';
import '../widgets/masonry_grid.dart';
import '../widgets/template_folio.dart';
import '../widgets/template_meta.dart';

/// "See all": the whole collection, or one category of it, in a two-column
/// masonry grid with the category index pinned on top.
///
/// The index belongs to the home. This screen shows it and reloads it through
/// [onReload], so both always agree on what the collection is.
class CatalogScreen extends StatefulWidget {
  final Future<IndexResult> index;

  /// [index]'s value when the home already has it: no skeleton flash.
  final IndexResult? loaded;

  /// The category selected on arrival; null = all.
  final String? category;
  final Future<IndexResult> Function() onReload;
  final TemplateStore store;
  final EntitlementsService entitlements;
  final ValueListenable<List<AssetRecord>> assets;
  final FontResolver fontResolver;
  final ValueChanged<TemplateSummary> onOpen;
  final VoidCallback onProjects;

  const CatalogScreen({
    super.key,
    required this.index,
    this.loaded,
    this.category,
    required this.onReload,
    required this.store,
    required this.entitlements,
    required this.assets,
    required this.fontResolver,
    required this.onOpen,
    required this.onProjects,
  });

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final _scroll = ScrollController();
  late String? _category = widget.category;
  late IndexResult? _result = widget.loaded;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_result == null) _wait(widget.index);
    PaintingBinding.instance.systemFonts.addListener(_onFonts);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_onFonts);
    _scroll.dispose();
    super.dispose();
  }

  /// A typeface that lands late wraps the names differently, and the grid's
  /// tile heights are measured from them.
  void _onFonts() => setState(() {});

  Future<void> _wait(Future<IndexResult> index) async {
    try {
      final result = await index;
      if (mounted) setState(() => _result = result);
    } catch (e) {
      debugPrint('Template index failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _refresh() {
    setState(() {
      _result = null;
      _failed = false;
    });
    return _wait(widget.onReload());
  }

  void _select(String? category) {
    setState(() => _category = category);
    // The new section starts at its first template, under its own title.
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const LayerTopBar(),
      body: _CoverFlightsWhenSettled(
        child: SafeArea(
          top: false,
          bottom: false,
          child: RefreshIndicator(
            onRefresh: _refresh,
            color: context.colors.ink,
            backgroundColor: context.colors.paper,
            child: LayoutBuilder(
              builder: (context, constraints) => ListenableBuilder(
                // Rebuilds when a purchase lands, like the home.
                listenable: Listenable.merge([
                  widget.entitlements.isPro,
                  widget.assets,
                ]),
                builder: (context, _) => CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: _slivers(context, constraints.maxWidth),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _slivers(BuildContext context, double screen) {
    if (_failed) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: OutOfReach(onRetry: _refresh, onProjects: widget.onProjects),
        ),
      ];
    }
    final columnWidth = snapToPixels(
      context,
      (screen - 2 * AppSpace.margin - AppSpace.gutter) / 2,
    );
    final result = _result;
    if (result == null) {
      return [
        SliverToBoxAdapter(child: _Title(category: _category)),
        SliverToBoxAdapter(child: _CatalogSkeleton(columnWidth: columnWidth)),
      ];
    }

    final all = result.templates;
    final counts = categoryCounts(all);
    final categories = counts.keys.toList()
      ..sort((a, b) {
        if (a == kUncategorized) return 1;
        if (b == kUncategorized) return -1;
        return a.compareTo(b);
      });
    final visible = _category == null
        ? all
        : [
            for (final t in all)
              if (categoryOf(t) == _category) t,
          ];
    return [
      SliverToBoxAdapter(
        child: _Title(
          category: _category,
          count: visible.length,
          offline: result.fromCache,
        ),
      ),
      if (all.isNotEmpty)
        SliverPersistentHeader(
          pinned: true,
          delegate: CategoryIndexDelegate(
            total: all.length,
            categories: categories,
            counts: counts,
            active: _category,
            onSelect: _select,
          ),
        ),
      if (visible.isEmpty)
        SliverToBoxAdapter(
          child: CollectionEmpty(
            _category == null
                ? 'No templates published yet.'
                : 'No templates in this category yet.',
          ),
        )
      else
        _grid(context, visible, columnWidth),
    ];
  }

  Widget _grid(
    BuildContext context,
    List<TemplateSummary> templates,
    double columnWidth,
  ) {
    final ctx = FolioContext(
      store: widget.store,
      fontResolver: widget.fontResolver,
      catalog: widget.assets.value,
      isPro: widget.entitlements.isPro.value,
      onOpen: widget.onOpen,
    );
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        AppSpace.margin,
        // Room for the page edges, which rise above the covers.
        24,
        AppSpace.margin,
        40 + MediaQuery.paddingOf(context).bottom,
      ),
      sliver: SliverGrid(
        gridDelegate: MasonryGridDelegate(
          heights: [
            for (final t in templates)
              TemplateFolio.heightOf(context, t, columnWidth),
          ],
          columnWidth: columnWidth,
          columnGap: AppSpace.gutter,
          rowGap: 26,
        ),
        delegate: SliverChildBuilderDelegate(
          childCount: templates.length,
          (context, i) => AppearFromBelow(
            // Re-keyed per filter so switching sections replays the entrance.
            key: ValueKey('tile-${_category ?? ''}-${templates[i].id}'),
            // Only the first screenful is staggered; tiles met while
            // scrolling shouldn't wait.
            order: i < 6 ? i : 0,
            child: TemplateFolio(
              summary: templates[i],
              ctx: ctx,
              width: columnWidth,
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes part in Hero flights only while this route is at rest. The home shows
/// some of the same covers under the same tags, and without this they would all
/// fly between the two screens. Flights to and from the preview are unaffected:
/// this route doesn't move then.
class _CoverFlightsWhenSettled extends StatelessWidget {
  final Widget child;

  const _CoverFlightsWhenSettled({required this.child});

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    if (route == null || animation == null) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      // A route being measured for its flights is offstage for one frame, and
      // claims to be complete then.
      builder: (context, child) => HeroMode(
        enabled: animation.isCompleted && !route.offstage,
        child: child!,
      ),
    );
  }
}

class _Title extends StatelessWidget {
  final String? category;

  /// Null while loading.
  final int? count;
  final bool offline;

  const _Title({required this.category, this.count, this.offline = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text(category ?? 'Templates', style: AppType.title(42)),
            ),
            if (count != null) ...[
              const SizedBox(width: 12),
              Text(
                templatesLabel(count!),
                style: AppType.sans(13, color: context.colors.inkSoft),
              ),
            ],
          ],
        ),
        if (offline)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: OfflineNote(),
          ),
      ],
    ),
  );
}

/// Six ghosts in two ragged columns.
class _CatalogSkeleton extends StatelessWidget {
  final double columnWidth;

  const _CatalogSkeleton({required this.columnWidth});

  static const _aspects = [
    [4 / 5, 9 / 16, 1.0],
    [9 / 16, 1.0, 4 / 5],
  ];

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
    child: Breathing(
      builder: (context, tone) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (c, column) in _aspects.indexed) ...[
            if (c > 0) const SizedBox(width: AppSpace.gutter),
            Column(
              children: [
                for (final aspect in column)
                  Container(
                    width: columnWidth,
                    height: columnWidth / aspect,
                    margin: const EdgeInsets.only(bottom: 26),
                    color: tone,
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
