import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../part_lock.dart';
import '../../core/crypto.dart';
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/subtitles.dart';
import '../../data/vault.dart';
import '../files/subtitles_sheet.dart';
import '../../services/platform_services.dart';
import '../theme.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../media_add.dart' show editCaption;
import '../navigation.dart' show editFileTags, openNode;
import 'attachments_view.dart';
import 'media_notes.dart' show openNotesWith;
import 'now_playing.dart';
import '../../editor/sound_editor_screen.dart' show revertFile;
import '../../editor/video_editor_screen.dart';
import '../video_shrink.dart' show openShrink;
import '../manga/comic_words_ui.dart' show keepMadePicture, photoWords;
import '../ocr.dart' show ocrFile;
import '../who/photo_search.dart' show openPhotoSearch;
import 'media_gallery.dart' show pickAlbumFor;
import '../ages/age_gate.dart';

/// A video in a grid: its first frame (or a film icon), its name and
/// length. The round button in the middle plays it right there, with
/// sound; a tap elsewhere opens it full screen.
class VideoThumb extends StatefulWidget {
  final Attachment attachment;

  /// Adds a button in the corner that opens it full screen.
  final VoidCallback? onOpen;
  const VideoThumb({super.key, required this.attachment, this.onOpen});

  /// Opening a video full screen stops the one playing in the note.
  static void pauseInNote() => _VideoThumbState._playing?._c?.pause();

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  VideoPlayerController? _c;

  /// The one playing in a note: starting another pauses it.
  static _VideoThumbState? _playing;

  bool _loading = false;
  Duration? _length;

