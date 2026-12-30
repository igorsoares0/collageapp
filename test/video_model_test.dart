import 'dart:io';
import 'dart:typed_data';

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/api/video_service.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/video_clip.dart';
import 'package:collageapp/src/model/video_slides.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart';

void main() {
  final photo = MemoryImage(png());
  final poster = MemoryImage(png());

  group('SlotContent', () {
    final clip = clipOf('/v/a.mp4');

    test('a video paints its poster and drops the slot\'s cutout', () {
      final content = const SlotContent()
          .withImage('a', photo)
          .withCutout('a', MemoryImage(png()))
          .withVideo('a', clip, poster);
      expect(content.hasVideo('a'), isTrue);
      expect(content.videoFor('a'), clip);
      expect(content.displayImageFor('a'), poster);
      expect(content.cutouts, isEmpty);
    });

    test('a photo replaces the video, only in its own slot', () {
      final content = const SlotContent()
          .withVideo('a', clip, poster)
          .withVideo('b', clip, poster)
          .withImage('a', photo);
      expect(content.hasVideo('a'), isFalse);
      expect(content.displayImageFor('a'), photo);
      expect(content.hasVideo('b'), isTrue);
    });

    test('trimming changes the stretch and the poster, nothing else', () {
      final next = MemoryImage(png());
      final content = const SlotContent()
          .withVideo('a', clip, poster)
          .withVideoMuted('a', true)
          .withVideoTrim('a', 5000, 12000, next);
      final trimmed = content.videoFor('a')!;
      expect((trimmed.trimStartMs, trimmed.trimEndMs), (5000, 12000));
      expect(trimmed.clipMs, 7000);
      expect(trimmed.muted, isTrue);
      expect(trimmed.path, clip.path);
      expect(content.imageFor('a'), next);
    });

    test('muting keeps the video and its poster', () {
      final content = const SlotContent()
          .withVideo('a', clip, poster)
          .withVideoMuted('a', true);
      expect(content.videoFor('a')!.muted, isTrue);
      expect(content.imageFor('a'), poster);
      expect(content.withVideoMuted('a', false).videoFor('a')!.muted, isFalse);
    });

    test('videos survive other edits and the panel-scope strip', () {
      final content = const SlotContent()
          .withVideo('a', clip, poster)
          .withScale('a', 2)
          .withoutPanelScopedOverrides();
      expect(content.videoFor('a'), clip);
    });
  });

  test('clip lengths read as clocks', () {
    expect(formatClock(12000), '0:12');
    expect(formatClock(59600), '1:00');
    expect(formatClock(5040, tenths: true), '0:05.0');
    expect(formatClock(59960, tenths: true), '1:00.0');
    expect(formatClock(605250, tenths: true), '10:05.3');
  });

  group('which slide a video is in', () {
    final doc = videoDocument(slides: 3);
    SlotContent base() =>
        const SlotContent().withVideo('slot_2', clipOf('/v/a.mp4'), poster);
    PlacedVideo only(SlotContent c) => placedVideos(doc, c).single;

    test('starts from its layer', () {
      final placed = only(base());
      expect((placed.slide, placed.crossesCut), (1, false));
      expect(
        paintedBounds(placed.layer, base()),
        const Rect.fromLTWH(500, 150, 200, 200),
      );
    });

    test('follows a drag to another slide', () {
      final placed = only(base().withOffset('slot_2', const Offset(400, 0)));
      expect((placed.slide, placed.crossesCut), (2, false));
    });

    test('a drag, a pinch or a stretch over the cut crosses it', () {
      expect(
        only(base().withOffset('slot_2', const Offset(101, 0))).crossesCut,
        isTrue,
      );
      expect(only(base().withScale('slot_2', 2.1)).crossesCut, isTrue);
      expect(only(base().withStretchX('slot_2', 1.6)).crossesCut, isTrue);
    });

    test('filling the slide to the pixel does not', () {
      expect(only(base().withScale('slot_2', 2)).crossesCut, isFalse);
      // Float residue, as a snapped gesture leaves it.
      expect(only(base().withScale('slot_2', 2.0004)).crossesCut, isFalse);
    });

    test('rotation counts by what it paints', () {
      // A square on its corner is wider: 200·√2 ≈ 283.
      final turned = base().withRotation('slot_2', 45);
      expect(
        paintedBounds(only(turned).layer, turned).width,
        closeTo(282.84, .01),
      );
      expect(only(turned).crossesCut, isFalse);
      expect(only(turned.withScale('slot_2', 1.5)).crossesCut, isTrue);
    });

    test('running off the end of the document is not a crossing', () {
      final c = const SlotContent()
          .withVideo('slot_1', clipOf('/v/a.mp4'), poster)
          .withOffset('slot_1', const Offset(-250, 0));
      expect(placedVideos(doc, c).single.crossesCut, isFalse);
    });

    test('a hidden video is no video', () {
      expect(placedVideos(doc, base().withLayerHidden('img_2', true)), isEmpty);
    });
  });

  group('persistence', () {
    late Directory dir;
    late ProjectStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('video_test');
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

    Future<({File video, File poster})> saveProject() async {
      final source = File('${dir.path}/picked.mov')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final video = await store.saveVideo('p_1', 'vid_1.mov', source);
      final still = await store.saveImage('p_1', 'poster_1.jpg', png());
      await store.saveDocument(
        ContinuousProject(
          id: 'p_1',
          name: 'Video',
          updatedAt: DateTime.utc(2026, 12, 29),
          document: videoDocument(),
          content: const SlotContent().withVideo(
            'slot_1',
            clipOf(
              video.path,
              trimStartMs: 5000,
              trimEndMs: 12000,
              muted: true,
            ),
            FileImage(still),
          ),
          migrated: false,
        ),
      );
      return (video: video, poster: still);
    }

    test('video, trim and sound load back; the file was copied', () async {
      final files = await saveProject();
      expect(files.video.readAsBytesSync(), [1, 2, 3, 4]);
      final content = (await store.loadAsDocument('p_1'))!.content;
      final clip = content.videoFor('slot_1')!;
      expect(File(clip.path).existsSync(), isTrue);
      expect(clip.fileName, 'vid_1.mov');
      expect(clip.toJson(), {
        'file': 'vid_1.mov',
        'durationMs': 20000,
        'width': 1080,
        'height': 1920,
        'hasAudio': true,
        'trimStartMs': 5000,
        'trimEndMs': 12000,
        'muted': true,
      });
      expect(imageFileName(content.imageFor('slot_1')!), 'poster_1.jpg');
    });

    test('a vanished video leaves its poster as a photo', () async {
      final files = await saveProject();
      await files.video.delete();
      final content = (await store.loadAsDocument('p_1'))!.content;
      expect(content.videos, isEmpty);
      expect(imageFileName(content.imageFor('slot_1')!), 'poster_1.jpg');
    });

    test('a vanished poster leaves the slot empty', () async {
      final files = await saveProject();
      await files.poster.delete();
      final content = (await store.loadAsDocument('p_1'))!.content;
      expect(content.videos, isEmpty);
      expect(content.imageFor('slot_1'), isNull);
    });

    test('a video that can\'t be copied leaves nothing behind', () async {
      await expectLater(
        store.saveVideo('p_1', 'vid_1.mp4', File('${dir.path}/missing.mp4')),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        File('${dir.path}/projects/p_1/images/vid_1.mp4').existsSync(),
        isFalse,
      );
    });

    testWidgets('leaving the editor keeps the video and its poster, and drops '
        'orphans', (tester) async {
      late ({File video, File poster}) files;
      late File orphan;
      late ContinuousProject project;
      await tester.runAsync(() async {
        files = await saveProject();
        orphan = await store.saveImage('p_1', 'poster_0.jpg', png());
        project = (await store.loadAsDocument('p_1'))!;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: TemplateScreen(
            project: project,
            projects: store,
            videoService: FakeVideoService(),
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
      expect(files.video.existsSync(), isTrue);
      expect(files.poster.existsSync(), isTrue);
    });
  });

  group('VideoService', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('studio.collage.collageapp/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    SlideExportJob job({
      bool muted = false,
      bool hasAudio = true,
      Float64List? colors,
    }) => SlideExportJob(
      colorMatrix: colors,
      id: 'j',
      clip: clipOf(
        '/v/a.mp4',
        trimStartMs: 5000,
        trimEndMs: 12000,
        muted: muted,
        hasAudio: hasAudio,
      ),
      overlayPng: png(),
      width: 1080,
      height: 1350,
      box: const Size(200, 100),
      matrix: Float64List.fromList([1, 0, 0, 0, 1, 0, 0, 0, 1]),
    );

    test('reads what the platform says about a file', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen = call;
        return {
          'durationMs': 20000,
          'width': 1080,
          'height': 1920,
          'hasAudio': false,
        };
      });
      final info = (await VideoService().probe('/v/a.mp4'))!;
      expect(seen!.method, 'probe');
      expect(seen!.arguments, {'path': '/v/a.mp4'});
      expect((info.width, info.height), (1080, 1920));
      expect(info.durationMs, 20000);
      expect(info.hasAudio, isFalse);
    });

    test('sends the trim, and drops the sound when muted or absent', () async {
      final sent = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call.arguments as Map);
        return '/cache/j.mp4';
      });
      expect(await VideoService().exportSlide(job()), '/cache/j.mp4');
      await VideoService().exportSlide(job(muted: true));
      await VideoService().exportSlide(job(hasAudio: false));
      expect(sent.first['trimStartMs'], 5000);
      expect(sent.first['trimEndMs'], 12000);
      expect(sent.map((s) => s['removeAudio']), [false, true, true]);
      expect(sent.first['colorMatrix'], isNull);
      final colors = Float64List(20)..[0] = .5;
      await VideoService().exportSlide(job(colors: colors));
      expect(sent.last['colorMatrix'], colors);
    });

    test('a failure is a null, never a throw', () async {
      for (final handler in <Future<Object?> Function(MethodCall)?>[
        (_) async => null,
        (_) async => throw PlatformException(code: 'boom'),
        null, // no native side at all
      ]) {
        messenger.setMockMethodCallHandler(channel, handler);
        final service = VideoService();
        expect(await service.probe('/v/a.mp4'), isNull);
        expect(await service.poster('/v/a', timeMs: 0, maxWidth: 9), isNull);
        expect(await service.exportSlide(job()), isNull);
      }
    });
  });
}
