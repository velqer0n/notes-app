/// Adding photos, videos, sounds and files to a note. What was chosen is
/// saved in the background, one file after another: cards with the share
/// done stand in the note at once, the note can be left, a file that did not
/// save does not stop the rest and can be tried again.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'widgets/picture_file.dart';
import 'pdf/scan.dart';
import 'part_lock.dart';
import '../core/crypto.dart';
import '../data/file_date.dart';
import '../data/models.dart';
import '../data/move_in.dart';
import '../data/phone_folder.dart' show kindOfName;
import '../data/vault.dart';
import '../editor/video_pick.dart' show pickOwnMedia;
import '../services/background_work.dart';
import '../services/platform_services.dart';
import 'alike_added.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'ink/ink_screen.dart';
import 'manga/phone_folder_screen.dart' show pickFromPhone;
import 'theme.dart';
import 'ocr.dart' show ocrNewPhoto;
import 'widgets/attachments_view.dart' show addLinkTo, formatSize, recordVoice;
import 'widgets/photo_gallery.dart' show allPhotoIds;
import 'widgets/title_header.dart' show choosePicture;
import 'widgets/video_view.dart' show VideoStills;
import 'video_shrink.dart' show ShrinkTurn;
import 'web/web_photos_screen.dart' show openWebPhotos;

/// What a file is, by its name.
AttachmentKind kindOfFile(String path) => kindOfName(path);

// ----------------------------------------------------------- video quality

/// Bits a second for a video made [side] high.
int smallBits(VideoInfo i, int side) {
  final short = i.width < i.height ? i.width : i.height;
  final k = side / short;
  return (i.width * i.height * k * k * i.fps.clamp(1, 60) * 0.1)
      .clamp(6e5, 2e7)
      .round();
}

/// How big it would come out, sound and all.
int smallSize(VideoInfo i, int side) =>
    ((smallBits(i, side) + 160000) * (i.us / 1e6) / 8).round();

/// The shorter side to make a video of [bytes] with, wished no bigger than
/// [side]; 0: it stays as it is, as it would hardly get lighter. One that is
/// not bigger keeps its frame and only takes less room: made again for a
/// real gain alone, since every time costs a little of the picture.
int sideFor(VideoInfo? i, int bytes, int side) {
  if (i == null || side == 0) return 0;
  final short = i.width < i.height ? i.width : i.height;
  final down = short >= side * 1.2;
  final s = down ? side : short & ~1;
  return s > 0 && smallSize(i, s) < bytes * (down ? 0.85 : 0.6) ? s : 0;
}

// ------------------------------------------------------------------- queue

enum AddState { waiting, shrinking, saving, failed }

/// One file on its way into a note.
class AddJob {
  final AddBatch batch;
  final File file;
  final AttachmentKind kind;
  final String name;

  /// The shorter side a video is made to have; 0: as it is.
  final int side;
  final VideoInfo? info;

  /// Set when it is moved piece by piece: from then on it can only be paused.
  MoveRecord? move;

  AddState state = AddState.waiting;
  double progress = 0;
  String? error;
  bool cancelled = false;

  AddJob(
    this.batch,
    this.file,
    this.kind,
    this.name, {
    this.side = 0,
    this.info,
    this.move,
  });
}

/// Files chosen together.
class AddBatch {
  final Vault vault;
  final PlatformServices services;
  final Node node;

  /// Photos also go into the note's gallery.
  final bool gallery;

  /// Photos are made lighter on the way.
  final bool compress;

  /// The same file twice in a note is wanted.
  bool again = false;

  /// What came in, in order.
  final added = <Attachment>[];

  /// Files the note has already, not added a second time.
  /// The files came with names worth keeping.
  bool named = false;

  /// The files leave the phone once they are safe here.
  final bool move;
  int moved = 0, stuck = 0;

  /// The phone's own files kept here byte for byte, with the attachment each
  /// became: they can be deleted from the phone after.
  final exact = <(File, FileStat, String)>[];

  final repeats = <AddJob>[];
  int shared = 0;

  final _tried = Completer<void>();
  final _gone = Completer<void>();

  /// Every file was tried once.
  Future<void> get tried => _tried.future;

  /// Nothing of it waits any more, not even for a second try: the files
  /// given can be thrown away.
  Future<void> get gone => _gone.future;

  AddBatch(
    this.vault,
    this.services,
    this.node, {
    this.gallery = false,
    this.compress = false,
    this.move = false,
  });
}

class MediaAdder extends ChangeNotifier {
  MediaAdder._();
  static final instance = MediaAdder._();

  final jobs = <AddJob>[];
  bool _working = false;
  WorkTask? _task;
  Timer? _showTask;

  /// What is on its way into [n].
  List<AddJob> of(Node n) => [
    for (final j in jobs)
      if (j.batch.node.id == n.id) j,
  ];

