import 'dart:convert';

import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/screens/template_screen.dart';
import 'package:collageapp/src/widgets/grid_style_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

// An 8×8 black PNG.
const _blackB64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAADElEQVR4nGNgGB4AAADIAAGtQHYiAAAAAElFTkSuQmCC';

class _BlackPhotos extends ImagePickerPlatform {
  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async => [
    for (var i = 0; i < 9; i++)
      XFile.fromData(base64Decode(_blackB64), name: 'p$i.png'),
  ];
}

/// A grid is inserted with its photos flush; spacing is the user's to add.
void main() {
  Future<void> pumpDraft(WidgetTester tester) async {
    tester.view.physicalSize = const Size(540, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TemplateScreen(
          draft: Template.blank(),
          fontResolver: (family, base) => base,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a new grid has no spacing, and the slider adds it', (
    tester,
  ) async {
    await pumpDraft(tester);
    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 columns'));
    await tester.pumpAndSettle();

    double gutter() =>
        tester.widget<GridStyleBar>(find.byType(GridStyleBar)).gutter;
    final cells = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('slot-placeholder-'),
    );
    double gap() =>
        tester.getRect(cells.last).left - tester.getRect(cells.first).right;

    expect(gutter(), 0);
    expect(gap(), closeTo(0, .01));

    await tester.drag(find.byType(Slider).first, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(gutter(), greaterThan(0));
    expect(gap(), greaterThan(1));
  });

  testWidgets('flush photos show no background between them', (tester) async {
    ImagePickerPlatform.instance = _BlackPhotos();
    await pumpDraft(tester);
    await tester.tap(find.text('Photo/Video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 × 3'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await tester.pumpAndSettle();

    // The slide as it exports: black photos over a white background, so any
    // light pixel inside the grid is a seam.
    RenderObject? node = tester.renderObject(
      find.byKey(const ValueKey('slide-background-0')),
    );
    while (node is! RenderRepaintBoundary) {
      node = node!.parent;
    }
    final slide = node;
    await tester.runAsync(() async {
      final image = await slide.toImage(pixelRatio: 1080 / slide.size.width);
      final bytes = (await image.toByteData())!;
      int red(int x, int y) => bytes.getUint8((y * image.width + x) * 4);
      expect(red(20, 20), 255, reason: 'the background is white');

      final inset = (image.width * .08).ceil() + 2;
      var light = 0;
      for (var y = inset; y < image.height - inset; y++) {
        for (var x = inset; x < image.width - inset; x++) {
          if (red(x, y) > 2) light++;
        }
      }
      expect(light, 0);
      image.dispose();
    });
  });
}
