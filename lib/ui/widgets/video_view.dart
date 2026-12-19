import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../theme.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import 'attachments_view.dart';
import 'now_playing.dart';

/// A video in a grid: its first frame (or a film icon), its name and
/// length. The round button in the middle plays it right there, with
/// sound; a tap elsewhere opens it full screen.
class VideoThumb extends StatefulWidget {
  final Attachment attachment;
  const VideoThumb({super.key, required this.attachment});

  /// Opening a video full screen stops the one playing in the note.
  static void pauseInNote() => _VideoThumbState._playing?._c?.pause();

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  VideoPlayerController? _c;
  bool _failed = false;

  /// The one playing in a note: starting another pauses it.
  static _VideoThumbState? _playing;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c == null && !_failed) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final f = await decryptToTemp(context, widget.attachment);
      final c = VideoPlayerController.file(f);
      await c.initialize();
      if (!mounted) return await c.dispose();
      c.addListener(_tick);
      setState(() => _c = c);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  Future<void> _toggle() async {
    final c = _c;
    if (c == null) return;
    final v = c.value;
    if (v.isPlaying) return c.pause();
    if (_playing != this) await _playing?._c?.pause();
    _playing = this;
    unawaited(NowPlaying.instance.pause());
    if (v.position >= v.duration) await c.seekTo(Duration.zero);
    await c.play();
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    _c?.removeListener(_tick);
    _c?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    final playing = ready && c.value.isPlaying;
    final name = widget.attachment.name.replaceFirst(RegExp(r'\.\w+$'), '');
    final max = ready ? c.value.duration.inMilliseconds : 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: NColors.panel,
          child: ready
              ? FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: c.value.size.width,
                    height: c.value.size.height,
                    child: VideoPlayer(c),
                  ),
                )
              : Icon(Icons.movie, color: NColors.textDim, size: 32),
        ),
        // The name over a shade, so it reads on any frame.
        if (!playing)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 12, 40, 4),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white,
                  height: 1.2,
                ),
              ),
            ),
          ),
        Center(
          child: GestureDetector(
            key: Key('videoInline_${widget.attachment.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: ready ? _toggle : null,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                playing ? Icons.pause_circle : Icons.play_circle,
                color: playing ? Colors.white38 : Colors.white70,
                size: 40,
              ),
            ),
          ),
        ),
        if (ready)
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                playing
                    ? '${_fmt(c.value.position)} / ${_fmt(c.value.duration)}'
                    : _fmt(c.value.duration),
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
            ),
          ),
        if (playing && max > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: c.value.position.inMilliseconds / max,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: NColors.yellow,
            ),
          ),
      ],
    );
  }
}

/// A video as a still picture in a big grid: one frame taken once and
/// kept for the session, so a hundred tiles don't start a hundred players.
class VideoStill extends StatefulWidget {
  final Attachment attachment;
  const VideoStill({super.key, required this.attachment});

  static final Map<String, Future<File?>> _frames = {};

  @override
  State<VideoStill> createState() => _VideoStillState();
}

