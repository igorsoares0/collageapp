import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collageapp/src/api/direct_share.dart';
import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/api/video_service.dart';
import 'package:collageapp/src/model/scroll_timeline.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/rendering/video_export.dart';
import 'package:collageapp/src/screens/export_screen.dart';
import 'package:collageapp/src/screens/paywall_screen.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/widgets/clip_player.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:collageapp/src/widgets/panel_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'video_support.dart';

/// The scroll video on the export screen.

class ScrollService extends FakeVideoService {
  final Directory dir;
  final scrolls = <ScrollExportJob>[];

  /// How many of the job's pictures were on disk when it was asked for.
  final pictures = <int>[];
  void Function(double)? report;

  /// Holds the export until it completes; null finishes at once.
  Completer<String?>? pending;

  ScrollService(this.dir) {
    onExport = (job, _) async => file(job.id);
  }

  String file(String name) =>
      (File('${dir.path}/$name.mp4')..writeAsBytesSync([0])).path;

  @override
  Future<String?> exportScroll(
    ScrollExportJob job, {
    void Function(double progress)? onProgress,
  }) async {
    scrolls.add(job);
    report = onProgress;
    pictures.add(
      {
        for (final clip in job.clips)
          if (clip is PanClip && File(clip.path).existsSync()) clip.path,
      }.length,
    );
    return pending == null ? file(job.id) : pending!.future;
  }
}

class Sharing extends DirectShare {
  final Directory dir;
  final sent = <List<ShareItem>>[];

  Sharing(this.dir);

  @override
  Future<Set<ShareTarget>> installed() async => {ShareTarget.tiktok};

  @override
  Future<ShareOutcome> shareTo(
    ShareTarget target,
    List<ShareItem> items,
  ) async {
    sent.add(items);
    return ShareOutcome.ok;
  }

  @override
  Future<Directory> createFolder() async => dir.createTemp('share_');
}

