import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../api/video_service.dart';
import '../model/scroll_timeline.dart';
import '../model/template.dart';
import '../model/video_clip.dart';
import 'video_export.dart';

/// Flutter's half of the scroll video. It draws no frame of it: it makes one
/// picture per PAIR of neighbouring slides, side by side, and says when the
/// camera goes from one end of it to the other. The end of a pair is the start
/// of the next, so nothing jumps. (One picture of the whole carousel would be
/// wider than many GPUs can hold.)
///
/// A slide with a video rests on the video itself, made as in a slide's own
/// export (video_export.dart).

/// The 9:16 output's size.
const int _tallWidth = 1080;
const int _tallHeight = 1920;

/// One frame, for asking for the last one of a stretch.
const int _frameMs = 33;

/// Where a slide goes in the video's frame.
class ScrollFrame {
  /// The video's size, in pixels.
  final int width;
  final int height;

  /// The slide's height in it: all of it, or less with bands above and below.
  /// Its width is always the frame's.
  final int slideHeight;

  const ScrollFrame({
    required this.width,
    required this.height,
    required this.slideHeight,
  });

  /// For slides of [slideWidth] × [slideHeight] pixels. One that is 9:16
  /// already (or taller) has no use for bands, and stays as it is.
  factory ScrollFrame.of(int slideWidth, int slideHeight, ScrollSize size) =>
      size == ScrollSize.slide || !takesBands(slideWidth / slideHeight)
      ? ScrollFrame(
          width: slideWidth,
          height: slideHeight,
          slideHeight: slideHeight,
        )
      : ScrollFrame(
          width: _tallWidth,
          height: _tallHeight,
          slideHeight: (slideHeight * _tallWidth / slideWidth).round(),
        );

  /// Whether a slide of this [aspect] leaves bands in a 9:16 video.
  static bool takesBands(double aspect) =>
      aspect > _tallWidth / _tallHeight + .001;

  /// Height of the band above the slide.
  int get top => (height - slideHeight) ~/ 2;
}

/// The band colour when the user picked none: the first slide's background, or
/// the first colour of its gradient. Opaque, over the black that a transparent
/// slide becomes in a video.
Color defaultBandColor(Document document) {
  final gradient = document.spanGradient ?? document.gradientFor(0);
  return Color.alphaBlend(
    gradient?.fallback ?? document.backgroundFor(0),
    const Color(0xFF000000),
  );
}

/// The instant of the last frame [clip] shows.
int lastFrameMs(VideoClip clip) =>
    math.max(clip.trimStartMs, clip.trimEndMs - _frameMs);

/// Prepares the scroll video of one exported carousel.
class ScrollVideoMaker {
  final Document document;

  /// Every slide as its PNG. One holding a video shows its first frame, which
  /// is just what the camera must find when it gets there.
  final List<Uint8List> slides;

  /// The strip after each slide but the last (see [encodeGutter]); null where
  /// the slides touch.
  final List<Uint8List?> gutters;

  /// Slide index → its video.
  final Map<int, VideoSlide> videos;
  final VideoService service;

  const ScrollVideoMaker({
    required this.document,
    required this.slides,
    required this.gutters,
    required this.videos,
    required this.service,
  });

  List<ScrollSegment> timeline(ScrollOptions options) => scrollTimeline(
    slideCount: slides.length,
    style: options.style,
    speed: options.speed,
    clipMs: {for (final e in videos.entries) e.key: e.value.clip.clipMs},
  );