  /// Puts [files] into the line. [names]: other than the files' own.
  Future<AddBatch> add(
    Vault vault,
    PlatformServices services,
    Node node,
    List<File> files, {
    List<String>? names,
    List<AttachmentKind>? kinds,
    List<VideoInfo?>? infos,
    bool gallery = false,
    bool? compress,
    int side = 0,
    bool again = false,
    bool move = false,
  }) async {
    final b =
        AddBatch(
            vault,
            services,
            vault.get(node.id) ?? node,
            gallery: gallery,
            // Moved: as it is, there is no other to go back to.
            compress: !move && (compress ?? vault.settings.compressImages),
            move: move,
          )
          ..again = again
          ..named = names != null;
    final list = <AddJob>[];
    for (final (i, f) in files.indexed) {
      final info = infos?[i];
      list.add(
        AddJob(
          b,
          f,
          kinds?[i] ?? kindOfFile(f.path),
          names?[i] ?? f.uri.pathSegments.last,
          info: info,
          side: side == 0 ? 0 : sideFor(info, await f.length(), side),
        ),
      );
    }
    if (list.isEmpty) {
      b._tried.complete();
      b._gone.complete();
      return b;
    }
    vault.beforeClose.add(stopAll);
    jobs.addAll(list);
    notifyListeners();
    unawaited(_work());
    return b;
  }

  /// Goes on with files whose move was broken off (a lock, a phone switched
  /// off).
  Future<void> resume(Vault vault, PlatformServices services) async {
    final list = <AddJob>[];
    for (final r in await MoveIn.pending(vault)) {
      if (jobs.any((j) => j.move?.id == r.id)) continue;
      final node =
          vault.get(r.nodeId) ?? Node(id: r.nodeId, type: NodeType.note);
      list.add(
        AddJob(
          AddBatch(vault, services, node, gallery: r.gallery, move: true)
            ..named = true,
          File(r.path),
          r.kind,
          r.name,
          move: r,
        ),
      );
    }
    if (list.isEmpty || vault.isDisposed) return;
    vault.beforeClose.add(stopAll);
    jobs.addAll(list);
    notifyListeners();
    unawaited(_work());
  }

