import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../api/appearance.dart';
import '../api/entitlements.dart';
import '../api/project_store.dart';
import '../api/template_api.dart';
import '../api/template_store.dart';
import '../model/asset_record.dart';
import '../model/home_blocks.dart';
import '../model/template.dart';
import '../rendering/template_canvas.dart';
import '../theme.dart';
import '../widgets/category_block.dart';
import '../widgets/collection_chrome.dart';
import '../widgets/layer_ui.dart';
import '../widgets/template_folio.dart';
import '../widgets/template_meta.dart';
import 'catalog_screen.dart';
import 'projects_screen.dart';
import 'settings_screen.dart';
import 'template_preview_screen.dart';
import 'template_screen.dart';

export '../widgets/template_meta.dart' show aspectRatioOf;

class GalleryScreen extends StatefulWidget {
  /// Both are owned by `main()` in production; tests inject fakes.
  final EntitlementsService? entitlements;
  final TemplateStore? store;

  /// Threaded through preview/editor; tests inject a synchronous fake.
  final FontResolver fontResolver;

  /// The appearance choice (System / Light / Dark), handed to Settings.
  /// Null in tests: Settings then hides its Appearance section.
  final AppearanceController? appearance;

  const GalleryScreen({
    super.key,
    this.entitlements,
    this.store,
    this.fontResolver = googleFontsResolver,
    this.appearance,
  });

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  late final _entitlements = widget.entitlements ?? EntitlementsService();
  late final _store = widget.store ?? TemplateStore();
  // Handed to every editor session so it auto-saves as a project; the
  // projects themselves are listed on the Projects tab.
  final _projects = ProjectStore();
  late Future<IndexResult> _index;

  // Frames/stickers for the folios' live renders. A notifier: "See all" reads
  // it too, and may be open before the catalog lands.
  final _assets = ValueNotifier<List<AssetRecord>>(const []);

