import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

/// A masonry layout for [SliverGrid]: every tile goes to whichever column is
/// shortest at that point (the left one on a tie), so the order stays close
/// to the list's and there are no holes.
///
/// Tile heights are known up front, which is what lets the sliver build only
/// the tiles near the viewport and still report an exact scroll extent.
class MasonryGridDelegate extends SliverGridDelegate {
  final List<double> heights;
  final int columns;
  final double columnWidth;
  final double columnGap;
  final double rowGap;

  const MasonryGridDelegate({
    required this.heights,
    required this.columnWidth,
    required this.columnGap,
    required this.rowGap,
    this.columns = 2,
  });

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => layout();

  MasonryLayout layout() {
    final bottoms = List.filled(columns, 0.0);
    final tiles = <SliverGridGeometry>[];
    for (final height in heights) {
      var column = 0;
      for (var c = 1; c < columns; c++) {
        if (bottoms[c] < bottoms[column]) column = c;
      }
      final top = bottoms[column] == 0 ? 0.0 : bottoms[column] + rowGap;
      tiles.add(
        SliverGridGeometry(
          scrollOffset: top,
          crossAxisOffset: column * (columnWidth + columnGap),
          mainAxisExtent: height,
          crossAxisExtent: columnWidth,
        ),
      );
      bottoms[column] = top + height;
    }
    return MasonryLayout(tiles, bottoms.reduce(math.max));
  }

  @override
  bool shouldRelayout(MasonryGridDelegate old) =>
      columns != old.columns ||
      columnWidth != old.columnWidth ||
      columnGap != old.columnGap ||
      rowGap != old.rowGap ||
      !listEquals(heights, old.heights);
}

class MasonryLayout extends SliverGridLayout {
  final List<SliverGridGeometry> tiles;
  final double extent;

  const MasonryLayout(this.tiles, this.extent);

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    final i = tiles.indexWhere((t) => t.trailingScrollOffset > scrollOffset);
    return i < 0 ? math.max(0, tiles.length - 1) : i;
  }

  // Tops never decrease along the list (each tile lands on the shortest
  // column), so the last one starting above the offset is the last visible.
  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      math.max(0, tiles.lastIndexWhere((t) => t.scrollOffset < scrollOffset));

  // The sliver may ask one past the end before it finds there is no child.
  @override
  SliverGridGeometry getGeometryForChildIndex(int index) => index < tiles.length
      ? tiles[index]
      : SliverGridGeometry(
          scrollOffset: extent,
          crossAxisOffset: 0,
          mainAxisExtent: 0,
          crossAxisExtent: 0,
        );

  @override
  double computeMaxScrollOffset(int childCount) => extent;
}