  void cancel(AddJob j) {
    if (j.cancelled) return;
    j.cancelled = true;
    if (j.move != null && !_closing) {
      final b = j.batch;
      Toasts.instance.show(
        '«${j.name}» перенесён не до конца. Продолжится при следующем входе',
        action: ToastAction('ПРОДОЛЖИТЬ', () async {
          // The one stopped has to let go of the file first.
          while (jobs.contains(j)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          if (!b.vault.isDisposed) await resume(b.vault, b.services);
        }),
      );
    }
    if (_making == j) {
      unawaited(j.batch.services.videoSmallStop());
    }
    // The one at work goes by itself, once it has stopped.
    if (j.state == AddState.waiting || j.state == AddState.failed) _drop(j);
  }

  bool _closing = false;

  /// The vault is being locked: nothing more can be saved into it.
  Future<void> stopAll() async {
    // A move by pieces goes on by itself after the next unlocking.
    final n = jobs.where((j) => j.move == null).length;
    if (jobs.isEmpty) return;
    _closing = true;
    for (final j in List.of(jobs)) {
      cancel(j);
    }
    while (_working) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    _closing = false;
    if (n > 0) {
      Toasts.instance.show('Приложение закрыто: не успело сохраниться $n');
    }
  }

  void retry(AddJob j) {
    if (j.state != AddState.failed) return;
    j
      ..state = AddState.waiting
      ..error = null
      ..progress = 0;
    notifyListeners();
    unawaited(_work());
  }

  void _drop(AddJob j) {
    jobs.remove(j);
    if (!j.batch.repeats.contains(j)) {
      unawaited(j.batch.services.discardPicked(j.file));
    }
    _settle(j.batch);
    notifyListeners();
  }

  void _settle(AddBatch b) {
    final mine = jobs.where((j) => j.batch == b);
    if (!b._tried.isCompleted &&
        mine.every((j) => j.state == AddState.failed)) {
      b._tried.complete();
      _say(b, mine.length);
      unawaited(sayAlikeAdded(b.vault, b.services, b.node, [...b.added]));
    }
    if (mine.isEmpty && b.repeats.isEmpty && !b._gone.isCompleted) {
      b._gone.complete();
    }
  }

  void _say(AddBatch b, int failed) {
    final n = b.repeats.length;
    if (n > 0) {
      final list = List.of(b.repeats);
      var asked = false;
      Toasts.instance.show(
        n == 1
            ? '«${list.single.name}» здесь уже есть — второй раз не добавлено'
            : 'Уже есть здесь: $n — второй раз не добавлено',
        action: ToastAction('ВСЁ РАВНО ДОБАВИТЬ', () {
          if (asked) return;
          asked = true;
          b.again = true;
          b.repeats.clear();
          for (final j in list) {
            j.state = AddState.waiting;
          }
          jobs.addAll(list);
          notifyListeners();
          unawaited(_work());
        }),
      );
      // Not asked for while the words were on the screen: let go.
      Timer(const Duration(seconds: 20), () {
        if (asked) return;
        asked = true;
        for (final j in list) {
          unawaited(b.services.discardPicked(j.file));
        }
        b.repeats.clear();
        _settle(b);
      });
    } else if (failed > 0) {
      Toasts.instance.show(
        'Не сохранилось: $failed. Нажмите на карточку, чтобы повторить',
      );
    } else if (b.stuck > 0) {
      Toasts.instance.show('Сохранено, но с телефона не удалилось: ${b.stuck}');
    } else if (b.moved > 0) {
      Toasts.instance.show(
        b.moved == 1
            ? 'Перемещено: в телефоне файла больше нет'
            : 'Перемещено: ${b.moved}. В телефоне их больше нет',
      );
    } else if (b.exact.isNotEmpty) {
      final list = List.of(b.exact);
      final n = list.length;
      Toasts.instance.show(
        n == 1
            ? 'Добавлено. На телефоне файл остался'
            : 'Добавлено: $n. На телефоне они остались',
        action: ToastAction('УДАЛИТЬ С ТЕЛЕФОНА', () async {
          var gone = 0;
          for (final (f, was, id) in list) {
            if (await _dropOriginal(b.vault, f, was, id)) gone++;
          }
          Toasts.instance.show(
            'Удалено с телефона: $gone'
            '${gone < n ? ', не вышло или изменились: ${n - gone}' : ''}',
          );
        }),
      );
    } else if (b.shared > 0) {
      Toasts.instance.show(
        b.shared == 1
            ? 'Этот файл уже был в Notty: места не занял'
            : 'Уже были в Notty: ${b.shared} — места не заняли',
      );
    }
  }

  /// Deletes a file of the phone, if the same bytes really lie here.
  static Future<bool> _dropOriginal(
    Vault v,
    File f,
    FileStat was,
    String id,
  ) async {
    try {
      final now = await f.stat();
      if (v.isDisposed ||
          now.size != was.size ||
          now.modified != was.modified ||
          !await v.sameContent(f, id)) {
        return false;
      }
      await f.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Through its pieces: there is no room for a whole copy.
  Future<void> _byPieces(AddJob j) async {
    final b = j.batch, v = b.vault, rec = j.move!;
    j.state = AddState.saving;
    notifyListeners();
    final m = MoveIn(v, rec);
    await m.run(
      onPart: (done, all) {
        _step(j, all == 0 ? 1 : done / all);
        return !j.cancelled;
      },
    );
    var n = v.get(b.node.id);
    if (n == null) {
      // The note is gone, the file is not to be lost with it.
      n = await v.createNode(NodeType.note, null, title: rec.name);
      Toasts.instance.show('Заметки уже нет: «${rec.name}» лежит на Главной');
    }
    if (!n.attachments.any((a) => a.id == rec.id)) {
      final a = Attachment(
        id: rec.id,
        kind: rec.kind,
        name: rec.name,
        size: rec.size,
        createdAt: v.clock(),
        madeAt: rec.madeAt,
      );
      await v.attachAll(n, [a], gallery: rec.gallery);
      b.added.add(a);
    }
    await v.flush();
    await m.done();
    b.moved++;
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    PlatformServices? held;
    try {
      while (true) {
        final j = jobs.where((j) => j.state == AddState.waiting).firstOrNull;
        if (j == null) break;
        if (held != j.batch.services) {
          held?.busy--;
          held = j.batch.services;
          held.busy++; // no auto-lock meanwhile
        }
        _bar(j);
        try {
          await _one(j);
        } on FileStoppedException {
          j.cancelled = true;
        } catch (e) {
          j
            ..state = AddState.failed
            ..error = e is _Why ? e.text : 'Не вышло: $e';
        }
        if (j.cancelled) {
          _drop(j);
        } else if (j.state == AddState.failed) {
          _settle(j.batch);
          notifyListeners();
        } else {
          _drop(j);
        }
      }
    } finally {
      held?.busy--;
      _working = false;
      _showTask?.cancel();
      _showTask = null;
      final t = _task;
      _task = null;
      if (t != null) {
        final bad = jobs.where((j) => j.state == AddState.failed).length;
        BackgroundWork.instance.finish(
          t,
          result: bad == 0 ? 'Готово' : 'Не сохранилось: $bad',
          failed: bad > 0,
        );
        // The cards said it all: no bar to close by hand.
        if (bad == 0) BackgroundWork.instance.dismiss(t);
      }
    }
  }

  /// The bar and the shade: only for work that takes a while.
  void _bar(AddJob j) {
    final all = jobs.where((x) => x.state != AddState.failed).length;
    final line = all > 1 ? 'Осталось: $all' : j.name;
    final t = _task;
    if (t != null) return BackgroundWork.instance.update(t, line: line);
    _showTask ??= Timer(const Duration(milliseconds: 1500), () {
      if (!_working) return;
      _task = BackgroundWork.instance.start(
        j.batch.services,
        'Добавляю в «${j.batch.node.displayTitle}»',
        onStop: () {
          for (final x in List.of(jobs)) {
            if (x.state != AddState.failed) cancel(x);
          }
        },
      );
      BackgroundWork.instance.update(_task!, line: line);
    });
  }

  DateTime _told = DateTime(0);
  void _step(AddJob j, double p) {
    j.progress = p.clamp(0, 1);
    final now = DateTime.now();
    if (now.difference(_told) < const Duration(milliseconds: 100)) return;
    _told = now;
    if (_task case final t?) {
      BackgroundWork.instance.update(t, progress: j.progress);
    }
    notifyListeners();
  }

  Future<void> _one(AddJob j) async {
    final b = j.batch, v = b.vault, s = b.services;
    if (j.move != null) return _byPieces(j);
    if (!await j.file.exists()) throw const _Why('Файл пропал из памяти');
    var file = j.file;
    var name = j.name;
    final made = <File>[];
    void renamed(String ext) {
      final dot = name.lastIndexOf('.');
      name = '${dot > 0 ? name.substring(0, dot) : name}.$ext';
    }

    try {
      j.state = AddState.saving;
      notifyListeners();
      if (j.kind == AttachmentKind.image && b.compress) {
        final c = await s.compressImage(file);
        if (c.path != file.path) {
          made.add(file = c);
          renamed(c.path.split('.').last);
        }
      } else if (j.kind == AttachmentKind.video && j.side > 0) {
        j.state = AddState.shrinking;
        notifyListeners();
        final small = await _shrink(j);
        if (small != null) {
          made.add(small);
          // Not lighter after all: the untouched one is better.
          if (await small.length() < await file.length() * 0.95) {
            file = small;
            renamed('mp4');
          }
        }
        j
          ..state = AddState.saving
          ..progress = 0;
        notifyListeners();
      }
      if (j.cancelled) throw const FileStoppedException();
      final was = await j.file.stat();
      // Read from the file as it came: a smaller one has lost it.
      final madeAt = await madeAtOf(j.file, j.name);
      // What is kept is the very file, not one made smaller.
      final own = file.path == j.file.path && await s.isOriginal(j.file);
      Future<void> kept(String id) async {
        if (!own) return;
        if (!b.move) return b.exact.add((j.file, was, id));
        await _dropOriginal(v, j.file, was, id) ? b.moved++ : b.stuck++;
      }

      final same = await v.sameFile(file, b.node);
      if (same != null && same.$1.id == b.node.id && !b.again) {
        b.repeats.add(j);
        return;
      }
      if (same != null && same.$1.id != b.node.id) {
        // One file for both notes.
        final a = Attachment.fromJson(same.$2.toJson())..madeAt ??= madeAt;
        await _put(b, a);
        b.shared++;
        await kept(a.id);
        return;
      }
      final size = await file.length();
      final free = await s.freeSpace();
      if (free != null && free < size + 100 * 1024 * 1024) {
        if (b.move &&
            own &&
            size > 0 &&
            free > moveRoom &&
            sharesRoom(file.path)) {
          final id = newId();
          final rec = MoveRecord(
            id: id,
            path: file.path,
            nodeId: b.node.id,
            name: name,
            size: size,
            kind: j.kind,
            gallery: b.gallery,
            madeAt: madeAt,
          );
          if (j.kind == AttachmentKind.video) {
            try {
              // While it is whole.
              final a = Attachment(
                id: id,
                kind: j.kind,
                name: name,
                size: size,
                createdAt: v.clock(),
              );
              await VideoStills.take(v, s, a, file);
            } catch (_) {
              // Made when it is first shown.
            }
          }
          j.move = rec;
          return await _byPieces(j);
        }
        throw _Why(
          'Мало места: нужно ${formatSize(size)}, '
          'свободно ${formatSize(free)}',
        );
      }
      final got = await v.importFile(
        file,
        onPart: (done, all) {
          _step(j, all == 0 ? 1 : done / all);
          return !j.cancelled;
        },
      );
      final a = Attachment(
        id: got.id,
        kind: j.kind,
        name: name,
        size: got.size,
        createdAt: v.clock(),
        madeAt: madeAt,
      );
      if (j.kind == AttachmentKind.video) {
        // Its preview at once, while the video lies here unpacked.
        try {
          await VideoStills.take(v, s, a, file);
        } catch (_) {
          // Made when it is first shown.
        }
      }
      await _put(b, a);
      await kept(a.id);
    } finally {
      for (final f in made) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _put(AddBatch b, Attachment a) async {
    final n = b.vault.get(b.node.id);
    if (n == null) {
      // Deleted for good meanwhile: not brought back by its file.
      await b.vault.dropFile(a.id);
      throw const FileStoppedException();
    }
    if (b.gallery && a.kind == AttachmentKind.image) {
      // Photos attached beside the gallery are shown in it too: they keep
      // their place before the new one.
      final ids = allPhotoIds(n);
      n.gallery = ids;
      if (!b.named) a.name = 'Фото ${ids.length + 1}';
    }
    await b.vault.attachAll(n, [a], gallery: b.gallery);
    b.added.add(a);
  }

  /// The one the phone makes smaller right now.
  AddJob? _making;

  /// The smaller video; null: it could not be made, the video goes in as it
  /// is.
  Future<File?> _shrink(AddJob j) async {
    final s = j.batch.services, i = j.info!;
    final out = File(
      '${(await s.tempDir()).path}/small_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final ask = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      final p = await s.videoSmallProgress();
      if (_making == j) _step(j, p);
    });
    final String r;
    try {
      r = await ShrinkTurn.take(() async {
        if (j.cancelled) return 'stopped';
        _making = j;
        try {
          return await s.videoSmall(
            j.file.path,
            out,
            side: j.side,
            bits: smallBits(i, j.side),
            sound: i.sound,
          );
        } finally {
          _making = null;
        }
      });
    } finally {
      ask.cancel();
    }
    if (r == 'ok' && !j.cancelled && await out.exists()) return out;
    if (await out.exists()) await out.delete();
    if (j.cancelled || r == 'stopped') throw const FileStoppedException();
    Toasts.instance.show('Сжать «${j.name}» не вышло: сохраняю как есть');
    return null;
  }

  @visibleForTesting
  void reset() {
    jobs.clear();
    _closing = false;
    _working = false;
    _task = null;
    _showTask?.cancel();
    _showTask = null;
  }
}

class _Why implements Exception {
  final String text;
  const _Why(this.text);
}

// ------------------------------------------------------------ ways to add

/// Asks what is not clear (the quality of big videos) and starts saving
/// [files] into [node].
Future<AddBatch?> addFilesTo(
  BuildContext context,
  Node node,
  List<File> files, {
  bool gallery = false,
  List<AttachmentKind>? as,
  List<String>? names,
}) async {
  if (files.isEmpty) return null;
  final vault = context.vault, services = context.services;
  final app = context.app;
  final kinds = as ?? [for (final f in files) kindOfFile(f.path)];
  final infos = <VideoInfo?>[
    for (final (i, f) in files.indexed)
      kinds[i] == AttachmentKind.video
          ? await services.videoInfo(f.path)
          : null,
  ];
  final sizes = [for (final f in files) await f.length()];
  var side = 0, move = false;
  final can = {
    for (final s in const [1080, 720])
      if (infos.indexed.any((e) {
        final made = sideFor(e.$2, sizes[e.$1], s);
        // 1080 is offered where it is not the very same as 720.
        return made > 0 &&
            (s == 720 || made != sideFor(e.$2, sizes[e.$1], 720));
      }))
        s,
  };
  var own = false;
  for (final f in files) {
    own = own || await services.isOriginal(f);
  }
  final total = sizes.fold(0, (a, b) => a + b);
  final free = await services.freeSpace();
  // Small things go without a question; after them it is offered to delete
  // them from the phone.
  final ask =
      own &&
      (total >= 50 << 20 || (free != null && free < total + 100 * 1024 * 1024));
  if (can.isNotEmpty || ask) {
    if (!context.mounted) return null;
    final got = await _askQuality(
      context,
      infos,
      sizes,
      can,
      free,
      move: ask,
      photos: kinds.contains(AttachmentKind.image),
    );
    if (got == null) {
      for (final f in files) {
        await services.discardPicked(f);
      }
      return null;
    }
    move = got == _moveIt;
    if (move && !await services.canReadPhone()) {
      Toasts.instance.show(
        'Включите «Доступ ко всем файлам» и добавьте ещё раз: без него '
        'Android не даёт убирать файлы',
      );
      await services.askReadPhone();
      return null;
    }
    side = move ? 0 : got;
    if (!move && can.isNotEmpty && side != vault.settings.videoSide) {
      app.updateSettings(vault.settings.copyWith(videoSide: side));
    }
  }
  return MediaAdder.instance.add(
    vault,
    services,
    node,
    files,
    kinds: kinds,
    infos: infos,
    names: names,
    side: side,
    gallery: gallery,
    move: move,
  );
}

/// The answer of [_askQuality]: moved, not copied.
const _moveIt = -1;

Future<int?> _askQuality(
  BuildContext context,
  List<VideoInfo?> infos,
  List<int> sizes,
  Set<int> can,
  int? free, {
  required bool move,
  required bool photos,
}) {
  final last = context.vault.settings.videoSide;
  int total(int side) {
    var sum = 0;
    for (final (i, v) in infos.indexed) {
      if (v == null) {
        if (move) sum += sizes[i];
        continue;
      }
      final s = sideFor(v, sizes[i], side);
      sum += s == 0 ? sizes[i] : smallSize(v, s);
    }
    return sum;
  }

  final videos = infos.whereType<VideoInfo>().length;
  final fits = !move || free == null || free >= total(0) + (100 << 20);
  int short(VideoInfo i) => i.width < i.height ? i.width : i.height;
  // Nothing gets a smaller frame by it.
  bool same(int s) => infos.indexed.every((e) {
    final made = sideFor(e.$2, sizes[e.$1], s);
    return made == 0 || made == short(e.$2!) & ~1;
  });
  // «1080p», when all that are made again have one frame.
  String frame(int s) {
    final l = {
      for (final (i, v) in infos.indexed)
        if (v != null && sideFor(v, sizes[i], s) > 0) short(v),
    };
    return l.length == 1
        ? ', останется ${l.single}p'
        : ', размер кадра прежний';
  }

  final stay = infos.indexed
      .where(
        (e) =>
            e.$2 != null &&
            can.every((s) => sideFor(e.$2, sizes[e.$1], s) == 0),
      )
      .length;
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                move && videos != sizes.length
                    ? (sizes.length == 1 ? 'Файл' : 'Файлы: ${sizes.length}')
                    : videos == 1
                    ? 'Видео ${short(infos.whereType<VideoInfo>().first)}p'
                    : 'Видео: $videos',
              ),
              subtitle: Text(
                [
                  if (free != null) 'Свободно на телефоне ${formatSize(free)}',
                  if (stay > 0 && can.isNotEmpty)
                    'Небольшие останутся как есть: $stay',
                ].join('\n'),
              ),
            ),
            for (final s in [0, ...can])
              ListTile(
                key: Key('videoSide_$s'),
                enabled: s > 0 || fits,
                leading: Icon(
                  (s > 0 || fits) &&
                          (last == s || (s == 0 && !can.contains(last)))
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: c.accent,
                ),
                title: Text(
                  s > 0
                      ? same(s)
                            ? 'Сжать${frame(s)}'
                            : 'Сжать до ${s}p'
                      : move
                      ? 'Скопировать'
                      : 'Как есть',
                ),
                subtitle: !move
                    ? Text(
                        s == 0
                            ? 'качество не меняется'
                            : same(s)
                            ? 'чёткость почти та же, места меньше'
                            : 'картинка мельче: на телефоне почти не '
                                  'видно, на большом экране мягче',
                      )
                    : Text(
                        s > 0
                            ? 'видео станет меньше, на телефоне останется прежнее'
                            : !fits
                            ? 'не поместится: мало места'
                            : 'на телефоне тоже останется',
                      ),
                trailing: Text(
                  s == 0 ? formatSize(total(0)) : '≈ ${formatSize(total(s))}',
                ),
                onTap: () => Navigator.pop(c, s),
              ),
            if (move)
              ListTile(
                key: const Key('addMove'),
                leading: Icon(Icons.drive_file_move, color: c.accent),
                title: const Text('Переместить'),
                subtitle: Text(
                  'с телефона удалится, останется только здесь. Хватит и '
                  'почти полной памяти'
                  '${photos ? '. Фото без сжатия' : ''}',
                ),
                trailing: Text(formatSize(sizes.fold(0, (a, b) => a + b))),
                onTap: () => Navigator.pop(c, _moveIt),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The phone's gallery, photos and videos together, straight away.
Future<AddBatch?> addFromPhone(
  BuildContext context,
  Node node, {
  bool gallery = false,
  bool albums = false,
}) async {
  final files = await context.services.pickMedia(
    albums: albums,
    onCopy: () => Toasts.instance.show('Беру выбранное…'),
  );
  if (!context.mounted) return null;
  return addFilesTo(context, node, files, gallery: gallery);
}

Future<AddBatch?> addFromFiles(
  BuildContext context,
  Node node, {
  bool gallery = false,
}) async {
  final files = await pickFromPhone(context);
  if (!context.mounted) return null;
  return addFilesTo(context, node, files, gallery: gallery);
}

/// The camera: a photo, a video or a paper.
Future<AddBatch?> addFromCamera(
  BuildContext context,
  Node node, {
  bool gallery = false,
}) async {
  final services = context.services;
  final what = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('takePhoto'),
              leading: const Icon(Icons.photo_camera),
              title: const Text('Сделать фото'),
              onTap: () => Navigator.pop(c, 'photo'),
            ),
            ListTile(
              key: const Key('takeVideo'),
              leading: const Icon(Icons.videocam),
              title: const Text('Снять видео'),
              onTap: () => Navigator.pop(c, 'video'),
            ),
            ListTile(
              key: const Key('takeScan'),
              leading: const Icon(Icons.document_scanner),
              title: const Text('Снять документ'),
              subtitle: const Text('Листы в PDF, ровные фото или только текст'),
              onTap: () => Navigator.pop(c, 'scan'),
            ),
          ],
        ),
      ),
    ),
  );
  if (what == null || !context.mounted) return null;
  if (what == 'scan') {
    await scanInto(context, node: node, gallery: gallery);
    return null;
  }
  final f = what == 'video'
      ? await services.takeVideo()
      : await services.pickImage(camera: true, compress: false);
  if (f == null || !context.mounted) return null;
  return addFilesTo(context, node, [f], gallery: gallery);
}

