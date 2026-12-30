import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:collageapp/src/model/fill.dart';
import 'package:collageapp/src/model/gradient_presets.dart';
import 'package:collageapp/src/model/migrate_v4.dart';
import 'package:collageapp/src/model/slide_ops.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:flutter_test/flutter_test.dart';

const _red = Color(0xFFFF0000);
const _green = Color(0xFF00FF00);
const _blue = Color(0xFF0000FF);
const _white = Color(0xFFFFFFFF);

final _a = BackgroundGradient.of(135, const [_red, _blue]);
final _b = BackgroundGradient.of(90, const [_green, _white, _blue]);

/// Slides red, green and blue; the second one with gradient [_a].
Document _doc({
  List<BackgroundGradient?>? gradients,
  BackgroundGradient? span,
  double gutter = 0,
}) => Document(
  id: 'd',
  schemaVersion: 4,
  version: 1,
  name: 'Doc',
  aspectRatio: '4:5',
  slideWidth: 400,
  slideHeight: 500,
  slideCount: 3,
  gutter: gutter,
  slideBackgrounds: const [_red, _green, _blue],
  slideGradients: gradients ?? [null, _a, null],
  spanGradient: span,
  layers: const [],
);

Map<String, dynamic> _roundTrip(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

BackgroundGradient? _read(String json) =>
    BackgroundGradient.fromJson(jsonDecode(json));

void main() {
  group('the shared contract', () {
    final contract =
        jsonDecode(
              File('test/fixtures/gradient_parity.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    Offset point(Object? json) => switch (json) {
      {'x': final num x, 'y': final num y} => Offset(
        x.toDouble(),
        y.toDouble(),
      ),
      _ => throw StateError('not a point: $json'),
    };

    for (final case_ in (contract['cases'] as List).cast<Map>()) {
      test(case_['name'], () {
        final size = case_['rect'] as Map;
        final rect =
            point(size) &
            Size(
              (size['width'] as num).toDouble(),
              (size['height'] as num).toDouble(),
            );
        final g = _a.withAngle((case_['angle'] as num).toDouble());
        expect(
          (g.start(rect) - point(case_['start'])).distance,
          lessThan(.001),
        );
        expect((g.end(rect) - point(case_['end'])).distance, lessThan(.001));
      });
    }
  });

  test('the end colours land on corners at any angle, and only there', () {
    const rect = Rect.fromLTWH(50, 20, 400, 500);
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ];
    for (var angle = 0.0; angle <= 360; angle += 7.5) {
      final g = _a.withAngle(angle);
      final reds = [for (final c in corners) g.colorAt(c, rect).r];
      expect(reds, anyElement(closeTo(1, .001)), reason: '$angle');
      expect(reds, anyElement(closeTo(0, .001)), reason: '$angle');
      expect(g.colorAt(rect.center, rect).r, closeTo(.5, .001));
    }
  });

  group('JSON', () {
    test('goes there and back', () {
      for (final g in [_a, _b, for (final p in kGradientPresets) p.gradient]) {
        expect(BackgroundGradient.fromJson(_roundTrip(g.toJson())), g);
      }
      expect(_a.toJson(), {
        'angle': 135,
        'stops': [
          {'color': '#FF0000', 'at': 0},
          {'color': '#0000FF', 'at': 1},
        ],
      });
    });

    test('is put right where it can be', () {
      final g = _read(
        '{"angle": 495, "stops": ['
        '{"color": "#0000FF80", "at": 7},'
        '{"color": "#00FF00", "at": 0.3},'
        '{"color": "#FF000000", "at": -1}]}',
      );
      expect(
        g,
        const BackgroundGradient(
          angle: 135,
          stops: [
            GradientStop(_red, 0),
            GradientStop(_green, .3),
            GradientStop(_blue, 1),
          ],
        ),
      );
      // The ends reach the ends.
      expect(
        _read(
          '{"stops": [{"color": "#FF0000", "at": 0.2},'
          '{"color": "#0000FF", "at": 0.8}]}',
        ),
        _a.withAngle(0),
      );
    });

    test('that is no gradient leaves the solid colour', () {
      for (final bad in [
        'null',
        '"#FF0000"',
        '{}',
        '{"stops": 3}',
        '{"stops": [{"color": "#FF0000", "at": 0}]}',
        '{"stops": [{"color": "#FF0000", "at": 0}, {"color": 5, "at": 1}]}',
      ]) {
        expect(_read(bad), isNull, reason: bad);
      }
    });
  });

  test('a third colour comes in without a change, and goes again', () {
    const rect = Rect.fromLTWH(0, 0, 400, 500);
    final three = _a.withMiddle();
    expect(three.stops.length, 3);
    const at = Offset(90, 300);
    expect(three.colorAt(at, rect).r, closeTo(_a.colorAt(at, rect).r, .01));
    expect(three.withColor(1, _green).withoutMiddle(), _a);
  });

  test('twelve presets, each a different one', () {
    expect(kGradientPresets.length, 12);
    expect({for (final p in kGradientPresets) p.name}.length, 12);
    expect({for (final p in kGradientPresets) p.gradient}.length, 12);
  });

  group('a template', () {
    const layers = '"layers": []';
    final gradient = jsonEncode(_a.toJson());
    Template read(String canvas, String rest) => Template.fromJson(
      jsonDecode(
            '{"id": "t", "schemaVersion": 1, "version": 1, "name": "T",'
            '"aspectRatio": "post", "canvas": {"width": 400, "height": 500'
            '$canvas}, $rest}',
          )
          as Map<String, dynamic>,
    );

    test('carries it in the canvas (one panel) or in each panel', () {
      final one = read(
        ', "backgroundColor": "#FF0000", "backgroundGradient": $gradient',
        layers,
      );
      expect(one.panels.single.backgroundGradient, _a);
      expect(one.panels.single.backgroundColor, _red);

      final two = read(
        '',
        '"panels": [{"id": "p1", "backgroundColor": "#FF0000",'
            '"backgroundGradient": $gradient, $layers},'
            '{"id": "p2", "backgroundColor": "#00FF00", $layers}]',
      );
      expect(two.panels.first.backgroundGradient, _a);
      expect(two.panels.last.backgroundGradient, isNull);
      final back = Template.fromJson(_roundTrip(two.toJson()));
      expect(back.panels.first.backgroundGradient, _a);
      expect(
        two.panels.last.toJson().containsKey('backgroundGradient'),
        isFalse,
      );
    });

    test('takes it along to the continuous canvas', () {
      final template = Template(
        id: 't',
        schemaVersion: 3,
        version: 1,
        name: 'T',
        aspectRatio: 'post',
        canvasWidth: 400,
        canvasHeight: 500,
        panels: [
          Panel(
            id: 'p1',
            backgroundColor: _red,
            backgroundGradient: _a,
            layers: const [],
          ),
          const Panel(id: 'p2', backgroundColor: _green, layers: []),
          Panel(
            id: 'p3',
            backgroundColor: _green,
            backgroundGradient: _b,
            layers: const [],
          ),
        ],
      );
      // The user had painted the third one white.
      final d = migrateToV4(
        template,
        const SlotContent(panelBackgrounds: {'p3': _white}),
      ).document;
      expect(d.slideGradients, [_a, null, null]);
      expect(d.slideBackgrounds, [_red, _green, _white]);
    });
  });

  group('a document', () {
    test('saves its gradients, and nothing new without any', () {
      final d = _doc(span: _b);
      final back = Document.fromJson(_roundTrip(d.toJson()));
      expect(back.slideGradients, [null, _a, null]);
      expect(back.spanGradient, _b);

      final plain = _doc(gradients: const [null, null, null]).toJson();
      expect(plain.keys, isNot(contains('slideGradients')));
      expect(plain.keys, isNot(contains('spanGradient')));
      final old = Document.fromJson(_roundTrip(plain));
      expect(old.gradientFor(1), isNull);
      expect(old.spanGradient, isNull);
    });

    test('keeps each gradient on its slide', () {
      expect(addSlide(_doc()).slideGradients, [null, _a, null, null]);
      expect(addSlide(_doc(), at: 0).slideGradients, [null, null, _a, null]);
      expect(removeSlide(_doc(), 0).slideGradients, [_a, null]);
      expect(removeSlide(_doc(), 1).slideGradients, [null, null]);
      expect(reorderSlide(_doc(), 1, 2).slideGradients, [null, null, _a]);
      expect(reorderSlide(_doc(), 1, 0).slideGradients, [_a, null, null]);
    });

    test('keeps them when only layers change', () {
      const layer = ShapeLayer(
        id: 's',
        hidden: false,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        fill: _red,
      );
      final before = _doc(span: _b);
      var after = appendLayer(addLayerToSlide(before, 1, layer), layer);
      after = removeLayer(reorderLayersInSlide(after, 0, ['s']), 's');
      expect(after.slideGradients, before.slideGradients);
      expect(after.slideBackgrounds, before.slideBackgrounds);
      expect(after.spanGradient, _b);
    });

    test('that came with a short list is made whole', () {
      final d = _doc(gradients: [_a]);
      expect(d.gradientFor(2), isNull);
      expect(addSlide(d, at: 1).slideGradients, [_a, null, null, null]);
      expect(setSlideGradient(d, 2, _b).slideGradients, [_a, null, _b]);
    });

    test('a solid colour clears the gradient of its slide', () {
      final d = setSlideBackground(_doc(gradients: [_a, _b, _a]), 1, _white);
      expect(d.slideGradients, [_a, null, _a]);
      expect(d.backgroundFor(1), _white);
    });

    test('a gradient leaves its first colour as the solid one', () {
      final d = setSlideGradient(_doc(), 0, _b);
      expect(d.gradientFor(0), _b);
      expect(d.slideBackgrounds, [_green, _green, _blue]);
    });

    test('one across all slides hides their own, and gives them back', () {
      final before = _doc();
      final on = setSpanGradient(before, _b);
      expect(on.spanGradient, _b);
      expect(on.slideGradients, before.slideGradients);
      expect(on.slideBackgrounds, before.slideBackgrounds);
      final off = setSpanGradient(on, null);
      expect(off.toJson(), before.toJson());
    });

    test('a solid colour under one across all slides turns that off', () {
      final d = setSlideBackground(_doc(span: _b), 0, _white);
      expect(d.spanGradient, isNull);
      expect(d.backgroundFor(0), _white);
      expect(d.gradientFor(1), _a);
    });

    test('knows what is behind each slide', () {
      final d = _doc(gutter: 50);
      expect(d.bounds, const Rect.fromLTWH(0, 0, 1300, 500));
      expect(d.backdropAt(0), _red);
      expect(d.backdropAt(1).r, closeTo(.5, .001));
      final span = _doc(
        span: BackgroundGradient.of(90, const [Color(0xFF000000), _white]),
      );
      expect(span.backdropAt(0).r, closeTo(1 / 6, .001));
      expect(span.backdropAt(2).r, closeTo(5 / 6, .001));
    });
  });
}
