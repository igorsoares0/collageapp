import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/migrate_v4.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/model/text_look.dart';
import 'package:collageapp/src/rendering/export.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart' show testFontResolver;

const _stroke = TextStroke(color: Color(0xFFD00000), width: .06);
const _shadow = TextShadowSpec(
  color: Color(0x80000000),
  blur: .1,
  dx: .2,
  dy: .1,
);
const _background = TextBackground(
  color: Color(0xCC99DDFF),
  paddingX: .3,
  paddingY: .15,
  radius: .2,
);
const _all = TextLook(
  letterSpacing: .1,
  lineHeight: 1.5,
  stroke: _stroke,
  shadow: _shadow,
  background: _background,
);

TextLayer _text([
  TextLook look = const TextLook(),
  String alignment = 'center',
]) => TextLayer(
  id: 'text_1',
  hidden: false,
  slotId: 'title',
  x: 50,
  y: 50,
  width: 500,
  fontFamily: 'Inter',
  fontSize: 50,
  fontWeight: 400,
  color: const Color(0xFFFFFFFF),
  alignment: alignment,
  letterSpacing: look.letterSpacing,
  lineHeight: look.lineHeight,
  stroke: look.stroke,
  shadow: look.shadow,
  background: look.background,
);

Document _document(TextLayer layer) => Document(
  id: 'd',
  schemaVersion: 4,
  version: 1,
  name: 'Text',
  aspectRatio: '1:1',
  slideWidth: 600,
  slideHeight: 250,
  slideCount: 1,
  gutter: 0,
  slideBackgrounds: const [Color(0xFF888888)],
  layers: [layer],
);

