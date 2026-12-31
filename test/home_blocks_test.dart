import 'package:collageapp/src/api/template_api.dart';
import 'package:collageapp/src/model/home_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gallery_support.dart';

void main() {
  List<TemplateSummary> list(List<Tpl> t) => t.map(summaryOf).toList();
  List<String> ids(Iterable<TemplateSummary> t) => [for (final s in t) s.id];

  group('homeBlockRow', () {
    List<String> row(List<(String, String)> items) => ids(
      homeBlockRow(
        list([for (final (id, aspect) in items) tpl(id, aspect: aspect)]),
      ),
    );

    test('two non-horizontals pair up, in order', () {
      expect(row([('a', '4:5'), ('b', '9:16'), ('c', '1:1')]), ['a', 'b']);
    });

    test('a horizontal in front takes the row alone', () {
      expect(row([('w', '16:9'), ('a', '4:5'), ('b', '4:5')]), ['w']);
    });

    test('a horizontal in the middle is skipped', () {
      expect(row([('a', '4:5'), ('w', '16:9'), ('b', '1:1')]), ['a', 'b']);
    });

    test('a single non-horizontal stands alone', () {
      expect(row([('a', '4:5')]), ['a']);
      expect(row([('a', '4:5'), ('w', '16:9')]), ['a']);
    });

    test('only horizontals: the first one, alone', () {
      expect(row([('w1', '16:9'), ('w2', 'landscape')]), ['w1']);
    });

    test('nothing in, nothing out', () => expect(row([]), isEmpty));
  });

  group('homeBlocks', () {
    Map<String, List<String>> blocks(List<Tpl> t) => {
      for (final b in homeBlocks(list(t))) b.category: ids(b.templates),
    };

    test('groups by category in API order, without the featured one', () {
      expect(
        blocks([
          tpl('f', category: 'A'),
          tpl('b1', category: 'B'),
          tpl('a1', category: 'A'),
          tpl('b2', category: 'B'),
          tpl('a2', category: 'A'),
        ]),
        {
          'A': ['a1', 'a2'],
          'B': ['b1', 'b2'],
        },
      );
    });

    test('biggest category first, ties alphabetical, "More" last', () {
      final result = homeBlocks(
        list([
          tpl('n1', category: null),
          tpl('n2', category: null),
          tpl('n3', category: ' '),
          tpl('z1', category: 'Zine'),
          tpl('m1', category: 'Minimal'),
          tpl('b1', category: 'Big'),
          tpl('b2', category: 'Big'),
        ]),
      );
      expect(
        [for (final b in result) b.category],
        ['Big', 'Minimal', 'Zine', 'More'],
      );
      // The whole category, featured included: what "See all" will show.
      expect(result.last.count, 3);
      expect(ids(result.last.templates), ['n2', 'n3']);
    });

    test('a category left empty by the featured template has no block', () {
      expect(blocks([tpl('f', category: 'A'), tpl('b', category: 'B')]), {
        'B': ['b'],
      });
      expect(blocks([]), isEmpty);
    });
  });
}
