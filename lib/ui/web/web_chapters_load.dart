/// Chapters of a site into a comic: the browser on the screen goes through
/// them and hands over the pages of each, here they come and are put together
/// in the background.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/chapter_twins.dart' show twinOf;
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_fix.dart' show putPages;
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show firstPageCover, putChapter;
import '../../data/vault.dart';
import '../../data/web_chapters.dart';
import '../../data/web_files.dart';
import '../../data/web_left.dart';
import '../../data/web_photos.dart';
import '../../data/web_ways.dart' show whyNot;
import '../../services/background_work.dart';
import '../../services/chapter_names.dart';
import '../../services/comic_words.dart' show WordsMaker;
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import '../widgets/toasts.dart';
import 'web_download.dart';

/// One chapter on its way here.
class WebChapter {
  final String url, label;
  final WebChapterName name;
  final List<WebPhoto> photos;

  /// Asks in the name of its own page.
  final WebAsker asker;
  WebChapter({
    required this.url,
    required this.label,
    required this.name,
    required this.photos,
    required this.asker,
    this.openPages = false,
    this.said = 0,
  });

  /// How many pages the site itself says there are; 0 = it does not.
  final int said;

  /// The big copy lies on the page of each photo.
  final bool openPages;

  String get called => name.number.isNotEmpty
      ? '${name.volume.isEmpty ? '' : 'том ${name.volume}, '}'
            'глава ${name.number}'
      : label.isEmpty
      ? 'глава'
      : label;

  final _files = <int, (File, String)>{};

  /// All of it was here already: nothing is downloaded.
  var _had = false;
  final _why = <String>{};
  Directory? _dir;

  /// Stands in the place of a shorter one, whose pages are kept.
  var _over = false;
  int get lack => lacks.length + math.max(0, said - photos.length);

  /// As it lies in the comic, maybe without some pages yet.
  Chapter? _put;
  List<int> get lacks => _had
      ? const []
      : [
          for (var i = 0; i < photos.length; i++)
            if (!_files.containsKey(i)) i + 1,
        ];
}

class WebChaptersRun {
  final Vault v;
  final WebAsker asker;
  final Node n;

  /// The list they are of; kept in the comic, so that it can be looked at
  /// again.
  final String address;

  /// A comic made for them: it has no cover yet.
  final bool fresh;
  WebChaptersRun({
    required this.v,
    required this.asker,
    required this.n,
    required this.address,
    required this.all,
    this.fresh = false,
  }) {
    final s = asker.services;
    task = _work.start(
      s,
      // What lies behind a password is not named.
      v.isHidden(n) || v.isBehindLock(n)
          ? 'Главы с сайта'
          : 'Главы: ${n.displayTitle}',
      onStop: () => stopped = true,
      beforeRetry: () => stopped = false,
      web: true,
    );
    webGoing.add(n.id);
    v.stopAtLock(() => stopped = _locked = true);
    asker.page?.hold();
    unawaited(_go());
  }

  /// Chapters that were here already and were only filled up.
  var _old = 0;

  /// Seconds to wait before asking once more for what did not come.
  @visibleForTesting
  static List<int> pauses = const [4, 15];

  static final _work = BackgroundWork.instance;
  late final WorkTask task;

  /// It stopped for want of room.
  var full = false;

  /// How many there will be; less when some have no pages.
  int all;
  var stopped = false;
  var _closed = false;
  var _done = 0, _pages = 0;
  var _gone = false;
  final _line = <WebChapter>[];
  final _here = <WebChapter>[];

  /// What did not come and why.
  final missed = <String, String>{};
  Completer<void>? _more;

  int get waiting => _line.length;

  var _locked = false;

  /// Chapters that will be looked into after the ones added.
  var todo = const <WebFile>[];

  Future<void> _keep() => keepLeft(
    v,
    n,
    WebLeft(
      address: address,
      agent: asker.agent,
      chapters: [
        for (final c in [..._here, ..._line])
          if (c._put == null)
            (
              url: c.url,
              label: c.label,
              name: c.name,
              photos: c.photos,
              openPages: c.openPages,
            ),
      ],
      links: todo,
    ),
  );

  void add(WebChapter c) {
    _line.add(c);
    if (!stopped) unawaited(_keep().then((_) {}, onError: (_) {}));
    _more?.complete();
    _more = null;
  }

