import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../api/video_service.dart';
import '../model/color_adjust.dart';
import '../model/video_clip.dart';
import '../rendering/adjusted.dart';
import '../theme.dart';
import '../widgets/clip_player.dart';
import '../widgets/layer_ui.dart';

/// The stretch chosen on the [TrimScreen], in milliseconds of the file.
typedef TrimRange = ({int startMs, int endMs});

/// Picks which stretch of a video its slot uses: the video looping what is
/// selected, over a filmstrip with a start and an end handle. Pops with a
/// [TrimRange] on Done, with null on Cancel.
class TrimScreen extends StatefulWidget {
  final VideoClip clip;
  final VideoService videoService;

  /// The clip's current still, shown until the video plays.
  final ImageProvider? poster;

  /// The slot's filter and adjustments, so the video looks as it will.
  final ColorAdjust? adjust;

  const TrimScreen({
    super.key,
    required this.clip,
    required this.videoService,
    this.poster,
    this.adjust,
  });

  @override
  State<TrimScreen> createState() => _TrimScreenState();
}

class _TrimScreenState extends State<TrimScreen> {
  late int _start = widget.clip.trimStartMs;
  late int _end = widget.clip.trimEndMs;

  /// The instant held on screen while a handle moves.
  int? _scrub;

  void _change(int start, int end, int scrub) => setState(() {
    _start = start;
    _end = end;
    _scrub = scrub;
  });

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const Eyebrow('Trim'),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextLink(
                          'Cancel',
                          color: context.colors.inkSoft,
                          onTap: () => Navigator.of(context).pop(),
                        ),
                        TextLink(
                          'Done',
                          onTap: () => Navigator.of(
                            context,
                          ).pop<TrimRange>((startMs: _start, endMs: _end)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: clip.width / clip.height,
                    child: ColoredBox(
                      color: context.colors.paperDeep,
                      child: ClipPlayer(
                        path: clip.path,
                        startMs: _start,
                        endMs: _end,
                        audible: !clip.muted,
                        still: widget.poster,
                        scrubMs: _scrub,
                        adjust: widget.adjust,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${formatClock(_start, tenths: true)} – '
                  '${formatClock(_end, tenths: true)}',
                  key: const ValueKey('trim-range'),
                  style: AppType.sans(15),
                ),
                const SizedBox(width: 12),
                Text(
                  '${((_end - _start) / 1000).toStringAsFixed(1)} s',
                  key: const ValueKey('trim-length'),
                  style: AppType.sans(15, color: context.colors.inkSoft),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Filmstrip(
              clip: clip,
              videoService: widget.videoService,
              adjust: widget.adjust,
              start: _start,
              end: _end,
              onChanged: _change,
              onReleased: () => setState(() => _scrub = null),
            ),
            const SizedBox(height: 14),
            Text(
              clip.durationMs > kMaxClipDuration.inMilliseconds
                  ? 'Drag the ends to trim, or the middle to move.\n'
                        'Up to ${kMaxClipDuration.inSeconds} seconds.'
                  : 'Drag the ends to trim, or the middle to move.',
              textAlign: TextAlign.center,
              style: AppType.sans(13, color: context.colors.inkSoft),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

/// The video laid out in time, with the selected stretch framed. A short video
/// fills the width; past [_kScreenfulMs] it scrolls, so the handles keep a
/// usable resolution on a long recording.
class _Filmstrip extends StatefulWidget {
  final VideoClip clip;
  final VideoService videoService;
  final ColorAdjust? adjust;
  final int start;
  final int end;

  /// New bounds, and the instant worth showing while they move.
  final void Function(int start, int end, int scrub) onChanged;
  final VoidCallback onReleased;

  const _Filmstrip({
    required this.clip,
    required this.videoService,
    required this.adjust,
    required this.start,
    required this.end,
    required this.onChanged,
    required this.onReleased,
  });

  @override
  State<_Filmstrip> createState() => _FilmstripState();
}

enum _Grip { start, end, window }

class _FilmstripState extends State<_Filmstrip> {
  static const double _height = 60;

  /// Visible width of a handle; it sits outside the stretch it bounds.
  static const double _handle = 16;

  /// How much further than it looks a handle can be grabbed, on both sides.
  static const double _reach = 14;
  static const int _kScreenfulMs = 90000;
  static const int _kFrameWidth = 160;

  late final int _duration = widget.clip.durationMs;
  late final int _minLength = math.min(
    kMinClipDuration.inMilliseconds,
    _duration,
  );
  late final double _tile =
      _height * (widget.clip.width / widget.clip.height).clamp(.5, 1.8);

  double _pxPerMs = 0;
  double _viewport = 0;
  ScrollController? _scroll;

  /// Frames by tile; null once one failed (it isn't asked for again).
  final Map<int, Uint8List?> _frames = {};
  bool _loading = false;

  /// The dragged edge before clamping, so it re-engages where the finger is.
  double _raw = 0;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  int get _tileCount => math.max(1, (_duration * _pxPerMs / _tile).ceil());

  /// Loads the frames on screen, one at a time: the platform decodes them in
  /// sequence anyway, and a frame scrolled past must not hold up the rest (or
  /// the still that Done asks for).
  Future<void> _loadFrames() async {
    if (_loading) return;
    _loading = true;
    while (mounted) {
      final offset = _scroll!.hasClients ? _scroll!.offset : 0.0;
      final first = math.max(0, ((offset - _handle) / _tile).floor());
      final last = math.min(
        _tileCount - 1,
        ((offset - _handle + _viewport) / _tile).floor(),
      );
      int? next;
      for (var i = first; i <= last && next == null; i++) {
        if (!_frames.containsKey(i)) next = i;
      }
      if (next == null) break;
      final frame = await widget.videoService.poster(
        widget.clip.path,
        timeMs: math.min(
          _duration - 1,
          ((next + .5) * _tile / _pxPerMs).round(),
        ),
        maxWidth: _kFrameWidth,
        exact: false,
      );
      if (mounted) setState(() => _frames[next!] = frame);
    }
    _loading = false;
  }

  void _grab(_Grip grip) =>
      _raw = (grip == _Grip.end ? widget.end : widget.start).toDouble();

  void _drag(_Grip grip, double dx) {
    final maxLength = kMaxClipDuration.inMilliseconds;
    _raw += dx / _pxPerMs;
    final at = _raw.round();
    switch (grip) {
      case _Grip.start:
        final start = at.clamp(
          math.max<int>(0, widget.end - maxLength),
          widget.end - _minLength,
        );
        widget.onChanged(start, widget.end, start);
      case _Grip.end:
        final end = at.clamp(
          widget.start + _minLength,
          math.min<int>(_duration, widget.start + maxLength),
        );
        widget.onChanged(widget.start, end, end);
      case _Grip.window:
        final length = widget.end - widget.start;
        final start = at.clamp(0, _duration - length);
        widget.onChanged(start, start + length, start);
    }
  }

  Widget _gripped(_Grip grip, {Key? key, required Widget child}) =>
      GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        // The whole travel counts, not just what follows the touch slop.
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => _grab(grip),
        onHorizontalDragUpdate: (d) => _drag(grip, d.delta.dx),
        onHorizontalDragEnd: (_) => widget.onReleased(),
        onHorizontalDragCancel: widget.onReleased,
        child: child,
      );

  Widget _handleGrip(_Grip grip, Key key, String label, int ms) => _gripped(
    grip,
    key: key,
    child: Semantics(
      label: label,
      value: formatClock(ms, tenths: true),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _reach),
        child: Container(
          width: _handle,
          color: context.colors.ink,
          alignment: Alignment.center,
          child: Container(width: 2, height: 18, color: context.colors.paper),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            _viewport = constraints.maxWidth;
            _pxPerMs =
                (_viewport - 2 * _handle) / math.min(_duration, _kScreenfulMs);
            final width = _duration * _pxPerMs;
            final from = _handle + widget.start * _pxPerMs;
            final to = _handle + widget.end * _pxPerMs;
            final scroll = _scroll ??= ScrollController(
              // The current stretch, with some of what precedes it.
              initialScrollOffset: math.max(
                0,
                math.min(
                  widget.start * _pxPerMs - _viewport * .15,
                  width + 2 * _handle - _viewport,
                ),
              ),
            )..addListener(_loadFrames);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _loadFrames();
            });
            final veil = context.colors.paper.withValues(alpha: .72);
            return SingleChildScrollView(
              controller: scroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width + 2 * _handle,
                height: _height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: _handle,
                      width: width,
                      top: 0,
                      bottom: 0,
                      child: ClipRect(
                        child: ColoredBox(
                          color: context.colors.paperDeep,
                          child: Adjusted(
                            adjust: widget.adjust,
                            child: Stack(
                              children: [
                                for (final MapEntry(:key, :value)
                                    in _frames.entries)
                                  if (value != null)
                                    Positioned(
                                      left: key * _tile,
                                      width: _tile,
                                      top: 0,
                                      bottom: 0,
                                      child: Image.memory(
                                        value,
                                        fit: BoxFit.cover,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: _handle,
                      width: from - _handle,
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(child: ColoredBox(color: veil)),
                    ),
                    Positioned(
                      left: to,
                      width: math.max(0, _handle + width - to),
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(child: ColoredBox(color: veil)),
                    ),
                    Positioned(
                      left: from,
                      width: to - from,
                      top: 0,
                      bottom: 0,
                      child: _gripped(
                        _Grip.window,
                        key: const ValueKey('trim-window'),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.symmetric(
                              horizontal: BorderSide(
                                color: context.colors.ink,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: from - _handle - _reach,
                      top: 0,
                      bottom: 0,
                      child: _handleGrip(
                        _Grip.start,
                        const ValueKey('trim-start'),
                        'Start',
                        widget.start,
                      ),
                    ),
                    Positioned(
                      left: to - _reach,
                      top: 0,
                      bottom: 0,
                      child: _handleGrip(
                        _Grip.end,
                        const ValueKey('trim-end'),
                        'End',
                        widget.end,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
