import 'package:flutter/services.dart';

/// How a background removal ended.
enum CutoutOutcome {
  ok,

  /// The photo has nothing the model recognizes as a subject.
  noSubject,

  /// The segmentation model isn't on the device yet. Its download has been
  /// requested, so a later attempt can work.
  modelUnavailable,

  failed,
}

class CutoutResult {
  final CutoutOutcome outcome;

  /// The subject on a transparent background, same size as the photo. Only set
  /// when [outcome] is [CutoutOutcome.ok].
  final Uint8List? png;

  const CutoutResult(this.outcome, [this.png]);
}

/// The app's only seam to the segmentation SDK (ML Kit, on device — see
/// BackgroundRemover.kt). Tests substitute a fake, so no platform channel is
/// involved there.
class BackgroundRemover {
  static const _channel = MethodChannel(
    'studio.collage.collageapp/background_remover',
  );

  bool _used = false;

  /// Takes the original photo's bytes (JPEG/PNG) and returns the subject cut
  /// out as a PNG. Never throws: anything unexpected is
  /// [CutoutOutcome.failed].
  Future<CutoutResult> removeBackground(Uint8List imageBytes) async {
    _used = true;
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>(
        'removeBackground',
        {'bytes': imageBytes},
      );
      final outcome = CutoutOutcome.values.asNameMap()[reply?['outcome']];
      final png = reply?['png'] as Uint8List?;
      if (outcome == null || (outcome == CutoutOutcome.ok && png == null)) {
        return const CutoutResult(CutoutOutcome.failed);
      }
      return CutoutResult(outcome, png);
    } catch (_) {
      return const CutoutResult(CutoutOutcome.failed);
    }
  }

  /// Frees the native model. It reloads by itself if used again.
  void dispose() {
    if (!_used) return;
    _used = false;
    _channel.invokeMethod<void>('release').ignore();
  }
}
