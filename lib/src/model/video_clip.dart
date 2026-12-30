/// The longest stretch of a video one slide carries. A longer file comes in
/// trimmed to its first [kMaxClipDuration]; the trim screen picks another.
const Duration kMaxClipDuration = Duration(seconds: 60);

/// The shortest stretch the trim screen lets through.
const Duration kMinClipDuration = Duration(seconds: 1);

/// A video in a photo slot: the file, what the app needs to know about it, and
/// the user's choices (which stretch, with or without its sound).
///
/// The slot's still ("poster", the frame at [trimStartMs]) is not here — it
/// lives in SlotContent.images like any photo, so everything that paints a slot
/// shows the video's first frame without knowing about videos.
class VideoClip {
  final String path;

  /// Length of the whole file.
  final int durationMs;

  /// Upright: the file's own rotation is already applied.
  final int width;
  final int height;
  final bool hasAudio;

  final int trimStartMs;
  final int trimEndMs;
  final bool muted;

  const VideoClip({
    required this.path,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
    required this.trimStartMs,
    required this.trimEndMs,
    this.muted = false,
  });

  /// Length of the stretch that plays and exports.
  int get clipMs => trimEndMs - trimStartMs;

  VideoClip copyWith({int? trimStartMs, int? trimEndMs, bool? muted}) =>
      VideoClip(
        path: path,
        durationMs: durationMs,
        width: width,
        height: height,
        hasAudio: hasAudio,
        trimStartMs: trimStartMs ?? this.trimStartMs,
        trimEndMs: trimEndMs ?? this.trimEndMs,
        muted: muted ?? this.muted,
      );

  /// The file's name inside the project's images dir. Separators are both
  /// handled because the dev machine's paths are Windows ones.
  String get fileName => path.split(RegExp(r'[/\\]')).last;

  /// Only the file NAME is saved, like the project's photos: the app's
  /// directory can move between installs.
  Map<String, dynamic> toJson() => {
    'file': fileName,
    'durationMs': durationMs,
    'width': width,
    'height': height,
    'hasAudio': hasAudio,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'muted': muted,
  };

  /// [path] is where the caller resolved `json['file']` to.
  factory VideoClip.fromJson(Map<String, dynamic> json, String path) =>
      VideoClip(
        path: path,
        durationMs: (json['durationMs'] as num).toInt(),
        width: (json['width'] as num).toInt(),
        height: (json['height'] as num).toInt(),
        hasAudio: json['hasAudio'] as bool,
        trimStartMs: (json['trimStartMs'] as num).toInt(),
        trimEndMs: (json['trimEndMs'] as num).toInt(),
        muted: json['muted'] as bool? ?? false,
      );
}

/// "0:12", or "0:12.4" with [tenths] — for clip lengths and trim points.
String formatClock(int ms, {bool tenths = false}) {
  final total = tenths ? (ms / 100).round() : (ms / 1000).round() * 10;
  final minutes = total ~/ 600;
  final seconds = (total % 600) ~/ 10;
  final text = '$minutes:${seconds.toString().padLeft(2, '0')}';
  return tenths ? '$text.${total % 10}' : text;
}
