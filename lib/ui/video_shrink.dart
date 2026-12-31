/// Making the videos already in the notes lighter: what each would give is
/// seen beforehand, ten seconds can be compared, the work goes on in the
/// background. A video is replaced only by one that was checked.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../core/moving.dart';
import '../core/image_size.dart';
import '../data/ink_sheet.dart';
import '../data/models.dart';
import '../data/page_zip.dart';
import '../data/shrink_plan.dart' show photoSideFor;
import '../data/vault.dart';
import '../services/background_work.dart';
import '../services/mp4_info.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'media_add.dart' show sideFor, smallBits, smallSize;
import 'theme.dart';
import 'widgets/attachments_view.dart' show decryptToTemp, formatSize;
import 'widgets/gallery_home.dart' show eachOnce;
import '../ui/widgets/media_grid.dart' show MediaItem;
import 'widgets/toasts.dart';
import 'widgets/video_view.dart' show VideoStill, VideoStills;

/// Room left free beside the files being made.
const _spare = 100 << 20;

/// The phone makes one smaller video at a time: whoever comes second waits.
class ShrinkTurn {
  static Future<void>? _last;
  static Future<T> take<T>(Future<T> Function() job) async {
    final before = _last;
    final done = Completer<void>();
    final mine = _last = done.future;
    if (before != null) await before;
    try {
      return await job();
    } finally {
      if (identical(_last, mine)) _last = null;
      done.complete();
    }
  }
}

enum Shrunk { done, light, noRoom, failed, gone }

/// The work itself: one video after another, the note need not be open.
class VideoShrinker {
  VideoShrinker._();
  static final instance = VideoShrinker._();

  bool get running => _running;
  bool _running = false;
  bool _stop = false;

  /// The phone is at work for us now.
  bool _making = false;

  Future<void> start(
    Vault v,
    PlatformServices s,
    List<Attachment> videos, {
    required int side,
    required bool trash,
    int photoSide = 0,
  }) async {
    if (_running || videos.isEmpty) return;
    final photos = videos.any((a) => a.kind == AttachmentKind.image);
    final only = !videos.any((a) => a.kind == AttachmentKind.video);
    _running = true;
    _stop = false;
    final work = BackgroundWork.instance;
    final t = work.start(
      s,
      only
          ? 'Сжимаю фото'
          : photos
          ? 'Сжимаю фото и видео'
          : 'Сжимаю видео',
      onStop: () {
        _stop = true;
        if (_making) unawaited(s.videoSmallStop());
      },
    );
    final how = <Shrunk, int>{};
    var saved = 0, seen = 0;
    try {
      for (final a in videos) {
        await work.turn(t);
        if (_stop || v.isDisposed) break;
        final n = videos.length > 1 ? '${seen + 1} из ${videos.length} · ' : '';
        void step(String what, [double? part]) {
          if (!_stop) work.update(t, line: '$n$what', progress: part);
        }

        step('открываю «${a.name}»');
        Shrunk r;
        try {
          final (what, less) = a.kind == AttachmentKind.image
              ? await _photo(v, s, a, photoSide, trash)
              : await _one(v, s, a, side, trash, step);
          r = what;
          saved += less;
        } on _Stopped {
          break;
        } on FileSystemException catch (e) {
          r = e.osError?.errorCode == 28 ? Shrunk.noRoom : Shrunk.failed;
        } catch (_) {
          if (v.isDisposed) break;
          r = Shrunk.failed;
        }
        how[r] = (how[r] ?? 0) + 1;
        seen++;
      }
    } finally {
      _running = false;
      final left = videos.length - seen;
      int of(Shrunk x) => how[x] ?? 0;
      final bad = of(Shrunk.failed) + of(Shrunk.noRoom);
      work.finish(
        t,
        result: [
          if (of(Shrunk.done) > 0)
            'Сжато: ${of(Shrunk.done)}, '
                '${trash ? 'освободится после очистки корзины' : 'освобождено'} '
                '${formatSize(saved)}',
          if (of(Shrunk.light) > 0)
            'оставлено как есть, выигрыша почти нет: ${of(Shrunk.light)}',
          if (of(Shrunk.noRoom) > 0)
            'не хватило места для работы: ${of(Shrunk.noRoom)}',
          if (of(Shrunk.failed) > 0)
            'не вышло, остались прежними: ${of(Shrunk.failed)}',
          if (left > 0) 'не дошла очередь: $left',
          if (how.isEmpty && left == 0) 'Нечего сжимать',
        ].join('; '),
        failed: bad > 0,
      );
    }
  }

