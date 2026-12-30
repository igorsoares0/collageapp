import 'dart:io';

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/color_adjust.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/screens/export_screen.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/screens/trim_screen.dart';
import 'package:collageapp/src/widgets/adjust_panel.dart';
import 'package:collageapp/src/widgets/clip_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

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

/// The editor's Adjust panel: live on the canvas, one undo step at the end.
void main() {
  late FakeVideoService service;
  late FakeEntitlements entitlements;

  setUp(() {
    VideoPlayerPlatform.instance = FakeVideoPlayer();
    service = FakeVideoService();
    entitlements = FakeEntitlements()..isPro.value = true;
  });

  final undo = find.widgetWithIcon(IconButton, Symbols.undo);
  final redo = find.widgetWithIcon(IconButton, Symbols.redo);
  final panel = find.byType(AdjustPanel);
  final activeMark = find.byKey(const ValueKey('adjust-active'));

  SlotContent photo() =>
      const SlotContent().withImage('slot_1', MemoryImage(png()));
  SlotContent video() => const SlotContent().withVideo(
    'slot_1',
    clipOf('/v/a.mp4'),
    MemoryImage(png()),
  );

  Future<void> pumpEditor(
    WidgetTester tester,
    SlotContent content, {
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
            updatedAt: DateTime.utc(2026, 12, 29),
            document: videoDocument(slides: 2),
            content: content,
            migrated: false,
          ),
          projects: store,
          entitlements: entitlements,
          videoService: service,
          fontResolver: testFontResolver,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  CanvasView canvas(WidgetTester tester) => tester.widget<CanvasView>(
    find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
  );

  /// What the canvas shows, which may not be in the history yet.
  ColorAdjust? shown(WidgetTester tester, [String slot = 'slot_1']) =>
      canvas(tester).content.adjustFor(slot);

  bool canUndo(WidgetTester tester) =>
      tester.widget<IconButton>(undo).onPressed != null;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  /// Off-centre: a slot's centre is its pick target.
  Future<void> selectSlot(WidgetTester tester, {int slide = 0}) async {
    final rect = tester.getRect(
      find.byKey(ValueKey('slide-background-$slide')),
    );
    await tester.tapAt(
      rect.center + Offset(rect.width * -.2, -rect.width * .2),
    );
    await tester.pumpAndSettle();
  }

  /// Both slides on screen, and room for the export screen in the wide test font.
  const wide = Size(1200, 960);

  Future<void> openPanel(
    WidgetTester tester, [
    SlotContent? content,
    Size size = const Size(540, 960),
    ProjectStore? store,
  ]) async {
    await pumpEditor(tester, content ?? photo(), size: size, store: store);
    await selectSlot(tester);
    await tap(tester, find.text('Adjust'));
    expect(panel, findsOneWidget);
  }

  Future<void> openSliders(WidgetTester tester) =>
      tap(tester, find.byKey(const ValueKey('adjust-tab-adjust')));

  Finder slider(String name) => find.byKey(ValueKey('adjust-$name'));

  Future<void> slide(WidgetTester tester, String name, double dx) async {
    await tester.ensureVisible(slider(name));
    await tester.pumpAndSettle();
    await tester.drag(slider(name), Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  Future<void> pickFilter(WidgetTester tester, String id) async {
    final tile = find.byKey(ValueKey('filter-$id'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tap(tester, tile);
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  Future<void> export(WidgetTester tester) async {
    await tester.tap(find.text('Export'));
    await until(tester, () => tester.any(find.byType(ExportScreen)));
  }

  testWidgets('sliders show live and leave one undo step, on Done', (
    tester,
  ) async {
    await openPanel(tester);
    await openSliders(tester);
    await slide(tester, 'brightness', 60);
    await slide(tester, 'brightness', 20);
    await slide(tester, 'warmth', -60);
    final look = shown(tester)!;
    expect(look.brightness, greaterThan(0));
    expect(look.warmth, lessThan(0));
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is CanvasView && w.exportKey != null,
        ),
        matching: find.byType(ColorFiltered),
      ),
      findsOneWidget,
    );

    await tap(tester, find.text('Done'));
    expect(panel, findsNothing);
    expect(shown(tester), look);
    expect(activeMark, findsOneWidget);

    await tap(tester, undo);
    expect(shown(tester), isNull);
    expect(activeMark, findsNothing);
    expect(canUndo(tester), isFalse, reason: 'it was a single step');
    await tap(tester, redo);
    expect(shown(tester), look);
  });

  testWidgets('history is out of reach while the panel is open', (
    tester,
  ) async {
    await pumpEditor(tester, photo());
    await selectSlot(tester);
    await tap(tester, find.byTooltip('Duplicate'));
    expect(canUndo(tester), isTrue);
    await tap(tester, find.text('Adjust'));
    expect(canUndo(tester), isFalse);
    await tap(tester, find.text('Cancel'));
    expect(canUndo(tester), isTrue);
  });

  testWidgets('Cancel goes back to the look the panel opened on', (
    tester,
  ) async {
    const before = ColorAdjust(preset: 'mono', contrast: .3);
    await openPanel(tester, photo().withAdjust('slot_1', before));
    await pickFilter(tester, 'vivid');
    expect(shown(tester)!.preset, 'vivid');
    expect(shown(tester)!.contrast, .3, reason: 'the sliders are their own');
    await tap(tester, find.text('Cancel'));
    expect(shown(tester), before);
    expect(canUndo(tester), isFalse);
  });

  testWidgets('a touch on the panel as it fades out is harmless', (
    tester,
  ) async {
    await openPanel(tester);
    await pickFilter(tester, 'mono');
    final reset = tester.getCenter(find.text('Reset'));
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tapAt(reset);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(shown(tester), const ColorAdjust(preset: 'mono'));
  });

  testWidgets('Done with nothing changed is no step', (tester) async {
    await openPanel(tester);
    await tap(tester, find.text('Done'));
    expect(canUndo(tester), isFalse);
  });

  testWidgets('Reset clears it all, and Done then removes the entry', (
    tester,
  ) async {
    await openPanel(
      tester,
      photo().withAdjust(
        'slot_1',
        const ColorAdjust(preset: 'film', intensity: .5, fade: .5),
      ),
    );
    await tap(tester, find.text('Reset'));
    expect(shown(tester), isNull);
    await tap(tester, find.text('Done'));
    expect(canvas(tester).content.adjusts, isEmpty);
    expect(canUndo(tester), isTrue);
  });

  testWidgets('a double tap puts one slider back', (tester) async {
    await openPanel(
      tester,
      photo().withAdjust(
        'slot_1',
        const ColorAdjust(contrast: .5, saturation: .5),
      ),
    );
    await openSliders(tester);
    final centre = tester.getCenter(slider('contrast'));
    // Off its thumb: neither tap may move it first.
    await tester.tapAt(centre - const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(centre - const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(shown(tester), const ColorAdjust(saturation: .5));
  });

  testWidgets('a filter comes at full intensity, which can be turned down', (
    tester,
  ) async {
    await openPanel(tester);
    expect(slider('intensity'), findsNothing);
    await pickFilter(tester, 'golden');
    expect(shown(tester), const ColorAdjust(preset: 'golden'));
    expect(find.text('100'), findsOneWidget);
    await slide(tester, 'intensity', -80);
    final intensity = shown(tester)!.intensity;
    expect(intensity, inExclusiveRange(0, 1));
    // The filter in use: nothing to change, and the slider stays.
    await pickFilter(tester, 'golden');
    expect(shown(tester)!.intensity, intensity);
    expect(slider('intensity'), findsOneWidget);
    await pickFilter(tester, 'cool');
    expect(shown(tester), const ColorAdjust(preset: 'cool'));
    await pickFilter(tester, 'none');
    expect(shown(tester), isNull);
    expect(slider('intensity'), findsNothing);
  });

  group('for a free user', () {
    setUp(() => entitlements.isPro.value = false);

    testWidgets('a PRO filter opens the paywall and is not applied', (
      tester,
    ) async {
      await openPanel(tester);
      expect(
        find.descendant(of: panel, matching: find.text('PRO')),
        findsNWidgets(8),
      );
      await pickFilter(tester, 'warm');
      await pickFilter(tester, 'noir');
      expect(find.byType(PaywallScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(shown(tester), const ColorAdjust(preset: 'warm'));
    });

    testWidgets('every adjustment works', (tester) async {
      await openPanel(tester);
      await openSliders(tester);
      for (final name in [
        'brightness',
        'contrast',
        'saturation',
        'warmth',
        'fade',
      ]) {
        await slide(tester, name, 50);
      }
      final look = shown(tester)!;
      expect([
        look.brightness,
        look.contrast,
        look.saturation,
        look.warmth,
        look.fade,
      ], everyElement(greaterThan(0)));
      expect(find.byType(PaywallScreen), findsNothing);
    });
  });

  group('leaving without Done or Cancel keeps the look', () {
    testWidgets('by selecting something else', (tester) async {
      await openPanel(tester, photo(), wide);
      await pickFilter(tester, 'mono');
      await selectSlot(tester, slide: 1);
      expect(panel, findsNothing);
      expect(shown(tester), const ColorAdjust(preset: 'mono'));
      expect(shown(tester, 'slot_2'), isNull);
      await tap(tester, undo);
      expect(shown(tester), isNull);
    });

    testWidgets('by exporting', (tester) async {
      await openPanel(tester, photo(), wide);
      await pickFilter(tester, 'mono');
      await export(tester);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(shown(tester), const ColorAdjust(preset: 'mono'));
      expect(canUndo(tester), isTrue);
    });

    testWidgets('by going back, which saves it', (tester) async {
      final dir = Directory.systemTemp.createTempSync('adjust_panel_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _RecordingStore(dir);
      await openPanel(tester, photo(), wide, store);
      await tester.pumpWidget(const SizedBox());
      expect(store.saved, isEmpty, reason: 'nothing was changed');

      await openPanel(tester, photo(), wide, store);
      await pickFilter(tester, 'mono');
      await tester.pumpWidget(const SizedBox());
      expect(
        store.saved.single.adjustFor('slot_1'),
        const ColorAdjust(preset: 'mono'),
      );
    });
  });

  testWidgets('a video exports with its matrix, or none without a look', (
    tester,
  ) async {
    const look = ColorAdjust(preset: 'warm', intensity: .5, contrast: .2);
    await pumpEditor(
      tester,
      video()
          .withVideo('slot_2', clipOf('/v/b.mp4'), MemoryImage(png()))
          .withAdjust('slot_1', look),
      size: wide,
    );
    await export(tester);
    await until(tester, () => service.jobs.length == 2);
    expect(service.jobs.first.clip.path, '/v/a.mp4');
    expect(service.jobs.first.colorMatrix, look.toMatrix());
    expect(service.jobs.last.colorMatrix, isNull);
  });

  testWidgets('Duplicate carries the look over', (tester) async {
    const look = ColorAdjust(preset: 'cool', fade: .2);
    await pumpEditor(tester, photo().withAdjust('slot_1', look));
    await selectSlot(tester);
    await tap(tester, find.byTooltip('Duplicate'));
    final copy = canvas(tester).document.layers.last as ImageLayer;
    expect(copy.slotId, isNot('slot_1'));
    expect(shown(tester, copy.slotId), look);
  });

  testWidgets('Delete takes the look along; undo brings both back', (
    tester,
  ) async {
    const look = ColorAdjust(fade: .2);
    await pumpEditor(tester, photo().withAdjust('slot_1', look));
    await selectSlot(tester);
    await tap(tester, find.byTooltip('Delete'));
    expect(canvas(tester).content.adjusts, isEmpty);
    await tap(tester, undo);
    expect(shown(tester), look);
  });

  testWidgets('a video previews its look in the bar and while trimming', (
    tester,
  ) async {
    const look = ColorAdjust(preset: 'warm');
    await pumpEditor(tester, video().withAdjust('slot_1', look));
    await selectSlot(tester);
    ClipPlayer player() =>
        tester.widget<ClipPlayer>(find.byType(ClipPlayer).last);
    expect(player().adjust, look);
    await tap(tester, find.text('Trim'));
    expect(find.byType(TrimScreen), findsOneWidget);
    expect(player().adjust, look);
    await tap(tester, find.text('Cancel'));

    // And its panel works on the still.
    await tap(tester, find.text('Adjust'));
    await pickFilter(tester, 'mono');
    await tap(tester, find.text('Done'));
    expect(player().adjust, const ColorAdjust(preset: 'mono'));
  });

  testWidgets('an empty slot has nothing to adjust', (tester) async {
    await pumpEditor(tester, const SlotContent());
    await selectSlot(tester);
    expect(find.text('Add photo or video'), findsOneWidget);
    expect(find.text('Adjust'), findsNothing);
  });

  testWidgets('bars and panel fit a 360dp phone', (tester) async {
    entitlements.isPro.value = false;
    await pumpEditor(
      tester,
      photo().withAdjust('slot_1', const ColorAdjust(preset: 'mono')),
      size: const Size(360, 740),
    );
    await selectSlot(tester);
    expect(find.text('Remove background'), findsOneWidget);
    await tap(tester, find.text('Adjust'));
    expect(slider('intensity'), findsOneWidget);
    await openSliders(tester);
    expect(tester.takeException(), isNull);
  });
}