  /// Only once it is asked to play: a note with thirty videos unpacked all
  /// of them just to show their first frames.
  Future<void> _load() async {
    final a = widget.attachment;
    setState(() => _loading = true);
    try {
      final f = await decryptToTemp(context, a);
      final c = VideoPlayerController.file(f);
      await c.initialize();
      // Gone, or another file stands here meanwhile.
      if (!mounted || !identical(a, widget.attachment)) {
        return await c.dispose();
      }
      c.addListener(_tick);
      setState(() => _c = c);
    } catch (_) {
      if (mounted) showSnack(context, 'Не удалось открыть видео');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(VideoThumb old) {
    super.didUpdateWidget(old);
    final a = widget.attachment, b = old.attachment;
    if (a.id == b.id && a.size == b.size) return;
    // Another file in its place: it was edited.
    _c?.removeListener(_tick);
    unawaited(_c?.dispose());
    _c = null;
    _length = null;
  }

  Future<void> _toggle() async {
    if (_loading) return;
    if (_c == null) await _load();
    final c = _c;
    if (c == null || !mounted) return;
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
    if (ageOut(context, widget.attachment.id)) return const AgeCover();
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
              : VideoStill(
                  attachment: widget.attachment,
                  named: false,
                  onLength: (d) {
                    if (d != _length) setState(() => _length = d);
                  },
                ),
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
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: _loading
                  ? const SizedBox(
                      width: 40,
                      height: 40,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : Icon(
                      playing ? Icons.pause_circle : Icons.play_circle,
                      color: playing ? Colors.white38 : Colors.white70,
                      size: 40,
                    ),
            ),
          ),
        ),
        if (widget.onOpen != null)
          Positioned(
            right: 0,
            top: 0,
            child: GestureDetector(
              key: Key('videoOpen_${widget.attachment.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              child: const Padding(
                padding: EdgeInsets.fromLTRB(14, 6, 6, 14),
                child: Icon(
                  Icons.fullscreen,
                  color: Colors.white,
                  size: 24,
                  shadows: [Shadow(blurRadius: 4)],
                ),
              ),
            ),
          ),
        if (ready || _length != null)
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
                    : _fmt(ready ? c.value.duration : _length!),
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

/// The preview of a video: a small picture and how long it plays.
class Still {
  final Uint8List jpg;
  final Duration length;
  const Still(this.jpg, this.length);

  /// Four bytes of milliseconds, then the picture.
  factory Still.fromBytes(Uint8List b) => Still(
    Uint8List.sublistView(b, 4),
    Duration(milliseconds: ByteData.sublistView(b, 0, 4).getUint32(0)),
  );
  Uint8List toBytes() {
    final head = ByteData(4)..setUint32(0, length.inMilliseconds);
    return (BytesBuilder()
          ..add(head.buffer.asUint8List())
          ..add(jpg))
        .takeBytes();
  }
}

class _Ask {
  final Vault vault;
  final PlatformServices services;
  final Attachment a;
  final wanted = <bool Function()?>[];
  final done = Completer<Still?>();
  _Ask(this.vault, this.services, this.a);

  bool get live => !vault.isDisposed && wanted.any((f) => f == null || f());
}

/// Makes and keeps the previews of videos. Two at a time, those on the
/// screen first: a gallery asks for a hundred at once.
class VideoStills {
  VideoStills._();
  static final _made = <String, Still>{};

  /// No frame could be taken: not tried again until the app is restarted.
  static final _bad = <String>{};

  /// Asked for by tiles, in their order; by [markOf].
  static final _asked = <String, _Ask>{};
  static final _going = <String, _Ask>{};

  /// The other videos of the album looked at: made while nothing is asked.
  static List<Attachment> _rest = const [];
  static (Vault, PlatformServices, bool Function())? _restOf;

  /// An edited video, or another frame chosen for it, is another picture.
  static String markOf(Attachment a) => '${a.id}_${a.size}_${a.still ?? ''}';

  static Still? ready(Attachment a) => _made[markOf(a)];

  /// Locked: nothing of the notes stays in memory.
  static void forget() {
    _made.clear();
    _bad.clear();
    _rest = const [];
    _restOf = null;
  }

  static void _keep(String mark, Still s) {
    if (_made.length > 300) _made.remove(_made.keys.first);
    _made[mark] = s;
  }

  /// [wanted] is asked when its turn comes: a tile scrolled away long ago
  /// does not hold up those on the screen.
  static Future<Still?> of(
    Vault vault,
    PlatformServices services,
    Attachment a, {
    bool Function()? wanted,
  }) async {
    final mark = markOf(a);
    if (_made[mark] case final s?) return s;
    if (_bad.contains(mark) || !a.hasBlob) return null;
    if (await _kept(vault, a) case final s?) return s;
    final ask = _going[mark] ?? (_asked[mark] ??= _Ask(vault, services, a));
    ask.wanted.add(wanted);
    _next();
    return ask.done.future;
  }

  /// [videos] of the album on the screen get theirs too, one after another,
  /// while [open] says it is still looked at.
  static void fill(
    Vault vault,
    PlatformServices services,
    Iterable<Attachment> videos,
    bool Function() open,
  ) {
    _rest = [...videos];
    _restOf = (vault, services, open);
    _next();
  }

  static Future<Still?> _kept(Vault vault, Attachment a) async {
    final mark = markOf(a);
    final b = await vault.readStill(a.id, mark);
    if (b == null || b.length <= 4) return null;
    final s = Still.fromBytes(b);
    if (!vault.isDisposed) _keep(mark, s);
    return s;
  }

  static void _next() {
    while (_going.length < 2 && _asked.isNotEmpty) {
      final mark = _asked.keys.first;
      _run(mark, _asked.remove(mark)!);
    }
    if (_going.isNotEmpty) return;
    final of = _restOf;
    if (of == null) return;
    final (vault, services, open) = of;
    while (_rest.isNotEmpty) {
      if (vault.isDisposed || !open()) {
        _rest = const [];
        _restOf = null;
        return;
      }
      final a = _rest.removeAt(0);
      final mark = markOf(a);
      if (!a.hasBlob ||
          _made.containsKey(mark) ||
          _bad.contains(mark) ||
          vault.store.stillFile(a.id).existsSync()) {
        continue;
      }
      return _run(mark, _Ask(vault, services, a)..wanted.add(open));
    }
  }

  static void _run(String mark, _Ask ask) {
    _going[mark] = ask;
    unawaited(() async {
      Still? s;
      try {
        s = _made[mark] ?? (ask.live ? await _make(ask) : null);
      } catch (_) {
        // No room, or locked meanwhile: tried again when it is shown next.
      }
      _going.remove(mark);
      ask.done.complete(s);
      _next();
    }());
  }

  static Future<Still?> _make(_Ask ask) async {
    final a = ask.a, vault = ask.vault;
    final dir = await ask.services.tempDir();
    final src = File('${dir.path}/${markOf(a)}_still_src');
    try {
      if (await _head(vault, a, src)) {
        final s = await take(vault, ask.services, a, src, part: true);
        if (s != null) return s;
      }
      await vault.exportAttachment(a.id, src);
      return await take(vault, ask.services, a, src);
    } finally {
      // The video only lent its frame.
      if (await src.exists()) await src.delete();
    }
  }

  /// How much of a video is enough for a frame near its beginning, in the
  /// 1 MiB pieces it is kept in.
  static const _enough = 8;

  /// The beginning of a big video alone, when its table of contents stands
  /// there: ten times quicker than all of it. False: the whole is needed.
  static Future<bool> _head(Vault vault, Attachment a, File out) async {
    const piece = Cipher.chunkSize;
    if (a.size <= _enough * piece || (a.still ?? 0) > 2000) return false;
    final from = vault.store.attachmentFile(a.id);
    if (!await from.exists()) return false;
    final first = await vault.cipher.decryptChunkAt(from, 0);
    final end = contentsEnd(first);
    if (end == null || end > (_enough ~/ 2) * piece) return false;
    final to = await out.open(mode: FileMode.write);
    try {
      await to.writeFrom(first);
      for (var i = 1; i < _enough; i++) {
        await to.writeFrom(await vault.cipher.decryptChunkAt(from, i));
      }
    } finally {
      await to.close();
    }
    return true;
  }

  /// Where the table of contents (moov) of an mp4 ends, when it comes
  /// before the pictures and sound; null when it does not.
  @visibleForTesting
  static int? contentsEnd(Uint8List b) {
    final d = ByteData.sublistView(b);
    var at = 0;
    while (at + 8 <= b.length) {
      final size = d.getUint32(at);
      final type = String.fromCharCodes(b, at + 4, at + 8);
      if (size < 8 || type == 'mdat') return null;
      if (type == 'moov') return at + size;
      at += size;
    }
    return null;
  }

  /// The preview of [a] out of [plain], the same video not encrypted.
  static Future<Still?> take(
    Vault vault,
    PlatformServices services,
    Attachment a,
    File plain, {
    bool part = false,
  }) async {
    final mark = markOf(a);
    final dir = await services.tempDir();
    final out = File('${dir.path}/${mark}_still.jpg');
    try {
      Future<bool> at(int ms) => services.videoFrame(
        plain.path,
        Duration(milliseconds: ms),
        out,
        side: 480,
      );
      // One shorter than a second has only its beginning.
      final ok = await at(a.still ?? 1000) || !part && await at(0);
      if (!ok) {
        if (!part) _bad.add(mark);
        return null;
      }
      final info = await services.videoInfo(plain.path);
      if (part && info == null) return null;
      final s = Still(
        await out.readAsBytes(),
        Duration(microseconds: info?.us ?? 0),
      );
      if (vault.isDisposed) return null;
      await vault.writeStill(a.id, mark, s.toBytes());
      _keep(mark, s);
      return s;
    } finally {
      if (await out.exists()) await out.delete();
    }
  }
}

/// A video as a still picture in a big grid.
class VideoStill extends StatefulWidget {
  final Attachment attachment;

  /// Told once how long it plays.
  final ValueChanged<Duration>? onLength;

  /// Without a picture its name stands in its place; false where the name
  /// and the button are drawn over it anyway.
  final bool named;
  const VideoStill({
    super.key,
    required this.attachment,
    this.onLength,
    this.named = true,
  });

  @override
  State<VideoStill> createState() => _VideoStillState();
}

class _VideoStillState extends State<VideoStill> {
  String? _mark;
  Still? _still;

  void _got(Still s) {
    final f = widget.onLength;
    if (f == null || s.length == Duration.zero) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) f(s.length);
    });
  }

  void _look() {
    final a = widget.attachment;
    final mark = VideoStills.markOf(a);
    if (mark == _mark) return;
    _mark = mark;
    _still = VideoStills.ready(a);
    if (_still case final s?) return _got(s);
    bool mine() => mounted && _mark == mark;
    unawaited(
      VideoStills.of(context.vault, context.services, a, wanted: mine).then((
        s,
      ) {
        if (s == null || !mine()) return;
        setState(() => _still = s);
        _got(s);
      }, onError: (_) {}),
    );
  }

  /// No picture yet: what it is called says what is inside.
  Widget _named() => LayoutBuilder(
    builder: (_, box) {
      final icon = Icon(Icons.movie, color: NColors.textDim, size: 28);
      if (box.maxWidth < 90 || box.maxHeight < 90) return icon;
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 26, 6, 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            icon,
            const SizedBox(height: 4),
            Flexible(
              child: Text(
                widget.attachment.name.replaceFirst(RegExp(r'\.\w{2,4}$'), ''),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim, fontSize: 11),
              ),
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    if (ageOut(context, widget.attachment.id)) return const AgeCover();
    _look();
    final s = _still;
    return s == null
        ? (widget.named ? _named() : const SizedBox.expand())
        : Image.memory(s.jpg, fit: BoxFit.cover, gaplessPlayback: true);
  }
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

/// What comes after a video ends.
enum VideoRepeat { off, one, all }

class _VideoViewerState extends State<VideoViewer> {
  late final _page = PageController(initialPage: _index);
  late int _index = widget.initial;
  late final _videos = [...widget.videos];
  late final _owners = widget.owners == null ? null : [...widget.owners!];
  bool _zoomed = false;

  /// The editor is open: nothing plays under it.
  bool _editing = false;

  /// Speed and sound carry over to the next video.
  double _rate = 1;
  bool _muted = false;

  /// Kept while the app is open: a clip plays once and stops (not round
  /// like a gif), and when it ends the next one of the note starts.
  static VideoRepeat _repeat = VideoRepeat.off;
  static bool _next = true;
  static bool _shuffle = false;

  /// Turned sideways by the button, not by the phone.
  bool _turned = false;
  bool _landscape = false;
  final _rnd = math.Random();
  bool _noted = false;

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
    if (!_noted) {
      _noted = true;
      final here = _videos[_index].id;
      for (var i = _videos.length - 1; i >= 0; i--) {
        if (!ageOut(context, _videos[i].id)) continue;
        _videos.removeAt(i);
        _owners?.removeAt(i);
      }
      final at = _videos.indexWhere((a) => a.id == here);
      _index = at < 0 ? 0 : at;
      if (_videos.isNotEmpty) {
        addRecent(
          context.vault,
          _owners?[_index] ?? widget.node,
          file: _videos[_index].id,
        );
      }
    }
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
    if (_turned) unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  void _turn() {
    _turned = true;
    unawaited(
      SystemChrome.setPreferredOrientations(
        _landscape
            ? const [DeviceOrientation.portraitUp]
            : const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ],
      ),
    );
  }

  void _go(int i) {
    if (i < 0 || i >= _videos.length || i == _index) return;
    unawaited(
      (i - _index).abs() == 1
          ? _page.animateToPage(
              i,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            )
          : Future.sync(() => _page.jumpToPage(i)),
    );
  }

  void _skip(int dir) {
    final n = _videos.length;
    if (_shuffle && n > 2) {
      var i = _index;
      while (i == _index) {
        i = _rnd.nextInt(n);
      }
      return _go(i);
    }
    final i = _index + dir;
    if (i >= 0 && i < n) return _go(i);
    if (_repeat == VideoRepeat.all) _go((i + n) % n);
  }

  void _ended(int i) {
    if (i != _index || _videos.length < 2) return;
    if (!_next && _repeat != VideoRepeat.all) return;
    _skip(1);
  }

  Node get _owner => _owners?[_index] ?? widget.node;

  Future<void> _edit() async {
    final n = _owner;
    setState(() => _editing = true);
    final r = await editVideo(context, n, _videos[_index]);
    if (!mounted) return;
    setState(() {
      _editing = false;
      _zoomed = false;
      if (r == null) return;
      if (r.fresh) {
        _videos.insert(_index + 1, r.file);
        _owners?.insert(_index + 1, n);
      } else {
        _videos[_index] = r.file;
      }
    });
    if (r == null || !r.fresh) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _page.jumpToPage(_index + 1);
    });
  }

  Future<void> _revert() async {
    final was = await revertFile(context.vault, _videos[_index]);
    if (was != null && mounted) setState(() => _videos[_index] = was);
  }

  /// The frame seen now stands for the video in the gallery.
  Future<void> _cover(Duration at) async {
    final a = _videos[_index]..still = at.inMilliseconds;
    final vault = context.vault;
    for (final n in vault.notesWith(a.id)) {
      for (final x in n.attachments) {
        if (x.id == a.id) x.still = a.still;
      }
      await vault.save(n, touch: false);
    }
    if (mounted) showSnack(context, 'Этот кадр теперь обложка видео');
  }

  Future<void> _addFrame(File f) async {
    final vault = context.vault;
    await vault.addFileAttachment(
      _owner,
      f,
      kind: AttachmentKind.image,
      name: 'Кадр.jpg',
    );
    if (mounted) showSnack(context, 'Кадр добавлен в фото заметки');
  }

  Future<void> _save(File f, AttachmentKind kind, String name) async {
    final vault = context.vault;
    await vault.addFileAttachment(_owner, f, kind: kind, name: name);
    if (!mounted) return;
    showSnack(
      context,
      kind == AttachmentKind.audio
          ? 'Звук добавлен в заметку рядом с видео'
          : 'Кусок добавлен в заметку',
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _videos[_index];
    // In the small window over other apps only the picture is left.
    final tiny = MediaQuery.sizeOf(context).shortestSide < 260;
    final many = _videos.length > 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _landscape || tiny
          ? null
          : AppBar(
              backgroundColor: Colors.black,
              titleSpacing: 0,
              title: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${_index + 1} / ${_videos.length}'),
              ),
              actions: [
                FavoriteButton(attachment: a),
                MediaNotesButton(
                  attachment: a,
                  // Deleted in the note it was opened from.
                  onDone: () {
                    if (context.mounted &&
                        context.vault.notesWith(a.id).isEmpty) {
                      Navigator.pop(context);
                    }
                  },
                ),
                IconButton(
                  key: const Key('videoEdit'),
                  tooltip: 'Изменить видео',
                  icon: const Icon(Icons.content_cut),
                  onPressed: _edit,
                ),
                if (a.orig != null)
                  IconButton(
                    key: const Key('videoRevert'),
                    tooltip: 'Вернуть оригинал',
                    icon: const Icon(Icons.restore),
                    onPressed: _revert,
                  ),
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
      body: PinchArea(
        child: PageView.builder(
          key: const Key('videoPages'),
          controller: _page,
          physics: _zoomed || tiny
              ? const NeverScrollableScrollPhysics()
              : null,
          itemCount: _videos.length,
          onPageChanged: (i) => setState(() {
            _index = i;
            _zoomed = false;
          }),
          itemBuilder: (c, i) => _editing
              ? const SizedBox()
              : VideoPage(
                  key: ValueKey('${_videos[i].id}_${_videos[i].size}'),
                  attachment: _videos[i],
                  active: i == _index,
                  rate: _rate,
                  muted: _muted,
                  loop: _repeat == VideoRepeat.one,
                  repeat: _repeat,
                  shuffle: _shuffle,
                  next: _next && many,
                  tiny: tiny,
                  onRate: (r) => setState(() => _rate = r),
                  onMuted: (m) => setState(() => _muted = m),
                  onRepeat: (v) => setState(() => _repeat = v),
                  onShuffle: many ? (v) => setState(() => _shuffle = v) : null,
                  onNext: many ? (v) => setState(() => _next = v) : null,
                  onSkip: many ? _skip : null,
                  onTurn: _turn,
                  onEnded: () => _ended(i),
                  onFrame: _addFrame,
                  onCover: _cover,
                  onSave: _save,
                  onZoom: (z) {
                    if (i != _index || z == _zoomed) return;
                    setState(() => _zoomed = z);
                    if (z) keepPage(_page, _index);
                  },
                  onClose: () => Navigator.maybePop(context),
                ),
        ),
      ),
    );
  }
}

