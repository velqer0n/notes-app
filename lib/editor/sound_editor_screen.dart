import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import '../ui/app_scope.dart';
import '../ui/theme.dart';
import '../ui/widgets/audio_player.dart' show soundTitle;
import '../ui/widgets/now_playing.dart';
import '../ui/widgets/toasts.dart';
import 'edit_session.dart';
import 'editor_widgets.dart';
import 'sound_edit.dart';
import 'sound_engine.dart';
import 'sound_store.dart';
import 'time_pad.dart';

/// Opens the sound [a] of [node] in the editor; null: nothing was saved.
Future<EditedFile?> editSound(
  BuildContext context,
  Node node,
  Attachment a,
) async {
  final r = await Navigator.push<EditedFile>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => SoundEditorScreen(node: node, attachment: a),
    ),
  );
  if (r != null && !r.fresh) await _forget(a);
  return r;
}

/// The player has the old sound loaded: it starts anew next time.
Future<void> _forget(Attachment a) async {
  final np = NowPlaying.instance;
  if (np.current?.id == a.id) await np.stop();
}

/// Puts the untouched file back in place of an edited one.
Future<Attachment?> revertFile(Vault vault, Attachment a) async {
  final was = await vault.revertEdited(a);
  if (was != null) {
    await _forget(a);
    Toasts.instance.show('Оригинал вернулся');
  }
  return was;
}

enum _Tool {
  cut(Icons.content_cut, 'Обрезка'),
  volume(Icons.volume_up, 'Громкость'),
  speed(Icons.speed, 'Скорость'),
  eq(Icons.equalizer, 'Эквалайзер'),
  clean(Icons.cleaning_services, 'Чистка'),
  effects(Icons.surround_sound, 'Эффекты'),
  add(Icons.library_music, 'Добавить');

  final IconData icon;
  final String label;
  const _Tool(this.icon, this.label);
}

int _hundredths(int samples) => (samples * 100 / soundRate).round();

/// «1:02.35».
String fineTime(int samples) {
  final c = _hundredths(samples);
  final m = c ~/ 6000, s = c ~/ 100 % 60;
  return '$m:${s.toString().padLeft(2, '0')}.'
      '${(c % 100).toString().padLeft(2, '0')}';
}

class SoundEditorScreen extends StatefulWidget {
  final Node node;
  final Attachment attachment;
  const SoundEditorScreen({
    super.key,
    required this.node,
    required this.attachment,
  });

  @override
  State<SoundEditorScreen> createState() => SoundEditorScreenState();
}

