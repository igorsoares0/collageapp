import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/template.dart';
import '../model/text_look.dart';
import '../theme.dart';
import 'layer_ui.dart';
import 'panel_parts.dart';
import 'text_style_bar.dart' show ColorRow;

enum _Tab { spacing, outline, shadow, background }

/// The line height an automatic text gets from the app's theme: only where the
/// Line slider starts from.
const double _kAutoLineHeight = 1.4;

/// Spacing, outline, shadow and background of one text, in place of its
/// contextual bar so the canvas stays in view above. Like the Adjust panel it
/// holds no value of its own: every change goes out through [onChanged], and
/// the editor paints it live until Done or Cancel.
class TextLookPanel extends StatefulWidget {
  final TextLook value;

  /// The template's own look for this text.
  final TextLook original;

  /// The text's colour: a new outline or background starts out against it.
  final Color textColor;

  /// Free users can't turn an effect on, unless the text came with it. They can
  /// change or turn off one that is there.
  final bool isPro;
  final ValueChanged<TextLook> onChanged;

  /// Back to [original]; null when there is nothing to undo.
  final VoidCallback? onReset;

  /// A free user tried to turn on a paid effect.
  final VoidCallback onLocked;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  const TextLookPanel({
    super.key,
    required this.value,
    required this.original,
    required this.textColor,
    required this.isPro,
    required this.onChanged,
    required this.onReset,
    required this.onLocked,
    required this.onCancel,
    required this.onDone,
  });

  @override
  State<TextLookPanel> createState() => _TextLookPanelState();
}

class _TextLookPanelState extends State<TextLookPanel> {
  _Tab _tab = _Tab.spacing;

  /// Each effect as last seen on this text, so that switching it off and on
  /// again gives it back — and is not a new effect to a free user.
  late TextStroke? _stroke = widget.value.stroke ?? widget.original.stroke;
  late TextShadowSpec? _shadow = widget.value.shadow ?? widget.original.shadow;
  late TextBackground? _background =
      widget.value.background ?? widget.original.background;

  @override
  void didUpdateWidget(TextLookPanel old) {
    super.didUpdateWidget(old);
    _stroke = widget.value.stroke ?? _stroke;
    _shadow = widget.value.shadow ?? _shadow;
    _background = widget.value.background ?? _background;
  }

