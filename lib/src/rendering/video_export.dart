import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' show GlobalKey;

import '../api/video_service.dart';
import '../model/template.dart';
import '../model/video_clip.dart';
import 'export.dart';

/// Turning a slide that holds a video into an MP4: Flutter draws everything
/// static, the platform only slides the video in underneath. This is Flutter's
/// half — the OVERLAY (the slide's static part, see-through where the video
/// shows) and the PLACEMENT (where the video goes).
///
/// The overlay comes from photographing the slide twice, with the video's slot
/// painted white and then black ([VideoMatte]). Everything else is identical,
/// so how far a pixel moves between the two IS how much the video shows there,
/// whatever sits on top, cuts it, rotates it or fades it. Punching a hole with
/// a blend mode instead would stop at the slot's own compositing layers.

/// Puts a canvas in matte mode: slots holding a video paint flat [color]
/// instead of their still, over an opaque document.
class VideoMatte {
  final Color color;

  /// Slot id → key given to that slot's flat box, so [videoPlacement] can ask
  /// the render tree where it is.
  final Map<String, GlobalKey> boxes;

  /// What the user keeps seeing meanwhile: the finished raster, laid over the
  /// canvas (outside the export boundary) so the flat colours never flash.
  final ui.Image? cover;

  const VideoMatte({required this.color, this.boxes = const {}, this.cover});
}

/// Where a video goes in its slide: the [box] it cover-fits (template units)
/// and the affine [matrix] (3×3, row-major) from that box to slide pixels.
typedef VideoPlacement = ({Size box, Float64List matrix});

/// Reads the placement of the laid-out [slot] box from the render tree, so it
/// carries every nested offset, scale, stretch and rotation by construction.
/// [boundary] is the export boundary, rastered at [ratio] pixels per unit.
VideoPlacement videoPlacement(
  RenderBox slot,
  RenderObject boundary,
  Document document,
  int slide,
  double ratio,
) {
  final m = slot.getTransformTo(boundary).storage;
  final origin = document.slideRect(slide).topLeft;
  return (
    box: slot.size,
    // Column-major 4×4 → row-major 3×3.
    matrix: Float64List.fromList([
      m[0] * ratio,
      m[4] * ratio,
      (m[12] - origin.dx) * ratio,
      m[1] * ratio,
      m[5] * ratio,
      (m[13] - origin.dy) * ratio,
      0,
      0,
      1,
    ]),
  );
}

/// The overlay, from the same slide shot over [white] and [black] (RGBA, as
/// `toByteData` returns it). The result is RGBA with PREMULTIPLIED alpha —
/// dart:ui's own convention, and exactly what the black shot already holds:
/// the overlay's colour, plus nothing where the video would be.
Uint8List matteOverlay(Uint8List white, Uint8List black) {
  assert(white.length == black.length);
  final out = Uint8List(black.length);
  for (var i = 0; i < black.length; i += 4) {
    final r = black[i], g = black[i + 1], b = black[i + 2];
    final shows =
        ((white[i] - r) + (white[i + 1] - g) + (white[i + 2] - b)) / 3;
    final alpha = 255 - shows.round().clamp(0, 255);
    out[i] = math.min(r, alpha);
    out[i + 1] = math.min(g, alpha);
    out[i + 2] = math.min(b, alpha);
    out[i + 3] = alpha;
  }
  return out;
}

/// One slide that exports as a video, captured while the canvas was on screen.
/// The heavy half (overlay math, PNG) waits for [overlay], so the editor doesn't.
class VideoSlide {
  final int slide;
  final VideoClip clip;
  final VideoPlacement placement;

  /// See [SlideExportJob.colorMatrix].
  final Float64List? colorMatrix;
  final int width;
  final int height;
  final Uint8List _white;
  final Uint8List _black;

  const VideoSlide({
    required this.slide,
    required this.clip,
    required this.placement,
    this.colorMatrix,
    required this.width,
    required this.height,
    required Uint8List white,
    required Uint8List black,
  }) : _white = white,
       _black = black;

  /// The slide's static part, see-through where the video shows. The caller
  /// disposes it.
  Future<ui.Image> overlay() async {
    // Locals: the isolate must not drag `this` along.
    final white = _white, black = _black;
    final overlay = await Isolate.run(() => matteOverlay(white, black));
    final decoded = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      overlay,
      width,
      height,
      ui.PixelFormat.rgba8888,
      decoded.complete,
    );
    return decoded.future;
  }

  Future<SlideExportJob> toJob(String id) async {
    final image = await overlay();
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return SlideExportJob(
        id: id,
        clip: clip,
        overlayPng: png!.buffer.asUint8List(),
        width: width,
        height: height,
        box: placement.box,
        matrix: placement.matrix,
        colorMatrix: colorMatrix,
      );
    } finally {
      image.dispose();
    }
  }
}

/// The raw pixels of slide [i] in [raster].
Future<({Uint8List rgba, int width, int height})> slicePixels(
  DocumentRaster raster,
  Document document,
  int i,
) async {
  final slice = await cropSlide(raster, document, i);
  try {
    final data = await slice.toByteData();
    return (
      rgba: data!.buffer.asUint8List(),
      width: slice.width,
      height: slice.height,
    );
  } finally {
    slice.dispose();
  }
}