  /// The note [a] stands in and what it is there; null when it is another
  /// one by now (edited meanwhile): not ours to replace.
  static (Node, Attachment)? _where(Vault v, Attachment a) {
    if (v.isDisposed) return null;
    for (final n in v.notesWith(a.id)) {
      for (final x in n.attachments) {
        if (x.id == a.id && x.size == a.size) return (n, x);
      }
    }
    return null;
  }

  Future<(Shrunk, int)> _photo(
    Vault v,
    PlatformServices s,
    Attachment a,
    int side,
    bool trash,
  ) async {
    if (side == 0) return (Shrunk.light, 0);
    if (_where(v, a) == null) return (Shrunk.gone, 0);
    final free = await s.freeSpace();
    if (free != null && free < a.size * 2 + _spare) return (Shrunk.noRoom, 0);
    final small = await smallerPhoto(v, s, a, side);
    if (small == null) return (Shrunk.light, 0);
    try {
      if (_stop) throw const _Stopped();
      final size = await small.length();
      if (size > a.size * 0.95) return (Shrunk.light, 0);
      if (imageSize(await small.readAsBytes()) == null) {
        return (Shrunk.failed, 0);
      }
      final at = _where(v, a);
      if (at == null) return (Shrunk.gone, 0);
      final (note, was) = at;
      final base = p.basenameWithoutExtension(a.name);
      final name = '${base.isEmpty ? 'Фото' : base}${p.extension(small.path)}';
      if (trash && was.orig == null) {
        await v.replaceEdited(note, was, small, name: name, keep: false);
      } else if (!await v.replaceAttachmentFile(
        note,
        a.id,
        small,
        name: name,
      )) {
        return (Shrunk.failed, 0);
      }
      return (Shrunk.done, a.size - size);
    } finally {
      await s.discardPicked(small);
    }
  }

