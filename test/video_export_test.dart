import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:collageapp/src/model/color_adjust.dart';
import 'package:collageapp/src/model/fill.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/rendering/video_export.dart';
import 'package:collageapp/src/screens/export_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'video_support.dart';

const white = Color(0xFFFFFFFF);
const black = Color(0xFF000000);

/// A half-transparent red band across every video slot's middle.
ShapeLayer band() => const ShapeLayer(
  id: 'band',
  hidden: false,
  // Half-transparent red.
  fill: Color(0x80FF0000),
  x: 0,
  y: 230,
  width: 400,
  height: 40,
);

/// A canvas on a real render tree, rastered at will.
class Stage {
  final WidgetTester tester;
  final Document document;
  final SlotContent content;

  /// On-screen pixels per template unit; must not leak into any result.
  final double zoom;
  final key = GlobalKey();

  Stage(this.tester, this.document, this.content, {this.zoom = .5});

  Future<DocumentRaster> shoot([VideoMatte? matte]) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400 * zoom * document.slideCount,
            height: 500 * zoom,
            child: CanvasView(
              document: document,
              content: content,
              fontResolver: testFontResolver,
              exportKey: key,
              showVideoBadges: false,
              videoMatte: matte,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (await tester.runAsync(() => rasterDocument(key, document)))!;
  }

  Future<({Uint8List rgba, int width, int height})> pixels(
    int slide, [
    VideoMatte? matte,
  ]) async {
    final raster = await shoot(matte);
    final slice = await tester.runAsync(
      () => slicePixels(raster, document, slide),
    );
    raster.dispose();
    return slice!;
  }

  VideoPlacement placementOf(GlobalKey box, int slide) => videoPlacement(
    box.currentContext!.findRenderObject()! as RenderBox,
    key.currentContext!.findRenderObject()!,
    document,
    slide,
    1,
  );
}

Offset through(VideoPlacement p, Offset at) {
  final m = p.matrix;
  return Offset(
    m[0] * at.dx + m[1] * at.dy + m[2],
    m[3] * at.dx + m[4] * at.dy + m[5],
  );
}

Matcher near(Offset o, [double tolerance = .01]) => within<Offset>(
  distance: tolerance,
  from: o,
  distanceFunction: (a, b) => (a - b).distance,
);

