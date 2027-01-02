import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../services/platform_services.dart';
import '../ui/app_scope.dart';
import '../ui/theme.dart';
import '../ui/widgets/media_grid.dart' show MediaItem;
import '../ui/widgets/now_playing.dart';
import '../ui/widgets/toasts.dart';
import 'edit_session.dart';
import 'editor_widgets.dart';
import 'gif.dart';
import 'photo_edit.dart';
import 'photo_paint.dart';
import 'photo_sets.dart' show withPhotoFile;
import 'sound_edit.dart';
import 'sound_editor_screen.dart' show fineTime;
import 'sound_engine.dart' show renderSound;
import 'sound_store.dart';
import 'time_pad.dart';
import 'video_edit.dart';
import 'video_paint.dart';
import 'video_pick.dart';
import 'video_stage.dart';
import 'video_store.dart';

/// Opens the video [a] of [node] in the editor; null: nothing was saved.
Future<EditedFile?> editVideo(BuildContext context, Node node, Attachment a) =>
    _open(context, node, a, const []);

/// Makes one video of several videos and photos, one after another.
Future<EditedFile?> joinMedia(BuildContext context, List<MediaItem> items) =>
    _open(context, items.first.$1, items.first.$2, [
      for (final it in items.skip(1)) it.$2,
    ]);

Future<EditedFile?> _open(
  BuildContext context,
  Node node,
  Attachment a,
  List<Attachment> more,
) => Navigator.push<EditedFile>(
  context,
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => VideoEditorScreen(node: node, attachment: a, more: more),
  ),
);

enum _Tool {
  cut(Icons.content_cut, 'Монтаж'),
  frame(Icons.crop, 'Кадр'),
  speed(Icons.speed, 'Скорость'),
  color(Icons.palette, 'Цвет'),
  text(Icons.title, 'Текст'),
  sound(Icons.music_note, 'Звук'),
  change(Icons.compare, 'Переходы'),
  out(Icons.ios_share, 'Достать');

  final IconData icon;
  final String label;
  const _Tool(this.icon, this.label);
}

class VideoEditorScreen extends StatefulWidget {
  final Node node;
  final Attachment attachment;

  /// Goes after it from the start: joining several.
  final List<Attachment> more;
  const VideoEditorScreen({
    super.key,
    required this.node,
    required this.attachment,
    this.more = const [],
  });

  @override
  State<VideoEditorScreen> createState() => VideoEditorScreenState();
}

