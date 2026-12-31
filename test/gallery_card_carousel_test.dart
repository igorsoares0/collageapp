import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:collageapp/src/widgets/layer_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_support.dart';

/// Home covers render the real template document, not the stored thumbnail:
/// multi-slide ones swipe sideways inside the cover, single-slide ones are a
/// plain canvas. The page itself keeps scrolling vertically.
void main() {
  final collection = [
    tpl('featured', slides: 3),
    tpl('multi', slides: 3),
    tpl('single', aspect: '9:16'),
    // More ticks than a half-width cover has room for at full size.
    tpl('long', slides: 20, category: 'Lifestyle'),
    tpl('long2', slides: 2, category: 'Lifestyle'),
    tpl('m1', category: 'Minimal'),
    tpl('m2', category: 'Minimal'),
  ];

  Future<void> pump(WidgetTester tester, {double height = 844}) async {
    final cache = useCacheDir();
    useScreen(tester, Size(390, height));
    await pumpHome(
      tester,
      CollectionServer(collection).store(cache),
      ready: 'multi',
    );
    await pumpUntil(
      tester,
      () => tester.any(inCard('multi', find.byType(PageView))),
      reason: 'the multi-slide cover never grew its carousel',
    );
  }

  ScrollPosition pageOf(WidgetTester tester, String id) => tester
      .state<ScrollableState>(inCard(id, find.byType(Scrollable)))
      .position;

  ScrollPosition homeOf(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  int activeTick(WidgetTester tester, String id) =>
      tester.widget<Ticks>(inCard(id, find.byType(Ticks))).active;

  testWidgets('a block cover swipes through its slides, ticks following', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pump(tester, height: 1400);
      expect(activeTick(tester, 'multi'), 0);

      await tester.fling(
        inCard('multi', find.byType(PageView)),
        const Offset(-120, 0),
        1000,
      );
      await settle(tester);

      expect(pageOf(tester, 'multi').pixels, 170);
      expect(activeTick(tester, 'multi'), 1);
      expect(homeOf(tester).pixels, 0, reason: 'the page must not move');
    });
  });

  testWidgets('dragging a cover vertically scrolls the home', (tester) async {
    await tester.runAsync(() async {
      await pump(tester);
      await tester.drag(
        inCard('featured', find.byType(PageView)),
        const Offset(0, -300),
      );
      await settle(tester);
      final afterFeatured = homeOf(tester).pixels;
      expect(afterFeatured, greaterThan(200));

      await tester.drag(
        inCard('multi', find.byType(PageView)),
        const Offset(0, -150),
        warnIfMissed: false,
      );
      await settle(tester);
      expect(homeOf(tester).pixels, greaterThan(afterFeatured));
      expect(pageOf(tester, 'multi').pixels, 0);
    });
  });

  testWidgets('a single-slide cover renders live, without a carousel', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pump(tester, height: 1400);
      // It renders the real document, like the preview does — the stored
      // thumbnail is saved at 240px and a cover asks for about twice that.
      expect(inCard('single', find.byType(SlideView)), findsOneWidget);
      // But no carousel: a PageView here could never scroll.
      expect(inCard('single', find.byType(PageView)), findsNothing);
      expect(inCard('single', find.byType(Ticks)), findsNothing);
    });
  });

  testWidgets('ticks of a long carousel stay within the cover', (tester) async {
    await tester.runAsync(() async {
      await pump(tester, height: 2600);
      await pumpUntil(
        tester,
        () => tester.any(inCard('long', find.byType(Ticks))),
        reason: 'the long carousel never loaded',
      );
      // An overflow would also have failed the test on its own.
      expect(
        tester.getSize(inCard('long', find.byType(Ticks))).width,
        lessThanOrEqualTo(170),
      );
    });
  });

  testWidgets('tapping a carousel cover opens the preview it pairs with', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pump(tester, height: 1400);
      // The tap lands on the carousel area, not the label: the PageView must
      // not swallow it.
      await tester.tap(
        inCard('multi', find.byType(PageView)),
        warnIfMissed: false,
      );
      await pumpUntilPreviewed(tester, 'multi');
    });
  });
}
