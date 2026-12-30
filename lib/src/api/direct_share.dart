import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:path_provider/path_provider.dart';

/// An app the carousel can be sent straight to.
enum ShareTarget {
  // 10 until August 2024. Instagram's own help pages still give both numbers.
  instagram('Instagram', maxItems: 20),

  // TikTok's Share Kit for Android: up to 35 images, or 35 videos. It takes one
  // kind per share and says nothing of the two together.
  tiktok('TikTok', maxItems: 35, mixes: false);

  final String label;

  /// The most slides one post takes.
  final int maxItems;

  /// Whether one post can hold photos and videos.
  final bool mixes;

  const ShareTarget(this.label, {required this.maxItems, this.mixes = true});

  /// Why this app wouldn't take a carousel of [mimes], ready to show. Null
  /// when it would.
  String? refusal(List<String> mimes) {
    if (mimes.length > maxItems) return '$label takes up to $maxItems slides.';
    if (!mixes && shareTypeOf(mimes) == '*/*') {
      return "$label can't take photos and videos together. "
          'Try Share instead.';
    }
    return null;
  }
}

/// The one type that covers all of [mimes], as a share intent wants it.
String shareTypeOf(List<String> mimes) {
  if (mimes.every((m) => m.startsWith('image/'))) return 'image/*';
  if (mimes.every((m) => m.startsWith('video/'))) return 'video/*';
  return '*/*';
}

typedef ShareItem = ({String path, String mime});

enum ShareOutcome { ok, notInstalled, failed }

/// The app's only seam to the platform's direct sharing (see DirectShare.kt).
/// Tests substitute a fake. The channel calls never throw: where it doesn't
/// exist (iOS, for now), nothing is installed.
class DirectShare {
  static const _channel = MethodChannel('studio.collage.collageapp/share');

  Future<Set<ShareTarget>> installed() async {
    try {
      final reply = await _channel.invokeMapMethod<String, bool>('installed');
      return {
        for (final target in ShareTarget.values)
          if (reply?[target.name] ?? false) target,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Opens [target] with [items], in that order. Done once it is open: what the
  /// user does there never comes back.
  Future<ShareOutcome> shareTo(
    ShareTarget target,
    List<ShareItem> items,
  ) async {
    try {
      final reply = await _channel.invokeMethod<String>('shareTo', {
        'target': target.name,
        'type': shareTypeOf([for (final item in items) item.mime]),
        'items': [
          for (final item in items) {'path': item.path, 'mime': item.mime},
        ],
      });
      return ShareOutcome.values.asNameMap()[reply] ?? ShareOutcome.failed;
    } catch (_) {
      return ShareOutcome.failed;
    }
  }

  /// A new folder for one export's pictures, among the MP4s: the only place
  /// other apps may read from (file_paths.xml). New each time, so an app that
  /// caches by address never shows an earlier version of the same slide.
  Future<Directory> createFolder() async {
    final cache = await getTemporaryDirectory();
    final exports = Directory('${cache.path}/video_exports');
    await exports.create(recursive: true);
    return exports.createTemp('share_');
  }
}