  // Bottom-bar destination: 0 Discover, 1 Projects. The create button in the
  // bar is an action, not a destination — it never lands here.
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _index = _store.loadIndex();
    _loadAssets();
  }

  @override
  void dispose() {
    _assets.dispose();
    super.dispose();
  }

  /// Best-effort, like the preview screen: offline (or on error) the folios
  /// simply render without catalog frames/stickers.
  Future<void> _loadAssets() async {
    try {
      final result = await _store.loadAssets();
      if (mounted) _assets.value = result.assets;
    } catch (_) {
      // Seeds only.
    }
  }

  /// Starts a fresh index load. "See all" refreshes through here as well, so
  /// the home underneath never shows an older collection.
  Future<IndexResult> _reload() {
    final next = _store.loadIndex();
    // Block body: an arrow closure would RETURN the assigned Future, which
    // setState forbids (and the assertion would abort the rebuild).
    setState(() {
      _index = next;
    });
    return next;
  }

  Future<void> _refresh() async {
    try {
      await _reload();
    } catch (_) {
      // The FutureBuilder renders the error state.
    }
  }

  Future<void> _openTemplate(TemplateSummary summary) async {
    // The loaded index rides along for the paywall's cover spread; a folio
    // is only tappable once _index resolved, so this await is immediate.
    var catalog = <TemplateSummary>[];
    try {
      catalog = (await _index).templates;
    } catch (_) {
      // No index, no spread — the paywall falls back to plain paper.
    }
    if (!mounted) return;
    // Always lands on the read-only preview — looking is free for everyone;
    // the premium gate sits on the preview's "Use this template" button.
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TemplatePreviewScreen(
          summary: summary,
          store: _store,
          entitlements: _entitlements,
          projects: _projects,
          fontResolver: widget.fontResolver,
          catalog: catalog,
        ),
      ),
    );
  }

  /// "See all", filtered to [category] (null = everything). [loaded] is the
  /// index already on screen, if any, so the grid shows at once.
  void _openCatalog({String? category, IndexResult? loaded}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CatalogScreen(
          index: _index,
          loaded: loaded,
          category: category,
          onReload: _reload,
          store: _store,
          entitlements: _entitlements,
          assets: _assets,
          fontResolver: widget.fontResolver,
          onOpen: _openTemplate,
          onProjects: () {
            Navigator.of(context).pop();
            setState(() => _tab = 1);
          },
        ),
      ),
    );
  }

  /// Create-from-scratch entry: pick a format, then open the editor on a
  /// blank draft — everything is built there with the bottom toolbar.
  Future<void> _createFromScratch() async {
    final canvas = await showLayerSheet<(String, double, double)>(
      context: context,
      titleWidget: SerifHeadline(
        roman: 'A blank ',
        italic: 'canvas',
        style: AppType.title(28),
      ),
      builder: (sheetContext) => const _BlankCanvasSheet(),
    );
    if (canvas == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TemplateScreen(
          draft: Template.blank(
            aspectRatio: canvas.$1,
            canvasWidth: canvas.$2,
            canvasHeight: canvas.$3,
          ),
          projects: _projects,
          fontResolver: widget.fontResolver,
          entitlements: _entitlements,
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    var catalog = <TemplateSummary>[];
    try {
      catalog = (await _index).templates;
    } catch (_) {
      // Settings works without the index; only its Pro cover goes plain.
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          entitlements: _entitlements,
          catalog: catalog,
          appearance: widget.appearance,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The switch rebuilds the destination on every visit, so the projects
    // tab always lists fresh saves.
    return Scaffold(
      bottomNavigationBar: _HomeBottomBar(
        current: _tab,
        onSelect: (i) => setState(() => _tab = i),
        onCreate: _createFromScratch,
      ),
      body: SafeArea(
        bottom: false,
        child: _tab == 1
            ? ProjectsList(
                store: _projects,
                fontResolver: widget.fontResolver,
                entitlements: _entitlements,
                onBrowseTemplates: () => setState(() => _tab = 0),
              )
            : _buildDiscover(),
      ),
    );
  }

  Widget _buildDiscover() {
    return FutureBuilder<IndexResult>(
      future: _index,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final failed = !loading && snapshot.hasError;
        final result = (loading || failed) ? null : snapshot.data!;

        if (failed) {
          // The exception itself is developer material — a socket error or a
          // status code tells the user nothing and reads as a broken app. It
          // goes to the log; the screen offers the one thing that can help.
          debugPrint('Template index failed: ${snapshot.error}');
        }

        return RefreshIndicator(
          onRefresh: _refresh,
          color: context.colors.ink,
          backgroundColor: context.colors.paper,
          // Rebuilds when a purchase lands so every "Pro" fades out in place,
          // and when the frames/stickers catalog arrives.
          child: ListenableBuilder(
            listenable: Listenable.merge([_entitlements.isPro, _assets]),
            builder: (context, _) => CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: _Masthead(
                    offline: result?.fromCache ?? false,
                    onBrowseAll: () => _openCatalog(loaded: result),
                    onSettings: _openSettings,
                  ),
                ),
                if (failed)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: OutOfReach(
                      onRetry: _refresh,
                      onProjects: () => setState(() => _tab = 1),
                    ),
                  )
                else ...[
                  const SliverToBoxAdapter(child: _Headline()),
                  if (result == null)
                    // Ghost folios where the real ones will land.
                    const SliverToBoxAdapter(child: _HomeSkeleton())
                  else
                    ..._collectionSlivers(result),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _collectionSlivers(IndexResult result) {
    final templates = result.templates;
    if (templates.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: CollectionEmpty('No templates published yet.'),
        ),
      ];
    }
    final ctx = FolioContext(
      store: _store,
      fontResolver: widget.fontResolver,
      catalog: _assets.value,
      isPro: _entitlements.isPro.value,
      onOpen: _openTemplate,
    );
    final featured = templates.first;
    final blocks = homeBlocks(templates);

    return [
      SliverToBoxAdapter(
        child: AppearFromBelow(
          key: ValueKey('featured-${featured.id}'),
          order: 0,
          child: _Featured(summary: featured, ctx: ctx),
        ),
      ),
      SliverList.builder(
        itemCount: blocks.length,
        itemBuilder: (context, i) {
          final block = blocks[i];
          return AppearFromBelow(
            key: ValueKey('block-${block.category}'),
            order: i + 1,
            child: Padding(
              padding: const EdgeInsets.only(top: 44),
              child: CategoryBlock(
                block: block,
                ctx: ctx,
                onSeeAll: () =>
                    _openCatalog(category: block.category, loaded: result),
              ),
            ),
          );
        },
      ),
      const SliverToBoxAdapter(child: _EndNote()),
    ];
  }
}

// ── Folio layouts ────────────────────────────────────────────────────────

/// The featured strip: eyebrow, the template's slides at 4:5-ish size paging
/// sideways (bleeding off the right edge), ticks, name and meta.
class _Featured extends StatelessWidget {
  final TemplateSummary summary;
  final FolioContext ctx;

  const _Featured({required this.summary, required this.ctx});

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final content = screen - 2 * AppSpace.margin;
    final aspect = aspectRatioOf(summary.aspectRatio);
    var slideW = content * 0.71;
    var slideH = slideW / aspect;
    // Tall formats would fill the screen; cap the height instead.
    final maxH = content * 1.12;
    if (slideH > maxH) {
      slideH = maxH;
      slideW = slideH * aspect;
    }
    // Whole device pixels: with a fractional width every seam lands mid-
    // pixel, both neighbours antialias it, and the background shows through
    // as a hairline between slides that should read as one image.
    slideW = snapToPixels(context, slideW);
    slideH = slideW / aspect;
    // Flush: a carousel is one continuous image, so neighbouring slides
    // touch and anything crossing a cut continues across it.
    const gap = 0.0;
    final viewport = screen - AppSpace.margin;

    return FolioShell(
      key: ValueKey('template-card-${summary.id}'),
      summary: summary,
      ctx: ctx,
      builder: (context, data, page, press) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 16),
            child: Row(
              children: [
                const Expanded(child: Eyebrow('N° 01 — Featured')),
                ProMark(visible: summary.premium && !ctx.isPro),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: AppSpace.margin),
            child: SizedBox(
              height: slideH,
              child: Hero(
                tag: 'template-${summary.id}',
                child: data == null
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          key: ValueKey('template-cover-${summary.id}'),
                          width: slideW,
                          child: staticThumb(summary),
                        ),
                      )
                    : _FeaturedPages(
                        coverKey: ValueKey('template-cover-${summary.id}'),
                        data: data,
                        ctx: ctx,
                        page: page,
                        press: press,
                        fraction: ((slideW + gap) / viewport).clamp(0.1, 1.0),
                        slideWidth: slideW,
                        gap: gap,
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: folioTicks(data, page),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: Text(summary.name, style: AppType.title(30))),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (summary.category != null)
                      Text(
                        summary.category!,
                        style: AppType.caption.copyWith(
                          color: context.colors.inkSoft,
                        ),
                      ),
                    Text(
                      metaLabel(summary.aspectRatio, data?.slideCount),
                      style: AppType.caption.copyWith(
                        color: context.colors.inkSoft,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FeaturedPages extends StatelessWidget {
  final Key coverKey;
  final FolioData data;
  final FolioContext ctx;
  final ValueNotifier<int> page;
  final Animation<double> press;
  final double fraction;
  final double slideWidth;
  final double gap;

  const _FeaturedPages({
    required this.coverKey,
    required this.data,
    required this.ctx,
    required this.page,
    required this.press,
    required this.fraction,
    required this.slideWidth,
    required this.gap,
  });

  @override
  Widget build(BuildContext context) {
    Widget slide(int i) => Padding(
      padding: EdgeInsets.only(right: gap),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          // The first slide stands for the cover (tests measure its aspect).
          key: i == 0 ? coverKey : null,
          width: slideWidth,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: context.colors.paperDeep,
                child: IgnorePointer(
                  child: Center(
                    child: SlideView(
                      document: data.document,
                      slideIndex: i,
                      fontResolver: ctx.fontResolver,
                      assetCatalog: data.catalog,
                      showTemplatePhotos: true,
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: press,
                  builder: (context, _) => ColoredBox(
                    color: context.colors.ink.withValues(
                      alpha: .06 * press.value,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (data.slideCount < 2) return slide(0);
    return _FractionPageView(
      fraction: fraction,
      count: data.slideCount,
      onPage: (i) => page.value = i,
      builder: slide,
    );
  }
}

/// A PageView whose pages are [fraction] of the viewport, left-aligned, so
/// the next slide peeks in from the right edge.
class _FractionPageView extends StatefulWidget {
  final double fraction;
  final int count;
  final ValueChanged<int> onPage;
  final Widget Function(int) builder;

  const _FractionPageView({
    required this.fraction,
    required this.count,
    required this.onPage,
    required this.builder,
  });

  @override
  State<_FractionPageView> createState() => _FractionPageViewState();
}

class _FractionPageViewState extends State<_FractionPageView> {
  late PageController _controller = PageController(
    viewportFraction: widget.fraction,
  );

  @override
  void didUpdateWidget(_FractionPageView old) {
    super.didUpdateWidget(old);
    if ((old.fraction - widget.fraction).abs() > 0.001) {
      final page = _controller.hasClients ? _controller.page?.round() ?? 0 : 0;
      _controller.dispose();
      _controller = PageController(
        viewportFraction: widget.fraction,
        initialPage: page,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    padEnds: false,
    itemCount: widget.count,
    onPageChanged: widget.onPage,
    itemBuilder: (context, i) => widget.builder(i),
  );
}

// ── Discover chrome ──────────────────────────────────────────────────────

class _Masthead extends StatelessWidget {
  final bool offline;
  final VoidCallback onBrowseAll;
  final VoidCallback onSettings;

  const _Masthead({
    required this.offline,
    required this.onBrowseAll,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Layer',
                  style: AppType.serif(26, italic: true, tracking: -.02),
                ),
              ),
              TextLink('Browse all', size: 13, onTap: onBrowseAll),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Symbols.settings, size: 24),
                tooltip: 'Settings',
                onPressed: onSettings,
              ),
            ],
          ),
          if (offline)
            const Padding(
              padding: EdgeInsets.only(top: 6, right: 12),
              child: OfflineNote(),
            ),
        ],
      ),
    );
  }
}

class _Headline extends StatelessWidget {
  const _Headline();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
        child: SerifHeadline(
          roman: 'Make something',
          italic: 'worth keeping.',
          breakLine: true,
          style: AppType.display,
        ),
      ),
      const Hairline(),
    ],
  );
}

class _EndNote extends StatelessWidget {
  const _EndNote();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 64, 20, 40),
    child: Column(
      children: [
        Text(
          "That's the collection.",
          textAlign: TextAlign.center,
          style: AppType.serif(22, italic: true),
        ),
        const SizedBox(height: 8),
        Text(
          'Pull down to check for new templates.',
          textAlign: TextAlign.center,
          style: AppType.bodyS.copyWith(color: context.colors.inkSoft),
        ),
      ],
    ),
  );
}

/// The home while the index loads: a featured ghost and two block ghosts,
/// each with its header and a pair of covers.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 40),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final pair = snapToPixels(context, (w - AppSpace.gutter) / 2);
        return Breathing(
          builder: (context, tone) {
            Widget ghost(double bw, double bh) =>
                Container(width: bw, height: bh, color: tone);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ghost(w * .45, 12),
                const SizedBox(height: 16),
                ghost(w * .71, w * .71 * 1.25),
                for (var i = 0; i < 2; i++) ...[
                  const SizedBox(height: 44),
                  const Hairline(),
                  const SizedBox(height: 16),
                  ghost(w * .4, 22),
                  const SizedBox(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      ghost(pair, pair / (4 / 5)),
                      const SizedBox(width: AppSpace.gutter),
                      ghost(pair, pair / (9 / 16)),
                    ],
                  ),
                ],
              ],
            );
          },
        );
      },
    ),
  );
}

