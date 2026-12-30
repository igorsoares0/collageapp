import 'package:collageapp/src/model/scroll_timeline.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';

/// "hold 0 1800", "move 0 600 easeInOutCubic".
List<String> describe(List<ScrollSegment> timeline) => [
  for (final s in timeline)
    switch (s) {
      Hold(:final slide, :final duration) =>
        'hold $slide ${duration.inMilliseconds}',
      Move(:final from, :final duration, :final curve) =>
        'move $from ${duration.inMilliseconds} ${curve.name}',
    },
];

int lengthMs(
  int slides,
  ScrollStyle style,
  ScrollSpeed speed, [
  Map<int, int> clipMs = const {},
]) => scrollLength(
  scrollTimeline(
    slideCount: slides,
    style: style,
    speed: speed,
    clipMs: clipMs,
  ),
).inMilliseconds;

void main() {
  group('swipe', () {
    test('rests on every slide and slides in between', () {
      expect(
        describe(
          scrollTimeline(
            slideCount: 2,
            style: ScrollStyle.swipe,
            speed: ScrollSpeed.normal,
          ),
        ),
        ['hold 0 1800', 'move 0 600 easeInOutCubic', 'hold 1 1800'],
      );
      expect(
        describe(
          scrollTimeline(
            slideCount: 1,
            style: ScrollStyle.swipe,
            speed: ScrollSpeed.slow,
          ),
        ),
        ['hold 0 2500'],
      );
    });

    test('a slide with a video rests for as long as its clip', () {
      expect(
        describe(
          scrollTimeline(
            slideCount: 3,
            style: ScrollStyle.swipe,
            speed: ScrollSpeed.fast,
            clipMs: {1: 7300},
          ),
        ),
        [
          'hold 0 1200',
          'move 0 450 easeInOutCubic',
          'hold 1 7300',
          'move 1 450 easeInOutCubic',
          'hold 2 1200',
        ],
      );
    });

    test('lengths follow the table', () {
      const swipe = ScrollStyle.swipe;
      expect(lengthMs(5, swipe, ScrollSpeed.slow), 5 * 2500 + 4 * 800);
      expect(lengthMs(5, swipe, ScrollSpeed.normal), 5 * 1800 + 4 * 600);
      expect(lengthMs(5, swipe, ScrollSpeed.fast), 5 * 1200 + 4 * 450);
    });
  });

  group('smooth', () {
    test('rolls at one speed, with a short rest at each end', () {
      expect(
        describe(
          scrollTimeline(
            slideCount: 2,
            style: ScrollStyle.smooth,
            speed: ScrollSpeed.normal,
          ),
        ),
        ['hold 0 400', 'move 0 2200 linear', 'hold 1 400'],
      );
    });

    test('lengths follow the table', () {
      const smooth = ScrollStyle.smooth;
      expect(lengthMs(1, smooth, ScrollSpeed.normal), 800);
      expect(lengthMs(5, smooth, ScrollSpeed.slow), 800 + 4 * 3000);
      expect(lengthMs(5, smooth, ScrollSpeed.normal), 800 + 4 * 2200);
      expect(lengthMs(5, smooth, ScrollSpeed.fast), 800 + 4 * 1500);
    });

    test('refuses videos', () {
      expect(
        () => lengthMs(3, ScrollStyle.smooth, ScrollSpeed.fast, {0: 5000}),
        throwsArgumentError,
      );
    });
  });

  test('90 seconds is the most a video may last', () {
    expect(scrollRefusal(const Duration(seconds: 90)), isNull);
    expect(
      scrollRefusal(const Duration(milliseconds: 90001)),
      'This video would be 91 s long. Try a faster speed or shorter clips.',
    );
  });

  group('options', () {
    test('survive the project file', () {
      const options = ScrollOptions(
        style: ScrollStyle.smooth,
        speed: ScrollSpeed.fast,
        size: ScrollSize.tall,
        bandColor: Color(0xFF123456),
      );
      expect(ScrollOptions.fromJson(options.toJson()), options);
      const plain = ScrollOptions();
      expect(ScrollOptions.fromJson(plain.toJson()), plain);
    });

    test('what is unknown falls back', () {
      expect(ScrollOptions.fromJson(null), isNull);
      expect(ScrollOptions.fromJson('x'), isNull);
      expect(
        ScrollOptions.fromJson(const <String, dynamic>{
          'style': 'spiral',
          'speed': 3,
          'size': 'tall',
        }),
        const ScrollOptions(size: ScrollSize.tall),
      );
    });
  });
}
