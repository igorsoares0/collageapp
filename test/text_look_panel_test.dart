import 'dart:io';
import 'dart:math' as math;

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/model/text_look.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/widgets/text_look_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'video_support.dart';

/// Keeps what it is told to save, off the disk.
class _RecordingStore extends ProjectStore {
  final saved = <SlotContent>[];

  _RecordingStore(Directory dir) : super(dirOverride: dir);

  @override
  Future<void> saveDocument(ContinuousProject project) async =>
      saved.add(project.content);

  @override
  Future<void> cleanupImages(String projectId, Set<String> keep) async {}
}

/// The editor's Text style panel: live on the canvas, one undo step at the end.
void main() {
  late FakeEntitlements entitlements;
  setUp(() => entitlements = FakeEntitlements()..isPro.value = true);

  const stroke = TextStroke(color: Color(0xFFD00000), width: .1);

  final undo = find.widgetWithIcon(IconButton, Symbols.undo);
  final redo = find.widgetWithIcon(IconButton, Symbols.redo);
  final panel = find.byType(TextLookPanel);

  TextLayer text(
    String slot,
    double y, {
    TextLook look = const TextLook(),
    Color color = const Color(0xFF111111),
  }) => TextLayer(
    id: 'layer_$slot',
    hidden: false,
    slotId: slot,
    x: 100,
    y: y,
    width: 880,
    fontFamily: 'Inter',
    fontSize: 100,
    fontWeight: 400,
    color: color,
    alignment: 'center',
    letterSpacing: look.letterSpacing,
    lineHeight: look.lineHeight,
    stroke: look.stroke,
    shadow: look.shadow,
    background: look.background,
  );

  Future<void> pumpEditor(
    WidgetTester tester, {
    TextLook look = const TextLook(),
    Color color = const Color(0xFF111111),
    SlotContent content = const SlotContent(),
    Size size = const Size(540, 960),
    ProjectStore? store,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateScreen(
          project: ContinuousProject(
            id: 'p_1',
            name: 'Look',
            updatedAt: DateTime.utc(2026, 12, 30),
            document: Document(
              id: 'd',
              schemaVersion: 4,
              version: 1,
              name: 'Look',
              aspectRatio: '9:16',
              slideWidth: 1080,
              slideHeight: 1920,
              slideCount: 1,
              gutter: 0,
              slideBackgrounds: const [Color(0xFFFFFFFF)],
              layers: [
                text('one', 400, look: look, color: color),
                text('two', 1200),
              ],
            ),
            content: content.withText('one', 'Hello').withText('two', 'World'),
            migrated: false,
          ),
          projects: store,
          entitlements: entitlements,
          fontResolver: testFontResolver,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  CanvasView canvas(WidgetTester tester) => tester.widget<CanvasView>(
    find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
  );

  /// The override the canvas shows, which may not be in the history yet.
  TextLook? shown(WidgetTester tester, [String slot = 'one']) =>
      canvas(tester).content.lookFor(slot);

  bool canUndo(WidgetTester tester) =>
      tester.widget<IconButton>(undo).onPressed != null;

  Finder onCanvas(String what) => find.descendant(
    of: find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
    matching: find.text(what),
  );

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String what) =>
      tap(tester, onCanvas(what).last);

  Future<void> openPanel(WidgetTester tester) async {
    await select(tester, 'Hello');
    await tap(tester, find.text('Style'));
    expect(panel, findsOneWidget);
  }

  Future<void> openTab(WidgetTester tester, String name) async {
    final tab = find.byKey(ValueKey('style-tab-$name'));
    await tester.ensureVisible(tab);
    await tap(tester, tab);
  }

  Finder toggle(String name) => find.byKey(ValueKey('style-switch-$name'));
  Finder slider(String name) => find.byKey(ValueKey('style-$name'));

  Future<void> slide(WidgetTester tester, String name, double dx) async {
    await tester.scrollUntilVisible(
      slider(name),
      40,
      scrollable: find
          .descendant(of: panel, matching: find.byType(Scrollable))
          .at(1),
    );
    await tester.pumpAndSettle();
    await tester.drag(slider(name), Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('spacing shows live, moves the selection box, and is one step', (
    tester,
  ) async {
    await pumpEditor(tester);
    await openPanel(tester);
    expect(find.text('Auto'), findsOneWidget);
    Size chrome() => tester
        .widget<CanvasSelectionOverlay>(find.byType(CanvasSelectionOverlay))
        .size;
    final before = chrome();
    await slide(tester, 'letter', 40);
    await slide(tester, 'letter', 30);
    expect(chrome().width, greaterThan(before.width));
    await slide(tester, 'line', 60);
    expect(chrome().height, greaterThan(before.height));
    final look = shown(tester)!;
    expect(look.letterSpacing, greaterThan(0));
    expect(look.lineHeight, greaterThan(1.4));
    expect(canUndo(tester), isFalse);

    await tap(tester, find.text('Done'));
    expect(panel, findsNothing);
    expect(shown(tester), look);
    expect(find.byKey(const ValueKey('style-active')), findsOneWidget);
    await tap(tester, undo);
    expect(shown(tester), isNull);
    expect(canUndo(tester), isFalse, reason: 'it was a single step');
    await tap(tester, redo);
    expect(shown(tester), look);
  });

  testWidgets('the line height goes back to automatic', (tester) async {
    await pumpEditor(tester, look: const TextLook(lineHeight: 2));
    await openPanel(tester);
    expect(find.text('200'), findsOneWidget);
    await tap(tester, find.text('Auto line height'));
    expect(shown(tester), const TextLook());
    expect(find.text('Auto'), findsOneWidget);
    await tap(tester, find.text('Done'));
    expect(shown(tester), const TextLook(), reason: 'the template says 2');
  });

  testWidgets('Cancel drops it all', (tester) async {
    const mine = TextLook(letterSpacing: .1);
    await pumpEditor(
      tester,
      content: const SlotContent().withLook('one', mine),
    );
    await openPanel(tester);
    await openTab(tester, 'outline');
    await tap(tester, toggle('outline'));
    expect(shown(tester)!.stroke, isNotNull);
    expect(shown(tester)!.letterSpacing, .1);
    await tap(tester, find.text('Cancel'));
    expect(shown(tester), mine);
    expect(canUndo(tester), isFalse);
  });

  testWidgets('Reset goes back to the template and removes the override', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      look: const TextLook(stroke: stroke),
      content: const SlotContent().withLook(
        'one',
        const TextLook(letterSpacing: .1),
      ),
    );
    await openPanel(tester);
    await tap(tester, find.text('Reset'));
    expect(canvas(tester).content.looks, isEmpty);
    await openTab(tester, 'outline');
    expect(tester.widget<Switch>(toggle('outline')).value, isTrue);
    await tap(tester, find.text('Done'));
    expect(canvas(tester).content.looks, isEmpty);
    expect(canUndo(tester), isTrue);
  });

  testWidgets('back to what the template has is no override and no step', (
    tester,
  ) async {
    await pumpEditor(tester);
    await openPanel(tester);
    await openTab(tester, 'shadow');
    await tap(tester, toggle('shadow'));
    await tap(tester, toggle('shadow'));
    await tap(tester, find.text('Done'));
    expect(canvas(tester).content.looks, isEmpty);
    expect(canUndo(tester), isFalse);
  });

  testWidgets('effects start out against the text colour', (tester) async {
    for (final (color, against) in const [
      (Color(0xFF111111), Color(0xFFFFFFFF)),
      (Color(0xFFFAFAFA), Color(0xFF000000)),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await pumpEditor(tester, color: color);
      await openPanel(tester);
      for (final name in ['outline', 'shadow', 'background']) {
        await openTab(tester, name);
        await tap(tester, toggle(name));
      }
      final look = shown(tester)!;
      expect(look.stroke, TextStroke(color: against, width: .06));
      expect(
        look.background,
        TextBackground(color: against, paddingX: .3, paddingY: .15, radius: .2),
      );
      final shadow = look.shadow!;
      expect(shadow.color, const Color(0x80000000));
      expect(shadow.blur, .1);
      expect(shadow.dx, shadow.dy);
      expect(shadow.dx, closeTo(.06 / math.sqrt2, 1e-9));
    }
  });

  testWidgets('each control changes its own value', (tester) async {
    await pumpEditor(tester);
    await openPanel(tester);

    await openTab(tester, 'outline');
    await tap(tester, toggle('outline'));
    await slide(tester, 'thickness', 60);
    expect(shown(tester)!.stroke!.width, greaterThan(.06));

    await openTab(tester, 'shadow');
    await tap(tester, toggle('shadow'));
    await slide(tester, 'blur', 60);
    await slide(tester, 'distance', 60);
    final shadow = shown(tester)!.shadow!;
    expect(shadow.blur, greaterThan(.1));
    expect(shadow.dx, greaterThan(.05));
    expect(shadow.dx, shadow.dy);

    await openTab(tester, 'background');
    await tap(tester, toggle('background'));
    await slide(tester, 'opacity', -80);
    for (final name in ['padding-x', 'padding-y', 'corners']) {
      await slide(tester, name, 60);
    }
    final background = shown(tester)!.background!;
    expect(background.color.a, inExclusiveRange(0, 1));
    expect(background.paddingX, greaterThan(.3));
    expect(background.paddingY, greaterThan(.15));
    expect(background.radius, greaterThan(.2));
  });

  testWidgets('a new colour keeps the opacity', (tester) async {
    await pumpEditor(tester);
    await openPanel(tester);
    await openTab(tester, 'shadow');
    await tap(tester, toggle('shadow'));
    final red = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).color == const Color(0xFFEF4444),
      ),
    );
    await tap(tester, red);
    expect(shown(tester)!.shadow!.color, const Color(0x80EF4444));
  });

  testWidgets('off and on again gives the same effect back', (tester) async {
    await pumpEditor(tester, look: const TextLook(stroke: stroke));
    await openPanel(tester);
    await openTab(tester, 'outline');
    await tap(tester, toggle('outline'));
    expect(shown(tester), const TextLook());
    await tap(tester, toggle('outline'));
    expect(shown(tester), isNull, reason: "the template's own again");
  });

  group('for a free user', () {
    setUp(() => entitlements.isPro.value = false);

    testWidgets('turning an effect on opens the paywall', (tester) async {
      await pumpEditor(tester);
      await openPanel(tester);
      for (final name in ['outline', 'shadow', 'background']) {
        await openTab(tester, name);
        expect(
          find.descendant(of: panel, matching: find.text('PRO')),
          findsOneWidget,
        );
        await tap(tester, toggle(name));
        expect(find.byType(PaywallScreen), findsOneWidget);
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
        expect(shown(tester), isNull);
      }
    });

    testWidgets('spacing is free', (tester) async {
      await pumpEditor(tester);
      await openPanel(tester);
      expect(
        find.descendant(of: panel, matching: find.text('PRO')),
        findsNothing,
      );
      await slide(tester, 'letter', 40);
      await tap(tester, find.text('Done'));
      expect(shown(tester)!.letterSpacing, greaterThan(0));
    });

    testWidgets("the template's own effect shows and can be changed", (
      tester,
    ) async {
      await pumpEditor(tester, look: const TextLook(stroke: stroke));
      await openPanel(tester);
      await openTab(tester, 'outline');
      expect(
        find.descendant(of: panel, matching: find.text('PRO')),
        findsNothing,
      );
      await tap(tester, toggle('outline'));
      await tap(tester, toggle('outline'));
      await slide(tester, 'thickness', 40);
      expect(shown(tester)!.stroke!.width, greaterThan(.1));
      expect(find.byType(PaywallScreen), findsNothing);
    });
  });

  group('leaving without Done or Cancel keeps the look', () {
    Future<void> outlined(WidgetTester tester) async {
      await openPanel(tester);
      await openTab(tester, 'outline');
      await tap(tester, toggle('outline'));
    }

    testWidgets('by selecting something else', (tester) async {
      await pumpEditor(tester);
      await outlined(tester);
      await select(tester, 'World');
      expect(panel, findsNothing);
      expect(shown(tester)!.stroke, isNotNull);
      expect(shown(tester, 'two'), isNull);
      await tap(tester, undo);
      expect(shown(tester), isNull);
    });

    testWidgets('by typing', (tester) async {
      await pumpEditor(tester);
      await outlined(tester);
      await select(tester, 'Hello');
      expect(panel, findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(shown(tester)!.stroke, isNotNull);
      // And from there straight back into the panel.
      await tap(tester, find.text('Style'));
      expect(panel, findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('by going back, which saves it', (tester) async {
      final dir = Directory.systemTemp.createTempSync('text_look_panel_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _RecordingStore(dir);
      await pumpEditor(tester, store: store);
      await outlined(tester);
      await tester.pumpWidget(const SizedBox());
      expect(store.saved.single.lookFor('one')!.stroke, isNotNull);
    });
  });

  testWidgets('Duplicate carries the look over', (tester) async {
    const mine = TextLook(letterSpacing: .1, stroke: stroke);
    await pumpEditor(
      tester,
      content: const SlotContent().withLook('one', mine),
    );
    await select(tester, 'Hello');
    await tap(tester, find.byTooltip('Duplicate'));
    final copy = canvas(tester).document.layers.last as TextLayer;
    expect(copy.slotId, isNot('one'));
    expect(effectiveLook(copy, canvas(tester).content), mine);
  });

  testWidgets('Delete takes the look along; undo brings both back', (
    tester,
  ) async {
    const mine = TextLook(stroke: stroke);
    await pumpEditor(
      tester,
      content: const SlotContent().withLook('one', mine),
    );
    await select(tester, 'Hello');
    await tap(tester, find.byTooltip('Delete'));
    expect(canvas(tester).content.looks, isEmpty);
    await tap(tester, undo);
    expect(shown(tester), mine);
  });

  testWidgets('bar and panel fit a 360dp phone', (tester) async {
    entitlements.isPro.value = false;
    await pumpEditor(
      tester,
      size: const Size(360, 740),
      look: const TextLook(
        stroke: stroke,
        background: TextBackground(
          color: Color(0xFFFFFFFF),
          paddingX: .3,
          paddingY: .15,
          radius: .2,
        ),
      ),
    );
    await openPanel(tester);
    for (final name in ['outline', 'shadow', 'background', 'spacing']) {
      await openTab(tester, name);
      expect(tester.takeException(), isNull);
    }
  });
}