/// One video full screen with its controls.
class VideoPage extends StatefulWidget {
  final Attachment attachment;

  /// The page on screen: the others are paused.
  final bool active;
  final double rate;
  final bool muted;
  final bool loop;
  final VideoRepeat repeat;
  final bool shuffle;

  /// The next video starts when this one ends.
  final bool next;

  /// Shown in the small window over other apps: no controls.
  final bool tiny;
  final ValueChanged<double> onRate;
  final ValueChanged<bool> onMuted;
  final ValueChanged<VideoRepeat>? onRepeat;

  /// Null with a single video: nothing comes next.
  final ValueChanged<bool>? onNext;
  final ValueChanged<bool>? onShuffle;
  final ValueChanged<int>? onSkip;
  final VoidCallback? onTurn;
  final VoidCallback? onEnded;

  /// The paused frame, saved as a picture, to add to the note.
  final Future<void> Function(File)? onFrame;

  /// The frame seen now becomes the cover of the video.
  final Future<void> Function(Duration)? onCover;

  /// A piece or the sound of the video, to add to the note.
  final Future<void> Function(File, AttachmentKind, String)? onSave;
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
    this.repeat = VideoRepeat.off,
    this.shuffle = false,
    this.next = false,
    this.tiny = false,
    this.onRepeat,
    this.onNext,
    this.onShuffle,
    this.onSkip,
    this.onTurn,
    this.onEnded,
    this.onFrame,
    this.onCover,
    this.onSave,
  });

  @override
  State<VideoPage> createState() => _VideoPageState();
}