  /// No more will be added.
  void close() {
    _closed = true;
    _more?.complete();
    _more = null;
  }

  /// How much has come and in how many pages: the rest is judged by it.
  var _bytes = 0, _seen = 0;

  /// About how many bytes are still to come, 0 = too early to tell.
  @visibleForTesting
  int get ahead {
    if (_seen < 5 || _done == 0) return 0;
    final known = [..._here, ..._line];
    final each =
        known.fold(0, (a, c) => a + c.photos.length) /
        math.max(1, known.length);
    final now = _here.length > _done ? _here.last.lacks.length : 0;
    final pages =
        now +
        _line.fold(0, (a, c) => a + c.photos.length) +
        math.max(0, all - _done - _line.length - (now > 0 ? 1 : 0)) * each;
    return (_bytes / _seen * pages).round();
  }

  String get _left {
    final n = ahead;
    return n < 1 << 20 ? '' : ' · ещё примерно ${formatSize(n)}';
  }

  var _warned = false;

  /// False = the phone is full. Said beforehand if all of it will not fit.
  Future<bool> _room() async {
    int? free;
    try {
      free = await asker.services.freeSpace();
    } catch (_) {
      // Then it is seen when it is.
    }
    if (free == null) return true;
    if (!_warned && ahead > 0 && ahead > free - _spare) {
      _warned = true;
      Toasts.instance.show(
        'Может не хватить места: главам нужно ещё примерно '
        '${formatSize(ahead)}, свободно ${formatSize(free)}',
      );
    }
    return free > _spare;
  }

  static const _spare = 200 << 20;