class VideoEditorScreenState extends State<VideoEditorScreen>
    with WidgetsBindingObserver, EditSession<VideoEdit, VideoEditorScreen> {
  late final PlatformServices _services;
  late final VideoStore _store;
  late final EditPlayer _player;
  late final StagePlayer _stage;
  VideoPaint? _paint;
  String? _error;
  double? _progress;
  VideoMaker? _maker;
  Completer<void>? _soundStop;

  _Tool _tool = _Tool.cut;
  bool _original = false, _cropping = false;

  /// The other end of what is marked, from the line.
  int? _mark;
  int? _caption, _music;

  /// Only the picture and what plays it.
  bool _big = false;

  /// The clip taken by a long press to be put elsewhere, and how large the
  /// strip was before.
  int? _lift;
  double _liftPer = 0;

  /// Where something dragged has stuck to a joint or the line.
  int? _stuck;

  /// Samples to a pixel of the strip, and its width.
  double _per = 0, _width = 1;

  @override
  Node get node => widget.node;
  @override
  Attachment get file => widget.attachment;
  @override
  Map<String, dynamic> pack(VideoEdit e) => e.toJson();
  @override
  Set<String> filesOf(VideoEdit e) => e.files;

  /// Several made one: only a new file can come out.
  bool get _joining =>
      widget.more.isNotEmpty || file.kind == AttachmentKind.image;

  @override
  String get keptAs => _joining ? 'join' : file.id;
  @override
  bool get drafts => !_joining;

  /// How long a photo is shown at first.
  static const photoTime = soundRate * 3;

  int get _len => edit.length;
  int get _t => math.min(_player.at, _len);

  /// Where the line is, and how many samples a pixel of the strip has.
  @visibleForTesting
  int get at => _t;
  @visibleForTesting
  double get samplesPerPixel => _per;

  /// What the line stands on.
  int get _i => edit.clipAt(_t);
  Clip get _clip => edit.line[_i];

  int get _step {
    final c = _clip;
    final fps = c.photo ? 30.0 : _store.infos[c.src]?.fps ?? 30;
    return (soundRate / fps.clamp(10, 120)).round();
  }

  VideoEdit _whole() {
    if (file.kind == AttachmentKind.image) {
      return const VideoEdit(line: [Clip('', 0, photoTime, photo: true)]);
    }
    return VideoEdit(line: [Clip('', 0, _store.lengthOf(''))]);
  }

  @override
  Future<void> openFile() async {
    _services = context.services;
    _store = VideoStore(vault, _services)..onThumbs = _redraw;
    _player = EditPlayer(_services)..addListener(_moved);
    _stage = StagePlayer(_store)..addListener(_redraw);
    unawaited(NowPlaying.instance.pause());
    try {
      _paint = await VideoPaint.open();
      if (!mounted) return _paint!.dispose();
      _paint!.addListener(_redraw);
      // Joined as they are now, whatever was done to them before.
      final (saved, draft) = _joining
          ? (null, null)
          : await savedEdits(VideoEdit.fromJson);
      final id = saved == null ? file.id : file.orig!;
      final photo = file.kind == AttachmentKind.image;
      if (!await _store.load('', id, photo: photo)) {
        if (mounted) setState(() => _error = 'Это видео не открылось');
        return;
      }
      final a = saved == null ? null : await _ready(saved);
      final b = draft == null ? null : await _ready(draft);
      final extra = <Clip>[];
      for (final m in widget.more) {
        extra.addAll(await _clipOf(m) ?? const []);
      }
      if (!mounted) return;
      begin(a ?? _whole(), b);
      if (extra.isNotEmpty) put(edit.insert(edit.line.length, extra));
      await _turnAll();
      _look();
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = noSpace(e)
            ? 'Не хватает места на телефоне, чтобы открыть видео'
            : 'Это видео не открылось',
      );
    }
  }

  /// Unpacks what [e] is made of; what is gone since is left out.
  Future<VideoEdit> _ready(VideoEdit e) async {
    Future<bool> take(Future<bool> Function() load) async {
      try {
        return await load();
      } catch (_) {
        return false;
      }
    }

    final gone = <String>{};
    for (final c in e.line) {
      if (c.src.isEmpty || gone.contains(c.src)) continue;
      if (!await take(() => _store.load(c.src, c.src, photo: c.photo))) {
        gone.add(c.src);
      }
    }
    for (final m in e.music) {
      if (!await take(() => _store.sound.load(m.piece.src, m.piece.src))) {
        gone.add(m.piece.src);
      }
    }
    for (final t in e.captions) {
      final k = t.layer.photo;
      if (k.isNotEmpty && !await take(() => _picture(k))) gone.add(k);
    }
    if (gone.isEmpty) return e;
    var out = e;
    for (var i = e.line.length - 1; i >= 0; i--) {
      if (gone.contains(out.line[i].src) && out.line.length > 1) {
        out = out.removeAt(i);
      }
    }
    Toasts.instance.show('Часть файлов этой правки уже удалена');
    return out.copyWith(
      captions: [
        for (final t in out.captions)
          if (!gone.contains(t.layer.photo)) t,
      ],
      music: [
        for (final m in out.music)
          if (!gone.contains(m.piece.src)) m,
      ],
    );
  }

  Future<bool> _picture(String key) async {
    _paint!.pictures[key] ??= await PhotoRenderer.decode(
      await vault.readAttachment(key),
      side: 1600,
    );
    return true;
  }

  Future<List<Clip>?> _clipOf(Attachment a) async {
    final photo = a.kind == AttachmentKind.image;
    if (!await _store.load(a.id, a.id, photo: photo)) return null;
    return [_newClip(a.id, photo)];
  }

  Clip _newClip(String key, bool photo) => photo
      ? Clip(key, 0, photoTime, photo: true)
      : Clip(key, 0, _store.lengthOf(key));

  @override
  void dispose() {
    _again?.cancel();
    _player.removeListener(_moved);
    _player.dispose();
    _stage.dispose();
    _paint?.dispose();
    unawaited(_store.close());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused && ready && _player.playing) {
      unawaited(_player.stop());
    }
  }

  // ------------------------------------------------------------- playing

  void _moved() {
    if (!mounted || !ready) return;
    _look();
    setState(() {});
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  /// Shows the frame under the line.
  void _look() => _stage.want(
    edit,
    // After the last one there is nothing to see.
    math.max(0, math.min(_t, _len - _step)),
    playing: _player.playing,
  );

  Timer? _again;
  bool _wasPlaying = false;

  @override
  void onEdit() {
    if ((_caption ?? 0) >= edit.captions.length) _caption = null;
    if ((_music ?? 0) >= edit.music.length) _music = null;
    if (_player.at > _len) _player.moveTo(_len);
    if (_player.playing) {
      _again?.cancel();
      _again = Timer(const Duration(milliseconds: 150), () {
        if (mounted && _player.playing) unawaited(_play());
      });
    }
    _look();
    if (edit.line.any(_store.needsTurn)) unawaited(_turnAll());
  }

  /// Makes the backward stretches that the edit needs.
  Future<void> _turnAll() async {
    if (busy != null || !edit.line.any(_store.needsTurn)) return;
    await _player.stop();
    final t = Timer.periodic(const Duration(milliseconds: 300), (_) async {
      final p = await _services.videoProgress();
      if (mounted) setState(() => _progress = p);
    });
    setState(() {
      busy = 'Готовлю обратный ход…';
      _progress = 0;
    });
    var r = 'ok';
    try {
      for (final c in edit.line) {
        r = await _store.turn(c);
        if (r != 'ok') break;
      }
    } catch (e) {
      r = '$e';
    }
    t.cancel();
    if (!mounted) return;
    setState(() => busy = null);
    if (r != 'ok') {
      if (r != 'stopped') {
        Toasts.instance.show(
          noSpace(r)
              ? 'Не хватает места на телефоне'
              : 'Телефон не смог повернуть этот кусок назад',
        );
      }
      if (canUndo) {
        undo();
      } else {
        // A saved edit whose piece cannot be turned any more.
        show(
          edit.copyWith(
            line: [
              for (final c in edit.line)
                _store.needsTurn(c) ? c.copyWith(back: false) : c,
            ],
          ),
        );
      }
      return;
    }
    _look();
  }

  Future<void> _play() async {
    var from = _t;
    if (from >= _len - _step) from = 0;
    await _stage.settle();
    if (!mounted) return;
    if (!await _player.play(
      edit.sound(_store.heard),
      _store.sound.sources,
      from,
    )) {
      Toasts.instance.show('Не получилось включить просмотр');
    }
  }

  void _seek(int t) => _player.moveTo(t.clamp(0, _len));

  // --------------------------------------------------------------- saving

  Future<bool> _guard(Future<bool> Function() work) async {
    try {
      return await work();
    } catch (e) {
      Toasts.instance.show(
        noSpace(e)
            ? 'Не хватает места на телефоне'
            : 'Не получилось: телефон не справился ($e)',
      );
      return false;
    }
  }

  void _stopWork() {
    _maker?.stop();
    if (!(_soundStop?.isCompleted ?? true)) _soundStop!.complete();
    unawaited(_services.soundStop());
    unawaited(_services.videoStop());
  }

  VideoMaker _make(VideoEdit e, MakeOptions o) =>
      _maker = VideoMaker(_store, _paint!, e, o, (what, part) {
        if (!mounted || busy == null) return;
        setState(() {
          busy = what;
          _progress = part;
        });
      });

  /// The shorter side the edit has by itself.
  int get _side {
    var most = 0.0;
    for (final c in edit.line) {
      most = math.max(most, c.shown(_store.sizeOf(c)).shortestSide);
    }
    return most.clamp(144, 2160).round();
  }

  Future<void> _save() async {
    final own = _store.infos[''] == null ? -1 : _store.lengthOf('');
    if (edit.isPlain(own) && !changed) {
      Toasts.instance.show('Пока ничего не изменено');
      return;
    }
    await _player.stop();
    if (!mounted) return;
    final o = await showModalBottomSheet<MakeOptions>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _OptionsSheet(
        side: _side,
        weigh: (o) => VideoMaker(_store, _paint!, edit, o, (_, _) {}).weight,
      ),
    );
    if (o == null || !mounted) return;
    final how = _joining
        ? (how: SaveAs.fresh, everywhere: false)
        : await askWhere();
    if (how == null || !mounted) return;
    setState(() {
      busy = 'Готовлю…';
      _progress = null;
    });
    await _stage.settle();
    final out = await _store.fresh('.mp4');
    await keepResult(
      how,
      '.mp4',
      () => _make(edit, o).make(out),
      () => out,
      fresh: 'Сохранено новым видео',
      replaced: 'Видео заменено',
      kind: AttachmentKind.video,
    );
  }

  /// A thing taken out of the edit into the note, the edit going on.
  Future<void> _takeOut(String what, Future<bool> Function() work) async {
    await _player.stop();
    if (!mounted) return;
    setState(() {
      busy = what;
      _progress = null;
    });
    final ok = await _guard(work);
    if (!mounted) return;
    setState(() => busy = null);
    if (ok) Toasts.instance.show('Добавлено в заметку «${node.displayTitle}»');
  }

  String _name(String ext) =>
      editedName(file.name, node.attachments.map((x) => x.name), ext: ext);

  Future<void> _frameOut() => _takeOut('Сохраняю кадр…', () async {
    final img = await _make(
      edit,
      MakeOptions(side: _side),
    ).still(math.min(_t, _len - 1));
    if (img == null) throw const MakeFailed('кадр не открылся');
    await withPhotoFile(_services, img, (f, ext) async {
      await vault.addFileAttachment(
        node,
        f,
        kind: AttachmentKind.image,
        name: _name(ext),
      );
    });
    return true;
  });

  Future<void> _soundOut() => _takeOut('Сохраняю звук…', () async {
    final stop = _soundStop = Completer<void>();
    final pcm = await _store.fresh('.pcm'), out = await _store.fresh('.m4a');
    try {
      final ok = await renderSound(
        edit.sound(_store.heard),
        _store.sound.sources,
        pcm.path,
        stop: stop.future,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!ok) return false;
      if (!await _services.soundEncode(pcm, out, rate: soundRate)) {
        if (stop.isCompleted) return false;
        throw const MakeFailed('звук не записался');
      }
      await vault.addFileAttachment(
        node,
        out,
        kind: AttachmentKind.audio,
        name: _name('.m4a'),
      );
      return true;
    } finally {
      for (final f in [pcm, out]) {
        if (await f.exists()) await f.delete();
      }
    }
  });

  /// What is marked, else the clip under the line, for a GIF.
  (int, int) get _piece {
    final m = _mark, s = edit.starts;
    return m == null ? (s[_i], s[_i + 1]) : (math.min(m, _t), math.max(m, _t));
  }

  static const gifMost = soundRate * 10;

  Future<void> _gifOut() async {
    var (a, b) = _piece;
    if (b - a > gifMost) {
      b = a + gifMost;
      Toasts.instance.show('В GIF войдут первые 10 секунд');
    }
    await _takeOut('Готовлю GIF…', () async {
      final part = edit.keep(a, b).copyWith(fadeIn: false, fadeOut: false);
      final m = _make(part, const MakeOptions(side: 300, quality: 0.35));
      final mp4 = await _store.fresh('.mp4');
      final jpg = await _store.fresh('.jpg'), gif = await _store.fresh('.gif');
      try {
        if (!await m.make(mp4, silent: true)) return false;
        GifWriter? g;
        const fps = 12;
        final n = math.max(2, part.length * fps ~/ soundRate);
        for (var i = 0; i < n; i++) {
          if (m.stopped || !mounted) return false;
          setState(() {
            busy = 'Собираю GIF…';
            _progress = i / n;
          });
          final at = Duration(microseconds: i * 1000000 ~/ fps);
          if (!await _services.videoFrame(mp4.path, at, jpg)) continue;
          final img = await PhotoRenderer.decode(await jpg.readAsBytes());
          final d = await img.toByteData();
          g ??= GifWriter(img.width, img.height);
          g.add(d!.buffer.asUint8List(), (i + 1) * 100 ~/ fps - i * 100 ~/ fps);
          img.dispose();
        }
        if (g == null) throw const MakeFailed('кадры не открылись');
        await gif.writeAsBytes(g.finish());
        await vault.addFileAttachment(
          node,
          gif,
          kind: AttachmentKind.image,
          name: _name('.gif'),
        );
        return true;
      } finally {
        for (final f in [mp4, jpg, gif]) {
          if (await f.exists()) await f.delete();
        }
      }
    });
  }

  @override
  Future<void> leave() async {
    if (_big) return setState(() => _big = false);
    return super.leave();
  }

  // --------------------------------------------------------------- strip

  static const _rulerH = 18.0, _clipH = 54.0, _rowH = 24.0;
  double get _stripH => _rulerH + _clipH + _rowH * 2 + 6;

  /// Where the left edge of the strip is, in samples.
  double get _left => _held ?? _t - _width / 2 * _per;

  /// While an end is dragged the strip stands still.
  double? _held;
  double _x(num t) => (t - _left) / _per;
  double _at(double x) => _left + x * _per;

  void _fitStrip() {
    if (_per > 0) return;
    _per = math.max(_len / (_width * 0.85), 30);
  }

  void _zoom(double k) => setState(() {
    final most = math.max(_len / (_width * 0.5), 200.0);
    _per = (_per * k).clamp(soundRate / 600, most);
  });

  /// What the finger holds on the strip.
  void Function(double samples)? _drag;
  double _dragged = 0, _pinch = 0;

  void _stripStart(ScaleStartDetails d) {
    _wasPlaying = _player.playing;
    if (_wasPlaying) unawaited(_player.stop());
    _dragged = 0;
    _pinch = _per;
    _drag = null;
    if (d.pointerCount > 1) return;
    final p = d.localFocalPoint;
    final y = p.dy - _rulerH;
    if (y >= 0 && y < _clipH && _tool == _Tool.cut) {
      final i = _i, s = edit.starts;
      final a = (p.dx - _x(s[i])).abs(), b = (p.dx - _x(s[i + 1])).abs();
      if (math.min(a, b) < 22) return _trimStart(i, a <= b);
    } else if (y >= _clipH && y < _clipH + _rowH) {
      _captionStart(p.dx);
    } else if (y >= _clipH + _rowH) {
      _musicStart(p.dx);
    }
  }

  void _trimStart(int i, bool left) {
    final from = edit, c = edit.line[i];
    final k = (c.to - c.from) / c.length;
    final whole = c.photo ? soundRate * 60 : _store.lengthOf(c.src);
    final least = (VideoEdit.least * k).ceil();
    final view = _held = _left;
    final a = from.starts[i];
    // Whether the end moved lies at the start of the stretch in the file.
    final first = left != c.back && !c.photo;
    _drag = (d) {
      final by = (d * k).round();
      final VideoEdit e;
      if (first) {
        final v = (c.from + (c.back ? -by : by)).clamp(0, c.to - least);
        e = from.trim(i, from: v);
      } else {
        final v = (c.to + (c.back || (c.photo && left) ? -by : by)).clamp(
          c.from + least,
          whole,
        );
        e = from.trim(i, to: v);
      }
      final now = e.line[i].length;
      if (left) _held = view + now - c.length;
      live(e);
      _player.moveTo(left ? a : math.max(a, a + now - _step));
    };
  }

  /// To the line, a joint or another caption when one is near, so that things
  /// begin and end together.
  int _stick(int t, {int? caption}) {
    final all = [
      _t,
      ...edit.starts,
      for (final (i, c) in edit.captions.indexed)
        if (i != caption) ...[c.from, c.to],
    ];
    for (final s in all) {
      if ((s - t).abs() > _per * 8) continue;
      if (_stuck != s) unawaited(HapticFeedback.selectionClick());
      _stuck = s;
      return s;
    }
    _stuck = null;
    return t;
  }

  void _liftStart(LongPressStartDetails d) {
    final p = d.localPosition, y = p.dy - _rulerH;
    final t = _at(p.dx);
    if (edit.line.length < 2 || y < 0 || y >= _clipH) return;
    if (t < 0 || t >= _len) return;
    if (_player.playing) unawaited(_player.stop());
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _lift = edit.clipAt(t.round());
      _liftPer = _per;
      // All of it in view: there is somewhere to carry it.
      _per = math.max(_per, _len / (_width * 0.92));
      _held = _len / 2 - _width / 2 * _per;
    });
  }

  void _liftMove(LongPressMoveUpdateDetails d) {
    final i = _lift;
    if (i == null) return;
    final t = _at(d.localPosition.dx), s = edit.starts;
    final j = edit.clipAt(t.round().clamp(0, _len - 1));
    if (j == i) return;
    // Over the middle of the other one.
    final mid = (s[j] + s[j + 1]) / 2;
    if (j > i ? t < mid : t > mid) return;
    unawaited(HapticFeedback.selectionClick());
    live(edit.move(i, j));
    setState(() => _lift = j);
  }

  void _liftEnd() {
    final i = _lift;
    if (i == null) return;
    setState(() {
      _lift = null;
      _held = null;
      _per = _liftPer;
    });
    done();
    _seek(edit.starts[i]);
  }

  static bool _in(double x, double a, double b) => x >= a - 14 && x <= b + 14;

  void _captionStart(double x) {
    for (final (i, c) in edit.captions.indexed.toList().reversed) {
      final a = _x(c.from), b = _x(math.min(c.to, _len));
      if (!_in(x, a, b)) continue;
      setState(() {
        _tool = _Tool.text;
        _cropping = false;
        _caption = i;
      });
      final view = _left;
      final near = math.min(18.0, (b - a) / 3 + 6);
      final left = (x - a).abs() < near, right = (x - b).abs() < near;
      _drag = (d) {
        _held = view;
        final by = d.round();
        var from = c.from, to = c.to;
        int stick(int t) => _stick(t, caption: i);
        if (left && !right) {
          from = stick(c.from + by).clamp(0, c.to - VideoEdit.least);
        } else if (right) {
          to = stick(c.to + by).clamp(c.from + VideoEdit.least, _len);
        } else {
          final long = c.to - c.from;
          var at = stick(c.from + by);
          if (_stuck == null) at = stick(c.to + by) - long;
          from = at.clamp(0, math.max(0, _len - VideoEdit.least));
          to = from + c.to - c.from;
        }
        _setCaption(i, c.copyWith(from: from, to: to));
      };
      return;
    }
  }

  void _musicStart(double x) {
    for (final (i, m) in edit.music.indexed.toList().reversed) {
      if (!_in(x, _x(m.at), _x(m.end))) continue;
      setState(() {
        _tool = _Tool.sound;
        _cropping = false;
        _music = i;
      });
      final view = _left;
      _drag = (d) {
        _held = view;
        _setMusic(
          i,
          m.copyWith(
            at: _stick(m.at + d.round()).clamp(0, math.max(0, _len - 4800)),
          ),
        );
      };
      return;
    }
  }

  void _stripUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount > 1) {
      final most = math.max(_len / (_width * 0.5), 200.0);
      setState(() => _per = (_pinch / d.scale).clamp(soundRate / 600, most));
      return;
    }
    if (_drag != null) {
      _dragged += d.focalPointDelta.dx * _per;
      _drag!(_dragged);
      return;
    }
    _dragged -= d.focalPointDelta.dx * _per;
    final by = _dragged.truncate();
    _dragged -= by;
    _seek(_t + by);
  }

  void _stripEnd(ScaleEndDetails d) {
    final did = _drag != null;
    _drag = null;
    _stuck = null;
    if (_held != null) setState(() => _held = null);
    if (did) {
      done();
    } else if (_wasPlaying) {
      unawaited(_play());
    }
  }

  void _stripTap(TapUpDetails d) {
    final y = d.localPosition.dy - _rulerH, x = d.localPosition.dx;
    if (y >= _clipH) {
      final was = (_caption, _music);
      y < _clipH + _rowH ? _captionStart(x) : _musicStart(x);
      final hit = _drag != null;
      _drag = null;
      if (hit) {
        if (was == (_caption, _music)) setState(() => _caption = _music = null);
        return;
      }
    }
    _seek(_at(x).round());
    if (_player.playing) unawaited(_play());
  }

  Widget _strip() => LayoutBuilder(
    builder: (context, box) {
      _width = box.maxWidth;
      _fitStrip();
      return GestureDetector(
        key: const Key('videoStrip'),
        behavior: HitTestBehavior.opaque,
        onScaleStart: _stripStart,
        onScaleUpdate: _stripUpdate,
        onScaleEnd: _stripEnd,
        onTapUp: _stripTap,
        onLongPressStart: _liftStart,
        onLongPressMoveUpdate: _liftMove,
        onLongPressEnd: (_) => _liftEnd(),
        onLongPressCancel: _liftEnd,
        child: CustomPaint(
          size: Size(box.maxWidth, _stripH),
          painter: _StripPainter(
            edit: edit,
            store: _store,
            t: _t,
            left: _left,
            per: _per,
            mark: _mark,
            now: _lift ?? _i,
            lifted: _lift != null,
            handles: _tool == _Tool.cut && _lift == null,
            caption: _caption,
            music: _music,
            accent: context.accent,
          ),
        ),
      );
    },
  );

  // --------------------------------------------------------------- stage

  void _setClip(Clip c, {bool finish = false}) {
    live(edit.change(_i, c));
    if (finish) done();
    _look();
  }

  void _forAll(Clip Function(Clip c) f, String what) {
    if (edit.line.length < 2) return;
    put(edit.copyWith(line: [for (final c in edit.line) f(c)]));
    Toasts.instance.show(what);
  }

  void _setCaption(int i, Caption? c) => live(
    edit.copyWith(
      captions: [for (final (k, x) in edit.captions.indexed) k == i ? c : x]
          .nonNulls
          .toList(),
    ),
  );

  void _setMusic(int i, Over? m) => live(
    edit.copyWith(
      music: [for (final (k, x) in edit.music.indexed) k == i ? m : x].nonNulls
          .toList(),
    ),
  );

  Caption? get _picked =>
      _tool == _Tool.text &&
          _caption != null &&
          _caption! < edit.captions.length
      ? edit.captions[_caption!]
      : null;

  /// Two fingers on the video in «Кадр» bring it nearer, one moves it: what
  /// is kept of the frame changes, its shape does not.
  Rect? _near0;
  Rect _nearAt = Rect.zero;

  void _nearStart(Offset p, Size out) {
    final c = _clip;
    if (_player.playing) unawaited(_player.stop());
    _near0 = c.crop;
    _nearAt = c.placed(_store.sizeOf(c), out);
    _heldAt = p;
  }

  void _nearMove(Offset p, double scale) {
    final c = _near0, b = _nearAt;
    if (c == null || b.isEmpty) return;
    final least = math.max(c.width, c.height);
    final most = math.max(least, math.min(c.width, c.height) / 0.1);
    final k = scale.clamp(least, most);
    final w = c.width / k, h = c.height / k;
    final x = c.left + (_heldAt.dx - b.left) / b.width * c.width;
    final y = c.top + (_heldAt.dy - b.top) / b.height * c.height;
    final now = Rect.fromLTWH(
      (x - (p.dx - b.left) / b.width * w).clamp(0.0, 1 - w),
      (y - (p.dy - b.top) / b.height * h).clamp(0.0, 1 - h),
      w,
      h,
    );
    if (now != _clip.crop) _setClip(_clip.copyWith(crop: now));
  }

  Layer? _held0;
  Offset _heldAt = Offset.zero;

  Widget _view() => LayoutBuilder(
    builder: (context, box) {
      final crop = _tool == _Tool.frame && _cropping;
      final near = _tool == _Tool.frame && !_cropping && !_big;
      // The frame stays as it is while a part of it is chosen.
      final whole = crop
          ? VideoEdit(
              line: [_clip.copyWith(crop: const Rect.fromLTRB(0, 0, 1, 1))],
            ).outSize(_store.sizeOf, 720)
          : edit.outSize(_store.sizeOf, 720);
      final out = applyBoxFit(BoxFit.contain, whole, box.biggest).destination;
      final picked = _picked;
      Widget stage = VideoStage(
        edit: edit,
        t: _t,
        player: _stage,
        store: _store,
        paint: _paint!,
        plain: _original,
        whole: crop ? _i : null,
        picked: picked,
      );
      if (crop) {
        final c = _clip.copyWith(
          crop: const Rect.fromLTRB(0, 0, 1, 1),
          fill: false,
        );
        stage = Stack(
          fit: StackFit.expand,
          children: [
            stage,
            CropFrame(
              crop: _clip.crop,
              at: VideoPaint.wholeRect(c, _store.sizeOf(c), out),
              ratio: _ratio,
              onChanged: (r) => _setClip(_clip.copyWith(crop: r)),
              onEnd: done,
            ),
          ],
        );
      }
      return Center(
        child: SizedBox.fromSize(
          size: out,
          child: GestureDetector(
            key: const Key('videoStage'),
            behavior: HitTestBehavior.opaque,
            onTap: crop
                ? null
                : () => _player.playing ? _player.stop() : _play(),
            onScaleStart: near
                ? (d) => _nearStart(d.localFocalPoint, out)
                : crop || picked == null
                ? null
                : (d) {
                    _held0 = picked.layer;
                    _heldAt = d.localFocalPoint;
                  },
            onScaleUpdate: near
                ? (d) => _nearMove(d.localFocalPoint, d.scale)
                : crop || picked == null
                ? null
                : (d) {
                    final l = _held0;
                    final i = _caption;
                    if (l == null || i == null) return;
                    _setCaption(
                      i,
                      edit.captions[i].copyWith(
                        layer: moveLayer(
                          l,
                          (d.localFocalPoint - _heldAt) / out.width,
                          d.scale,
                          d.rotation,
                        ),
                      ),
                    );
                  },
            onScaleEnd: near
                ? (_) {
                    _near0 = null;
                    done();
                  }
                : crop || picked == null
                ? null
                : (_) {
                    _held0 = null;
                    done();
                  },
            child: stage,
          ),
        ),
      );
    },
  );

  Widget _transport() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Row(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: InkWell(
              key: const Key('videoGoTo'),
              borderRadius: BorderRadius.circular(8),
              onTap: _goTo,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Text(
                  '${fineTime(_t)}\n${fineTime(_len)}',
                  key: const Key('videoTimes'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
              ),
            ),
          ),
        ),
        HoldButton(
          key: const Key('frameBack'),
          tooltip: 'Кадр назад',
          Icons.chevron_left,
          (n) => _nudge(-n),
          color: Colors.white,
          size: 24,
          most: 20,
        ),
        IconButton.filled(
          key: const Key('videoPlay'),
          tooltip: _player.playing ? 'Пауза' : 'Смотреть',
          iconSize: 28,
          icon: Icon(_player.playing ? Icons.pause : Icons.play_arrow),
          onPressed: _player.playing ? _player.stop : _play,
        ),
        HoldButton(
          key: const Key('frameNext'),
          tooltip: 'Кадр вперёд',
          Icons.chevron_right,
          _nudge,
          color: Colors.white,
          size: 24,
          most: 20,
        ),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                key: const Key('stripOut'),
                tooltip: 'Лента мельче',
                color: Colors.white,
                icon: const Icon(Icons.zoom_out),
                onPressed: () => _zoom(2),
              ),
              IconButton(
                key: const Key('stripIn'),
                tooltip: 'Лента крупнее',
                color: Colors.white,
                icon: const Icon(Icons.zoom_in),
                onPressed: () => _zoom(0.5),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _goTo() async {
    if (_player.playing) unawaited(_player.stop());
    final t = await askMoment(context, now: _t, length: _len, rate: soundRate);
    if (t != null && mounted) _seek(t);
  }

  void _nudge(int by) {
    if (_player.playing) unawaited(_player.stop());
    _seek(_t + by * _step);
  }

  // --------------------------------------------------------------- panels

  Widget _note(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
    child: Text(
      s,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white54, fontSize: 12),
    ),
  );

  Widget _chips(Iterable<(String, bool, VoidCallback)> all) => SizedBox(
    height: 46,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          for (final (label, on, go) in all)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: Key('chip_$label'),
                label: Text(label),
                selected: on,
                showCheckmark: false,
                onSelected: (_) => go(),
              ),
            ),
        ],
      ),
    ),
  );

  /// Which clip is changed, when there are several.
  Widget _which([VoidCallback? toAll]) => edit.line.length < 2
      ? const SizedBox()
      : Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                'Кусок под линией: ${_i + 1} из ${edit.line.length}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
            if (toAll != null)
              TextButton(
                key: const Key('toAll'),
                onPressed: toAll,
                child: const Text('КО ВСЕМ'),
              ),
          ],
        );

  Widget _panel() => switch (_tool) {
    _Tool.cut => _cutPanel(),
    _Tool.frame => _framePanel(),
    _Tool.speed => _speedPanel(),
    _Tool.color => _colorPanel(),
    _Tool.text => _textPanel(),
    _Tool.sound => _soundPanel(),
    _Tool.change => _changePanel(),
    _Tool.out => _outPanel(),
  };

  Widget _cutPanel() {
    final m = _mark, n = edit.line.length;
    if (m != null) {
      final a = math.min(m, _t), b = math.max(m, _t);
      final some = b - a >= VideoEdit.least;
      final all = b - a > _len - VideoEdit.least;
      return Column(
        children: [
          ToolRow(
            children: [
              ToolButton(
                key: const Key('markCut'),
                icon: Icons.content_cut,
                label: 'Вырезать',
                width: 100,
                onTap: some && !all
                    ? () {
                        setState(() => _mark = null);
                        put(edit.cut(a, b));
                        _seek(a);
                      }
                    : null,
              ),
              ToolButton(
                key: const Key('markKeep'),
                icon: Icons.crop,
                label: 'Оставить это',
                width: 100,
                onTap: some && !all
                    ? () {
                        setState(() => _mark = null);
                        put(edit.keep(a, b));
                        _seek(0);
                      }
                    : null,
              ),
              ToolButton(
                key: const Key('markDrop'),
                icon: Icons.close,
                label: 'Снять отметку',
                width: 100,
                onTap: () => setState(() => _mark = null),
              ),
            ],
          ),
          _note(
            'Отмечено ${fineTime(b - a)}. Ведите ленту дальше: '
            'отмеченное тянется за линией',
          ),
        ],
      );
    }
    final c = _clip, i = _i;
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('clipSplit'),
              icon: Icons.vertical_split,
              label: 'Разделить',
              onTap: edit.canSplit(_t) ? () => put(edit.splitAt(_t)) : null,
            ),
            ToolButton(
              key: const Key('cutBefore'),
              icon: Icons.first_page,
              label: 'Убрать до',
              onTap: _t - edit.starts[i] >= VideoEdit.least && _t < _len
                  ? () {
                      final a = edit.starts[i];
                      put(edit.cut(a, _t));
                      _seek(a);
                    }
                  : null,
            ),
            ToolButton(
              key: const Key('cutAfter'),
              icon: Icons.last_page,
              label: 'Убрать после',
              width: 84,
              onTap:
                  edit.starts[i + 1] - _t >= VideoEdit.least &&
                      _t - edit.starts[i] >= VideoEdit.least
                  ? () {
                      final t = _t;
                      put(edit.cut(t, edit.starts[i + 1]));
                      _seek(t - _step);
                    }
                  : null,
            ),
            ToolButton(
              key: const Key('clipMark'),
              icon: Icons.flag,
              label: 'Отметить',
              onTap: () => setState(() => _mark = _t),
            ),
            ToolButton(
              key: const Key('clipDelete'),
              icon: Icons.delete,
              label: 'Удалить',
              onTap: n > 1
                  ? () {
                      final at = edit.starts[i];
                      put(edit.removeAt(i));
                      _seek(at);
                    }
                  : null,
            ),
            ToolButton(
              key: const Key('clipAdd'),
              icon: Icons.add_photo_alternate,
              label: 'Добавить',
              onTap: _add,
            ),
            ToolButton(
              key: const Key('clipLeft'),
              icon: Icons.arrow_back,
              label: 'Левее',
              onTap: i > 0 ? () => _swap(i, i - 1) : null,
            ),
            ToolButton(
              key: const Key('clipRight'),
              icon: Icons.arrow_forward,
              label: 'Правее',
              onTap: i < n - 1 ? () => _swap(i, i + 1) : null,
            ),
            ToolButton(
              key: const Key('clipCopy'),
              icon: Icons.copy,
              label: 'Повторить',
              onTap: () =>
                  put(edit.insert(i + 1, [c.copyWith(transit: Transit.none)])),
            ),
            ToolButton(
              key: const Key('clipFreeze'),
              icon: Icons.ac_unit,
              label: 'Стоп-кадр',
              onTap: c.photo ? null : _freeze,
            ),
          ],
        ),
        if (c.photo)
          ValueSlider(
            key: const Key('photoTime'),
            label: 'Показывать',
            value: c.to / soundRate,
            min: 0.3,
            max: math.max(15, c.to / soundRate),
            reset: 3,
            show: (v) => '${v.toStringAsFixed(1)} с',
            onChanged: (v) => _setClip(c.copyWith(to: seconds(v))),
            onEnd: done,
          )
        else
          _note(
            n > 1
                ? 'Края куска тянутся пальцем. Удержите кусок, чтобы '
                      'перенести его'
                : 'Края куска тянутся пальцем. Чтобы убрать середину: '
                      '«Отметить», провести ленту, «Вырезать»',
          ),
      ],
    );
  }

  void _swap(int i, int j) {
    final d = _t - edit.starts[i];
    put(edit.move(i, j));
    _seek(edit.starts[j] + d);
  }

  /// The place for something new: the nearest end of the clip here.
  Future<void> _add() async {
    await _player.stop();
    if (!mounted) return;
    final got = await pickMedia(context, node);
    if (got == null || !mounted) return;
    setState(() {
      busy = 'Открываю…';
      _progress = null;
    });
    final now = <Clip>[];
    var bad = 0;
    final full = !await _guard(() async {
      for (final a in got.own) {
        final c = await _clipOf(a);
        c == null ? bad++ : now.addAll(c);
      }
      for (final f in got.files) {
        final key = vault.editPictureId(keptAs);
        // Tried as a video first; its own copy, as both are taken over.
        final copy = await f.copy((await _store.fresh('')).path);
        final video = await _store.loadFile(key, copy);
        if (!video) {
          final again = await f.copy((await _store.fresh('')).path);
          if (!await _store.loadFile(key, again, photo: true)) {
            bad++;
            continue;
          }
        }
        await vault.storePlainAttachment(f, key);
        now.add(_newClip(key, !video));
      }
      return true;
    });
    for (final f in got.files) {
      await _services.discardPicked(f);
    }
    if (!mounted) return;
    setState(() => busy = null);
    if (bad > 0 && !full) {
      Toasts.instance.show('Не открылось файлов: $bad');
    }
    if (now.isEmpty) return;
    final s = edit.starts, i = _i;
    final j = _t - s[i] < s[i + 1] - _t ? i : i + 1;
    put(edit.insert(j, now));
    _seek(edit.starts[j]);
  }

  Future<void> _freeze() async {
    await _player.stop();
    if (!mounted) return;
    setState(() {
      busy = 'Беру кадр…';
      _progress = null;
    });
    final c = _clip, t = math.min(_t, _len - 1), i = _i;
    final key = vault.editPictureId(keptAs);
    final ok = await _guard(() async {
      final at = c.seen(t - edit.starts[i]).at;
      final img = await _store.frame(c, c.back ? at - 1 : at);
      if (img == null) throw const MakeFailed('кадр не открылся');
      final f = await _store.fresh('.png');
      await VideoStore.writePng(img, f);
      await vault.storePlainAttachment(f, key);
      await f.delete();
      _store.photos[key] = img;
      return true;
    });
    if (!mounted) return;
    setState(() => busy = null);
    if (!ok) return;
    final still = Clip(
      key,
      0,
      soundRate * 2,
      photo: true,
      crop: c.crop,
      turns: c.turns,
      flip: c.flip,
      look: c.look,
      fill: c.fill,
    );
    final cut = edit.splitAt(t);
    final j = identical(cut, edit)
        ? (t - edit.starts[i] < c.length ~/ 2 ? i : i + 1)
        : i + 1;
    put(cut.insert(j, [still]));
    _seek(edit.starts[j]);
  }

  double? _ratio;

  Widget _framePanel() {
    final c = _clip;
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('cropOn'),
              icon: Icons.crop,
              label: 'Обрезать',
              on: _cropping,
              onTap: () {
                if (_player.playing) unawaited(_player.stop());
                setState(() => _cropping = !_cropping);
              },
            ),
            ToolButton(
              key: const Key('clipTurn'),
              icon: Icons.rotate_90_degrees_cw,
              label: 'Повернуть',
              onTap: () => _setClip(
                c.copyWith(
                  turns: (c.turns + (c.flip ? 3 : 1)) % 4,
                  crop: turnedCrop(c.crop),
                ),
                finish: true,
              ),
            ),
            ToolButton(
              key: const Key('clipFlip'),
              icon: Icons.flip,
              label: 'Зеркало',
              on: c.flip,
              onTap: () => _setClip(
                c.copyWith(
                  flip: !c.flip,
                  crop: Rect.fromLTRB(
                    1 - c.crop.right,
                    c.crop.top,
                    1 - c.crop.left,
                    c.crop.bottom,
                  ),
                ),
                finish: true,
              ),
            ),
            ToolButton(
              key: const Key('clipFill'),
              icon: Icons.fit_screen,
              label: 'Без полей',
              on: c.fill,
              onTap: () => _setClip(c.copyWith(fill: !c.fill), finish: true),
            ),
            ToolButton(
              icon: Icons.restart_alt,
              label: 'Сбросить',
              onTap: () => _setClip(
                c.copyWith(
                  crop: const Rect.fromLTRB(0, 0, 1, 1),
                  turns: 0,
                  flip: false,
                  fill: false,
                ),
                finish: true,
              ),
            ),
          ],
        ),
        if (_cropping)
          _chips([
            for (final (label, r) in const [
              ('Свободно', null),
              ('16:9', 16 / 9),
              ('9:16', 9 / 16),
              ('1:1', 1.0),
              ('4:5', 4 / 5),
              ('4:3', 4 / 3),
              ('21:9', 21 / 9),
            ])
              (
                label,
                _ratio == r,
                () {
                  setState(() => _ratio = r);
                  if (r == null) return;
                  final s = _store.sizeOf(c);
                  _setClip(
                    c.copyWith(
                      crop: CropFrame.fit(r, c.turns.isOdd ? s.flipped : s),
                    ),
                    finish: true,
                  );
                },
              ),
          ])
        else ...[
          _note('Двумя пальцами видео приближается'),
          _chips([
            for (final s in FrameShape.values)
              (s.label, edit.shape == s, () => put(edit.copyWith(shape: s))),
          ]),
        ],
        _which(
          () => _forAll(
            (x) => x.copyWith(
              crop: c.crop,
              turns: c.turns,
              flip: c.flip,
              fill: c.fill,
            ),
            'Кадр всех кусков такой же',
          ),
        ),
      ],
    );
  }

  static String _times(double v) =>
      '${v.toStringAsFixed(v < 1 ? 2 : 1).replaceFirst(RegExp(r'\.?0+$'), '')}×';

  Widget _speedPanel() {
    final c = _clip;
    if (c.photo) {
      return _note('Здесь фото. Сколько его показывать, есть в «Монтаж»');
    }
    // Even steps to the ear and eye: by how many times.
    double up(double v) => math.log(v) / math.ln2;
    double down(double v) {
      final x = math.pow(2, v).toDouble();
      return (x * 20).roundToDouble() / 20;
    }

    Widget slider(String name, double v, void Function(double) set) =>
        ValueSlider(
          key: Key('speed_$name'),
          label: name,
          value: up(v),
          min: -2,
          max: 2,
          show: (x) => _times(down(x)),
          onChanged: (x) => set(down(x)),
          onEnd: done,
        );

    return Column(
      children: [
        _chips([
          for (final v in const [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 4.0])
            (
              _times(v),
              c.speed == v && c.speedTo == null,
              () => _setClip(
                c.copyWith(speed: v, speedTo: () => null),
                finish: true,
              ),
            ),
        ]),
        slider(
          c.speedTo == null ? 'Скорость' : 'В начале',
          c.speed,
          (v) => _setClip(c.copyWith(speed: v)),
        ),
        if (c.speedTo != null)
          slider(
            'В конце',
            c.speedTo!,
            (v) => _setClip(c.copyWith(speedTo: () => v)),
          ),
        ToolRow(
          children: [
            ToolButton(
              key: const Key('speedRamp'),
              icon: Icons.trending_up,
              label: 'Меняется плавно',
              width: 120,
              on: c.speedTo != null,
              onTap: () => _setClip(
                c.copyWith(
                  speedTo: () => c.speedTo != null
                      ? null
                      : c.speed < 1
                      ? 1
                      : 0.5,
                ),
                finish: true,
              ),
            ),
            ToolButton(
              key: const Key('clipBack'),
              icon: Icons.fast_rewind,
              label: 'Задом наперёд',
              width: 120,
              on: c.back,
              onTap: () => _setClip(c.copyWith(back: !c.back), finish: true),
            ),
          ],
        ),
        _which(
          () => _forAll(
            (x) => x.photo
                ? x
                : x.copyWith(speed: c.speed, speedTo: () => c.speedTo),
            'Скорость всех кусков такая же',
          ),
        ),
      ],
    );
  }

  Widget _colorPanel() {
    final c = _clip, l = c.look;
    return Column(
      children: [
        _chips([
          (
            'Без фильтра',
            l.filter.isEmpty,
            () => _setClip(
              c.copyWith(look: l.copyWith(filter: '')),
              finish: true,
            ),
          ),
          for (final f in filters.keys)
            (
              f,
              l.filter == f,
              () => _setClip(
                c.copyWith(look: l.copyWith(filter: f, strength: 1)),
                finish: true,
              ),
            ),
        ]),
        if (l.filter.isNotEmpty)
          ValueSlider(
            label: 'Сила фильтра',
            value: l.strength,
            min: 0,
            max: 1,
            reset: 1,
            onChanged: (v) =>
                _setClip(c.copyWith(look: l.copyWith(strength: v))),
            onEnd: done,
          ),
        for (final t in videoTones)
          ValueSlider(
            key: Key('tone_${t.name}'),
            label: t.label,
            value: l[t],
            min: t.oneSided ? 0 : -1,
            onChanged: (v) => _setClip(c.copyWith(look: l.withTone(t, v))),
            onEnd: done,
          ),
        TextButton(
          onPressed: l.isPlain
              ? null
              : () => _setClip(c.copyWith(look: const Look()), finish: true),
          child: const Text('СБРОСИТЬ ЦВЕТ'),
        ),
        _which(
          () =>
              _forAll((x) => x.copyWith(look: l), 'Цвет всех кусков такой же'),
        ),
      ],
    );
  }

  void _addCaption(Layer l) {
    if (_player.playing) unawaited(_player.stop());
    final from = math.min(_t, math.max(0, _len - soundRate));
    final to = math.min(from + soundRate * 3, _len);
    put(edit.copyWith(captions: [...edit.captions, Caption(l, from, to)]));
    setState(() => _caption = edit.captions.length - 1);
  }

  Offset get _middle {
    final s = edit.outSize(_store.sizeOf, 720);
    return Offset(0.5, s.height / s.width * 0.5);
  }

  Widget _textPanel() {
    final i = _caption, cap = _picked;
    if (cap == null || i == null) {
      final low = _middle * 1.0 + Offset(0, _middle.dy * 0.6);
      return Column(
        children: [
          ToolRow(
            children: [
              ToolButton(
                key: const Key('videoText'),
                icon: Icons.title,
                label: 'Текст',
                width: 100,
                onTap: () async {
                  final t = await askLayerText(context, '');
                  if (t == null || t.trim().isEmpty || !mounted) return;
                  _addCaption(
                    Layer(
                      LayerKind.text,
                      text: t.trim(),
                      at: low,
                      size: 0.07,
                      color: Colors.white,
                    ),
                  );
                },
              ),
              ToolButton(
                key: const Key('videoPicture'),
                icon: Icons.add_photo_alternate,
                label: 'Картинка',
                width: 100,
                onTap: _addPicture,
              ),
            ],
          ),
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final e in layerEmoji)
                  InkWell(
                    onTap: () => _addCaption(
                      Layer(
                        LayerKind.text,
                        text: e,
                        at: _middle,
                        size: 0.15,
                        outline: false,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(e, style: const TextStyle(fontSize: 28)),
                    ),
                  ),
              ],
            ),
          ),
          _note(
            'Появится там, где линия, на 3 секунды. На ленте его можно '
            'двигать и тянуть за края',
          ),
        ],
      );
    }
    final l = cap.layer, text = l.kind == LayerKind.text;
    void set(Caption c, {bool finish = true}) {
      _setCaption(i, c);
      if (finish) done();
    }

    void layer(Layer x, {bool finish = true}) =>
        set(cap.copyWith(layer: x), finish: finish);
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('captionFrom'),
              icon: Icons.first_page,
              label: 'Начать тут',
              onTap: _t < cap.to - VideoEdit.least
                  ? () => set(cap.copyWith(from: _t))
                  : null,
            ),
            ToolButton(
              key: const Key('captionTo'),
              icon: Icons.last_page,
              label: 'Кончить тут',
              onTap: _t > cap.from + VideoEdit.least
                  ? () => set(cap.copyWith(to: _t))
                  : null,
            ),
            ToolButton(
              icon: Icons.all_inclusive,
              label: 'Всё видео',
              onTap: () => set(cap.copyWith(from: 0, to: _len)),
            ),
            if (text)
              ToolButton(
                icon: Icons.edit,
                label: 'Изменить',
                onTap: () async {
                  final t = await askLayerText(context, l.text);
                  if (t != null && t.trim().isNotEmpty && mounted) {
                    layer(l.copyWith(text: t.trim()));
                  }
                },
              ),
            if (text)
              ToolButton(
                icon: Icons.format_color_text,
                label: 'Обводка',
                on: l.outline && l.back == null,
                onTap: () =>
                    layer(l.copyWith(outline: !l.outline, back: () => null)),
              ),
            if (text)
              ToolButton(
                icon: Icons.font_download,
                label: 'Плашка',
                on: l.back != null,
                onTap: () => layer(
                  l.copyWith(
                    back: () => l.back != null
                        ? null
                        : l.color.computeLuminance() > 0.4
                        ? Colors.black87
                        : Colors.white,
                  ),
                ),
              ),
            ToolButton(
              icon: Icons.gradient,
              label: 'Мягко',
              on: cap.soft,
              onTap: () => set(cap.copyWith(soft: !cap.soft)),
            ),
            if (!text)
              ToolButton(
                icon: Icons.flip,
                label: 'Зеркало',
                onTap: () => layer(l.copyWith(mirrored: !l.mirrored)),
              ),
            ToolButton(
              key: const Key('captionDelete'),
              icon: Icons.delete,
              label: 'Удалить',
              onTap: () {
                _setCaption(i, null);
                done();
                setState(() => _caption = null);
              },
            ),
            ToolButton(
              key: const Key('captionDone'),
              icon: Icons.check,
              label: 'Готово',
              onTap: () => setState(() => _caption = null),
            ),
          ],
        ),
        ValueSlider(
          label: 'Размер',
          value: l.size,
          min: 0.02,
          max: text ? 0.4 : 1.5,
          reset: text ? 0.07 : 0.4,
          onChanged: (v) => layer(l.copyWith(size: v), finish: false),
          onEnd: done,
        ),
        if (text)
          ColorRow(
            value: l.color,
            onChanged: (c) => layer(l.copyWith(color: c)),
          )
        else
          ValueSlider(
            label: 'Видимость',
            value: l.opacity,
            min: 0.05,
            reset: 1,
            onChanged: (v) => layer(l.copyWith(opacity: v), finish: false),
            onEnd: done,
          ),
        _note('Двигается пальцем по кадру, двумя меняет размер и наклон'),
      ],
    );
  }

  Future<void> _addPicture() async {
    await _player.stop();
    if (!mounted) return;
    final got = await pickMedia(context, node, videos: false, many: false);
    if (got == null || !mounted) return;
    String? key;
    await _guard(() async {
      final k = vault.editPictureId(keptAs);
      if (got.files.isNotEmpty) {
        await vault.storePlainAttachment(got.files.first, k);
        await _services.discardPicked(got.files.first);
        await _picture(k);
        key = k;
      } else {
        await _picture(got.own.first.id);
        key = got.own.first.id;
      }
      return true;
    });
    if (key == null || !mounted) return;
    _addCaption(Layer(LayerKind.photo, photo: key!, at: _middle, size: 0.4));
  }

  Widget _soundPanel() {
    final i = _music;
    if (i != null && i < edit.music.length) {
      final m = edit.music[i], p = m.piece;
      void piece(Piece n) => _setMusic(i, m.copyWith(piece: n));
      final most = math.min(10.0, p.length / soundRate);
      return Column(
        children: [
          Text(
            m.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white),
          ),
          ToolRow(
            children: [
              ToolButton(
                icon: Icons.start,
                label: 'Начать тут',
                onTap: () {
                  _setMusic(i, m.copyWith(at: _t));
                  done();
                },
              ),
              ToolButton(
                key: const Key('musicCut'),
                icon: Icons.content_cut,
                label: 'Кончить тут',
                onTap:
                    _t > m.at + SoundEdit.least && _t < m.end - SoundEdit.least
                    ? () {
                        piece(p.split(_t - m.at).$1);
                        done();
                      }
                    : null,
              ),
              ToolButton(
                key: const Key('musicFit'),
                icon: Icons.straighten,
                label: 'До конца видео',
                width: 104,
                onTap: m.end > _len + SoundEdit.least && m.at < _len
                    ? () {
                        piece(
                          p
                              .split(_len - m.at)
                              .$1
                              .copyWith(
                                fadeOut: math.min(seconds(1.5), _len - m.at),
                              ),
                        );
                        done();
                      }
                    : null,
              ),
              ToolButton(
                key: const Key('musicDelete'),
                icon: Icons.delete,
                label: 'Убрать',
                onTap: () {
                  _setMusic(i, null);
                  done();
                  setState(() => _music = null);
                },
              ),
              ToolButton(
                icon: Icons.check,
                label: 'Готово',
                onTap: () => setState(() => _music = null),
              ),
            ],
          ),
          ValueSlider(
            key: const Key('musicVolume'),
            label: 'Громкость',
            value: p.volume,
            min: 0,
            max: 2,
            reset: 1,
            show: (v) => '${(v * 100).round()}%',
            onChanged: (v) => piece(p.copyWith(volume: v)),
            onEnd: done,
          ),
          if (most > 0.05)
            ValueSlider(
              label: 'Плавный конец',
              value: math.min(p.fadeOut / soundRate, most),
              min: 0,
              max: most,
              show: (v) => '${v.toStringAsFixed(1)} с',
              onChanged: (v) => piece(p.copyWith(fadeOut: seconds(v))),
              onEnd: done,
            ),
        ],
      );
    }
    final c = _clip, own = !c.photo && _store.heard(c.src);
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('musicAdd'),
              icon: Icons.library_music,
              label: 'Добавить музыку',
              width: 130,
              onTap: _addMusic,
            ),
            ToolButton(
              key: const Key('clipMute'),
              icon: c.volume == 0 ? Icons.volume_off : Icons.volume_up,
              label: 'Без звука',
              on: c.volume == 0,
              width: 90,
              onTap: own
                  ? () => _setClip(
                      c.copyWith(volume: c.volume == 0 ? 1 : 0),
                      finish: true,
                    )
                  : null,
            ),
          ],
        ),
        if (own)
          ValueSlider(
            key: const Key('clipVolume'),
            label: 'Громкость куска',
            value: c.volume,
            min: 0,
            max: 2,
            reset: 1,
            show: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _setClip(c.copyWith(volume: v)),
            onEnd: done,
          )
        else
          _note(c.photo ? 'У фото звука нет' : 'В этом куске звука нет'),
        _which(
          () => _forAll(
            (x) => x.copyWith(volume: c.volume),
            'Громкость всех кусков такая же',
          ),
        ),
        ValueSlider(
          label: 'Убрать шум',
          value: edit.noise,
          min: 0,
          onChanged: (v) => live(edit.copyWith(noise: v)),
          onEnd: done,
        ),
        ValueSlider(
          label: 'Выровнять громкость',
          value: edit.even,
          min: 0,
          onChanged: (v) => live(edit.copyWith(even: v)),
          onEnd: done,
        ),
      ],
    );
  }

  Future<void> _addMusic() async {
    await _player.stop();
    if (!mounted) return;
    final got = await pickSound(context, node);
    if (got == null || !mounted) return;
    setState(() {
      busy = 'Открываю звук…';
      _progress = null;
    });
    String? key;
    await _guard(() async {
      if (got.own != null) {
        if (await _store.sound.load(got.own!.id, got.own!.id)) {
          key = got.own!.id;
        }
      } else {
        final k = vault.editPictureId(keptAs);
        if (await _store.sound.loadFile(k, got.file!)) {
          await vault.storePlainAttachment(got.file!, k);
          key = k;
        }
      }
      if (key == null) {
        Toasts.instance.show('В этом файле нет звука, который можно открыть');
      }
      return true;
    });
    if (got.file != null) await _services.discardPicked(got.file!);
    if (!mounted) return;
    setState(() => busy = null);
    if (key == null) return;
    final n = _store.sound.sounds[key]!.frames;
    final at = _t >= _len - soundRate ~/ 2 ? 0 : _t;
    var p = Piece(key!, 0, n, volume: 0.6);
    // Music goes away softly with the end of the video.
    if (at + n > _len) {
      p = p.split(_len - at).$1;
      p = p.copyWith(fadeOut: math.min(seconds(1.5), p.length ~/ 2));
    }
    put(edit.copyWith(music: [...edit.music, Over(p, at, got.name)]));
    setState(() => _music = edit.music.length - 1);
  }

  Widget _changePanel() {
    final i = _i, c = _clip;
    return Column(
      children: [
        if (edit.line.length < 2)
          _note('Переходы появятся между кусками: разделите видео или добавьте')
        else if (i == 0)
          _note(
            'Поставьте линию на второй кусок или дальше: '
            'переход стоит перед куском',
          )
        else ...[
          _note('Перед куском ${i + 1}'),
          _chips([
            for (final t in Transit.values)
              (
                t.label,
                c.transit == t,
                () {
                  _setClip(c.copyWith(transit: t), finish: true);
                  if (t == Transit.none) return;
                  // Seen at once.
                  _seek(edit.starts[i] - soundRate);
                  unawaited(_play());
                },
              ),
          ]),
          _which(
            () => _forAll(
              (x) => x.copyWith(transit: c.transit),
              'Все переходы такие же',
            ),
          ),
        ],
        ToolRow(
          children: [
            ToolButton(
              key: const Key('fadeIn'),
              icon: Icons.wb_twilight,
              label: 'Из темноты в начале',
              width: 150,
              on: edit.fadeIn,
              onTap: () => put(edit.copyWith(fadeIn: !edit.fadeIn)),
            ),
            ToolButton(
              key: const Key('fadeOut'),
              icon: Icons.nights_stay,
              label: 'В темноту в конце',
              width: 150,
              on: edit.fadeOut,
              onTap: () => put(edit.copyWith(fadeOut: !edit.fadeOut)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _outPanel() {
    final (a, b) = _piece;
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('outFrame'),
              icon: Icons.photo_camera,
              label: 'Кадр в фото',
              width: 100,
              onTap: _frameOut,
            ),
            ToolButton(
              key: const Key('outSound'),
              icon: Icons.audiotrack,
              label: 'Звук отдельно',
              width: 100,
              onTap: _soundOut,
            ),
            ToolButton(
              key: const Key('outGif'),
              icon: Icons.gif_box,
              label: 'GIF',
              width: 100,
              onTap: _gifOut,
            ),
          ],
        ),
        _note(
          'Всё добавится в эту же заметку, правка останется открытой. '
          'В GIF войдёт ${_mark == null ? 'кусок под линией' : 'отмеченное'}: '
          '${fineTime(math.min(b - a, gifMost))}, без звука',
        ),
      ],
    );
  }

  Widget _tools() => SizedBox(
    height: 62,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final t in _Tool.values)
            ToolButton(
              key: Key('videoTool_${t.name}'),
              icon: t.icon,
              label: t.label,
              on: t == _tool,
              onTap: () => setState(() {
                _tool = t;
                _cropping = false;
                _caption = _music = null;
                if (t != _Tool.cut && t != _Tool.out) _mark = null;
              }),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => EditorFrame(
    s: this,
    error: _error,
    loading: _joining ? 'Открываю файлы…' : 'Открываю видео…',
    compare: IconButton(
      key: const Key('videoCompare'),
      tooltip: 'Без цвета и надписей',
      color: _original ? context.accent : Colors.white,
      icon: const Icon(Icons.compare),
      onPressed: ready ? () => setState(() => _original = !_original) : null,
    ),
    onSave: _save,
    progress: _progress,
    onStop: _stopWork,
    body: () => Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _view(),
              if (!_cropping)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: IconButton(
                    key: const Key('videoBig'),
                    tooltip: _big ? 'Вернуть панели' : 'На весь экран',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black45,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(_big ? Icons.fullscreen_exit : Icons.fullscreen),
                    onPressed: () => setState(() => _big = !_big),
                  ),
                ),
            ],
          ),
        ),
        _transport(),
        if (!_big) ...[
          _strip(),
          // As high as it needs: the rest is for the picture.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 176),
            child: SingleChildScrollView(
              key: ValueKey(_tool),
              child: SizedBox(width: double.infinity, child: _panel()),
            ),
          ),
          _tools(),
        ],
      ],
    ),
  );
}

