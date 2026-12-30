import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collageapp/src/api/direct_share.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/rendering/video_export.dart';
import 'package:collageapp/src/screens/export_screen.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'video_support.dart';

class FakeDirectShare extends DirectShare {
  final Set<ShareTarget> apps;
  final Directory cache;

  FakeDirectShare(this.cache, [this.apps = const {...ShareTarget.values}]);

  final sent = <(ShareTarget, List<ShareItem>)>[];

  /// What each sent file held when it was sent.
  final contents = <Uint8List>[];
  Future<ShareOutcome> Function() onShare = () async => ShareOutcome.ok;
  bool folderFails = false;

  @override
  Future<Set<ShareTarget>> installed() async => apps;

  @override
  Future<ShareOutcome> shareTo(ShareTarget target, List<ShareItem> items) {
    sent.add((target, items));
    contents.addAll([for (final i in items) File(i.path).readAsBytesSync()]);
    return onShare();
  }

  @override
  Future<Directory> createFolder() async {
    if (folderFails) throw const FileSystemException('disk full');
    return cache.createTemp('share_');
  }
}

void main() {
  const photo = 'image/png', video = 'video/mp4';

  group('what is sent', () {
    test('one type covers every item', () {
      expect(shareTypeOf([photo]), 'image/*');
      expect(shareTypeOf([photo, photo]), 'image/*');
      expect(shareTypeOf([video, video]), 'video/*');
      expect(shareTypeOf([photo, video]), '*/*');
      expect(shareTypeOf([video, photo, photo]), '*/*');
    });

    test('Instagram takes 20 slides, mixed or not', () {
      const target = ShareTarget.instagram;
      expect(target.refusal(List.filled(20, photo)), isNull);
      expect(target.refusal([photo, video, photo]), isNull);
      expect(
        target.refusal(List.filled(21, photo)),
        'Instagram takes up to 20 slides.',
      );
    });

    test('TikTok takes 35, of one kind', () {
      const target = ShareTarget.tiktok;
      expect(target.refusal(List.filled(35, photo)), isNull);
      expect(target.refusal([video]), isNull);
      expect(
        target.refusal(List.filled(36, photo)),
        'TikTok takes up to 35 slides.',
      );
      expect(
        target.refusal([photo, video]),
        "TikTok can't take photos and videos together. Try Share instead.",
      );
    });
  });

  group('channel', () {
    const channel = MethodChannel('studio.collage.collageapp/share');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('sends the target, the type and the items in order', () async {
      MethodCall? call;
      messenger.setMockMethodCallHandler(channel, (c) async {
        call = c;
        return 'ok';
      });
      final outcome = await DirectShare().shareTo(ShareTarget.tiktok, [
        (path: '/2.png', mime: photo),
        (path: '/1.png', mime: photo),
      ]);
      expect(outcome, ShareOutcome.ok);
      expect(call!.method, 'shareTo');
      expect(call!.arguments, {
        'target': 'tiktok',
        'type': 'image/*',
        'items': [
          {'path': '/2.png', 'mime': photo},
          {'path': '/1.png', 'mime': photo},
        ],
      });
    });

    test('reads every reply, and an unknown one as failed', () async {
      for (final (reply, outcome) in [
        ('ok', ShareOutcome.ok),
        ('notInstalled', ShareOutcome.notInstalled),
        ('failed', ShareOutcome.failed),
        ('?', ShareOutcome.failed),
        (null, ShareOutcome.failed),
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => reply);
        expect(
          await DirectShare().shareTo(ShareTarget.instagram, const []),
          outcome,
        );
      }
    });

    test('reads which apps are there', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'instagram': false, 'tiktok': true},
      );
      expect(await DirectShare().installed(), {ShareTarget.tiktok});
    });

    test('no channel: nothing installed, nothing thrown', () async {
      expect(await DirectShare().installed(), isEmpty);
      expect(
        await DirectShare().shareTo(ShareTarget.instagram, const []),
        ShareOutcome.failed,
      );
    });
  });

  group('export screen', () {
    late Directory dir;
    late FakeVideoService service;

    setUp(() {
      VideoPlayerPlatform.instance = FakeVideoPlayer();
      dir = Directory.systemTemp.createTempSync('direct_share_test');
      service = FakeVideoService()
        ..onExport = (job, _) async {
          final file = File('${dir.path}/${job.id}.mp4')
            ..writeAsBytesSync(job.clip.path.codeUnits);
          return file.path;
        };
    });
    tearDown(() async {
      // The screen clears its files as it goes: let it, whatever the test did.
      for (var i = 0; i < 250 && dir.listSync().isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(dir.listSync(), isEmpty);
      dir.deleteSync();
    });

    Future<void> until(WidgetTester tester, bool Function() done) async {
      // Patient: many slides take seconds to encode while other tests run.
      for (var i = 0; i < 1000 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
    }

    /// Opens the export of [slides] slides, with a video on each of [videos].
    Future<void> open(
      WidgetTester tester,
      FakeDirectShare share, {
      int slides = 2,
      List<int> videos = const [],
      bool wait = true,
    }) async {
      final document = videoDocument(slides: slides);
      final key = GlobalKey();
      tester.view.physicalSize = Size(100.0 * slides, 125);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: CanvasView(
            document: document,
            content: const SlotContent(),
            fontResolver: testFontResolver,
            exportKey: key,
          ),
        ),
      );
      final raster = (await tester.runAsync(
        () => rasterDocument(key, document),
      ))!;
      tester.view.physicalSize = const Size(900, 1600);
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
                    directShare: share,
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
      if (wait) await until(tester, () => tester.any(find.text('Share')));
    }

    bool enabled(WidgetTester tester, String label) =>
        tester
            .widget<SecondaryButton>(
              find.widgetWithText(SecondaryButton, label),
            )
            .onPressed !=
        null;

    testWidgets('one button per app that is there', (tester) async {
      await open(tester, FakeDirectShare(dir));
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('TikTok'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Instagram')).dy,
        lessThan(tester.getTopLeft(find.text('Share')).dy),
      );
    });

    testWidgets('only TikTok is there', (tester) async {
      await open(tester, FakeDirectShare(dir, {ShareTarget.tiktok}));
      expect(find.text('Instagram'), findsNothing);
      expect(find.text('TikTok'), findsOneWidget);
    });

    testWidgets('neither is there: no row', (tester) async {
      await open(tester, FakeDirectShare(dir, {}));
      expect(find.text('Instagram'), findsNothing);
      expect(find.text('TikTok'), findsNothing);
      expect(find.text('Save to Photos'), findsOneWidget);
    });

    testWidgets('not offered while the slides are developing', (tester) async {
      final finish = Completer<String?>();
      service.onExport = (_, _) => finish.future;
      await open(
        tester,
        FakeDirectShare(dir),
        slides: 1,
        videos: [0],
        wait: false,
      );
      await until(tester, () => service.jobs.isNotEmpty);
      expect(find.text('Instagram'), findsNothing);
      finish.complete('${dir.path}/x.mp4');
      await until(tester, () => tester.any(find.text('Instagram')));
    });

    testWidgets('sends every slide in order, each its own file', (
      tester,
    ) async {
      final share = FakeDirectShare(dir);
      await open(tester, share, slides: 4, videos: [1]);
      await tester.tap(find.text('Instagram'));
      await until(tester, () => share.sent.isNotEmpty);

      final (target, items) = share.sent.single;
      expect(target, ShareTarget.instagram);
      expect(items.map((i) => i.mime), [photo, video, photo, photo]);
      final names = [
        for (final i in items) i.path.split(RegExp(r'[/\\]')).last,
      ];
      expect(names[0], 'd_1.png');
      expect(names[1], startsWith('slide_2_'));
      expect(names.sublist(2), ['d_3.png', 'd_4.png']);
      // A real PNG each, and the video untouched.
      for (final i in [0, 2, 3]) {
        expect(share.contents[i].sublist(1, 4), 'PNG'.codeUnits);
      }
      expect(share.contents[1], '/v/1.mp4'.codeUnits);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('everything waits while it opens', (tester) async {
      final share = FakeDirectShare(dir);
      final opening = Completer<ShareOutcome>();
      share.onShare = () => opening.future;
      await open(tester, share);
      expect(enabled(tester, 'Instagram'), isTrue);
      await tester.tap(find.text('Instagram'));
      await until(tester, () => share.sent.isNotEmpty);
      for (final label in ['Instagram', 'TikTok', 'Save to Photos']) {
        expect(enabled(tester, label), isFalse, reason: label);
      }
      opening.complete(ShareOutcome.ok);
      await until(tester, () => enabled(tester, 'Instagram'));
    });

    testWidgets('too many slides says so, and opens nothing', (tester) async {
      final share = FakeDirectShare(dir);
      await open(tester, share, slides: 21);
      await tester.tap(find.text('Instagram'));
      await tester.pump();
      expect(find.text('Instagram takes up to 20 slides.'), findsOneWidget);
      expect(share.sent, isEmpty);
      // TikTok still takes them.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TikTok'));
      await until(tester, () => share.sent.isNotEmpty);
      expect(share.sent.single.$2, hasLength(21));
    });

    testWidgets('TikTok never gets a mix', (tester) async {
      final share = FakeDirectShare(dir);
      await open(tester, share, videos: [1]);
      await tester.tap(find.text('TikTok'));
      await tester.pump();
      expect(
        find.text(
          "TikTok can't take photos and videos together. Try Share instead.",
        ),
        findsOneWidget,
      );
      expect(share.sent, isEmpty);
    });

    for (final outcome in [ShareOutcome.failed, ShareOutcome.notInstalled]) {
      testWidgets('${outcome.name} points to Share', (tester) async {
        for (final target in ShareTarget.values) {
          final share = FakeDirectShare(dir)..onShare = () async => outcome;
          await open(tester, share);
          await tester.tap(find.text(target.label));
          await until(tester, () => tester.any(find.byType(SnackBar)));
          expect(
            find.text("Couldn't open ${target.label}. Try Share instead."),
            findsOneWidget,
          );
          expect(enabled(tester, target.label), isTrue);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('no room for the files points to Share too', (tester) async {
      final share = FakeDirectShare(dir)..folderFails = true;
      await open(tester, share);
      await tester.tap(find.text('Instagram'));
      await until(tester, () => tester.any(find.byType(SnackBar)));
      expect(
        find.text("Couldn't open Instagram. Try Share instead."),
        findsOneWidget,
      );
      expect(share.sent, isEmpty);
    });

    testWidgets('one set of files for both apps, gone on closing', (
      tester,
    ) async {
      final share = FakeDirectShare(dir);
      await open(tester, share);
      await tester.tap(find.text('Instagram'));
      await until(tester, () => share.sent.length == 1);
      await tester.tap(find.text('TikTok'));
      await until(tester, () => share.sent.length == 2);
      expect(share.sent[1].$2, share.sent[0].$2);
      // Kept while the screen is open: the other app may still be reading.
      expect(dir.listSync(recursive: true).whereType<File>(), hasLength(2));

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await until(tester, () => dir.listSync().isEmpty);
    });

    testWidgets('leaving while it opens still cleans up, after', (
      tester,
    ) async {
      final share = FakeDirectShare(dir);
      final opening = Completer<ShareOutcome>();
      share.onShare = () => opening.future;
      await open(tester, share, videos: [0, 1]);
      await tester.tap(find.text('TikTok'));
      await until(tester, () => share.sent.isNotEmpty);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(File(share.sent.single.$2.first.path).existsSync(), isTrue);
      opening.complete(ShareOutcome.ok);
      await until(tester, () => dir.listSync().isEmpty);
    });

    // The row makes the screen taller than a small phone.
    testWidgets('scrolls to every button where they do not fit', (
      tester,
    ) async {
      final share = FakeDirectShare(dir);
      await open(tester, share);
      tester.view.physicalSize = const Size(900, 480);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Save to Photos'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('Save to Photos')).dy,
        lessThan(480),
      );
      await tester.tap(find.text('TikTok'));
      await until(tester, () => share.sent.isNotEmpty);
    });

    group('chosen slides', () {
      Finder slide(int i) => find.byKey(ValueKey('export-slide-$i'));
      List<String> names(List<ShareItem> items) => [
        for (final i in items) i.path.split(RegExp(r'[/\\]')).last,
      ];
      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.tap(finder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }

      void mock(
        WidgetTester tester,
        String channel,
        Future<Object?> Function(MethodCall) handler,
      ) {
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(MethodChannel(channel), handler);
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(MethodChannel(channel), null),
        );
      }

      testWidgets('a tap leaves one out, another puts it back', (tester) async {
        final semantics = tester.ensureSemantics();
        final share = FakeDirectShare(dir);
        await open(tester, share, slides: 3);
        expect(find.text('Tap a slide to leave it out'), findsOneWidget);
        expect(find.byIcon(Symbols.check), findsNWidgets(3));

        await tap(tester, slide(1));
        expect(find.text('2 of 3 slides chosen'), findsOneWidget);
        expect(find.byIcon(Symbols.check), findsNWidgets(2));
        expect(
          tester.getSemantics(slide(1)),
          isSemantics(label: 'Slide 2', hasCheckedState: true),
        );
        expect(
          tester.getSemantics(slide(1)),
          isNot(isSemantics(isChecked: true)),
        );
        await tap(tester, find.text('Instagram'));
        await until(tester, () => share.sent.length == 1);
        // Each keeps its own number.
        expect(names(share.sent[0].$2), ['d_1.png', 'd_3.png']);

        // Put back, it goes in its place; the files there are are used again.
        await until(tester, () => enabled(tester, 'Instagram'));
        await tap(tester, slide(1));
        expect(tester.getSemantics(slide(1)), isSemantics(isChecked: true));
        await tap(tester, find.text('Instagram'));
        await until(tester, () => share.sent.length == 2);
        expect(names(share.sent[1].$2), ['d_1.png', 'd_2.png', 'd_3.png']);
        expect(share.sent[1].$2.first, share.sent[0].$2.first);
        semantics.dispose();
      });

      testWidgets('None, then the one that is wanted; All brings them back', (
        tester,
      ) async {
        final share = FakeDirectShare(dir);
        await open(tester, share, slides: 4);
        await tap(tester, find.text('None'));
        expect(find.text('Tap the slides you want'), findsOneWidget);
        for (final label in ['Instagram', 'TikTok', 'Save to Photos']) {
          expect(enabled(tester, label), isFalse, reason: label);
        }
        expect(
          tester.widget<PrimaryButton>(find.byType(PrimaryButton)).onPressed,
          isNull,
        );

        await tap(tester, slide(2));
        await tap(tester, find.text('TikTok'));
        await until(tester, () => share.sent.isNotEmpty);
        expect(names(share.sent.single.$2), ['d_3.png']);

        await until(tester, () => enabled(tester, 'TikTok'));
        await tap(tester, find.text('All'));
        expect(find.text('Tap a slide to leave it out'), findsOneWidget);
      });

      testWidgets('what an app refuses is judged by them alone', (
        tester,
      ) async {
        final share = FakeDirectShare(dir);
        await open(tester, share, slides: 3, videos: [1]);
        await tap(tester, slide(1));
        await tap(tester, find.text('TikTok'));
        await until(tester, () => share.sent.isNotEmpty);
        expect(share.sent.single.$2.map((i) => i.mime), [photo, photo]);
      });

      testWidgets('Share and Save to Photos take only them', (tester) async {
        final temp = Directory.systemTemp.createTempSync('chosen_slides');
        addTearDown(() => temp.deleteSync(recursive: true));
        Map<Object?, Object?>? shared;
        final saved = <String>[];
        mock(tester, 'plugins.flutter.io/path_provider', (_) async {
          return temp.path;
        });
        mock(tester, 'dev.fluttercommunity.plus/share', (call) async {
          shared = call.arguments as Map;
          return 'ok';
        });
        mock(tester, 'gal', (call) async {
          if (call.method.startsWith('put')) {
            saved.add('${(call.arguments as Map)['name']}');
          }
          return true;
        });
        await open(tester, FakeDirectShare(dir), slides: 3);
        await tap(tester, slide(0));

        await tap(tester, find.text('Share'));
        await until(tester, () => shared != null);
        expect(
          [
            for (final path in shared!['paths'] as List)
              '$path'.split(RegExp(r'[/\\]')).last,
          ],
          ['d_2.png', 'd_3.png'],
        );

        await until(tester, () => enabled(tester, 'Save to Photos'));
        await tap(tester, find.text('Save to Photos'));
        await until(tester, () => saved.length == 2);
        // Last first, so the gallery lists them in order.
        expect(saved, ['d_3', 'd_2']);
        // "Saved" is about those: another choice is still to be saved.
        await tap(tester, slide(0));
        expect(find.text('Save to Photos'), findsOneWidget);
      });

      testWidgets('cannot change while they are being sent', (tester) async {
        final share = FakeDirectShare(dir);
        final opening = Completer<ShareOutcome>();
        share.onShare = () => opening.future;
        await open(tester, share);
        await tap(tester, find.text('Instagram'));
        await until(tester, () => share.sent.isNotEmpty);
        await tap(tester, slide(0));
        await tap(tester, find.text('None'));
        expect(find.text('Tap a slide to leave it out'), findsOneWidget);
        opening.complete(ShareOutcome.ok);
        await until(tester, () => enabled(tester, 'Instagram'));
      });

      testWidgets('a single slide has nothing to choose', (tester) async {
        await open(tester, FakeDirectShare(dir), slides: 1);
        expect(slide(0), findsNothing);
        expect(find.text('None'), findsNothing);
        expect(find.text('Full size, ready to post'), findsOneWidget);
      });
    });
  });
}