/// Photos and videos other notes have already: the same files, no copies.
Future<bool> addFromNotty(
  BuildContext context,
  Node node, {
  bool gallery = false,
}) async {
  final vault = context.vault;
  final got = await pickOwnMedia(context, node);
  if (got == null || got.isEmpty) return false;
  await vault.attachAll(node, [
    for (final a in got) Attachment.fromJson(a.toJson()),
  ], gallery: gallery);
  Toasts.instance.show('Добавлено: ${got.length}. Места больше не занимает');
  return true;
}

/// A sheet written by hand becomes a picture of [node].
Future<void> inkInto(
  BuildContext context,
  Node node, {
  bool gallery = false,
}) async {
  final vault = context.vault;
  final a = await openInk(context, node: node);
  if (a == null || !gallery || node.gallery.contains(a.id)) return;
  node.gallery = [...node.gallery, a.id];
  await vault.save(node);
}

/// One of the pictures [node] already holds becomes one of its photos.
Future<void> addFromHere(
  BuildContext context,
  Node node,
  List<String> ids,
) async {
  final vault = context.vault;
  final id = await choosePicture(context, ids, null, title: 'Фото этой записи');
  if (id == null || node.gallery.contains(id)) return;
  node.gallery = [...node.gallery, id];
  await vault.save(node);
}

