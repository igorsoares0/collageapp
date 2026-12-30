import 'color_adjust.dart';

/// A ready-made filter: one fixed colour matrix (see [ColorAdjust]).
class ColorPreset {
  /// Saved in projects: never rename one.
  final String id;
  final String label;

  /// Picking it takes Pro. A project that already has it paints for everyone.
  final bool premium;
  final List<double> matrix;

  const ColorPreset(this.id, this.label, this.matrix, {this.premium = false});
}

/// The filter [id], or null when there is none by that name.
ColorPreset? colorPresetById(String? id) {
  for (final preset in kColorPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// In the order the editor offers them. The numbers were picked by eye and are
/// frozen by color_adjust_test.dart: changing one recolours every project that
/// uses it.
final List<ColorPreset> kColorPresets = List.unmodifiable([
  ColorPreset(
    'clean',
    'Clean',
    composeColorMatrices([
      brightnessMatrix(.16),
      contrastMatrix(.08),
      saturationMatrix(.08),
      warmthMatrix(-.15),
    ]),
  ),
  ColorPreset(
    'warm',
    'Warm',
    composeColorMatrices([
      brightnessMatrix(.06),
      saturationMatrix(.1),
      warmthMatrix(1),
    ]),
  ),
  ColorPreset(
    'mono',
    'Mono',
    composeColorMatrices([saturationMatrix(-1), contrastMatrix(.08)]),
  ),
  ColorPreset(
    'vivid',
    'Vivid',
    composeColorMatrices([contrastMatrix(.18), saturationMatrix(.45)]),
  ),
  ColorPreset(
    'golden',
    'Golden',
    composeColorMatrices([
      saturationMatrix(-.1),
      channelMatrix(scale: (1.12, 1, .74), shift: (12, 4, 0)),
    ]),
    premium: true,
  ),
  ColorPreset(
    'film',
    'Film',
    composeColorMatrices([
      contrastMatrix(.15),
      saturationMatrix(-.25),
      // Green-blue shadows under creamy highlights.
      channelMatrix(scale: (1, .94, .78), shift: (4, 16, 30)),
    ]),
    premium: true,
  ),
  ColorPreset(
    'fade',
    'Fade',
    composeColorMatrices([
      saturationMatrix(-.25),
      fadeMatrix(1),
      brightnessMatrix(.2),
    ]),
    premium: true,
  ),
  ColorPreset(
    'noir',
    'Noir',
    composeColorMatrices([
      saturationMatrix(-1),
      contrastMatrix(.6),
      brightnessMatrix(-.15),
    ]),
    premium: true,
  ),
  ColorPreset(
    'cool',
    'Cool',
    composeColorMatrices([saturationMatrix(-.1), warmthMatrix(-1)]),
    premium: true,
  ),
  ColorPreset(
    'coast',
    'Coast',
    composeColorMatrices([
      brightnessMatrix(.12),
      saturationMatrix(.05),
      channelMatrix(scale: (.86, 1, 1), shift: (0, 10, 16)),
    ]),
    premium: true,
  ),
  ColorPreset(
    'bloom',
    'Bloom',
    composeColorMatrices([
      brightnessMatrix(.1),
      contrastMatrix(-.15),
      channelMatrix(scale: (1, .9, .96), shift: (18, 6, 14)),
    ]),
    premium: true,
  ),
  ColorPreset(
    'matte',
    'Matte',
    composeColorMatrices([
      contrastMatrix(-.3),
      saturationMatrix(-.35),
      channelMatrix(scale: (1, .98, .92), shift: (0, 0, 2)),
      brightnessMatrix(-.12),
    ]),
    premium: true,
  ),
]);
