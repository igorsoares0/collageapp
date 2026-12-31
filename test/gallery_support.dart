import 'dart:convert';
import 'dart:io';

import 'package:collageapp/src/api/entitlements.dart';
import 'package:collageapp/src/api/template_api.dart';
import 'package:collageapp/src/api/template_store.dart';
import 'package:collageapp/src/screens/gallery_screen.dart';
import 'package:collageapp/src/screens/template_preview_screen.dart';
import 'package:collageapp/src/widgets/template_folio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A small collection server and the pumping helpers shared by the Discover
/// and "See all" tests.

typedef Tpl = ({
  String id,
  String name,
  String aspect,
  String? category,
  int slides,
  bool premium,
});

Tpl tpl(
  String id, {
  String? name,
  String aspect = '4:5',
  String? category = 'Editorial',
  int slides = 1,
  bool premium = false,
}) => (
  id: id,
  name: name ?? id,
  aspect: aspect,
  category: category,
  slides: slides,
  premium: premium,
);

TemplateSummary summaryOf(Tpl t) => TemplateSummary(
  id: t.id,
  name: t.name,
  schemaVersion: 2,
  aspectRatio: t.aspect,
  category: t.category,
  premium: t.premium,
  thumbnailDataUrl: null,
);

String indexBodyOf(List<Tpl> templates) => jsonEncode([
  for (final t in templates)
    {
      'id': t.id,
      'name': t.name,
      'schemaVersion': 2,
      'aspectRatio': t.aspect,
      'category': t.category,
      'premium': t.premium,
      'thumbnailDataUrl': null,
    },
]);

String templateBodyOf(Tpl t) {
  final (w, h) = switch (t.aspect) {
    '9:16' => (1080, 1920),
    '1:1' => (1080, 1080),
    '16:9' => (1920, 1080),
    _ => (1080, 1350),
  };
  const fills = ['#2B2620', '#C9B8A6', '#3E4A52', '#7B2D26', '#A8B0A0'];
  return jsonEncode({
    'template': {
      'id': t.id,
      'schemaVersion': 2,
      'version': 1,
      'name': t.name,
      'aspectRatio': t.aspect,
      'canvas': {'width': w, 'height': h},
      'panels': [
        for (var i = 0; i < t.slides; i++)
          {
            'id': 'p$i',
            'backgroundColor': fills[(t.id.hashCode + i) % fills.length],
            'layers': <Object>[],
          },
      ],
    },
  });
}

/// Serves [templates]; flip [offline] to make every request fail.
class CollectionServer {
  List<Tpl> templates;
  bool offline = false;

  /// When set, the index waits for it.
  Future<void>? indexGate;

  CollectionServer(this.templates);

  TemplateStore store(Directory cache) => TemplateStore(
    api: TemplateApi(client: MockClient(_serve)),
    cacheDirOverride: cache,
  );

  Future<http.Response> _serve(http.Request req) async {
    if (offline) throw const SocketException('offline');
    final path = req.url.path;
    if (path == '/api/templates') {
      await indexGate;
      return http.Response.bytes(utf8.encode(indexBodyOf(templates)), 200);
    }
    if (path == '/api/assets') return http.Response('[]', 200);
    final id = path.split('/').last;
    return http.Response.bytes(
      utf8.encode(templateBodyOf(templates.firstWhere((t) => t.id == id))),
      200,
    );
  }
}

/// The store writes its cache with dart:io, whose completions only fire in
/// the real event loop: call this inside `tester.runAsync`.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  required String reason,
}) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: reason);
}

/// Lets entrances and route transitions finish, and waits for every cover on
/// screen to have its template: the slide count in its caption tells.
Future<void> settle(WidgetTester tester) async {
  Future<void> step() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
  }

  for (var i = 0; i < 15; i++) {
    await step();
  }
  bool loaded() {
    final folios = find.byType(TemplateFolio);
    final counted = find.descendant(
      of: folios,
      matching: find.textContaining(' SLIDE'),
    );
    return counted.evaluate().length == folios.evaluate().length;
  }

  for (var i = 0; i < 500 && !loaded(); i++) {
    await step();
  }
  expect(loaded(), isTrue, reason: 'some covers never loaded their template');
}

void useScreen(WidgetTester tester, Size size, {double dpr = 1}) {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
}

/// Pumps the home. [ready] is a template to wait for.
Future<EntitlementsService> pumpHome(
  WidgetTester tester,
  TemplateStore store, {
  String? ready,
}) async {
  final entitlements = EntitlementsService();
  await tester.pumpWidget(
    MaterialApp(
      home: GalleryScreen(
        entitlements: entitlements,
        store: store,
        fontResolver: (family, base) => base,
      ),
    ),
  );
  if (ready != null) {
    await pumpUntil(
      tester,
      () => tester.any(cardOf(ready)),
      reason: '$ready never showed up on the home',
    );
    await settle(tester);
  }
  return entitlements;
}

Finder cardOf(String id) => find.byKey(ValueKey('template-card-$id'));
Finder coverOf(String id) => find.byKey(ValueKey('template-cover-$id'));
Finder inCard(String id, Finder matching) =>
    find.descendant(of: cardOf(id), matching: matching);

/// A cache folder that is gone after the test. Windows can hold a file a
/// moment longer, hence the retries.
Directory useCacheDir() {
  final dir = Directory.systemTemp.createTempSync('gallery_test');
  addTearDown(() async {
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
  return dir;
}

/// Pulls the page down far enough to refresh: the indicator arms at a quarter
/// of the viewport, whatever its height.
Future<void> pullToRefresh(WidgetTester tester) async {
  final page = find.byType(CustomScrollView);
  await tester.fling(page, Offset(0, tester.getSize(page).height * .45), 1500);
}

/// Waits for the preview of [id] to have its template, and so the hero that
/// pairs with the cover.
Future<void> pumpUntilPreviewed(WidgetTester tester, String id) => pumpUntil(
  tester,
  () => tester.any(
    find.descendant(
      of: find.byType(TemplatePreviewScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Hero && w.tag == 'template-$id',
      ),
    ),
  ),
  reason: 'the preview of $id never rendered its hero',
);
