import 'package:collageapp/src/screens/catalog_screen.dart';
import 'package:collageapp/src/screens/template_preview_screen.dart';
import 'package:collageapp/src/widgets/collection_chrome.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:collageapp/src/widgets/template_folio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_support.dart';

/// "See all": the category index filters a lazy two-column masonry grid.
void main() {
  final collection = [
    tpl('featured', slides: 3, aspect: '9:16'),
    tpl('a', slides: 2),
    tpl('b', aspect: '1:1', name: 'A name that needs more than one line here'),
    tpl('c', aspect: '16:9', premium: true),
    tpl('d', category: 'Minimal'),
    tpl('e', category: 'Minimal', aspect: '9:16'),
  ];

  Finder title(String text) => find.byWidgetPredicate(
    (w) => w is Text && w.data == text && w.style?.fontSize == 42,
  );

  /// The word in the category index: a rich text, unlike the title.
  Finder word(String label) => find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().startsWith('$label\uFFFC'),
  );

  Future<void> tapWord(WidgetTester tester, String label) async {
    await tester.ensureVisible(word(label));
    await tester.pump();
    await tester.tap(word(label));
  }

  Future<CollectionServer> openAll(
    WidgetTester tester, {
    List<Tpl>? templates,
    Size screen = const Size(390, 1800),
    void Function(CollectionServer)? before,
  }) async {
    final server = CollectionServer(templates ?? collection);
    final cache = useCacheDir();
    useScreen(tester, screen);
    await pumpHome(tester, server.store(cache), ready: 'featured');
    before?.call(server);
    await tester.tap(find.text('Browse all'));
    await settle(tester);
    expect(find.byType(CatalogScreen), findsOneWidget);
    return server;
  }

  testWidgets('two columns, each tile on the shortest one', (tester) async {
    await tester.runAsync(() async {
      await openAll(tester);
      final bottoms = [0.0, 0.0];
      for (final t in collection) {
        final card = tester.getRect(cardOf(t.id));
        expect(card.width, 170, reason: t.id);
        expect(tester.getSize(coverOf(t.id)).width, 170, reason: t.id);
        final column = card.left == 20 ? 0 : 1;
        expect(card.left, column == 0 ? 20 : 200, reason: t.id);
        expect(
          bottoms[column],
          lessThanOrEqualTo(bottoms[1 - column]),
          reason: '${t.id} belongs on the shortest column',
        );
        if (bottoms[column] > 0) {
          expect(card.top - bottoms[column], closeTo(26, .01), reason: t.id);
        }
        bottoms[column] = card.bottom;

        // The tile is exactly as tall as its content: the measured caption
        // is the one laid out.
        final content = find
            .descendant(of: cardOf(t.id), matching: find.byType(Text))
            .last;
        expect(tester.getRect(content).bottom, closeTo(card.bottom, .01));
      }
    });
  });

  testWidgets('the index filters the grid and renames the page', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await openAll(tester);
      expect(title('Templates'), findsOneWidget);
      expect(find.text('6 templates'), findsOneWidget);

      await tapWord(tester, 'Minimal');
      await settle(tester);
      expect(title('Minimal'), findsOneWidget);
      expect(find.text('2 templates'), findsOneWidget);
      expect(cardOf('d'), findsOneWidget);
      expect(cardOf('a'), findsNothing);

      await tapWord(tester, 'All');
      await settle(tester);
      expect(title('Templates'), findsOneWidget);
      expect(cardOf('a'), findsOneWidget);
    });
  });

  testWidgets('arriving from a block, its word is in view', (tester) async {
    await tester.runAsync(() async {
      final cache = useCacheDir();
      useScreen(tester, const Size(390, 3000));
      await pumpHome(
        tester,
        CollectionServer([
          tpl('featured', category: 'Architecture'),
          for (final c in ['Business', 'Editorial', 'Lifestyle', 'Travel'])
            tpl(c, category: c),
        ]).store(cache),
        ready: 'Travel',
      );
      await tester.tap(find.text('See all →').last);
      await settle(tester);
      expect(title('Travel'), findsOneWidget);
      final rect = tester.getRect(word('Travel'));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(390));
    });
  });

  testWidgets('a grid cover pages, and a tap opens the preview', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await openAll(tester);
      await pumpUntil(
        tester,
        () => tester.any(inCard('a', find.byType(PageView))),
        reason: 'the cover never grew its carousel',
      );
      await tester.fling(
        inCard('a', find.byType(PageView)),
        const Offset(-120, 0),
        1000,
      );
      await settle(tester);
      expect(tester.widget<Ticks>(inCard('a', find.byType(Ticks))).active, 1);

      await tester.tap(cardOf('a'));
      await settle(tester);
      expect(find.byType(TemplatePreviewScreen), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(find.byType(CatalogScreen), findsOneWidget);
    });
  });

  testWidgets('covers fly to the preview, but not between home and grid', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final cache = useCacheDir();
      useScreen(tester, const Size(390, 1800));
      await pumpHome(
        tester,
        CollectionServer(collection).store(cache),
        ready: 'a',
      );

      // While a Hero flies, its own place on the page holds a blank: the
      // Offstage it always wraps its child in is off stage, or gone.
      bool flying(String id) => find
          .byWidgetPredicate(
            (w) => w is Hero && w.tag == 'template-$id',
            skipOffstage: false,
          )
          .evaluate()
          .any((hero) {
            var shown = false;
            void visit(Element e) {
              final w = e.widget;
              if (w is Offstage) {
                shown = !w.offstage;
              } else {
                e.visitChildren(visit);
              }
            }

            hero.visitChildren(visit);
            return !shown;
          });

      Future<bool> fliesDuring(Finder tapped, String id) async {
        await tester.tap(tapped);
        var flew = false;
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
          await tester.pump(const Duration(milliseconds: 16));
          flew |= flying(id);
        }
        await settle(tester);
        return flew;
      }

      expect(await fliesDuring(find.text('Browse all'), 'a'), isFalse);
      expect(find.byType(CatalogScreen), findsOneWidget);
      // The preview has its hero from the first frame only once the template
      // has loaded, so the flight to look for is the one coming back.
      await tester.tap(cardOf('a'));
      await pumpUntilPreviewed(tester, 'a');
      await settle(tester);
      expect(await fliesDuring(find.byType(BackButton), 'a'), isTrue);
      expect(await fliesDuring(find.byType(BackButton), 'a'), isFalse);
      expect(find.byType(CatalogScreen), findsNothing);
    });
  });

  testWidgets('only the tiles near the viewport are built', (tester) async {
    await tester.runAsync(() async {
      final many = [
        tpl('featured'),
        for (var i = 0; i < 60; i++)
          tpl('t$i', aspect: ['4:5', '9:16', '1:1', '16:9'][i % 4]),
      ];
      await openAll(tester, templates: many, screen: const Size(390, 844));
      expect(
        find.byType(TemplateFolio, skipOffstage: false).evaluate().length,
        lessThan(20),
      );
      expect(cardOf('t59'), findsNothing);

      // All the way down: the last tile is there, and nothing threw.
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      position.jumpTo(position.maxScrollExtent);
      await settle(tester);
      expect(position.pixels, position.maxScrollExtent);
      expect(cardOf('t59'), findsOneWidget);
      // The index stays pinned under the bar.
      expect(word('All'), findsOneWidget);
      expect(tester.getTopLeft(word('All')).dy, lessThan(110));

      // Switching sections starts back at the top.
      await tapWord(tester, 'Editorial');
      await settle(tester);
      expect(position.pixels, 0);
    });
  });

  testWidgets('a category that emptied says so', (tester) async {
    await tester.runAsync(() async {
      final server = await openAll(tester);
      await tapWord(tester, 'Minimal');
      await settle(tester);

      server.templates = collection.sublist(0, 4);
      await pullToRefresh(tester);
      await pumpUntil(
        tester,
        () => tester.any(find.text('No templates in this category yet.')),
        reason: 'the empty state never showed',
      );
      expect(title('Minimal'), findsOneWidget);
      await settle(tester);

      // The home underneath shares the refreshed collection.
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(find.text('Minimal'), findsNothing);
    });
  });

  testWidgets('PRO marks leave the grid with a purchase', (tester) async {
    await tester.runAsync(() async {
      await openAll(tester);
      expect(inCard('c', find.text('PRO')), findsOneWidget);
      tester
              .widget<CatalogScreen>(find.byType(CatalogScreen))
              .entitlements
              .isPro
              .value =
          true;
      await settle(tester);
      expect(find.text('PRO'), findsNothing);
    });
  });

  testWidgets('pull to refresh: skeleton, then the saved copy when offline', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final server = await openAll(tester);
      expect(find.byType(OfflineNote), findsNothing);
      server.offline = true;
      await pullToRefresh(tester);
      await pumpUntil(
        tester,
        () => tester.any(find.byType(OfflineNote)),
        reason: 'the offline note never showed',
      );
      expect(cardOf('a'), findsOneWidget);
    });
  });

  testWidgets('opened before the index lands: skeleton, then the grid', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final server = CollectionServer(collection)
        ..indexGate = Future<void>.delayed(const Duration(milliseconds: 1200));
      final cache = useCacheDir();
      useScreen(tester, const Size(390, 1800));
      await pumpHome(tester, server.store(cache));
      await tester.tap(find.text('Browse all'));
      await settle(tester);
      expect(find.byType(CatalogScreen), findsOneWidget);
      final ghosts = find.descendant(
        of: find.byType(Breathing),
        matching: find.byType(ColoredBox),
      );
      expect(ghosts, findsNWidgets(6));
      await pumpUntil(
        tester,
        () => tester.any(cardOf('a')),
        reason: 'the grid never replaced the skeleton',
      );
    });
  });

  testWidgets('out of reach: retry, and the way to Projects', (tester) async {
    await tester.runAsync(() async {
      final server = CollectionServer(collection)..offline = true;
      final cache = useCacheDir();
      useScreen(tester, const Size(390, 1800));
      await pumpHome(tester, server.store(cache));
      await pumpUntil(
        tester,
        () => tester.any(find.byType(OutOfReach)),
        reason: 'the home never gave up',
      );
      await tester.tap(find.text('Browse all'));
      await settle(tester);
      expect(find.byType(CatalogScreen), findsOneWidget);
      expect(find.byType(OutOfReach), findsOneWidget);

      server.offline = false;
      await tester.tap(find.text('Try again'));
      await pumpUntil(
        tester,
        () => tester.any(cardOf('a')),
        reason: 'retrying never brought the grid back',
      );
    });
  });
}