/// How the picture fills the screen.
enum VideoFit {
  contain('Вписать', Icons.fit_screen, BoxFit.contain),
  cover('Заполнить', Icons.crop_free, BoxFit.cover),
  fill('Растянуть', Icons.aspect_ratio, BoxFit.fill);

  final String label;
  final IconData icon;
  final BoxFit fit;
  const VideoFit(this.label, this.icon, this.fit);
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _c;
  String? _path;
  bool _failed = false;
  bool _controls = true;
  bool _endSeen = false;
  late Vault _vault;
  late PlatformServices _services;

  /// Held down: twice as fast until let go.
  bool _fast = false;

  /// "−10 с" / "+10 с" for a moment after a double tap at a side.
  String? _skip;
  Timer? _skipTimer;

  /// Locked: no buttons and no gestures until the lock is tapped.
  bool _locked = false;
  bool _lockShown = false;
  Timer? _lockTimer;

  static VideoFit _fit = VideoFit.contain;

  /// The piece played round and round, A to B.
  Duration? _a, _b;

  /// Seek bar dragged: the time shown large.
  Duration? _scrub;

  /// A word from the player over the picture, not over its buttons.
  String? _say;
  (String, VoidCallback)? _sayAction;
  Timer? _sayTimer;

  void _tell(String text, {(String, VoidCallback)? action, int seconds = 3}) {
    _sayTimer?.cancel();
    setState(() {
      _say = text;
      _sayAction = action;
    });
    _sayTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _say = _sayAction = null);
    });
  }

  /// Swipes: left side brightness, right side sound.
  double? _bright;
  double _volume = 1;
  String? _swipeSide;
  String? _swipeLabel;

  /// The screen must not sleep while a video is actually playing.
  bool _screenOn = false;
  void _keepScreenOn(bool on) {
    if (on == _screenOn) return;
    _screenOn = on;
    unawaited(_services.keepScreenOn(on));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
    _services = context.services;
    if (_c == null && !_failed) unawaited(_load());
  }

  String get _id => widget.attachment.id;
  List<int> get _marks => _vault.media.marks[_id] ?? const [];

  /// What is said, from the subtitles lying by the video.
  List<Cue> _cues = const [];
  Duration _shift = Duration.zero;
  Node? get _note {
    final all = _vault.notesWith(_id);
    return all
            .where((n) => subtitlesOf(n, widget.attachment) != null)
            .firstOrNull ??
        all.firstOrNull;
  }

  Future<List<Cue>> _loadCues() async {
    final n = _note;
    final l = n == null
        ? const <Cue>[]
        : await readSubtitles(context, n, widget.attachment);
    if (mounted) setState(() => _cues = l);
    return l;
  }

  Future<void> _subtitles() async {
    final n = _note, c = _c;
    if (n == null || c == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SubtitlesSheet(
        node: n,
        video: widget.attachment,
        cues: _cues,
        shift: _shift,
        at: c.value.position,
        onShift: (d) => setState(() => _shift = d),
        onGo: (d) => unawaited(c.seekTo(d)),
        onChanged: _loadCues,
      ),
    );
  }

  Future<void> _load() async {
    unawaited(_loadCues());
    try {
      final f = await decryptToTemp(context, widget.attachment);
      final c = VideoPlayerController.file(f);
      await c.initialize();
      if (!mounted) return await c.dispose();
      _path = f.path;
      await c.setLooping(widget.loop);
      await c.setPlaybackSpeed(widget.rate);
      await c.setVolume(widget.muted ? 0 : _volume);
      // A long video goes on where it was left.
      final at = _vault.media.resume[_id];
      if (at != null && at > 0 && at < c.value.duration.inMilliseconds) {
        await c.seekTo(Duration(milliseconds: at));
      }
      // Swiped away meanwhile: nobody else would let go of the player.
      if (!mounted) return await c.dispose();
      c.addListener(_tick);
      setState(() => _c = c);
      if (at != null && at > 0) {
        _tell(
          'Продолжено с ${_fmt(Duration(milliseconds: at))}',
          action: ('С НАЧАЛА', () => unawaited(c.seekTo(Duration.zero))),
          seconds: 6,
        );
      }
      if (widget.active) await c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _tick() {
    if (!mounted) return;
    final c = _c!;
    final v = c.value;
    final a = _a, b = _b;
    if (a != null && b != null && v.isPlaying && v.position >= b) {
      unawaited(c.seekTo(a));
    }
    final end =
        v.duration > Duration.zero && !v.isPlaying && v.position >= v.duration;
    if (end && !_endSeen && widget.active && !widget.loop) {
      widget.onEnded?.call();
    }
    _endSeen = end;
    _keepScreenOn(v.isPlaying);
    setState(() {});
  }

  /// Keeps where a long video was left; a short clip starts over anyway.
  void _remember() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    final d = c.value.duration, p = c.value.position;
    final keep =
        d > const Duration(minutes: 2) &&
        p > const Duration(seconds: 10) &&
        p < d - const Duration(seconds: 10);
    final was = _vault.media.resume[_id];
    if (keep) {
      if (was != null && (was - p.inMilliseconds).abs() < 2000) return;
      _vault.media.resume[_id] = p.inMilliseconds;
    } else {
      if (was == null) return;
      _vault.media.resume.remove(_id);
    }
    unawaited(_vault.saveMedia());
  }

  void _seekBy(Duration by) {
    final c = _c;
    if (c == null) return;
    final v = c.value;
    var to = v.position + by;
    if (to < Duration.zero) to = Duration.zero;
    if (to > v.duration) to = v.duration;
    unawaited(c.seekTo(to));
  }

  /// The last place asked for while the player still goes to one before.
  Duration? _wanted;
  bool _seeking = false;

  /// A finger asks for sixty places a second, and the player goes to each of
  /// them slower than that: only the last one matters.
  Future<void> _seekSoon(Duration to) async {
    _wanted = to;
    if (_seeking) return;
    _seeking = true;
    try {
      while (mounted && _wanted != null) {
        final d = _wanted!;
        _wanted = null;
        await _c?.seekTo(d);
      }
    } finally {
      _seeking = false;
      // Not before: the slider would jump back for a moment.
      if (mounted && _scrubDone) {
        setState(() {
          _scrub = null;
          _scrubDone = false;
        });
      }
    }
  }

  bool _scrubDone = false;
  void _scrubEnd() {
    if (_seeking) {
      _scrubDone = true;
    } else {
      setState(() => _scrub = null);
    }
  }

  /// The finger goes across the picture: the whole width is a minute and a
  /// half, or the whole video if it is shorter.
  void _across(DragUpdateDetails d) {
    final v = _c?.value;
    if (v == null) return;
    final all = v.duration.inMilliseconds;
    final width = context.size?.width ?? 400;
    final at =
        (_scrub ?? v.position).inMilliseconds +
        d.delta.dx / width * math.min(all, 90000);
    final to = Duration(milliseconds: at.round().clamp(0, all));
    _scrubDone = false;
    setState(() => _scrub = to);
    unawaited(_seekSoon(to));
  }

  bool _doubleTapAt(double across) {
    if (_c == null || _locked || (across > 0.35 && across < 0.65)) {
      return false;
    }
    final back = across <= 0.35;
    _seekBy(Duration(seconds: back ? -10 : 10));
    _skipTimer?.cancel();
    setState(() => _skip = back ? '−10 с' : '+10 с');
    _skipTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _skip = null);
    });
    return true;
  }

  void _hold(bool down) {
    final c = _c;
    if (c == null || _locked) return;
    setState(() => _fast = down);
    unawaited(c.setPlaybackSpeed(down ? 2 : widget.rate));
  }

  void _tap() {
    if (!_locked) return setState(() => _controls = !_controls);
    _lockTimer?.cancel();
    setState(() => _lockShown = true);
    _lockTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _lockShown = false);
    });
  }

  /// Two fingers on the video or zoomed in: a drag is not the volume.
  bool _pinched = false;

  Future<void> _swipeStart(DragStartDetails d) async {
    final w = context.size?.width ?? 1;
    _swipeSide = d.localPosition.dx < w / 2 ? 'bright' : 'sound';
    if (_swipeSide == 'bright') _bright ??= await _services.brightness();
  }

  void _swipe(DragUpdateDetails d) {
    final h = context.size?.height ?? 600;
    // A full screen height goes from none to all.
    final by = -d.delta.dy / (h * 0.7);
    if (_swipeSide == 'bright') {
      final b = ((_bright ?? 0.5) + by).clamp(0.01, 1.0);
      _bright = b;
      unawaited(_services.setBrightness(b));
      setState(() => _swipeLabel = '☀ ${(b * 100).round()}%');
    } else if (_swipeSide == 'sound') {
      _volume = (_volume + by).clamp(0.0, 1.0);
      if (widget.muted && _volume > 0) widget.onMuted(false);
      unawaited(_c?.setVolume(_volume));
      setState(() => _swipeLabel = '🔊 ${(_volume * 100).round()}%');
    }
  }

  void _swipeEnd(DragEndDetails _) {
    _swipeSide = null;
    Timer(const Duration(milliseconds: 600), () {
      if (mounted && _swipeSide == null) setState(() => _swipeLabel = null);
    });
  }

  Future<void> _frame() async {
    final save = widget.onFrame;
    if (save == null) return;
    final out = await _shot();
    if (out != null) await save(out);
  }

  /// What is seen now, as a picture beside the vault: whoever takes it
  /// deletes it.
  Future<File?> _shot() async {
    final c = _c;
    final path = _path;
    if (c == null || path == null) return null;
    await c.pause();
    final dir = await _services.tempDir();
    final out = File(
      '${dir.path}/frame_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    final ok = await _services.videoFrame(path, c.value.position, out);
    if (!mounted) {
      if (await out.exists()) await out.delete();
      return null;
    }
    if (!ok) {
      showSnack(context, 'Не удалось взять кадр');
      return null;
    }
    return out;
  }

  /// The words or the likes of what is seen now.
  Future<void> _ofFrame(String what) async {
    final f = await _shot();
    if (f == null) return;
    try {
      final n = _note;
      if (!mounted) return;
      if (what == 'ocr' && n != null) return await ocrFile(context, n, f);
      final b = await f.readAsBytes();
      if (!mounted) return;
      if (what == 'like') return await openPhotoSearch(context, b);
      final v = _vault, s = _services;
      await photoWords(
        context,
        () async => b,
        onPicture: n == null
            ? null
            : (png) async {
                await keepMadePicture(v, s, n, png, 'Кадр $_base, перевод.png');
                Toasts.instance.show(
                  'Кадр с переводом — в той же заметке, что и видео',
                );
              },
      );
    } finally {
      if (await f.exists()) await f.delete();
    }
  }

  String get _base =>
      widget.attachment.name.replaceFirst(RegExp(r'\.\w+$'), '');

  Future<void> _sound() async {
    final path = _path, save = widget.onSave;
    if (path == null || save == null) return;
    _tell('Достаю звук…');
    final dir = await _services.tempDir();
    final out = File('${dir.path}/${_id}_sound.m4a');
    final r = await _services.videoAudio(path, out);
    if (!mounted) return;
    if (r != 'ok') {
      return showSnack(
        context,
        r == 'none' ? 'В этом видео нет звука' : 'Не удалось достать звук',
      );
    }
    await save(out, AttachmentKind.audio, '$_base (звук).m4a');
  }

  Future<void> _cut() async {
    final path = _path, save = widget.onSave, a = _a, b = _b;
    if (path == null || save == null || a == null || b == null) return;
    _tell('Вырезаю кусок…');
    final dir = await _services.tempDir();
    final out = File(
      '${dir.path}/cut_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    final r = await _services.videoCut(path, out, a, b);
    if (!mounted) return;
    if (r != 'ok') return showSnack(context, 'Не удалось вырезать кусок');
    await save(out, AttachmentKind.video, '$_base · ${_fmt(a)}–${_fmt(b)}.mp4');
  }

  void _ab() {
    final c = _c;
    if (c == null) return;
    final p = c.value.position;
    setState(() {
      if (_a == null) {
        _a = p;
      } else if (_b == null && p > _a!) {
        _b = p;
      } else {
        _a = _b = null;
      }
    });
    _tell(
      _a == null
          ? 'Повтор куска выключен'
          : _b == null
          ? 'Начало куска ${_fmt(_a!)} — нажмите ещё раз на его конце'
          : 'Кусок ${_fmt(_a!)}–${_fmt(_b!)} по кругу; «⋮» — сохранить',
    );
  }

  Future<void> _mark() async {
    final c = _c;
    if (c == null) return;
    final ms = c.value.position.inMilliseconds;
    final l = [..._marks];
    // Two taps on one moment are one mark.
    if (l.any((m) => (m - ms).abs() < 1500)) return;
    l
      ..add(ms)
      ..sort();
    _vault.media.marks[_id] = l;
    await _vault.saveMedia();
    _tell('Метка ${_fmt(Duration(milliseconds: ms))}');
    if (mounted) setState(() {});
  }

  Future<void> _marksSheet() async {
    final c = _c;
    if (c == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (s) => StatefulBuilder(
        builder: (s, set) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Метки')),
              if (_marks.isEmpty)
                const ListTile(
                  title: Text('Пока нет: кнопка с флажком ставит метку'),
                ),
              for (final m in _marks)
                ListTile(
                  key: Key('videoMarkAt_$m'),
                  leading: const Icon(Icons.flag_outlined),
                  title: Text(_fmt(Duration(milliseconds: m))),
                  onTap: () {
                    unawaited(c.seekTo(Duration(milliseconds: m)));
                    Navigator.pop(s);
                  },
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () async {
                      _vault.media.marks[_id] = [..._marks]..remove(m);
                      if (_marks.isEmpty) _vault.media.marks.remove(_id);
                      await _vault.saveMedia();
                      set(() {});
                      if (mounted) setState(() {});
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _info() async {
    final n = openNotesWith(_vault, widget.attachment).firstOrNull ?? _note;
    final c = _c;
    if (n == null) return;
    final open = await showFileFacts(context, n, widget.attachment, () async {
      VideoInfo? i;
      if (c != null) {
        try {
          i = await _services.videoInfo(Uri.parse(c.dataSource).toFilePath());
        } catch (_) {
          // What the player knows is shown anyway.
        }
      }
      final v = c?.value;
      final w = i?.width ?? v?.size.width.round() ?? 0;
      final h = i?.height ?? v?.size.height.round() ?? 0;
      return [
        if (v != null && v.duration > Duration.zero)
          (Icons.schedule, 'Длится', _fmt(v.duration)),
        if (w > 0 && h > 0) (Icons.aspect_ratio, 'Кадр', '$w × $h'),
        if (i != null) ...[
          (Icons.speed, 'Кадров', '${i.fps.round()} в секунду'),
          if (i.bits > 0)
            (
              Icons.data_usage,
              'Поток',
              '${(i.bits / 1e6).toStringAsFixed(1).replaceAll('.', ',')} '
                  'Мбит/с',
            ),
          (Icons.volume_up, 'Звук', i.sound ? 'есть' : 'нет'),
        ],
      ];
    });
    if (!open || !mounted) return;
    await c?.pause();
    if (mounted) await openNode(context, n);
  }

  Future<void> _more(String v) async {
    final c = _c;
    switch (v) {
      case 'turn':
        widget.onTurn?.call();
      case 'pip':
        if (c == null) return;
        final s = c.value.size;
        final ok = await _services.enterPip(
          math.max(1, s.width.round()),
          math.max(1, s.height.round()),
        );
        if (!ok && mounted) {
          showSnack(context, 'Этот телефон не умеет мини-окно');
        }
      case 'shrink':
        await c?.pause();
        final n = _note;
        if (n != null && mounted) {
          await openShrink(context, [(n, widget.attachment)]);
        }
      case 'share':
        await c?.pause();
        if (mounted) await shareAttachment(context, widget.attachment);
      case 'album':
        final n = _note;
        if (n != null) await pickAlbumFor(context, [(n, widget.attachment)]);
      case 'tags':
        await editFileTags(context, [widget.attachment]);
      case 'like' || 'words' || 'ocr':
        await _ofFrame(v);
      case 'info':
        await _info();
      case 'subs':
        await _subtitles();
      case 'marks':
        await _marksSheet();
      case 'ab':
        _ab();
      case 'caption':
        await editCaption(context, widget.attachment);
        if (mounted) setState(() {});
      case 'cover':
        if (c != null) await widget.onCover?.call(c.value.position);
      case 'cut':
        await _cut();
      case 'sound':
        await _sound();
    }
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    final c = _c;
    if (c == null) return;
    if (old.active != widget.active) {
      if (widget.active) {
        unawaited(c.play());
      } else {
        unawaited(c.pause());
        _remember();
      }
    }
    if (old.loop != widget.loop) c.setLooping(widget.loop);
    if (old.rate != widget.rate && !_fast) c.setPlaybackSpeed(widget.rate);
    if (old.muted != widget.muted) c.setVolume(widget.muted ? 0 : _volume);
  }

  @override
  void dispose() {
    _remember();
    _keepScreenOn(false);
    if (_bright != null) unawaited(_services.setBrightness(null));
    _skipTimer?.cancel();
    _lockTimer?.cancel();
    _sayTimer?.cancel();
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
      _remember();
    } else {
      // Played to the end without looping: start over.
      if (v.position >= v.duration) await c.seekTo(Duration.zero);
      unawaited(NowPlaying.instance.pause());
      await c.play();
    }
  }

  static String _fmt(Duration d) {
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:$s';
    }
    return '${d.inMinutes}:$s';
  }

  Widget _pill(String text, {double size = 16}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Text(
      text,
      style: TextStyle(color: Colors.white, fontSize: size),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    final video = _failed
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _vault.store.attachmentFile(_id).existsSync()
                    ? 'Не удалось открыть видео'
                    : notHere,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          )
        : !ready
        ? const Center(child: CircularProgressIndicator())
        : SizedBox.expand(
            child: FittedBox(
              fit: _fit.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: c.value.size.width,
                height: c.value.size.height,
                child: VideoPlayer(c),
              ),
            ),
          );
    final bars = ready && _controls && !_locked && !widget.tiny;
    final said = ready && _cues.isNotEmpty && !widget.tiny
        ? saidAt(_cues, _scrub ?? c.value.position, _shift)
        : '';
    return Stack(
      children: [
        GestureDetector(
          onVerticalDragStart: ready && !_locked && !_pinched
              ? _swipeStart
              : null,
          onVerticalDragUpdate: ready && !_locked && !_pinched ? _swipe : null,
          onVerticalDragEnd: ready && !_locked && !_pinched ? _swipeEnd : null,
          child: _AcrossDrag(
            // The sides are left to turn to the next video.
            edge: widget.onSkip == null ? 0 : 0.18,
            onUpdate: ready && !_locked && !_pinched && !widget.tiny
                ? _across
                : null,
            onEnd: _scrubEnd,
            child: ZoomablePhoto(
              attachmentId: _id,
              onZoom: (z) {
                if (z != _pinched) {
                  setState(() {
                    _pinched = z;
                    if (z) _swipeSide = _swipeLabel = null;
                  });
                }
                widget.onZoom(z);
              },
              onClose: widget.onClose,
              onTap: _tap,
              onDoubleTapAt: ready ? _doubleTapAt : null,
              onHoldStart: ready ? () => _hold(true) : null,
              onHoldEnd: ready ? () => _hold(false) : null,
              child: video,
            ),
          ),
        ),
        if (said.isNotEmpty && !bars)
          Positioned(left: 16, right: 16, bottom: 28, child: _saidText(said)),
        if (_skip != null || _fast)
          Align(
            alignment: _fast
                ? Alignment.topCenter
                : Alignment(_skip!.startsWith('−') ? -0.6 : 0.6, 0),
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: _pill(_fast ? '2× ▶▶' : _skip!),
              ),
            ),
          ),
        if (_swipeLabel != null || _scrub != null)
          Align(
            alignment: const Alignment(0, -0.3),
            child: IgnorePointer(
              child: _pill(
                _scrub != null
                    ? '${_fmt(_scrub!)} / ${_fmt(c!.value.duration)}'
                    : _swipeLabel!,
                size: 22,
              ),
            ),
          ),
        if (ready && _a != null && !widget.tiny)
          Positioned(
            top: 8,
            left: 8,
            child: IgnorePointer(
              child: _pill(
                _b == null
                    ? 'A ${_fmt(_a!)} → …'
                    : 'A–B ${_fmt(_a!)}–${_fmt(_b!)}',
                size: 13,
              ),
            ),
          ),
        if (_say != null && !widget.tiny)
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(top: 56),
                child: Container(
                  key: const Key('videoSay'),
                  padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _say!,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      if (_sayAction != null)
                        TextButton(
                          onPressed: () {
                            _sayAction!.$2();
                            setState(() => _say = _sayAction = null);
                          },
                          child: Text(_sayAction!.$1),
                        )
                      else
                        const SizedBox(width: 10, height: 36),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (_locked && _lockShown)
          Center(
            child: IconButton.filled(
              key: const Key('videoUnlock'),
              iconSize: 36,
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.lock_open, color: Colors.white),
              onPressed: () => setState(() {
                _locked = false;
                _lockShown = false;
                _controls = true;
              }),
            ),
          ),
        if (bars) ...[
          Positioned(top: 0, right: 0, child: SafeArea(child: _topBar(c))),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (said.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: _saidText(said),
                  ),
                _bar(c),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _saidText(String said) => IgnorePointer(
    child: Text(
      said,
      key: const Key('videoSaid'),
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 19,
        height: 1.25,
        fontWeight: FontWeight.w600,
        shadows: [
          Shadow(blurRadius: 4),
          Shadow(blurRadius: 4),
          Shadow(blurRadius: 10),
        ],
      ),
    ),
  );

  Widget _topBar(VideoPlayerController c) {
    const w = Colors.white;
    return Row(
      children: [
        IconButton(
          key: const Key('videoLock'),
          tooltip: 'Замок: ничего не нажмётся случайно',
          icon: const Icon(Icons.lock_outline, color: w),
          onPressed: () => setState(() {
            _locked = true;
            _lockShown = true;
            _lockTimer?.cancel();
            _lockTimer = Timer(const Duration(seconds: 2), () {
              if (mounted) setState(() => _lockShown = false);
            });
          }),
        ),
        IconButton(
          key: const Key('videoFit'),
          tooltip: _fit.label,
          icon: Icon(_fit.icon, color: w),
          onPressed: () {
            setState(() => _fit = VideoFit.values[(_fit.index + 1) % 3]);
            _tell(_fit.label, seconds: 1);
          },
        ),
        if (widget.onTurn != null)
          IconButton(
            key: const Key('videoTurn'),
            tooltip: 'Повернуть',
            icon: const Icon(Icons.screen_rotation, color: w),
            onPressed: widget.onTurn,
          ),
        PopupMenuButton<String>(
          key: const Key('videoMore'),
          icon: const Icon(Icons.more_vert, color: w),
          onSelected: _more,
          itemBuilder: (_) => [
            const PopupMenuItem(
              key: Key('videoPip'),
              value: 'pip',
              child: Text('Мини-окно'),
            ),
            if (_note != null)
              const PopupMenuItem(
                key: Key('videoSubs'),
                value: 'subs',
                child: Text('Субтитры'),
              ),
            if (_note != null)
              const PopupMenuItem(
                key: Key('videoShrink'),
                value: 'shrink',
                child: Text('Сжать'),
              ),
            if (_note != null) ...const [
              PopupMenuItem(
                key: Key('videoShare'),
                value: 'share',
                child: Text('Поделиться'),
              ),
              PopupMenuItem(
                key: Key('videoAlbum'),
                value: 'album',
                child: Text('В альбом'),
              ),
              PopupMenuItem(
                key: Key('videoWords'),
                value: 'words',
                child: Locked({
                  Needs.pages,
                  Needs.translate,
                }, child: Text('Перевести надписи с кадра')),
              ),
              PopupMenuItem(
                key: Key('videoOcr'),
                value: 'ocr',
                child: Locked({Needs.text}, child: Text('Текст с кадра')),
              ),
              PopupMenuItem(
                key: Key('videoLike'),
                value: 'like',
                child: Text('Найти похожие на кадр'),
              ),
            ],
            const PopupMenuItem(
              key: Key('videoMarks'),
              value: 'marks',
              child: Text('Метки'),
            ),
            PopupMenuItem(
              key: const Key('videoAB'),
              value: 'ab',
              child: Text(
                _a == null
                    ? 'Повтор куска: начало (A)'
                    : _b == null
                    ? 'Повтор куска: конец (B)'
                    : 'Выключить повтор куска',
              ),
            ),
            if (_a != null && _b != null && widget.onSave != null)
              const PopupMenuItem(
                key: Key('videoCut'),
                value: 'cut',
                child: Text('Сохранить кусок A–B'),
              ),
            PopupMenuItem(
              key: const Key('videoTags'),
              value: 'tags',
              child: Text(
                widget.attachment.tags.isEmpty
                    ? 'Теги'
                    : 'Теги · ${widget.attachment.tags.length}',
              ),
            ),
            PopupMenuItem(
              key: const Key('videoCaptionEdit'),
              value: 'caption',
              child: Text(
                widget.attachment.caption.isEmpty
                    ? 'Добавить описание'
                    : 'Изменить описание',
              ),
            ),
            if (widget.onCover != null)
              const PopupMenuItem(
                key: Key('videoCover'),
                value: 'cover',
                child: Text('Сделать кадр обложкой'),
              ),
            if (widget.onSave != null)
              const PopupMenuItem(
                key: Key('videoSound'),
                value: 'sound',
                child: Text('Сохранить звук'),
              ),
            if (_note != null)
              const PopupMenuItem(
                key: Key('videoInfo'),
                value: 'info',
                child: Text('Сведения'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _bar(VideoPlayerController c) {
    final v = c.value;
    final max = v.duration.inMilliseconds.toDouble();
    const white = TextStyle(color: Colors.white, fontSize: 12);
    const w = Colors.white;
    final paused = !v.isPlaying;
    Widget btn(
      String key,
      IconData icon,
      String tip,
      VoidCallback? on, {
      Color color = w,
      double size = 24,
    }) => IconButton(
      key: Key(key),
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, color: on == null ? Colors.white24 : color, size: size),
      onPressed: on,
    );
    final repeat = widget.repeat;
    return Container(
      color: Colors.black54,
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Only while it stands: nothing to read over a playing video.
            if (paused && widget.attachment.caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Text(
                  widget.attachment.caption,
                  key: const Key('videoCaption'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: w),
                ),
              ),
            if (max > 0)
              LayoutBuilder(
                builder: (_, box) => Stack(
                  alignment: Alignment.center,
                  children: [
                    Slider(
                      key: const Key('videoSeek'),
                      value: (_scrub ?? v.position).inMilliseconds
                          .clamp(0, max)
                          .toDouble(),
                      max: max,
                      onChangeStart: (x) => setState(
                        () => _scrub = Duration(milliseconds: x.round()),
                      ),
                      onChanged: (x) {
                        final d = Duration(milliseconds: x.round());
                        setState(() => _scrub = d);
                        unawaited(_seekSoon(d));
                      },
                      onChangeEnd: (_) => _scrubEnd(),
                    ),
                    // Own marks and the A–B piece on the bar.
                    for (final m in [
                      ..._marks,
                      if (_a != null) _a!.inMilliseconds,
                      if (_b != null) _b!.inMilliseconds,
                    ])
                      Positioned(
                        left:
                            24 +
                            (box.maxWidth - 48) * (m / max).clamp(0, 1) -
                            1.5,
                        top: 8,
                        child: IgnorePointer(
                          child: Container(
                            width: 3,
                            height: 10,
                            color: _marks.contains(m)
                                ? NColors.yellow
                                : Colors.lightBlueAccent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                const SizedBox(width: 12),
                Text('${_fmt(v.position)} / ${_fmt(v.duration)}', style: white),
                const Spacer(),
                if (paused) ...[
                  // Frame by frame, only while stopped.
                  btn(
                    'videoStepBack',
                    Icons.chevron_left,
                    'Кадр назад',
                    () => _seekBy(const Duration(milliseconds: -42)),
                  ),
                  btn(
                    'videoStep',
                    Icons.chevron_right,
                    'Кадр вперёд',
                    () => _seekBy(const Duration(milliseconds: 42)),
                  ),
                ],
                btn('videoMark', Icons.flag_outlined, 'Поставить метку', _mark),
                SpeedButton(
                  key: const Key('videoSpeed'),
                  rate: widget.rate,
                  color: w,
                  onChanged: widget.onRate,
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (widget.onShuffle != null)
                  btn(
                    'videoShuffle',
                    Icons.shuffle,
                    'Вперемешку',
                    () => widget.onShuffle!(!widget.shuffle),
                    color: widget.shuffle ? NColors.yellow : Colors.white54,
                  ),
                btn(
                  'videoPrev',
                  Icons.skip_previous,
                  'Предыдущее',
                  widget.onSkip == null ? null : () => widget.onSkip!(-1),
                ),
                btn(
                  'videoBack10',
                  Icons.replay_10,
                  '−10 с',
                  () => _seekBy(const Duration(seconds: -10)),
                ),
                IconButton(
                  key: const Key('videoPlay'),
                  icon: Icon(
                    v.isPlaying ? Icons.pause_circle : Icons.play_circle,
                    color: w,
                    size: 44,
                  ),
                  onPressed: _playPause,
                ),
                btn(
                  'videoFwd10',
                  Icons.forward_10,
                  '+10 с',
                  () => _seekBy(const Duration(seconds: 10)),
                ),
                btn(
                  'videoNextOne',
                  Icons.skip_next,
                  'Следующее',
                  widget.onSkip == null ? null : () => widget.onSkip!(1),
                ),
                btn(
                  'videoLoop',
                  repeat == VideoRepeat.one ? Icons.repeat_one : Icons.repeat,
                  switch (repeat) {
                    VideoRepeat.off => 'Повтор выключен',
                    VideoRepeat.one => 'Повтор этого',
                    VideoRepeat.all => 'Повтор всех',
                  },
                  widget.onRepeat == null
                      ? null
                      : () => widget.onRepeat!(
                          VideoRepeat.values[(repeat.index + 1) % 3],
                        ),
                  color: repeat == VideoRepeat.off
                      ? Colors.white54
                      : NColors.yellow,
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.onNext != null)
                  btn(
                    'videoNext',
                    Icons.playlist_play,
                    'Следующее само',
                    () => widget.onNext!(!widget.next),
                    color: widget.next ? NColors.yellow : Colors.white54,
                  ),
                if (widget.onFrame != null)
                  btn(
                    'videoFrame',
                    Icons.photo_camera_outlined,
                    'Кадр в фото заметки',
                    _frame,
                  ),
                btn(
                  'videoMute',
                  widget.muted ? Icons.volume_off : Icons.volume_up,
                  widget.muted ? 'Включить звук' : 'Без звука',
                  () => widget.onMuted(!widget.muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Follows a finger going across, unless it came down near a side.
class _AcrossDrag extends StatelessWidget {
  final double edge;
  final GestureDragUpdateCallback? onUpdate;
  final VoidCallback onEnd;
  final Widget child;
  const _AcrossDrag({
    required this.edge,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      if (onUpdate != null)
        _MiddleDrag: GestureRecognizerFactoryWithHandlers<_MiddleDrag>(
          _MiddleDrag.new,
          (r) => r
            ..allowed = (e) {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return false;
              final x = box.globalToLocal(e.position).dx / box.size.width;
              return x >= edge && x <= 1 - edge;
            }
            ..onUpdate = onUpdate
            ..onEnd = ((_) => onEnd())
            ..onCancel = onEnd,
        ),
    },
    child: child,
  );
}

class _MiddleDrag extends HorizontalDragGestureRecognizer {
  bool Function(PointerEvent e)? allowed;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (allowed?.call(event) ?? true) && super.isPointerAllowed(event);
}
