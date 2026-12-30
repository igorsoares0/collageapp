import 'dart:io';

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/fill.dart';
import 'package:collageapp/src/model/gradient_presets.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'video_support.dart';

/// The editor's Background bar: solid colours, gradients, and one gradient
/// across all slides.
void main() {
  late FakeEntitlements entitlements;
  setUp(() => entitlements = FakeEntitlements()..isPro.value = true);

  const red = Color(0xFFEF4444);
  final mine = BackgroundGradient.of(45, const [
    Color(0xFF102030),
    Color(0xFF405060),
  ]);
  BackgroundGradient preset(String name) =>
      kGradientPresets.firstWhere((p) => p.name == name).gradient;

  Finder by(String key) => find.byKey(ValueKey(key));
  final undo = find.widgetWithIcon(IconButton, Symbols.undo);

  Document document(WidgetTester tester) => tester
      .widget<CanvasView>(
        find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
      )
      .document;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> tapPreset(WidgetTester tester, String name) async {
    final tile = by('gradient-${name.toLowerCase()}');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tap(tester, tile);
  }

  Future<void> pumpBar(
    WidgetTester tester, {
    int slides = 3,
    List<BackgroundGradient?> gradients = const [],
    BackgroundGradient? span,
    Size size = const Size(540, 960),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateScreen(
          project: ContinuousProject(
            id: 'p_1',
            name: 'Backgrounds',
            updatedAt: DateTime.utc(2026, 12, 30),
            document: Document(
              id: 'd',
              schemaVersion: 4,
              version: 1,
              name: 'Backgrounds',
              aspectRatio: '4:5',
              slideWidth: 1080,
              slideHeight: 1350,
              slideCount: slides,
              gutter: 0,
              slideBackgrounds: List.filled(slides, const Color(0xFFFFFFFF)),
              slideGradients: gradients,
              spanGradient: span,
              layers: const [],
            ),
            content: const SlotContent(),
            migrated: false,
          ),
          entitlements: entitlements,
          fontResolver: testFontResolver,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Colour'));
  }

  Future<void> pumpGradientTab(
    WidgetTester tester, {
    int slides = 3,
    List<BackgroundGradient?> gradients = const [],
    BackgroundGradient? span,
  }) async {
    await pumpBar(tester, slides: slides, gradients: gradients, span: span);
    await tap(tester, by('background-tab-gradient'));
  }

  Finder chip(Color color) => find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration! as BoxDecoration).color == color,
  );

  testWidgets('a preset paints the focused slide, in one undo step', (
    tester,
  ) async {
    await pumpGradientTab(tester);
    expect(document(tester).gradientFor(0), isNull, reason: 'only looking');
    await tapPreset(tester, 'Ocean');
    expect(document(tester).slideGradients, [preset('Ocean'), null, null]);
    expect(document(tester).backgroundFor(0), preset('Ocean').fallback);
    await tap(tester, undo);
    expect(document(tester).gradientFor(0), isNull);
    expect(document(tester).backgroundFor(0), const Color(0xFFFFFFFF));
  });

  testWidgets('a solid colour takes the gradient away', (tester) async {
    await pumpBar(tester, gradients: [mine, mine, null]);
    // It opens where the slide is.
    expect(by('gradient-angle'), findsOneWidget);
    await tap(tester, by('background-tab-solid'));
    await tap(tester, chip(red));
    expect(document(tester).slideGradients, [null, mine, null]);
    expect(document(tester).backgroundFor(0), red);
  });

  testWidgets('the angle slides live, as one step, and has quick values', (
    tester,
  ) async {
    await pumpBar(tester, gradients: [mine]);
    await tap(tester, by('gradient-angle-90'));
    expect(document(tester).gradientFor(0), mine.withAngle(90));
    final slider = by('gradient-angle');
    final gesture = await tester.startGesture(
      tester.getTopLeft(slider) +
          const Offset(24, 0) +
          Offset((tester.getSize(slider).width - 48) / 4, 20),
    );
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(12, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    final angle = document(tester).gradientFor(0)!.angle;
    expect(angle, greaterThan(100));
    expect(angle, angle.roundToDouble());
    expect(find.text('${angle.round()}°'), findsOneWidget);
    await tap(tester, undo);
    expect(document(tester).gradientFor(0), mine.withAngle(90));
    await tap(tester, undo);
    expect(document(tester).gradientFor(0), mine);
  });

  testWidgets('its colours open the picker; a third one comes and goes', (
    tester,
  ) async {
    await pumpBar(tester, gradients: [mine]);
    await tap(tester, by('gradient-stop-1'));
    expect(find.text('PALETTE'), findsOneWidget);
    // The picker's own palette chip.
    await tap(tester, chip(red).last);
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    expect(document(tester).gradientFor(0), mine.withColor(1, red));

    await tap(tester, by('gradient-add-stop'));
    expect(find.text('PALETTE'), findsOneWidget, reason: 'to pick it');
    const green = Color(0xFF22C55E);
    await tap(tester, chip(green).last);
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    final three = document(tester).gradientFor(0)!;
    expect(three.colors, [const Color(0xFF102030), green, red]);
    expect(by('gradient-add-stop'), findsNothing);

    await tap(tester, by('gradient-remove-stop'));
    expect(document(tester).gradientFor(0), mine.withColor(1, red));
  });

  group('across all slides', () {
    testWidgets('goes on with the gradient at hand, and off again', (
      tester,
    ) async {
      await pumpBar(tester, gradients: [null, mine, null]);
      await tap(tester, by('background-tab-gradient'));
      await tapPreset(tester, 'Night');
      await tap(tester, by('background-span'));
      expect(document(tester).spanGradient, preset('Night'));
      expect(find.text('BACKGROUND · ALL SLIDES'), findsOneWidget);

      // From here on the controls are about that one.
      await tapPreset(tester, 'Sea');
      await tap(tester, by('gradient-angle-90'));
      expect(document(tester).spanGradient, preset('Sea').withAngle(90));
      expect(document(tester).slideGradients, [preset('Night'), mine, null]);

      await tap(tester, by('background-span'));
      expect(document(tester).spanGradient, isNull);
      expect(document(tester).slideGradients, [preset('Night'), mine, null]);
    });

    testWidgets('a solid colour turns it off: it would not show', (
      tester,
    ) async {
      await pumpBar(tester, gradients: [mine, mine, mine], span: mine);
      await tap(tester, by('background-tab-solid'));
      expect(find.text('BACKGROUND · SLIDE 01'), findsOneWidget);
      await tap(tester, chip(red));
      expect(document(tester).spanGradient, isNull);
      expect(document(tester).slideGradients, [null, mine, mine]);
      await tap(tester, undo);
      expect(document(tester).spanGradient, mine);
    });

    testWidgets('is no choice with a single slide', (tester) async {
      await pumpGradientTab(tester, slides: 1);
      expect(by('background-span'), findsNothing);
    });
  });

  group('for a free user', () {
    setUp(() => entitlements.isPro.value = false);

    testWidgets('the tab opens the paywall', (tester) async {
      await pumpBar(tester);
      expect(find.text('PRO'), findsOneWidget);
      await tap(tester, by('background-tab-gradient'));
      expect(find.byType(PaywallScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(by('gradient-angle'), findsNothing);
    });

    testWidgets("a template's gradient shows, and a solid can replace it", (
      tester,
    ) async {
      await pumpBar(tester, gradients: [mine]);
      final painted = tester.widget<CustomPaint>(
        by('slide-background-0').first,
      );
      expect((painted.painter! as GradientPainter).gradient, mine);
      await tap(tester, chip(red));
      expect(document(tester).gradientFor(0), isNull);
      expect(document(tester).backgroundFor(0), red);
    });
  });

  testWidgets('new text reads against the gradient behind it', (tester) async {
    await pumpBar(tester, gradients: [preset('Night')]);
    await tap(tester, find.byTooltip('Done'));
    await tap(tester, find.text('Text'));
    final text = document(tester).layers.single as TextLayer;
    expect(text.color, const Color(0xFFFAFAFA));
  });

  testWidgets('the bar fits a 360dp phone, and bigger text', (tester) async {
    // The test font is about twice as wide as the real one, so a little more
    // here is a lot more on a phone.
    for (final scale in [1.0, 1.15]) {
      for (final pro in [true, false]) {
        entitlements.isPro.value = pro;
        await tester.pumpWidget(const SizedBox());
        await pumpBar(
          tester,
          gradients: [mine.withMiddle()],
          size: const Size(360, 740),
          textScale: scale,
        );
        expect(tester.takeException(), isNull, reason: '$scale, pro: $pro');
      }
    }
  });

  testWidgets('the gradients are saved with the project', (tester) async {
    final dir = Directory.systemTemp.createTempSync('background_bar_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = ProjectStore(dirOverride: dir);
    final loaded = await tester.runAsync(() async {
      await store.saveDocument(
        ContinuousProject(
          id: 'p_2',
          name: 'Saved',
          updatedAt: DateTime.utc(2026, 12, 30),
          document: Document(
            id: 'd',
            schemaVersion: 4,
            version: 1,
            name: 'Saved',
            aspectRatio: '4:5',
            slideWidth: 1080,
            slideHeight: 1350,
            slideCount: 2,
            gutter: 0,
            slideBackgrounds: const [red, red],
            slideGradients: [null, mine],
            spanGradient: preset('Sea'),
            layers: const [],
          ),
          content: const SlotContent(),
          migrated: false,
        ),
      );
      return store.loadAsDocument('p_2');
    });
    expect(loaded!.document.slideGradients, [null, mine]);
    expect(loaded.document.spanGradient, preset('Sea'));
  });
}