  /// Everything the platform needs to encode the video, its pictures written
  /// into [folder]. [onProgress] gets 0..1. Null when [cancelled] said so
  /// midway.
  Future<ScrollExportJob?> prepare({
    required String id,
    required ScrollOptions options,
    required Directory folder,
    required bool Function() cancelled,
    void Function(double progress)? onProgress,
  }) async {
    final band = options.bandColor ?? defaultBandColor(document);
    final timeline = this.timeline(options);
    final pairs = <_Pair>[];
    final overlays = <int, Uint8List>{};
    late final ScrollFrame frame;

    // Slide by slide, holding no more than two decoded ones at a time.
    ui.Image? here;
    try {
      here = await _decode(slides.first);
      frame = ScrollFrame.of(here.width, here.height, options.size);
      for (var i = 0; i < slides.length; i++) {
        if (cancelled()) return null;
        ui.Image? overlay, last;
        final next = i + 1 < slides.length
            ? await _decode(slides[i + 1])
            : null;
        try {
          final video = videos[i];
          if (video != null) {
            overlay = await video.overlay();
            overlays[i] = await _overlayPng(overlay, frame, band);
            // Without it the camera leaves from the first frame: a small jump
            // is better than no video.
            if (next != null) last = await _lastFrame(video, frame);
          }
          if (next != null) {
            pairs.add(
              await _pair(
                File('${folder.path}/pair_$i.png'),
                frame,
                band,
                from: here!,
                gutter: gutters[i],
                to: next,
                leaving: last == null
                    ? null
                    : (video: video!, frame: last, overlay: overlay!),
              ),
            );
          }
        } catch (_) {
          next?.dispose();
          rethrow;
        } finally {
          overlay?.dispose();
          last?.dispose();
        }
        here!.dispose();
        here = next;
        onProgress?.call((i + 1) / slides.length);
      }
    } finally {
      here?.dispose();
    }
    if (cancelled()) return null;

    return ScrollExportJob(
      id: id,
      width: frame.width,
      height: frame.height,
      clips: [
        for (final segment in timeline)
          switch (segment) {
            Move(:final from, :final duration, :final curve) => PanClip(
              duration: duration,
              path: pairs[from].path,
              imageWidth: pairs[from].width,
              fromX: 0,
              toX: pairs[from].stride,
              curve: curve,
            ),
            Hold(:final slide) when videos.containsKey(slide) => SlideClip(
              _slideJob(videos[slide]!, frame, overlays[slide]!),
            ),
            Hold(:final slide, :final duration) => _rest(
              pairs,
              slide,
              duration,
            ),
          },
      ],
    );
  }

  /// The camera still, on the pair [slide] starts, or, for the last one, on the
  /// far end of the pair before.
  PanClip _rest(List<_Pair> pairs, int slide, Duration duration) {
    final starts = slide < pairs.length;
    final pair = pairs[starts ? slide : slide - 1];
    final x = starts ? 0.0 : pair.stride;
    return PanClip(
      duration: duration,
      path: pair.path,
      imageWidth: pair.width,
      fromX: x,
      toX: x,
    );
  }

  Future<_Pair> _pair(
    File file,
    ScrollFrame frame,
    Color band, {
    required ui.Image from,
    required Uint8List? gutter,
    required ui.Image to,
    required ({VideoSlide video, ui.Image frame, ui.Image overlay})? leaving,
  }) async {
    final strip = gutter == null ? null : await _decode(gutter);
    // Whole pixels, so that a slide at rest is as sharp as its PNG.
    final gap = strip == null
        ? 0
        : math.max(1, (strip.width * frame.width / from.width).round());
    final stride = (frame.width + gap).toDouble();
    final width = 2 * frame.width + gap;
    try {
      final png = await _paint(width, frame.height, (canvas) {
        // Shows as the bands, and through a gutter nothing is drawn on.
        canvas.drawColor(band, BlendMode.src);
        final first = _slideRect(frame, 0);
        final second = _slideRect(frame, stride);
        // What a transparent slide is in a video.
        final black = Paint()..color = const Color(0xFF000000);
        canvas.drawRect(first, black);
        canvas.drawRect(second, black);
        if (leaving case (:final video, frame: final still, :final overlay)) {
          _drawVideo(canvas, video, still, frame);
          _drawFull(canvas, overlay, first);
        } else {
          _drawFull(canvas, from, first);
        }
        if (strip != null) {
          _drawFull(
            canvas,
            strip,
            Rect.fromLTRB(first.right, first.top, second.left, first.bottom),
          );
        }
        _drawFull(canvas, to, second);
      });
      await file.writeAsBytes(png);
    } finally {
      strip?.dispose();
    }
    return (path: file.path, width: width, stride: stride);
  }

