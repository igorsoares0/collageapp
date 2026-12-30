import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:gal/gal.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../api/direct_share.dart';
import '../api/entitlements.dart';
import '../api/gallery_saver.dart';
import '../api/video_service.dart';
import '../model/scroll_timeline.dart';
import '../model/template.dart';
import '../model/video_clip.dart' show formatClock;
import '../rendering/export.dart';
import '../rendering/scroll_video.dart';
import '../rendering/video_export.dart';
import '../theme.dart';
import '../widgets/clip_player.dart';
import '../widgets/color_picker.dart';
import '../widgets/layer_ui.dart';
import '../widgets/panel_parts.dart';
import '../widgets/template_meta.dart';
import 'paywall_screen.dart';

/// The export, as its own place: first "developing" — each slide fades into
/// its frame as its PNG is encoded, with a count and a hairline progress —
/// then "ready": the slides to swipe through, Instagram and TikTok (straight to
/// the app, when it is installed), Share (the system sheet) and Save to Photos
/// (straight to the gallery).
///
/// A slide holding a video comes out as an MP4 and the others as PNGs, in
/// carousel order. The PNGs are all cut first, so the big raster can go before
/// the videos, one at a time, take their while.
///
/// Once ready, a tap on a slide leaves it out of what is shared and saved, or
/// puts it back.
///
/// Pro users can also turn the whole carousel into ONE video that
/// scrolls from slide to slide ([ScrollVideoMaker]), made only when asked for
/// and sent out by the same buttons.
///
/// Takes over a [DocumentRaster] the editor captured while it was still on
/// screen (a covered route isn't painted, so the raster must come first);
/// this screen owns it from here and disposes it once the slides are cut.
class ExportScreen extends StatefulWidget {
  final DocumentRaster raster;
  final Document document;

  /// The slides to encode as videos, at most one entry per slide.
  final List<VideoSlide> videos;

  /// Encodes [videos]. Null = the platform's.
  final VideoService? videoService;

  /// Opens Instagram and TikTok. Null = the platform's.
  final DirectShare? directShare;

  /// Whether the scroll video is unlocked. Null = a free user.
  final EntitlementsService? entitlements;

  /// Whether the work is auto-saved as a project (the footnote says so).
  final bool projectSaved;

  /// What the scroll video starts set to, and who keeps it when that changes.
  final ScrollOptions? scrollOptions;
  final ValueChanged<ScrollOptions>? onScrollOptions;

  const ExportScreen({
    super.key,
    required this.raster,
    required this.document,
    this.videos = const [],
    this.videoService,
    this.directShare,
    this.entitlements,
    this.projectSaved = false,
    this.scrollOptions,
    this.onScrollOptions,
  });

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

/// One finished slide: a picture, or a video file with [still] standing in for
/// it until it plays.
class _Item {
  final Uint8List still;
  final String? videoPath;

  const _Item(this.still, [this.videoPath]);

  String get extension => videoPath == null ? 'png' : 'mp4';
  String get mime => videoPath == null ? 'image/png' : 'video/mp4';
}

class _ExportScreenState extends State<ExportScreen> {
  late final int _count = widget.document.slideCount;
  late final VideoService _video = widget.videoService ?? VideoService();
  late final DirectShare _direct = widget.directShare ?? DirectShare();
  late final EntitlementsService _entitlements =
      widget.entitlements ?? EntitlementsService();

  /// Slide index → its video.
  late final Map<int, VideoSlide> _videos = {
    for (final v in widget.videos) v.slide: v,
  };

  /// Finished slides by index.
  final Map<int, _Item> _done = {};

  /// Pictures of the video slides, shown while their videos are encoded.
  final Map<int, Uint8List> _stills = {};

  /// What lies between the slides, for the scroll video.
  final List<Uint8List?> _gutters = [];

  /// Showing the scroll video rather than the slides.
  bool _scrollMode = false;
  late ScrollOptions _options = widget.scrollOptions ?? const ScrollOptions();

  /// The last scroll video made, and what it was made with.
  ({ScrollOptions options, String path})? _made;