void main() {
  late Directory dir;
  late ScrollService service;
  late Sharing sharing;
  late FakeEntitlements entitlements;
  late List<ScrollOptions> kept;

  setUp(() {
    VideoPlayerPlatform.instance = FakeVideoPlayer();
    dir = Directory.systemTemp.createTempSync('scroll_export_test');
    service = ScrollService(dir);
    sharing = Sharing(dir);
    entitlements = FakeEntitlements()..isPro.value = true;
    kept = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Opens the export of [slides] slides, with a [clipMs] video on [videos],
  /// and waits for the slides.
  Future<void> open(
    WidgetTester tester, {
    int slides = 3,
    List<int> videos = const [],
    int clipMs = 5000,
    ScrollOptions? options,
  }) async {
    final document = videoDocument(slides: slides);
    final key = GlobalKey();
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: CanvasView(
            document: document,
            content: const SlotContent(),
            fontResolver: testFontResolver,
            exportKey: key,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final raster = await tester.runAsync(() => rasterDocument(key, document));
    final flat = Uint8List(400 * 500 * 4);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ExportScreen(
                  raster: raster!,
                  document: document,
                  videoService: service,
                  directShare: sharing,
                  entitlements: entitlements,
                  scrollOptions: options,
                  onScrollOptions: kept.add,
                  videos: [
                    for (final i in videos)
                      VideoSlide(
                        slide: i,
                        clip: clipOf('/v/$i.mp4', trimEndMs: clipMs),
                        placement: (
                          box: const Size(200, 200),
                          matrix: Float64List.fromList([
                            ...[1, 0, 100],
                            ...[0, 1, 150],
                            ...[0, 0, 1],
                          ]),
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
    await until(tester, () => tester.any(find.text('Share')));
  }

  Finder named(String key) => find.byKey(ValueKey(key));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openScroll(WidgetTester tester) =>
      tap(tester, named('export-tab-scroll'));

  Future<void> make(WidgetTester tester) async {
    await tap(tester, find.text('Make video'));
    await until(tester, () => !tester.any(find.text('Making your video')));
  }

  String length(WidgetTester tester) =>
      tester.widget<Text>(named('scroll-length')).data!;

  List<File> files(String extension) => [
    for (final entry in dir.listSync(recursive: true))
      if (entry is File && entry.path.endsWith(extension)) entry,
  ];

  testWidgets('one slide has nowhere to scroll to', (tester) async {
    await open(tester, slides: 1);
    expect(named('export-tab-scroll'), findsNothing);
    expect(find.text('One slide,\nready.'), findsOneWidget);
  });

  testWidgets('goes to the scroll video and back to the slides', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Three slides,\nready.'), findsOneWidget);
    expect(tester.widget<ProMark>(find.byType(ProMark)).visible, isFalse);
    await openScroll(tester);
    expect(find.text('Make video'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(service.scrolls, isEmpty, reason: 'only when asked');
    await tap(tester, named('export-tab-slides'));
    expect(find.text('Three slides,\nready.'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says how long it will be, whatever is picked', (tester) async {
    await open(tester);
    await openScroll(tester);
    // 3 × 1.8 + 2 × 0.6.
    expect(length(tester), '0:07');
    await tap(tester, named('scroll-slow'));
    expect(length(tester), '0:09');
    await tap(tester, named('scroll-smooth'));
    // 0.8 + 2 × 3.
    expect(length(tester), '0:07');
    expect(kept, const [
      ScrollOptions(speed: ScrollSpeed.slow),
      ScrollOptions(speed: ScrollSpeed.slow, style: ScrollStyle.smooth),
    ]);
  });

  testWidgets('starts as it was left', (tester) async {
    await open(
      tester,
      options: const ScrollOptions(
        style: ScrollStyle.smooth,
        speed: ScrollSpeed.fast,
        size: ScrollSize.tall,
        bandColor: Color(0xFF00FF00),
      ),
    );
    await openScroll(tester);
    bool on(String key) => tester.widget<PanelTab>(named(key)).selected;
    expect(on('scroll-smooth') && on('scroll-fast') && on('scroll-tall'), true);
    expect(
      tester.widget<ColoredBox>(named('scroll-preview')).color,
      const Color(0xFF00FF00),
    );
    expect(kept, isEmpty);
  });

  testWidgets('the band colour only shows where there are bands', (
    tester,
  ) async {
    await open(tester);
    await openScroll(tester);
    expect(named('scroll-band'), findsNothing);
    await tap(tester, named('scroll-tall'));
    expect(named('scroll-band'), findsOneWidget);
    expect(
      tester.widget<ColoredBox>(named('scroll-preview')).color,
      const Color(0xFF0000FF),
      reason: "the first slide's background",
    );
  });

  testWidgets('makes it, plays it, and shares that one file', (tester) async {
    await open(tester);
    await openScroll(tester);
    await tap(tester, named('scroll-tall'));
    await make(tester);

    final job = service.scrolls.single;
    expect((job.width, job.height), (1080, 1920));
    expect(
      [
        for (final clip in job.clips.cast<PanClip>())
          clip.duration.inMilliseconds,
      ],
      [1800, 600, 1800, 600, 1800],
    );
    expect(service.pictures, [2]);
    await until(tester, () => files('.png').isEmpty);

    final video = files('.mp4').single;
    final playing = tester.widget<ClipPlayer>(find.byType(ClipPlayer)).path;
    expect(File(playing).uri, video.uri);
    await tap(tester, find.text('TikTok'));
    expect(sharing.sent, [
      [(path: playing, mime: 'video/mp4')],
    ]);

    // Back on the slides, the buttons are about them.
    await tap(tester, named('export-tab-slides'));
    await tester.runAsync(() async {
      await tester.tap(find.text('TikTok'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await until(tester, () => sharing.sent.length == 2);
    expect(sharing.sent.last, hasLength(3));

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await until(tester, () => dir.listSync().isEmpty);
  });

  testWidgets('has every slide, whichever are chosen on the other tab', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.text('None'));
    await openScroll(tester);
    await make(tester);
    expect(service.pictures.single, 2, reason: 'three slides, in pairs');
    await tap(tester, find.text('TikTok'));
    await until(tester, () => sharing.sent.isNotEmpty);
    expect(sharing.sent.single.single.mime, 'video/mp4');
  });

  testWidgets('saves one video to Photos', (tester) async {
    final calls = <String>[];
    const gal = MethodChannel('gal');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gal, (
      call,
    ) async {
      if (call.method.startsWith('put')) calls.add(call.method);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        gal,
        null,
      ),
    );
    await open(tester);
    await openScroll(tester);
    await make(tester);
    await tap(tester, find.text('Save to Photos'));
    await until(tester, () => calls.isNotEmpty);
    expect(calls, ['putVideo']);
  });

  testWidgets('another choice asks to make it again; the old one goes', (
    tester,
  ) async {
    await open(tester);
    await openScroll(tester);
    await make(tester);
    final first = files('.mp4').single.path;

    await tap(tester, named('scroll-fast'));
    expect(find.text('Make video'), findsOneWidget);
    expect(find.byType(ClipPlayer), findsNothing);
    expect(service.scrolls, hasLength(1), reason: 'not by itself');

    // Back to what it was made with: it is still good.
    await tap(tester, named('scroll-normal'));
    expect(find.text('Share'), findsOneWidget);

    await tap(tester, named('scroll-fast'));
    await make(tester);
    await until(tester, () => files('.mp4').length == 1);
    expect(files('.mp4').single.path, isNot(first));
  });

  testWidgets('shows progress, and can be cancelled', (tester) async {
    await open(tester);
    await openScroll(tester);
    final pending = service.pending = Completer<String?>();
    await tap(tester, find.text('Make video'));
    await until(tester, () => service.report != null);
    service.report!(.5);
    await tester.pump();
    // The pictures were the first quarter.
    expect(find.text('63%'), findsOneWidget);
    expect(tester.widget<PanelTab>(named('scroll-slow')).onTap, isNull);
    expect(tester.widget<PanelTab>(named('export-tab-slides')).onTap, isNull);

    await tap(tester, find.text('Cancel'));
    expect(service.cancelled, [service.scrolls.single.id]);
    expect(find.text('Make video'), findsOneWidget);
    // Too late to stop: the file goes.
    pending.complete(service.file('late'));
    await until(tester, () => dir.listSync().isEmpty);
    expect(find.text('Make video'), findsOneWidget);
    expect(find.byType(ClipPlayer), findsNothing);
  });

  testWidgets('leaving midway cancels and leaves nothing behind', (
    tester,
  ) async {
    await open(tester);
    await openScroll(tester);
    final pending = service.pending = Completer<String?>();
    await tap(tester, find.text('Make video'));
    await until(tester, () => service.scrolls.isNotEmpty);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(service.cancelled, [service.scrolls.single.id]);
    pending.complete(null);
    await until(tester, () => dir.listSync().isEmpty);
  });

  testWidgets('a failure says so and lets them try again', (tester) async {
    await open(tester);
    await openScroll(tester);
    service.pending = Completer<String?>()..complete(null);
    await tap(tester, find.text('Make video'));
    final message = find.text("Couldn't make the video. Try again.");
    await until(tester, () => tester.any(message));
    expect(find.text('Make video'), findsOneWidget);
  });

  group('with a video', () {
    testWidgets('Smooth is off, even if it was the last choice', (
      tester,
    ) async {
      await open(
        tester,
        videos: [1],
        options: const ScrollOptions(style: ScrollStyle.smooth),
      );
      await openScroll(tester);
      expect(find.text('Smooth works with photos only.'), findsOneWidget);
      final smooth = tester.widget<PanelTab>(named('scroll-smooth'));
      expect((smooth.selected, smooth.onTap), (false, null));
      // 1.8 + 0.6 + 5 + 0.6 + 1.8.
      expect(length(tester), '0:10');
      await make(tester);
      expect(service.scrolls.single.clips[2], isA<SlideClip>());
      expect(service.posters.last.timeMs, 4967);
    });

    testWidgets('over 90 seconds it isn\'t even started', (tester) async {
      await open(tester, videos: [0, 1], clipMs: 60000);
      await openScroll(tester);
      await tap(tester, find.text('Make video'));
      expect(
        find.text(
          'This video would be 123 s long. '
          'Try a faster speed or shorter clips.',
        ),
        findsOneWidget,
      );
      expect(service.scrolls, isEmpty);
    });
  });

  testWidgets('a free user meets the paywall, and gets in by buying', (
    tester,
  ) async {
    entitlements.isPro.value = false;
    await open(tester);
    expect(tester.widget<ProMark>(find.byType(ProMark)).visible, isTrue);
    await openScroll(tester);
    expect(find.byType(PaywallScreen), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Three slides,\nready.'), findsOneWidget);

    await openScroll(tester);
    entitlements.isPro.value = true;
    // The paywall may have closed itself.
    if (tester.any(find.byType(PaywallScreen))) {
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
    }
    await tester.pumpAndSettle();
    expect(find.text('Make video'), findsOneWidget);
  });

  test('the options are kept in the project', () async {
    final store = ProjectStore(dirOverride: dir);
    ContinuousProject project(ScrollOptions? options) => ContinuousProject(
      id: 'p',
      name: 'P',
      updatedAt: DateTime(2026),
      document: videoDocument(slides: 2),
      content: const SlotContent(),
      migrated: false,
      scrollVideo: options,
    );
    const options = ScrollOptions(
      speed: ScrollSpeed.slow,
      size: ScrollSize.tall,
      bandColor: Color(0xFFABCDEF),
    );
    await store.saveDocument(project(options));
    expect((await store.loadAsDocument('p'))!.scrollVideo, options);
    await store.saveDocument(project(null));
    expect((await store.loadAsDocument('p'))!.scrollVideo, isNull);
  });

  testWidgets('the editor hands them over and saves what changes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = ProjectStore(dirOverride: dir);
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateScreen(
          project: ContinuousProject(
            id: 'p',
            name: 'P',
            updatedAt: DateTime(2026),
            document: videoDocument(slides: 2),
            content: const SlotContent(),
            migrated: false,
            scrollVideo: const ScrollOptions(speed: ScrollSpeed.slow),
          ),
          projects: store,
          fontResolver: testFontResolver,
          entitlements: entitlements,
          videoService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final skip = find.textContaining('Skip');
    if (tester.any(skip)) await tap(tester, skip);
    await tester.tap(find.text('Export'));
    await until(tester, () => tester.any(find.text('Share')));
    await openScroll(tester);
    expect(tester.widget<PanelTab>(named('scroll-slow')).selected, isTrue);
    await tap(tester, named('scroll-fast'));
    await tester.pump(const Duration(seconds: 3));
    final saved = File('${dir.path}/projects/p/project.json');
    await until(
      tester,
      () =>
          saved.existsSync() &&
          saved.readAsStringSync().contains('"speed":"fast"'),
    );
    await tester.pumpWidget(const SizedBox());
    // What closing it still writes must land before the folder goes.
    var written = false;
    store.pendingWrites.then((_) => written = true);
    await until(tester, () => written);
  });
}
