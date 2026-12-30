import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:collageapp/src/api/entitlements.dart';
import 'package:collageapp/src/api/video_service.dart';
import 'package:collageapp/src/model/template.dart';
import 'package:collageapp/src/model/video_clip.dart';
import 'package:flutter/widgets.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show Package;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Shared by the video tests: no platform channel, no real video file.

TextStyle testFontResolver(String family, TextStyle base) => base;

// 1×1 PNG. A fresh list per call: MemoryImage compares by the identity of its
// bytes, so each call is a distinct picture.
Uint8List png() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQ'
  'DwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

VideoClip clipOf(
  String path, {
  int durationMs = 20000,
  int trimStartMs = 0,
  int? trimEndMs,
  bool hasAudio = true,
  bool muted = false,
}) => VideoClip(
  path: path,
  durationMs: durationMs,
  width: 1080,
  height: 1920,
  hasAudio: hasAudio,
  trimStartMs: trimStartMs,
  trimEndMs: trimEndMs ?? durationMs,
  muted: muted,
);

class FakeVideoService extends VideoService {
  VideoInfo? info = const VideoInfo(
    durationMs: 20000,
    width: 1080,
    height: 1920,
    hasAudio: true,
  );

  final probed = <String>[];

  /// Exact frames asked for (stills), and what each came back as.
  final posters = <({String path, int timeMs, Uint8List bytes})>[];
  bool posterFails = false;

  final jobs = <SlideExportJob>[];
  final cancelled = <String>[];

  /// Answers each export; by default it succeeds right away.
  Future<String?> Function(
    SlideExportJob job,
    void Function(double)? onProgress,
  )
  onExport = (job, _) async => '/nowhere/${job.id}.mp4';

  @override
  Future<VideoInfo?> probe(String path) async {
    probed.add(path);
    return info;
  }

  @override
  Future<Uint8List?> poster(
    String path, {
    required int timeMs,
    required int maxWidth,
    bool exact = true,
  }) async {
    if (posterFails) return null;
    final bytes = png();
    if (exact) posters.add((path: path, timeMs: timeMs, bytes: bytes));
    return bytes;
  }

  @override
  Future<String?> exportSlide(
    SlideExportJob job, {
    void Function(double progress)? onProgress,
  }) {
    jobs.add(job);
    return onExport(job, onProgress);
  }

  @override
  void cancelExport(String id) => cancelled.add(id);
}

class FakeEntitlements extends EntitlementsService {
  @override
  Future<void> init() async {}

  @override
  Future<List<Package>> packages() async => const [];
}

/// Plays anything, instantly, and remembers what it was told. Installed with
/// `VideoPlayerPlatform.instance = …`.
class FakeVideoPlayer extends VideoPlayerPlatform {
  final players = <int, FakePlayback>{};

  Iterable<FakePlayback> get live => players.values.where((p) => !p.disposed);

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = players.length;
    players[id] = FakePlayback(options.dataSource.uri!);
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 20),
      size: const Size(1080, 1920),
    ),
  );

  @override
  Future<void> dispose(int playerId) async =>
      players[playerId]!.disposed = true;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async => players[playerId]!.playing = true;

  @override
  Future<void> pause(int playerId) async => players[playerId]!.playing = false;

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      players[playerId]!.volume = volume;

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    players[playerId]!
      ..position = position
      ..seeks.add(position.inMilliseconds);
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async =>
      players[playerId]!.position;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

class FakePlayback {
  final String uri;
  bool playing = false;
  bool disposed = false;
  double volume = 1;
  Duration position = Duration.zero;
  final seeks = <int>[];

  FakePlayback(this.uri);
}

/// [slides] slides of 400×500, each with a centred photo slot (`slot_1`, …) of
/// 200×200 at (100, 150).
Document videoDocument({int slides = 1, List<Layer> extra = const []}) =>
    Document(
      id: 'd',
      schemaVersion: 4,
      version: 1,
      name: 'Doc',
      aspectRatio: '4:5',
      slideWidth: 400,
      slideHeight: 500,
      slideCount: slides,
      gutter: 0,
      slideBackgrounds: List.filled(slides, const Color(0xFF0000FF)),
      layers: [
        for (var i = 0; i < slides; i++)
          ImageLayer(
            id: 'img_${i + 1}',
            hidden: false,
            slotId: 'slot_${i + 1}',
            x: i * 400 + 100,
            y: 150,
            width: 200,
            height: 200,
            rotation: 0,
            opacity: 1,
            borderRadius: 0,
          ),
        ...extra,
      ],
    );