  /// How far along the one being made is; null when none is.
  double? _making;

  /// The video being encoded: its slide, and how far along it is.
  int? _encoding;
  double _progress = 0;
  String? _jobId;

  /// What went wrong, ready to show.
  String? _error;
  bool _saving = false;
  bool _sharing = false;

  /// The apps on this phone the slides can go straight to.
  Set<ShareTarget> _targets = const {};

  /// The slides left out of what is shared and saved. The scroll video always
  /// has them all.
  final Set<int> _leftOut = {};

  /// The slides as files, by index, as they are sent straight to an app, and
  /// the folder their PNGs are in.
  final Map<int, ShareItem> _files = {};
  Directory? _folder;

  /// Bumped after each successful save; keys the button's one-shot ✓.
  int _savedCount = 0;

  final _current = ValueNotifier<int>(0);
  final _scroll = ScrollController();

  bool get _ready => _done.length == _count && _error == null;

  bool get _busy => _sharing || _saving || _making != null;

  /// [_options] as this document can have them: the camera never rests in
  /// Smooth, so a video would have nowhere to play.
  ScrollOptions get _scrollOptions =>
      _videos.isEmpty ? _options : _options.copyWith(style: ScrollStyle.swipe);

  /// The scroll video on show: the one made, while it is what is asked for.
  String? get _scrollPath =>
      _made?.options == _scrollOptions ? _made?.path : null;

  /// The slides to save and share, in carousel order.
  List<int> get _chosen => [
    for (var i = 0; i < _count; i++)
      if (!_leftOut.contains(i)) i,
  ];

  /// Whether the buttons have something to send, and nothing else is going on.
  bool get _canSend =>
      !_sharing && !_saving && (_scrollMode || _leftOut.length < _count);

