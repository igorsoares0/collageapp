import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../model/color_adjust.dart';
import '../rendering/adjusted.dart';

/// Plays a stretch of a video file in a loop, over its [still] until (or
/// unless) the video can play. Silent unless [audible].
///
/// Pauses by itself while covered by another screen.
class ClipPlayer extends StatefulWidget {
  final String path;
  final int startMs;

  /// Null plays to the end of the file.
  final int? endMs;
  final bool audible;
  final ImageProvider? still;
  final BoxFit fit;

  /// The slot's filter and adjustments, on the video and its [still].
  final ColorAdjust? adjust;

  /// Holds the picture at this instant instead of playing (a trim handle being
  /// dragged). Back to null resumes from [startMs].
  final int? scrubMs;

  /// Stopped where it is, by the user.
  final bool paused;

  /// Stopped while true, without a rebuild: a finger is moving things around.
  final ValueListenable<bool>? hold;

  const ClipPlayer({
    super.key,
    required this.path,
    this.startMs = 0,
    this.endMs,
    this.audible = false,
    this.still,
    this.fit = BoxFit.cover,
    this.adjust,
    this.scrubMs,
    this.paused = false,
    this.hold,
  });

  @override
  State<ClipPlayer> createState() => _ClipPlayerState();
}

class _ClipPlayerState extends State<ClipPlayer> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _onScreen = true;

  // Seeks are coalesced: a drag asks for one per pointer event, far faster
  // than a decoder delivers them, so only the latest wish survives the wait.
  int? _seekTarget;
  bool _seeking = false;

  bool get _playing =>
      _onScreen &&
      widget.scrubMs == null &&
      !widget.paused &&
      !(widget.hold?.value ?? false);

  @override
  void initState() {
    super.initState();
    widget.hold?.addListener(_applyPlayback);
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A route under an opaque one has its tickers muted.
    final onScreen = TickerMode.valuesOf(context).enabled;
    if (onScreen != _onScreen) {
      _onScreen = onScreen;
      _applyPlayback();
    }
  }

  @override
  void didUpdateWidget(ClipPlayer old) {
    super.didUpdateWidget(old);
    if (old.hold != widget.hold) {
      old.hold?.removeListener(_applyPlayback);
      widget.hold?.addListener(_applyPlayback);
    }
    if (old.path != widget.path) {
      _close();
      _open();
      return;
    }
    if (old.audible != widget.audible) _applyVolume();
    final scrub = widget.scrubMs;
    if (scrub != null) {
      if (scrub != old.scrubMs) _seek(scrub);
    } else if (old.scrubMs != null || old.startMs != widget.startMs) {
      _seek(widget.startMs);
    }
    if ((scrub == null) != (old.scrubMs == null) ||
        old.paused != widget.paused) {
      _applyPlayback();
    }
  }

  @override
  void dispose() {
    widget.hold?.removeListener(_applyPlayback);
    _close();
    super.dispose();
  }

  Future<void> _open() async {
    final controller = VideoPlayerController.file(
      File(widget.path),
      // A silent preview must not stop the user's music.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _controller = controller;
    try {
      await controller.initialize();
    } catch (_) {
      return; // Unplayable here: the still stays.
    }
    if (!mounted || _controller != controller) return;
    _applyVolume();
    _seek(widget.scrubMs ?? widget.startMs);
    _applyPlayback();
    controller.addListener(_loop);
    setState(() => _ready = true);
  }

  void _close() {
    _controller?.removeListener(_loop);
    _controller?.dispose().ignore();
    _controller = null;
    _ready = false;
  }

  void _loop() {
    final controller = _controller;
    if (controller == null || !_playing || _seeking) return;
    final end = widget.endMs;
    final value = controller.value;
    if (value.isCompleted ||
        (end != null && value.position.inMilliseconds >= end)) {
      _seek(widget.startMs);
      _applyPlayback();
    }
  }

  Future<void> _seek(int ms) async {
    _seekTarget = ms;
    if (_seeking) return;
    _seeking = true;
    try {
      while (_seekTarget != null) {
        final target = _seekTarget!;
        _seekTarget = null;
        await _controller?.seekTo(Duration(milliseconds: target));
      }
    } catch (_) {
      // The player went away mid-seek.
    } finally {
      _seeking = false;
    }
  }

  void _applyVolume() =>
      _controller?.setVolume(widget.audible ? 1 : 0).ignore();

  void _applyPlayback() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    (_playing ? controller.play() : controller.pause()).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final still = widget.still;
    final controller = _controller;
    return Adjusted(
      adjust: widget.adjust,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (still != null)
            Image(image: still, fit: widget.fit, gaplessPlayback: true),
          if (_ready && controller != null)
            FittedBox(
              fit: widget.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox.fromSize(
                size: controller.value.size,
                child: VideoPlayer(controller),
              ),
            ),
        ],
      ),
    );
  }
}
