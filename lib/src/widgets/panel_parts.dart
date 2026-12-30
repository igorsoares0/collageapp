import 'package:flutter/material.dart';

import '../theme.dart';
import 'layer_ui.dart';

/// Pieces shared by the panels that take the place of a contextual bar (Adjust,
/// Text style): live on the canvas until Done or Cancel.

/// What the editor's bar strip leaves under a panel's header and tabs.
const double kPanelBodyHeight = 134;

/// Cancel · title · Done, over a hairline.
class PanelHeader extends StatelessWidget {
  final String title;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  const PanelHeader({
    super.key,
    required this.title,
    required this.onCancel,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Eyebrow(title),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextLink(
                  'Cancel',
                  color: context.colors.inkSoft,
                  onTap: onCancel,
                ),
                TextLink('Done', onTap: onDone),
              ],
            ),
          ],
        ),
        const Hairline(),
      ],
    ),
  );
}

class PanelTab extends StatelessWidget {
  final String label;
  final bool selected;

  /// Null greys it out.
  final VoidCallback? onTap;

  const PanelTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    enabled: onTap != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: AppSpace.minTarget,
        child: Center(
          child: Container(
            padding: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: selected ? context.colors.ink : Colors.transparent,
                ),
              ),
            ),
            child: Text(
              label,
              style: AppType.sans(
                14,
                weight: FontWeight.w500,
                color: selected
                    ? context.colors.ink
                    : onTap == null
                    ? context.colors.inkSoft.withValues(alpha: .45)
                    : context.colors.inkSoft,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A named slider showing its value in hundredths, or [valueLabel] when the
/// value isn't a number. Double tap puts it back to [initial] ([onReset]).
class PanelSlider extends StatelessWidget {
  final Key? sliderKey;
  final String label;
  final double value;
  final double min, max;
  final double initial;
  final String? valueLabel;
  final ValueChanged<double> onChanged;

  /// Instead of going back to [initial].
  final VoidCallback? onReset;

  const PanelSlider({
    super.key,
    this.sliderKey,
    required this.label,
    required this.value,
    this.min = 0,
    this.max = 1,
    this.initial = 0,
    this.valueLabel,
    required this.onChanged,
    this.onReset,
  });

  static String _shown(double value) => '${(value * 100).round()}';

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: onReset ?? () => onChanged(initial),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            SizedBox(
              width: 78,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(label, style: AppType.sans(13.5)),
              ),
            ),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Marks the zero of a slider that goes both ways alike.
                  if (min == -max)
                    Container(
                      width: 1,
                      height: 9,
                      color: context.colors.inkSoft,
                    ),
                  Slider(
                    key: sliderKey,
                    value: value.clamp(min, max),
                    min: min,
                    max: max,
                    // It only slides: a touch meant to scroll the list, or the
                    // first of two taps, must not make the value jump.
                    allowedInteraction: SliderInteraction.slideOnly,
                    semanticFormatterCallback: _shown,
                    // What is applied is what the number says.
                    onChanged: (v) => onChanged((v * 100).round() / 100),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 38,
              child: ExcludeSemantics(
                child: Text(
                  valueLabel ?? _shown(value),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  softWrap: false,
                  style: AppType.sans(13.5, color: context.colors.inkSoft),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A switch in the edition's ink.
class PanelSwitch extends StatelessWidget {
  final Key? switchKey;
  final bool value;
  final ValueChanged<bool> onChanged;

  const PanelSwitch({
    super.key,
    this.switchKey,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Switch(
      key: switchKey,
      value: value,
      activeThumbColor: colors.onInk,
      activeTrackColor: colors.ink,
      inactiveThumbColor: colors.ink,
      inactiveTrackColor: colors.paper,
      trackOutlineColor: WidgetStatePropertyAll(colors.ink),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
      onChanged: onChanged,
    );
  }
}
