import 'dart:convert';

import 'package:collageapp/src/api/template_api.dart';
import 'package:collageapp/src/model/migrate_v4.dart';
import 'package:collageapp/src/model/slot_content.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/rendering/template_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'video_support.dart' show testFontResolver;

/// Which templates this app shows: docs/feature-schema-gate.md.
void main() {
  const cases = <(int, List<String>?, bool)>[
    (1, null, true),
    (2, null, true),
    (3, null, true),
    (4, null, false),
    (4, ['textEffects'], false),
    (5, ['textEffects'], true),
    (5, ['textEffects', 'algoNovo'], false),
    (5, null, true),
    (6, null, false),
    (6, ['textEffects'], false),
  ];

  Map<String, dynamic> row(String id, int version, Object? requires) => {
    'id': id,
    'name': id,
    'schemaVersion': version,
    'requires': ?requires,
    'aspectRatio': 'story',
    'category': null,
    'premium': false,
    'thumbnailDataUrl': null,
  };

  test('isTemplateSupported', () {
    for (final (version, requires, supported) in cases) {
      expect(
        isTemplateSupported(version, requires ?? const []),
        supported,
        reason: '$version $requires',
      );
    }
  });

  test('parseIndex hides what is not supported', () {
    final body = jsonEncode([
      for (final (i, (version, requires, _)) in cases.indexed)
        row('$i', version, requires),
    ]);
    expect(TemplateApi.parseIndex(body).map((s) => s.id), [
      for (final (i, (_, _, supported)) in cases.indexed)
        if (supported) '$i',
    ]);
  });

  test('requires is read defensively', () {
    List<String> read(Object? requires) =>
        TemplateSummary.fromJson(row('t', 5, requires)).requires;
    expect(read(['textEffects', 7, null]), ['textEffects']);
    expect(read('textEffects'), isEmpty);
    // What the server sends for a template without the field.
    expect(
      TemplateSummary.fromJson({
        ...row('t', 1, null),
        'requires': null,
      }).requires,
      isEmpty,
    );
  });

  const text = {
    'id': 'text_1',
    'type': 'text',
    'slotId': 'title',
    'x': 50,
    'y': 50,
    'width': 500,
    'fontFamily': 'Inter',
    'fontSize': 50,
    'fontWeight': 400,
    'color': '#FFFFFF',
    'alignment': 'center',
    'stroke': {'color': '#D00000', 'width': .06},
    'shadow': {'color': '#00000080', 'blur': .1, 'dx': .2, 'dy': .1},
    'background': {
      'color': '#99DDFFCC',
      'paddingX': .3,
      'paddingY': .15,
      'radius': .2,
    },
  };
  const base = {
    'id': 't',
    'schemaVersion': 5,
    'requires': ['textEffects'],
    'version': 1,
    'name': 'T',
    'aspectRatio': 'square',
  };
  const shapes = {
    'classic': {
      ...base,
      'canvas': {'width': 600, 'height': 600, 'backgroundColor': '#FFFFFF'},
      'layers': [text],
    },
    'panels': {
      ...base,
      'canvas': {'width': 600, 'height': 600},
      'panels': [
        {
          'id': 'a',
          'backgroundColor': '#FFFFFF',
          'layers': [text],
        },
        {'id': 'b', 'backgroundColor': '#FFFFFF', 'layers': <Object>[]},
      ],
    },
  };
  for (final MapEntry(key: shape, value: json) in shapes.entries) {
    testWidgets('a version 5 template ($shape) opens and renders', (
      tester,
    ) async {
      final template = TemplateApi.parseTemplateRecord(
        jsonEncode({'template': json}),
      ).template;
      final migrated = migrateToV4(template, const SlotContent());
      final layer = migrated.document.layers.single as TextLayer;
      expect(layer.stroke, isNotNull);
      expect(layer.shadow, isNotNull);
      expect(layer.background, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: CanvasView(
            document: migrated.document,
            content: const SlotContent(texts: {'title': 'Ab cd'}),
            fontResolver: testFontResolver,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      // The outline is its own copy of the text, drawn as a stroke.
      final styles = tester
          .widgetList<Text>(find.text('Ab cd'))
          .map((t) => t.style?.foreground?.style);
      expect(styles, contains(PaintingStyle.stroke));
      expect(styles, contains(null));
    });
  }
}