// ── Navigation ───────────────────────────────────────────────────────────

/// The home's bottom bar: Discover and Projects flanking the create square.
/// Grid `1fr 72 1fr`; the active destination is ink with a short rouge rule
/// at the bar's top edge — the one rouge mark.
class _HomeBottomBar extends StatelessWidget {
  final int current;
  final ValueChanged<int> onSelect;
  final VoidCallback onCreate;

  const _HomeBottomBar({
    required this.current,
    required this.onSelect,
    required this.onCreate,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.paper,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              Expanded(
                child: _NavItem(
                  icon: Symbols.auto_stories,
                  label: 'Discover',
                  selected: current == 0,
                  onTap: () => onSelect(0),
                ),
              ),
              SizedBox(
                width: 72,
                child: Center(child: _CreateButton(onTap: onCreate)),
              ),
              Expanded(
                child: _NavItem(
                  icon: Symbols.photo_library,
                  label: 'Projects',
                  selected: current == 1,
                  onTap: () => onSelect(1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? context.colors.ink : context.colors.inkSoft;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 24,
                  weight: selected ? 300 : 200,
                  color: color,
                ),
                const SizedBox(height: 4),
                Text(label, style: AppType.navLabel(color: color)),
              ],
            ),
            if (selected)
              Positioned(
                top: 0,
                child: Container(
                  width: 18,
                  height: 2,
                  color: context.colors.rouge,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Create-from-scratch: the ink square in the middle of the bar.
class _CreateButton extends StatelessWidget {
  final VoidCallback onTap;

  const _CreateButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.ink,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 44,
          child: Icon(
            Symbols.add,
            size: 24,
            weight: 250,
            color: context.colors.onInk,
            semanticLabel: 'Create from scratch',
          ),
        ),
      ),
    );
  }
}

// ── Blank canvas sheet ───────────────────────────────────────────────────

class _BlankCanvasSheet extends StatefulWidget {
  const _BlankCanvasSheet();

