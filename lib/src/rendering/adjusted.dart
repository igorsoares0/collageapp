import 'package:flutter/widgets.dart';

import '../model/color_adjust.dart';

/// Shows [child] — a slot's photo or video, and nothing else — through the
/// slot's filter and adjustments.
class Adjusted extends StatelessWidget {
  final ColorAdjust? adjust;
  final Widget child;

  const Adjusted({super.key, required this.adjust, required this.child});

  @override
  Widget build(BuildContext context) {
    final adjust = this.adjust;
    if (adjust == null || adjust.isIdentity) return child;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(adjust.toMatrix()),
      child: child,
    );
  }
}
