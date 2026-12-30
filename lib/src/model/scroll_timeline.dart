import 'dart:ui' show Color;

import 'template.dart' show colorToHex, parseHexColor;

/// The carousel as ONE video, the camera sliding from slide to slide: what the
/// user picks for it, and when the camera moves and rests. No pixels here (see
/// scroll_video.dart).

/// The longest scroll video the app makes. Within what Reels (3 minutes to be
/// recommended to new people) and TikTok (6 minutes through its Share Kit)
/// take, as of December 2026.
const Duration kMaxScrollVideo = Duration(seconds: 90);

/// How long Smooth rests on the first and on the last slide.
const Duration _smoothRest = Duration(milliseconds: 400);

enum ScrollStyle {
  /// Rests on each slide, then slides on: a thumb going through the carousel.
  swipe,

  /// Rolls at one speed from the first slide to the last. Photos only: the
  /// camera never rests, so a video would have nowhere to play.
  smooth,
}

enum ScrollSpeed {
  slow(restMs: 2500, slideMs: 800, rollMs: 3000),
  normal(restMs: 1800, slideMs: 600, rollMs: 2200),
  fast(restMs: 1200, slideMs: 450, rollMs: 1500);

  /// Swipe: on each photo slide, and between two slides.
  final int restMs;
  final int slideMs;

  /// Smooth: between two slides.
  final int rollMs;

  const ScrollSpeed({
    required this.restMs,
    required this.slideMs,
    required this.rollMs,
  });
}

enum ScrollSize {
  /// The slide's own.
  slide,

  /// 9:16, with bands above and below a slide of another shape.
  tall,
}

/// What the user picked for the scroll video; saved with the project.
class ScrollOptions {
  final ScrollStyle style;
  final ScrollSpeed speed;
  final ScrollSize size;

  /// Of the 9:16 bands. Null follows the first slide's background.
  final Color? bandColor;

  const ScrollOptions({
    this.style = ScrollStyle.swipe,
    this.speed = ScrollSpeed.normal,
    this.size = ScrollSize.slide,
    this.bandColor,
  });

  ScrollOptions copyWith({
    ScrollStyle? style,
    ScrollSpeed? speed,
    ScrollSize? size,
    Color? bandColor,
  }) => ScrollOptions(
    style: style ?? this.style,
    speed: speed ?? this.speed,
    size: size ?? this.size,
    bandColor: bandColor ?? this.bandColor,
  );

  Map<String, dynamic> toJson() => {
    'style': style.name,
    'speed': speed.name,
    'size': size.name,
    if (bandColor case final color?) 'bandColor': colorToHex(color),
  };

  /// Anything unknown falls back to its default. Null when [json] isn't this.
  static ScrollOptions? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    const none = ScrollOptions();
    final band = json['bandColor'];
    return ScrollOptions(
      style: ScrollStyle.values.asNameMap()[json['style']] ?? none.style,
      speed: ScrollSpeed.values.asNameMap()[json['speed']] ?? none.speed,
      size: ScrollSize.values.asNameMap()[json['size']] ?? none.size,
      bandColor: band is String ? parseHexColor(band).withAlpha(0xFF) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScrollOptions &&
      other.style == style &&
      other.speed == speed &&
      other.size == size &&
      other.bandColor == bandColor;

  @override
  int get hashCode => Object.hash(style, speed, size, bandColor);
}

sealed class ScrollSegment {
  final Duration duration;

  const ScrollSegment(this.duration);
}

/// The camera resting on [slide]: a still picture, or the slide's video playing
/// its stretch.
class Hold extends ScrollSegment {
  final int slide;

  const Hold(this.slide, super.duration);
}

/// How the camera goes from one slide to the next. The names are what the
/// native side reads.
enum ScrollCurve { linear, easeInOutCubic }

/// The camera going from slide [from] to the one after it.
class Move extends ScrollSegment {
  final int from;
  final ScrollCurve curve;

  const Move(this.from, super.duration, this.curve);
}

/// The whole video, in order. [clipMs] has the length of the video of each
/// slide holding one, by slide index; Smooth takes none.
List<ScrollSegment> scrollTimeline({
  required int slideCount,
  required ScrollStyle style,
  required ScrollSpeed speed,
  Map<int, int> clipMs = const {},
}) {
  switch (style) {
    case ScrollStyle.swipe:
      return [
        for (var i = 0; i < slideCount; i++) ...[
          if (i > 0)
            Move(
              i - 1,
              Duration(milliseconds: speed.slideMs),
              ScrollCurve.easeInOutCubic,
            ),
          Hold(i, Duration(milliseconds: clipMs[i] ?? speed.restMs)),
        ],
      ];
    case ScrollStyle.smooth:
      if (clipMs.isNotEmpty) {
        throw ArgumentError.value(clipMs, 'clipMs', 'Smooth takes no videos');
      }
      return [
        const Hold(0, _smoothRest),
        for (var i = 1; i < slideCount; i++)
          Move(i - 1, Duration(milliseconds: speed.rollMs), ScrollCurve.linear),
        Hold(slideCount - 1, _smoothRest),
      ];
  }
}

Duration scrollLength(List<ScrollSegment> timeline) =>
    timeline.fold(Duration.zero, (sum, segment) => sum + segment.duration);

/// Why a video of [length] can't be made, ready to show. Null when it can.
String? scrollRefusal(Duration length) => length <= kMaxScrollVideo
    ? null
    : 'This video would be ${(length.inMilliseconds / 1000).ceil()} s long. '
          'Try a faster speed or shorter clips.';
