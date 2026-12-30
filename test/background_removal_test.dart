import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:collageapp/src/api/background_remover.dart';
import 'package:collageapp/src/api/entitlements.dart';
import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/migrate_v4.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

TextStyle testFontResolver(String family, TextStyle base) => base;

// 1×1 transparent PNG — enough to decode. A fresh list per call: MemoryImage
// compares by the identity of its bytes, so each call is a distinct picture.
Uint8List png() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQ'
  'DwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Answers when the test says so, without any platform channel.
class FakeBackgroundRemover extends BackgroundRemover {
  final calls = <Uint8List>[];
  late Completer<CutoutResult> _pending;

  void answer(CutoutResult result) => _pending.complete(result);

  @override
  Future<CutoutResult> removeBackground(Uint8List imageBytes) {
    calls.add(imageBytes);
    // Created here, not up front: a Completer from setUp lives outside the
    // test's fake-async zone and would never deliver.
    _pending = Completer();
    return _pending.future;
  }
}

class FakeEntitlements extends EntitlementsService {
  @override
  Future<void> init() async {}

  @override
  Future<List<Package>> packages() async => const [];
}

/// A blue slide with one centred photo slot.
final template = Template.fromJson({
  'id': 't_cutout',
  'version': 1,
  'name': 'cutout test',
  'aspectRatio': '1:1',
  'canvas': {'width': 400, 'height': 400, 'backgroundColor': '#0000FF'},
  'layers': [
    {
      'id': 'img1',
      'type': 'image',
      'slotId': 'slot_1',
      'x': 100,
      'y': 100,
      'width': 200,
      'height': 200,
    },
  ],
});

