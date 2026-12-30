import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:collageapp/src/api/video_service.dart';
import 'package:collageapp/src/model/fill.dart';
import 'package:collageapp/src/model/scroll_timeline.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/scroll_video.dart';
import 'package:collageapp/src/rendering/video_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart';

const red = Color(0xFFFF0000);
const green = Color(0xFF00FF00);
const blue = Color(0xFF0000FF);
const yellow = Color(0xFFFFFF00);
const magenta = Color(0xFFFF00FF);

Future<Uint8List> flat(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// A picture to look at pixel by pixel.
class Pixels {
  final int width, height;
  final Uint8List _rgba;

  Pixels._(this.width, this.height, this._rgba);

  static Future<Pixels> of(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    final pixels = Pixels._(
      image.width,
      image.height,
      data!.buffer.asUint8List(),
    );
    image.dispose();
    return pixels;
  }

  Color at(int x, int y) {
    final i = (y * width + x) * 4;
    return Color.fromARGB(_rgba[i + 3], _rgba[i], _rgba[i + 1], _rgba[i + 2]);
  }
}

Document document(
  int slides, {
  double width = 40,
  double height = 50,
  double gutter = 0,
  Color first = red,
}) => Document(
  id: 'd',
  schemaVersion: 4,
  version: 1,
  name: 'Doc',
  aspectRatio: '4:5',
  slideWidth: width,
  slideHeight: height,
  slideCount: slides,
  gutter: gutter,
  slideBackgrounds: [first, green, blue].take(slides).toList(),
  layers: const [],
);

/// A 40×50 slide whose middle 20×20 is a see-through hole onto its video, all
/// around it [color].
VideoSlide holed(int slide, Color color, {Float64List? colorMatrix}) {
  final white = Uint8List(40 * 50 * 4), black = Uint8List(40 * 50 * 4);
  for (var y = 0; y < 50; y++) {
    for (var x = 0; x < 40; x++) {
      final hole = x >= 10 && x < 30 && y >= 15 && y < 35;
      final c = color.toARGB32();
      for (final (shot, value) in [(white, 0xFFFFFFFF), (black, 0xFF000000)]) {
        final argb = hole ? value : c;
        final i = (y * 40 + x) * 4;
        shot[i] = argb >> 16 & 0xFF;
        shot[i + 1] = argb >> 8 & 0xFF;
        shot[i + 2] = argb & 0xFF;
        shot[i + 3] = 0xFF;
      }
    }
  }
  return VideoSlide(
    slide: slide,
    clip: clipOf('/v/$slide.mp4', trimStartMs: 1000, trimEndMs: 6000),
    placement: (
      box: const Size(20, 20),
      matrix: Float64List.fromList([1, 0, 10, 0, 1, 15, 0, 0, 1]),
    ),
    colorMatrix: colorMatrix,
    width: 40,
    height: 50,
    white: white,
    black: black,
  );
}

/// Whose exact frames are all [frame].
class FramesOf extends FakeVideoService {
  final Uint8List frame;
  final asked = <(String, int)>[];

  FramesOf(this.frame);

  @override
  Future<Uint8List?> poster(
    String path, {
    required int timeMs,
    required int maxWidth,
    bool exact = true,
  }) async {
    asked.add((path, timeMs));
    return posterFails ? null : frame;
  }
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('scroll_video'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<ScrollExportJob> prepare(
    Document document, {
    ScrollOptions options = const ScrollOptions(),
    Map<int, VideoSlide> videos = const {},
    VideoService? service,
    Color gutter = yellow,
  }) async {
    final w = document.slideWidth.round(), h = document.slideHeight.round();
    final job =
        await ScrollVideoMaker(
          document: document,
          slides: [
            for (final color in document.slideBackgrounds)
              await flat(w, h, color),
          ],
          gutters: [
            for (var i = 1; i < document.slideCount; i++)
              document.gutter == 0
                  ? null
                  : await flat(document.gutter.round(), h, gutter),
          ],
          videos: videos,
          service: service ?? FakeVideoService(),
        ).prepare(
          id: 'x',
          options: options,
          folder: folder,
          cancelled: () => false,
        );
    return job!;
  }

  Future<Pixels> picture(ScrollClip clip) =>
      Pixels.of(File((clip as PanClip).path).readAsBytesSync());

  /// testWidgets, as `test` has no engine to draw with; runAsync, as drawing
  /// takes real time.
  void drawing(String name, Future<void> Function() body) =>
      testWidgets(name, (tester) => tester.runAsync(body));

  group('pairs', () {
    drawing('are two slides, side by side', () async {
      final job = await prepare(document(3));
      expect((job.width, job.height), (40, 50));
      final pair = await picture(job.clips[1]);
      expect((pair.width, pair.height), (80, 50));
      expect(pair.at(0, 0), red);
      expect(pair.at(39, 25), red);
      expect(pair.at(40, 25), green);
      expect(pair.at(79, 49), green);
      final second = await picture(job.clips[3]);
      expect(second.at(39, 25), green);
      expect(second.at(40, 25), blue);
      expect(folder.listSync(), hasLength(2));
    });

    drawing('have the gutter in between', () async {
      final job = await prepare(document(2, gutter: 6));
      final pair = await picture(job.clips[1]);
      expect(pair.width, 86);
      expect(pair.at(39, 25), red);
      expect(pair.at(40, 25), yellow);
      expect(pair.at(45, 25), yellow);
      expect(pair.at(46, 25), green);
      expect((job.clips[1] as PanClip).toX, 46);
    });

    drawing('show the band colour through an empty gutter', () async {
      final job = await prepare(
        document(2, gutter: 6),
        gutter: const Color(0x00000000),
      );
      expect((await picture(job.clips[1])).at(42, 25), red);
    });
  });

  drawing('the camera goes from one whole slide to the next', () async {
    final job = await prepare(document(3, gutter: 6));
    final pans = job.clips.cast<PanClip>();
    expect(
      [for (final p in pans) (p.path.split('_').last, p.fromX, p.toX)],
      [
        ('0.png', 0, 0),
        ('0.png', 0, 46),
        ('1.png', 0, 0),
        ('1.png', 0, 46),
        // The last slide has no pair of its own.
        ('1.png', 46, 46),
      ],
    );
    expect(pans.every((p) => p.imageWidth == 86), isTrue);
    expect(pans[1].curve, ScrollCurve.easeInOutCubic);
    expect(
      pans.fold(Duration.zero, (sum, p) => sum + p.duration),
      const Duration(milliseconds: 3 * 1800 + 2 * 600),
    );
  });

  group('9:16', () {
    const tall = ScrollOptions(size: ScrollSize.tall);

    drawing(
      'centres the slide between bands of the first background',
      () async {
        final job = await prepare(document(2, gutter: 4), options: tall);
        expect((job.width, job.height), (1080, 1920));
        final pair = await picture(job.clips[1]);
        // 4 template units at 27 pixels each.
        expect((pair.width, pair.height), (2 * 1080 + 108, 1920));
        // 1350 pixels of slide leave 285 above and below.
        expect(pair.at(1700, 284), red);
        expect(pair.at(1700, 285), green);
        expect(pair.at(1700, 1634), green);
        expect(pair.at(1700, 1635), red);
        expect(pair.at(1134, 900), yellow);
        expect(pair.at(1134, 100), red);
      },
    );

    drawing('in the colour picked', () async {
      final job = await prepare(
        document(2),
        options: tall.copyWith(bandColor: magenta),
      );
      final pair = await picture(job.clips[1]);
      expect(pair.at(500, 100), magenta);
      expect(pair.at(500, 1900), magenta);
      expect(pair.at(500, 900), red);
    });

    drawing('changes nothing for a slide that is 9:16 already', () async {
      final job = await prepare(
        document(2, width: 54, height: 96),
        options: tall,
      );
      expect((job.width, job.height), (54, 96));
    });

    test('the default band is opaque, and a gradient\'s first colour', () {
      expect(
        defaultBandColor(document(1, first: const Color(0x00FFFFFF))),
        const Color(0xFF000000),
      );
      final base = document(2);
      final spanning = Document(
        id: base.id,
        schemaVersion: 4,
        version: 1,
        name: base.name,
        aspectRatio: base.aspectRatio,
        slideWidth: base.slideWidth,
        slideHeight: base.slideHeight,
        slideCount: 2,
        gutter: 0,
        slideBackgrounds: base.slideBackgrounds,
        spanGradient: BackgroundGradient.of(90, const [blue, green]),
        layers: const [],
      );
      expect(defaultBandColor(spanning), blue);
    });
  });

  group('a slide with a video', () {
    drawing('is left at its last frame and reached at its first', () async {
      final service = FramesOf(await flat(108, 192, magenta));
      final job = await prepare(
        document(3),
        videos: {1: holed(1, green)},
        service: service,
      );
      expect(service.asked, [('/v/1.mp4', 5967)]);

      // Arriving: the slide's own picture, untouched.
      final arriving = await picture(job.clips[1]);
      expect(arriving.at(60, 25), green);
      // Leaving: the last frame in the hole, the slide around it.
      final leaving = await picture(job.clips[3]);
      expect(leaving.at(20, 25), magenta);
      expect(leaving.at(11, 16), magenta);
      expect(leaving.at(28, 33), magenta);
      expect(leaving.at(8, 25), green);
      expect(leaving.at(20, 12), green);
      expect(leaving.at(60, 25), blue);

      final rest = job.clips[2] as SlideClip;
      expect(rest.slide.clip.clipMs, 5000);
      expect(rest.slide.matrix, [1, 0, 10, 0, 1, 15, 0, 0, 1]);
      final overlay = await Pixels.of(rest.slide.overlayPng);
      expect(overlay.at(20, 25).a, 0);
      expect(overlay.at(5, 25), green);
    });

    drawing('gets its filter on that last frame too', () async {
      final job = await prepare(
        document(2),
        // Red and blue swapped, green dropped.
        videos: {
          0: holed(
            0,
            red,
            colorMatrix: Float64List.fromList([
              ...[0, 0, 1, 0, 0],
              ...[0, 0, 0, 0, 0],
              ...[1, 0, 0, 0, 0],
              ...[0, 0, 0, 1, 0],
            ]),
          ),
        },
        service: FramesOf(await flat(108, 192, yellow)),
      );
      expect((await picture(job.clips[1])).at(20, 25), blue);
    });

    drawing('goes down with its slide in 9:16, bands opaque', () async {
      final job = await prepare(
        document(2),
        options: const ScrollOptions(size: ScrollSize.tall),
        videos: {1: holed(1, green)},
        service: FramesOf(await flat(108, 192, magenta)),
      );
      final rest = (job.clips[2] as SlideClip).slide;
      expect((rest.width, rest.height), (1080, 1920));
      expect(rest.matrix, [27, 0, 270, 0, 27, 15 * 27 + 285, 0, 0, 1]);
      final overlay = await Pixels.of(rest.overlayPng);
      expect((overlay.width, overlay.height), (1080, 1920));
      expect(overlay.at(540, 10), red);
      expect(overlay.at(540, 284), red);
      expect(overlay.at(540, 1900), red);
      expect(overlay.at(100, 960), green);
      expect(overlay.at(540, 960).a, 0);
    });

    drawing(
      'leaves from its first frame when the last can\'t be read',
      () async {
        final job = await prepare(
          document(2),
          videos: {0: holed(0, red)},
          service: FramesOf(Uint8List(0))..posterFails = true,
        );
        expect((await picture(job.clips[1])).at(20, 25), red);
      },
    );
  });

  drawing('stops when told to', () async {
    var asked = 0;
    final slide = await flat(40, 50, red);
    final job =
        await ScrollVideoMaker(
          document: document(3),
          slides: [slide, slide, slide],
          gutters: const [null, null],
          videos: const {},
          service: FakeVideoService(),
        ).prepare(
          id: 'x',
          options: const ScrollOptions(),
          folder: folder,
          cancelled: () => ++asked > 1,
        );
    expect(job, isNull);
    expect(folder.listSync(), hasLength(1));
  });

  testWidgets('the channel gets the segments in order', (tester) async {
    const channel = MethodChannel('studio.collage.collageapp/video');
    MethodCall? call;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      call = c;
      return '/out.mp4';
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final path = await VideoService().exportScroll(
      ScrollExportJob(
        id: 'x',
        width: 40,
        height: 50,
        clips: [
          const PanClip(
            duration: Duration(milliseconds: 600),
            path: '/0.png',
            imageWidth: 80,
            fromX: 0,
            toX: 40,
            curve: ScrollCurve.easeInOutCubic,
          ),
          SlideClip(
            SlideExportJob(
              id: '',
              clip: clipOf('/v.mp4', muted: true),
              overlayPng: Uint8List(1),
              width: 40,
              height: 50,
              box: const Size(20, 20),
              matrix: Float64List(9),
            ),
          ),
        ],
      ),
    );
    expect(path, '/out.mp4');
    expect(call!.method, 'exportScroll');
    final args = call!.arguments as Map;
    expect((args['id'], args['width'], args['height']), ('x', 40, 50));
    final [pan as Map, video as Map] = args['segments'] as List;
    expect(pan, {
      'kind': 'image',
      'durationMs': 600,
      'png': '/0.png',
      'imageWidth': 80,
      'fromX': 0,
      'toX': 40,
      'curve': 'easeInOutCubic',
    });
    expect(video['kind'], 'video');
    expect(video['removeAudio'], isTrue);
    expect(video['trimEndMs'], 20000);
  });
}