  Future<(Shrunk, int)> _one(
    Vault v,
    PlatformServices s,
    Attachment a,
    int wish,
    bool trash,
    void Function(String what, [double? part]) step,
  ) async {
    (Node, Attachment)? now() => _where(v, a);
    if (now() == null) return (Shrunk.gone, 0);
    final free = await s.freeSpace();
    if (free != null && free < a.size + _spare) return (Shrunk.noRoom, 0);
    final dir = Directory('${(await s.tempDir()).path}/shrink_${newId()}');
    await dir.create(recursive: true);
    try {
      final ext = p.extension(a.name);
      final src = File('${dir.path}/was${ext.isEmpty ? '.mp4' : ext}');
      await v.exportAttachment(a.id, src);
      final info = await s.videoInfo(src.path);
      if (info == null) return (Shrunk.failed, 0);
      final side = sideFor(info, a.size, wish);
      if (side == 0) return (Shrunk.light, 0);
      final room = await s.freeSpace();
      if (room != null && room < smallSize(info, side) + _spare) {
        return (Shrunk.noRoom, 0);
      }
      final out = File('${dir.path}/small.mp4');
      final r = await ShrinkTurn.take(() async {
        if (_stop) throw const _Stopped();
        _making = true;
        final ask = Timer.periodic(const Duration(seconds: 1), (_) async {
          final part = await s.videoSmallProgress();
          if (_making) step('«${a.name}»', part);
        });
        try {
          return await s.videoSmall(
            src.path,
            out,
            side: side,
            bits: smallBits(info, side),
            sound: info.sound,
          );
        } finally {
          _making = false;
          ask.cancel();
        }
      });
      if (_stop || r == 'stopped') throw const _Stopped();
      if (r != 'ok' || !await out.exists()) return (Shrunk.failed, 0);
      step('проверяю «${a.name}»');
      final made = await s.videoInfo(out.path);
      if (!sameLength(info, made)) return (Shrunk.failed, 0);
      final size = await out.length();
      if (size > a.size * 0.95) return (Shrunk.light, 0);
      // Its room is needed for what is kept.
      await src.delete();
      final at = now();
      if (at == null) return (Shrunk.gone, 0);
      final (note, was) = at;
      final base = p.basenameWithoutExtension(a.name);
      final name = '${base.isEmpty ? 'Видео' : base}.mp4';
      final still = was.still;
      if (trash && was.orig == null) {
        final put = await v.replaceEdited(
          note,
          was,
          out,
          name: name,
          keep: false,
        );
        if (still != null) {
          put.still = still;
          await v.save(note, touch: false);
        }
      } else if (!await v.replaceAttachmentFile(note, a.id, out, name: name)) {
        return (Shrunk.failed, 0);
      }
      final put = v
          .get(note.id)
          ?.attachments
          .where((x) => x.id == a.id)
          .firstOrNull;
      if (put != null) {
        try {
          // Its preview while it lies here unpacked.
          await VideoStills.take(v, s, put, out);
        } catch (_) {
          // Made when it is first shown.
        }
      }
      return (Shrunk.done, a.size - size);
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }
}

/// [a] made lighter, a file of its own to be thrown away; null when it is
/// better left alone.
Future<File?> smallerPhoto(
  Vault v,
  PlatformServices s,
  Attachment a,
  int side,
) async {
  final dir = Directory('${(await s.tempDir()).path}/photo_${newId()}');
  await dir.create(recursive: true);
  try {
    final src = await v.exportAttachment(
      a.id,
      File('${dir.path}/was${p.extension(a.name)}'),
    );
    final bytes = await src.readAsBytes();
    // Lines written by hand, a moving picture: more than what is seen.
    if (InkSheet.from(bytes) != null || moreThanPicture(bytes)) return null;
    final (w, h) = imageSize(bytes) ?? (0, 0);
    final made = await s.compressImage(src, maxSide: photoSideFor(w, h, side));
    return made.path == src.path ? null : made;
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

/// A moving picture, or a photo with a few seconds of video inside: made
/// anew it would lose them.
bool moreThanPicture(Uint8List b) {
  final head = String.fromCharCodes(b.take(1 << 16));
  if (head.startsWith('GIF') || isMoving(b)) return true;
  if (head.startsWith('RIFF')) {
    return head.length > 20 && head.startsWith('VP8X', 12)
        ? b[20] & 2 != 0
        : false;
  }
  return head.contains('acTL') && head.startsWith('PNG', 1) ||
      head.contains('MotionPhoto="1"') ||
      head.contains('MicroVideo="1"') ||
      _has(b, 'MotionPhoto_Data'.codeUnits);
}

/// Samsung puts this mark before the video, after the picture.
bool _has(Uint8List b, List<int> what) {
  final last = b.length - what.length;
  for (var i = b.indexOf(what[0]); i >= 0 && i <= last;) {
    var k = 1;
    while (k < what.length && b[i + k] == what[k]) {
      k++;
    }
    if (k == what.length) return true;
    i = b.indexOf(what[0], i + 1);
  }
  return false;
}

class _Stopped implements Exception {
  const _Stopped();
}

/// Whether [now] holds all of [was]: its length and its sound.
@visibleForTesting
bool sameLength(VideoInfo was, VideoInfo? now) {
  if (now == null || (was.sound && !now.sound)) return false;
  final off = (was.us - now.us).abs();
  return off <= 1000000 || off <= was.us * 0.02;
}

/// «Сжать видео» for the videos among [items].
Future<void> openShrink(BuildContext context, List<MediaItem> items) async {
  if (VideoShrinker.instance.running) {
    Toasts.instance.show('Уже сжимаю: дождитесь или нажмите «Стоп»');
    return;
  }
  final videos = [
    for (final it in eachOnce(items))
      if (it.$2.kind == AttachmentKind.video && it.$2.hasBlob) it,
  ];
  if (videos.isEmpty) {
    Toasts.instance.show('Здесь нет видео');
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => ShrinkScreen(videos)),
  );
}

class ShrinkScreen extends StatefulWidget {
  final List<MediaItem> videos;
  const ShrinkScreen(this.videos, {super.key});

  @override
  State<ShrinkScreen> createState() => _ShrinkScreenState();
}

class _ShrinkScreenState extends State<ShrinkScreen> {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;
  late final _all = [...widget.videos]
    ..sort((a, b) => b.$2.size.compareTo(a.$2.size));

  /// What is known of each; a key with null: it does not say.
  final _infos = <String, VideoInfo?>{};

  /// Ticked or not by hand; the rest by what they give.
  final _own = <String, bool>{};
  int _side = 1080;
  bool _trash = false;
  int? _free;
  bool _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    unawaited(_look());
  }

  Future<void> _look() async {
    final free = await _services.freeSpace();
    if (!mounted) return;
    setState(() => _free = free);
    var told = DateTime.now();
    for (final (_, a) in _all) {
      if (_vault.isDisposed) return;
      _infos[a.id] = await readMp4(
        SealedSource(_vault.cipher, _vault.store.attachmentFile(a.id)),
      );
      if (!mounted) return;
      final now = DateTime.now();
      if (now.difference(told).inMilliseconds > 200) {
        told = now;
        setState(() {});
      }
    }
    SealedSource.forget();
    setState(() {});
  }

  int _made(Attachment a) => sideFor(_infos[a.id], a.size, _side);

  bool _can(Attachment a) =>
      _infos.containsKey(a.id) && (_infos[a.id] == null || _made(a) > 0);
  bool _on(Attachment a) => _can(a) && (_own[a.id] ?? _made(a) > 0);

  int _less(Attachment a) {
    final i = _infos[a.id];
    final s = _made(a);
    return i == null || s == 0 ? 0 : a.size - smallSize(i, s);
  }

  String _about(Attachment a) {
    final size = formatSize(a.size);
    if (!_infos.containsKey(a.id)) return '$size · смотрю…';
    final i = _infos[a.id];
    if (i == null) return '$size · выигрыш станет виден только при сжатии';
    final short = i.width < i.height ? i.width : i.height;
    final s = _made(a);
    if (s == 0) return '$size · ${short}p · почти не уменьшится';
    return '$size → ≈ ${formatSize(smallSize(i, s))} · '
        '${s < short ? '${short}p → ${s}p' : 'кадр прежний, ${short}p'}';
  }

  @override
  Widget build(BuildContext context) {
    final on = [
      for (final (_, a) in _all)
        if (_on(a)) a,
    ];
    final less = on.fold(0, (s, a) => s + _less(a));
    final known = _infos.length == _all.length;
    // The video lies open beside the new one while it is made.
    final big = on.fold(0, (m, a) => a.size > m ? a.size : m);
    final tight = _free != null && big > 0 && _free! < big + _spare;
    return Scaffold(
      appBar: AppBar(title: const Text('Сжать видео')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                RadioGroup<int>(
                  groupValue: _side,
                  onChanged: (s) => setState(() {
                    _side = s ?? _side;
                    _own.clear();
                  }),
                  child: const Column(
                    children: [
                      RadioListTile(
                        key: Key('shrinkSide_1080'),
                        value: 1080,
                        title: Text('До 1080p'),
                        subtitle: Text('на телефоне разница почти не видна'),
                      ),
                      RadioListTile(
                        key: Key('shrinkSide_720'),
                        value: 720,
                        title: Text('До 720p'),
                        subtitle: Text(
                          'ещё легче, но мелкие детали станут мягче',
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  key: const Key('shrinkTrash'),
                  value: _trash,
                  onChanged: (x) => setState(() => _trash = x),
                  title: const Text('Прежние видео — в корзину'),
                  subtitle: Text(
                    _trash
                        ? 'место освободится, когда корзина очистится'
                        : 'сейчас они удаляются сразу после проверки нового: '
                              'прежнее качество не вернуть',
                  ),
                ),
                const Divider(height: 1),
                for (final it in _all) _row(context, it),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tight
                        ? 'Самому большому видео не хватит места для работы: '
                              'нужно ${formatSize(big + _spare)}, свободно '
                              '${formatSize(_free!)}. Оно останется прежним'
                        : '${_trash ? '' : 'Прежние видео удалятся. '}'
                              'Работа идёт в фоне и греет телефон: длинные '
                              'лучше на зарядке',
                    style: TextStyle(
                      fontSize: 13,
                      color: tight ? NColors.danger : NColors.textDim,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('shrinkGo'),
                    onPressed: on.isEmpty ? null : () => _go(on),
                    child: Text(
                      !known
                          ? 'Смотрю: ${_infos.length} из ${_all.length}…'
                          : on.isEmpty
                          ? 'Нечего сжимать'
                          : 'Сжать ${on.length} · '
                                'освободится ≈ ${formatSize(less)}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, MediaItem it) {
    final (n, a) = it;
    final can = _can(a);
    return ListTile(
      key: Key('shrinkRow_${a.id}'),
      enabled: can,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            value: _on(a),
            onChanged: can
                ? (x) => setState(() => _own[a.id] = x ?? false)
                : null,
          ),
          SizedBox(
            width: 56,
            height: 42,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: VideoStill(attachment: a),
            ),
          ),
        ],
      ),
      title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${_about(a)}\n${n.displayTitle}'),
      isThreeLine: true,
      trailing: _made(a) == 0
          ? null
          : IconButton(
              key: Key('shrinkTry_${a.id}'),
              tooltip: 'Сравнить на 10 секундах',
              icon: const Icon(Icons.compare),
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => ShrinkTryScreen(a, _side)),
              ),
            ),
      onTap: can ? () => setState(() => _own[a.id] = !_on(a)) : null,
    );
  }

  void _go(List<Attachment> on) {
    if (VideoShrinker.instance.running) return;
    // Small ones first: each leaves more room for the next.
    final list = [...on]..sort((a, b) => a.size.compareTo(b.size));
    unawaited(
      VideoShrinker.instance.start(
        _vault,
        _services,
        list,
        side: _side,
        trash: _trash,
      ),
    );
    Navigator.pop(context);
    Toasts.instance.show('Сжимаю в фоне: можно пользоваться приложением');
  }
}

/// Ten seconds of a video as they are and as they would be, one in place of
/// the other at the same moment.
class ShrinkTryScreen extends StatefulWidget {
  final Attachment video;
  final int side;
  const ShrinkTryScreen(this.video, this.side, {super.key});

  @override
  State<ShrinkTryScreen> createState() => _ShrinkTryScreenState();
}

class _ShrinkTryScreenState extends State<ShrinkTryScreen> {
  static const _long = Duration(seconds: 10);
  VideoPlayerController? _was, _now;
  late final PlatformServices _services = context.services;
  Duration _from = Duration.zero, _to = Duration.zero;
  File? _out;
  bool _begun = false, _new = true, _making = false;
  String _line = 'Открываю видео…';
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    unawaited(_make());
  }

  Future<void> _make() async {
    final s = _services, a = widget.video;
    try {
      final free = await s.freeSpace();
      if (free != null && free < a.size + _spare) {
        throw 'Не хватает места, чтобы открыть это видео';
      }
      if (!mounted) return;
      final src = await decryptToTemp(context, a);
      final i = await s.videoInfo(src.path);
      final side = sideFor(i, a.size, widget.side);
      if (i == null || side == 0) throw 'Это видео почти не уменьшится';
      final whole = Duration(microseconds: i.us);
      if (whole > _long) _from = (whole - _long) ~/ 2;
      _to = whole > _long ? _from + _long : whole;
      final out = _out = File('${(await s.tempDir()).path}/try_${newId()}.mp4');
      if (!mounted) return;
      setState(() => _line = 'Сжимаю 10 секунд…');
      final r = await ShrinkTurn.take(() async {
        if (!mounted) return 'stopped';
        _making = true;
        try {
          return await s.videoSmall(
            src.path,
            out,
            side: side,
            bits: smallBits(i, side),
            sound: i.sound,
            from: _from,
            to: _to,
          );
        } finally {
          _making = false;
        }
      });
      if (!mounted) return await _clean();
      if (r != 'ok') throw 'Сжать не вышло';
      final was = _was = VideoPlayerController.file(src);
      final now = _now = VideoPlayerController.file(out);
      await was.initialize();
      await now.initialize();
      if (!mounted) return;
      await now.setLooping(true);
      was.addListener(_round);
      setState(() {});
      await now.play();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is String ? e : 'Сравнить не вышло');
      }
    }
  }

