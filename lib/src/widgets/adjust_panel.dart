import 'package:flutter/material.dart';

import '../model/color_adjust.dart';
import '../model/color_presets.dart';
import '../rendering/adjusted.dart';
import '../theme.dart';
import 'layer_ui.dart';

/// Filters and colour adjustments for one photo or video slot, in place of its
/// contextual bar so the canvas stays in view above. Holds no value of its own:
/// every change goes out through [onChanged], and the editor paints it live
/// until Done or Cancel.
class AdjustPanel extends StatefulWidget {
  /// What the slot shows now (a video's still): the filters preview on it.
  final ImageProvider image;
  final ColorAdjust value;

  /// Drives the PRO marks. The gate itself is [onPreset]'s business.
  final bool isPro;
  final ValueChanged<ColorAdjust> onChanged;

  /// A filter other than the current one was tapped; null = none.
  final ValueChanged<ColorPreset?> onPreset;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  const AdjustPanel({
    super.key,
    required this.image,
    required this.value,
    required this.isPro,
    required this.onChanged,
    required this.onPreset,
    required this.onCancel,
    required this.onDone,
  });

  @override
  State<AdjustPanel> createState() => _AdjustPanelState();
}

class _AdjustPanelState extends State<AdjustPanel> {
  bool _filters = true;
  final _selected = GlobalKey();

  @override
  void initState() {
    super.initState();
    // The filter in use may sit past the edge of the strip.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tile = _selected.currentContext;
      if (tile != null) Scrollable.ensureVisible(tile, alignment: .5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    return Material(
      color: context.colors.paper,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Eyebrow('Adjust'),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextLink(
                      'Cancel',
                      color: context.colors.inkSoft,
                      onTap: widget.onCancel,
                    ),
                    TextLink('Done', onTap: widget.onDone),
                  ],
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Hairline(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                _Tab(
                  key: const ValueKey('adjust-tab-filters'),
                  label: 'Filters',
                  selected: _filters,
                  onTap: () => setState(() => _filters = true),
                ),
                const SizedBox(width: 20),
                _Tab(
                  key: const ValueKey('adjust-tab-adjust'),
                  label: 'Adjust',
                  selected: !_filters,
                  onTap: () => setState(() => _filters = false),
                ),
                const Spacer(),
                TextLink(
                  'Reset',
                  size: 12.5,
                  color: context.colors.inkSoft,
                  onTap: value == const ColorAdjust()
                      ? null
                      : () => widget.onChanged(const ColorAdjust()),
                ),
              ],
            ),
          ),
          // What the editor's bar strip leaves under the header and the tabs.
          SizedBox(
            height: 134,
            child: _filters ? _filterStrip(value) : _sliders(value),
          ),
        ],
      ),
    );
  }

  Widget _filterStrip(ColorAdjust value) {
    // One small decode shared by every tile.
    final image = ResizeImage(widget.image, width: 160);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 90,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final preset in <ColorPreset?>[null, ...kColorPresets])
                  _FilterTile(
                    key: preset?.id == value.preset ? _selected : null,
                    preset: preset,
                    image: image,
                    selected: preset?.id == value.preset,
                    locked: (preset?.premium ?? false) && !widget.isPro,
                    onTap: () {
                      if (preset?.id != value.preset) widget.onPreset(preset);
                    },
                  ),
              ],
            ),
          ),
        ),
        if (value.preset != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _AdjustSlider(
              label: 'Intensity',
              value: value.intensity,
              initial: 1,
              onChanged: (v) => widget.onChanged(value.copyWith(intensity: v)),
            ),
          ),
      ],
    );
  }

  Widget _sliders(ColorAdjust value) {
    final onChanged = widget.onChanged;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      children: [
        _AdjustSlider(
          label: 'Brightness',
          value: value.brightness,
          centred: true,
          onChanged: (v) => onChanged(value.copyWith(brightness: v)),
        ),
        _AdjustSlider(
          label: 'Contrast',
          value: value.contrast,
          centred: true,
          onChanged: (v) => onChanged(value.copyWith(contrast: v)),
        ),
        _AdjustSlider(
          label: 'Saturation',
          value: value.saturation,
          centred: true,
          onChanged: (v) => onChanged(value.copyWith(saturation: v)),
        ),
        _AdjustSlider(
          label: 'Warmth',
          value: value.warmth,
          centred: true,
          onChanged: (v) => onChanged(value.copyWith(warmth: v)),
        ),
        _AdjustSlider(
          label: 'Fade',
          value: value.fade,
          onChanged: (v) => onChanged(value.copyWith(fade: v)),
        ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _Tab({
    super.key,
    required this.label,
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
                color: selected ? context.colors.ink : context.colors.inkSoft,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The slot's own picture through one filter, with its name underneath.
class _FilterTile extends StatelessWidget {
  final ColorPreset? preset;
  final ImageProvider image;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  const _FilterTile({
    super.key,
    required this.preset,
    required this.image,
    required this.selected,
    required this.locked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final id = preset?.id;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        key: ValueKey('filter-${id ?? 'none'}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: SizedBox(
            width: 60,
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 66,
                  color: context.colors.paperDeep,
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(
                      width: selected ? 2 : 1,
                      color: selected
                          ? context.colors.ink
                          : context.colors.rule,
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Adjusted(
                        adjust: id == null ? null : ColorAdjust(preset: id),
                        child: Image(
                          image: image,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                      ),
                      if (locked)
                        const Positioned(right: 2, top: 2, child: ProBadge()),
                    ],
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  preset?.label ?? 'None',
                  maxLines: 1,
                  style: AppType.sans(
                    12,
                    weight: FontWeight.w500,
                    height: 1.2,
                    color: selected
                        ? context.colors.ink
                        : context.colors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A named slider over 0..1, or -1..1 when [centred], showing its value in
/// hundredths. Double tap puts it back to [initial].
class _AdjustSlider extends StatelessWidget {
  final String label;
  final double value;
  final double initial;
  final bool centred;
  final ValueChanged<double> onChanged;

  const _AdjustSlider({
    required this.label,
    required this.value,
    this.initial = 0,
    this.centred = false,
    required this.onChanged,
  });

  static String _shown(double value) => '${(value * 100).round()}';

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () => onChanged(initial),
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
                  if (centred)
                    Container(
                      width: 1,
                      height: 9,
                      color: context.colors.inkSoft,
                    ),
                  Slider(
                    key: ValueKey('adjust-${label.toLowerCase()}'),
                    value: value.clamp(centred ? -1 : 0, 1),
                    min: centred ? -1 : 0,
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
                  _shown(value),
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
