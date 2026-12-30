import 'package:flutter/material.dart';

import '../model/color_adjust.dart';
import '../model/color_presets.dart';
import '../rendering/adjusted.dart';
import '../theme.dart';
import 'layer_ui.dart';
import 'panel_parts.dart';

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
          PanelHeader(
            title: 'Adjust',
            onCancel: widget.onCancel,
            onDone: widget.onDone,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                PanelTab(
                  key: const ValueKey('adjust-tab-filters'),
                  label: 'Filters',
                  selected: _filters,
                  onTap: () => setState(() => _filters = true),
                ),
                const SizedBox(width: 20),
                PanelTab(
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
          SizedBox(
            height: kPanelBodyHeight,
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
            child: _slider(
              label: 'Intensity',
              value: value.intensity,
              initial: 1,
              onChanged: (v) => widget.onChanged(value.copyWith(intensity: v)),
            ),
          ),
      ],
    );
  }

  Widget _slider({
    required String label,
    required double value,
    double initial = 0,
    double min = 0,
    required ValueChanged<double> onChanged,
  }) => PanelSlider(
    sliderKey: ValueKey('adjust-${label.toLowerCase()}'),
    label: label,
    value: value,
    initial: initial,
    min: min,
    onChanged: onChanged,
  );

  Widget _sliders(ColorAdjust value) {
    final onChanged = widget.onChanged;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      children: [
        _slider(
          label: 'Brightness',
          value: value.brightness,
          min: -1,
          onChanged: (v) => onChanged(value.copyWith(brightness: v)),
        ),
        _slider(
          label: 'Contrast',
          value: value.contrast,
          min: -1,
          onChanged: (v) => onChanged(value.copyWith(contrast: v)),
        ),
        _slider(
          label: 'Saturation',
          value: value.saturation,
          min: -1,
          onChanged: (v) => onChanged(value.copyWith(saturation: v)),
        ),
        _slider(
          label: 'Warmth',
          value: value.warmth,
          min: -1,
          onChanged: (v) => onChanged(value.copyWith(warmth: v)),
        ),
        _slider(
          label: 'Fade',
          value: value.fade,
          onChanged: (v) => onChanged(value.copyWith(fade: v)),
        ),
      ],
    );
  }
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