class SoundEditorScreenState extends State<SoundEditorScreen>
    with WidgetsBindingObserver, EditSession<SoundEdit, SoundEditorScreen> {
  late final PlatformServices _services;
  late final SoundStore _store;
  late final EditPlayer _player;
  String? _error;
  double? _progress;
  Completer<void>? _stop;

  _Tool _tool = _Tool.cut;

  /// What is chosen, in samples of the result; null: nothing.
  (int, int)? _sel;
  List<Piece> _copied = const [];

  /// The sound over the others that is chosen.
  int? _over;
  bool _original = false;

  /// Begins again when it comes to the end.
  bool _loop = false;

  // The view: what the left edge shows, and samples to a pixel.
  double _left = 0, _per = 0, _width = 1, _most = 0;

  @override
  Node get node => widget.node;
  @override
  Attachment get file => widget.attachment;
  @override
  Map<String, dynamic> pack(SoundEdit e) => e.toJson();
  @override
  Set<String> filesOf(SoundEdit e) => e.files;

  int get _len => edit.length;
  int get _whole => _store.sounds['']!.frames;
  SoundEdit get _heard => _original ? SoundEdit.whole(_whole) : edit;

  @override
  Future<void> openFile() async {
    _services = context.services;
    _store = SoundStore(vault, _services);
    _player = EditPlayer(_services)
      ..onEnd = () {
        if (_loop && mounted && busy == null) unawaited(_play());
      };
    unawaited(NowPlaying.instance.pause());
    try {
      final (saved, draft) = await savedEdits(SoundEdit.fromJson);
      final id = saved == null ? file.id : file.orig!;
      if (!await _store.load('', id)) {
        if (mounted) setState(() => _error = 'Этот звук не открылся');
        return;
      }
      for (final f in {...?saved?.files, ...?draft?.files}) {
        try {
          await _store.load(f, f);
        } catch (_) {
          // Deleted since: silence is there instead.
        }
      }
      if (!mounted) return;
      begin(saved ?? SoundEdit.whole(_whole), draft);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = noSpace(e)
            ? 'Не хватает места на телефоне, чтобы открыть звук'
            : 'Этот звук не открылся',
      );
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    _player.dispose();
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

  Timer? _again;
  @override
  void onEdit() {
    final s = _sel, len = _len;
    if (s != null) {
      final a = math.min(s.$1, len), b = math.min(s.$2, len);
      _sel = b - a < SoundEdit.least ? null : (a, b);
    }
    if (_over != null && _over! >= edit.over.length) _over = null;
    if (_player.at > len) _player.moveTo(len);
    if (_player.playing) {
      // What plays follows the change.
      _again?.cancel();
      _again = Timer(const Duration(milliseconds: 120), () {
        if (mounted && _player.playing) unawaited(_play());
      });
    }
    _clampView();
  }

  Future<void> _play() async {
    final e = _heard;
    var from = math.min(_player.at, e.length);
    int? to;
    final s = _original ? null : _sel;
    // Put outside of what is chosen by a tap: it is heard from there.
    if (s != null && from >= s.$1 && from <= s.$2) {
      if (from >= s.$2 - 480) from = s.$1;
      to = s.$2;
    } else if (from >= e.length - 480) {
      from = 0;
    }
    if (!await _player.play(e, _store.sources, from, to: to)) {
      Toasts.instance.show('Не получилось включить звук');
    }
  }

  // --------------------------------------------------------------- saving

  Future<bool> _render(File out) async {
    final pcm = File('${(await _store.dir()).path}/${newId()}.pcm');
    final stop = _stop = Completer<void>();
    try {
      final ok = await renderSound(
        edit,
        _store.sources,
        pcm.path,
        stop: stop.future,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!ok) return false;
      if (mounted) setState(() => _progress = null);
      final done = await _services.soundEncode(pcm, out, rate: soundRate);
      if (stop.isCompleted) return false;
      if (!done) {
        final free = await _services.freeSpace();
        throw free != null && free < (1 << 22)
            ? 'No space'
            : 'звук не записался';
      }
      return true;
    } finally {
      if (await pcm.exists()) await pcm.delete();
    }
  }

  /// What is chosen, as a sound of its own in the same note.
  Future<void> _apart() async {
    final s = _sel;
    if (s == null) return;
    await _player.stop();
    if (!mounted) return;
    setState(() => busy = 'Сохраняю кусок…');
    final out = File('${(await _store.dir()).path}/${newId()}.m4a');
    var ok = false;
    try {
      final whole = edit;
      edit = whole.keep(s.$1, s.$2);
      try {
        ok = await _render(out);
      } finally {
        edit = whole;
      }
      if (ok) {
        await vault.addFileAttachment(
          node,
          out,
          kind: AttachmentKind.audio,
          name: editedName(
            file.name,
            node.attachments.map((x) => x.name),
            ext: '.m4a',
          ),
        );
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => busy = null);
    if (_stop!.isCompleted) return;
    Toasts.instance.show(
      ok
          ? 'Кусок добавлен в заметку отдельным звуком'
          : 'Не получилось сохранить кусок',
    );
  }

  /// Whether nothing is heard of what is chosen.
  bool get _hushed {
    final s = _sel;
    return s != null && edit.slice(s.$1, s.$2).every((p) => p.volume == 0);
  }

  void _hush() {
    final s = _sel;
    if (s == null) return;
    final to = _hushed ? 1.0 : 0.0;
    put(edit.change(s.$1, s.$2, (p) => p.copyWith(volume: to)).$1);
  }

  Future<void> _goTo() async {
    final t = await askMoment(
      context,
      now: math.min(_player.at, _heard.length),
      length: _heard.length,
      rate: soundRate,
    );
    if (t == null || !mounted) return;
    _player.moveTo(t);
    final x = _x(t);
    if (x < 0 || x > _width) {
      setState(() {
        _left = t - _width * _per / 2;
        _clampView();
      });
    }
    if (_player.playing) unawaited(_play());
  }

  void _stopSaving() {
    if (!(_stop?.isCompleted ?? true)) _stop!.complete();
    unawaited(_services.soundStop());
  }

  Future<void> _save() async {
    if (edit.isPlain(_whole) && !changed) {
      Toasts.instance.show('Пока ничего не изменено');
      return;
    }
    if (_len < seconds(0.05)) {
      Toasts.instance.show('Ничего не осталось: сохранять нечего');
      return;
    }
    await _player.stop();
    if (!mounted) return;
    final how = await askWhere();
    if (how == null || !mounted) return;
    setState(() => busy = 'Сохраняю…');
    final out = File('${(await _store.dir()).path}/${newId()}.m4a');
    await keepResult(
      how,
      '.m4a',
      () => _render(out),
      () => out,
      fresh: 'Сохранено новым звуком',
      replaced: 'Звук заменён',
    );
  }

  Future<void> _ringtone() async {
    await _player.stop();
    if (!mounted) return;
    setState(() => busy = 'Готовлю мелодию…');
    final out = File('${(await _store.dir()).path}/${newId()}.m4a');
    var ok = false;
    try {
      // Only what is chosen, when something is.
      final whole = edit, s = _sel;
      if (s != null) edit = whole.keep(s.$1, s.$2);
      try {
        ok =
            await _render(out) &&
            await _services.saveRingtone(out, soundTitle(file.name));
      } finally {
        edit = whole;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => busy = null);
    if (_stop!.isCompleted) return;
    Toasts.instance.show(
      ok
          ? 'Мелодия добавлена. Выбрать её: настройки телефона, «Звук», '
                '«Мелодия звонка»'
          : 'Не получилось добавить мелодию',
    );
  }

  // ----------------------------------------------------------------- view

  double get _fit => math.max(1, _len) / _width;

  void _clampView() {
    final most = _fit;
    // All of it in view stays all of it when it grows.
    _per = _per == 0 || _per == _most
        ? most
        : _per.clamp(math.min(4, most), most);
    _most = most;
    _left = _left.clamp(0, math.max(0, _len - _per * _width)).toDouble();
  }

  int _at(double x) => (_left + x * _per).round().clamp(0, _len);
  double _x(num t) => (t - _left) / _per;

  void _zoomBy(double k, double x) {
    setState(() {
      final t = _left + x * _per;
      _per /= k;
      _clampView();
      _left = t - x * _per;
      _clampView();
    });
  }

  @override
  Widget build(BuildContext context) => EditorFrame(
    s: this,
    error: _error,
    loading: 'Открываю звук…',
    progress: _progress,
    onStop: _stopSaving,
    onSave: _save,
    compare: IconButton(
      key: const Key('editorCompare'),
      tooltip: 'Слушать оригинал',
      icon: Icon(
        Icons.compare,
        color: _original ? context.accent : Colors.white,
      ),
      onPressed: !ready || busy != null
          ? null
          : () {
              setState(() => _original = !_original);
              _player.moveTo(math.min(_player.at, _heard.length));
              if (_player.playing) unawaited(_play());
              Toasts.instance.show(
                _original ? 'Играет, как было' : 'Играет с правками',
              );
            },
    ),
    body: () => Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (c, box) {
              if (box.maxWidth != _width) {
                _width = box.maxWidth;
                _per = 0;
              }
              _clampView();
              return ListenableBuilder(
                listenable: _player,
                builder: (c, _) {
                  _follow();
                  return Column(
                    children: [
                      _mini(),
                      Expanded(child: _wave()),
                      if (edit.over.isNotEmpty) _lanes(),
                      _transport(),
                    ],
                  );
                },
              );
            },
          ),
        ),
        _selRow(),
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: 118,
            maxHeight: MediaQuery.sizeOf(context).height * 0.34,
          ),
          child: SingleChildScrollView(child: _panel()),
        ),
        const Divider(height: 1, color: Colors.white12),
        ToolRow(
          children: [
            for (final t in _Tool.values)
              ToolButton(
                key: Key('tool_${t.name}'),
                icon: t.icon,
                label: t.label,
                on: t == _tool,
                onTap: () => setState(() => _tool = t),
              ),
          ],
        ),
      ],
    ),
  );

  /// Keeps what plays in view.
  void _follow() {
    if (!_player.playing || _original) return;
    final x = _x(_player.at);
    if (x < 0 || x > _width * 0.92) {
      _left = _player.at - _width * _per * 0.1;
      _clampView();
    }
  }

  /// The whole sound, small: what of it is in view.
  Widget _mini() => GestureDetector(
    key: const Key('soundMini'),
    behavior: HitTestBehavior.opaque,
    onTapDown: (d) => _look(d.localPosition.dx),
    onHorizontalDragUpdate: (d) => _look(d.localPosition.dx),
    child: Padding(
      padding: const EdgeInsets.only(top: 4),
      child: CustomPaint(
        size: Size(_width, 34),
        painter: _Wave(
          edit: _heard,
          peaks: _store.peaks,
          left: 0,
          per: math.max(1, _heard.length) / _width,
          accent: context.accent,
          at: _player.at,
          window: _original ? null : (_left, _left + _per * _width),
          small: true,
        ),
      ),
    ),
  );

  void _look(double x) => setState(() {
    _left = x * _fit - _per * _width / 2;
    _clampView();
  });

  double _per0 = 1, _t0 = 0;
  int _anchor = 0, _fingers = 0;

  /// Which end a finger holds: 0 — none (a new choice), 1 — start, 2 — end.
  int _grip = 0;
  bool _moved = false;

  /// Chosen before this touch: kept until a new piece is plainly drawn.
  (int, int)? _was;
  static const _plain = 40;

  /// Where the finger came down: a drag is known only a little later.
  double _down = 0;

  Widget _wave() => Listener(
    onPointerDown: (e) => _down = e.localPosition.dx,
    child: _waveTouch(),
  );

  Widget _waveTouch() => GestureDetector(
    key: const Key('soundWave'),
    behavior: HitTestBehavior.opaque,
    onScaleStart: (d) {
      final x = d.pointerCount > 1 ? d.localFocalPoint.dx : _down, s = _sel;
      _fingers = math.max(_fingers, d.pointerCount);
      _per0 = _per;
      _t0 = _left + x * _per;
      _moved = false;
      _was = s;
      _grip = 0;
      if (s != null) {
        final a = (_x(s.$1) - x).abs(), b = (_x(s.$2) - x).abs();
        if (math.min(a, b) < 26) _grip = a < b ? 1 : 2;
      }
      _anchor = switch (_grip) {
        1 => s!.$2,
        2 => s!.$1,
        _ => _snap(_at(x)),
      };
    },
    onScaleUpdate: (d) {
      _fingers = math.max(_fingers, d.pointerCount);
      final x = d.localFocalPoint.dx;
      if (d.pointerCount > 1) {
        setState(() {
          _per = _per0 / d.scale;
          _clampView();
          _left = _t0 - x * _per;
          _clampView();
        });
        return;
      }
      // A finger left from a pinch chooses nothing.
      if (_fingers > 1 || _original) return;
      if (!_moved && _grip == 0 && _was != null && (x - _down).abs() < _plain) {
        return;
      }
      _moved = true;
      final t = _snap(_at(x));
      setState(() => _sel = (math.min(_anchor, t), math.max(_anchor, t)));
      // At the edge the view goes along.
      if (x < 18) _left -= _per * 8;
      if (x > _width - 18) _left += _per * 8;
      _clampView();
    },
    onScaleEnd: (d) {
      if (d.pointerCount > 0) return;
      _fingers = 0;
      final s = _sel;
      if (s != null && s.$2 - s.$1 < SoundEdit.least) {
        setState(() => _sel = _was);
      }
      if (_moved) _listenHere();
      if (_moved && _player.playing) unawaited(_play());
    },
    onTapUp: (d) {
      _fingers = 0;
      final t = _original
          ? (d.localPosition.dx * _heard.length / _width).round()
          : _at(d.localPosition.dx);
      setState(() => _over = null);
      _player.moveTo(t);
      if (_player.playing) unawaited(_play());
    },
    child: ClipRect(
      child: CustomPaint(
        size: Size.infinite,
        painter: _Wave(
          edit: _heard,
          peaks: _store.peaks,
          left: _original ? 0 : _left,
          per: _original ? math.max(1, _heard.length) / _width : _per,
          accent: context.accent,
          at: _player.at,
          sel: _original ? null : _sel,
        ),
      ),
    ),
  );

  /// What was just chosen is what is heard next.
  void _listenHere() {
    final s = _sel, at = _player.at;
    if (s != null && (at < s.$1 || at > s.$2)) _player.moveTo(s.$1);
  }

  /// The start, the end or the length, set on wheels.
  Future<void> _type(String what) async {
    final s = _sel;
    if (s == null) return;
    int t(int hundredths) => hundredths * soundRate ~/ 100;
    (int, int) with_(int h) => switch (what) {
      'from' => (t(h), s.$2),
      'to' => (s.$1, math.min(t(h), _len)),
      _ => (s.$1, math.min(s.$1 + t(h), _len)),
    };
    final h = await askTime(
      context,
      title: switch (what) {
        'from' => 'Начало куска',
        'to' => 'Конец куска',
        _ => 'Длина куска',
      },
      now: _hundredths(switch (what) {
        'from' => s.$1,
        'to' => s.$2,
        _ => s.$2 - s.$1,
      }),
      most: _hundredths(_len),
      wrong: (h) {
        // The shown end is rounded: a hundredth over it is still the end.
        final over =
            (what == 'length' ? s.$1 + t(h) : t(h)) > _len + soundRate ~/ 100;
        if (over) return 'Весь звук — ${fineTime(_len)}';
        final (a, b) = with_(h);
        if (b - a >= SoundEdit.least) return null;
        return switch (what) {
          'from' => 'Начало должно быть раньше конца: ${fineTime(s.$2)}',
          'to' => 'Конец должен быть позже начала: ${fineTime(s.$1)}',
          _ => 'Слишком коротко',
        };
      },
    );
    if (h == null || !mounted || _sel != s) return;
    setState(() => _sel = with_(h));
    _listenHere();
    if (_player.playing) unawaited(_play());
  }

  Widget _typed(String what, String shown, {Key? key, TextStyle? style}) =>
      InkWell(
        key: Key('type_$what'),
        borderRadius: BorderRadius.circular(6),
        onTap: () => _type(what),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white12,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            shown,
            key: key,
            style: style ?? const TextStyle(color: Colors.white),
          ),
        ),
      );

  /// To a joint nearby or to where it plays.
  int _snap(int t) {
    for (final s in [...edit.starts, _player.at]) {
      if ((s - t).abs() < _per * 7) return s;
    }
    return t;
  }

  /// Sounds over the others, each in its line: dragged to where it starts.
  Widget _lanes() => SizedBox(
    height: math.min(3, edit.over.length) * 34.0,
    child: SingleChildScrollView(
      child: Column(
        children: [
          for (final (i, o) in edit.over.indexed)
            GestureDetector(
              key: Key('overLane_$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() {
                _over = i;
                _tool = _Tool.add;
              }),
              onHorizontalDragStart: (_) => setState(() {
                _over = i;
                _tool = _Tool.add;
              }),
              onHorizontalDragUpdate: (d) {
                final now = edit.over[i];
                _setOver(
                  i,
                  now.copyWith(
                    at: (now.at + d.delta.dx * _per).round().clamp(0, _len),
                  ),
                );
              },
              onHorizontalDragEnd: (_) => done(),
              child: CustomPaint(
                size: Size(_width, 34),
                painter: _Lane(
                  o,
                  _store.peaks,
                  _left,
                  _per,
                  i == _over ? context.accent : const Color(0xFF6FA8DC),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  void _setOver(int i, Over? o) => live(
    edit.copyWith(
      over: [
        for (final (k, x) in edit.over.indexed)
          if (k != i) x else ?o,
      ],
    ),
  );

  Widget _transport() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Row(
      children: [
        SizedBox(
          width: 96,
          child: InkWell(
            key: const Key('soundGoTo'),
            borderRadius: BorderRadius.circular(8),
            onTap: _goTo,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
              child: Text(
                '${fineTime(_player.at)}\n${fineTime(_heard.length)}',
                key: const Key('soundTimes'),
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ),
          ),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'В начало',
          color: Colors.white,
          icon: const Icon(Icons.skip_previous),
          onPressed: () {
            _player.moveTo(_original ? 0 : _sel?.$1 ?? 0);
            if (_player.playing) unawaited(_play());
          },
        ),
        IconButton.filled(
          key: const Key('soundPlay'),
          tooltip: _player.playing ? 'Пауза' : 'Слушать',
          iconSize: 30,
          icon: Icon(_player.playing ? Icons.pause : Icons.play_arrow),
          onPressed: _player.playing ? _player.stop : _play,
        ),
        IconButton(
          key: const Key('soundLoop'),
          tooltip: 'По кругу',
          color: _loop ? context.accent : Colors.white,
          icon: Icon(_loop ? Icons.repeat_on : Icons.repeat),
          onPressed: () => setState(() => _loop = !_loop),
        ),
        const Spacer(),
        IconButton(
          key: const Key('soundOut'),
          tooltip: 'Мельче',
          color: Colors.white,
          icon: const Icon(Icons.zoom_out),
          onPressed: () => _zoomBy(0.5, _zoomAt),
        ),
        IconButton(
          key: const Key('soundIn'),
          tooltip: 'Крупнее',
          color: Colors.white,
          icon: const Icon(Icons.zoom_in),
          onPressed: () => _zoomBy(2, _zoomAt),
        ),
      ],
    ),
  );

  double get _zoomAt {
    final s = _sel;
    final x = _x(s == null ? _player.at : (s.$1 + s.$2) / 2);
    return x < 0 || x > _width ? _width / 2 : x;
  }

  /// Smaller where big letters leave no room.
  static Widget _fits(Widget w) => Flexible(
    child: FittedBox(fit: BoxFit.scaleDown, child: w),
  );

  /// What is chosen, to a hundredth.
  Widget _selRow() {
    final s = _sel;
    if (s == null) {
      return const SizedBox(
        height: 44,
        child: Center(
          child: Text(
            'Проведите по волне, чтобы выделить кусок',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      );
    }
    // Held, it goes in big steps: up to the other end, not past it.
    void move(int da, int db) => setState(
      () => _sel = (
        (s.$1 + da).clamp(0, s.$2 - SoundEdit.least),
        (s.$2 + db).clamp(s.$1 + SoundEdit.least, _len),
      ),
    );

    Widget side(String key, int t, void Function(int by) go) => _fits(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HoldButton(key: Key('${key}Less'), Icons.remove, (n) => go(-480 * n)),
          _typed(key == 'selFrom' ? 'from' : 'to', fineTime(t)),
          HoldButton(key: Key('${key}More'), Icons.add, (n) => go(480 * n)),
        ],
      ),
    );
    return SizedBox(
      height: 44,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          side('selFrom', s.$1, (d) => move(d, 0)),
          _fits(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _typed(
                  'length',
                  fineTime(s.$2 - s.$1),
                  key: const Key('selLength'),
                  style: TextStyle(
                    color: context.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  key: const Key('selOff'),
                  tooltip: 'Снять выделение',
                  color: Colors.white70,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => setState(() => _sel = null),
                ),
              ],
            ),
          ),
          side('selTo', s.$2, (d) => move(0, d)),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- panels

  Widget _panel() => switch (_tool) {
    _Tool.cut => _cutPanel(),
    _Tool.volume => _volumePanel(),
    _Tool.speed => _speedPanel(),
    _Tool.eq => _eqPanel(),
    _Tool.clean => _cleanPanel(),
    _Tool.effects => _effectsPanel(),
    _Tool.add => _addPanel(),
  };

  /// What a change goes for: what is chosen, or everything.
  (int, int) get _range => _sel ?? (0, _len);

  Widget _note(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
    child: Text(
      s,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white54, fontSize: 12),
    ),
  );

  Widget _forWhat() =>
      _note(_sel == null ? 'Меняется весь звук' : 'Меняется выделенный кусок');

  Widget _cutPanel() {
    final s = _sel;
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('soundKeep'),
              icon: Icons.crop,
              label: 'Оставить',
              onTap: s == null
                  ? null
                  : () {
                      put(edit.keep(s.$1, s.$2));
                      setState(() => _sel = null);
                      _player.moveTo(0);
                    },
            ),
            ToolButton(
              key: const Key('soundCut'),
              icon: Icons.content_cut,
              label: 'Вырезать',
              onTap: s == null || s.$2 - s.$1 >= _len
                  ? null
                  : () {
                      _copied = edit.slice(s.$1, s.$2);
                      put(edit.cut(s.$1, s.$2));
                      setState(() => _sel = null);
                      _player.moveTo(s.$1);
                    },
            ),
            ToolButton(
              key: const Key('soundHush'),
              icon: _hushed ? Icons.volume_up : Icons.volume_off,
              label: _hushed ? 'Вернуть звук' : 'Заглушить',
              width: 82,
              onTap: s == null ? null : _hush,
            ),
            ToolButton(
              key: const Key('soundSplit'),
              icon: Icons.vertical_split,
              label: 'Разделить',
              onTap: () {
                final e = edit.splitAt(_player.at);
                if (e.line.length == edit.line.length) {
                  Toasts.instance.show('Поставьте линию туда, где разделить');
                  return;
                }
                put(e);
              },
            ),
            ToolButton(
              key: const Key('soundPiece'),
              icon: Icons.select_all,
              label: 'Кусок',
              onTap: () {
                // The piece the line is in; again: all.
                final st = edit.starts;
                for (var i = 0; i + 1 < st.length; i++) {
                  if (_player.at < st[i + 1] || i + 2 == st.length) {
                    final p = (st[i], st[i + 1]);
                    setState(() => _sel = _sel == p ? (0, _len) : p);
                    return;
                  }
                }
              },
            ),
          ],
        ),
        ToolRow(
          children: [
            ToolButton(
              key: const Key('soundCopy'),
              icon: Icons.copy,
              label: 'Копировать',
              onTap: s == null
                  ? null
                  : () {
                      setState(() => _copied = edit.slice(s.$1, s.$2));
                      Toasts.instance.show(
                        'Скопировано. Поставьте линию и нажмите «Вставить»',
                      );
                    },
            ),
            ToolButton(
              key: const Key('soundPaste'),
              icon: Icons.paste,
              label: 'Вставить',
              onTap: _copied.isEmpty ? null : () => _insert(_copied),
            ),
            ToolButton(
              key: const Key('soundGap'),
              icon: Icons.space_bar,
              label: 'Тишина 1 с',
              onTap: () => _insert([Piece(Piece.gap, 0, seconds(1))]),
            ),
            ToolButton(
              key: const Key('soundApart'),
              icon: Icons.library_add,
              label: 'Отдельно',
              onTap: s == null ? null : _apart,
            ),
            ToolButton(
              key: const Key('soundRing'),
              icon: Icons.ring_volume,
              label: 'На звонок',
              onTap: _ringtone,
            ),
          ],
        ),
      ],
    );
  }

  void _insert(List<Piece> what) {
    final at = _player.at;
    final n = what.fold(0, (s, p) => s + p.length);
    put(edit.insert(at, what));
    setState(() => _sel = (at, at + n));
  }

  /// The first piece of what is changed: what the sliders show.
  Piece? get _first {
    final (a, b) = _range;
    return edit.slice(a, b).firstOrNull;
  }

  SoundEdit? _before;
  (int, int)? _rangeBefore;

  /// Changes the pieces of the range while a slider moves, always from what
  /// it was when the finger came down.
  void _change(Piece Function(Piece p) f) {
    final base = _before ??= edit;
    final (a, b) = _rangeBefore ??= _range;
    final (e, end) = base.change(a, b, f);
    live(e);
    if (_sel != null) setState(() => _sel = (a, end));
    _clampView();
  }

  void _changed() {
    _before = null;
    _rangeBefore = null;
    done();
  }

  static String _times(double v) => '×${v.toStringAsFixed(2)}';

  Widget _volumePanel() {
    final p = _first;
    final (a, b) = _range;
    final last = edit.slice(a, b).lastOrNull;
    final most = math.min(10.0, (b - a) / soundRate);
    String secs(double v) => '${v.toStringAsFixed(1)} с';
    return Column(
      children: [
        ValueSlider(
          key: const Key('soundVolume'),
          label: 'Громкость',
          value: p?.volume ?? 1,
          min: 0,
          max: 4,
          reset: 1,
          show: (v) => '${(v * 100).round()}%',
          onChanged: (v) => _change((p) => p.copyWith(volume: v)),
          onEnd: _changed,
        ),
        if (most > 0.05) ...[
          ValueSlider(
            key: const Key('soundFadeIn'),
            label: 'Плавное начало',
            value: math.min((p?.fadeIn ?? 0) / soundRate, most),
            min: 0,
            max: most,
            show: secs,
            onChanged: (v) => live(edit.fade(a, b, up: seconds(v))),
            onEnd: done,
          ),
          ValueSlider(
            key: const Key('soundFadeOut'),
            label: 'Плавный конец',
            value: math.min((last?.fadeOut ?? 0) / soundRate, most),
            min: 0,
            max: most,
            show: secs,
            onChanged: (v) => live(edit.fade(a, b, down: seconds(v))),
            onEnd: done,
          ),
        ],
        _forWhat(),
      ],
    );
  }

  Widget _speedPanel() {
    final p = _first;
    return Column(
      children: [
        _chips([
          for (final v in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
            (
              '×${'$v'.replaceFirst(RegExp(r'\.0$'), '')}',
              p?.speed == v,
              () {
                _change((p) => p.copyWith(speed: v));
                _changed();
              },
            ),
        ]),
        ValueSlider(
          key: const Key('soundSpeed'),
          label: 'Скорость',
          // Halves and doubles are as far from the middle as each other.
          value: math.log(p?.speed ?? 1) / math.ln2,
          show: (v) => _times(math.pow(2, v) as double),
          onChanged: (v) {
            final x = (math.pow(2, v) * 100).round() / 100;
            _change((p) => p.copyWith(speed: x));
          },
          onEnd: _changed,
        ),
        ValueSlider(
          key: const Key('soundPitch'),
          label: 'Высота голоса',
          value: p?.pitch ?? 0,
          min: -12,
          max: 12,
          show: (v) =>
              v > 0 ? '+${v.toStringAsFixed(1)}' : v.toStringAsFixed(1),
          onChanged: (v) {
            final x = (v * 2).round() / 2;
            _change((p) => p.copyWith(pitch: x));
          },
          onEnd: _changed,
        ),
        _forWhat(),
      ],
    );
  }

  Widget _chips(Iterable<(String, bool, VoidCallback)> all) => SizedBox(
    height: 46,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          for (final (label, on, tap) in all)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                key: Key('chip_$label'),
                label: Text(label),
                showCheckmark: false,
                selected: on,
                onSelected: (_) => tap(),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _eqPanel() {
    final eq = edit.eq.isEmpty ? List.filled(eqBands.length, 0.0) : edit.eq;
    bool same(List<double> a) =>
        [for (var i = 0; i < a.length; i++) a[i] - eq[i]].every((d) => d == 0);
    return Column(
      children: [
        _chips([
          (
            'Как есть',
            eq.every((v) => v == 0),
            () => put(edit.copyWith(eq: const [])),
          ),
          for (final e in eqReady.entries)
            (e.key, same(e.value), () => put(edit.copyWith(eq: e.value))),
        ]),
        SizedBox(
          height: 150,
          child: Row(
            children: [
              for (final (i, hz) in eqBands.indexed)
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            key: Key('eq_$i'),
                            value: eq[i].clamp(-18, 18),
                            min: -18,
                            max: 18,
                            onChanged: (v) => live(
                              edit.copyWith(
                                eq: [...eq]..[i] = v.abs() < 0.7 ? 0 : v,
                              ),
                            ),
                            onChangeEnd: (_) => done(),
                          ),
                        ),
                      ),
                      Text(
                        hz < 1000
                            ? '$hz'
                            : '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}к',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        _note('Слева низкие звуки, справа высокие. Меняется весь звук'),
      ],
    );
  }

  Widget _cleanPanel() => Column(
    children: [
      ValueSlider(
        key: const Key('soundNoise'),
        label: 'Убрать шум',
        value: edit.noise,
        min: 0,
        onChanged: (v) => live(edit.copyWith(noise: v)),
        onEnd: done,
      ),
      ValueSlider(
        key: const Key('soundEven'),
        label: 'Выровнять громкость',
        value: edit.even,
        min: 0,
        onChanged: (v) => live(edit.copyWith(even: v)),
        onEnd: done,
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(
          spacing: 8,
          alignment: WrapAlignment.center,
          children: [
            // Noise, evenness and the tone of a voice at once.
            FilledButton.icon(
              key: const Key('soundVoice'),
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Улучшить речь'),
              onPressed: () {
                put(
                  edit.copyWith(
                    noise: 0.5,
                    even: 0.5,
                    eq: eqReady['Голос чётче'],
                  ),
                );
                Toasts.instance.show(
                  'Меньше шума, ровнее громкость, голос чётче',
                );
              },
            ),
            FilledButton.tonalIcon(
              key: const Key('soundQuiet'),
              icon: const Icon(Icons.compress),
              label: const Text('Убрать тишину'),
              onPressed: _quiet,
            ),
          ],
        ),
      ),
      _note(
        'Шум убирается ровный: шипение, гул, вентилятор. '
        'Тишина — паузы длиннее 0,6 с',
      ),
    ],
  );

  void _quiet() {
    final (a, b) = _range;
    final all = [
      for (final (x, y) in quietPlaces(edit, _store.peaks))
        if (math.min(y, b) - math.max(x, a) > SoundEdit.least)
          (math.max(x, a), math.min(y, b)),
    ];
    if (all.isEmpty) {
      Toasts.instance.show('Долгих пауз нет');
      return;
    }
    var e = edit, gone = 0;
    for (final (x, y) in all.reversed) {
      if (y - x >= e.length) {
        Toasts.instance.show('Здесь одна тишина');
        return;
      }
      e = e.cut(x, y);
      gone += y - x;
    }
    put(e);
    setState(() => _sel = null);
    Toasts.instance.show(
      'Убрано пауз: ${all.length}, короче на ${fineTime(gone)}',
    );
  }

  Widget _effectsPanel() => Column(
    children: [
      ValueSlider(
        key: const Key('soundEcho'),
        label: 'Эхо',
        value: edit.echo,
        min: 0,
        onChanged: (v) => live(edit.copyWith(echo: v)),
        onEnd: done,
      ),
      ValueSlider(
        key: const Key('soundHall'),
        label: 'Большой зал',
        value: edit.hall,
        min: 0,
        onChanged: (v) => live(edit.copyWith(hall: v)),
        onEnd: done,
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: FilledButton.tonalIcon(
          key: const Key('soundBack'),
          icon: const Icon(Icons.fast_rewind),
          label: Text(_sel == null ? 'Задом наперёд' : 'Кусок задом наперёд'),
          onPressed: () {
            final (a, b) = _range;
            put(edit.reversed(a, b));
          },
        ),
      ),
    ],
  );

  Widget _addPanel() {
    final i = _over;
    if (i != null && i < edit.over.length) {
      final o = edit.over[i], p = o.piece;
      void piece(Piece n) => _setOver(i, o.copyWith(piece: n));
      final most = math.min(10.0, p.length / soundRate);
      return Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  o.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              IconButton(
                key: const Key('overHere'),
                tooltip: 'Начать с линии',
                color: Colors.white,
                icon: const Icon(Icons.start),
                onPressed: () {
                  _setOver(i, o.copyWith(at: _player.at));
                  done();
                },
              ),
              IconButton(
                key: const Key('overTrim'),
                tooltip: 'Обрезать по линии',
                color: Colors.white,
                icon: const Icon(Icons.content_cut),
                onPressed: () {
                  final x = _player.at - o.at;
                  if (x < SoundEdit.least || x > p.length - SoundEdit.least) {
                    Toasts.instance.show(
                      'Поставьте линию туда, где дорожка должна кончиться',
                    );
                    return;
                  }
                  piece(p.split(x).$1);
                  done();
                },
              ),
              IconButton(
                key: const Key('overDelete'),
                tooltip: 'Убрать дорожку',
                color: NColors.danger,
                icon: const Icon(Icons.delete),
                onPressed: () {
                  _setOver(i, null);
                  done();
                  setState(() => _over = null);
                },
              ),
            ],
          ),
          ValueSlider(
            key: const Key('overVolume'),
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
    return Column(
      children: [
        ToolRow(
          children: [
            ToolButton(
              key: const Key('addStart'),
              icon: Icons.first_page,
              label: 'В начало',
              width: 90,
              onTap: () => _join(0),
            ),
            ToolButton(
              key: const Key('addHere'),
              icon: Icons.vertical_align_center,
              label: 'Где линия',
              width: 90,
              onTap: () => _join(_player.at),
            ),
            ToolButton(
              key: const Key('addEnd'),
              icon: Icons.last_page,
              label: 'В конец',
              width: 90,
              onTap: () => _join(_len),
            ),
            ToolButton(
              key: const Key('addOver'),
              icon: Icons.queue_music,
              label: 'Поверх',
              width: 90,
              onTap: _lay,
            ),
          ],
        ),
        _note(
          'Другой звук встанет рядом или заиграет поверх, с того места, '
          'где линия. Подойдёт и видео: возьмётся его звук',
        ),
      ],
    );
  }

  /// Another file ready to be used: its key, length and name.
  Future<(String, int, String)?> _take() async {
    await _player.stop();
    if (!mounted) return null;
    final got = await pickSound(context, node, but: file.id);
    if (got == null || !mounted) return null;
    setState(() => busy = 'Открываю звук…');
    // A copy of its own: the other file may be deleted one day.
    final key = vault.editPictureId(file.id);
    File? plain;
    try {
      final f =
          got.file ??
          (plain = await vault.exportAttachment(
            got.own!.id,
            File('${(await _store.dir()).path}/${newId()}'),
          ));
      if (await _store.loadFile(key, f)) {
        await vault.storePlainAttachment(f, key);
        return (key, _store.sounds[key]!.frames, got.name);
      }
      Toasts.instance.show('В этом файле нет звука, который можно открыть');
    } catch (e) {
      Toasts.instance.show(
        noSpace(e) ? 'Не хватает места на телефоне' : 'Файл не открылся',
      );
    } finally {
      if (got.file != null) await _services.discardPicked(got.file!);
      if (plain != null && await plain.exists()) await plain.delete();
      if (mounted) setState(() => busy = null);
    }
    return null;
  }

  Future<void> _join(int at) async {
    final s = await _take();
    if (s == null || !mounted) return;
    put(edit.insert(at, [Piece(s.$1, 0, s.$2)]));
    setState(() => _sel = (at, at + s.$2));
    _player.moveTo(at);
  }

  Future<void> _lay() async {
    final s = await _take();
    if (s == null || !mounted) return;
    final at = _player.at >= _len ? 0 : _player.at;
    put(
      edit.copyWith(
        over: [...edit.over, Over(Piece(s.$1, 0, s.$2, volume: 0.6), at, s.$3)],
      ),
    );
    setState(() => _over = edit.over.length - 1);
  }
}

/// Draws the loudness of [p] in columns from [x0] to [x1].
void _columns(
  Canvas c,
  Piece p,
  Map<String, List<int>> peaks,
  double x0,
  double x1,
  double width,
  double per,
  double mid,
  double half,
  Paint paint,
) {
  const step = 2.0;
  final from = math.max(0.0, (x0 / step).floor() * step);
  for (var x = from; x < math.min(x1, width); x += step) {
    if (x < x0) continue;
    final a = ((x - x0) * per).round();
    // The loudest within the column.
    var v = 0;
    final n = (step * per / peakStep).ceil().clamp(1, 24);
    for (var k = 0; k < n; k++) {
      v = math.max(
        v,
        levelAt(
          p,
          math.min(p.length - 1, a + (step * per * k / n).round()),
          peaks,
        ),
      );
    }
    // Quiet talk is still seen.
    final h = math.max(0.8, math.pow(v / 255, 0.7) * half);
    c.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
  }
}

class _Wave extends CustomPainter {
  final SoundEdit edit;
  final Map<String, List<int>> peaks;
  final double left, per;
  final Color accent;
  final int at;
  final (int, int)? sel;
  final (double, double)? window;
  final bool small;
  _Wave({
    required this.edit,
    required this.peaks,
    required this.left,
    required this.per,
    required this.accent,
    required this.at,
    this.sel,
    this.window,
    this.small = false,
  });

  @override
  bool shouldRepaint(_Wave o) => true;

  static const _colors = [Color(0xFF7FB2D9), Color(0xFF93C9A4)];

  @override
  void paint(Canvas c, Size s) {
    final top = small ? 0.0 : 22.0;
    final mid = top + (s.height - top) / 2, half = (s.height - top) / 2 - 4;
    double x(num t) => (t - left) / per;
    if (!small) _ruler(c, s);
    if (sel case final (int, int) r) {
      c.drawRect(
        Rect.fromLTRB(x(r.$1), top, x(r.$2), s.height),
        Paint()..color = accent.withValues(alpha: 0.22),
      );
    }
    var t = 0;
    for (final (i, p) in edit.line.indexed) {
      final x0 = x(t), x1 = x(t + p.length);
      if (x1 > 0 && x0 < s.width) {
        final paint = Paint()
          ..strokeWidth = small ? 1 : 1.4
          ..color = p.src == Piece.gap ? Colors.white24 : _colors[i % 2];
        _columns(c, p, peaks, x0, x1, s.width, per, mid, half, paint);
        if (i > 0 && !small) {
          c.drawLine(
            Offset(x0, top),
            Offset(x0, s.height),
            Paint()..color = Colors.white54,
          );
        }
        if (!small && x1 - x0 > 46) {
          final marks = [
            if (p.back) 'назад',
            if (p.speed != 1) '×${p.speed.toStringAsFixed(2)}',
            if (p.pitch != 0)
              '${p.pitch > 0 ? '+' : ''}${p.pitch.toStringAsFixed(1)}',
            if (p.volume != 1) '${(p.volume * 100).round()}%',
          ].join('  ');
          if (marks.isNotEmpty) {
            _text(c, marks, Offset(math.max(0, x0) + 6, top + 4), Colors.white);
          }
        }
      }
      t += p.length;
    }
    if (window case final (double, double) w when w.$2 - w.$1 < t - 1) {
      final r = Rect.fromLTRB(x(w.$1), 0, x(w.$2), s.height);
      c.drawRect(r, Paint()..color = Colors.white12);
      c.drawRect(
        r,
        Paint()
          ..color = Colors.white60
          ..style = PaintingStyle.stroke,
      );
    }
    if (sel case final (int, int) r) {
      for (final (k, e) in [r.$1, r.$2].indexed) {
        final p = Paint()
          ..color = accent
          ..strokeWidth = 2;
        c.drawLine(Offset(x(e), top), Offset(x(e), s.height), p);
        c.drawCircle(Offset(x(e), k == 0 ? top + 10 : s.height - 10), 9, p);
      }
    }
    c.drawLine(
      Offset(x(at), 0),
      Offset(x(at), s.height),
      Paint()
        ..color = Colors.white
        ..strokeWidth = small ? 1 : 2,
    );
  }

  void _ruler(Canvas c, Size s) {
    // The first round step that leaves room for the numbers.
    const steps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600];
    final step = seconds(
      steps.firstWhere((v) => v * soundRate / per > 62, orElse: () => 1800),
    );
    for (
      var t = (left / step).floor() * step;
      (t - left) / per < s.width;
      t += step
    ) {
      final x = (t - left) / per;
      c.drawLine(Offset(x, 14), Offset(x, 20), Paint()..color = Colors.white38);
      final v = t / soundRate, m = v ~/ 60, r = v - m * 60;
      final whole = step >= soundRate;
      _text(
        c,
        '$m:${whole ? r.round().toString().padLeft(2, '0') : r.toStringAsFixed(1).padLeft(4, '0')}',
        Offset(x + 2, 0),
        Colors.white54,
      );
    }
  }

  void _text(Canvas c, String t, Offset at, Color color) => (TextPainter(
    text: TextSpan(
      text: t,
      style: TextStyle(color: color, fontSize: 10.5, fontFamily: 'Roboto'),
    ),
    textDirection: TextDirection.ltr,
  )..layout()).paint(c, at);
}

class _Lane extends CustomPainter {
  final Over o;
  final Map<String, List<int>> peaks;
  final double left, per;
  final Color color;
  _Lane(this.o, this.peaks, this.left, this.per, this.color);

  @override
  bool shouldRepaint(_Lane old) => true;

  @override
  void paint(Canvas c, Size s) {
    final x0 = (o.at - left) / per, x1 = (o.end - left) / per;
    final r = Rect.fromLTRB(x0, 2, x1, s.height - 2);
    c.save();
    c.clipRect(Offset.zero & s);
    c.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(5)),
      Paint()..color = color.withValues(alpha: 0.25),
    );
    _columns(
      c,
      o.piece,
      peaks,
      x0,
      x1,
      s.width,
      per,
      s.height / 2,
      s.height / 2 - 4,
      Paint()..color = color,
    );
    (TextPainter(
      text: TextSpan(
        text: o.name,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontFamily: 'Roboto',
          shadows: [Shadow(blurRadius: 3)],
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(1, s.width - 12))).paint(
      c,
      Offset(math.max(0, x0) + 6, 3),
    );
    c.restore();
  }
}
