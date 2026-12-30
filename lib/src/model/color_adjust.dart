import 'color_presets.dart';

/// The user's filter and adjustments on a photo or video slot.
///
/// All of it boils down to ONE 4×5 colour matrix ([toMatrix]), in the format of
/// Flutter's `ColorFilter.matrix`: rows R, G, B, A; the fifth column is an
/// offset in 0..255 units. The canvas paints through it and the platform
/// applies the same numbers to the video, so what the editor shows is what the
/// PNG and the MP4 hold.
class ColorAdjust {
  /// Id of the filter in [kColorPresets], or null.
  final String? preset;

  /// How much of [preset] applies, 0..1. Means nothing without one.
  final double intensity;

  /// -1..1, like [contrast], [saturation] (-1 = black and white) and [warmth]
  /// (- blue, + amber).
  final double brightness;
  final double contrast;
  final double saturation;
  final double warmth;

  /// 0..1: lifts the blacks.
  final double fade;

  const ColorAdjust({
    this.preset,
    this.intensity = 1,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warmth = 0,
    this.fade = 0,
  });

  /// A preset this version doesn't know (saved by another one) is dropped; the
  /// rest stays.
  factory ColorAdjust.fromJson(Map<String, dynamic> json) {
    double number(String key, [double fallback = 0]) =>
        (json[key] as num?)?.toDouble() ?? fallback;
    final preset = colorPresetById(json['preset'] as String?)?.id;
    return ColorAdjust(
      preset: preset,
      intensity: preset == null ? 1 : number('intensity', 1),
      brightness: number('brightness'),
      contrast: number('contrast'),
      saturation: number('saturation'),
      warmth: number('warmth'),
      fade: number('fade'),
    );
  }

  Map<String, dynamic> toJson() => {
    if (preset != null) 'preset': preset,
    if (preset != null && intensity != 1) 'intensity': intensity,
    if (brightness != 0) 'brightness': brightness,
    if (contrast != 0) 'contrast': contrast,
    if (saturation != 0) 'saturation': saturation,
    if (warmth != 0) 'warmth': warmth,
    if (fade != 0) 'fade': fade,
  };

  /// Changes no colour at all.
  bool get isIdentity =>
      (preset == null || intensity == 0) &&
      brightness == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      warmth == 0 &&
      fade == 0;

  /// The filter first, then the adjustments in the order they are listed. A
  /// single matrix, so nothing clips between one step and the next.
  List<double> toMatrix() {
    final filter = colorPresetById(preset);
    return composeColorMatrices([
      if (filter != null) _mix(filter.matrix, intensity),
      if (brightness != 0) brightnessMatrix(brightness),
      if (contrast != 0) contrastMatrix(contrast),
      if (saturation != 0) saturationMatrix(saturation),
      if (warmth != 0) warmthMatrix(warmth),
      if (fade != 0) fadeMatrix(fade),
    ]);
  }

  /// With another filter ([id] null = none), at full intensity.
  ColorAdjust withPreset(String? id) => ColorAdjust(
    preset: id,
    brightness: brightness,
    contrast: contrast,
    saturation: saturation,
    warmth: warmth,
    fade: fade,
  );

  ColorAdjust copyWith({
    double? intensity,
    double? brightness,
    double? contrast,
    double? saturation,
    double? warmth,
    double? fade,
  }) => ColorAdjust(
    preset: preset,
    intensity: intensity ?? this.intensity,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    warmth: warmth ?? this.warmth,
    fade: fade ?? this.fade,
  );

  @override
  bool operator ==(Object other) =>
      other is ColorAdjust &&
      other.preset == preset &&
      other.intensity == intensity &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.warmth == warmth &&
      other.fade == fade;

  @override
  int get hashCode => Object.hash(
    preset,
    intensity,
    brightness,
    contrast,
    saturation,
    warmth,
    fade,
  );
}

const List<double> kIdentityColorMatrix = [
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0,
];

/// One matrix doing what [steps] do one after the other, first to last.
List<double> composeColorMatrices(Iterable<List<double>> steps) =>
    steps.fold(kIdentityColorMatrix, (before, after) {
      // after × before, as 5×5 matrices whose last row is 0 0 0 0 1.
      return [
        for (var row = 0; row < 4; row++)
          for (var col = 0; col < 5; col++)
            after[row * 5] * before[col] +
                after[row * 5 + 1] * before[5 + col] +
                after[row * 5 + 2] * before[10 + col] +
                after[row * 5 + 3] * before[15 + col] +
                (col == 4 ? after[row * 5 + 4] : 0),
      ];
    });

/// [matrix] at [amount] strength: 0 = identity, 1 = all of it.
List<double> _mix(List<double> matrix, double amount) => [
  for (final (i, v) in matrix.indexed)
    kIdentityColorMatrix[i] + (v - kIdentityColorMatrix[i]) * amount,
];

/// Scales each channel, then shifts it ([shift] in 0..255 units).
List<double> channelMatrix({
  (double, double, double) scale = (1, 1, 1),
  (double, double, double) shift = (0, 0, 0),
}) => [
  scale.$1, 0, 0, 0, shift.$1, //
  0, scale.$2, 0, 0, shift.$2,
  0, 0, scale.$3, 0, shift.$3,
  0, 0, 0, 1, 0,
];

List<double> _uniform(double scale, double shift) =>
    channelMatrix(scale: (scale, scale, scale), shift: (shift, shift, shift));

List<double> brightnessMatrix(double b) => _uniform(1, b * 64);

/// Around middle grey. Down goes half as far as up: beyond that a photo is
/// just grey.
List<double> contrastMatrix(double c) {
  final k = c < 0 ? 1 + c / 2 : 1 + c;
  return _uniform(k, 128 * (1 - k));
}

List<double> saturationMatrix(double s) {
  const r = .2126, g = .7152, b = .0722;
  final k = 1 + s;
  final keep = 1 - k;
  return [
    r * keep + k, g * keep, b * keep, 0, 0, //
    r * keep, g * keep + k, b * keep, 0, 0,
    r * keep, g * keep, b * keep + k, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Mostly a gain, so blacks stay neutral; the small shift lets it show in the
/// shadows and in whites, where a gain alone has nowhere to go.
List<double> warmthMatrix(double w) => channelMatrix(
  scale: (1 + .1 * w, 1, 1 - .1 * w),
  shift: (6 * w, 0, -6 * w),
);

List<double> fadeMatrix(double f) => _uniform(1 - .25 * f, .25 * f * 255 * .5);