  /// The old one goes round within its ten seconds.
  void _round() {
    final c = _was;
    if (c != null && !_new && c.value.position >= _to) {
      unawaited(c.seekTo(_from));
      unawaited(c.play());
    }
  }

  Future<void> _turn(bool now) async {
    final was = _was, small = _now;
    if (was == null || small == null || now == _new) return;
    setState(() => _new = now);
    if (now) {
      await was.pause();
      await small.seekTo(was.value.position - _from);
      await small.play();
    } else {
      await small.pause();
      await was.seekTo(_from + small.value.position);
      await was.play();
    }
  }

  Future<void> _clean() async {
    try {
      await _out?.delete();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_making) unawaited(_services.videoSmallStop());
    _was?.removeListener(_round);
    unawaited(_was?.dispose());
    unawaited(_now?.dispose());
    unawaited(_clean());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _new ? _now : _was;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      appBar: AppBar(title: const Text('Было и стало')),
      body: SafeArea(
        child: _error != null
            ? Center(child: Text(_error!, textAlign: TextAlign.center))
            : !ready
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(_line),
                  ],
                ),
              )
            : Column(
                children: [
                  Expanded(
                    child: InteractiveViewer(
                      maxScale: 8,
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: c.value.aspectRatio,
                          child: VideoPlayer(c),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SegmentedButton<bool>(
                      key: const Key('shrinkTurn'),
                      segments: const [
                        ButtonSegment(value: false, label: Text('Было')),
                        ButtonSegment(value: true, label: Text('Стало')),
                      ],
                      selected: {_new},
                      onSelectionChanged: (s) => unawaited(_turn(s.first)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                      'Приблизьте двумя пальцами и переключайте',
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
