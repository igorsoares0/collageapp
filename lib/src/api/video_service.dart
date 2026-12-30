import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter/services.dart' show MethodChannel;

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
  }) async {
    final ticker = Timer.periodic(_progressInterval, (_) async {
      try {
        final percent = await _channel.invokeMethod<int>('progress', {
          'id': job.id,
        });
        if (percent != null) onProgress?.call(percent / 100);
      } catch (_) {
        // Progress is decoration; the export itself reports what matters.
      }
    });
    try {
      return await _channel.invokeMethod<String>('exportSlide', {
        'id': job.id,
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
      });
    } catch (_) {
      return null;
    } finally {
      ticker.cancel();
    }
  }

  /// Stops a running export and removes its partial file. The pending
  /// [exportSlide] then returns null.
  void cancelExport(String id) =>
      _channel.invokeMethod<void>('cancel', {'id': id}).ignore();
}
