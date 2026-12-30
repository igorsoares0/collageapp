import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:collageapp/src/api/project_store.dart';
import 'package:collageapp/src/model/color_adjust.dart';
import 'package:collageapp/src/model/color_presets.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/rendering/adjusted.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart';

/// What [m] makes of a colour, channels 0..255.
List<double> apply(List<double> m, List<double> rgb) => [
  for (var row = 0; row < 3; row++)
    m[row * 5] * rgb[0] +
        m[row * 5 + 1] * rgb[1] +
        m[row * 5 + 2] * rgb[2] +
        m[row * 5 + 3] * 255 +
        m[row * 5 + 4],
];

Matcher closeToAll(List<double> want, [double by = 1e-9]) =>
    pairwiseCompare<double, double>(
      want,
      (a, b) => (a - b).abs() <= by,
      'within $by of',
    );

void main() {
  group('matrix', () {
    test('defaults, or a filter at zero, change nothing', () {
      expect(const ColorAdjust().isIdentity, isTrue);
      expect(const ColorAdjust().toMatrix(), kIdentityColorMatrix);
      const off = ColorAdjust(preset: 'noir', intensity: 0);
      expect(off.isIdentity, isTrue);
      expect(off.toMatrix(), kIdentityColorMatrix);
      expect(const ColorAdjust(fade: .1).isIdentity, isFalse);
      expect(const ColorAdjust(preset: 'noir').isIdentity, isFalse);
    });

    test('intensity goes from nothing to the whole filter', () {
      final noir = colorPresetById('noir')!.matrix;
      expect(const ColorAdjust(preset: 'noir').toMatrix(), closeToAll(noir));
      expect(
        const ColorAdjust(preset: 'noir', intensity: .5).toMatrix(),
        closeToAll([
          for (final (i, v) in noir.indexed) (v + kIdentityColorMatrix[i]) / 2,
        ]),
      );
    });

    test('steps apply in order: brightness before contrast', () {
      // 100 + 32 = 132, then twice as far from 128.
      expect(
        apply(const ColorAdjust(brightness: .5, contrast: 1).toMatrix(), [
          100,
          100,
          100,
        ]),
        closeToAll([136, 136, 136]),
      );
      expect(
        apply(composeColorMatrices([contrastMatrix(1), brightnessMatrix(.5)]), [
          100,
          100,
          100,
        ]),
        closeToAll([104, 104, 104]),
      );
    });

    test('the filter comes before the adjustments', () {
      final both = const ColorAdjust(preset: 'warm', saturation: -1).toMatrix();
      final [r, g, b] = apply(both, [200, 120, 40]);
      expect(r, closeTo(g, 1e-9));
      expect(g, closeTo(b, 1e-9));
    });

    test('each adjustment does what its name says', () {
      List<double> grey(ColorAdjust a) => apply(a.toMatrix(), [100, 100, 100]);
      expect(grey(const ColorAdjust(brightness: 1)).first, 164);
      expect(grey(const ColorAdjust(contrast: -1)).first, 114);
      expect(grey(const ColorAdjust(contrast: 1)).first, 72);
      final warm = grey(const ColorAdjust(warmth: 1));
      expect(warm[0], greaterThan(100));
      expect(warm[1], 100);
      expect(warm[2], lessThan(100));
      final faded = const ColorAdjust(fade: 1).toMatrix();
      expect(apply(faded, [0, 0, 0]).first, greaterThan(20));
      expect(apply(faded, [255, 255, 255]).first, lessThan(255));
      final bw = const ColorAdjust(saturation: -1).toMatrix();
      expect(apply(bw, [255, 255, 255]), closeToAll([255, 255, 255], 1e-6));
      expect(apply(bw, [255, 0, 0]).toSet().length, 1);
    });

    test('alpha is never touched', () {
      for (final preset in kColorPresets) {
        expect(preset.matrix.sublist(15), [0, 0, 0, 1, 0], reason: preset.id);
        for (final row in [0, 1, 2]) {
          expect(preset.matrix[row * 5 + 3], 0, reason: preset.id);
        }
      }
    });
  });

  group('presets', () {
    test('are twelve, four of them free', () {
      expect(kColorPresets, hasLength(12));
      expect({for (final p in kColorPresets) p.id}, hasLength(12));
      expect(
        [
          for (final p in kColorPresets)
            if (!p.premium) p.label,
        ],
        ['Clean', 'Warm', 'Mono', 'Vivid'],
      );
    });

    // Saved projects hold a filter's name, not its numbers: if one of these has
    // to change, it is a new filter.
    const frozen = {
      'clean': [
        1.1308,
        -0.0609,
        -0.0061,
        0,
        -0.0931,
        -0.0184,
        1.1046,
        -0.0062,
        0,
        0.8192,
        -0.0186,
        -0.0627,
        1.1776,
        0,
        1.7315,
      ],
      'warm': [
        1.1866,
        -0.0787,
        -0.0079,
        0,
        10.2240,
        -0.0213,
        1.0285,
        -0.0072,
        0,
        3.8400,
        -0.0191,
        -0.0644,
        0.9835,
        0,
        -2.5440,
      ],
      'mono': [
        0.2296,
        0.7724,
        0.0780,
        0,
        -10.2400,
        0.2296,
        0.7724,
        0.0780,
        0,
        -10.2400,
        0.2296,
        0.7724,
        0.0780,
        0,
        -10.2400,
      ],
      'vivid': [
        1.5981,
        -0.3798,
        -0.0383,
        0,
        -23.0400,
        -0.1129,
        1.3312,
        -0.0383,
        0,
        -23.0400,
        -0.1129,
        -0.3798,
        1.6727,
        0,
        -23.0400,
      ],
      'golden': [
        1.0318,
        0.0801,
        0.0081,
        0,
        12.0000,
        0.0213,
        0.9715,
        0.0072,
        0,
        4.0000,
        0.0157,
        0.0529,
        0.6713,
        0,
        0,
      ],
      'film': [
        0.9236,
        0.2056,
        0.0208,
        0,
        -15.2000,
        0.0575,
        1.0040,
        0.0195,
        0,
        -2.0480,
        0.0477,
        0.1604,
        0.6889,
        0,
        15.0240,
      ],
      'fade': [
        0.6024,
        0.1341,
        0.0135,
        0,
        44.6750,
        0.0399,
        0.6966,
        0.0135,
        0,
        44.6750,
        0.0399,
        0.1341,
        0.5760,
        0,
        44.6750,
      ],
      'noir': [
        0.3402,
        1.1443,
        0.1155,
        0,
        -86.4000,
        0.3402,
        1.1443,
        0.1155,
        0,
        -86.4000,
        0.3402,
        1.1443,
        0.1155,
        0,
        -86.4000,
      ],
      'cool': [
        0.8291,
        0.0644,
        0.0065,
        0,
        -6.0000,
        0.0213,
        0.9715,
        0.0072,
        0,
        0,
        0.0234,
        0.0787,
        0.9979,
        0,
        6.0000,
      ],
      'coast': [
        0.8939,
        -0.0308,
        -0.0031,
        0,
        6.6048,
        -0.0106,
        1.0142,
        -0.0036,
        0,
        17.6800,
        -0.0106,
        -0.0358,
        1.0464,
        0,
        23.6800,
      ],
      'bloom': [
        0.9250,
        0,
        0,
        0,
        33.5200,
        0,
        0.8325,
        0,
        0,
        19.9680,
        0,
        0,
        0.8880,
        0,
        28.8992,
      ],
      'matte': [
        0.6157,
        0.2128,
        0.0215,
        0,
        11.5200,
        0.0620,
        0.7500,
        0.0210,
        0,
        11.1360,
        0.0582,
        0.1958,
        0.5281,
        0,
        11.9840,
      ],
    };
    test('keep their colours for good', () {
      expect(frozen.keys, [for (final p in kColorPresets) p.id]);
      for (final p in kColorPresets) {
        expect(
          p.matrix.sublist(0, 15),
          closeToAll(frozen[p.id]!.map((v) => v.toDouble()).toList(), 1e-4),
          reason: p.id,
        );
      }
    });
  });

  group('json', () {
    test('round trips, leaving defaults out', () {
      expect(const ColorAdjust().toJson(), isEmpty);
      expect(const ColorAdjust(warmth: .3).toJson(), {'warmth': .3});
      const full = ColorAdjust(
        preset: 'film',
        intensity: .4,
        brightness: -.1,
        contrast: .2,
        saturation: -.3,
        warmth: .4,
        fade: .5,
      );
      final json = jsonDecode(jsonEncode(full.toJson()));
      expect(ColorAdjust.fromJson(json as Map<String, dynamic>), full);
    });

    test('an unknown filter is dropped, the rest stays', () {
      expect(
        ColorAdjust.fromJson({'preset': 'gone', 'intensity': .5, 'fade': .2}),
        const ColorAdjust(fade: .2),
      );
    });
  });

  group('slot content', () {
    const look = ColorAdjust(preset: 'mono', fade: .2);
    final base = const SlotContent()
        .withImage('a', MemoryImage(png()))
        .withAdjust('a', look);

    test('an identity is no entry at all', () {
      expect(base.adjustFor('a'), look);
      expect(base.withAdjust('a', const ColorAdjust()).adjusts, isEmpty);
      expect(
        base
            .withAdjust('a', const ColorAdjust(preset: 'mono', intensity: 0))
            .adjusts,
        isEmpty,
      );
    });

    test('stays with the slot whatever is put in it', () {
      final image = MemoryImage(png());
      final video = base.withVideo('a', clipOf('/v/a.mp4'), image);
      for (final content in [
        base.withImage('a', image),
        video,
        video.withVideoTrim('a', 0, 2000, image),
        video.withImage('a', image),
        base.withCutout('a', image),
        base.withCutout('a', image).withoutCutout('a'),
        base.withoutPanelScopedOverrides(),
        base.withScale('a', 2),
      ]) {
        expect(content.adjustFor('a'), look);
      }
    });

    test('goes when its slot does', () {
      final two = base.withAdjust('b', look);
      expect(two.keepingAdjusts(['b', 'c']).adjusts.keys, ['b']);
      expect(two.keepingAdjusts(['a', 'b']), same(two));
    });
  });

  group('persistence', () {
    late Directory dir;
    late ProjectStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('color_adjust_test');
      store = ProjectStore(dirOverride: dir);
    });
    tearDown(() async {
      // Windows can hold on to a file for a moment.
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

    Future<Map<String, dynamic>> saved(SlotContent content) async {
      await store.saveDocument(
        ContinuousProject(
          id: 'p_1',
          name: 'Look',
          updatedAt: DateTime.utc(2026, 12, 29),
          document: videoDocument(slides: 2),
          content: content,
          migrated: false,
        ),
      );
      final file = dir
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('project.json'));
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    }

    test('saves and loads, in the same file layout as ever', () async {
      const look = ColorAdjust(preset: 'warm', intensity: .6, contrast: -.2);
      final json = await saved(const SlotContent().withAdjust('slot_1', look));
      expect(json['projectVersion'], kDocumentLayoutVersion);
      final content = (await store.loadAsDocument('p_1'))!.content;
      expect(content.adjusts, {'slot_1': look});
    });

    test('a filter this version lacks leaves the other adjustments', () async {
      final json = await saved(const SlotContent());
      (json['content'] as Map<String, dynamic>)['adjusts'] = {
        'slot_1': {'preset': 'gone', 'warmth': .5},
        'slot_2': {'preset': 'gone'},
      };
      final file = dir
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('project.json'));
      await file.writeAsString(jsonEncode(json));
      final content = (await store.loadAsDocument('p_1'))!.content;
      expect(content.adjusts, {'slot_1': const ColorAdjust(warmth: .5)});
    });
  });

  group('canvas', () {
    /// Skin, sky, foliage, red, and a grey ramp: 4×2 flat patches.
    Future<MemoryImage> patches(WidgetTester tester) async {
      const colors = [
        Color(0xFFDCAA8C),
        Color(0xFF78AADC),
        Color(0xFF467832),
        Color(0xFFC82828),
        Color(0xFF000000),
        Color(0xFF555555),
        Color(0xFFAAAAAA),
        Color(0xFFFFFFFF),
      ];
      final bytes = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        for (final (i, color) in colors.indexed) {
          canvas.drawRect(
            Rect.fromLTWH(i % 4 * 25, i ~/ 4 * 50, 25, 50),
            Paint()..color = color,
          );
        }
        final image = await recorder.endRecording().toImage(100, 100);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      return MemoryImage(bytes!);
    }

    Future<void> pumpCanvas(WidgetTester tester, SlotContent content) async {
      tester.view.physicalSize = const Size(400, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: CanvasView(
            document: videoDocument(),
            content: content,
            fontResolver: testFontResolver,
          ),
        ),
      );
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        await tester.runAsync(
          () => precacheImage(image.image, tester.element(find.byType(Image))),
        );
      }
      await tester.pumpAndSettle();
    }

    for (final (name, look) in [
      ('filter', const ColorAdjust(preset: 'golden')),
      ('black_and_white', const ColorAdjust(saturation: -1)),
    ]) {
      testWidgets('paints the photo, and only it, through: $name', (
        tester,
      ) async {
        final photo = await patches(tester);
        await pumpCanvas(
          tester,
          const SlotContent()
              .withImage('slot_1', photo)
              .withAdjust('slot_1', look),
        );
        await expectLater(
          find.byType(CanvasView),
          matchesGoldenFile('goldens/adjust_$name.png'),
        );
      });
    }

    testWidgets('an empty slot has nothing to filter', (tester) async {
      await pumpCanvas(
        tester,
        const SlotContent().withAdjust('slot_1', const ColorAdjust(fade: 1)),
      );
      expect(find.byType(ColorFiltered), findsNothing);
      expect(find.byType(Adjusted), findsNothing);
    });
  });
}
