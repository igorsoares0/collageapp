import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/home_blocks.dart';
import '../theme.dart';
import 'layer_ui.dart';
import 'template_folio.dart';
import 'template_meta.dart';

/// Width of a non-horizontal template that has no partner in its block.
const _kSoloWidth = 250.0;

/// One category on the home: a ruled header with "See all", and one row of
/// covers (see [homeBlockRow]) that doesn't scroll sideways.
class CategoryBlock extends StatelessWidget {
  final HomeBlock block;
  final FolioContext ctx;
  final VoidCallback onSeeAll;

  const CategoryBlock({
    super.key,
    required this.block,
    required this.ctx,
    required this.onSeeAll,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.margin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Hairline(),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        block.category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.category,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      templatesLabel(block.count),
                      style: AppType.caption.copyWith(
                        color: context.colors.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _SeeAll(category: block.category, onTap: onSeeAll),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) =>
                _row(context, constraints.maxWidth),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, double content) {
    final row = homeBlockRow(block.templates);
    if (row.length == 1) {
      final width = snapToPixels(
        context,
        isWideTemplate(row.single) ? content : math.min(_kSoloWidth, content),
      );
      return Padding(
        padding: EdgeInsets.only(
          left: snapToPixels(context, (content - width) / 2),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TemplateFolio(summary: row.single, ctx: ctx, width: width),
        ),
      );
    }
    const gutter = AppSpace.gutter;
    final width = snapToPixels(
      context,
      (content - gutter * (row.length - 1)) / row.length,
    );
    double coverHeight(int i) => width / aspectRatioOf(row[i].aspectRatio);
    final tallest = [
      for (var i = 0; i < row.length; i++) coverHeight(i),
    ].reduce(math.max);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < row.length; i++) ...[
          if (i > 0) const SizedBox(width: gutter),
          // The covers share a bottom edge so the captions line up. Aligning
          // the row's children to the end wouldn't do: names wrap differently.
          Padding(
            padding: EdgeInsets.only(top: tallest - coverHeight(i)),
            child: TemplateFolio(summary: row[i], ctx: ctx, width: width),
          ),
        ],
      ],
    );
  }
}

class _SeeAll extends StatelessWidget {
  final String category;
  final VoidCallback onTap;

  const _SeeAll({required this.category, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'See all $category',
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: AppSpace.minTarget,
          minWidth: AppSpace.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            'See all →',
            style: AppType.sans(13, weight: FontWeight.w500),
          ),
        ),
      ),
    ),
  );
}
