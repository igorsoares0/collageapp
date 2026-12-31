import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/template_api.dart';
import '../api/template_store.dart';
import '../model/asset_record.dart';
import '../model/migrate_v4.dart';
import '../model/slot_content.dart';
import '../model/template.dart';
import '../rendering/template_canvas.dart';
import '../theme.dart';
import 'layer_ui.dart';
import 'template_meta.dart';

/// Template folios: the live covers Discover and "See all" are made of, and
/// what they share: loading, tap, Hero, ticks and caption.

/// What every folio on a screen needs from it.
class FolioContext {
  final TemplateStore store;
  final FontResolver fontResolver;
  final List<AssetRecord> catalog;
  final bool isPro;
  final ValueChanged<TemplateSummary> onOpen;

  const FolioContext({
    required this.store,
    required this.fontResolver,
    required this.catalog,
    required this.isPro,
    required this.onOpen,
  });
}

/// What a folio knows once its template has loaded from the prefetch cache.
class FolioData {
  final Template template;
  final Document document;
  final List<AssetRecord> catalog;

  const FolioData(this.template, this.document, this.catalog);

  int get slideCount => document.slideCount;
}

/// Loads a template once (from the prefetch cache — the collection never hits
/// the network per folio) and hands its document to [builder], together with
/// the folio's page index and its press animation.
///
/// Also owns the folio's tap: the image dims 6% and the caption rule draws
/// left to right over 160ms, then the preview opens.
class FolioShell extends StatefulWidget {
  final TemplateSummary summary;
  final FolioContext ctx;
  final Widget Function(
    BuildContext context,
    FolioData? data,
    ValueNotifier<int> page,
    Animation<double> press,
  )
  builder;

  const FolioShell({
    super.key,
    required this.summary,
    required this.ctx,
    required this.builder,
  });

  @override
  State<FolioShell> createState() => _FolioShellState();
}

class _FolioShellState extends State<FolioShell>
    with SingleTickerProviderStateMixin {
  late final Future<TemplateResult> _template = widget.ctx.store
      .loadTemplateCached(widget.summary.id);

  /// Ticks only — a page change repaints the ticks row, never the canvases.
  final _page = ValueNotifier<int>(0);

  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );

  bool _opening = false;

  @override
  void dispose() {
    _page.dispose();
    _press.dispose();
    super.dispose();
  }

  Future<void> _onTap() async {
    if (_opening) return;
    _opening = true;
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        await _press.forward(from: 0);
      }
      if (!mounted) return;
      widget.ctx.onOpen(widget.summary);
    } finally {
      _opening = false;
      // Undo the press once the preview has covered the folio.
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (mounted) _press.value = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.summary.name,
      child: GestureDetector(
        // Opaque: the whole folio (cover AND caption) opens the preview. The
        // cover's PageView keeps horizontal drags; taps reach here.
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        child: FutureBuilder<TemplateResult>(
          future: _template,
          builder: (context, snapshot) {
            final result = snapshot.data;
            FolioData? data;
            if (result != null) {
              // The published template folded into the continuous model, so
              // a panorama really spans slides instead of being echoed.
              final document = migrateToV4(
                result.template,
                const SlotContent(),
              ).document;
              data = FolioData(result.template, document, [
                ...widget.ctx.catalog,
                ...result.assets,
              ]);
            }
            return widget.builder(context, data, _page, _press);
          },
        ),
      ),
    );
  }
}

/// A folio's cover: the template's slides, swiping sideways, at the template's
/// own aspect, with the page edges behind and the press dim on top.
class FolioCover extends StatelessWidget {
  final TemplateSummary summary;
  final FolioContext ctx;
  final FolioData? data;
  final double width;
  final ValueNotifier<int> page;
  final Animation<double> press;

  const FolioCover({
    super.key,
    required this.summary,
    required this.ctx,
    required this.data,
    required this.width,
    required this.page,
    required this.press,
  });

