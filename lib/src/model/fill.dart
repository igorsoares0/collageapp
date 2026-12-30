import 'dart:math' as math;
import 'dart:ui';

import 'template.dart' show colorToHex, parseHexColor;

/// One colour of a [BackgroundGradient], [at] 0..1 along its line. Always
/// opaque: a see-through background would read as "the video shows here" in a
/// video export (see VideoMatte).
class GradientStop {
  final Color color;
  final double at;

  const GradientStop(this.color, this.at);

  @override
  bool operator ==(Object other) =>
      other is GradientStop && other.color == color && other.at == at;

  @override
  int get hashCode => Object.hash(color, at);
}

/// A linear gradient behind a slide, or behind the whole document.
///
/// [angle] follows CSS `linear-gradient`: degrees, 0 = upwards, clockwise. The
/// line is as long as CSS makes it, so the end colours land exactly on the
/// corners. The editor (collageweb lib/template/gradient.ts) does the same
/// maths, and both check themselves against the same gradient-parity.json.
class BackgroundGradient {
  /// 0..360.
  final double angle;

  /// Two or three, in order; the first at 0 and the last at 1.
  final List<GradientStop> stops;

  const BackgroundGradient({required this.angle, required this.stops});

  /// [colors] (two or three) spread evenly.
  factory BackgroundGradient.of(double angle, List<Color> colors) =>
      BackgroundGradient(
        angle: angle,
        stops: [
          for (final (i, color) in colors.indexed)
            GradientStop(color, i / (colors.length - 1)),
        ],
      );

  /// Reads a gradient, put right where it can be. Null, which leaves the solid
  /// background, when [json] isn't one or has fewer than two colours.
  static BackgroundGradient? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final raw = json['stops'];
    if (raw is! List) return null;
    var stops = [
      for (final stop in raw)
        if (stop case {'color': final String color, 'at': final num at})
          GradientStop(
            parseHexColor(color).withAlpha(0xFF),
            at.toDouble().clamp(0, 1),
          ),
    ];
    if (stops.length < 2) return null;
    // By position, and by the order given where two share one (List.sort alone
    // may swap those).
    stops = [
      for (final (_, stop)
          in stops.indexed.toList()..sort(
            (a, b) => a.$2.at != b.$2.at
                ? a.$2.at.compareTo(b.$2.at)
                : a.$1.compareTo(b.$1),
          ))
        stop,
    ];
    final angle = json['angle'];
    final degrees = angle is num ? angle.toDouble() : 0.0;
    return BackgroundGradient(
      angle: degrees >= 0 && degrees <= 360 ? degrees : degrees % 360,
      stops: [
        GradientStop(stops.first.color, 0),
        if (stops.length > 2) stops[1],
        GradientStop(stops.last.color, 1),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    'angle': angle,
    'stops': [
      for (final stop in stops)
        {'color': colorToHex(stop.color), 'at': stop.at},
    ],
  };

  /// What stands in for the gradient where only a solid colour is understood.
  Color get fallback => stops.first.color;

  List<Color> get colors => [for (final stop in stops) stop.color];

  Offset get _direction {
    final radians = angle * math.pi / 180;
    return Offset(math.sin(radians), -math.cos(radians));
  }

  /// From the centre of [rect] to where the gradient ends.
  Offset _reach(Rect rect) {
    final d = _direction;
    return d * ((rect.width * d.dx).abs() + (rect.height * d.dy).abs()) / 2;
  }

  Offset start(Rect rect) => rect.center - _reach(rect);
  Offset end(Rect rect) => rect.center + _reach(rect);

  Shader shader(Rect rect) => Gradient.linear(start(rect), end(rect), colors, [
    for (final stop in stops) stop.at,
  ]);

  /// The colour at [point] when the gradient fills [rect].
  Color colorAt(Offset point, Rect rect) {
    final from = start(rect);
    final line = end(rect) - from;
    final along = point - from;
    final t = ((along.dx * line.dx + along.dy * line.dy) / line.distanceSquared)
        .clamp(0.0, 1.0);
    for (var i = 1; i < stops.length; i++) {
      final (a, b) = (stops[i - 1], stops[i]);
      if (t > b.at) continue;
      final span = b.at - a.at;
      return Color.lerp(a.color, b.color, span == 0 ? 1 : (t - a.at) / span)!;
    }
    return stops.last.color;
  }

  BackgroundGradient withAngle(double angle) =>
      BackgroundGradient(angle: angle, stops: stops);

  BackgroundGradient withColor(int index, Color color) => BackgroundGradient(
    angle: angle,
    stops: [
      for (final (i, stop) in stops.indexed)
        i == index ? GradientStop(color, stop.at) : stop,
    ],
  );

  /// With a third colour halfway, which changes nothing until it is edited.
  BackgroundGradient withMiddle() => stops.length > 2
      ? this
      : BackgroundGradient(
          angle: angle,
          stops: [
            stops.first,
            GradientStop(
              Color.lerp(stops.first.color, stops.last.color, .5)!,
              .5,
            ),
            stops.last,
          ],
        );

  BackgroundGradient withoutMiddle() =>
      BackgroundGradient(angle: angle, stops: [stops.first, stops.last]);

  /// The same colours in the same places, at whatever angle.
  bool sameColors(BackgroundGradient other) {
    if (stops.length != other.stops.length) return false;
    for (final (i, stop) in stops.indexed) {
      if (stop != other.stops[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is BackgroundGradient && other.angle == angle && sameColors(other);

  @override
  int get hashCode => Object.hash(angle, Object.hashAll(stops));
}