class _VideoStillState extends State<VideoStill> {
  Future<File?>? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _f ??= VideoStill._frames.putIfAbsent(widget.attachment.id, () async {
      final services = context.services;
      final vault = context.vault;
      final a = widget.attachment;
      final dir = await services.tempDir();
      final out = File('${dir.path}/${a.id}_still.jpg');
      if (await out.exists()) return out;
      final src = await vault.exportAttachment(
        a.id,
        File('${dir.path}/${a.id}_still_src'),
      );
      final ok = await services.videoFrame(
        src.path,
        const Duration(seconds: 1),
        out,
      );
      // The whole video only lent its frame.
      if (await src.exists()) await src.delete();
      return ok ? out : null;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File?>(
    future: _f,
    builder: (c, s) => s.data == null
        ? Icon(Icons.movie, color: NColors.textDim, size: 28)
        : Image.file(s.data!, fit: BoxFit.cover, cacheWidth: 400),
  );
}

/// Videos full screen, swiped like photos. Each one plays at once, round
/// and round like a gif, with sound; speed, pause, seek and zoom below.
class VideoViewer extends StatefulWidget {
  final Node node;
  final List<Attachment> videos;
  final int initial;

  /// The note of each video, when they come from several (the gallery).
  final List<Node>? owners;
  const VideoViewer({
    super.key,
    required this.node,
    required this.videos,
    required this.initial,
    this.owners,
  });

  @override
  State<VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<VideoViewer> {
  late final _page = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  bool _zoomed = false;

  /// Speed and sound carry over to the next video.
  double _rate = 1;
  bool _muted = false;

  /// Kept while the app is open: a clip plays once and stops (not round
  /// like a gif), and when it ends the next one of the note starts.
  static bool _loop = false;
  static bool _next = true;

  bool _landscape = false;

  @override
  void initState() {
    super.initState();
    // A sound of a note waits while a video plays.
    unawaited(NowPlaying.instance.pause());
    VideoThumb.pauseInNote();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final land = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (land != _landscape) {
      _landscape = land;
      // Turned sideways: the whole screen is the video.
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          land ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        ),
      );
    }
  }

  @override
  void dispose() {
    _page.dispose();
    if (_landscape) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  void _ended(int i) {
    if (!_next || i != _index || i + 1 >= widget.videos.length) return;
    unawaited(
      _page.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      ),
    );
  }

  Future<void> _addFrame(File f) async {
    final vault = context.vault;
    await vault.addFileAttachment(
      widget.owners?[_index] ?? widget.node,
      f,
      kind: AttachmentKind.image,
      name: 'Кадр.jpg',
    );
    if (mounted) showSnack(context, 'Кадр добавлен в фото заметки');
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.videos[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _landscape
          ? null
          : AppBar(
              backgroundColor: Colors.black,
              title: Text('${_index + 1} / ${widget.videos.length}'),
              actions: [
                IconButton(
                  tooltip: 'Скачать на телефон',
                  icon: const Icon(Icons.download),
                  onPressed: () => downloadAttachments(context, [a]),
                ),
                IconButton(
                  icon: const Icon(Icons.share),
                  onPressed: () => shareAttachment(context, a),
                ),
              ],
            ),
      body: PageView.builder(
        key: const Key('videoPages'),
        controller: _page,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: widget.videos.length,
        onPageChanged: (i) => setState(() {
          _index = i;
          _zoomed = false;
        }),
        itemBuilder: (c, i) => VideoPage(
          key: ValueKey(widget.videos[i].id),
          attachment: widget.videos[i],
          active: i == _index,
          rate: _rate,
          muted: _muted,
          loop: _loop,
          next: _next && widget.videos.length > 1,
          onRate: (r) => setState(() => _rate = r),
          onMuted: (m) => setState(() => _muted = m),
          onLoop: (v) => setState(() => _loop = v),
          onNext: widget.videos.length > 1
              ? (v) => setState(() => _next = v)
              : null,
          onEnded: () => _ended(i),
          onFrame: _addFrame,
          onZoom: (z) {
            if (i == _index && z != _zoomed) setState(() => _zoomed = z);
          },
          onClose: () => Navigator.maybePop(context),
        ),
      ),
    );
  }
}

class VideoPage extends StatefulWidget {
  final Attachment attachment;

  /// The page on screen: the others are paused.
  final bool active;
  final double rate;
  final bool muted;
  final bool loop;

  /// The next video starts when this one ends.
  final bool next;
  final ValueChanged<double> onRate;
  final ValueChanged<bool> onMuted;
  final ValueChanged<bool> onLoop;

  /// Null with a single video: nothing comes next.
  final ValueChanged<bool>? onNext;
  final VoidCallback? onEnded;

  /// The paused frame, saved as a picture, to add to the note.
  final Future<void> Function(File)? onFrame;
  final ValueChanged<bool> onZoom;
  final VoidCallback onClose;
  const VideoPage({
    super.key,
    required this.attachment,
    required this.active,
    required this.rate,
    required this.muted,
    required this.onRate,
    required this.onMuted,
    required this.onZoom,
    required this.onClose,
    this.loop = false,
    this.next = false,
    this.onLoop = _ignore,
    this.onNext,
    this.onEnded,
    this.onFrame,
  });

  static void _ignore(bool _) {}

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _c;
  String? _path;
  bool _failed = false;
  bool _controls = true;
  bool _endSeen = false;

  /// Held down: twice as fast until let go.
  bool _fast = false;

  /// "−5 с" / "+5 с" for a moment after a double tap at a side.
  String? _skip;
  Timer? _skipTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c == null && !_failed) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final f = await decryptToTemp(context, widget.attachment);
      final c = VideoPlayerController.file(f);
      await c.initialize();
      if (!mounted) return await c.dispose();
      _path = f.path;
      await c.setLooping(widget.loop);
      await c.setPlaybackSpeed(widget.rate);
      await c.setVolume(widget.muted ? 0 : 1);
      c.addListener(_tick);
      setState(() => _c = c);
      if (widget.active) await c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _tick() {
    if (!mounted) return;
    final v = _c!.value;
    final end =
        v.duration > Duration.zero && !v.isPlaying && v.position >= v.duration;
    if (end && !_endSeen && widget.active && !widget.loop) {
      widget.onEnded?.call();
    }
    _endSeen = end;
    setState(() {});
  }

