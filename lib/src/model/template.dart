import 'dart:math' as math;
import 'dart:ui';

import 'fill.dart';
import 'text_look.dart';

/// Highest template schema this renderer understands. Templates above this
/// are filtered out during sync instead of being rendered incorrectly.
/// Mirror of CURRENT_SCHEMA_VERSION in the editor (lib/template/types.ts).
/// v2 added multi-panel ("panels"); v3 added the grid layer ("type":"grid").
const int kSupportedSchemaVersion = 3;

/// Templates whose `requires` lists only these may use schemaVersion 5.
///
/// 5 is the same format as 1–3 plus the features named in `requires`, so a new
/// feature only adds an id here. 4 is not in between: it is the continuous
/// format ([Document]), which is not read from the API yet.
/// Mirror of KNOWN_FEATURES in the editor (lib/template/types.ts).
const Set<String> kSupportedFeatures = {'textEffects'};

/// Whether this renderer can draw a template that declares these.
bool isTemplateSupported(int schemaVersion, List<String> requires) =>
    schemaVersion <= kSupportedSchemaVersion ||
    (schemaVersion == 5 && requires.every(kSupportedFeatures.contains));

/// One slide of a carousel template: its own background and layer stack. All
/// panels share the template's canvas size. Classic single-canvas templates
/// (v1) are read as a one-panel list.
class Panel {
  final String id;
  final Color backgroundColor;

  /// Painted instead of [backgroundColor], which stays as what a renderer that
  /// doesn't know gradients falls back to.
  final BackgroundGradient? backgroundGradient;
  final List<Layer> layers;

  const Panel({
    required this.id,
    required this.backgroundColor,
    this.backgroundGradient,
    required this.layers,
  });