/// How big and how good the saved video is.
class _OptionsSheet extends StatefulWidget {
  final int side;
  final int Function(MakeOptions o) weigh;
  const _OptionsSheet({required this.side, required this.weigh});
  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  late int _side = widget.side;
  static double _quality = 0;
  static bool _hevc = false;

  MakeOptions get _o =>
      MakeOptions(side: _side, quality: _quality, hevc: _hevc);

  static String _mb(int bytes) {
    final v = bytes / (1 << 20);
    return v < 10
        ? v.toStringAsFixed(1).replaceFirst('.', ',')
        : '${v.round()}';
  }

  @override
  Widget build(BuildContext context) {
    Widget chips<T>(List<(String, T)> all, T now, void Function(T) set) => Wrap(
      spacing: 6,
      children: [
        for (final (label, v) in all)
          ChoiceChip(
            label: Text(label),
            selected: v == now,
            showCheckmark: false,
            onSelected: (_) => setState(() => set(v)),
          ),
      ],
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Размер кадра'),
            chips(
              [
                ('Как есть (${widget.side}p)', widget.side),
                for (final s in const [1080, 720, 480])
                  if (s < widget.side) ('${s}p', s),
              ],
              _side,
              (v) => _side = v,
            ),
            const SizedBox(height: 10),
            const Text('Качество'),
            chips(
              const [
                ('Как в исходном', 0.0),
                ('Лучше', 0.2),
                ('Обычное', 0.12),
                ('Легче', 0.07),
              ],
              _quality,
              (v) => _quality = v,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _hevc,
              title: const Text('Меньше места (H.265)'),
              subtitle: const Text('Старые телефоны могут не показать'),
              onChanged: (v) => setState(() => _hevc = v),
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('makeVideo'),
                onPressed: () => Navigator.pop(context, _o),
                child: Text('Дальше (около ${_mb(widget.weigh(_o))} МБ)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StripPainter extends CustomPainter {
  final VideoEdit edit;
  final VideoStore store;
  final int t, now;
  final double left, per;
  final int? mark, caption, music;
  final bool handles, lifted;
  final Color accent;
  const _StripPainter({
    required this.edit,
    required this.store,
    required this.t,
    required this.left,
    required this.per,
    required this.mark,
    required this.now,
    required this.handles,
    required this.lifted,
    required this.caption,
    required this.music,
    required this.accent,
  });

  static const _ruler = VideoEditorScreenState._rulerH;
  static const _clipH = VideoEditorScreenState._clipH;
  static const _rowH = VideoEditorScreenState._rowH;

  double _x(num s) => (s - left) / per;

  @override
  void paint(Canvas c, Size size) {
    c.clipRect(Offset.zero & size);
    _times(c, size);
    final s = edit.starts;
    for (final (i, clip) in edit.line.indexed) {
      final r = Rect.fromLTRB(
        _x(s[i]) + 0.75,
        _ruler,
        _x(s[i + 1]) - 0.75,
        _ruler + _clipH,
      );
      if (r.right < 0 || r.left > size.width) continue;
      _frames(c, size, clip, r);
    }
    for (final (i, clip) in edit.line.indexed) {
      if (i == 0 || clip.transit == Transit.none) continue;
      final p = Offset(_x(s[i]), _ruler + _clipH / 2);
      c.save();
      c.translate(p.dx, p.dy);
      c.rotate(math.pi / 4);
      final q = Rect.fromCenter(center: Offset.zero, width: 14, height: 14);
      c.drawRect(q.inflate(1.5), Paint()..color = Colors.black);
      c.drawRect(q, Paint()..color = Colors.white);
      c.restore();
    }
    final on = Rect.fromLTRB(
      _x(s[now]),
      _ruler,
      _x(s[now + 1]),
      _ruler + _clipH,
    );
    if (lifted) {
      final dim = Paint()..color = Colors.black54;
      c.drawRect(Rect.fromLTRB(0, on.top, on.left, on.bottom), dim);
      c.drawRect(Rect.fromLTRB(on.right, on.top, size.width, on.bottom), dim);
    }
    if (edit.line.length > 1 || handles) {
      c.drawRRect(
        RRect.fromRectAndRadius(on.deflate(1), const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = accent,
      );
    }
    if (handles) {
      for (final x in [on.left + 5, on.right - 5]) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(x, on.center.dy),
              width: 9,
              height: _clipH - 4,
            ),
            const Radius.circular(4),
          ),
          Paint()..color = accent,
        );
        c.drawLine(
          Offset(x, on.center.dy - 8),
          Offset(x, on.center.dy + 8),
          Paint()
            ..color = Colors.black87
            ..strokeWidth = 1.6,
        );
      }
    }
    _row(c, size, _ruler + _clipH + 3, [
      for (final (i, k) in edit.captions.indexed)
        (
          k.from,
          math.min(k.to, s.last),
          k.layer.kind == LayerKind.text ? k.layer.text : 'Картинка',
          i == caption,
        ),
    ], const Color(0xFF7E57C2));
    _row(c, size, _ruler + _clipH + _rowH + 5, [
      for (final (i, m) in edit.music.indexed)
        (m.at, math.min(m.end, s.last), '♪ ${m.name}', i == music),
    ], const Color(0xFF00897B));
    final m = mark;
    if (m != null) {
      c.drawRect(
        Rect.fromLTRB(
          _x(math.min(m, t)),
          _ruler,
          _x(math.max(m, t)),
          _ruler + _clipH,
        ),
        Paint()..color = const Color(0x66FF3B30),
      );
    }
    final line = Paint()
      ..color = Colors.white
      ..strokeWidth = 2;
    c.drawLine(Offset(_x(t), _ruler - 4), Offset(_x(t), size.height), line);
    c.drawCircle(Offset(_x(t), _ruler - 4), 4, line);
  }

  void _frames(Canvas c, Size size, Clip clip, Rect r) {
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(r, const Radius.circular(6)));
    c.drawRect(r, Paint()..color = const Color(0xFF2C2C2C));
    final f = store.sizeOf(clip);
    final w = (_clipH * f.width / f.height).clamp(24.0, 130.0);
    for (var x = r.left; x < r.right; x += w) {
      if (x + w < 0 || x > size.width) continue;
      final at = clip.seen(((x + w / 2 - r.left) * per).round()).at;
      final img = store.thumb(clip.src, at ~/ soundRate);
      if (img == null) continue;
      final from = Size(img.width.toDouble(), img.height.toDouble());
      final to = Rect.fromLTWH(x, r.top, w, r.height);
      final fit = applyBoxFit(BoxFit.cover, from, to.size);
      c.drawImageRect(
        img,
        Alignment.center.inscribe(fit.source, Offset.zero & from),
        to,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    final marks = [
      if (clip.speedTo != null)
        '${VideoEditorScreenState._times(clip.speed)}→'
            '${VideoEditorScreenState._times(clip.speedTo!)}'
      else if (clip.speed != 1)
        VideoEditorScreenState._times(clip.speed),
      if (clip.back) 'назад',
      if (!clip.photo && clip.volume == 0) 'без звука',
    ].join(' · ');
    if (marks.isNotEmpty && r.width > 40) {
      final p = _label(marks, r.width - 26, Colors.white);
      final at = Offset(math.max(r.left, 0) + 14, r.bottom - p.height - 4);
      c.drawRRect(
        RRect.fromRectAndRadius(
          (at & p.size).inflate(2.5),
          const Radius.circular(3),
        ),
        Paint()..color = Colors.black54,
      );
      p.paint(c, at);
    }
    c.restore();
  }

  TextPainter _label(String s, double width, Color color) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(color: color, fontSize: 11),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: math.max(1, width));

  void _row(
    Canvas c,
    Size size,
    double y,
    List<(int, int, String, bool)> all,
    Color color,
  ) {
    for (final (a, b, name, on) in all) {
      final r = Rect.fromLTRB(
        _x(a),
        y,
        math.max(_x(b), _x(a) + 8),
        y + _rowH - 3,
      );
      if (r.right < 0 || r.left > size.width) continue;
      final q = RRect.fromRectAndRadius(r, const Radius.circular(5));
      c.drawRRect(q, Paint()..color = color);
      if (on) {
        c.drawRRect(
          q,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = Colors.white,
        );
      }
      if (r.width > 24) {
        c.save();
        c.clipRRect(q);
        final from = math.max(r.left, 0.0) + 7;
        _label(
          name.replaceAll('\n', ' '),
          r.right - from - 5,
          Colors.white,
        ).paint(c, Offset(from, y + 4));
        c.restore();
      }
    }
  }

  void _times(Canvas c, Size size) {
    var step = 0.1;
    for (final s in const [
      0.1,
      0.2,
      0.5,
      1.0,
      2.0,
      5.0,
      10.0,
      30.0,
      60.0,
      300.0,
    ]) {
      step = s;
      if (s * soundRate / per >= 58) break;
    }
    final end = edit.length / soundRate;
    final first = math.max(0, (left / soundRate / step).floor());
    for (var i = first; i * step <= end + 0.001; i++) {
      final v = i * step, x = _x(v * soundRate);
      if (x > size.width) break;
      final m = v ~/ 60, s = v - m * 60;
      final text = step < 1
          ? '$m:${s.toStringAsFixed(1).padLeft(4, '0')}'
          : '$m:${s.round().toString().padLeft(2, '0')}';
      _label(text, 60, Colors.white38).paint(c, Offset(x + 3, 1));
      c.drawLine(
        Offset(x, 2),
        Offset(x, _ruler - 4),
        Paint()..color = Colors.white24,
      );
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) => true;
}
