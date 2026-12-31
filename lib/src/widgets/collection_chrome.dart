import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../theme.dart';
import 'layer_ui.dart';

/// Collection states shared by Discover and "See all": offline, out of reach,
/// empty, loading, and the entrance.

/// Shown while the index comes from the on-disk copy.
class OfflineNote extends StatelessWidget {
  const OfflineNote({super.key});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(Symbols.cloud_off, size: 15, color: context.colors.rouge),
      const SizedBox(width: 8),
      Flexible(
        child: Eyebrow(
          'Offline — saved copies',
          size: 11,
          color: context.colors.rouge,
        ),
      ),
    ],
  );
}

class CollectionEmpty extends StatelessWidget {
  final String message;

  const CollectionEmpty(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
    child: Text(
      message,
      style: AppType.bodyS.copyWith(color: context.colors.inkSoft),
    ),
  );
}

/// The index could not be loaded and there is no saved copy.
class OutOfReach extends StatelessWidget {
  final VoidCallback onRetry;
  final VoidCallback onProjects;

  const OutOfReach({
    super.key,
    required this.onRetry,
    required this.onProjects,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SerifHeadline(
            roman: 'The collection',
            italic: 'is out of reach.',
            breakLine: true,
            style: AppType.headline,
          ),
          const SizedBox(height: 18),
          Text(
            "Couldn't load templates. Check your connection and try again "
            '— your projects are still here.',
            style: AppType.body.copyWith(color: context.colors.inkSoft),
          ),
          const SizedBox(height: 28),
          SecondaryButton(
            label: 'Try again',
            icon: Symbols.refresh,
            onPressed: onRetry,
          ),
          const SizedBox(height: 8),
          Center(child: TextLink('Open Projects', onTap: onProjects)),
        ],
      ),
    );
  }
}

/// One-shot entrance for collection rows: fade in while sliding up, staggered
/// by [order] (capped so deep rows don't wait). Runs once per element — a
/// rebuild (e.g. the unlock flip) never replays it.
class AppearFromBelow extends StatefulWidget {
  final int order;
  final Widget child;

  const AppearFromBelow({super.key, required this.order, required this.child});

  @override
  State<AppearFromBelow> createState() => _AppearFromBelowState();
}

class _AppearFromBelowState extends State<AppearFromBelow>
    with SingleTickerProviderStateMixin {
  // The stagger is an Interval inside one controller run — no timers, so
  // widget tests never end with one pending.
  static const int _kStepMs = 40;
  static const int _kFadeMs = 240;

  late final int _delayMs = _kStepMs * widget.order.clamp(0, 8);
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _delayMs + _kFadeMs),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
    } else {
      _in.forward();
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(
      parent: _in,
      curve: Interval(
        _delayMs / (_delayMs + _kFadeMs),
        1,
        curve: Curves.easeOutCubic,
      ),
    );
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}

/// Hands [builder] the breathing tone of a loading ghost: paperDeep ↔ table at
/// 900ms, still under reduced motion.
class Breathing extends StatefulWidget {
  final Widget Function(BuildContext context, Color tone) builder;

  const Breathing({super.key, required this.builder});

  @override
  State<Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<Breathing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _pulse,
    builder: (context, _) => widget.builder(
      context,
      Color.lerp(
        context.colors.paperDeep,
        context.colors.table,
        Curves.easeInOut.transform(_pulse.value),
      )!,
    ),
  );
}