  /// [still] where [video] plays, the way the platform places it (SlotPlacement
  /// in VideoProcessor.kt, bleed included).
  void _drawVideo(
    Canvas canvas,
    VideoSlide video,
    ui.Image still,
    ScrollFrame frame,
  ) {
    final m = _placed(video, frame);
    final box = video.placement.box;
    final bleed = 1 + 2 / (box.shortestSide * _pixelsPerUnit(m));
    canvas
      ..save()
      ..clipRect(_slideRect(frame, 0))
      ..transform(
        // Row-major 3×3 → column-major 4×4.
        Float64List.fromList([
          ...[m[0], m[3], 0, 0],
          ...[m[1], m[4], 0, 0],
          ...[0, 0, 1, 0],
          ...[m[2], m[5], 0, 1],
        ]),
      );
    final size = Size(still.width.toDouble(), still.height.toDouble());
    final cover =
        math.max(box.width / size.width, box.height / size.height) * bleed;
    _drawFull(
      canvas,
      still,
      Rect.fromCenter(
        center: box.center(Offset.zero),
        width: size.width * cover,
        height: size.height * cover,
      ),
      color: video.colorMatrix,
    );
    canvas.restore();
  }

  Future<ui.Image?> _lastFrame(VideoSlide video, ScrollFrame frame) async {
    final clip = video.clip;
    final box = video.placement.box;
    // As wide as it shows, and no wider than it is.
    final shown =
        math.max(box.width, box.height * clip.width / clip.height) *
        _pixelsPerUnit(_placed(video, frame));
    final jpeg = await service.poster(
      clip.path,
      timeMs: lastFrameMs(clip),
      maxWidth: shown.ceil().clamp(1, clip.width),
    );
    if (jpeg == null) return null;
    try {
      return await _decode(jpeg);
    } catch (_) {
      return null;
    }
  }

  /// [overlay] in the video's frame, with the bands around it.
  Future<Uint8List> _overlayPng(
    ui.Image overlay,
    ScrollFrame frame,
    Color band,
  ) => _paint(frame.width, frame.height, (canvas) {
    final slide = _slideRect(frame, 0);
    final paint = Paint()..color = band;
    canvas
      ..drawRect(Rect.fromLTRB(0, 0, slide.right, slide.top), paint)
      ..drawRect(
        Rect.fromLTRB(0, slide.bottom, slide.right, frame.height.toDouble()),
        paint,
      );
    _drawFull(canvas, overlay, slide);
  });

  SlideExportJob _slideJob(
    VideoSlide video,
    ScrollFrame frame,
    Uint8List overlay,
  ) => SlideExportJob(
    id: '',
    clip: video.clip,
    overlayPng: overlay,
    width: frame.width,
    height: frame.height,
    box: video.placement.box,
    matrix: _placed(video, frame),
    colorMatrix: video.colorMatrix,
  );
}

/// A pair's picture: its size, and how far apart its two slides start.
typedef _Pair = ({String path, int width, double stride});

/// The placement of [video] in the frame rather than in its slide.
Float64List _placed(VideoSlide video, ScrollFrame frame) {
  final m = video.placement.matrix;
  final x = frame.width / video.width, y = frame.slideHeight / video.height;
  return Float64List.fromList([
    ...[m[0] * x, m[1] * x, m[2] * x],
    ...[m[3] * y, m[4] * y, m[5] * y + frame.top],
    ...[0, 0, 1],
  ]);
}

double _pixelsPerUnit(Float64List m) => math.min(
  math.sqrt(m[0] * m[0] + m[3] * m[3]),
  math.sqrt(m[1] * m[1] + m[4] * m[4]),
);

Rect _slideRect(ScrollFrame frame, double left) => Rect.fromLTWH(
  left,
  frame.top.toDouble(),
  frame.width.toDouble(),
  frame.slideHeight.toDouble(),
);

void _drawFull(Canvas canvas, ui.Image image, Rect to, {List<double>? color}) =>
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      to,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = color == null ? null : ColorFilter.matrix(color),
    );

Future<Uint8List> _paint(
  int width,
  int height,
  void Function(Canvas canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}
