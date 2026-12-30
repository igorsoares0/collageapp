import 'template.dart';

/// The five effects of a text — letter spacing, line height, outline, shadow
/// and background — as one value: what the Text style panel edits and what a
/// user override replaces, always as a whole.
///
/// Every measure is in em (a fraction of the font size), so a look keeps its
/// proportions whatever the size or scale of the text.
class TextLook {
  final double letterSpacing;

  /// Null = automatic: the line height the text had before this existed.
  final double? lineHeight;
  final TextStroke? stroke;
  final TextShadowSpec? shadow;
  final TextBackground? background;

  const TextLook({
    this.letterSpacing = 0,
    this.lineHeight,
    this.stroke,
    this.shadow,
    this.background,
  });

  TextLook.fromLayer(TextLayer layer)
    : letterSpacing = layer.letterSpacing,
      lineHeight = layer.lineHeight,
      stroke = layer.stroke,
      shadow = layer.shadow,
      background = layer.background;

  /// Reads the same fields a [TextLayer] carries, clamped to their ranges.
  factory TextLook.fromJson(Map<String, dynamic> json) => TextLook(
    letterSpacing: emField(json, 'letterSpacing', -.1, .5),
    lineHeight: json['lineHeight'] == null
        ? null
        : emField(json, 'lineHeight', .7, 3),
    stroke: switch (json['stroke']) {
      final Map<String, dynamic> stroke => TextStroke.fromJson(stroke),
      _ => null,
    },
    shadow: switch (json['shadow']) {
      final Map<String, dynamic> shadow => TextShadowSpec.fromJson(shadow),
      _ => null,
    },
    background: switch (json['background']) {
      final Map<String, dynamic> background => TextBackground.fromJson(
        background,
      ),
      _ => null,
    },
  );

  /// Only what is set, so a plain text's JSON is what it always was.
  Map<String, dynamic> toJson() => {
    if (letterSpacing != 0) 'letterSpacing': letterSpacing,
    if (lineHeight != null) 'lineHeight': lineHeight,
    if (stroke != null) 'stroke': stroke!.toJson(),
    if (shadow != null) 'shadow': shadow!.toJson(),
    if (background != null) 'background': background!.toJson(),
  };

  /// The nullable fields come as functions: `() => null` clears one.
  TextLook copyWith({
    double? letterSpacing,
    double? Function()? lineHeight,
    TextStroke? Function()? stroke,
    TextShadowSpec? Function()? shadow,
    TextBackground? Function()? background,
  }) => TextLook(
    letterSpacing: letterSpacing ?? this.letterSpacing,
    lineHeight: lineHeight == null ? this.lineHeight : lineHeight(),
    stroke: stroke == null ? this.stroke : stroke(),
    shadow: shadow == null ? this.shadow : shadow(),
    background: background == null ? this.background : background(),
  );

  @override
  bool operator ==(Object other) =>
      other is TextLook &&
      other.letterSpacing == letterSpacing &&
      other.lineHeight == lineHeight &&
      other.stroke == stroke &&
      other.shadow == shadow &&
      other.background == background;

  @override
  int get hashCode =>
      Object.hash(letterSpacing, lineHeight, stroke, shadow, background);
}
