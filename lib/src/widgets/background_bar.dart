import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../model/fill.dart';
import '../model/gradient_presets.dart';
import '../rendering/template_canvas.dart' show GradientPainter;
import '../theme.dart';
import 'color_picker.dart';
import 'editor_toolbar.dart' show ContextBarShell;
import 'layer_ui.dart';
import 'panel_parts.dart';
import 'text_style_bar.dart' show ColorRow;

/// Contextual bar for the toolbar's Colour action: what is behind the focused
/// slide, a solid colour or a gradient, and whether that gradient runs across
/// all of them. Every change goes straight to the canvas (and the export); the
/// bar keeps nothing but the open tab.
class BackgroundColorBar extends StatefulWidget {
  /// The slide's solid colour. With a gradient on, only a stand-in.
  final Color currentColor;

  /// What the slide shows instead of [currentColor]: its own gradient, or the
  /// one across all slides ([spanning]).
  final BackgroundGradient? gradient;
  final bool spanning;

  /// Gradients are paid: a free user's tap on the tab goes to [onLocked]. One
  /// that came with the template still shows, like a paid font.
  final bool isPro;
  final VoidCallback onLocked;
  final ValueChanged<Color> onColor;

  /// [coalesce] names the control of a live change, so one drag is one undo
  /// step; null = a step of its own.
  final void Function(BackgroundGradient gradient, {String? coalesce})
  onGradient;

  /// Runs a gradient across all slides, or gives each its own background back
  /// (null). Without it there is no such choice, as with a single slide.
  final ValueChanged<BackgroundGradient?>? onSpan;
  final VoidCallback onDone;
  final String slideLabel;

  const BackgroundColorBar({
    super.key,
    required this.currentColor,
    required this.gradient,
    required this.spanning,
    required this.isPro,
    required this.onLocked,
    required this.onColor,
    required this.onGradient,
    required this.onSpan,
    required this.onDone,
    required this.slideLabel,
  });

  @override
  State<BackgroundColorBar> createState() => _BackgroundColorBarState();
}

class _BackgroundColorBarState extends State<BackgroundColorBar> {
  late bool _gradientTab = widget.isPro && widget.gradient != null;

  /// What the gradient controls say: the gradient on show, or on a solid slide
  /// the last one seen here, ready to be used again.
  late BackgroundGradient _shown =
      widget.gradient ?? kGradientPresets.first.gradient;

  @override
  void didUpdateWidget(BackgroundColorBar old) {
    super.didUpdateWidget(old);
    _shown = widget.gradient ?? _shown;
  }

  void _pickStop(int index) => showColorPickerSheet(
    context: context,
    initialColor: _shown.stops[index].color,
    onChanged: (color) =>
        widget.onGradient(_shown.withColor(index, color), coalesce: 'c$index'),
  );

