import 'dart:typed_data';

import 'package:collageapp/src/model/fill.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/rendering/video_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart' show testFontResolver;

const _peach = Color(0xFFF2C6B4);
const _periwinkle = Color(0xFF9DB4F0);
const _plum = Color(0xFF3E2A5C);

Document _doc({
  int slides = 1,
  double gutter = 0,
  List<BackgroundGradient?> gradients = const [],
  BackgroundGradient? span,
}) => Document(
  id: 'd',
  schemaVersion: 4,
  version: 1,
  name: 'Doc',
  aspectRatio: '4:5',
  slideWidth: 200,
  slideHeight: 250,
  slideCount: slides,
  gutter: gutter,
  slideBackgrounds: List.filled(slides, const Color(0xFFFFFFFF)),
  slideGradients: gradients,
  spanGradient: span,
  layers: const [],
);

void main() {
  final key = GlobalKey();

  Future<void> pump(WidgetTester tester, Document d, {VideoMatte? matte}) {
    tester.view.physicalSize = Size(d.contentWidth, d.slideHeight);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: CanvasView(
          document: d,
          content: const SlotContent(),
          fontResolver: testFontResolver,
          exportKey: key,
          videoMatte: matte,
        ),
      ),
    );
  }

  Future<List<({Uint8List rgba, int width, int height})>> slices(
    WidgetTester tester,
    Document d,
  ) async => (await tester.runAsync(() async {
    final raster = await rasterDocument(key, d);
    final all = [
      for (var i = 0; i < d.slideCount; i++) await slicePixels(raster, d, i),
    ];
    raster.dispose();
    return all;
  }))!;

  Color pixel(({Uint8List rgba, int width, int height}) image, int x, int y) {
    final at = (y * image.width + x) * 4;
    return Color.fromARGB(
      255,
      image.rgba[at],
      image.rgba[at + 1],
      image.rgba[at + 2],
    );
  }

  /// The most any channel differs, in 0..255.
  double apart(Color a, Color b) =>
      [
        (a.r - b.r).abs(),
        (a.g - b.g).abs(),
        (a.b - b.b).abs(),
      ].reduce((a, b) => a > b ? a : b) *
      255;

  final two = BackgroundGradient.of(135, const [_peach, _periwinkle]);
  final three = BackgroundGradient.of(90, const [_peach, _periwinkle, _plum]);

  for (final (name, document) in [
    ('gradient_135', _doc(gradients: [two])),
    ('gradient_three_90', _doc(gradients: [three])),
    ('gradient_span', _doc(slides: 3, span: three.withAngle(120))),
  ]) {
    testWidgets('looks like $name', (tester) async {
      await pump(tester, document);
      await expectLater(
        find.byType(CanvasView),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }

  testWidgets('each pixel is what the maths says', (tester) async {
    for (final g in [two, three, two.withAngle(200), three.withAngle(30)]) {
      final d = _doc(slides: 2, gradients: [null, g]);
      await pump(tester, d);
      final [first, second] = await slices(tester, d);
      expect(pixel(first, 100, 100), const Color(0xFFFFFFFF));
      // Not the very edge: cutting a slide out blends in a little of the next.
      for (final (x, y) in const [(2, 2), (197, 247), (40, 200), (150, 60)]) {
        final wanted = g.colorAt(
          Offset(x + .5, y + .5),
          const Rect.fromLTWH(0, 0, 200, 250),
        );
        expect(apart(pixel(second, x, y), wanted), lessThan(2));
      }
    }
  });

  testWidgets('across all slides there is no seam between them', (
    tester,
  ) async {
    final d = _doc(
      slides: 3,
      // Hidden by the one across all slides.
      gradients: [two, null, two],
      span: three.withAngle(120),
    );
    await pump(tester, d);
    expect(find.byKey(const ValueKey('span-background')), findsOneWidget);
    expect(find.byKey(const ValueKey('slide-background-0')), findsNothing);
    final cut = await slices(tester, d);
    for (var i = 0; i + 1 < cut.length; i++) {
      for (final y in const [0, 120, 249]) {
        expect(
          apart(pixel(cut[i], 199, y), pixel(cut[i + 1], 0, y)),
          lessThan(4),
        );
      }
    }
    // And it does go somewhere.
    expect(
      apart(pixel(cut.first, 0, 0), pixel(cut.last, 199, 249)),
      greaterThan(80),
    );
  });

  testWidgets('across all slides covers the gutters too', (tester) async {
    final d = _doc(slides: 3, gutter: 20, span: three);
    await pump(tester, d);
    expect(
      tester.getSize(find.byKey(const ValueKey('span-background'))),
      const Size(640, 250),
    );
    final last = (await slices(tester, d)).last;
    expect(apart(pixel(last, 199, 100), _plum), lessThan(3));
  });

  testWidgets('a tap on a gradient still reaches the canvas', (tester) async {
    for (final d in [
      _doc(gradients: [two]),
      _doc(slides: 2, span: two),
    ]) {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: CanvasView(
            document: d,
            content: const SlotContent(),
            fontResolver: testFontResolver,
            onCanvasTap: () => taps++,
          ),
        ),
      );
      await tester.tapAt(tester.getCenter(find.byType(CanvasView)));
      expect(taps, 1);
    }
  });

  testWidgets('a single panel paints its gradient, or the picked colour', (
    tester,
  ) async {
    Future<Widget> background(SlotContent content) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PanelCanvas(
            panel: Panel(
              id: 'p1',
              backgroundColor: _peach,
              backgroundGradient: two,
              layers: const [],
            ),
            canvasWidth: 200,
            canvasHeight: 250,
            content: content,
            fontResolver: testFontResolver,
          ),
        ),
      );
      return tester.widget(find.byKey(const ValueKey('canvas-background')));
    }

    final painted = await background(const SlotContent()) as CustomPaint;
    expect((painted.painter! as GradientPainter).gradient, two);
    final picked = await background(
      const SlotContent(panelBackgrounds: {'p1': _plum}),
    );
    expect((picked as ColoredBox).color, _plum);
  });
}
