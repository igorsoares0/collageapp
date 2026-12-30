import 'dart:ui';

import 'fill.dart';

/// The ready-made gradients of the Background bar. Only their colours and angle
/// reach a document, so names and values are free to change.
typedef GradientPreset = ({String name, BackgroundGradient gradient});

GradientPreset _preset(String name, double angle, List<int> rgb) => (
  name: name,
  gradient: BackgroundGradient.of(angle, [
    for (final c in rgb) Color(0xFF000000 | c),
  ]),
);

final List<GradientPreset> kGradientPresets = [
  _preset('Peach', 135, [0xFFE3CC, 0xF4A58A]),
  _preset('Dusk', 180, [0x3E3C6E, 0xC27A9C, 0xF3BC98]),
  _preset('Sea', 135, [0xD6EEE8, 0x5AA7B8]),
  _preset('Mint', 135, [0xEAF7E3, 0x9AD4B5]),
  _preset('Lilac', 135, [0xEFE4FA, 0xB39ADF]),
  _preset('Sand', 135, [0xF7EDDC, 0xD8B88C]),
  _preset('Sunset', 180, [0xFFD28C, 0xF4776B, 0x96509A]),
  _preset('Ocean', 180, [0x17355A, 0x2C8AA6, 0xBCE5DC]),
  _preset('Berry', 135, [0x64184A, 0xE05A82]),
  _preset('Fog', 180, [0xF3F4F6, 0xB4BCC9]),
  _preset('Citrus', 135, [0xFFF0A0, 0xFFA24A]),
  _preset('Night', 180, [0x0D1130, 0x44408A]),
];