void main() {
  group('SlotContent', () {
    final photo = MemoryImage(png());
    final cutout = MemoryImage(png());

    test('a cutout shows instead of the photo and never replaces it', () {
      final filled = const SlotContent().withImage('a', photo);
      expect(filled.displayImageFor('a'), photo);

      final cut = filled.withCutout('a', cutout);
      expect(cut.displayImageFor('a'), cutout);
      expect(cut.imageFor('a'), photo);

      final restored = cut.withoutCutout('a');
      expect(restored.displayImageFor('a'), photo);
      expect(restored.cutouts, isEmpty);
    });

    test('a new photo drops only its own slot\'s cutout', () {
      final next = MemoryImage(png());
      final content = const SlotContent()
          .withImage('a', photo)
          .withImage('b', photo)
          .withCutout('a', cutout)
          .withCutout('b', cutout)
          .withImage('a', next);
      expect(content.displayImageFor('a'), next);
      expect(content.displayImageFor('b'), cutout);
    });

    test('cutouts survive other edits and the panel-scope strip', () {
      final content = const SlotContent()
          .withImage('a', photo)
          .withCutout('a', cutout)
          .withScale('a', 2)
          .withoutPanelScopedOverrides();
      expect(content.displayImageFor('a'), cutout);
    });
  });

  group('BackgroundRemover', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(
      'studio.collage.collageapp/background_remover',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<CutoutResult> replying(Future<Object?> Function() reply) {
      messenger.setMockMethodCallHandler(channel, (_) => reply());
      return BackgroundRemover().removeBackground(png());
    }

    test('maps every native outcome', () async {
      final bytes = png();
      final ok = await replying(() async => {'outcome': 'ok', 'png': bytes});
      expect(ok.outcome, CutoutOutcome.ok);
      expect(ok.png, bytes);
      for (final outcome in [
        CutoutOutcome.noSubject,
        CutoutOutcome.modelUnavailable,
        CutoutOutcome.failed,
      ]) {
        final result = await replying(() async => {'outcome': outcome.name});
        expect(result.outcome, outcome);
        expect(result.png, isNull);
      }
    });

    test('anything unexpected is a failure, never a throw', () async {
      for (final reply in <Future<Object?> Function()>[
        () async => null,
        () async => {'outcome': 'ok'},
        () async => {'outcome': 'brand-new'},
        () async => throw PlatformException(code: 'boom'),
      ]) {
        expect((await replying(reply)).outcome, CutoutOutcome.failed);
      }
      // No native side at all.
      messenger.setMockMethodCallHandler(channel, null);
      expect(
        (await BackgroundRemover().removeBackground(png())).outcome,
        CutoutOutcome.failed,
      );
    });
  });

  group('persistence', () {
    late Directory dir;
    late ProjectStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('background_removal_test');
      store = ProjectStore(dirOverride: dir);
    });
    tearDown(() async {
      for (var attempt = 0; ; attempt++) {
        try {
          await dir.delete(recursive: true);
          return;
        } on FileSystemException {
          if (attempt >= 4) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    Future<({File photo, File cutout})> saveProject() async {
      final photo = await store.saveImage('p_1', 'img_1.jpg', png());
      final cutout = await store.saveImage('p_1', 'cut_1.png', png());
      await store.save(
        Project(
          id: 'p_1',
          name: 'Cut',
          updatedAt: DateTime.utc(2026, 12, 29),
          template: template,
          content: const SlotContent()
              .withImage('slot_1', FileImage(photo))
              .withCutout('slot_1', FileImage(cutout)),
        ),
      );
      return (photo: photo, cutout: cutout);
    }

    String? shown(SlotContent content) =>
        switch (content.displayImageFor('slot_1')) {
          final ImageProvider image => imageFileName(image),
          null => null,
        };

    test('a cutout is saved next to its photo and loads back', () async {
      await saveProject();
      for (final content in [
        (await store.load('p_1'))!.content,
        (await store.loadAsDocument('p_1'))!.content,
      ]) {
        expect(shown(content), 'cut_1.png');
        expect(imageFileName(content.imageFor('slot_1')!), 'img_1.jpg');
      }
    });

    test('a cutout whose file vanished falls back to the photo', () async {
      final files = await saveProject();
      await files.cutout.delete();
      final content = (await store.loadAsDocument('p_1'))!.content;
      expect(content.cutouts, isEmpty);
      expect(shown(content), 'img_1.jpg');
    });

    testWidgets('leaving the editor keeps the cutout\'s file and drops '
        'orphans', (tester) async {
      late ({File photo, File cutout}) files;
      late File orphan;
      late ContinuousProject project;
      await tester.runAsync(() async {
        files = await saveProject();
        orphan = await store.saveImage('p_1', 'cut_0.png', png());
        project = (await store.loadAsDocument('p_1'))!;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: TemplateScreen(
            project: project,
            projects: store,
            fontResolver: testFontResolver,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 200 && orphan.existsSync(); i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(orphan.existsSync(), isFalse, reason: 'the cleanup never ran');
      expect(files.photo.existsSync(), isTrue);
      expect(files.cutout.existsSync(), isTrue);
    });
  });

  group('photo bar', () {
    late FakeBackgroundRemover remover;
    late FakeEntitlements entitlements;
    late MemoryImage photo;

    setUp(() {
      remover = FakeBackgroundRemover();
      entitlements = FakeEntitlements()..isPro.value = true;
      photo = MemoryImage(png());
    });

    final remove = find.text('Remove background');
    final restore = find.text('Restore original');
    final undo = find.widgetWithIcon(IconButton, Symbols.undo);
    final redo = find.widgetWithIcon(IconButton, Symbols.redo);

    /// How many canvas slots paint [image]. The bar's own thumbnail is a small
    /// Image outside the canvas, hence the scoping.
    int painted(WidgetTester tester, ImageProvider image) => tester
        .widgetList<Image>(
          find.descendant(
            of: find.byType(CanvasView),
            matching: find.byType(Image),
          ),
        )
        .where((w) => w.image == image)
        .length;

    Future<void> tapCanvasCentre(WidgetTester tester) async {
      await tester.tapAt(
        tester.getRect(find.byKey(const ValueKey('slide-background-0'))).center,
      );
      await tester.pumpAndSettle();
    }

    /// Opens a project whose slot holds [photo] (or nothing), slot selected.
    Future<void> pumpEditor(WidgetTester tester, {bool filled = true}) async {
      tester.view.physicalSize = const Size(540, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final migrated = migrateToV4(
        template,
        filled
            ? const SlotContent().withImage('slot_1', photo)
            : const SlotContent(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TemplateScreen(
            project: ContinuousProject(
              id: 'p_1',
              name: 'Cut',
              updatedAt: DateTime.utc(2026, 12, 29),
              document: migrated.document,
              content: migrated.content,
              migrated: true,
            ),
            entitlements: entitlements,
            backgroundRemover: remover,
            fontResolver: testFontResolver,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Off-centre when empty: the centre is the pick target.
      final slide = tester.getRect(
        find.byKey(const ValueKey('slide-background-0')),
      );
      await tester.tapAt(
        filled
            ? slide.center
            : slide.center + Offset(slide.width * 0.2, slide.height * 0.2),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(filled ? 'Replace' : 'Add photo or video'),
        findsOneWidget,
      );
    }

    /// Removes the background, answering with a fresh cutout.
    Future<MemoryImage> cutOut(WidgetTester tester) async {
      final bytes = png();
      await tester.tap(remove);
      await tester.pump();
      remover.answer(CutoutResult(CutoutOutcome.ok, bytes));
      await tester.pumpAndSettle();
      return MemoryImage(bytes);
    }

    testWidgets('an empty slot offers no background removal', (tester) async {
      await pumpEditor(tester, filled: false);
      expect(remove, findsNothing);
      expect(restore, findsNothing);
    });

    testWidgets('removes, restores, and both undo and redo', (tester) async {
      await pumpEditor(tester);
      final cutout = await cutOut(tester);
      expect(remover.calls.single, same(photo.bytes));
      expect(painted(tester, cutout), 1);
      expect(painted(tester, photo), 0);
      expect(remove, findsNothing);

      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(painted(tester, photo), 1);
      expect(remove, findsOneWidget);

      await tester.tap(undo); // the restore
      await tester.pumpAndSettle();
      expect(painted(tester, cutout), 1);
      await tester.tap(undo); // the removal
      await tester.pumpAndSettle();
      expect(painted(tester, photo), 1);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);

      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(painted(tester, cutout), 1);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(painted(tester, photo), 1);
    });

    testWidgets('shows progress and ignores taps while it works', (
      tester,
    ) async {
      await pumpEditor(tester);
      final ring = find.descendant(
        of: find.byType(SecondaryButton),
        matching: find.byType(CircularProgressIndicator),
      );
      expect(ring, findsNothing);
      await tester.tap(remove);
      await tester.pump();
      expect(ring, findsOneWidget);
      await tester.tap(remove);
      await tester.pump();
      expect(remover.calls, hasLength(1));

      remover.answer(CutoutResult(CutoutOutcome.ok, png()));
      await tester.pumpAndSettle();
      expect(ring, findsNothing);
      expect(restore, findsOneWidget);
    });

    for (final (outcome, message) in [
      (CutoutOutcome.noSubject, "Couldn't find a subject in this photo."),
      (
        CutoutOutcome.modelUnavailable,
        'Getting background removal ready. Try again in a moment.',
      ),
      (CutoutOutcome.failed, "Couldn't remove the background. Try again."),
    ]) {
      testWidgets('${outcome.name} says so and changes nothing', (
        tester,
      ) async {
        await pumpEditor(tester);
        await tester.tap(remove);
        await tester.pump();
        remover.answer(CutoutResult(outcome));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(message), findsOneWidget);
        expect(painted(tester, photo), 1);
        expect(remove, findsOneWidget);
        expect(tester.widget<IconButton>(undo).onPressed, isNull);
      });
    }

    testWidgets('a result for a slot the user left is dropped', (tester) async {
      await pumpEditor(tester);
      await tester.tap(remove);
      await tester.pump();
      await tester.tap(find.byTooltip('Done'));
      await tester.pumpAndSettle();
      remover.answer(CutoutResult(CutoutOutcome.ok, png()));
      await tester.pumpAndSettle();
      expect(painted(tester, photo), 1);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);

      // And the button is ready again on the next visit.
      await tapCanvasCentre(tester);
      expect(remove, findsOneWidget);
      await cutOut(tester);
      expect(restore, findsOneWidget);
    });

    testWidgets('closing the editor mid-way is harmless', (tester) async {
      await pumpEditor(tester);
      await tester.tap(remove);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      remover.answer(CutoutResult(CutoutOutcome.ok, png()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('duplicating a cut photo duplicates the cutout', (
      tester,
    ) async {
      await pumpEditor(tester);
      final cutout = await cutOut(tester);
      await tester.tap(find.byTooltip('Duplicate'));
      await tester.pumpAndSettle();
      expect(painted(tester, cutout), 2);

      // The copy (selected) has its own original to go back to.
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(painted(tester, cutout), 1);
      expect(painted(tester, photo), 1);
    });

    testWidgets('free user: PRO mark, and the tap opens the paywall', (
      tester,
    ) async {
      entitlements.isPro.value = false;
      await pumpEditor(tester);
      expect(find.text('PRO'), findsOneWidget);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsOneWidget);
      expect(remover.calls, isEmpty);

      // Bought: back in the editor the mark is gone and the action works.
      entitlements.isPro.value = true;
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('PRO'), findsNothing);
      await cutOut(tester);
      expect(restore, findsOneWidget);
    });

    testWidgets('pro user: no mark, no paywall', (tester) async {
      await pumpEditor(tester);
      expect(find.text('PRO'), findsNothing);
      await tester.tap(remove);
      await tester.pump();
      expect(find.byType(PaywallScreen), findsNothing);
      expect(remover.calls, hasLength(1));
    });
  });

  testWidgets('the exported slide shows its background around the subject', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<MemoryImage> picture(void Function(Canvas) paint) async {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder));
      final image = await recorder.endRecording().toImage(200, 200);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return MemoryImage(data!.buffer.asUint8List());
    }

    final green = Paint()..color = const Color(0xFF00FF00);
    final red = Paint()..color = const Color(0xFFFF0000);
    late MemoryImage photo, cutout;
    await tester.runAsync(() async {
      photo = await picture((c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 200, 200), green);
        c.drawCircle(const Offset(100, 100), 50, red);
      });
      cutout = await picture(
        (c) => c.drawCircle(const Offset(100, 100), 50, red),
      );
    });

    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateCanvas(
          template: template,
          content: const SlotContent()
              .withImage('slot_1', photo)
              .withCutout('slot_1', cutout),
          fontResolver: testFontResolver,
          exportKey: key,
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(cutout, tester.element(find.byType(TemplateCanvas))),
    );
    await tester.pumpAndSettle();

    final pixels = (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(await capturePng(key, 400));
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (400, 400));
      return image.toByteData();
    }))!;
    (int, int, int) at(int x, int y) {
      final i = (y * 400 + x) * 4;
      return (
        pixels.getUint8(i),
        pixels.getUint8(i + 1),
        pixels.getUint8(i + 2),
      );
    }

    expect(at(200, 200), (255, 0, 0), reason: 'the subject');
    expect(at(110, 110), (0, 0, 255), reason: 'inside the slot, cut away');
    expect(at(20, 20), (0, 0, 255), reason: 'outside the slot');
    // No halo: across the subject's edge there is only red blending into the
    // slide's blue — a white or black fringe, or the photo's green, would show
    // up as green, or as red and blue not adding up.
    for (var x = 130; x < 200; x++) {
      final (r, g, b) = at(x, 200);
      expect(g, 0, reason: 'x=$x');
      expect(r + b, inInclusiveRange(250, 260), reason: 'x=$x');
    }
  });
}
