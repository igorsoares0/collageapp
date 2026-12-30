import 'dart:async';

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/api/video_service.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/model/video_clip.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/screens/export_screen.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/screens/trim_screen.dart';
import 'package:collageapp/src/widgets/clip_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'video_support.dart';

/// The gallery, answering with [picked].
class FakePicker extends ImagePickerPlatform {
  List<XFile> picked = const [];

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async => picked;
}

XFile video(String name) => XFile('/gallery/$name');
XFile photo() => XFile.fromData(png(), name: 'p.png');

void main() {
  late FakePicker picker;
  late FakeVideoService service;
  late FakeEntitlements entitlements;
  late FakeVideoPlayer player;

  setUp(() {
    ImagePickerPlatform.instance = picker = FakePicker();
    VideoPlayerPlatform.instance = player = FakeVideoPlayer();
    service = FakeVideoService();
    entitlements = FakeEntitlements()..isPro.value = true;
  });

  final undo = find.widgetWithIcon(IconButton, Symbols.undo);
  final redo = find.widgetWithIcon(IconButton, Symbols.redo);
  final trim = find.text('Trim');

  Future<void> pumpEditor(
    WidgetTester tester, {
    SlotContent content = const SlotContent(),
    int slides = 1,
  }) async {
    tester.view.physicalSize = const Size(540, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateScreen(
          project: ContinuousProject(
            id: 'p_1',
            name: 'Video',
            updatedAt: DateTime.utc(2026, 12, 29),
            document: videoDocument(slides: slides),
            content: content,
            migrated: false,
          ),
          entitlements: entitlements,
          videoService: service,
          fontResolver: testFontResolver,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  SlotContent contentOf(WidgetTester tester) => tester
      .widget<CanvasView>(
        find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
      )
      .content;

  Document documentOf(WidgetTester tester) => tester
      .widget<CanvasView>(
        find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
      )
      .document;

  /// Off-centre: an empty slot's centre is its pick target, and a video's
  /// badge is at the bottom.
  Future<void> selectSlot(WidgetTester tester, {int slide = 0}) async {
    final rect = tester.getRect(
      find.byKey(ValueKey('slide-background-$slide')),
    );
    await tester.tapAt(rect.center + Offset(rect.width * .2, -rect.width * .2));
    await tester.pumpAndSettle();
  }

  SlotContent withVideo([VideoClip? clip]) => const SlotContent().withVideo(
    'slot_1',
    clip ?? clipOf('/v/a.mp4'),
    MemoryImage(png()),
  );

  group('toolbar', () {
    Future<void> pick(WidgetTester tester, List<XFile> files) async {
      picker.picked = files;
      await tester.tap(find.text('Photo/Video'));
      await tester.pumpAndSettle();
    }

    testWidgets('one video becomes a video element, in one undo step', (
      tester,
    ) async {
      // Longer than a clip may be: it comes in cut to the first minute.
      service.info = const VideoInfo(
        durationMs: 200000,
        width: 1080,
        height: 1920,
        hasAudio: true,
      );
      await pumpEditor(tester);
      await pick(tester, [video('a.MOV')]);

      final layer = documentOf(tester).layers.last as ImageLayer;
      final clip = contentOf(tester).videoFor(layer.slotId)!;
      expect(clip.path, '/gallery/a.MOV');
      expect((clip.trimStartMs, clip.trimEndMs), (0, 60000));
      expect(clip.muted, isFalse);
      expect(service.posters.single.timeMs, 0);
      // It arrives selected, with the video bar up.
      expect(trim, findsOneWidget);

      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(documentOf(tester).layers, hasLength(1));
      expect(contentOf(tester).videos, isEmpty);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(contentOf(tester).hasVideo(layer.slotId), isTrue);
    });

    testWidgets('photos picked along with a video go on without it', (
      tester,
    ) async {
      await pumpEditor(tester);
      await pick(tester, [photo(), video('a.mp4'), photo()]);
      expect(find.text('Videos go in one at a time.'), findsOneWidget);
      expect(find.text('Choose a layout'), findsOneWidget);
      expect(find.text('2 photos'), findsOneWidget);
      expect(service.probed, isEmpty);
    });

    testWidgets('two videos insert nothing', (tester) async {
      await pumpEditor(tester);
      await pick(tester, [video('a.mp4'), video('b.mp4')]);
      expect(find.text('Videos go in one at a time.'), findsOneWidget);
      expect(documentOf(tester).layers, hasLength(1));
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
    });

    testWidgets('a second video on the slide is refused', (tester) async {
      await pumpEditor(tester, content: withVideo());
      await pick(tester, [video('b.mp4')]);
      expect(find.text('One video per slide for now.'), findsOneWidget);
      expect(contentOf(tester).videos, hasLength(1));
      expect(documentOf(tester).layers, hasLength(1));
    });

    testWidgets('an unreadable video says so', (tester) async {
      service.info = null;
      await pumpEditor(tester);
      await pick(tester, [video('a.mp4')]);
      expect(find.text("This video can't be used."), findsOneWidget);
      expect(documentOf(tester).layers, hasLength(1));
    });

    testWidgets('a free user meets the paywall and nothing is inserted', (
      tester,
    ) async {
      entitlements.isPro.value = false;
      await pumpEditor(tester);
      await pick(tester, [video('a.mp4')]);
      expect(find.byType(PaywallScreen), findsOneWidget);
      expect(service.probed, isEmpty);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(documentOf(tester).layers, hasLength(1));
    });
  });

  group('replace', () {
    testWidgets('swaps a photo for a video and back', (tester) async {
      await pumpEditor(
        tester,
        content: const SlotContent().withImage('slot_1', MemoryImage(png())),
      );
      await selectSlot(tester);
      expect(find.text('Remove background'), findsOneWidget);

      picker.picked = [video('a.mp4')];
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.path, '/gallery/a.mp4');
      expect(find.text('Remove background'), findsNothing);

      picker.picked = [photo()];
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(contentOf(tester).videos, isEmpty);
      expect(contentOf(tester).imageFor('slot_1'), isNotNull);
      expect(trim, findsNothing);
    });

    testWidgets('a video may replace itself, but not join another', (
      tester,
    ) async {
      final doc = videoDocument(slides: 2);
      // slot_2 was dragged onto slide 1, which already has a video.
      await pumpEditor(
        tester,
        slides: 2,
        content: withVideo()
            .withOffset('slot_1', const Offset(0, -130))
            .withOffset('slot_2', Offset(-doc.slideWidth, 130)),
      );
      picker.picked = [video('b.mp4')];
      final slide = tester.getRect(
        find.byKey(const ValueKey('slide-background-0')),
      );
      final unit = slide.width / 400;
      await tester.tapAt(slide.topLeft + const Offset(120, 440) * unit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add photo or video'));
      await tester.pumpAndSettle();
      expect(find.text('One video per slide for now.'), findsOneWidget);
      expect(contentOf(tester).hasVideo('slot_2'), isFalse);

      await tester.tapAt(slide.topLeft + const Offset(120, 40) * unit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.path, '/gallery/b.mp4');
    });
  });

  group('video bar', () {
    testWidgets('offers trim and sound, not background removal', (
      tester,
    ) async {
      await pumpEditor(tester, content: withVideo());
      await selectSlot(tester);
      expect(find.text('VIDEO · SLOT 1'), findsOneWidget);
      expect(trim, findsOneWidget);
      expect(find.text('Sound on'), findsOneWidget);
      expect(find.text('Remove background'), findsNothing);
      expect(find.text('PRO'), findsNothing);
    });

    testWidgets('has no sound switch for a silent file', (tester) async {
      await pumpEditor(
        tester,
        content: withVideo(clipOf('/v/a.mp4', hasAudio: false)),
      );
      await selectSlot(tester);
      expect(trim, findsOneWidget);
      expect(find.textContaining('Sound'), findsNothing);
    });

    testWidgets('fits a 360dp phone, PRO mark included', (tester) async {
      entitlements.isPro.value = false;
      await pumpEditor(tester, content: withVideo());
      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle();
      await selectSlot(tester);
      expect(trim, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the sound switch undoes and redoes', (tester) async {
      await pumpEditor(tester, content: withVideo());
      await selectSlot(tester);
      await tester.tap(find.text('Sound on'));
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.muted, isTrue);
      expect(find.text('Sound off'), findsOneWidget);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.muted, isFalse);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.muted, isTrue);
    });

    testWidgets('previews the stretch, silent until sound is turned on', (
      tester,
    ) async {
      await pumpEditor(
        tester,
        content: withVideo(
          clipOf('/v/a.mp4', trimStartMs: 5000, trimEndMs: 12000),
        ),
      );
      final playback = player.live.single;
      expect(playback.playing, isTrue);
      // Selecting it neither restarts it nor opens a second player.
      await selectSlot(tester);
      expect(player.live.single, same(playback));
      expect(playback.volume, 0);
      expect(playback.seeks, [5000]);

      // Past the end of the stretch it goes back to its start.
      playback.position = const Duration(milliseconds: 12050);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(playback.seeks, [5000, 5000]);

      await tester.tap(find.text('Sound on'));
      await tester.pumpAndSettle();
      expect(playback.volume, 0);
      await tester.tap(find.text('Sound off'));
      await tester.pumpAndSettle();
      expect(playback.volume, 1);

      // Only the selected one is heard.
      await tester.tap(find.byTooltip('Done'));
      await tester.pumpAndSettle();
      expect(player.live.single, same(playback));
      expect(playback.playing, isTrue);
      expect(playback.volume, 0);
    });

    testWidgets('a free user sees PRO and meets the paywall', (tester) async {
      entitlements.isPro.value = false;
      await pumpEditor(tester, content: withVideo());
      await selectSlot(tester);
      expect(find.text('PRO'), findsOneWidget);
      await tester.tap(trim);
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsOneWidget);
      expect(find.byType(TrimScreen), findsNothing);
    });

    testWidgets('duplicating duplicates the video', (tester) async {
      final clip = clipOf('/v/a.mp4', trimStartMs: 1000, muted: true);
      await pumpEditor(tester, content: withVideo(clip));
      await selectSlot(tester);
      await tester.tap(find.byTooltip('Duplicate'));
      await tester.pumpAndSettle();
      final content = contentOf(tester);
      expect(content.videos, hasLength(2));
      for (final MapEntry(:key, :value) in content.videos.entries) {
        expect(value.toJson(), clip.toJson());
        expect(content.imageFor(key), content.imageFor('slot_1'));
      }
    });
  });

  group('trim', () {
    Future<void> openTrim(WidgetTester tester, VideoClip clip) async {
      await pumpEditor(tester, content: withVideo(clip));
      await selectSlot(tester);
      await tester.tap(trim);
      await tester.pumpAndSettle();
      expect(find.byType(TrimScreen), findsOneWidget);
    }

    Future<void> drag(WidgetTester tester, String grip, double dx) async {
      await tester.drag(find.byKey(ValueKey('trim-$grip')), Offset(dx, 0));
      await tester.pumpAndSettle();
    }

    String length(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('trim-length'))).data!;
    String range(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('trim-range'))).data!;

    testWidgets('Done applies the stretch with a new poster, undoably', (
      tester,
    ) async {
      await openTrim(tester, clipOf('/v/a.mp4'));
      expect(length(tester), '20.0 s');
      // The strip shows 20 s over 540 - 2·12 - 2·16 = 484 px.
      await drag(tester, 'start', 121);
      await drag(tester, 'end', -121);
      expect(range(tester), '0:05.0 – 0:15.0');

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      final clip = contentOf(tester).videoFor('slot_1')!;
      expect((clip.trimStartMs, clip.trimEndMs), (5000, 15000));
      expect(service.posters.single.timeMs, 5000);
      expect(
        (contentOf(tester).imageFor('slot_1')! as MemoryImage).bytes,
        same(service.posters.single.bytes),
      );

      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.clipMs, 20000);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.clipMs, 10000);
    });

    testWidgets('Cancel changes nothing', (tester) async {
      await openTrim(tester, clipOf('/v/a.mp4'));
      await drag(tester, 'start', 121);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(contentOf(tester).videoFor('slot_1')!.clipMs, 20000);
      expect(service.posters, isEmpty);
      expect(tester.widget<IconButton>(undo).onPressed, isNull);
    });

    testWidgets('never shorter than a second', (tester) async {
      await openTrim(tester, clipOf('/v/a.mp4'));
      await drag(tester, 'start', 470);
      expect(range(tester), '0:19.0 – 0:20.0');
      await drag(tester, 'start', -470);
      await drag(tester, 'end', -470);
      expect(length(tester), '1.0 s');
    });

    testWidgets('never longer than a clip may be, and movable whole', (
      tester,
    ) async {
      await openTrim(
        tester,
        clipOf('/v/a.mp4', durationMs: 200000, trimEndMs: 60000),
      );
      expect(length(tester), '60.0 s');
      await drag(tester, 'end', 60);
      expect(length(tester), '60.0 s');
      expect(range(tester), startsWith('0:00.0'));
      // 90 s fill the 484 px.
      await drag(tester, 'window', 48.4);
      expect(range(tester), '0:09.0 – 1:09.0');
      await drag(tester, 'start', -48.4);
      expect(range(tester), '0:09.0 – 1:09.0');
    });

    testWidgets('a poster that fails leaves the clip alone', (tester) async {
      await openTrim(tester, clipOf('/v/a.mp4'));
      await drag(tester, 'start', 121);
      service.posterFails = true;
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't trim this video. Try again."), findsOneWidget);
      expect(contentOf(tester).videoFor('slot_1')!.clipMs, 20000);
    });
  });

  testWidgets('a video slot wears a badge with the clip length', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      content: withVideo(
        clipOf('/v/a.mp4', trimStartMs: 5000, trimEndMs: 17000),
      ),
    );
    final badge = find.byKey(const ValueKey('video-badge'));
    expect(badge, findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.text('0:12')),
      findsOneWidget,
    );
  });

  group('on the canvas', () {
    SlotContent videosOn(List<int> slides) => slides.fold(
      const SlotContent(),
      (content, i) => content.withVideo(
        'slot_${i + 1}',
        clipOf('/v/$i.mp4'),
        MemoryImage(png()),
      ),
    );

    /// The one playing, once the plugin let go of the others (real async time).
    Future<String?> playing(WidgetTester tester) async {
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      final live = player.live.toList();
      if (live.isEmpty) return null;
      expect(live.single.playing, isTrue);
      return Uri.parse(live.single.uri).pathSegments.last;
    }

    final inSlot = find.descendant(
      of: find.byWidgetPredicate((w) => w is CanvasView && w.exportKey != null),
      matching: find.byType(ClipPlayer),
    );

    testWidgets('only the video of the slide in view plays, in its slot', (
      tester,
    ) async {
      await pumpEditor(tester, content: videosOn([0, 2]), slides: 3);
      expect(await playing(tester), '0.mp4');
      final slide = tester.getRect(
        find.byKey(const ValueKey('slide-background-0')),
      );
      final box = tester.getRect(inSlot);
      expect(box.center.dx, closeTo(slide.center.dx, .5));
      expect(box.width, closeTo(slide.width / 2, .5));

      await tester.tap(find.byKey(const ValueKey('panel-dot-1')));
      expect(await playing(tester), isNull, reason: 'no video there');
      await tester.tap(find.byKey(const ValueKey('panel-dot-2')));
      expect(await playing(tester), '2.mp4');
    });

    testWidgets('panning there does it too, once it settles', (tester) async {
      await pumpEditor(tester, content: videosOn([0, 1]), slides: 2);
      final centre = tester.getCenter(
        find.byKey(const ValueKey('slide-background-0')),
      );
      final gesture = await tester.startGesture(centre);
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-40, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(player.players, hasLength(1), reason: 'still on the way');
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 250));
      expect(await playing(tester), '1.mp4');
    });

    final badge = find.byKey(const ValueKey('video-toggle'));

    testWidgets('its badge pauses it where it is, and plays it again', (
      tester,
    ) async {
      await pumpEditor(tester, content: videosOn([0]));
      final playback = player.live.single;
      expect(
        find.descendant(of: badge, matching: find.byIcon(Symbols.pause)),
        findsOneWidget,
      );
      await tester.tap(badge);
      await tester.pumpAndSettle();
      expect(playback.playing, isFalse);
      expect(player.live.single, same(playback));
      expect(playback.seeks, [0], reason: 'the frame it stopped at stays');
      expect(
        find.descendant(of: badge, matching: find.byIcon(Symbols.play_arrow)),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('bar-video-slot_1')), findsNothing);

      await tester.tap(badge);
      await tester.pumpAndSettle();
      expect(playback.playing, isTrue);
      expect(playback.seeks, [0]);
    });

    testWidgets('selected, the picture in the bar does it', (tester) async {
      await pumpEditor(tester, content: videosOn([0]));
      await selectSlot(tester);
      final toggle = find.byKey(const ValueKey('video-bar-toggle'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(player.live.single.playing, isFalse);
      // Paused is paused, selected or not.
      await tester.tap(find.byTooltip('Done'));
      await tester.pumpAndSettle();
      expect(player.live.single.playing, isFalse);
      await selectSlot(tester);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(player.live.single.playing, isTrue);
    });

    testWidgets('paused, the other slides\' stay still too', (tester) async {
      await pumpEditor(tester, content: videosOn([0, 1]), slides: 2);
      await tester.tap(badge.first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('panel-dot-1')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(player.live.single.uri, endsWith('1.mp4'));
      expect(player.live.single.playing, isFalse);
    });

    testWidgets('the badge of another slide in view gives it the turn', (
      tester,
    ) async {
      await pumpEditor(tester, content: videosOn([0, 1]), slides: 2);
      // Wide enough for both slides.
      tester.view.physicalSize = const Size(1400, 960);
      await tester.pumpAndSettle();
      expect(await playing(tester), '0.mp4');
      await selectSlot(tester);
      final other = tester.getRect(badge.last);
      await tester.tapAt(other.bottomLeft + const Offset(8, -8));
      expect(await playing(tester), '1.mp4');
    });

    testWidgets('waits while something moves, not for a tap or a slider', (
      tester,
    ) async {
      await pumpEditor(tester, content: videosOn([0]));
      final playback = player.live.single;
      final slide = tester.getRect(
        find.byKey(const ValueKey('slide-background-0')),
      );
      // Panning with one finger, then a second one.
      final one = await tester.startGesture(
        slide.topLeft + const Offset(20, 20),
      );
      await tester.pump();
      expect(playback.playing, isTrue);
      await one.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(playback.playing, isFalse);
      final two = await tester.startGesture(
        slide.topRight + const Offset(-20, 20),
        pointer: 7,
      );
      await one.up();
      await tester.pump();
      expect(playback.playing, isFalse, reason: 'one finger is still there');
      await two.up();
      await tester.pumpAndSettle();
      expect(playback.playing, isTrue);

      // Dragging the video itself.
      await selectSlot(tester);
      final drag = await tester.startGesture(slide.center);
      await drag.moveBy(const Offset(0, 30));
      await tester.pump();
      expect(playback.playing, isFalse);
      await drag.up();
      await tester.pumpAndSettle();
      expect(playback.playing, isTrue);
      expect(playback.seeks, [0], reason: 'goes on, not over');
    });

    testWidgets('paused by hand, a drag does not set it off', (tester) async {
      await pumpEditor(tester, content: videosOn([0]));
      await tester.tap(badge);
      await tester.pumpAndSettle();
      await selectSlot(tester);
      await tester.dragFrom(
        tester.getCenter(find.byKey(const ValueKey('slide-background-0'))),
        const Offset(0, 40),
      );
      await tester.pumpAndSettle();
      expect(player.live.single.playing, isFalse);
    });

    testWidgets('less motion: it waits to be selected', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpEditor(tester, content: videosOn([0]));
      expect(await playing(tester), isNull);
      await selectSlot(tester);
      expect(await playing(tester), '0.mp4');
    });

    testWidgets('never in the export: neither its pictures nor its time', (
      tester,
    ) async {
      final exported = Completer<String?>();
      service.onExport = (_, _) => exported.future;
      await pumpEditor(tester, content: videosOn([0]));
      // Room for the export screen in the test font.
      tester.view.physicalSize = const Size(900, 960);
      await tester.pumpAndSettle();
      expect(inSlot, findsOneWidget);
      await tester.tap(find.text('Export'));
      await tester.pump();
      expect(inSlot, findsNothing, reason: 'before the canvas is captured');
      for (var i = 0; i < 150 && service.jobs.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(service.jobs, hasLength(1));
      expect(player.live, isEmpty, reason: 'the encoder has the phone');

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(await playing(tester), '0.mp4');
      exported.complete(null);
      await tester.pumpAndSettle();
    });
  });

  group('export refuses', () {
    Future<void> export(WidgetTester tester) async {
      await tester.tap(find.text('Export'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ExportScreen), findsNothing);
    }

    testWidgets('a video crossing slides', (tester) async {
      await pumpEditor(
        tester,
        slides: 2,
        content: withVideo().withOffset('slot_1', const Offset(200, 0)),
      );
      await export(tester);
      expect(
        find.text(
          "A video can't cross between slides yet. Move it inside one slide.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('two videos dragged onto one slide', (tester) async {
      await pumpEditor(
        tester,
        slides: 2,
        content: withVideo()
            .withVideo('slot_2', clipOf('/v/b.mp4'), MemoryImage(png()))
            .withOffset('slot_2', const Offset(-400, 0)),
      );
      await export(tester);
      expect(find.text('One video per slide for now.'), findsOneWidget);
    });
  });
}
