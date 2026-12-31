import 'package:collageapp/src/screens/catalog_screen.dart';
import 'package:collageapp/src/screens/gallery_screen.dart';
import 'package:collageapp/src/widgets/category_block.dart';
import 'package:collageapp/src/widgets/category_index.dart';
import 'package:collageapp/src/widgets/collection_chrome.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_support.dart';

/// Discover's geometry: the featured strip, then one block per category with
/// a pair of covers cut to their template's own aspect, or a single one.
void main() {
  group('aspectRatioOf', () {
    test('reads the named presets the index publishes', () {
      expect(aspectRatioOf('story'), closeTo(9 / 16, 1e-9));
      expect(aspectRatioOf('post'), closeTo(4 / 5, 1e-9));
      expect(aspectRatioOf('square'), 1.0);
      // Case and padding are not the publisher's contract to get right.
      expect(aspectRatioOf('  Story '), closeTo(9 / 16, 1e-9));
    });

    test('reads plain W:H', () {
      expect(aspectRatioOf('4:5'), closeTo(0.8, 1e-9));
      expect(aspectRatioOf('16:9'), closeTo(16 / 9, 1e-9));
    });

    test('falls back to story rather than guessing', () {
      for (final bad in ['', 'wat', '1:0', '0:1', '4:5:6', 'a:b']) {
        expect(aspectRatioOf(bad), closeTo(9 / 16, 1e-9), reason: bad);
      }
    });
  });

  // Pair (4:5 + 9:16, a horizontal between them), horizontal alone, square
  // alone; the featured one belongs to Editorial.
  final collection = [
    tpl('featured'),
    tpl('post', name: 'A name long enough to need a second line'),
    tpl('skipped', aspect: '16:9'),
    tpl('story', aspect: '9:16', premium: true),
    tpl('wide', aspect: '16:9', category: 'Lifestyle'),
    tpl('wide2', category: 'Lifestyle'),
    tpl('square', aspect: '1:1', category: null),
  ];

  testWidgets('blocks: sizes, alignment and order on a 390pt phone', (
    tester,
  ) async {
    final cache = useCacheDir();
    await tester.runAsync(() async {
      // Tall enough to lay out every (lazily built) block.
      useScreen(tester, const Size(390, 2600));
      await pumpHome(
        tester,
        CollectionServer(collection).store(cache),
        ready: 'square',
      );

      final post = tester.getRect(coverOf('post'));
      final story = tester.getRect(coverOf('story'));
      expect(post.size, const Size(170, 212.5));
      expect(story.width, 170);
      expect(story.height, closeTo(170 * 16 / 9, .01));
      expect((post.left, story.right), (20, 370));
      // Bottoms aligned, so the captions line up though one name wraps.
      expect(post.bottom, closeTo(story.bottom, .01));
      expect(
        tester.getTopLeft(inCard('post', find.text('4:5 · 1 SLIDE'))).dy,
        closeTo(
          tester.getTopLeft(inCard('story', find.text('9:16 · 1 SLIDE'))).dy,
          .01,
        ),
      );
      // The caption's rule runs the cover's width.
      expect(
        tester.getSize(inCard('post', find.byType(Hairline))),
        const Size(170, 1),
      );
      expect(cardOf('skipped'), findsNothing);

      final wide = tester.getRect(coverOf('wide'));
      expect((wide.left, wide.width), (20, 350));
      expect(wide.height, closeTo(350 * 9 / 16, .01));
      expect(cardOf('wide2'), findsNothing);

      expect(
        tester.getRect(coverOf('square')),
        isA<Rect>()
            .having((r) => r.size, 'size', const Size(250, 250))
            .having((r) => r.center.dx, 'centre', 195),
      );

      // The featured template isn't repeated in its own block.
      expect(cardOf('featured'), findsOneWidget);
      expect(
        [
          for (final b in tester.widgetList<CategoryBlock>(
            find.byType(CategoryBlock),
          ))
            (b.block.category, b.block.count),
        ],
        [('Editorial', 4), ('Lifestyle', 2), ('More', 1)],
      );
      expect(find.text('4 templates'), findsOneWidget);
      expect(find.text('1 template'), findsOneWidget);
      // The category index moved to "See all".
      expect(find.text('All'), findsNothing);
    });
  });

  testWidgets('cover widths are whole device pixels', (tester) async {
    final cache = useCacheDir();
    await tester.runAsync(() async {
      const dpr = 2.625;
      useScreen(tester, const Size(411.5, 2600), dpr: dpr);
      await pumpHome(
        tester,
        CollectionServer(collection).store(cache),
        ready: 'square',
      );
      for (final id in ['post', 'story', 'wide', 'square']) {
        final pixels = tester.getSize(coverOf(id)).width * dpr;
        expect(pixels, closeTo(pixels.roundToDouble(), 1e-6), reason: id);
      }
      // The pair grows with the screen.
      expect(tester.getSize(coverOf('post')).width, greaterThan(180));
    });
  });

  testWidgets('"See all" opens the category, "Browse all" everything', (
    tester,
  ) async {
    final cache = useCacheDir();
    await tester.runAsync(() async {
      useScreen(tester, const Size(390, 2600));
      await pumpHome(
        tester,
        CollectionServer(collection).store(cache),
        ready: 'square',
      );

      final links = find.text('See all →');
      expect(links, findsNWidgets(3));
      final target = find.ancestor(
        of: links.at(1),
        matching: find.byType(GestureDetector),
      );
      expect(tester.getSize(target.first).height, greaterThanOrEqualTo(44));

      Future<void> open(Finder link) async {
        await tester.tap(link);
        await pumpUntil(
          tester,
          () => tester.any(find.byType(CatalogScreen)),
          reason: '"See all" never opened',
        );
        await settle(tester);
      }

      Future<void> back() async {
        await tester.tap(find.byType(BackButton));
        await settle(tester);
        expect(find.byType(CatalogScreen), findsNothing);
      }

      CategoryIndexDelegate index() =>
          tester
                  .widget<SliverPersistentHeader>(
                    find.byType(SliverPersistentHeader),
                  )
                  .delegate
              as CategoryIndexDelegate;

      await open(links.at(1));
      expect(index().active, 'Lifestyle');
      expect(cardOf('wide2'), findsOneWidget);
      expect(cardOf('post'), findsNothing);
      await back();

      // Templates without a category can be browsed too.
      await open(links.at(2));
      expect(index().active, 'More');
      expect(cardOf('square'), findsOneWidget);
      expect(cardOf('wide'), findsNothing);
      await back();

      await open(find.text('Browse all'));
      expect(index().active, isNull);
      expect(find.text('Templates'), findsOneWidget);
      // The complete list, featured template included.
      for (final t in collection) {
        expect(cardOf(t.id), findsOneWidget, reason: t.id);
      }
    });
  });

  testWidgets('PRO marks sit on premium covers and leave with a purchase', (
    tester,
  ) async {
    final cache = useCacheDir();
    await tester.runAsync(() async {
      useScreen(tester, const Size(390, 2600));
      final entitlements = await pumpHome(
        tester,
        CollectionServer(collection).store(cache),
        ready: 'square',
      );
      expect(inCard('story', find.text('PRO')), findsOneWidget);
      expect(find.text('PRO'), findsOneWidget);

      entitlements.isPro.value = true;
      await settle(tester);
      expect(find.text('PRO'), findsNothing);
    });
  });

  testWidgets('skeleton while loading, then offline from the saved copy', (
    tester,
  ) async {
    final cache = useCacheDir();
    final server = CollectionServer(collection);
    await tester.runAsync(() async {
      useScreen(tester, const Size(390, 2600));
      final store = server.store(cache);
      server.indexGate = Future<void>.delayed(
        const Duration(milliseconds: 300),
      );
      await pumpHome(tester, store);
      expect(find.byType(Breathing), findsOneWidget);
      // Two block ghosts, each a 4:5 and a 9:16 at half width.
      final ghosts = find.descendant(
        of: find.byType(Breathing),
        matching: find.byType(Container),
      );
      final sizes = [for (final e in ghosts.evaluate()) e.size!];
      expect(sizes.where((s) => s == const Size(170, 212.5)), hasLength(2));
      expect(
        sizes.where((s) => s.width == 170 && s.height > 302 && s.height < 303),
        hasLength(2),
      );

      await pumpUntil(
        tester,
        () => tester.any(cardOf('post')),
        reason: 'the blocks never replaced the skeleton',
      );
      expect(find.byType(Breathing), findsNothing);
      expect(find.byType(OfflineNote), findsNothing);

      // Online until every template is saved; then the network goes.
      await settle(tester);
      server.offline = true;
      await pullToRefresh(tester);
      await pumpUntil(
        tester,
        () => tester.any(find.byType(OfflineNote)),
        reason: 'pulling down never reloaded the home',
      );
      expect(cardOf('post'), findsOneWidget);
    });
  });

  testWidgets('the skeleton stands still under reduced motion', (tester) async {
    final cache = useCacheDir();
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.runAsync(() async {
      final server = CollectionServer(collection)
        ..indexGate = Future<void>.delayed(const Duration(seconds: 1));
      await pumpHome(tester, server.store(cache));
      await tester.pump();
      expect(find.byType(Breathing), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      await pumpUntil(
        tester,
        () => !tester.any(find.byType(Breathing)),
        reason: 'the index never loaded',
      );
    });
  });

  testWidgets('out of reach without a saved copy, and retry', (tester) async {
    final cache = useCacheDir();
    final server = CollectionServer(collection)..offline = true;
    await tester.runAsync(() async {
      useScreen(tester, const Size(390, 2600));
      await pumpHome(tester, server.store(cache));
      await pumpUntil(
        tester,
        () => tester.any(find.byType(OutOfReach)),
        reason: 'the error state never showed',
      );
      server.offline = false;
      await tester.tap(find.text('Try again'));
      await pumpUntil(
        tester,
        () => tester.any(cardOf('post')),
        reason: 'retrying never brought the collection back',
      );
    });
  });
}