  @override
  Widget build(BuildContext context) {
    final height = width / aspectRatioOf(summary.aspectRatio);
    return SizedBox(
      key: ValueKey('template-cover-${summary.id}'),
      width: width,
      height: height,
      child: PageEdges(
        slides: data?.slideCount ?? 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Shared with the preview's canvas: the cover flies into place.
            Hero(
              tag: 'template-${summary.id}',
              child: ColoredBox(
                color: context.colors.paperDeep,
                child: _artwork(),
              ),
            ),
            IgnorePointer(
              child: AnimatedBuilder(
                animation: press,
                builder: (context, _) => ColoredBox(
                  color: context.colors.ink.withValues(
                    alpha: 0.06 * press.value,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _artwork() {
    final d = data;
    if (d == null) return staticThumb(summary);
    if (d.slideCount < 2) {
      // The boundary is not decoration: a cover is expensive to paint and
      // never changes once built, so without it every folio repaints on
      // every frame of a scroll.
      return RepaintBoundary(
        child: Center(
          child: IgnorePointer(
            child: SlideView(
              document: d.document,
              slideIndex: 0,
              fontResolver: ctx.fontResolver,
              assetCatalog: d.catalog,
              showTemplatePhotos: true,
            ),
          ),
        ),
      );
    }
    return PageView.builder(
      itemCount: d.slideCount,
      onPageChanged: (i) => page.value = i,
      itemBuilder: (context, i) => Center(
        // Inert: the folio's GestureDetector keeps the tap, the PageView
        // keeps the horizontal drag.
        child: IgnorePointer(
          child: SlideView(
            document: d.document,
            slideIndex: i,
            fontResolver: ctx.fontResolver,
            assetCatalog: d.catalog,
            showTemplatePhotos: true,
          ),
        ),
      ),
    );
  }
}

Widget staticThumb(TemplateSummary summary) {
  final thumb = summary.thumbnailDataUrl;
  return thumb != null && thumb.contains(',')
      ? Image.memory(base64Decode(thumb.split(',').last), fit: BoxFit.cover)
      : const SizedBox.expand();
}

/// The caption's top rule: 1px ink, with a heavier stroke drawing left to
/// right while the folio is pressed.
class CaptionRule extends StatelessWidget {
  final Animation<double> press;

  const CaptionRule({super.key, required this.press});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      // Explicit: at rest the only unpositioned child is 0 wide, and the
      // stack would shrink to it and take the rule along.
      width: double.infinity,
      height: 2,
      child: AnimatedBuilder(
        animation: press,
        builder: (context, _) => Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Hairline(color: context.colors.ink),
            ),
            FractionallySizedBox(
              widthFactor: press.value,
              child: Container(height: 2, color: context.colors.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page ticks under a cover. They shrink to fit [maxWidth]: a long
/// carousel under a half-width cover has more ticks than room.
Widget folioTicks(
  FolioData? data,
  ValueNotifier<int> page, {
  double maxWidth = double.infinity,
}) {
  final n = data?.slideCount ?? 0;
  if (n < 2) return const SizedBox(height: 3);
  var width = 14.0;
  var gap = 4.0;
  if (n * (width + gap) - gap > maxWidth) {
    final pitch = maxWidth / n;
    gap = math.min(gap, pitch * .3);
    width = pitch - gap;
  }
  return ValueListenableBuilder<int>(
    valueListenable: page,
    builder: (context, p, _) =>
        Ticks(count: n, active: p, width: width, gap: gap),
  );
}

/// [value] rounded down to whole device pixels. A fractional cover width puts
/// every slide seam mid-pixel, and the background shows through as a hairline.
double snapToPixels(BuildContext context, double value) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  return (value * dpr).floorToDouble() / dpr;
}

// ── Cover and caption ────────────────────────────────────────────────────

const _kTicksGap = 10.0;
const _kTicksHeight = 3.0;
const _kRuleGap = 8.0;
const _kRuleHeight = 2.0;
const _kMetaGap = 7.0;
const _kNameGap = 4.0;
const _kMetaSize = 10.0;

TextStyle get _nameStyle => AppType.serif(17, height: 1.2);

/// A cover with its caption underneath, as the home blocks and the "See all"
/// grid show it: ticks, rule, format and slide count (with the Pro mark), name.
class TemplateFolio extends StatelessWidget {
  final TemplateSummary summary;
  final FolioContext ctx;
  final double width;

  const TemplateFolio({
    super.key,
    required this.summary,
    required this.ctx,
    required this.width,
  });

  /// What this folio measures at [width], caption included, without building
  /// it. The masonry grid places tiles with it.
  static double heightOf(
    BuildContext context,
    TemplateSummary summary,
    double width,
  ) {
    double textHeight(String text, TextStyle style, {int maxLines = 1}) {
      var effective = DefaultTextStyle.of(context).style.merge(style);
      if (MediaQuery.boldTextOf(context)) {
        effective = effective.copyWith(fontWeight: FontWeight.bold);
      }
      final painter = TextPainter(
        text: TextSpan(text: text, style: effective),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
        ellipsis: '\u2026',
      )..layout(maxWidth: width);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    return width / aspectRatioOf(summary.aspectRatio) +
        _kTicksGap +
        _kTicksHeight +
        _kRuleGap +
        _kRuleHeight +
        _kMetaGap +
        textHeight('0', AppType.eyebrow(size: _kMetaSize)) +
        _kNameGap +
        textHeight(summary.name, _nameStyle, maxLines: 2);
  }

  @override
  Widget build(BuildContext context) {
    return FolioShell(
      key: ValueKey('template-card-${summary.id}'),
      summary: summary,
      ctx: ctx,
      builder: (context, data, page, press) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            FolioCover(
              summary: summary,
              ctx: ctx,
              data: data,
              width: width,
              page: page,
              press: press,
            ),
            const SizedBox(height: _kTicksGap),
            folioTicks(data, page, maxWidth: width),
            const SizedBox(height: _kRuleGap),
            CaptionRule(press: press),
            const SizedBox(height: _kMetaGap),
            Row(
              children: [
                Expanded(
                  child: Eyebrow(
                    metaLabel(summary.aspectRatio, data?.slideCount),
                    size: _kMetaSize,
                    color: context.colors.inkSoft,
                    singleLine: true,
                  ),
                ),
                ProMark(
                  visible: summary.premium && !ctx.isPro,
                  size: _kMetaSize,
                ),
              ],
            ),
            const SizedBox(height: _kNameGap),
            Text(
              summary.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _nameStyle,
            ),
          ],
        ),
      ),
    );
  }
}