  @override
  State<_BlankCanvasSheet> createState() => _BlankCanvasSheetState();
}

class _BlankCanvasSheetState extends State<_BlankCanvasSheet> {
  // (name, ratio, width, height, drawn frame size)
  static const _formats = [
    ('Story', '9:16', 1080.0, 1920.0, Size(72, 128)),
    ('Portrait', '4:5', 1080.0, 1350.0, Size(96, 120)),
    ('Square', '1:1', 1080.0, 1080.0, Size(100, 100)),
  ];

  int _selected = 1;

  @override
  Widget build(BuildContext context) {
    final chosen = _formats[_selected];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "Choose a format. You can add slides once you're in.",
          style: AppType.bodyS.copyWith(color: context.colors.inkSoft),
        ),
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < _formats.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: _formatOption(i)),
            ],
          ],
        ),
        const SizedBox(height: 28),
        PrimaryButton(
          label: 'Start with ${chosen.$1}',
          onPressed: () =>
              Navigator.of(context).pop((chosen.$2, chosen.$3, chosen.$4)),
        ),
      ],
    );
  }

  Widget _formatOption(int i) {
    final (name, ratio, w, h, frame) = _formats[i];
    final selected = i == _selected;
    final box = Container(
      width: frame.width,
      height: frame.height,
      decoration: BoxDecoration(
        color: selected ? Colors.transparent : context.colors.paperDeep,
        border: Border.all(color: context.colors.ink),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: '$name $ratio',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selected = i),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 140,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: selected
                      ? Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            border: Border.all(color: context.colors.ink),
                          ),
                          child: box,
                        )
                      : Padding(padding: const EdgeInsets.all(5), child: box),
                ),
              ),
            ),
            Hairline(color: context.colors.ink),
            const SizedBox(height: 10),
            Text(name, style: AppType.title(20)),
            const SizedBox(height: 4),
            Text(
              '$ratio · ${w.toInt()}×${h.toInt()}',
              style: AppType.caption.copyWith(color: context.colors.inkSoft),
            ),
          ],
        ),
      ),
    );
  }
}