  @override
  Widget build(BuildContext context) {
    final onSpan = widget.onSpan;
    final where = _gradientTab && widget.spanning
        ? 'All slides'
        : widget.slideLabel;
    return ContextBarShell(
      title: 'Background · $where',
      onDone: widget.onDone,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                PanelTab(
                  key: const ValueKey('background-tab-solid'),
                  label: 'Solid',
                  selected: !_gradientTab,
                  onTap: () => setState(() => _gradientTab = false),
                ),
                const SizedBox(width: 20),
                PanelTab(
                  key: const ValueKey('background-tab-gradient'),
                  label: 'Gradient',
                  selected: _gradientTab,
                  onTap: widget.isPro
                      ? () => setState(() => _gradientTab = true)
                      : widget.onLocked,
                ),
                const SizedBox(width: 6),
                // On the line of the label, which has its underline below.
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ProMark(visible: !widget.isPro),
                ),
                if (_gradientTab && onSpan != null)
                  Expanded(child: _spanSwitch(onSpan)),
              ],
            ),
          ),
          if (_gradientTab)
            SizedBox(
              height: kPanelBodyHeight,
              // Fits as it is; scrolls when the system's text is bigger.
              child: ListView(
                padding: EdgeInsets.zero,
                children: [_presets(), _stops(), _angle()],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: ColorRow(
                currentColor: widget.currentColor,
                inUse: widget.gradient == null,
                onColor: widget.onColor,
              ),
            ),
        ],
      ),
    );
  }

  Widget _spanSwitch(ValueChanged<BackgroundGradient?> onSpan) =>
      MergeSemantics(
        child: SizedBox(
          height: AppSpace.minTarget,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              const SizedBox(width: 12),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Across all slides', style: AppType.sans(13)),
                ),
              ),
              const SizedBox(width: 4),
              PanelSwitch(
                switchKey: const ValueKey('background-span'),
                value: widget.spanning,
                onChanged: (on) => onSpan(on ? _shown : null),
              ),
            ],
          ),
        ),
      );

  Widget _presets() => SizedBox(
    height: 56,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (:name, :gradient) in kGradientPresets)
            _PresetTile(
              key: ValueKey('gradient-${name.toLowerCase()}'),
              name: name,
              gradient: gradient,
              selected: widget.gradient?.sameColors(gradient) ?? false,
              onTap: () => widget.onGradient(gradient),
            ),
        ],
      ),
    ),
  );

  Widget _stops() {
    final stops = _shown.stops;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        height: 38,
        child: Row(
          children: [
            for (final (i, stop) in stops.indexed)
              _Cell(
                key: ValueKey('gradient-stop-$i'),
                label: 'Colour ${i + 1}',
                onTap: () => _pickStop(i),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: stop.color,
                    border: Border.all(color: context.colors.ink),
                  ),
                ),
              ),
            if (stops.length < 3)
              _Cell(
                key: const ValueKey('gradient-add-stop'),
                label: 'Add colour',
                onTap: () {
                  final next = _shown.withMiddle();
                  widget.onGradient(next, coalesce: 'c1');
                  // A middle colour changes nothing by itself: go pick one.
                  _shown = next;
                  _pickStop(1);
                },
                child: const Icon(Symbols.add, size: 20, weight: 300),
              )
            else
              _Cell(
                key: const ValueKey('gradient-remove-stop'),
                label: 'Remove middle colour',
                onTap: () => widget.onGradient(_shown.withoutMiddle()),
                child: const Icon(Symbols.remove, size: 20, weight: 300),
              ),
            const Spacer(),
            for (final angle in const [0, 45, 90, 135])
              _Cell(
                key: ValueKey('gradient-angle-$angle'),
                label: 'Angle $angle°',
                onTap: () =>
                    widget.onGradient(_shown.withAngle(angle.toDouble())),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$angle°',
                      style: AppType.sans(
                        13,
                        weight: FontWeight.w500,
                        color: _shown.angle == angle
                            ? context.colors.ink
                            : context.colors.inkSoft,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _angle() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    // A PanelSlider speaks in hundredths: here those are degrees.
    child: PanelSlider(
      sliderKey: const ValueKey('gradient-angle'),
      label: 'Angle',
      value: _shown.angle / 100,
      max: 3.6,
      initial: 1.35,
      valueLabel: '${_shown.angle.round()}°',
      onChanged: (v) => widget.onGradient(
        _shown.withAngle((v * 100).roundToDouble()),
        coalesce: 'angle',
      ),
    ),
  );
}

/// A 40-wide tap target around a 28-square [child].
class _Cell extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Widget child;

  const _Cell({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 38,
        child: Center(child: SizedBox.square(dimension: 28, child: child)),
      ),
    ),
  );
}

/// A ready-made gradient over its name.
class _PresetTile extends StatelessWidget {
  final String name;
  final BackgroundGradient gradient;
  final bool selected;
  final VoidCallback onTap;

  const _PresetTile({
    super.key,
    required this.name,
    required this.gradient,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: SizedBox(
          width: 50,
          child: Column(
            children: [
              Container(
                height: 34,
                foregroundDecoration: BoxDecoration(
                  border: Border.all(
                    width: selected ? 2 : 1,
                    color: selected ? context.colors.ink : context.colors.rule,
                  ),
                ),
                child: CustomPaint(
                  size: Size.infinite,
                  painter: GradientPainter(gradient),
                ),
              ),
              const SizedBox(height: 3),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    name,
                    maxLines: 1,
                    style: AppType.sans(
                      11.5,
                      weight: FontWeight.w500,
                      height: 1.2,
                      color: selected
                          ? context.colors.ink
                          : context.colors.inkSoft,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