  factory Panel.fromJson(Map<String, dynamic> json) {
    final bg = json['backgroundColor'];
    return Panel(
      id: json['id'] as String,
      backgroundColor: bg is String
          ? parseHexColor(bg)
          : const Color(0xFFFFFFFF),
      backgroundGradient: BackgroundGradient.fromJson(
        json['backgroundGradient'],
      ),
      layers: _parseLayers(json['layers']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'backgroundColor': colorToHex(backgroundColor),
    if (backgroundGradient != null)
      'backgroundGradient': backgroundGradient!.toJson(),
    'layers': [for (final l in layers) l.toJson()],
  };

  /// Slot ids of this panel's layers that accept user content, in stack order.
  /// A grid contributes one slot per cell (each cell is a fillable photo slot).
  List<String> get slotIds => [
    for (final layer in layers)
      ...switch (layer) {
        ImageLayer l => [l.slotId],
        TextLayer l => [l.slotId],
        GridLayer l => [for (final c in l.cells) c.slotId],
        _ => const <String>[],
      },
  ];
}

List<Layer> _parseLayers(dynamic value) => (value as List<dynamic>)
    .map((l) => Layer.fromJson(l as Map<String, dynamic>))
    .whereType<Layer>()
    .toList();

/// Template JSON contract — see "Collage Studio - Product & Architecture
/// Specification.md" §5–13. Templates are data; this app only interprets them.
class Template {
  final String id;
  final int schemaVersion;
  final int version;
  final String name;
  final String aspectRatio;
  final double canvasWidth;
  final double canvasHeight;

  /// One or more panels (carousel slides). Always non-empty.
  final List<Panel> panels;

  const Template({
    required this.id,
    required this.schemaVersion,
    required this.version,
    required this.name,
    required this.aspectRatio,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.panels,
  });

  /// An empty single-panel document for the create-from-scratch flow: no
  /// layers, white background, latest schema. Everything the user builds on it
  /// rides in SlotContent overrides (added layers/panels), exactly like edits
  /// to a published template.
  factory Template.blank({
    String aspectRatio = '9:16',
    double canvasWidth = 1080,
    double canvasHeight = 1920,
  }) => Template(
    id: 'draft',
    schemaVersion: kSupportedSchemaVersion,
    version: 1,
    name: 'New collage',
    aspectRatio: aspectRatio,
    canvasWidth: canvasWidth,
    canvasHeight: canvasHeight,
    panels: const [
      Panel(id: 'panel_1', backgroundColor: Color(0xFFFFFFFF), layers: []),
    ],
  );

  factory Template.fromJson(Map<String, dynamic> json) {
    final canvas = json['canvas'] as Map<String, dynamic>;
    final panelsJson = json['panels'];
    final List<Panel> panels;
    if (panelsJson is List) {
      // v2 multi-panel.
      panels = panelsJson
          .map((p) => Panel.fromJson(p as Map<String, dynamic>))
          .toList();
    } else {
      // Classic v1: the single canvas becomes one panel.
      final bg = canvas['backgroundColor'];
      panels = [
        Panel(
          id: 'panel_0',
          backgroundColor: bg is String
              ? parseHexColor(bg)
              : const Color(0xFFFFFFFF),
          backgroundGradient: BackgroundGradient.fromJson(
            canvas['backgroundGradient'],
          ),
          layers: _parseLayers(json['layers']),
        ),
      ];
    }
    return Template(
      id: json['id'] as String,
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      version: (json['version'] as num).toInt(),
      name: json['name'] as String,
      aspectRatio: json['aspectRatio'] as String,
      canvasWidth: (canvas['width'] as num).toDouble(),
      canvasHeight: (canvas['height'] as num).toDouble(),
      panels: panels,
    );
  }

  /// Inverse of [fromJson], always in the multi-panel (v2+) shape — v1
  /// templates never round-trip through here (the app doesn't author them).
  Map<String, dynamic> toJson() => {
    'id': id,
    'schemaVersion': schemaVersion,
    'version': version,
    'name': name,
    'aspectRatio': aspectRatio,
    'canvas': {'width': canvasWidth, 'height': canvasHeight},
    'panels': [for (final p in panels) p.toJson()],
  };

  /// All layers across every panel — convenient for slotId-based lookups
  /// (slotIds are unique across the whole template).
  List<Layer> get layers => [for (final p in panels) ...p.layers];

  /// Slot ids of layers that accept user content, across all panels.
  List<String> get slotIds => [for (final p in panels) ...p.slotIds];
}

/// v4: the continuous canvas (Modelo B). See docs/model-b-migration.md.
///
/// STATUS: model only. Nothing reads this yet — [kSupportedSchemaVersion] is
/// deliberately still 3, so a v4 template is filtered out during sync rather
/// than half-rendered. The dual v3/v4 read path lands in the next phase, once
/// the renderer can actually draw a continuous canvas.
///
/// Instead of N independent [Panel]s, one canvas [slideCount] slides wide with
/// every layer in a SINGLE coordinate system (x from 0 to [contentWidth]).
/// Slides are just cut lines; the slicing happens at export. This is a SUPERSET
/// of the panel model: independent slides are the degenerate case where no
/// layer crosses a cut, and a panorama is one layer whose x spans several.
///
/// Mirror of ContinuousTemplate in the editor (lib/template/types.ts).
class Document {
  final String id;
  final int schemaVersion;
  final int version;
  final String name;
  final String aspectRatio;

  final double slideWidth;
  final double slideHeight;
  final int slideCount;

  /// Space BETWEEN slides; 0 for a seamless carousel.
  final double gutter;

  /// The one naturally per-slide datum. Length == [slideCount].
  final List<Color> slideBackgrounds;

  /// Each slide's gradient, painted instead of its colour; null = solid. As
  /// long as [slideBackgrounds], or shorter when the rest are all solid.
  final List<BackgroundGradient?> slideGradients;

  /// One gradient across the whole document, over every slide's own background
  /// (which stays put, for when this is turned off).
  final BackgroundGradient? spanGradient;

  /// Continuous coordinates: 0 .. [contentWidth]. No layer carries a slide
  /// index — see slide_aware.dart, where that is derived from geometry.
  final List<Layer> layers;

  const Document({
    required this.id,
    required this.schemaVersion,
    required this.version,
    required this.name,
    required this.aspectRatio,
    required this.slideWidth,
    required this.slideHeight,
    required this.slideCount,
    required this.gutter,
    required this.slideBackgrounds,
    this.slideGradients = const [],
    this.spanGradient,
    required this.layers,
  });

  /// Total width: N slides plus the N-1 gutters BETWEEN them (no outer gutter).
  double get contentWidth =>
      slideCount * slideWidth + math.max(0, slideCount - 1) * gutter;

  /// The region slide [i] occupies in continuous space — the export crop rect
  /// and the editor's cut guides both come from here.
  Rect slideRect(int i) =>
      Rect.fromLTWH(i * (slideWidth + gutter), 0, slideWidth, slideHeight);

  /// Background of slide [i], white when the list is short (defensive: a
  /// malformed template must not crash the renderer).
  Color backgroundFor(int i) => i >= 0 && i < slideBackgrounds.length
      ? slideBackgrounds[i]
      : const Color(0xFFFFFFFF);

  /// Slide [i]'s OWN gradient, whether or not [spanGradient] hides it.
  BackgroundGradient? gradientFor(int i) =>
      i >= 0 && i < slideGradients.length ? slideGradients[i] : null;

  /// The whole document, gutters included: what [spanGradient] fills.
  Rect get bounds => Rect.fromLTWH(0, 0, contentWidth, slideHeight);

  /// What shows at the centre of slide [i], whichever background paints it.
  Color backdropAt(int i) {
    final slide = slideRect(i);
    if (spanGradient case final span?) {
      return span.colorAt(slide.center, bounds);
    }
    return gradientFor(i)?.colorAt(slide.center, slide) ?? backgroundFor(i);
  }

  factory Document.fromJson(Map<String, dynamic> json) {
    final canvas = json['canvas'] as Map<String, dynamic>;
    final backgrounds = json['slideBackgrounds'];
    final gradients = json['slideGradients'];
    return Document(
      id: json['id'] as String,
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 4,
      version: (json['version'] as num).toInt(),
      name: json['name'] as String,
      aspectRatio: json['aspectRatio'] as String,
      slideWidth: (canvas['slideWidth'] as num).toDouble(),
      slideHeight: (canvas['slideHeight'] as num).toDouble(),
      slideCount: (canvas['slideCount'] as num).toInt(),
      gutter: (canvas['gutter'] as num?)?.toDouble() ?? 0,
      slideBackgrounds: backgrounds is List
          ? [
              for (final b in backgrounds)
                b is String ? parseHexColor(b) : const Color(0xFFFFFFFF),
            ]
          : const [],
      slideGradients: gradients is List
          ? [for (final g in gradients) BackgroundGradient.fromJson(g)]
          : const [],
      spanGradient: BackgroundGradient.fromJson(json['spanGradient']),
      layers: _parseLayers(json['layers']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'schemaVersion': schemaVersion,
    'version': version,
    'name': name,
    'aspectRatio': aspectRatio,
    'canvas': {
      'slideWidth': slideWidth,
      'slideHeight': slideHeight,
      'slideCount': slideCount,
      'gutter': gutter,
    },
    'slideBackgrounds': [for (final c in slideBackgrounds) colorToHex(c)],
    if (slideGradients.any((g) => g != null))
      'slideGradients': [for (final g in slideGradients) g?.toJson()],
    if (spanGradient != null) 'spanGradient': spanGradient!.toJson(),
    'layers': [for (final l in layers) l.toJson()],
  };

  /// Slot ids that accept user content, in stack order. A grid contributes one
  /// slot per cell, exactly as in the panel model.
  List<String> get slotIds => [
    for (final layer in layers)
      ...switch (layer) {
        ImageLayer l => [l.slotId],
        TextLayer l => [l.slotId],
        GridLayer l => [for (final c in l.cells) c.slotId],
        _ => const <String>[],
      },
  ];
}

sealed class Layer {
  final String id;

  /// Editor-side flag, but respected here so the render matches what the
  /// designer saw when publishing (WYSIWYG between editor and app).
  final bool hidden;

  const Layer({required this.id, required this.hidden});

  /// The editor-schema JSON for this layer — exact inverse of [fromJson].
  Map<String, dynamic> toJson();

  /// Returns null for unknown layer types (defensive; the schemaVersion gate
  /// should prevent this, but a skipped layer beats a crash).
  static Layer? fromJson(Map<String, dynamic> json) {
    final editor = json['editor'] as Map<String, dynamic>?;
    final hidden = editor?['hidden'] == true;
    switch (json['type']) {
      case 'image':
        return ImageLayer(
          id: json['id'] as String,
          hidden: hidden,
          slotId: json['slotId'] as String,
          x: (json['x'] as num).toDouble(),
          y: (json['y'] as num).toDouble(),
          width: (json['width'] as num).toDouble(),
          height: (json['height'] as num).toDouble(),
          rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
          opacity: (json['opacity'] as num?)?.toDouble() ?? 1,
          borderRadius: (json['borderRadius'] as num?)?.toDouble() ?? 0,
          frameAssetId: json['frameAssetId'] as String?,
          imageAssetId: json['imageAssetId'] as String?,
        );
      case 'text':
        final look = TextLook.fromJson(json);
        return TextLayer(
          id: json['id'] as String,
          hidden: hidden,
          slotId: json['slotId'] as String,
          x: (json['x'] as num).toDouble(),
          y: (json['y'] as num).toDouble(),
          width: (json['width'] as num).toDouble(),
          fontFamily: json['fontFamily'] as String,
          fontSize: (json['fontSize'] as num).toDouble(),
          fontWeight: (json['fontWeight'] as num).toInt(),
          color: parseHexColor(json['color'] as String),
          alignment: json['alignment'] as String,
          letterSpacing: look.letterSpacing,
          lineHeight: look.lineHeight,
          stroke: look.stroke,
          shadow: look.shadow,
          background: look.background,
        );
      case 'shape':
        return ShapeLayer(
          id: json['id'] as String,
          hidden: hidden,
          x: (json['x'] as num).toDouble(),
          y: (json['y'] as num).toDouble(),
          width: (json['width'] as num).toDouble(),
          height: (json['height'] as num).toDouble(),
          fill: parseHexColor(json['fill'] as String),
        );
      case 'sticker':
        return StickerLayer(
          id: json['id'] as String,
          hidden: hidden,
          assetId: json['assetId'] as String,
          x: (json['x'] as num).toDouble(),
          y: (json['y'] as num).toDouble(),
          width: (json['width'] as num).toDouble(),
          height: (json['height'] as num).toDouble(),
        );
      case 'grid':
        final gutterColor = json['gutterColor'];
        return GridLayer(
          id: json['id'] as String,
          hidden: hidden,
          x: (json['x'] as num).toDouble(),
          y: (json['y'] as num).toDouble(),
          width: (json['width'] as num).toDouble(),
          height: (json['height'] as num).toDouble(),
          rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
          cols: (json['cols'] as num).toInt(),
          rows: (json['rows'] as num).toInt(),
          colFractions: _doubleList(json['colFractions']),
          rowFractions: _doubleList(json['rowFractions']),
          gutter: (json['gutter'] as num?)?.toDouble() ?? 0,
          cornerRadius: (json['cornerRadius'] as num?)?.toDouble() ?? 0,
          gutterColor: gutterColor is String
              ? parseHexColor(gutterColor)
              : null,
          cells: (json['cells'] as List<dynamic>)
              .map((c) => GridCell.fromJson(c as Map<String, dynamic>))
              .toList(),
        );
      default:
        return null;
    }
  }
}

class ImageLayer extends Layer {
  final String slotId;
  final double x, y, width, height, rotation, opacity, borderRadius;

  /// Optional decorative frame (polaroid, etc.) painted over the user's photo;
  /// null = bare photo. Resolved against the frame catalog at render time.
  final String? frameAssetId;

  /// Optional designer-placed sample photo (a "photo" asset delivered with the
  /// template). Shown only where the canvas opts in (the preview) — the editor
  /// keeps the placeholder so the user's own photo is the content.
  final String? imageAssetId;

  const ImageLayer({
    required super.id,
    required super.hidden,
    required this.slotId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
    required this.opacity,
    required this.borderRadius,
    this.frameAssetId,
    this.imageAssetId,
  });

  @override
  Map<String, dynamic> toJson() => {
    'type': 'image',
    'id': id,
    'editor': {'hidden': hidden},
    'slotId': slotId,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'rotation': rotation,
    'opacity': opacity,
    'borderRadius': borderRadius,
    if (frameAssetId != null) 'frameAssetId': frameAssetId,
    if (imageAssetId != null) 'imageAssetId': imageAssetId,
  };
}

class TextLayer extends Layer {
  final String slotId;
  final double x, y, width, fontSize;
  final String fontFamily;
  final int fontWeight;
  final Color color;
  final String alignment;

  /// The optional effects, all in em and all absent on a plain text. Read them
  /// together through [TextLook.fromLayer]; a user override (SlotContent.looks)
  /// replaces the five at once.
  final double letterSpacing;
  final double? lineHeight;
  final TextStroke? stroke;
  final TextShadowSpec? shadow;
  final TextBackground? background;

  const TextLayer({
    required super.id,
    required super.hidden,
    required this.slotId,
    required this.x,
    required this.y,
    required this.width,
    required this.fontFamily,
    required this.fontSize,
    required this.fontWeight,
    required this.color,
    required this.alignment,
    this.letterSpacing = 0,
    this.lineHeight,
    this.stroke,
    this.shadow,
    this.background,
  });

  @override
  Map<String, dynamic> toJson() => {
    'type': 'text',
    'id': id,
    'editor': {'hidden': hidden},
    'slotId': slotId,
    'x': x,
    'y': y,
    'width': width,
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'fontWeight': fontWeight,
    'color': colorToHex(color),
    'alignment': alignment,
    ...TextLook.fromLayer(this).toJson(),
  };
}

/// Reads number [key] of a text effect, held inside its allowed range so an
/// out-of-range template still renders.
double emField(
  Map<String, dynamic> json,
  String key,
  double min,
  double max, [
  double fallback = 0,
]) => ((json[key] as num?)?.toDouble() ?? fallback).clamp(min, max);

/// A text's outline. [width] (em) is what shows OUTSIDE the letter.
class TextStroke {
  final Color color;
  final double width;

  const TextStroke({required this.color, required this.width});

  factory TextStroke.fromJson(Map<String, dynamic> json) => TextStroke(
    color: parseHexColor(json['color'] as String? ?? ''),
    width: emField(json, 'width', .01, .3, .06),
  );

  Map<String, dynamic> toJson() => {'color': colorToHex(color), 'width': width};

  TextStroke copyWith({Color? color, double? width}) =>
      TextStroke(color: color ?? this.color, width: width ?? this.width);

  @override
  bool operator ==(Object other) =>
      other is TextStroke && other.color == color && other.width == width;

  @override
  int get hashCode => Object.hash(color, width);
}

/// A text's drop shadow, in em; [blur] 0 is a hard one.
class TextShadowSpec {
  final Color color;
  final double blur, dx, dy;

  const TextShadowSpec({
    required this.color,
    required this.blur,
    required this.dx,
    required this.dy,
  });

  factory TextShadowSpec.fromJson(Map<String, dynamic> json) => TextShadowSpec(
    color: parseHexColor(json['color'] as String? ?? ''),
    blur: emField(json, 'blur', 0, 1),
    dx: emField(json, 'dx', -1, 1),
    dy: emField(json, 'dy', -1, 1),
  );

  Map<String, dynamic> toJson() => {
    'color': colorToHex(color),
    'blur': blur,
    'dx': dx,
    'dy': dy,
  };

  TextShadowSpec copyWith({
    Color? color,
    double? blur,
    double? dx,
    double? dy,
  }) => TextShadowSpec(
    color: color ?? this.color,
    blur: blur ?? this.blur,
    dx: dx ?? this.dx,
    dy: dy ?? this.dy,
  );

  @override
  bool operator ==(Object other) =>
      other is TextShadowSpec &&
      other.color == color &&
      other.blur == blur &&
      other.dx == dx &&
      other.dy == dy;

  @override
  int get hashCode => Object.hash(color, blur, dx, dy);
}

/// The rounded box behind a text: the text's own box grown by the padding.
class TextBackground {
  final Color color;
  final double paddingX, paddingY, radius;

  const TextBackground({
    required this.color,
    required this.paddingX,
    required this.paddingY,
    required this.radius,
  });

  factory TextBackground.fromJson(Map<String, dynamic> json) => TextBackground(
    color: parseHexColor(json['color'] as String? ?? ''),
    paddingX: emField(json, 'paddingX', 0, 2),
    paddingY: emField(json, 'paddingY', 0, 2),
    radius: emField(json, 'radius', 0, 2),
  );

  Map<String, dynamic> toJson() => {
    'color': colorToHex(color),
    'paddingX': paddingX,
    'paddingY': paddingY,
    'radius': radius,
  };

  TextBackground copyWith({
    Color? color,
    double? paddingX,
    double? paddingY,
    double? radius,
  }) => TextBackground(
    color: color ?? this.color,
    paddingX: paddingX ?? this.paddingX,
    paddingY: paddingY ?? this.paddingY,
    radius: radius ?? this.radius,
  );

  @override
  bool operator ==(Object other) =>
      other is TextBackground &&
      other.color == color &&
      other.paddingX == paddingX &&
      other.paddingY == paddingY &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(color, paddingX, paddingY, radius);
}

class ShapeLayer extends Layer {
  final double x, y, width, height;
  final Color fill;

  const ShapeLayer({
    required super.id,
    required super.hidden,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.fill,
  });

  @override
  Map<String, dynamic> toJson() => {
    'type': 'shape',
    'id': id,
    'editor': {'hidden': hidden},
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'fill': colorToHex(fill),
  };
}

class StickerLayer extends Layer {
  final String assetId;
  final double x, y, width, height;

  const StickerLayer({
    required super.id,
    required super.hidden,
    required this.assetId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  @override
  Map<String, dynamic> toJson() => {
    'type': 'sticker',
    'id': id,
    'editor': {'hidden': hidden},
    'assetId': assetId,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
}

/// One fillable photo slot of a grid. Its pixel rect is derived from the grid's
/// fraction tracks by [cellRect]; the user's photo (keyed by [slotId], like an
/// ImageLayer) is drawn cover-fit inside it and can be panned/zoomed within.
class GridCell {
  final String slotId;
  final int col, row, colSpan, rowSpan;

  /// Per-cell corner radius override; null = use the grid's cornerRadius.
  final double? borderRadius;

  /// Optional designer-placed sample photo (see ImageLayer.imageAssetId).
  final String? imageAssetId;

  const GridCell({
    required this.slotId,
    required this.col,
    required this.row,
    this.colSpan = 1,
    this.rowSpan = 1,
    this.borderRadius,
    this.imageAssetId,
  });

  factory GridCell.fromJson(Map<String, dynamic> json) => GridCell(
    slotId: json['slotId'] as String,
    col: (json['col'] as num).toInt(),
    row: (json['row'] as num).toInt(),
    colSpan: (json['colSpan'] as num?)?.toInt() ?? 1,
    rowSpan: (json['rowSpan'] as num?)?.toInt() ?? 1,
    borderRadius: (json['borderRadius'] as num?)?.toDouble(),
    imageAssetId: json['imageAssetId'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'slotId': slotId,
    'col': col,
    'row': row,
    'colSpan': colSpan,
    'rowSpan': rowSpan,
    if (borderRadius != null) 'borderRadius': borderRadius,
    if (imageAssetId != null) 'imageAssetId': imageAssetId,
  };
}

/// A unified photo grid (schemaVersion 3): one placeable/rotatable element that
/// tiles its box into cells sized by fraction tracks and separated by a uniform
/// gutter. Mirrors GridLayer in the editor (lib/template/types.ts). The user
/// fills each cell and pans/zooms the photo within it; the designer sets the
/// layout. Rotation follows the Konva contract (clockwise, top-left pivot).
class GridLayer extends Layer {
  final double x, y, width, height, rotation, gutter, cornerRadius;
  final int cols, rows;
  final List<double> colFractions, rowFractions;
  final Color? gutterColor;
  final List<GridCell> cells;

  const GridLayer({
    required super.id,
    required super.hidden,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
    required this.cols,
    required this.rows,
    required this.colFractions,
    required this.rowFractions,
    required this.gutter,
    required this.cornerRadius,
    required this.gutterColor,
    required this.cells,
  });

  @override
  Map<String, dynamic> toJson() => {
    'type': 'grid',
    'id': id,
    'editor': {'hidden': hidden},
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'rotation': rotation,
    'cols': cols,
    'rows': rows,
    'colFractions': colFractions,
    'rowFractions': rowFractions,
    'gutter': gutter,
    'cornerRadius': cornerRadius,
    if (gutterColor != null) 'gutterColor': colorToHex(gutterColor!),
    'cells': [for (final c in cells) c.toJson()],
  };
}

/// Pixel rect of [cell] inside [grid]'s local box (origin at the grid's x/y).
/// A track's size is its fraction of the usable length (box minus every
/// gutter); gutters sit on both outer edges and between tracks, and a spanning
/// cell also eats the internal gutters it straddles. Mirrors cellRect() in the
/// editor (lib/template/grid.ts) so both sides tile a grid identically.
/// [colFractions]/[rowFractions] overrides let a user tweak (Phase 3) recompute
/// without mutating the layer.
Rect cellRect(
  GridLayer grid,
  GridCell cell, {
  List<double>? colFractions,
  List<double>? rowFractions,
  double? gutter,
  double? width,
  double? height,
}) {
  final colF = colFractions ?? grid.colFractions;
  final rowF = rowFractions ?? grid.rowFractions;
  final cs = cell.colSpan < 1 ? 1 : cell.colSpan;
  final rs = cell.rowSpan < 1 ? 1 : cell.rowSpan;
  final g = gutter ?? grid.gutter;

  final usableW = math.max(0.0, (width ?? grid.width) - g * (grid.cols + 1));
  final usableH = math.max(0.0, (height ?? grid.height) - g * (grid.rows + 1));
  final sc = _sum(colF) == 0 ? 1.0 : _sum(colF);
  final sr = _sum(rowF) == 0 ? 1.0 : _sum(rowF);

  final x = g * (cell.col + 1) + usableW * (_sumRange(colF, 0, cell.col) / sc);
  final y = g * (cell.row + 1) + usableH * (_sumRange(rowF, 0, cell.row) / sr);
  final w =
      usableW * (_sumRange(colF, cell.col, cell.col + cs) / sc) + g * (cs - 1);
  final h =
      usableH * (_sumRange(rowF, cell.row, cell.row + rs) / sr) + g * (rs - 1);
  return Rect.fromLTWH(x, y, w, h);
}

/// How far [cell]'s photo runs under its right and bottom neighbours when a
/// grid has no gutter: [amount] on interior edges, nothing on the outer ones.
///
/// Two photos that merely touch leave a hairline of background between them
/// whenever the shared edge falls inside a pixel, on screen and in the export:
/// each one covers only part of that pixel.
Offset cellOverlap(GridLayer grid, GridCell cell, double amount) => Offset(
  cell.col + math.max(1, cell.colSpan) < grid.cols ? amount : 0,
  cell.row + math.max(1, cell.rowSpan) < grid.rows ? amount : 0,
);

double _sum(List<double> xs) => xs.fold(0.0, (a, b) => a + b);
double _sumRange(List<double> xs, int start, int end) {
  var total = 0.0;
  for (var i = start; i < end && i < xs.length; i++) {
    total += xs[i];
  }
  return total;
}

List<double> _doubleList(dynamic value) =>
    (value as List<dynamic>).map((e) => (e as num).toDouble()).toList();

/// Formats a color as the editor's "#RRGGBB" — the inverse of
/// [parseHexColor]. A translucent one (only a text's outline, shadow and
/// background may be) becomes "#RRGGBBAA".
String colorToHex(Color color) {
  final argb = color.toARGB32();
  String hex(int value, int digits) =>
      value.toRadixString(16).padLeft(digits, '0').toUpperCase();
  final alpha = argb >>> 24;
  return '#${hex(argb & 0xFFFFFF, 6)}${alpha == 0xFF ? '' : hex(alpha, 2)}';
}

/// Parses "#RRGGBB" (the editor's color format) or "#RRGGBBAA". Falls back to
/// black so a malformed color degrades visibly instead of crashing the render.
Color parseHexColor(String hex) {
  final cleaned = hex.replaceFirst('#', '');
  final value = int.tryParse(cleaned, radix: 16);
  return switch (cleaned.length) {
    6 when value != null => Color(0xFF000000 | value),
    8 when value != null => Color((value & 0xFF) << 24 | value >>> 8),
    _ => const Color(0xFF000000),
  };
}
