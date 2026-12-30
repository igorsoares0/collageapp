import 'dart:math' as math;
import 'dart:ui';

import 'slide_aware.dart';
import 'slot_content.dart';
import 'template.dart';
import 'video_clip.dart';

/// Which slide each video of a document really sits in, for the two rules of
/// video export: one per slide, and never across a cut.
///
/// slide_aware.dart answers those questions from a layer's MODEL box, but a
/// drag, pinch or twist lives in [SlotContent] and leaves that box alone. A
/// video dragged to the next slide must count there, so these work on the box
/// as PAINTED and hand it to the same slide math.

/// How far (template units) a video may poke over a cut and still count as
/// inside: float residue of a full-bleed video, never something visible.
const double _cutTolerance = 0.5;

class PlacedVideo {
  final ImageLayer layer;
  final VideoClip clip;

  /// The slide holding the video's centre.
  final int slide;

  /// Whether it reaches into a neighbouring slide.
  final bool crossesCut;

  const PlacedVideo({
    required this.layer,
    required this.clip,
    required this.slide,
    required this.crossesCut,
  });
}

/// The axis-aligned bounds of [layer] as painted, in the document's continuous
/// coordinates. Mirrors the transform chain of `_LayerWidget._slot`: template
/// rotation around the top-left, then the user's rotation and scale around the
/// centre of the (stretched) box, then the user's offset.
Rect paintedBounds(ImageLayer layer, SlotContent content) {
  final id = layer.slotId;
  final w = layer.width * content.stretchXFor(id);
  final h = layer.height * content.stretchYFor(id);
  final centre = Offset(w / 2, h / 2);
  final scale = content.scaleFor(id);
  final origin = Offset(layer.x, layer.y) + content.offsetFor(id);

  Offset turn(Offset p, double degrees) {
    final a = degrees * math.pi / 180;
    return Offset(
      p.dx * math.cos(a) - p.dy * math.sin(a),
      p.dx * math.sin(a) + p.dy * math.cos(a),
    );
  }

  final corners = [
    for (final corner in [
      Offset.zero,
      Offset(w, 0),
      Offset(w, h),
      Offset(0, h),
    ])
      origin +
          centre +
          turn(turn(corner, layer.rotation) - centre, content.rotationFor(id)) *
              scale,
  ];
  final xs = [for (final c in corners) c.dx];
  final ys = [for (final c in corners) c.dy];
  return Rect.fromLTRB(
    xs.reduce(math.min),
    ys.reduce(math.min),
    xs.reduce(math.max),
    ys.reduce(math.max),
  );
}

/// Every visible video of [doc], bottom to top.
List<PlacedVideo> placedVideos(Document doc, SlotContent content) => [
  for (final layer in doc.layers)
    if (layer is ImageLayer && !content.layerHidden(layer.id, layer.hidden))
      if (content.videoFor(layer.slotId) case final clip?)
        _place(doc, layer, clip, paintedBounds(layer, content)),
];

/// The slide [layer] shows in, wherever the user dragged it.
int paintedSlide(Document doc, ImageLayer layer, SlotContent content) =>
    doc.slideIndexAtX(paintedBounds(layer, content).center.dx);

PlacedVideo _place(Document doc, ImageLayer layer, VideoClip clip, Rect box) {
  final inside = box.width > 2 * _cutTolerance
      ? Rect.fromLTRB(
          box.left + _cutTolerance,
          box.top,
          box.right - _cutTolerance,
          box.bottom,
        )
      : box;
  return PlacedVideo(
    layer: layer,
    clip: clip,
    slide: doc.slideIndexAtX(box.center.dx),
    crossesCut:
        doc.slideIndexAtX(inside.left) != doc.slideIndexAtX(inside.right),
  );
}