/// A copied picture or link.
Future<void> pasteInto(
  BuildContext context,
  Node node,
  String kind, {
  bool gallery = false,
}) async {
  final vault = context.vault, services = context.services;
  if (kind == 'image') {
    final f = await services.pasteImage();
    if (!context.mounted) return;
    if (f == null) {
      Toasts.instance.show('Скопированную картинку открыть не вышло');
      return;
    }
    await addFilesTo(context, node, [f], gallery: gallery);
    return;
  }
  final text = (await services.pasteText()).trim();
  final link = RegExp(r'https?://\S+').firstMatch(text)?[0];
  if (link == null) {
    Toasts.instance.show('В скопированном нет ссылки');
    return;
  }
  await vault.addLink(node, link);
}

/// «Добавить»: every way at once; [rest]: only those the bar under the note
/// has no button for.
Future<void> showAddSheet(
  BuildContext context,
  Node node, {
  bool gallery = false,
  bool rest = false,
}) async {
  final clip = await context.services.clipKind();
  if (!context.mounted) return;
  final app = context.app;
  // Attached to this very note, but not among its photos yet.
  final here = [
    if (gallery)
      for (final a in node.attachments)
        if (a.kind == AttachmentKind.image && !node.gallery.contains(a.id))
          a.id,
  ];
  final run = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: StatefulBuilder(
          builder: (c, set) {
            Widget row(
              String key,
              IconData icon,
              String title,
              Future<void> Function() f, [
              String? sub,
            ]) => ListTile(
              key: Key(key),
              leading: Icon(icon, color: c.accent),
              title: key == 'addOcr'
                  ? Locked(const {Needs.text}, child: Text(title))
                  : Text(title),
              subtitle: sub == null ? null : Text(sub),
              onTap: () => Navigator.pop(c, f),
            );
            final small = app.vault.settings.compressImages;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (clip != null)
                  row(
                    'addPaste',
                    Icons.content_paste,
                    clip == 'image'
                        ? 'Вставить картинку'
                        : 'Вставить ссылку из буфера',
                    () => pasteInto(context, node, clip, gallery: gallery),
                  ),
                if (!rest) ...[
                  row(
                    'addPhone',
                    Icons.photo_library,
                    'Фото и видео',
                    () => addFromPhone(context, node, gallery: gallery),
                    'Из галереи телефона',
                  ),
                ],
                // Also beside «Галерея» at the foot of a note: the phone's own
                // gallery gives a few hundred at once and no whole albums.
                row(
                  'addAlbum',
                  Icons.photo_album_outlined,
                  'Альбом целиком',
                  () => addFromPhone(
                    context,
                    node,
                    gallery: gallery,
                    albums: true,
                  ),
                  'Или сразу все фото: без предела по числу',
                ),
                if (!rest) ...[
                  row(
                    'addCamera',
                    Icons.photo_camera,
                    'Камера',
                    () => addFromCamera(context, node, gallery: gallery),
                    'Фото, видео или документ',
                  ),
                  if (!gallery)
                    row(
                      'addVoice',
                      Icons.mic,
                      'Записать голос',
                      () => recordVoice(context, node),
                    ),
                  row(
                    'addFile',
                    Icons.attach_file,
                    'Файлы телефона',
                    () => addFromFiles(context, node, gallery: gallery),
                    'Любые: по папкам, с поиском, сразу много',
                  ),
                ],
                if (here.isNotEmpty)
                  row(
                    'addHere',
                    Icons.photo_library_outlined,
                    'Из фото этой записи',
                    () => addFromHere(context, node, here),
                    'Уже лежат в ней: ${here.length}',
                  ),
                row(
                  'addNotty',
                  Icons.collections_bookmark,
                  'Взять из Notty',
                  () => addFromNotty(context, node, gallery: gallery),
                  'Из других заметок, без второй копии',
                ),
                row(
                  'addWeb',
                  Icons.language,
                  'Фото и файлы с сайта',
                  () => openWebPhotos(context, node: node),
                  'Альбом ВК или страница целиком',
                ),
                row(
                  'addInk',
                  Icons.draw_outlined,
                  'Написать от руки',
                  () => inkInto(context, node, gallery: gallery),
                  'Чистый лист: пальцем или стилусом',
                ),
                if (!gallery) ...[
                  row(
                    'addOcr',
                    Icons.text_fields,
                    'Текст с фото',
                    () => ocrNewPhoto(context, node),
                    'Прочитает буквы и допишет в заметку',
                  ),
                  row(
                    'link_web',
                    Icons.link,
                    'Ссылка на сайт',
                    () => addLinkTo(context, node, 'web'),
                  ),
                  row(
                    'link_note',
                    Icons.description_outlined,
                    'Ссылка на заметку',
                    () => addLinkTo(context, node, 'note'),
                  ),
                  row(
                    'link_geo',
                    Icons.place_outlined,
                    'Место на карте',
                    () => addLinkTo(context, node, 'geo'),
                  ),
                ],
                const Divider(height: 1),
                SwitchListTile(
                  key: const Key('pickCompress'),
                  secondary: const Icon(Icons.compress),
                  title: const Text('Сжимать фото'),
                  subtitle: Text(
                    small
                        ? 'Меньше места, качество почти то же'
                        : 'Фото хранятся как в галерее',
                  ),
                  value: small,
                  onChanged: (v) {
                    app.updateSettings(
                      app.vault.settings.copyWith(compressImages: v),
                    );
                    set(() {});
                  },
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  if (run != null && context.mounted) await run();
}

/// «Подпись»: words under a photo or video.
Future<void> editCaption(BuildContext context, Attachment a) async {
  final vault = context.vault;
  final t = await promptText(
    context,
    'Подпись',
    initial: a.caption,
    hint: 'Видна под фото и находится поиском',
  );
  if (t != null) await vault.setCaption(a.id, t);
}

// ------------------------------------------------------------------ cards

/// The files on their way into [node], with the share done and a way out.
class PendingMedia extends StatelessWidget {
  final Node node;
  final EdgeInsets padding;
  const PendingMedia({
    super.key,
    required this.node,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: MediaAdder.instance,
    builder: (context, _) {
      final jobs = MediaAdder.instance.of(node);
      if (jobs.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: padding,
        child: SizedBox(
          height: 104,
          child: ListView.separated(
            key: const Key('pendingMedia'),
            scrollDirection: Axis.horizontal,
            itemCount: jobs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) => _PendingCard(jobs[i]),
          ),
        ),
      );
    },
  );
}

class _PendingCard extends StatelessWidget {
  final AddJob job;
  const _PendingCard(this.job);

  @override
  Widget build(BuildContext context) {
    final failed = job.state == AddState.failed;
    const small = TextStyle(color: Colors.white, fontSize: 11);
    return SizedBox(
      width: 104,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: GestureDetector(
          onTap: failed ? () => MediaAdder.instance.retry(job) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: NColors.panel,
                child: job.kind == AttachmentKind.image
                    ? Image(
                        image: PictureFile.of(job.file, wide: 300),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )
                    : Align(
                        alignment: const Alignment(-0.9, -0.9),
                        child: Icon(
                          switch (job.kind) {
                            AttachmentKind.video => Icons.movie,
                            AttachmentKind.audio => Icons.audiotrack,
                            _ => Icons.insert_drive_file,
                          },
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
              ),
              const ColoredBox(color: Colors.black54),
              Align(
                alignment: Alignment(0, failed ? -0.55 : 0),
                child: failed
                    ? const Icon(Icons.refresh, color: Colors.white, size: 28)
                    : SizedBox(
                        width: 34,
                        height: 34,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: context.accent,
                          backgroundColor: Colors.white24,
                          value: job.state == AddState.waiting
                              ? 0
                              : job.progress > 0
                              ? job.progress
                              : null,
                        ),
                      ),
              ),
              Positioned(
                left: 4,
                right: 4,
                bottom: 4,
                child: Text(
                  switch (job.state) {
                    AddState.waiting => 'Ждёт',
                    AddState.shrinking =>
                      'Сжимаю ${(job.progress * 100).round()}%',
                    AddState.saving =>
                      '${job.batch.move ? 'Переношу' : 'Сохраняю'} ${(job.progress * 100).round()}%',
                    AddState.failed => job.error ?? 'Не вышло',
                  },
                  maxLines: failed ? 3 : 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: small,
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  key: Key('pendingCancel_${job.name}'),
                  tooltip: job.move != null
                      ? 'Остановить'
                      : failed
                      ? 'Убрать'
                      : 'Не добавлять',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => MediaAdder.instance.cancel(job),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