  /// What the buttons save and share.
  List<({String name, _Item item})> get _outputs => [
    if (_scrollMode)
      (
        name: '${widget.document.id}_scroll',
        item: _Item(_done[0]!.still, _scrollPath!),
      )
    else
      for (final i in _chosen) (name: _name(i), item: _done[i]!),
  ];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackCurrent);
    _develop();
    _direct.installed().then((targets) {
      if (mounted) setState(() => _targets = targets);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _current.dispose();
    if (_jobId case final id?) _video.cancelExport(id);
    // Mid-share or mid-save the files are still being read; whoever is reading
    // cleans up instead (see [_share], [_shareTo], [_saveToPhotos]).
    if (!_sharing && !_saving) _deleteFiles();
    super.dispose();
  }

  void _deleteFiles() {
    for (final item in _done.values) {
      if (item.videoPath case final path?) _deleteVideo(path);
    }
    if (_made case final made?) _deleteVideo(made.path);
    _folder?.delete(recursive: true).ignore();
  }

  void _deleteVideo(String path) => File(path).delete().ignore();

  Future<void> _develop() async {
    try {
      try {
        var i = 0;
        await for (final png in encodeSlices(widget.raster, widget.document)) {
          if (!mounted) return;
          final slide = i++;
          setState(() {
            if (_videos.containsKey(slide)) {
              _stills[slide] = png;
            } else {
              _done[slide] = _Item(png);
            }
          });
        }
        for (var i = 1; i < _count; i++) {
          _gutters.add(
            await encodeGutter(widget.raster, widget.document, i - 1),
          );
          if (!mounted) return;
        }
      } finally {
        // The raster is the whole document at full size (tens of MB) — gone
        // the moment the slices are cut, finished or not.
        widget.raster.dispose();
      }
      for (final slide in _videos.keys.toList()..sort()) {
        if (!await _encodeVideo(slide)) return;
      }
      HapticFeedback.lightImpact();
    } catch (e) {
      if (mounted) setState(() => _error = 'Export failed: $e');
    }
  }

  /// Encodes [slide]'s video. False when there is no point going on: it failed
  /// (and the screen says so) or the user left.
  Future<bool> _encodeVideo(int slide) async {
    setState(() {
      _encoding = slide;
      _progress = 0;
    });
    final id = 'slide_${slide + 1}_${DateTime.now().microsecondsSinceEpoch}';
    final job = await _videos[slide]!.toJob(id);
    if (!mounted) return false;
    _jobId = id;
    final path = await _video.exportSlide(
      job,
      onProgress: (progress) {
        if (mounted && _jobId == id) setState(() => _progress = progress);
      },
    );
    _jobId = null;
    if (!mounted) {
      // Left just as it finished, too late to cancel.
      if (path != null) _deleteVideo(path);
      return false;
    }
    setState(() {
      _encoding = null;
      if (path == null) {
        _error = "Couldn't make the video for slide ${slide + 1}.";
      } else {
        _done[slide] = _Item(_stills[slide]!, path);
      }
    });
    return path != null;
  }

  /// The Scroll video tab; for a free user, the paywall.
  Future<void> _openScroll() async {
    if (!_entitlements.isPro.value) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PaywallScreen(entitlements: _entitlements),
        ),
      );
      if (!mounted || !_entitlements.isPro.value) return;
    }
    _setMode(scroll: true);
  }

  void _setMode({required bool scroll}) {
    if (scroll == _scrollMode) return;
    _current.value = 0;
    setState(() {
      _scrollMode = scroll;
      // Or the button would say "Saved" of something else.
      _savedCount = 0;
    });
  }

  void _toggle(int slide) => setState(() {
    if (!_leftOut.remove(slide)) _leftOut.add(slide);
    _savedCount = 0;
  });

  /// Leaves every slide out, to pick a few of many; or puts them all back.
  void _toggleAll() => setState(() {
    if (_leftOut.isEmpty) {
      _leftOut.addAll([for (var i = 0; i < _count; i++) i]);
    } else {
      _leftOut.clear();
    }
    _savedCount = 0;
  });

  void _setOptions(ScrollOptions options) {
    if (options == _options) return;
    setState(() {
      _options = options;
      _savedCount = 0;
    });
    widget.onScrollOptions?.call(options);
  }

  ScrollVideoMaker get _maker => ScrollVideoMaker(
    document: widget.document,
    slides: [for (var i = 0; i < _count; i++) _done[i]!.still],
    gutters: _gutters,
    videos: _videos,
    service: _video,
  );

  Future<void> _makeScroll() async {
    final maker = _maker;
    final options = _scrollOptions;
    final refusal = scrollRefusal(scrollLength(maker.timeline(options)));
    if (refusal != null) {
      showLayerMessage(context, refusal);
      return;
    }
    final id = 'scroll_${DateTime.now().microsecondsSinceEpoch}';
    // Cancelled, or left: someone else's turn, or nobody's.
    bool over() => !mounted || _jobId != id;
    // Drawing the pictures is the shorter part.
    const drawing = .25;
    void report(double progress) {
      if (!over()) setState(() => _making = progress);
    }

    _jobId = id;
    setState(() => _making = 0);
    String? path;
    Directory? folder;
    try {
      folder = await _direct.createFolder();
      final job = await maker.prepare(
        id: id,
        options: options,
        folder: folder,
        cancelled: over,
        onProgress: (p) => report(p * drawing),
      );
      if (job != null && !over()) {
        path = await _video.exportScroll(
          job,
          onProgress: (p) => report(drawing + p * (1 - drawing)),
        );
      }
    } catch (_) {
      // No room for the pictures, most likely.
    } finally {
      folder?.delete(recursive: true).ignore();
    }
    if (!mounted || over()) {
      // It finished in the same breath.
      if (path != null) _deleteVideo(path);
      return;
    }
    _jobId = null;
    if (path == null) {
      setState(() => _making = null);
      showLayerMessage(context, "Couldn't make the video. Try again.");
      return;
    }
    if (_made case final old?) _deleteVideo(old.path);
    setState(() {
      _making = null;
      _made = (options: options, path: path!);
      _savedCount = 0;
    });
    HapticFeedback.lightImpact();
  }

  void _cancelScroll() {
    if (_jobId case final id?) _video.cancelExport(id);
    _jobId = null;
    setState(() => _making = null);
  }

  double get _slideAspect =>
      widget.document.slideWidth / widget.document.slideHeight;

  void _trackCurrent() {
    // Two while the slides fade out and back in.
    if (_scroll.positions.length != 1) return;
    const gap = 12.0;
    final w = 230 * _slideAspect + gap;
    final i = (_scroll.offset / w).round().clamp(0, _count - 1);
    if (_current.value != i) _current.value = i;
  }

  String _name(int i) =>
      _count == 1 ? widget.document.id : '${widget.document.id}_${i + 1}';

  Future<void> _share() async {
    final outputs = _outputs;
    setState(() => _sharing = true);
    try {
      final files = [
        for (final (name: _, :item) in outputs)
          if (item.videoPath case final path?)
            XFile(path, mimeType: item.mime)
          else
            XFile.fromData(item.still, mimeType: item.mime),
      ];
      final names = [
        for (final (:name, :item) in outputs) '$name.${item.extension}',
      ];
      // fileNameOverrides is REQUIRED with XFile.fromData: cross_file drops
      // the name off-web, share_plus then invents one whose uuid-v1 slice is
      // identical across a burst, and Android flattens the temp files into
      // one cache folder by basename — every slide after the first would
      // overwrite it and the sheet would share the same PNG N times.
      await Share.shareXFiles(files, fileNameOverrides: names);
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) showLayerMessage(context, 'Export failed: $e');
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
      } else {
        _deleteFiles();
      }
    }
  }

  /// Opens [target] with the chosen slides, in carousel order, or the scroll
  /// video.
  Future<void> _shareTo(ShareTarget target) async {
    final outputs = _outputs;
    final refusal = target.refusal([for (final o in outputs) o.item.mime]);
    if (refusal != null) {
      showLayerMessage(context, refusal);
      return;
    }
    setState(() => _sharing = true);
    var outcome = ShareOutcome.failed;
    try {
      final files = _scrollMode
          ? [(path: outputs.single.item.videoPath!, mime: 'video/mp4')]
          : await _writeFiles();
      // Left while the files were being written: don't open anything now.
      if (!mounted) return;
      outcome = await _direct.shareTo(target, files);
    } catch (_) {
      // No room to write the pictures, most likely: same way out.
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
        if (outcome == ShareOutcome.ok) {
          HapticFeedback.mediumImpact();
        } else {
          showLayerMessage(
            context,
            "Couldn't open ${target.label}. Try Share instead.",
          );
        }
      } else {
        _deleteFiles();
      }
    }
  }

  /// The chosen slides as files another app can read: the videos already are,
  /// the pictures are written out, each under its own name. Once: the app that
  /// got them last may still be reading.
  Future<List<ShareItem>> _writeFiles() async {
    final folder = _folder ??= await _direct.createFolder();
    final chosen = _chosen;
    for (final i in chosen) {
      if (_files.containsKey(i)) continue;
      final item = _done[i]!;
      var path = item.videoPath;
      if (path == null) {
        path = '${folder.path}/${_name(i)}.${item.extension}';
        await File(path).writeAsBytes(item.still);
      }
      _files[i] = (path: path, mime: item.mime);
    }
    return [for (final i in chosen) _files[i]!];
  }

  /// Writes each chosen slide, or the scroll video, straight into the device
  /// photo gallery, in carousel order. On Android 10+ this needs no runtime permission; older Androids
  /// and iOS get a one-time prompt via [Gal.requestAccess].
  Future<void> _saveToPhotos() async {
    final outputs = _outputs;
    setState(() => _saving = true);
    try {
      if (!await Gal.requestAccess()) {
        if (mounted) {
          showLayerMessage(
            context,
            'Allow gallery access to save your collage.',
          );
        }
        return;
      }
      // Gallery apps order photos by time, NOT filename, and default to
      // newest-first (Google Photos, the Instagram picker). Two catches:
      // Android forces DATE_ADDED to the write instant (our explicit value is
      // ignored), and when times tie it breaks by insertion order, newest row
      // first. So write the slides in REVERSE — slide 1 goes LAST, giving it
      // the highest row id, the newest DATE_ADDED, and (via GallerySaver) the
      // newest DATE_TAKEN. All three sort keys then agree and the carousel
      // reads 1→2→3, with no wall-clock spacing.
      final base = DateTime.now();
      // Photos and videos go through the same sequence, so they interleave.
      for (var i = outputs.length - 1; i >= 0; i--) {
        final (:name, :item) = outputs[i];
        final dateTaken = base.subtract(Duration(seconds: i));
        if (item.videoPath case final path?) {
          await GallerySaver.saveVideo(path, name: name, dateTaken: dateTaken);
        } else {
          await GallerySaver.save(item.still, name: name, dateTaken: dateTaken);
        }
      }
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _savedCount++);
    } on GalException catch (e) {
      if (mounted) showLayerMessage(context, 'Save failed: ${e.type.message}');
    } catch (e) {
      if (mounted) showLayerMessage(context, 'Save failed: $e');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      } else {
        _deleteFiles();
      }
    }
  }

  String get _formats => switch (_videos.length) {
    0 => 'PNG',
    final n when n == _count => 'MP4',
    _ => 'PNG + MP4',
  };

  @override
  Widget build(BuildContext context) {
    final w = widget.document.slideWidth.round();
    final h = widget.document.slideHeight.round();
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Expanded(
                      child: _ready && _count > 1
                          ? _modes()
                          : const Eyebrow('Export'),
                    ),
                    if (_ready || _error != null)
                      IconButton(
                        icon: const Icon(Symbols.close),
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).maybePop(),
                      )
                    else
                      Eyebrow(
                        '$w × $h · $_formats',
                        color: context.colors.inkSoft,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Expanded(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 280),
                  child: _error != null
                      ? _failed()
                      : _ready
                      ? _scrollMode
                            ? _scrollView()
                            : _readyView()
                      : _developing(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _developing() {
    final done = _done.length;
    final encoding = _encoding;
    return Column(
      key: const ValueKey('developing'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SerifHeadline(
          roman: 'Developing',
          italic: _count == 1 ? 'your slide.' : 'your carousel.',
          breakLine: true,
          style: AppType.headline,
        ),
        const SizedBox(height: 32),
        Flexible(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 10.0;
                final frameW = (constraints.maxWidth - 2 * gap) / 3;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < _count; i++)
                      SizedBox(
                        width: frameW,
                        height: frameW / _slideAspect,
                        child: ColoredBox(
                          color: context.colors.paperDeep,
                          child: _frame(i),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Slide '),
                  TextSpan(
                    text: twoDigits(
                      encoding == null
                          ? (done + 1).clamp(1, _count)
                          : encoding + 1,
                    ),
                    style: AppType.numeral(22),
                  ),
                  TextSpan(text: ' of ${twoDigits(_count)}'),
                ],
              ),
              style: AppType.sans(15),
            ),
            const Spacer(),
            Text(
              encoding == null
                  ? 'Rendering at full size'
                  : 'Rendering video · ${(_progress * 100).round()}%',
              style: AppType.sans(14, color: context.colors.inkSoft),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Progress(
          value: _count == 0
              ? 1
              : (done + (encoding == null ? 0 : _progress)) / _count,
        ),
        const Spacer(),
        Text(
          _videos.isEmpty
              ? 'Keep the app open — this takes a few seconds.'
              : 'Keep the app open — videos take a little longer.',
          textAlign: TextAlign.center,
          style: AppType.sans(13.5, color: context.colors.inkSoft),
        ),
      ],
    );
  }

  /// Slide [i]'s frame while developing: empty, then its picture. A video
  /// slide holds a faint picture until its video is done.
  Widget? _frame(int i) {
    if (_done[i] case final item?) return _Develop(png: item.still);
    if (_stills[i] case final still?) {
      return Opacity(
        opacity: .4,
        child: Image.memory(still, fit: BoxFit.cover, gaplessPlayback: true),
      );
    }
    return null;
  }

  Widget _preview(_Item item) => switch (item.videoPath) {
    final path? => ClipPlayer(path: path, still: MemoryImage(item.still)),
    null => Image.memory(item.still, fit: BoxFit.cover, gaplessPlayback: true),
  };

  Widget _readyView() {
    final headline = _count == 1
        ? 'One slide,'
        : '${spelledCount(_count)} slides,';
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SerifHeadline(
          roman: headline,
          italic: 'ready.',
          breakLine: true,
          style: AppType.headline,
        ),
        const SizedBox(height: 32),
        SizedBox(
          height: 230,
          // Bleeds past the right margin so the next slide peeks in.
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            maxWidth: MediaQuery.sizeOf(context).width - AppSpace.margin,
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: AppSpace.margin),
              itemCount: _count,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) => SizedBox(
                width: 230 * _slideAspect,
                child: _count == 1
                    ? _preview(_done[i]!)
                    : _Choice(
                        key: ValueKey('export-slide-$i'),
                        slide: i,
                        chosen: !_leftOut.contains(i),
                        onTap: _busy ? null : () => _toggle(i),
                        child: _preview(_done[i]!),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                _count == 1
                    ? 'Full size, ready to post'
                    : _leftOut.isEmpty
                    ? 'Tap a slide to leave it out'
                    : _leftOut.length == _count
                    ? 'Tap the slides you want'
                    : '${_count - _leftOut.length} of $_count slides chosen',
                style: AppType.sans(14, color: context.colors.inkSoft),
              ),
            ),
            if (_count > 1) ...[
              TextLink(
                _leftOut.isEmpty ? 'None' : 'All',
                key: const ValueKey('export-choose-all'),
                onTap: _busy ? null : _toggleAll,
              ),
              const SizedBox(width: 20),
            ],
            ValueListenableBuilder<int>(
              valueListenable: _current,
              builder: (context, i, _) => Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: twoDigits(i + 1),
                      style: AppType.numeral(22),
                    ),
                    TextSpan(text: ' / ${twoDigits(_count)}'),
                  ],
                ),
                style: AppType.sans(14, color: context.colors.inkSoft),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Spacer(),
        ..._shareButtons(),
        const SizedBox(height: 18),
        _footnote(
          _videos.isEmpty
              ? 'Full-size PNGs, one per slide.'
              : 'Full-size files, one per slide.',
        ),
      ],
    );
    return _page(const ValueKey('ready'), column);
  }

  Widget _footnote(String text) => Text(
    widget.projectSaved
        ? 'Your project is saved — find it again in Projects.'
        : text,
    textAlign: TextAlign.center,
    style: AppType.sans(13.5, color: context.colors.inkSoft),
  );

  /// Instagram, TikTok, Share and Save to Photos, for what is on show.
  List<Widget> _shareButtons() => [
    if (_targets.isNotEmpty) ...[
      Row(
        children: [
          for (final (i, target) in _targets.indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: SecondaryButton(
                label: target.label,
                icon: switch (target) {
                  ShareTarget.instagram => Symbols.photo_camera,
                  ShareTarget.tiktok => Symbols.music_note,
                },
                dense: true,
                onPressed: _canSend ? () => _shareTo(target) : null,
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 12),
    ],
    PrimaryButton(
      label: 'Share',
      icon: Symbols.ios_share,
      onPressed: _canSend ? _share : null,
    ),
    const SizedBox(height: 12),
    // A one-shot "Saved ✓" right after a save, then back to the label.
    // Animation-driven (no Timer), so tests can settle it.
    TweenAnimationBuilder<double>(
      key: ValueKey(_savedCount),
      tween: Tween(begin: _savedCount == 0 ? 1.0 : 0.0, end: 1.0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 1200),
      builder: (context, t, _) => SecondaryButton(
        label: t < 1 ? 'Saved to Photos ✓' : 'Save to Photos',
        icon: t < 1 ? null : Symbols.download,
        onPressed: _canSend ? _saveToPhotos : null,
      ),
    ),
  ];

  /// The slides one by one, or the whole carousel as one video.
  Widget _modes() => Align(
    alignment: Alignment.centerLeft,
    // Shrinks a hair rather than running into the close button.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        children: [
          PanelTab(
            key: const ValueKey('export-tab-slides'),
            label: 'Slides',
            selected: !_scrollMode,
            onTap: _busy ? null : () => _setMode(scroll: false),
          ),
          const SizedBox(width: 20),
          PanelTab(
            key: const ValueKey('export-tab-scroll'),
            label: 'Scroll video',
            selected: _scrollMode,
            onTap: _busy ? null : _openScroll,
          ),
          const SizedBox(width: 6),
          // On the line of the label, which has its underline below.
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: ValueListenableBuilder(
              valueListenable: _entitlements.isPro,
              builder: (_, isPro, _) => ProMark(visible: !isPro),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _scrollView() {
    final making = _making;
    final path = _scrollPath;
    return _page(
      const ValueKey('scroll'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _scrollControls(),
          const SizedBox(height: 20),
          SizedBox(height: 320, child: Center(child: _scrollPreview(path))),
          const SizedBox(height: 24),
          const Spacer(),
          if (making != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text('Making your video', style: AppType.sans(15)),
                ),
                Text(
                  '${(making * 100).round()}%',
                  style: AppType.sans(14, color: context.colors.inkSoft),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _Progress(value: making),
            const SizedBox(height: 24),
            SecondaryButton(label: 'Cancel', onPressed: _cancelScroll),
          ] else if (path != null)
            ..._shareButtons()
          else
            PrimaryButton(
              label: 'Make video',
              icon: Symbols.movie,
              onPressed: _busy ? null : _makeScroll,
            ),
          const SizedBox(height: 18),
          _footnote('One MP4, the whole carousel in it.'),
        ],
      ),
    );
  }

  Widget _scrollControls() {
    final options = _scrollOptions;
    final length = scrollLength(_maker.timeline(options));
    Widget tabs<T extends Enum>(
      Map<T, String> labels,
      T selected,
      ScrollOptions Function(T) pick, {
      Set<T> disabled = const {},
      Widget? after,
    }) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        children: [
          for (final (i, MapEntry(key: value, value: label))
              in labels.entries.indexed) ...[
            if (i > 0) const SizedBox(width: 18),
            PanelTab(
              key: ValueKey('scroll-${value.name}'),
              label: label,
              selected: value == selected,
              onTap: _busy || disabled.contains(value)
                  ? null
                  : () => _setOptions(pick(value)),
            ),
          ],
          ?after,
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: tabs(
                const {
                  ScrollStyle.swipe: 'Swipe',
                  ScrollStyle.smooth: 'Smooth',
                },
                options.style,
                (style) => _options.copyWith(style: style),
                disabled: {if (_videos.isNotEmpty) ScrollStyle.smooth},
              ),
            ),
            const SizedBox(width: 16),
            Semantics(
              label: 'Length',
              child: Text(
                formatClock(length.inMilliseconds),
                key: const ValueKey('scroll-length'),
                style: AppType.numeral(22),
              ),
            ),
          ],
        ),
        if (_videos.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Smooth works with photos only.',
              style: AppType.sans(13, color: context.colors.inkSoft),
            ),
          ),
        const Hairline(),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: tabs(
                const {
                  ScrollSpeed.slow: 'Slow',
                  ScrollSpeed.normal: 'Normal',
                  ScrollSpeed.fast: 'Fast',
                },
                options.speed,
                (speed) => _options.copyWith(speed: speed),
              ),
            ),
            const SizedBox(width: 16),
            Flexible(
              child: tabs(
                const {ScrollSize.slide: 'Slide', ScrollSize.tall: '9:16'},
                options.size,
                (size) => _options.copyWith(size: size),
                after: _banded
                    ? Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ColorTrigger(
                          key: const ValueKey('scroll-band'),
                          color: _bandColor,
                          selected: false,
                          onTap: _busy ? () {} : _pickBand,
                        ),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Whether the video has bands above and below the slides.
  bool get _banded =>
      _options.size == ScrollSize.tall && ScrollFrame.takesBands(_slideAspect);

  Color get _bandColor =>
      _options.bandColor ?? defaultBandColor(widget.document);

  void _pickBand() => showColorPickerSheet(
    context: context,
    initialColor: _bandColor,
    onChanged: (color) {
      if (mounted) _setOptions(_options.copyWith(bandColor: color));
    },
  );

  /// The first slide in the video's frame; the video itself once it is there.
  Widget _scrollPreview(String? path) => AspectRatio(
    aspectRatio: _banded ? 9 / 16 : _slideAspect,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          key: const ValueKey('scroll-preview'),
          color: _banded ? _bandColor : context.colors.paperDeep,
          child: Center(
            child: AspectRatio(
              aspectRatio: _slideAspect,
              child: Image.memory(
                _done[0]!.still,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
          ),
        ),
        if (path != null) ClipPlayer(key: ValueKey(path), path: path),
      ],
    ),
  );

  /// Fills the screen, the buttons at the bottom; scrolls where it is too short
  /// for them (a small phone, or large text).
  Widget _page(Key key, Widget column) {
    return LayoutBuilder(
      key: key,
      builder: (context, constraints) => ClipRect(
        clipper: const _BleedClipper(),
        child: SingleChildScrollView(
          clipBehavior: Clip.none,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(child: column),
          ),
        ),
      ),
    );
  }

  Widget _failed() {
    return Column(
      key: const ValueKey('failed'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SerifHeadline(
          roman: 'The export',
          italic: "didn't develop.",
          breakLine: true,
          style: AppType.headline,
        ),
        const SizedBox(height: 16),
        Text(
          _error!,
          style: AppType.body.copyWith(color: context.colors.inkSoft),
        ),
        const Spacer(),
        SecondaryButton(
          label: 'Back to the editor',
          icon: Symbols.arrow_back,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

/// Cuts what scrolls off the top and bottom, not the slides that bleed past the
/// side margins.
class _BleedClipper extends CustomClipper<Rect> {
  const _BleedClipper();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -AppSpace.margin,
    0,
    size.width + AppSpace.margin,
    size.height,
  );

  @override
  bool shouldReclip(_BleedClipper oldClipper) => false;
}

/// A finished slide that a tap leaves out, or puts back: ticked, or faint.
class _Choice extends StatelessWidget {
  final int slide;
  final bool chosen;

  /// Null while something is being saved or sent.
  final VoidCallback? onTap;
  final Widget child;

  const _Choice({
    super.key,
    required this.slide,
    required this.chosen,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: 'Slide ${slide + 1}',
      checked: chosen,
      enabled: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: colors.paperDeep,
              child: AnimatedOpacity(
                opacity: chosen ? 1 : .3,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                child: child,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                width: 24,
                height: 24,
                // Edged in the other tone, to stand out on any picture.
                decoration: BoxDecoration(
                  color: chosen ? colors.ink : colors.paper,
                  border: Border.all(color: chosen ? colors.paper : colors.ink),
                ),
                child: chosen
                    ? Icon(
                        Symbols.check,
                        size: 18,
                        weight: 600,
                        color: colors.paper,
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A slide developing into its frame: fades 0 → 40% → 100%.
class _Develop extends StatelessWidget {
  final Uint8List png;

  const _Develop({required this.png});

  @override
  Widget build(BuildContext context) {
    final image = Image.memory(png, fit: BoxFit.cover, gaplessPlayback: true);
    if (MediaQuery.disableAnimationsOf(context)) return image;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 600),
      builder: (context, t, child) => Opacity(
        // A quick rise to 40%, then the slow develop to full.
        opacity: t < .3 ? (t / .3) * .4 : .4 + (t - .3) / .7 * .6,
        child: child,
      ),
      child: image,
    );
  }
}

/// A 1px rule track with a 3px ink fill.
class _Progress extends StatelessWidget {
  final double value;

  const _Progress({required this.value});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 3,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 1,
            child: Hairline(color: context.colors.rule),
          ),
          AnimatedFractionallySizedBox(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 250),
            widthFactor: value.clamp(0, 1),
            child: Container(height: 3, color: context.colors.ink),
          ),
        ],
      ),
    );
  }
}
