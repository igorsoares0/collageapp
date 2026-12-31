import 'package:collageapp/src/widgets/masonry_grid.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MasonryLayout layout(List<double> heights) => MasonryGridDelegate(
    heights: heights,
    columnWidth: 170,
    columnGap: 10,
    rowGap: 26,
  ).layout();

  test('each tile lands on the shortest column, left on a tie', () {
    final tiles = layout([100, 300, 100, 50, 80]).tiles;
    expect(
      [for (final t in tiles) (t.crossAxisOffset, t.scrollOffset)],
      [(0, 0), (180, 0), (0, 126), (0, 252), (180, 326)],
    );
    // Column 0 ends at 302 after the fourth tile and column 1 at 300.
    expect(tiles.last.trailingScrollOffset, 406);
  });

  test('the extent is the tallest column', () {
    expect(layout([100, 300]).computeMaxScrollOffset(2), 300);
    expect(layout([]).computeMaxScrollOffset(0), 0);
  });

  test('the index range covers every tile that touches the window', () {
    final heights = [for (var i = 0; i < 60; i++) 90.0 + (i * 37 % 11) * 25];
    final l = layout(heights);
    for (var from = 0.0; from < l.extent; from += 41) {
      final to = from + 700;
      final min = l.getMinChildIndexForScrollOffset(from);
      final max = l.getMaxChildIndexForScrollOffset(to);
      for (final (i, t) in l.tiles.indexed) {
        if (t.trailingScrollOffset > from && t.scrollOffset < to) {
          expect(i, inInclusiveRange(min, max), reason: 'window at $from');
        }
      }
      // Lazy: about a screenful, not the whole collection.
      expect(max - min, lessThan(20));
    }
  });
}