void main() {
  SlotContent placed([String slot = 'slot_1', String path = '/v/a.mp4']) =>
      const SlotContent().withVideo(slot, clipOf(path), MemoryImage(png()));

  group('overlay', () {
    test('is opaque where nothing moved, clear where everything did', () {
      final overlay = matteOverlay(
        Uint8List.fromList([10, 20, 30, 255, 255, 255, 255, 255]),
        Uint8List.fromList([10, 20, 30, 255, 0, 0, 0, 255]),
      );
      expect(overlay, [10, 20, 30, 255, 0, 0, 0, 0]);
    });

    test('is part see-through under something translucent', () {
      // Half-transparent red over white, then over black.
      final overlay = matteOverlay(
        Uint8List.fromList([255, 127, 127, 255]),
        Uint8List.fromList([128, 0, 0, 255]),
      );
      expect(overlay[3], closeTo(128, 1));
      expect(overlay[0], closeTo(128, 1));
      expect(overlay[1], 0);
    });

    testWidgets('laid over any video, gives the slide as Flutter would draw '
        'it', (tester) async {
      // Everything at once: turned, scaled, faded, rounded, with a translucent
      // band on top — on the second slide.
      const video = Color(0xFF20C060);
      final base = videoDocument(slides: 2);
      final document = Document(
        id: 'd',
        schemaVersion: 4,
        version: 1,
        name: 'Doc',
        aspectRatio: '4:5',
        slideWidth: 400,
        slideHeight: 500,
        slideCount: 2,
        gutter: 0,
        slideBackgrounds: base.slideBackgrounds,
        layers: [
          base.layers.first,
          const ImageLayer(
            id: 'img_2',
            hidden: false,
            slotId: 'slot_2',
            x: 500,
            y: 150,
            width: 200,
            height: 200,
            rotation: 10,
            opacity: .8,
            borderRadius: 40,
          ),
          band(),
          const ShapeLayer(
            id: 'band_2',
            hidden: false,
            // Half-transparent red.
            fill: Color(0x80FF0000),
            x: 400,
            y: 230,
            width: 400,
            height: 40,
          ),
        ],
      );
      final stage = Stage(
        tester,
        document,
        placed('slot_2').withScale('slot_2', 1.2).withRotation('slot_2', 17),
      );
      final overWhite = await stage.pixels(1, const VideoMatte(color: white));
      final overBlack = await stage.pixels(1, const VideoMatte(color: black));
      final wanted = await stage.pixels(1, const VideoMatte(color: video));
      final overlay = matteOverlay(overWhite.rgba, overBlack.rgba);
      expect((overWhite.width, overWhite.height), (400, 500));

      final under = [0x20, 0xC0, 0x60];
      var worst = 0, clear = 0, solid = 0, between = 0;
      for (var i = 0; i < overlay.length; i += 4) {
        final alpha = overlay[i + 3];
        alpha == 0 ? clear++ : (alpha == 255 ? solid++ : between++);
        for (var c = 0; c < 3; c++) {
          final got = overlay[i + c] + under[c] * (255 - alpha) / 255;
          final off = (got - wanted.rgba[i + c]).abs().round();
          if (off > worst) worst = off;
        }
      }
      // 8-bit rounding, three times over.
      expect(worst, lessThanOrEqualTo(3));
      expect(solid, greaterThan(100000));
      expect(between, greaterThan(40000), reason: 'the slot is at 80%');
      expect(clear, 0);
    });

    testWidgets('a plain slot is a clean hole; the band over it is not', (
      tester,
    ) async {
      final stage = Stage(tester, videoDocument(extra: [band()]), placed());
      final overlay = matteOverlay(
        (await stage.pixels(0, const VideoMatte(color: white))).rgba,
        (await stage.pixels(0, const VideoMatte(color: black))).rgba,
      );
      List<int> at(int x, int y) =>
          overlay.sublist((y * 400 + x) * 4, (y * 400 + x) * 4 + 4);
      expect(at(200, 180), [0, 0, 0, 0]);
      expect(at(20, 20), [0, 0, 255, 255]);
      expect(at(200, 250)[3], closeTo(128, 2));
      expect(at(200, 250)[0], closeTo(128, 2));
      expect(at(200, 250)[2], 0);
    });

    testWidgets('a filter on the video never reaches it', (tester) async {
      Future<Uint8List> overlay(SlotContent content) async {
        final stage = Stage(tester, videoDocument(extra: [band()]), content);
        return matteOverlay(
          (await stage.pixels(0, const VideoMatte(color: white))).rgba,
          (await stage.pixels(0, const VideoMatte(color: black))).rgba,
        );
      }

      final plain = await overlay(placed());
      final filtered = await overlay(
        placed().withAdjust(
          'slot_1',
          const ColorAdjust(
            preset: 'noir',
            brightness: -1,
            contrast: -1,
            warmth: 1,
            fade: 1,
          ),
        ),
      );
      expect(filtered, plain);
      // The hole is still a whole one.
      expect(filtered.sublist((180 * 400 + 200) * 4).take(4), [0, 0, 0, 0]);
    });

    testWidgets('text effects over the video come out as drawn', (
      tester,
    ) async {
      const text = TextLayer(
        id: 'text_1',
        hidden: false,
        slotId: 'title',
        x: 100,
        y: 200,
        width: 200,
        fontFamily: 'Inter',
        fontSize: 40,
        fontWeight: 400,
        color: white,
        alignment: 'center',
        stroke: TextStroke(color: Color(0xFFD00000), width: .06),
        shadow: TextShadowSpec(
          color: Color(0x80000000),
          blur: .2,
          dx: .3,
          dy: .3,
        ),
        background: TextBackground(
          color: Color(0x8099DDFF),
          paddingX: .5,
          paddingY: .3,
          radius: .2,
        ),
      );
      final stage = Stage(
        tester,
        videoDocument(extra: [text]),
        placed().withText('title', 'Ab'),
      );
      final overlay = matteOverlay(
        (await stage.pixels(0, const VideoMatte(color: white))).rgba,
        (await stage.pixels(0, const VideoMatte(color: black))).rgba,
      );
      const video = Color(0xFF20C060);
      final wanted = await stage.pixels(0, const VideoMatte(color: video));
      final under = [0x20, 0xC0, 0x60];
      var worst = 0, solid = 0, between = 0;
      for (var y = 180; y < 280; y++) {
        for (var x = 100; x < 300; x++) {
          final i = (y * 400 + x) * 4;
          final alpha = overlay[i + 3];
          if (alpha == 255) solid++;
          if (alpha > 0 && alpha < 255) between++;
          for (var c = 0; c < 3; c++) {
            final got = overlay[i + c] + under[c] * (255 - alpha) / 255;
            final off = (got - wanted.rgba[i + c]).abs().round();
            if (off > worst) worst = off;
          }
        }
      }
      expect(worst, lessThanOrEqualTo(3));
      expect(solid, greaterThan(1000), reason: 'letters and outline');
      expect(between, greaterThan(1000), reason: 'background and shadow');
    });

    testWidgets('a transparent background exports over black, not half-gone', (
      tester,
    ) async {
      final base = videoDocument();
      final stage = Stage(
        tester,
        Document(
          id: 'd',
          schemaVersion: 4,
          version: 1,
          name: 'Doc',
          aspectRatio: '4:5',
          slideWidth: 400,
          slideHeight: 500,
          slideCount: 1,
          gutter: 0,
          slideBackgrounds: const [Color(0x00000000)],
          layers: base.layers,
        ),
        placed(),
      );
      final overlay = matteOverlay(
        (await stage.pixels(0, const VideoMatte(color: white))).rgba,
        (await stage.pixels(0, const VideoMatte(color: black))).rgba,
      );
      expect(overlay.sublist(0, 4), [0, 0, 0, 255]);
    });

    testWidgets('a gradient background is opaque, the video still shows', (
      tester,
    ) async {
      const video = Color(0xFF00C800);
      final gradient = BackgroundGradient.of(135, const [
        Color(0xFFF2C6B4),
        Color(0xFF9DB4F0),
      ]);
      for (final across in [false, true]) {
        final base = videoDocument(slides: 2, extra: [band()]);
        final stage = Stage(
          tester,
          Document(
            id: 'd',
            schemaVersion: 4,
            version: 1,
            name: 'Doc',
            aspectRatio: '4:5',
            slideWidth: 400,
            slideHeight: 500,
            slideCount: 2,
            gutter: 0,
            slideBackgrounds: base.slideBackgrounds,
            slideGradients: across ? const [] : [gradient, gradient],
            spanGradient: across ? gradient : null,
            layers: base.layers,
          ),
          placed(),
        );
        final overlay = matteOverlay(
          (await stage.pixels(0, const VideoMatte(color: white))).rgba,
          (await stage.pixels(0, const VideoMatte(color: black))).rgba,
        );
        final wanted = await stage.pixels(0, const VideoMatte(color: video));
        int alphaAt(int x, int y) => overlay[(y * 400 + x) * 4 + 3];
        for (final (x, y) in const [(0, 0), (399, 0), (0, 499), (399, 499)]) {
          expect(alphaAt(x, y), 255);
        }
        expect(alphaAt(200, 180), 0, reason: 'the video itself');
        // Overlay over the video is the slide as it should look.
        var worst = 0.0;
        for (var y = 0; y < 500; y++) {
          for (var x = 0; x < 400; x++) {
            final at = (y * 400 + x) * 4;
            final under = 1 - overlay[at + 3] / 255;
            for (final (c, v) in const [(0, 0x00), (1, 0xC8), (2, 0x00)]) {
              final off = overlay[at + c] + v * under - wanted.rgba[at + c];
              if (off.abs() > worst) worst = off.abs();
            }
          }
        }
        expect(worst, lessThan(3));
      }
    });

    testWidgets('photos and the cover are untouched by the matte', (
      tester,
    ) async {
      // slot_1 a photo, slot_2 a video: slide 1 must not change at all.
      final photo = MemoryImage(png());
      final content = placed('slot_2').withImage('slot_1', photo);
      final stage = Stage(tester, videoDocument(slides: 2), content);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => precacheImage(photo, tester.element(find.byType(SizedBox))),
      );
      final normal = await stage.shoot();
      final before = await tester.runAsync(
        () => slicePixels(normal, stage.document, 0),
      );
      final covered = VideoMatte(color: white, cover: normal.image);
      expect((await stage.pixels(0, covered)).rgba, before!.rgba);
      expect(find.byType(RawImage), findsWidgets);
      final centre = ((250 * 400) + 200) * 4;
      expect(
        (await stage.pixels(1, covered)).rgba.sublist(centre, centre + 4),
        [255, 255, 255, 255],
      );
      await tester.pumpWidget(const SizedBox());
      normal.dispose();
    });
  });

  group('placement', () {
    Future<VideoPlacement> of(
      WidgetTester tester,
      SlotContent content, {
      int slide = 0,
      double zoom = .5,
    }) async {
      final stage = Stage(
        tester,
        videoDocument(slides: 2),
        content,
        zoom: zoom,
      );
      final box = GlobalKey();
      final id = 'slot_${slide + 1}';
      (await stage.shoot(VideoMatte(color: white, boxes: {id: box}))).dispose();
      return stage.placementOf(box, slide);
    }

    testWidgets('is the slot, in its own slide, at any zoom', (tester) async {
      for (final zoom in [.3, 1.0]) {
        final p = await of(tester, placed('slot_2'), slide: 1, zoom: zoom);
        expect(p.box, const Size(200, 200));
        expect(through(p, Offset.zero), near(const Offset(100, 150)));
        expect(
          through(p, const Offset(200, 200)),
          near(const Offset(300, 350)),
        );
      }
    });

    testWidgets('carries the user\'s move, pinch and twist', (tester) async {
      final p = await of(
        tester,
        placed()
            .withOffset('slot_1', const Offset(10, -20))
            .withScale('slot_1', 1.5)
            .withRotation('slot_1', 90),
      );
      // Centre (200, 250) moved to (210, 230); a quarter turn clockwise takes
      // the top left corner to the top right.
      expect(
        through(p, Offset(p.box.width / 2, p.box.height / 2)),
        near(const Offset(210, 230)),
      );
      expect(through(p, Offset.zero), near(const Offset(360, 80)));
    });

    testWidgets('a stretched slot is a wider box, not a wider picture', (
      tester,
    ) async {
      final p = await of(tester, placed().withStretchX('slot_1', 1.5));
      expect(p.box.width / p.box.height, closeTo(1.5, .001));
      expect(p.matrix[0], closeTo(p.matrix[4], .001));
    });
  });

  group('export screen', () {
    late FakeVideoService service;
    late Directory dir;

    setUp(() {
      VideoPlayerPlatform.instance = FakeVideoPlayer();
      service = FakeVideoService();
      dir = Directory.systemTemp.createTempSync('video_export_test');
      service.onExport = (job, _) async {
        final file = File('${dir.path}/${job.id}.mp4')..writeAsBytesSync([0]);
        return file.path;
      };
    });
    tearDown(() => dir.deleteSync(recursive: true));

    /// Exports [slides] slides with a video on each of [videos].
    Future<void> open(WidgetTester tester, int slides, List<int> videos) async {
      final document = videoDocument(slides: slides);
      final raster = await Stage(tester, document, const SlotContent()).shoot();
      final flat = Uint8List(400 * 500 * 4);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExportScreen(
                    raster: raster,
                    document: document,
                    videoService: service,
                    videos: [
                      for (final i in videos)
                        VideoSlide(
                          slide: i,
                          clip: clipOf('/v/$i.mp4'),
                          placement: (
                            box: const Size(200, 200),
                            matrix: Float64List(9),
                          ),
                          width: 400,
                          height: 500,
                          white: flat,
                          black: flat,
                        ),
                    ],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 150 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Iterable<File> leftovers() => dir.listSync().whereType<File>();

    testWidgets('mixes photos and videos, in order, one at a time', (
      tester,
    ) async {
      final calls = <(String, String)>[];
      const gal = MethodChannel('gal');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gal, (
        call,
      ) async {
        final args = call.arguments as Map;
        if (call.method.startsWith('put')) {
          calls.add((call.method, '${args['name'] ?? args['path']}'));
        }
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          gal,
          null,
        ),
      );
      var running = 0, most = 0;
      final write = service.onExport;
      service.onExport = (job, progress) async {
        if (++running > most) most = running;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        running--;
        return write(job, progress);
      };

      await open(tester, 3, [0, 2]);
      expect(find.text('400 × 500 · PNG + MP4'), findsOneWidget);
      await until(tester, () => tester.any(find.text('Share')));
      expect(service.jobs.map((j) => j.clip.path), ['/v/0.mp4', '/v/2.mp4']);
      expect(most, 1);
      expect(leftovers(), hasLength(2));

      await tester.tap(find.text('Save to Photos'));
      await until(tester, () => calls.length == 3);
      // Written last slide first, so the gallery lists 1, 2, 3.
      expect(calls.map((c) => c.$1), ['putVideo', 'putImageBytes', 'putVideo']);
      expect(calls.first.$2, contains('slide_3'));
      expect(calls.last.$2, contains('slide_1'));

      // Closing takes the temporary videos away.
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await until(tester, () => leftovers().isEmpty);
    });

    testWidgets('shares MP4s as MP4s, and keeps them until it is over', (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final sheet = Completer<String>();
      Map<Object?, Object?>? shared;
      messenger.setMockMethodCallHandler(share, (call) {
        shared = call.arguments as Map;
        return sheet.future;
      });
      final temp = Directory('${dir.path}/share')..createSync();
      messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
      addTearDown(() {
        messenger.setMockMethodCallHandler(share, null);
        messenger.setMockMethodCallHandler(paths, null);
      });

      await open(tester, 2, [1]);
      await until(tester, () => tester.any(find.text('Share')));
      await tester.tap(find.text('Share'));
      await until(tester, () => shared != null);
      expect(shared!['mimeTypes'], ['image/png', 'video/mp4']);

      final video = leftovers().single;
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(video.existsSync(), isTrue, reason: 'still being shared');
      sheet.complete('ok');
      await until(tester, () => !video.existsSync());
    });

    testWidgets('a carousel of only videos says MP4', (tester) async {
      await open(tester, 2, [0, 1]);
      expect(find.text('400 × 500 · MP4'), findsOneWidget);
      await until(tester, () => tester.any(find.text('Share')));
      expect(find.text('Two slides,\nready.'), findsOneWidget);
    });

    testWidgets('shows how far the video is', (tester) async {
      final finish = Completer<String?>();
      void Function(double)? report;
      service.onExport = (_, progress) {
        report = progress;
        return finish.future;
      };
      await open(tester, 1, [0]);
      await until(tester, () => report != null);
      report!(.42);
      await tester.pump();
      expect(find.text('Rendering video · 42%'), findsOneWidget);
      finish.complete('${dir.path}/x.mp4');
      await until(tester, () => tester.any(find.text('Share')));
    });

    testWidgets('a video that fails names its slide and stops there', (
      tester,
    ) async {
      final write = service.onExport;
      service.onExport = (job, progress) async =>
          job.clip.path == '/v/1.mp4' ? null : write(job, progress);
      await open(tester, 3, [0, 1, 2]);
      final message = find.text("Couldn't make the video for slide 2.");
      await until(tester, () => tester.any(message));
      expect(find.text('Share'), findsNothing);
      expect(service.jobs, hasLength(2));
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await until(tester, () => leftovers().isEmpty);
    });

    testWidgets('leaving midway cancels, and deletes what was made', (
      tester,
    ) async {
      final hang = Completer<String?>();
      final write = service.onExport;
      service.onExport = (job, progress) =>
          job.clip.path == '/v/1.mp4' ? hang.future : write(job, progress);
      await open(tester, 3, [0, 1, 2]);
      await until(tester, () => service.jobs.length == 2);
      expect(leftovers(), hasLength(1));
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(service.cancelled, [service.jobs.last.id]);
      // It finished in the same breath: that file goes too.
      final late = File('${dir.path}/late.mp4')..writeAsBytesSync([0]);
      hang.complete(late.path);
      await until(tester, () => leftovers().isEmpty);
      expect(service.jobs, hasLength(2));
    });
  });

  testWidgets('a job\'s overlay is a real PNG of the slide\'s size', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final white = Uint8List(4 * 6)..fillRange(0, 24, 255);
      final black = Uint8List.fromList(white);
      final job = await VideoSlide(
        slide: 0,
        clip: clipOf('/v/a.mp4'),
        placement: (box: const Size(1, 1), matrix: Float64List(9)),
        width: 3,
        height: 2,
        white: white,
        black: black,
      ).toJob('x');
      final codec = await ui.instantiateImageCodec(job.overlayPng);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (3, 2));
    });
  });
}