Map<String, dynamic> _roundTrip(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

void main() {
  group('colours', () {
    test('take an alpha, last', () {
      expect(parseHexColor('#11223380'), const Color(0x80112233));
      expect(colorToHex(const Color(0x80112233)), '#11223380');
      expect(colorToHex(const Color(0x00FFFFFF)), '#FFFFFF00');
    });
    test('stay six digits when opaque', () {
      expect(colorToHex(const Color(0xFF00AB0C)), '#00AB0C');
      expect(parseHexColor('#00AB0C'), const Color(0xFF00AB0C));
    });
    test('fall back to black', () {
      for (final bad in ['', '#FFF', '#1122334', '#GG223344']) {
        expect(parseHexColor(bad), const Color(0xFF000000), reason: bad);
      }
    });
  });

  group('JSON', () {
    test('of a layer keeps the five effects', () {
      final json = _roundTrip(_text(_all).toJson());
      expect(json['letterSpacing'], .1);
      expect(json['stroke'], {'color': '#D00000', 'width': .06});
      expect((json['shadow'] as Map)['color'], '#00000080');
      final back = Layer.fromJson(json)! as TextLayer;
      expect(TextLook.fromLayer(back), _all);
      expect(back.toJson(), _text(_all).toJson());
    });

    test('of a look goes there and back', () {
      expect(TextLook.fromJson(_roundTrip(_all.toJson())), _all);
      expect(const TextLook().toJson(), isEmpty);
      expect(TextLook.fromJson(const {}), const TextLook());
    });

    test('of a plain layer has none of the new fields', () {
      expect(
        _text().toJson().keys,
        isNot(
          anyElement(
            isIn([
              'letterSpacing',
              'lineHeight',
              'stroke',
              'shadow',
              'background',
            ]),
          ),
        ),
      );
    });

    test('out of range is held inside it', () {
      final high = TextLook.fromJson(const {
        'letterSpacing': 9,
        'lineHeight': 9,
        'stroke': {'color': '#000000', 'width': 9},
        'shadow': {'color': '#000000', 'blur': 9, 'dx': 9, 'dy': -9},
        'background': {
          'color': '#000000',
          'paddingX': 9,
          'paddingY': 9,
          'radius': 9,
        },
      });
      expect(high.letterSpacing, .5);
      expect(high.lineHeight, 3);
      expect(high.stroke!.width, .3);
      expect([high.shadow!.blur, high.shadow!.dx, high.shadow!.dy], [1, 1, -1]);
      expect([
        high.background!.paddingX,
        high.background!.paddingY,
        high.background!.radius,
      ], everyElement(2));

      final low = TextLook.fromJson(const {
        'letterSpacing': -9,
        'lineHeight': 0,
        'stroke': {'color': '#000000', 'width': 0},
        'background': {'color': '#000000', 'paddingX': -1},
      });
      expect(low.letterSpacing, -.1);
      expect(low.lineHeight, .7);
      expect(low.stroke!.width, .01);
      expect(low.background!.paddingX, 0);
    });

    test('with holes does not break', () {
      final look = TextLook.fromJson(const {
        'stroke': <String, dynamic>{},
        'shadow': null,
        'background': 'red',
      });
      expect(look.stroke!.color, const Color(0xFF000000));
      expect(look.shadow, isNull);
      expect(look.background, isNull);
    });
  });

  test('copyWith changes, clears and leaves alone', () {
    expect(_all.copyWith(letterSpacing: 0).letterSpacing, 0);
    expect(_all.copyWith(letterSpacing: 0).lineHeight, 1.5);
    expect(_all.copyWith(lineHeight: () => null).lineHeight, isNull);
    final cleared = _all.copyWith(stroke: () => null);
    expect(cleared.stroke, isNull);
    expect(cleared.shadow, _shadow);
  });

  test('the migration to the continuous canvas keeps the effects', () {
    Panel panel(String id, List<Layer> layers) =>
        Panel(id: id, backgroundColor: const Color(0xFFFFFFFF), layers: layers);
    final result = migrateToV4(
      Template(
        id: 't',
        schemaVersion: 3,
        version: 1,
        name: 'T',
        aspectRatio: '1:1',
        canvasWidth: 600,
        canvasHeight: 600,
        panels: [
          panel('a', const []),
          panel('b', [_text(_all)]),
        ],
      ),
      const SlotContent().withLook('title', const TextLook(letterSpacing: .2)),
    );
    final layer = result.document.layers.single as TextLayer;
    expect(layer.x, 650);
    expect(TextLook.fromLayer(layer), _all);
    expect(result.content.lookFor('title')!.letterSpacing, .2);
  });

  group('SlotContent', () {
    test("a user's look replaces the template's whole", () {
      final layer = _text(_all);
      const mine = TextLook(letterSpacing: .3);
      expect(effectiveLook(layer, const SlotContent()), _all);
      final content = const SlotContent().withLook('title', mine);
      expect(effectiveLook(layer, content), mine);
      expect(
        effectiveLook(layer, content.withText('title', 'Hi').withoutLook('x')),
        mine,
      );
      expect(effectiveLook(layer, content.withoutLook('title')), _all);
    });

    test('forgets the looks of deleted slots', () {
      final two = const SlotContent()
          .withLook('a', _all)
          .withLook('b', const TextLook());
      expect(two.keepingEffects(['b']).looks.keys, ['b']);
      expect(two.keepingEffects(['a', 'b']), same(two));
    });

    test('is saved with its looks, and reads files without any', () async {
      final dir = await Directory.systemTemp.createTemp('text_look_test');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // Windows can hold on to a file for a moment; it is a temp dir.
        }
      });
      final store = ProjectStore(dirOverride: dir);
      Future<SlotContent> reopened(String id, SlotContent content) async {
        await store.saveDocument(
          ContinuousProject(
            id: id,
            name: 'P',
            updatedAt: DateTime.utc(2026, 12, 30),
            document: _document(_text()),
            content: content,
            migrated: false,
          ),
        );
        return (await store.loadAsDocument(id))!.content;
      }

      final content = await reopened(
        'p_1',
        const SlotContent().withLook('title', _all),
      );
      expect(content.looks, {'title': _all});

      await reopened('p_2', const SlotContent());
      final file = File('${dir.path}/projects/p_2/project.json');
      final json = jsonDecode(await file.readAsString()) as Map;
      (json['content'] as Map).remove('looks');
      await file.writeAsString(jsonEncode(json));
      expect((await store.loadAsDocument('p_2'))!.content.looks, isEmpty);
    });
  });

  group('on the canvas', () {
    Future<void> pump(
      WidgetTester tester,
      TextLayer layer, {
      SlotContent content = const SlotContent(texts: {'title': 'Ab cd'}),
      String? editing,
    }) async {
      tester.view.physicalSize = const Size(600, 250);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Material(
            child: CanvasView(
              document: _document(layer),
              content: content,
              fontResolver: testFontResolver,
              editingSlotId: editing,
              onTextChanged: (_, _) {},
            ),
          ),
        ),
      );
    }

    ({Size size, double naturalWidth}) measure(
      WidgetTester tester,
      TextLayer layer, [
      SlotContent content = const SlotContent(texts: {'title': 'Ab cd'}),
    ]) => measureTextLayer(
      tester.element(find.byType(CanvasView)),
      layer,
      content,
      testFontResolver,
    );

    testWidgets('spacing and line height change the box, and it stays the '
        "text's own", (tester) async {
      await pump(tester, _text());
      final plain = measure(tester, _text()).size;
      for (final look in const [
        TextLook(letterSpacing: .2),
        TextLook(lineHeight: 2),
        TextLook(letterSpacing: -.1, lineHeight: .7),
        _all,
      ]) {
        for (final alignment in ['left', 'center', 'right']) {
          final layer = _text(look, alignment);
          await pump(tester, layer);
          final size = measure(tester, layer).size;
          expect(size, isNot(plain));
          expect(size, tester.getSize(find.text('Ab cd').last));
        }
      }
      expect(
        measure(tester, _text(const TextLook(lineHeight: 2))).size.height,
        100,
      );
    });

    testWidgets('outline, shadow and background do not', (tester) async {
      await pump(tester, _text());
      final plain = measure(tester, _text());
      final where = tester.getRect(find.text('Ab cd'));
      for (final look in const [
        TextLook(stroke: _stroke),
        TextLook(shadow: _shadow),
        TextLook(background: _background),
        TextLook(stroke: _stroke, shadow: _shadow, background: _background),
      ]) {
        final layer = _text(look);
        await pump(tester, layer);
        expect(measure(tester, layer), plain);
        expect(tester.getRect(find.text('Ab cd').last), where);
      }
    });

    testWidgets('a spaced line is centred in its own box', (tester) async {
      for (final alignment in ['left', 'center', 'right']) {
        await pump(tester, _text(const TextLook(letterSpacing: .4), alignment));
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('Ab cd'),
            matching: find.byType(RichText),
          ),
        );
        // Half of the first letter's spacing on each end.
        expect(
          paragraph
              .getBoxesForSelection(
                const TextSelection(baseOffset: 0, extentOffset: 1),
              )
              .single
              .left,
          10,
          reason: alignment,
        );
      }
    });

    testWidgets('while typing there is no outline, and the letters stay put', (
      tester,
    ) async {
      for (final look in const [TextLook(), _all]) {
        final layer = _text(look, 'left');
        await pump(tester, layer);
        final shown = tester.getRect(find.text('Ab cd').last);
        await pump(tester, layer, editing: 'title');
        final field = find.byType(EditableText);
        expect(find.text('Ab cd'), findsOneWidget);
        final typed = tester.getRect(field);
        expect(typed.topLeft, shown.topLeft);
        expect(typed.height, shown.height);
        final style = tester.widget<EditableText>(field).style;
        expect(style.foreground, isNull);
        expect(style.shadows ?? const [], hasLength(look == _all ? 1 : 0));
      }
    });

    testWidgets('is read out once', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, _text(_all));
      expect(find.bySemanticsLabel('Ab cd'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('exports at twice the size as the same picture', (
      tester,
    ) async {
      // The same text authored at 50 and at 100: em measures mean the bigger
      // one, exported at half size, is the smaller one over again.
      Future<Uint8List> pixels(double scale) async {
        final key = GlobalKey();
        tester.view.physicalSize = Size(600 * scale, 250 * scale);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final base = _text(_all);
        final document = Document(
          id: 'd',
          schemaVersion: 4,
          version: 1,
          name: 'Text',
          aspectRatio: '1:1',
          slideWidth: 600 * scale,
          slideHeight: 250 * scale,
          slideCount: 1,
          gutter: 0,
          slideBackgrounds: const [Color(0xFF888888)],
          layers: [
            TextLayer(
              id: base.id,
              hidden: false,
              slotId: base.slotId,
              x: base.x * scale,
              y: base.y * scale,
              width: base.width * scale,
              fontFamily: base.fontFamily,
              fontSize: base.fontSize * scale,
              fontWeight: base.fontWeight,
              color: base.color,
              alignment: base.alignment,
              letterSpacing: base.letterSpacing,
              lineHeight: base.lineHeight,
              stroke: base.stroke,
              shadow: base.shadow,
              background: base.background,
            ),
          ],
        );
        await tester.pumpWidget(
          MaterialApp(
            home: CanvasView(
              key: ValueKey(scale),
              document: document,
              content: const SlotContent(texts: {'title': 'Ab cd'}),
              fontResolver: testFontResolver,
              exportKey: key,
            ),
          ),
        );
        return (await tester.runAsync(() async {
          final raster = await rasterDocument(
            key,
            document,
            targetSlideWidth: 600,
          );
          final data = await raster.image.toByteData();
          raster.dispose();
          return data!.buffer.asUint8List();
        }))!;
      }

      final small = await pixels(1);
      final big = await pixels(2);
      expect(big.length, small.length);
      var off = 0, painted = 0;
      for (var i = 0; i < small.length; i++) {
        off += (small[i] - big[i]).abs();
        if (i % 4 == 0 && small[i] != 0x88) painted++;
      }
      expect(painted, greaterThan(10000));
      expect(off / small.length, lessThan(1), reason: 'only edges may differ');
    });

    for (final (name, look) in const [
      ('spacing', TextLook(letterSpacing: .2, lineHeight: 1.8)),
      ('outline', TextLook(stroke: _stroke)),
      ('shadow', TextLook(shadow: _shadow)),
      ('outline_shadow', TextLook(stroke: _stroke, shadow: _shadow)),
      ('background', TextLook(background: _background)),
      ('all', _all),
    ]) {
      testWidgets('golden: $name', (tester) async {
        await pump(tester, _text(look));
        await expectLater(
          find.byType(CanvasView),
          matchesGoldenFile('goldens/text_$name.png'),
        );
      });
    }
  });
}