  bool _doubleTapAt(double across) {
    final c = _c;
    if (c == null || (across > 0.35 && across < 0.65)) return false;
    final back = across <= 0.35;
    final v = c.value;
    var to = v.position + Duration(seconds: back ? -5 : 5);
    if (to < Duration.zero) to = Duration.zero;
    if (to > v.duration) to = v.duration;
    unawaited(c.seekTo(to));
    _skipTimer?.cancel();
    setState(() => _skip = back ? '−5 с' : '+5 с');
    _skipTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _skip = null);
    });
    return true;
  }

  void _hold(bool down) {
    final c = _c;
    if (c == null) return;
    setState(() => _fast = down);
    unawaited(c.setPlaybackSpeed(down ? 2 : widget.rate));
  }

  Future<void> _frame() async {
    final c = _c;
    final path = _path;
    final save = widget.onFrame;
    if (c == null || path == null || save == null) return;
    final services = context.services;
    await c.pause();
    final dir = await services.tempDir();
    final out = File(
      '${dir.path}/frame_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    final ok = await services.videoFrame(path, c.value.position, out);
    if (!mounted) return;
    if (!ok) return showSnack(context, 'Не удалось взять кадр');
    await save(out);
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    final c = _c;
    if (c == null) return;
    if (old.active != widget.active) {
      widget.active ? c.play() : c.pause();
    }
    if (old.loop != widget.loop) c.setLooping(widget.loop);
    if (old.rate != widget.rate && !_fast) c.setPlaybackSpeed(widget.rate);
    if (old.muted != widget.muted) c.setVolume(widget.muted ? 0 : 1);
  }

  @override
  void dispose() {
    _skipTimer?.cancel();
    _c?.removeListener(_tick);
    _c?.dispose();
    super.dispose();
  }

  Future<void> _playPause() async {
    final c = _c;
    if (c == null) return;
    final v = c.value;
    if (v.isPlaying) {
      await c.pause();
    } else {
      // Played to the end without looping: start over.
      if (v.position >= v.duration) await c.seekTo(Duration.zero);
      unawaited(NowPlaying.instance.pause());
      await c.play();
    }
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    final video = _failed
        ? const Center(
            child: Text(
              'Не удалось открыть видео',
              style: TextStyle(color: Colors.white70),
            ),
          )
        : !ready
        ? const Center(child: CircularProgressIndicator())
        : Center(
            child: AspectRatio(
              aspectRatio: c.value.aspectRatio,
              child: VideoPlayer(c),
            ),
          );
    return Stack(
      children: [
        ZoomablePhoto(
          attachmentId: widget.attachment.id,
          onZoom: widget.onZoom,
          onClose: widget.onClose,
          onTap: () => setState(() => _controls = !_controls),
          onDoubleTapAt: ready ? _doubleTapAt : null,
          onHoldStart: ready ? () => _hold(true) : null,
          onHoldEnd: ready ? () => _hold(false) : null,
          child: video,
        ),
        if (_skip != null || _fast)
          Align(
            alignment: _fast
                ? Alignment.topCenter
                : Alignment(_skip!.startsWith('−') ? -0.6 : 0.6, 0),
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  _fast ? '2× ▶▶' : _skip!,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          ),
        if (ready && _controls)
          Positioned(left: 0, right: 0, bottom: 0, child: _bar(c)),
      ],
    );
  }

  Widget _bar(VideoPlayerController c) {
    final v = c.value;
    final max = v.duration.inMilliseconds.toDouble();
    const white = TextStyle(color: Colors.white, fontSize: 12);
    return Container(
      color: Colors.black54,
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (max > 0)
              Slider(
                key: const Key('videoSeek'),
                value: v.position.inMilliseconds.clamp(0, max).toDouble(),
                max: max,
                onChanged: (x) => c.seekTo(Duration(milliseconds: x.round())),
              ),
            Row(
              children: [
                IconButton(
                  key: const Key('videoPlay'),
                  icon: Icon(
                    v.isPlaying ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                    size: 30,
                  ),
                  onPressed: _playPause,
                ),
                Text('${_fmt(v.position)} / ${_fmt(v.duration)}', style: white),
                const Spacer(),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SpeedButton(
                  key: const Key('videoSpeed'),
                  rate: widget.rate,
                  color: Colors.white,
                  onChanged: widget.onRate,
                ),
                if (widget.onFrame != null)
                  IconButton(
                    key: const Key('videoFrame'),
                    tooltip: 'Кадр в фото заметки',
                    icon: const Icon(
                      Icons.photo_camera_outlined,
                      color: Colors.white,
                    ),
                    onPressed: _frame,
                  ),
                if (widget.onNext != null)
                  IconButton(
                    key: const Key('videoNext'),
                    tooltip: 'Следующее само',
                    icon: Icon(
                      Icons.playlist_play,
                      color: widget.next ? NColors.yellow : Colors.white54,
                    ),
                    onPressed: () => widget.onNext!(!widget.next),
                  ),
                IconButton(
                  key: const Key('videoLoop'),
                  tooltip: 'По кругу',
                  icon: Icon(
                    Icons.repeat,
                    color: widget.loop ? NColors.yellow : Colors.white54,
                  ),
                  onPressed: () => widget.onLoop(!widget.loop),
                ),
                IconButton(
                  key: const Key('videoMute'),
                  tooltip: widget.muted ? 'Включить звук' : 'Без звука',
                  icon: Icon(
                    widget.muted ? Icons.volume_off : Icons.volume_up,
                    color: Colors.white,
                  ),
                  onPressed: () => widget.onMuted(!widget.muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