  /// Black on a light text, white on a dark one.
  Color get _contrast => widget.textColor.computeLuminance() > .5
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.paper,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeader(
            title: 'Text style',
            onCancel: widget.onCancel,
            onDone: widget.onDone,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(left: 20, right: 12),
                    child: Row(
                      spacing: 16,
                      children: [
                        for (final (tab, label) in const [
                          (_Tab.spacing, 'Spacing'),
                          (_Tab.outline, 'Outline'),
                          (_Tab.shadow, 'Shadow'),
                          (_Tab.background, 'Background'),
                        ])
                          PanelTab(
                            key: ValueKey('style-tab-${tab.name}'),
                            label: label,
                            selected: _tab == tab,
                            onTap: () => setState(() => _tab = tab),
                          ),
                      ],
                    ),
                  ),
                ),
                TextLink(
                  'Reset',
                  size: 12.5,
                  color: context.colors.inkSoft,
                  onTap: widget.onReset,
                ),
              ],
            ),
          ),
          SizedBox(
            height: kPanelBodyHeight,
            child: ListView(
              // One scroll position per tab.
              key: ValueKey(_tab),
              padding: const EdgeInsets.only(bottom: 8),
              children: switch (_tab) {
                _Tab.spacing => _spacing(),
                _Tab.outline => _outline(),
                _Tab.shadow => _shadowControls(),
                _Tab.background => _backgroundControls(),
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _spacing() {
    final value = widget.value;
    void auto() => widget.onChanged(value.copyWith(lineHeight: () => null));
    return [
      _slider(
        'Letter',
        value.letterSpacing,
        min: -.1,
        max: .5,
        onChanged: (v) => widget.onChanged(value.copyWith(letterSpacing: v)),
      ),
      _slider(
        'Line',
        value.lineHeight ?? _kAutoLineHeight,
        min: .7,
        max: 3,
        valueLabel: value.lineHeight == null ? 'Auto' : null,
        onReset: auto,
        onChanged: (v) => widget.onChanged(value.copyWith(lineHeight: () => v)),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Align(
          alignment: Alignment.centerRight,
          child: TextLink(
            'Auto line height',
            size: 12.5,
            color: context.colors.inkSoft,
            onTap: value.lineHeight == null ? null : auto,
          ),
        ),
      ),
    ];
  }

  List<Widget> _outline() {
    final stroke = widget.value.stroke;
    void set(TextStroke? next) =>
        widget.onChanged(widget.value.copyWith(stroke: () => next));
    return [
      _switch(
        'Outline',
        on: stroke != null,
        known: _stroke != null,
        onChanged: (on) => set(
          on ? _stroke ?? TextStroke(color: _contrast, width: .06) : null,
        ),
      ),
      if (stroke != null) ...[
        _color(stroke.color, (c) => set(stroke.copyWith(color: c))),
        _slider(
          'Thickness',
          stroke.width,
          min: .01,
          max: .3,
          initial: .06,
          onChanged: (v) => set(stroke.copyWith(width: v)),
        ),
      ],
    ];
  }

  List<Widget> _shadowControls() {
    final shadow = widget.value.shadow;
    void set(TextShadowSpec? next) =>
        widget.onChanged(widget.value.copyWith(shadow: () => next));
    // Always down and to the right, at 45°.
    double leg(double distance) => distance / math.sqrt2;
    return [
      _switch(
        'Shadow',
        on: shadow != null,
        known: _shadow != null,
        onChanged: (on) => set(
          on
              ? _shadow ??
                    TextShadowSpec(
                      color: const Color(0x80000000),
                      blur: .1,
                      dx: leg(.06),
                      dy: leg(.06),
                    )
              : null,
        ),
      ),
      if (shadow != null) ...[
        _color(shadow.color, (c) => set(shadow.copyWith(color: c))),
        _slider(
          'Blur',
          shadow.blur,
          initial: .1,
          onChanged: (v) => set(shadow.copyWith(blur: v)),
        ),
        _slider(
          'Distance',
          math.sqrt(shadow.dx * shadow.dx + shadow.dy * shadow.dy),
          initial: .06,
          onChanged: (v) => set(shadow.copyWith(dx: leg(v), dy: leg(v))),
        ),
      ],
    ];
  }

  List<Widget> _backgroundControls() {
    final background = widget.value.background;
    void set(TextBackground? next) =>
        widget.onChanged(widget.value.copyWith(background: () => next));
    return [
      _switch(
        'Background',
        on: background != null,
        known: _background != null,
        onChanged: (on) => set(
          on
              ? _background ??
                    TextBackground(
                      color: _contrast,
                      paddingX: .3,
                      paddingY: .15,
                      radius: .2,
                    )
              : null,
        ),
      ),
      if (background != null) ...[
        _color(background.color, (c) => set(background.copyWith(color: c))),
        _slider(
          'Opacity',
          background.color.a,
          initial: 1,
          onChanged: (v) => set(
            background.copyWith(color: background.color.withValues(alpha: v)),
          ),
        ),
        _slider(
          'Padding X',
          background.paddingX,
          max: 2,
          initial: .3,
          onChanged: (v) => set(background.copyWith(paddingX: v)),
        ),
        _slider(
          'Padding Y',
          background.paddingY,
          max: 2,
          initial: .15,
          onChanged: (v) => set(background.copyWith(paddingY: v)),
        ),
        _slider(
          'Corners',
          background.radius,
          max: 2,
          initial: .2,
          onChanged: (v) => set(background.copyWith(radius: v)),
        ),
      ],
    ];
  }

  /// [known]: the text has, or had, this effect, so it isn't a new one.
  Widget _switch(
    String label, {
    required bool on,
    required bool known,
    required ValueChanged<bool> onChanged,
  }) {
    final locked = !widget.isPro && !known;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SizedBox(
        height: AppSpace.minTarget,
        child: MergeSemantics(
          child: Row(
            children: [
              Text(label, style: AppType.sans(13.5)),
              const SizedBox(width: 10),
              ProMark(visible: locked),
              const Spacer(),
              Switch(
                key: ValueKey('style-switch-${label.toLowerCase()}'),
                value: on,
                activeThumbColor: colors.onInk,
                activeTrackColor: colors.ink,
                inactiveThumbColor: colors.ink,
                inactiveTrackColor: colors.paper,
                trackOutlineColor: WidgetStatePropertyAll(colors.ink),
                trackOutlineWidth: const WidgetStatePropertyAll(1),
                onChanged: (next) =>
                    next && locked ? widget.onLocked() : onChanged(next),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The app's colour choices are opaque; the effect keeps its own opacity.
  Widget _color(Color color, ValueChanged<Color> onColor) => ColorRow(
    currentColor: color.withValues(alpha: 1),
    onColor: (c) => onColor(c.withValues(alpha: color.a)),
  );

  Widget _slider(
    String label,
    double value, {
    double min = 0,
    double max = 1,
    double initial = 0,
    String? valueLabel,
    VoidCallback? onReset,
    required ValueChanged<double> onChanged,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: PanelSlider(
      sliderKey: ValueKey('style-${label.toLowerCase().replaceAll(' ', '-')}'),
      label: label,
      value: value,
      min: min,
      max: max,
      initial: initial,
      valueLabel: valueLabel,
      onReset: onReset,
      onChanged: onChanged,
    ),
  );
}
