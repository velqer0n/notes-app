import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../theme.dart';
import 'attachments_view.dart';

/// A video in a grid: its first frame (or a film icon) with a play mark.
class VideoThumb extends StatefulWidget {
  final Attachment attachment;
  const VideoThumb({super.key, required this.attachment});

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  VideoPlayerController? _c;
  bool _failed = false;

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
      setState(() => _c = c);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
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
        const Center(
          child: Icon(Icons.play_circle, color: Colors.white70, size: 40),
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
                _fmt(c.value.duration),
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }
}

/// Videos full screen, swiped like photos. Each one plays at once, round
/// and round like a gif, with sound; speed, pause, seek and zoom below.
class VideoViewer extends StatefulWidget {
  final Node node;
  final List<Attachment> videos;
  final int initial;
  const VideoViewer({
    super.key,
    required this.node,
    required this.videos,
    required this.initial,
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

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.videos[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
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
          onRate: (r) => setState(() => _rate = r),
          onMuted: (m) => setState(() => _muted = m),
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
  final ValueChanged<double> onRate;
  final ValueChanged<bool> onMuted;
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
  });

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _c;
  bool _failed = false;
  bool _loop = true;
  bool _controls = true;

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
      await c.setLooping(_loop);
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
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    final c = _c;
    if (c == null) return;
    if (old.active != widget.active) {
      widget.active ? c.play() : c.pause();
    }
    if (old.rate != widget.rate) c.setPlaybackSpeed(widget.rate);
    if (old.muted != widget.muted) c.setVolume(widget.muted ? 0 : 1);
  }

  @override
  void dispose() {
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
          child: video,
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
                SpeedButton(
                  key: const Key('videoSpeed'),
                  rate: widget.rate,
                  color: Colors.white,
                  onChanged: widget.onRate,
                ),
                IconButton(
                  key: const Key('videoLoop'),
                  tooltip: 'По кругу',
                  icon: Icon(
                    Icons.repeat,
                    color: _loop ? NColors.yellow : Colors.white54,
                  ),
                  onPressed: () {
                    setState(() => _loop = !_loop);
                    c.setLooping(_loop);
                  },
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
