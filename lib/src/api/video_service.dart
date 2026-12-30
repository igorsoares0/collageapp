import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter/services.dart' show MethodChannel;

import '../model/scroll_timeline.dart' show ScrollCurve;
import '../model/video_clip.dart';

/// What the app needs to know about a video file before using it.
class VideoInfo {
  final int durationMs;

  /// Upright: the file's own rotation is already applied.
  final int width;
  final int height;
  final bool hasAudio;

  const VideoInfo({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
  });
}

/// One slide to encode as an MP4: the video, where it goes, and everything
/// static drawn on top.
class SlideExportJob {
  /// Identifies the job for [VideoService.cancelExport].
  final String id;
  final VideoClip clip;

  /// The whole slide as a PNG, transparent exactly where (and as much as) the
  /// video shows.
  final Uint8List overlayPng;

  /// Output size, in pixels.
  final int width;
  final int height;

  /// The box the video cover-fits, in template units…
  final Size box;

  /// …and the affine matrix (3×3, row-major) taking that box's coordinates to
  /// the slide's pixels.
  final Float64List matrix;

  /// What the slot's filter and adjustments do to the video's colours: a 4×5
  /// matrix (see ColorAdjust), or null for nothing.
  final Float64List? colorMatrix;

  const SlideExportJob({
    required this.id,
    required this.clip,
    required this.overlayPng,
    required this.width,
    required this.height,
    required this.box,
    required this.matrix,
    this.colorMatrix,
  });
}

/// One stretch of a [ScrollExportJob].
sealed class ScrollClip {
  const ScrollClip();
}

/// The camera over a picture as tall as the video and wider than it.
class PanClip extends ScrollClip {
  final Duration duration;

  /// The PNG's path. The caller deletes it once the export is over.
  final String path;
  final int imageWidth;

  /// Where the video's left edge is in the picture, in its pixels, at the start
  /// and at the end. The same for a camera at rest.
  final double fromX;
  final double toX;
  final ScrollCurve curve;

  const PanClip({
    required this.duration,
    required this.path,
    required this.imageWidth,
    required this.fromX,
    required this.toX,
    this.curve = ScrollCurve.linear,
  });
}

/// A slide's video playing its stretch, the camera at rest. As large as the
/// whole video; its own id goes unused.
class SlideClip extends ScrollClip {
  final SlideExportJob slide;

  const SlideClip(this.slide);
}

/// The carousel to encode as one MP4: [clips], one after the other.
class ScrollExportJob {
  /// Identifies the job for [VideoService.cancelExport].
  final String id;

  /// Output size, in pixels.
  final int width;
  final int height;
  final List<ScrollClip> clips;

  const ScrollExportJob({
    required this.id,
    required this.width,
    required this.height,
    required this.clips,
  });
}

/// The app's only seam to the platform's video code (see VideoProcessor.kt).
/// Tests substitute a fake, so no platform channel is involved there. Nothing
/// here throws: a null result means it didn't work.
class VideoService {
  static const _channel = MethodChannel('studio.collage.collageapp/video');
  static const _progressInterval = Duration(milliseconds: 250);

  /// Null when the file isn't a video this device can read.
  Future<VideoInfo?> probe(String path) async {
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>('probe', {
        'path': path,
      });
      if (reply == null) return null;
      return VideoInfo(
        durationMs: reply['durationMs']! as int,
        width: reply['width']! as int,
        height: reply['height']! as int,
        hasAudio: reply['hasAudio']! as bool,
      );
    } catch (_) {
      return null;
    }
  }

  /// The upright frame at [timeMs] as a JPEG at most [maxWidth] wide.
  ///
  /// [exact] decodes up to that very frame. Turning it off settles for the
  /// nearest keyframe, which is several times faster — fine for a filmstrip.
  Future<Uint8List?> poster(
    String path, {
    required int timeMs,
    required int maxWidth,
    bool exact = true,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('poster', {
        'path': path,
        'timeMs': timeMs,
        'maxWidth': maxWidth,
        'exact': exact,
      });
    } catch (_) {
      return null;
    }
  }

  /// Encodes [job] and returns the MP4's path (in the app's cache; the caller
  /// deletes it), or null when it failed or was cancelled. [onProgress] gets
  /// 0..1 a few times a second.
  Future<String?> exportSlide(
    SlideExportJob job, {
    void Function(double progress)? onProgress,
  }) => _export('exportSlide', job.id, _slide(job), onProgress);

  /// The same for a whole carousel.
  Future<String?> exportScroll(
    ScrollExportJob job, {
    void Function(double progress)? onProgress,
  }) => _export('exportScroll', job.id, {
    'width': job.width,
    'height': job.height,
    'segments': [
      for (final clip in job.clips)
        switch (clip) {
          PanClip() => {
            'kind': 'image',
            'durationMs': clip.duration.inMilliseconds,
            'png': clip.path,
            'imageWidth': clip.imageWidth,
            'fromX': clip.fromX,
            'toX': clip.toX,
            'curve': clip.curve.name,
          },
          SlideClip(:final slide) => {'kind': 'video', ..._slide(slide)},
        },
    ],
  }, onProgress);

  Map<String, Object?> _slide(SlideExportJob job) => {
    'path': job.clip.path,
    'trimStartMs': job.clip.trimStartMs,
    'trimEndMs': job.clip.trimEndMs,
    'removeAudio': job.clip.muted || !job.clip.hasAudio,
    'overlay': job.overlayPng,
    'width': job.width,
    'height': job.height,
    'boxWidth': job.box.width,
    'boxHeight': job.box.height,
    'matrix': job.matrix,
    'colorMatrix': job.colorMatrix,
  };

  Future<String?> _export(
    String method,
    String id,
    Map<String, Object?> arguments,
    void Function(double progress)? onProgress,
  ) async {
    final ticker = Timer.periodic(_progressInterval, (_) async {
      try {
        final percent = await _channel.invokeMethod<int>('progress', {
          'id': id,
        });
        if (percent != null) onProgress?.call(percent / 100);
      } catch (_) {
        // Progress is decoration; the export itself reports what matters.
      }
    });
    try {
      return await _channel.invokeMethod<String>(method, {
        'id': id,
        ...arguments,
      });
    } catch (_) {
      return null;
    } finally {
      ticker.cancel();
    }
  }

  /// Stops a running export and removes its partial file. The pending
  /// [exportSlide] or [exportScroll] then returns null.
  void cancelExport(String id) =>
      _channel.invokeMethod<void>('cancel', {'id': id}).ignore();
}