  void _say([WebChapter? c, int got = 0]) => _work.update(
    task,
    line:
        '${c == null ? '$_done из $all' : '$_done из $all · ${c.called}, '
                  '$got из ${c.photos.length}'}$_left',
    progress: math.min(
      1,
      (_done + (c == null ? 0 : got / c.photos.length)) / math.max(1, all),
    ),
  );

  /// The pages of [c] that are not here yet.
  Future<void> _load(WebChapter c) async {
    await _ask(c, 3);
    // A site that is asked much gives less for a while: later and calmer.
    for (final s in pauses) {
      if (c.lacks.isEmpty || c._files.isEmpty || stopped) return;
      for (var i = 0; i < s * 4 && !stopped; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      c._why.clear();
      await _ask(c, 1);
    }
  }

  Future<void> _ask(WebChapter c, int at) async {
    final dir = c._dir ??= await (await c.asker.services.tempDir()).createTemp(
      'webch_',
    );
    final line = [for (final i in c.lacks) i - 1];
    var next = 0, refused = 0;
    Future<void> worker() async {
      while (next < line.length && !stopped && refused < 6) {
        final i = line[next++];
        var said = 0;
        (Uint8List, String)? r;
        try {
          r = await c.asker.photo(
            c.photos[i],
            openPage: c.openPages,
            stopped: () => stopped,
            status: (x) => said = x,
          );
        } catch (_) {
          // No answer at all.
        }
        if (r == null) {
          if (stopped) return;
          c._why.add(whyNot(said));
          refused = said == 401 || said == 403 ? refused + 1 : 0;
          continue;
        }
        refused = 0;
        final f = File(p.join(dir.path, '$i'));
        await f.writeAsBytes(r.$1);
        c._files[i] = (f, r.$2);
        _bytes += r.$1.length;
        _seen++;
        _say(c, c._files.length);
      }
    }

    await Future.wait([for (var i = 0; i < at; i++) worker()]);
  }

  /// What has come as one chapter; how many pages there are more.
  Future<int> _join(WebChapter c) async {
    final made = File(p.join(c._dir!.path, 'made.zip'));
    final z = await ZipOut.create(made);
    var whole = false;
    try {
      for (var i = 0; i < c.photos.length; i++) {
        final f = c._files[i];
        if (f == null) continue;
        await z.addFile(
          '${'${i + 1}'.padLeft(4, '0')}'
          '${isPageName('1${f.$2}') ? f.$2 : '.jpg'}',
          f.$1,
        );
      }
      whole = true;
    } finally {
      await z.close(whole: whole);
    }
    // Taken from this very page before and shorter: the new pages go in its
    // place, the former are kept.
    final old = c._put == null
        ? cameFrom(n, c.url) ??
              // By another address: told by the pages themselves.
              await twinOf(
                v,
                n,
                Chapter(
                  id: '',
                  volume: c.name.volume,
                  number: c.name.number,
                  name: c.name.name,
                ),
                made,
              )
        : null;
    if (old != null && !old.away) {
      c._put = old;
      _old++;
      _got(c, old.id);
      if (old.pages >= c._files.length) {
        await made.delete();
        // Asked again and it shows no more: not offered for ever.
        if (c.lacks.isEmpty) await _lack(c, 0);
        return 0;
      }
      c._over = true;
    }
    if (c._over) {
      final id = c._put!.id;
      final before =
          chaptersOf(n).where((x) => x.id == id).firstOrNull?.pages ?? 0;
      await putPages(v, n, id, made);
      if (await made.exists()) await made.delete();
      await _lack(c);
      return c._files.length - before;
    }
    final was_ = c._put;
    // It may have got its name since.
    final had = was_ == null
        ? null
        : chaptersOf(n).where((x) => x.id == was_.id).firstOrNull ?? was_;
    final ch = Chapter(
      id: had?.id ?? newId(),
      read: had?.read ?? false,
      volume: had?.volume ?? c.name.volume,
      number: had?.number ?? c.name.number,
      name: had != null
          ? had.name
          : c.name.name.isEmpty && c.name.number.isEmpty
          ? 'Глава ${chaptersOf(n).length + 1}'
          : c.name.name,
    );
    final got = await v.importFile(made);
    await made.delete();
    _got(c, ch.id);
    await putChapter(v, n, ch, got);
    if (had != null) await v.removeAttachment(n, had.att);
    c._put = ch;
    await _lack(c);
    return c._files.length - (had?.pages ?? 0);
  }

  /// Where a chapter came from, to know it again.
  void _got(WebChapter c, String id) {
    final web = n.data['web'] = {...?(n.data['web'] as Map?)};
    final was = (web[address] as Map?) ?? const {};
    web[address] = {
      ...was,
      'got': {...?(was['got'] as Map?), c.url: id},
    };
  }

  /// [id] has all that the site shows: not looked through again.
  void _whole(String id) {
    final web = n.data['web'] = {...?(n.data['web'] as Map?)};
    final was = (web[address] as Map?) ?? const {};
    web[address] = {
      ...was,
      'whole': {...?(was['whole'] as List?), id}.toList(),
    };
  }

  /// What is missing is said where the chapter stands.
  Future<void> _lack(WebChapter c, [int? left]) async {
    final l = chaptersOf(n);
    for (final x in l) {
      if (x.id == c._put!.id) {
        x.lack = left ?? c.lack;
        if (x.lack == 0) _whole(x.id);
      }
    }
    setChapters(n, l);
    await v.save(n);
  }

  Future<bool> _take(WebChapter c) async {
    final before = c._files.length;
    // Here already, and the site shows no more pages than there are: nothing
    // to download.
    if (c._put == null && c._files.isEmpty && c.photos.length >= c.said) {
      final had = cameFrom(n, c.url);
      if (had != null && !had.away && had.pages >= c.photos.length) {
        c
          .._put = had
          .._had = true;
        _old++;
        _got(c, had.id);
        await _lack(c, 0);
        return true;
      }
    }
    await _load(c);
    if (v.get(n.id) == null) {
      _gone = stopped = true;
      return false;
    }
    if (c._files.isEmpty || c._files.length == before && c._put != null) {
      missed[c.called] = c._why.isEmpty ? 'не успели' : c._why.join(', ');
      return false;
    }
    _pages += await _join(c);
    if (c.lack > 0 && c.lacks.isEmpty && c.photos.length < c.said) {
      missed[c.called] =
          'на сайте ${c.said} стр., показал он ${c.photos.length}';
      await _drop(c);
      return false;
    }
    if (c.lacks.isEmpty) {
      missed.remove(c.called);
      await _drop(c);
      return true;
    }
    final l = c.lacks;
    missed[c.called] =
        'нет страниц ${l.take(8).join(', ')}${l.length > 8 ? '…' : ''}'
        '${c._why.isEmpty ? '' : ' (${c._why.join(', ')})'}';
    return false;
  }

  Future<void> _drop(WebChapter c) async {
    try {
      await c._dir?.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> _go() async {
    _say();
    while (!stopped) {
      if (_line.isEmpty) {
        if (_closed) break;
        _work.rest(task, true);
        await (_more ??= Completer<void>()).future.timeout(
          const Duration(seconds: 1),
          onTimeout: () {},
        );
        continue;
      }
      _work.rest(task, false);
      await _work.webTurn(task, stopped: () => stopped);
      if (stopped || _line.isEmpty) continue;
      if (!await _room()) {
        full = stopped = true;
        break;
      }
      final c = _line.removeAt(0);
      _here.add(c);
      try {
        await _take(c);
      } catch (_) {
        missed[c.called] = 'не получилось сохранить';
      }
      _done++;
      _say();
      if (fresh &&
          _done == 1 &&
          !_gone &&
          n.gallery.isEmpty &&
          chaptersOf(n).isNotEmpty) {
        try {
          await firstPageCover(
            v,
            n,
            await asker.services.tempDir(),
          ).timeout(const Duration(seconds: 20));
        } catch (_) {
          // A cover can be chosen later.
        }
      }
    }
    for (final c in _line) {
      missed[c.called] = full ? 'мало места на телефоне' : 'не успели';
    }
    await _read();
    // Closed by the lock: it is offered again after the way in.
    if (!_gone && !_locked && !full) {
      try {
        await keepLeft(v, n, null);
      } catch (_) {}
    }
    if (!_gone) {
      task.retry.addAll([
        for (final c in [..._here, ..._line])
          if (c._put == null || c.lacks.isNotEmpty)
            () async {
              c._why.clear();
              final ok = await _take(c);
              _button();
              return ok;
            },
      ]);
    }
    asker.page?.release();
    webGoing.remove(n.id);
    _button();
    final put = _here.where((c) => c._put != null).length;
    _work.finish(
      task,
      result: _gone
          ? 'Комикса больше нет'
          : [
              if (full)
                'Кончилось место, остальное ждёт в «Загрузках»'
              else if (stopped)
                'Остановлено',
              _old > 0 && _old >= put
                  ? _pages > 0
                        ? 'Глав проверено: $put, добавлено страниц: $_pages'
                        : 'Глав проверено: $put, новых страниц нет'
                  : 'Глав: $put, страниц: $_pages',
              if (missed.isNotEmpty && !full) 'не всё дошло: ${missed.length}',
            ].join(', '),
      failed: _gone || missed.isNotEmpty,
    );
  }

  /// What the site did not call them is read off their pages.
  Future<void> _read() async {
    final l = [
      for (final c in _here)
        if (c._put case final x?)
          // «Экстра» is a name: there is nothing to look for.
          if (c.name.name.isEmpty) x.id,
    ];
    final eyes = l.isEmpty || stopped || _gone ? null : WordsMaker.openEyes();
    if (eyes == null) return;
    final ask = pagesBy(v, eyes);
    var hung = false;
    try {
      await nameChapters(
        v,
        n,
        l,
        // Behind other apps the phone may not draw: a page that does not
        // come holds up nothing.
        (c, i) => ask(c, i).timeout(
          const Duration(seconds: 40),
          onTimeout: () {
            hung = true;
            return const [];
          },
        ),
        stopped: () => hung || stopped || v.isDisposed,
        on: (i, all) => _work.update(
          task,
          line: 'Читаю названия глав: ${i + 1} из $all',
          progress: i / all,
        ),
      );
    } catch (_) {
      // The chapters are here; only their names are not known.
    } finally {
      unawaited(eyes.close());
    }
  }

  void _button() => task
    ..actionLabel = missed.isEmpty || _gone ? 'ОТКРЫТЬ' : 'ПОДРОБНЕЕ'
    ..action = (c) => missed.isEmpty ? openNode(c, n) : _tell(c);

  void _tell(BuildContext context) => unawaited(
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Не всё дошло'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in missed.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${e.key}\n'),
                        TextSpan(
                          text: e.value,
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ЗАКРЫТЬ'),
          ),
          if (v.get(n.id) != null)
            TextButton(
              key: const Key('webChaptersOpen'),
              onPressed: () {
                Navigator.pop(c);
                openNode(context, n);
              },
              child: const Text('К КОМИКСУ'),
            ),
        ],
      ),
    ),
  );
}
