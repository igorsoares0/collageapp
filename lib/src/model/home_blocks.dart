/// How the collection is organised on Discover: one block per category, and
/// which templates make it into each block. Pure functions, no widgets.
library;

import '../api/template_api.dart';
import '../widgets/template_meta.dart' show aspectRatioOf;

/// Templates per home block; the rest of a category lives behind "See all".
const kHomeBlockItems = 2;

/// Where templates without a category are filed.
const kUncategorized = 'More';

/// Past this aspect a cover is horizontal: at half width it would be a sliver.
const _kWideAspect = 1.2;

/// A category on the home. [count] is the whole category, the featured
/// template included, so it matches what "See all" opens; [templates] leaves
/// the featured one out.
typedef HomeBlock = ({
  String category,
  int count,
  List<TemplateSummary> templates,
});

bool isWideTemplate(TemplateSummary t) =>
    aspectRatioOf(t.aspectRatio) > _kWideAspect;

String categoryOf(TemplateSummary t) {
  final c = t.category?.trim() ?? '';
  return c.isEmpty ? kUncategorized : c;
}

Map<String, int> categoryCounts(List<TemplateSummary> templates) {
  final counts = <String, int>{};
  for (final t in templates) {
    counts.update(categoryOf(t), (n) => n + 1, ifAbsent: () => 1);
  }
  return counts;
}

/// The home's blocks for [templates] (in API order, the first one featured
/// above the blocks): the biggest category first, ties alphabetical, "More"
/// always last. A category with nothing but the featured template has no block.
List<HomeBlock> homeBlocks(List<TemplateSummary> templates) {
  final counts = categoryCounts(templates);
  final groups = <String, List<TemplateSummary>>{};
  for (final t in templates.skip(1)) {
    (groups[categoryOf(t)] ??= []).add(t);
  }
  final names = groups.keys.toList()
    ..sort((a, b) {
      if (a == kUncategorized) return 1;
      if (b == kUncategorized) return -1;
      final bySize = counts[b]!.compareTo(counts[a]!);
      return bySize != 0 ? bySize : a.compareTo(b);
    });
  return [
    for (final name in names)
      (category: name, count: counts[name]!, templates: groups[name]!),
  ];
}

/// The one row a block shows. A horizontal first template takes it alone;
/// otherwise the first pairs with the next non-horizontal one, skipping any
/// horizontals between them.
List<TemplateSummary> homeBlockRow(List<TemplateSummary> templates) {
  if (templates.isEmpty) return const [];
  final first = templates.first;
  if (isWideTemplate(first)) return [first];
  return [
    first,
    ...templates
        .skip(1)
        .where((t) => !isWideTemplate(t))
        .take(kHomeBlockItems - 1),
  ];
}
