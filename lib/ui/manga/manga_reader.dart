/// Reading a manga (pages turned) or a manhwa (one long strip). Chapters go
/// one into another: the next one is prepared while this one is read.
library;

import '../part_lock.dart';
import '../../data/page_who.dart' show pageKey;
import '../who/who_pick.dart' show markPagesFor;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/background_work.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_looks.dart';
import '../../data/day_log.dart';
import '../../data/page_fix.dart'
    show PageSource, lookAtPage, oldPagesBack, replacePage;
import '../../data/page_zip.dart';
import '../../data/vault.dart';
import '../../editor/photo_editor_screen.dart' show editPage;
import '../../editor/photo_paint.dart' show PhotoRenderer;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/media_gallery.dart' show pickAlbumFor;
import '../widgets/note_multi_picker.dart';
import 'chapters_screen.dart';
import 'manga_look.dart';
import 'manga_page.dart';
import 'page_info.dart';
import '../widgets/reading_line.dart';
import 'comic_words_ui.dart';
import 'cuts_screen.dart';
import 'page_thumbs.dart';
import 'words_paint.dart';
import '../../services/comic_voice.dart';
import '../../services/comic_words.dart';
import '../../data/strip_scenes.dart';
import '../../services/strip_maker.dart';
import '../../services/extra_part.dart';
import '../../data/photo_look.dart' show Box;
import '../parts.dart';
import 'comic_voice_ui.dart';
import 'pages_screen.dart';
import 'best_frames.dart';
import 'scenes_screen.dart';
import 'seam_screen.dart';
import '../widgets/phone_buttons.dart';
import '../who/photo_search.dart' show openPhotoSearch;
import '../widgets/picture_file.dart';

/// Opens [chapter] of [n] (null: where it was left).
Future<void> readManga(BuildContext context, Node n, [Chapter? chapter]) async {
  final list = chaptersOf(n);
  final c = chapter ?? nextChapter(n) ?? list.firstOrNull;
  if (c == null) return;
  if (c.away) {
    await explainAway(context, n, c);
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => MangaReader(nodeId: n.id, chapterId: c.id),
    ),
  );
}

class MangaReader extends StatefulWidget {
  final String nodeId;
  final String chapterId;

  /// Null: where it was left.
  final int? page;
  const MangaReader({
    super.key,
    required this.nodeId,
    required this.chapterId,
    this.page,
  });

  @override
  State<MangaReader> createState() => MangaReaderState();
}

/// A place on the way: a page or a piece of one, two pages side by side, or
/// a line between chapters.
class _Cell {
  final int chapter;

  /// Left to right as in the archive; empty = the end line after [chapter].
  final List<int> pages;
  final int piece;
  final double height;

  /// A half of a wide page: −1 left, 1 right.
  final int half;
  const _Cell(
    this.chapter,
    this.pages, {
    this.piece = 0,
    this.height = 0,
    this.half = 0,
  });
}

class MangaReaderState extends State<MangaReader>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final Vault _vault = context.vault;
  late final _app = context.app;
  late final _services = context.services;
  late final Node node = _vault.get(widget.nodeId)!;
  bool _ready = false;
  late MangaLook _look;

  /// Chapters opened, one after another.
  final _run = <OpenChapter>[];
  bool _loading = false;
  String? _error;
  Chapter? _failed;

  /// Where the reader is.
  int _chapter = 0;
  int _page = 0;
  double _into = 0;

  bool _bars = true;
  PageController? _pages;
  ScrollController? _scroll;
  final _shot = GlobalKey();

  /// Grows with every jump, so that the list is built anew there.
  int _rev = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _look = MangaLook.fromJson(_vault.settings.manga);
    WidgetsBinding.instance.addObserver(this);
    _keys.set(_look.keys);
    _app.beforeLock.add(_flush);
    _job.addListener(_readWords);
    _scenes.addListener(_recut);
    _voice.addListener(_onVoice);
    _clock.touch();
    unawaited(_services.keepScreenOn(true));
    unawaited(_services.underCutout(true));
    BackgroundWork.instance.cover(true);
    AbovePhoneButtons.lieUnder(true);
    if (_look.light != null) unawaited(_services.setBrightness(_look.light));
    final cache = PaintingBinding.instance.imageCache;
    _cacheWas = cache.maximumSizeBytes;
    cache.maximumSizeBytes = 260 << 20;
    final at = mangaPlace(node);
    final here = at?.chapter == widget.chapterId ? at : null;
    unawaited(
      widget.page != null
          ? _openAt(widget.chapterId, widget.page!)
          : _openAt(widget.chapterId, here?.page ?? 0, into: here?.into ?? 0),
    );
  }

  int? _cacheWas;
  late final _clock = ReadClock(_vault, node);
  late final _keys = TurnKeys(_services, () => context, (on) {
    if (!_loading) _turn(on);
  });

  @override
  void dispose() {
    _going?.dispose();
    _keys.dispose();
    _clock.dispose();
    _sideways.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _app.beforeLock.remove(_flush);
    _job.removeListener(_readWords);
    _scenes.removeListener(_recut);
    _voice.removeListener(_onVoice);
    if (_speaks) unawaited(Future.microtask(_voice.stop));
    _saveTimer?.cancel();
    unawaited(_services.keepScreenOn(false));
    unawaited(_services.underCutout(false));
    BackgroundWork.instance.cover(false);
    AbovePhoneButtons.lieUnder(false);
    if (_look.light != null) unawaited(_services.setBrightness(null));
    // A screenshot of them is found at once by its picture.
    if (!_vault.isDisposed) {
      unawaited(
        PageLooks.of(_vault).lookAt({for (final c in _run) c.chapter.att}),
      );
    }
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    final cache = PaintingBinding.instance.imageCache;
    for (final c in _run) {
      for (var p = 0; p < c.pages.length; p++) {
        for (var i = -1; i < c.piecesOf(p); i++) {
          cache.evict(PageImage(c, p, i));
        }
      }
    }
    if (_cacheWas case final was?) cache.maximumSizeBytes = was;
    SealedSource.forget();
    // Listeners may not be told while the tree is being torn down.
    Future.microtask(_flush);
    _pages?.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _clock.paused = state != AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) return;
    _stopAuto();
    if (_speaks && state == AppLifecycleState.paused) {
      unawaited(_voice.pause());
    }
    _flush();
  }

  // --------------------------------------------------------------- chapters

  bool get _strip => stripOf(node) ?? _run.firstOrNull?.chapter.strip ?? false;
  bool get _rtl => !ltrOf(node, _look);

  List<Chapter> get _all => chaptersOf(node);

  Chapter? _beside(String id, int step) {
    final all = _all;
    final now = all.where((c) => c.id == id).firstOrNull;
    // One picture story is not read twice: a new cutting stands for its old
    // chapter while it is open, and is passed by otherwise.
    final l = [
      for (final c in all)
        if (c.id == id || c.of.isEmpty && c.id != now?.of) c,
    ];
    final i = l.indexWhere((c) => c.id == id);
    final to = i + step;
    return i < 0 || to < 0 || to >= l.length ? null : l[to];
  }

  /// Starts anew at [page] of a chapter (−1: its end).
  Future<void> _openAt(String id, int page, {double into = 0}) async {
    final c = _all.where((c) => c.id == id).firstOrNull;
    if (c == null) return;
    if (c.away) {
      await explainAway(context, node, c);
      return;
    }
    final turn = ++_opening;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final o = await OpenChapter.open(_vault, _services, c);
      if (!mounted || turn != _opening) return;
      if (o.pages.isEmpty) throw const NotAZipException();
      setState(() {
        _loading = false;
        _run
          ..clear()
          ..add(o);
        _more = false;
        _chapter = 0;
        _page = page < 0 ? o.pages.length - 1 : math.min(page, _last(o));
        _into = page < 0 ? 0 : into;
        _restart();
      });
      _remember();
      unawaited(_readWords());
      unawaited(_prepareNext());
    } catch (e) {
      if (!mounted || turn != _opening) return;
      setState(() {
        _loading = false;
        _error = 'Глава не открылась: $e';
        _failed = c;
      });
    }
  }

  // ----------------------------------------------------------- translation

  late final _job = ComicTranslator.of(_vault);
  late final _scenes = SceneMaker.of(_vault);

  /// A chapter open here was cut anew: read on from the same picture.
  void _recut() {
    if (!mounted || _run.isEmpty || _vault.isDisposed) return;
    final id = _run[_chapter].chapter.id;
    if (!_all.any((c) => c.id == id)) {
      // The new cutting took the place of the old chapter, or was not wanted.
      final to = _run[_chapter].chapter.of;
      _saveTimer?.cancel();
      _saveTimer = null;
      _dirty = false;
      if (!_all.any((c) => c.id == to)) return;
      final at = mangaPlace(node);
      final here = at?.chapter == to ? at : null;
      _stopAuto();
      unawaited(_openAt(to, here?.page ?? 0, into: here?.into ?? 0));
      return;
    }
    final other = _run.any((o) {
      final now = _all.where((c) => c.id == o.chapter.id).firstOrNull;
      return now != null &&
          (now.size != o.chapter.size || now.pages != o.chapter.pages);
    });
    if (!other) return;
    _stopAuto();
    _saveTimer?.cancel();
    final at = mangaPlace(node);
    final here = at?.chapter == id ? at : null;
    unawaited(_openAt(id, here?.page ?? _page, into: here?.into ?? 0));
  }

  final _words = <String, Map<String, WordsPaint>>{};
  int _wordsAsk = 0;

  /// Reads the translations of the chapters that are open.
  Future<void> _readWords() async {
    final ask = ++_wordsAsk;
    if (_vault.isDisposed) return;
    final lang = wordsShown(node);
    final now = {for (final c in _all) c.id: c};
    final got = <String, Map<String, WordsPaint>>{};
    if (lang != null) {
      for (final o in [..._run]) {
        final c = now[o.chapter.id];
        final w = c == null ? null : await readWords(_vault, c, lang);
        if (w == null) continue;
        got[o.chapter.id] = {
          for (final e in w.pages.entries)
            if (e.value.isNotEmpty) e.key: WordsPaint(e.value),
        };
      }
    }
    if (!mounted || ask != _wordsAsk) return;
    if (got.isEmpty && _words.isEmpty) return;
    setState(() {
      _words
        ..clear()
        ..addAll(got);
    });
  }

  WordsPaint? _wordsOn(OpenChapter o, int page) {
    final w = _words[o.chapter.id];
    return w == null ? null : w[wordsKey(o.pages[page])];
  }

  Chapter _nowOf(Chapter c) => _all.where((x) => x.id == c.id).firstOrNull ?? c;

  /// A translated one says so: «Глава 1 китайский автоперевод лёгкий».
  String _title(Chapter c) {
    final lang = wordsShown(node), now = _nowOf(c);
    return lang != null && now.words.containsKey(lang)
        ? wordsTitle(now, lang)
        : c.label;
  }

  Future<void> _editWords(OpenChapter o, int page) async {
    final to = wordsShown(node) ?? wordsOf(node).firstOrNull ?? 'ru';
    await editPageWords(
      context,
      node,
      o.chapter,
      page,
      wordsKey(o.pages[page]),
      () => o.zip.read(o.pages[page]),
      onPicture: (png) async {
        await _keepBytes(
          png,
          '${wordsTitle(_nowOf(o.chapter), to)}, стр. ${page + 1}',
          '.png',
          [node],
        );
        Toasts.instance.show('Картинка с переводом — в файлах заметки');
      },
    );
    await _readWords();
  }

  Future<void> _cutHere(OpenChapter o, int page) async {
    if (o.pages.length < 2) {
      return showSnack(context, 'Здесь одна страница');
    }
    await openCuts(context, node, o.chapter, begin: page);
    // Cut: the chapter read is not here any more.
    if (mounted && !_all.any((c) => c.id == o.chapter.id)) {
      Navigator.pop(context);
    }
  }

  Future<void> _wordsSheet() async {
    final o = _run.isEmpty ? null : _run[_chapter];
    await comicWordsSheet(
      context,
      node,
      now: o?.chapter,
      onPage: o == null ? null : () => _editWords(o, _page),
      onSay: o == null
          ? null
          : () => sayComic(context, node, _nowOf(o.chapter), _page),
    );
    await _readWords();
  }

  // ----------------------------------------------------------------- voice

  Future<void> _order(OpenChapter o, int page) async {
    final c = _nowOf(o.chapter);
    if (c.words.isEmpty && !await partReady(context, ExtraPart.pages)) return;
    if (!mounted) return;
    await orderPage(context, node, c, page);
    await _readWords();
  }

  final _voice = ComicVoice.instance;
  bool get _speaks => _voice.nodeId == node.id;
  ComicLine? _said;

  /// Turned by the voice, not by the finger.
  bool _led = false;

  /// The page goes to the phrase that sounds.
  void _onVoice() {
    if (!mounted) return;
    setState(() {});
    final l = _speaks ? _voice.now : null;
    if (l == null || identical(l, _said) || _loading) return;
    _said = l;
    unawaited(_lead(l));
  }

  Future<void> _lead(ComicLine l) async {
    final k = _run.indexWhere((o) => o.chapter.id == l.chapter);
    if (k < 0) return _openAt(l.chapter, l.page);
    final cells = _cells;
    if (cells == null) return;
    final i = cells.indexWhere(
      (c) => c.chapter == k && c.pages.contains(l.page),
    );
    if (i < 0) return;
    _led = true;
    try {
      const time = Duration(milliseconds: 350);
      if (_strip) {
        final s = _scroll;
        if (s == null || !s.hasClients || _size == null) return;
        final room = s.position.viewportDimension;
        final to =
            _tops[i] +
            (l.bubble?.box.t ?? 0) * _stripWidth(_size!) -
            (l.bubble == null ? 0 : room * 0.3);
        await s.animateTo(
          to.clamp(0, s.position.maxScrollExtent),
          duration: time,
          curve: Curves.easeInOut,
        );
      } else {
        final p = _pages;
        if (p == null || !p.hasClients || p.page?.round() == i) return;
        await p.animateToPage(i, duration: time, curve: Curves.easeInOut);
      }
    } finally {
      _led = false;
    }
  }

  Box? _markOn(OpenChapter o, int page) {
    final l = _speaks ? _voice.now : null;
    return l != null && l.chapter == o.chapter.id && l.page == page
        ? l.bubble?.box
        : null;
  }

  int _opening = 0;
  int _last(OpenChapter c) => c.pages.length - 1;

  void _restart() {
    _rev++;
    _zoom = 1;
    _zoomed = false;
    final (p, s) = (_pages, _scroll);
    _pages = null;
    _scroll = null;
    _forCells = null;
    if (p != null || s != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        p?.dispose();
        s?.dispose();
      });
    }
  }

  bool _more = false;

  /// The chapter after the last one opened joins it.
  Future<void> _prepareNext() async {
    if (_more || _run.isEmpty) return;
    final next = _beside(_run.last.chapter.id, 1);
    if (next == null || next.away) return;
    _more = true;
    final turn = _opening;
    try {
      final o = await OpenChapter.open(_vault, _services, next);
      if (!mounted || turn != _opening || o.pages.isEmpty) return;
      setState(() {
        _run.add(o);
        _forCells = null;
      });
    } catch (_) {
      // Spoiled: the line at the end says so when it is come to.
    } finally {
      if (turn == _opening) _more = false;
    }
  }

  void _moved(int chapter, int page, double into) {
    final show = chapter != _chapter || page != _page;
    final to = chapter != _chapter;
    // Flung past the end line of a chapter: it was gone through all the same.
    for (var k = _chapter; k < chapter; k++) {
      _finished(k);
    }
    _chapter = chapter;
    _page = page;
    _into = into;
    _remember();
    if (show && _strip && _look.frames) {
      // Ready by the next touch.
      final o = _run[chapter];
      for (final p in [page, page + 1]) {
        if (p < o.pages.length) unawaited(_rowsAt(o, p));
      }
    }
    if (chapter == _run.length - 1) unawaited(_prepareNext());
    if (show) {
      _soon();
      if (to && !_bars) {
        Toasts.instance.show(_run[chapter].chapter.label);
      }
    }
  }

  bool _asked = false;
  void _soon() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // ------------------------------------------------------------------ place

  Timer? _saveTimer;
  bool _dirty = false;
  final _done = <String>{};

  void _remember() {
    _clock.touch();
    _dirty = true;
    _saveTimer ??= Timer(const Duration(seconds: 3), _flush);
  }

  /// The last page of an opened chapter was seen.
  void _finished(int chapter) {
    final c = _run[chapter].chapter;
    if (c.read || !_done.add(c.id)) return;
    c.read = true;
    _remember();
  }

  void _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty || _run.isEmpty) return;
    if (_vault.isDisposed || _vault.get(node.id) == null) return;
    _dirty = false;
    final c = _run[_chapter];
    if (_done.isNotEmpty) {
      markChapters(node, {..._done}, true);
      _done.clear();
    }
    setMangaPlace(node, (chapter: c.chapter.id, page: _page, into: _into));
    addRecent(_vault, node, chapter: c.chapter.id);
    // Not an edit: no new date.
    unawaited(_vault.save(node, touch: false));
  }

  // ------------------------------------------------------------------ cells

  List<_Cell>? _cells;
  List<double> _tops = const [];
  Object? _forCells;

  static const _line = 116.0;

  List<_Cell> _cellsFor(Size size, double dpr) {
    final strip = _strip;
    final two = !strip && _look.spread && size.width > size.height;
    final width = _stripWidth(size);
    final split = !two && _look.shown.split;
    final key = (strip, two, strip ? width : 0, _run.length, _rev, split, _rtl);
    if (_cells != null && key == _forCells) return _cells!;
    _forCells = key;
    final out = <_Cell>[];
    for (final (i, c) in _run.indexed) {
      if (strip) {
        for (var p = 0; p < c.pages.length; p++) {
          final (w, h) = c.sizes[p];
          final n = c.piecesOf(p);
          for (var k = 0; k < n; k++) {
            final rows = n == 1 ? h : math.min(pieceRows, h - k * pieceRows);
            // Whole dots of the screen, or a hair of light shows between.
            final tall = (rows * width / w * dpr).round() / dpr;
            out.add(_Cell(i, [p], piece: k, height: math.max(tall, 1 / dpr)));
          }
        }
        out.add(_Cell(i, const [], height: _line));
      } else {
        bool wide(int p) => c.sizes[p].$1 > c.sizes[p].$2;
        for (var p = 0; p < c.pages.length; p++) {
          if (split && wide(p)) {
            final first = _rtl ? 1 : -1;
            out
              ..add(_Cell(i, [p], half: first))
              ..add(_Cell(i, [p], half: -first));
            continue;
          }
          final pair =
              two &&
              p > 0 &&
              !wide(p) &&
              p + 1 < c.pages.length &&
              !wide(p + 1);
          out.add(_Cell(i, [p, if (pair) p + 1]));
          if (pair) p++;
        }
        // Between chapters nothing stands; the last one says what is next.
        if (i == _run.length - 1) out.add(_Cell(i, const []));
      }
    }
    _tops = [];
    var at = 0.0;
    for (final c in out) {
      _tops.add(at);
      at += c.height;
    }
    return _cells = out;
  }

  /// The cell of the present place.
  int _cellHere() {
    final l = _cells!;
    final i = l.indexWhere(
      (c) => c.chapter == _chapter && c.pages.contains(_page),
    );
    return i < 0 ? 0 : i;
  }

  // ------------------------------------------------------------------ pages

  bool _zoomed = false;
  final _whole = ValueNotifier(0);

  void _turned(int i) {
    final c = _cells![i];
    _zoomed = false;
    if (c.pages.isEmpty) {
      _finished(c.chapter);
      _moved(c.chapter, _last(_run[c.chapter]), 0);
      return;
    }
    _moved(c.chapter, c.pages.first, 0);
    if (c.pages.contains(_last(_run[c.chapter]))) _finished(c.chapter);
    // Turned by hand while it is read aloud: it goes on from here.
    final l = _speaks && !_led ? _voice.now : null;
    final id = _run[c.chapter].chapter.id;
    if (l != null && !(l.chapter == id && c.pages.contains(l.page))) {
      _voice.goPage(id, c.pages.first);
    }
  }

  /// One step on ([on]) or back.
  void _turn(bool on) {
    if (_strip) {
      final s = _scroll;
      if (s == null || !s.hasClients) return;
      if (!on && s.offset <= 0) return _toPrevious();
      if (_look.frames) return unawaited(_turnFrame(on));
      _stepBy(on, null);
      return;
    }
    final p = _pages;
    if (p == null || !p.hasClients) return;
    final now = p.page!.round();
    if (!on && now == 0) return _toPrevious();
    if (on && now >= _cells!.length - 1) return _toNext();
    unawaited(
      p
          .animateToPage(
            now + (on ? 1 : -1),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          )
          .whenComplete(() {
            // The page left close up is whole when one comes back to it.
            if (mounted && !_zoomed) _whole.value++;
          }),
    );
  }

  void _stepBy(bool on, double? to) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final by = s.position.viewportDimension * 0.85;
    s.animateTo(
      (to ?? s.offset + (on ? by : -by)).clamp(0, s.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  /// Rows of pages looked over, by the file and the number of the page.
  final _rows = <String, Future<StripRows?>>{};
  Future<StripRows?> _rowsAt(OpenChapter o, int page) {
    final k = '${o.chapter.att}_$page';
    final had = _rows.remove(k);
    final f = _rows[k] =
        had ??
        o.zip
            .read(o.pages[page])
            .then((b) => lookAtStrip(_services, b))
            .then<StripRows?>((x) => x?.rows, onError: (_) => null);
    while (_rows.length > 12) {
      _rows.remove(_rows.keys.first);
    }
    return f;
  }

  bool _stepping = false;

  /// To the next picture of the strip, or the one before.
  Future<void> _turnFrame(bool on) async {
    if (_stepping) return;
    _stepping = true;
    double? to;
    try {
      final s = _scroll!, cells = _cells!;
      final view = s.position.viewportDimension;
      final a = cells[_cellAt(s.offset)];
      final b = cells[_cellAt(s.offset + view - 1)];
      final o = _run[a.chapter];
      // From the page before to the one after those on the screen.
      final from = math.max(0, (a.pages.firstOrNull ?? 0) - 1);
      final last = b.chapter == a.chapter && b.pages.isNotEmpty
          ? math.min(o.pages.length - 1, b.pages.first + 1)
          : o.pages.length - 1;
      if (a.pages.isNotEmpty && last - from < 8) {
        final rows = await Future.wait([
          for (var p = from; p <= last; p++) _rowsAt(o, p),
        ]);
        if (!mounted || !identical(cells, _cells) || !s.hasClients) return;
        if (!rows.contains(null)) {
          final top = <double>[], tall = <double>[];
          for (var p = from; p <= last; p++) {
            var y = 0.0, h = 0.0;
            for (final (i, c) in cells.indexed) {
              if (c.chapter != a.chapter || c.pages.firstOrNull != p) continue;
              if (c.piece == 0) y = _tops[i];
              h += c.height;
            }
            top.add(y);
            tall.add(h);
          }
          final l = [for (final r in rows) r!];
          double at(int page, int row) =>
              top[page] + tall[page] * row / l[page].height;
          to = sceneStep(
            [
              for (final p in planScenes(l, mode: SceneMode.scenes).pages)
                if (drawnOf(p, l) case (final a, final b))
                  (at(a.$1, a.$2), at(b.$1, b.$2)),
            ],
            s.offset,
            view,
            on,
          );
        }
      }
    } catch (_) {
      // A step of a screen then.
    } finally {
      _stepping = false;
    }
    if (mounted) _stepBy(on, to);
  }

  void _toPrevious() {
    final was = _run.isEmpty ? null : _beside(_run.first.chapter.id, -1);
    if (was != null && !_loading) unawaited(_openAt(was.id, -1));
  }

  void _toNext() {
    final next = _run.isEmpty ? null : _beside(_run.last.chapter.id, 1);
    if (next != null && !_loading) unawaited(_openAt(next.id, 0));
  }

  void _skip(int step) {
    if (_run.isEmpty) return;
    final to = _beside(_run[_chapter].chapter.id, step);
    if (to != null) unawaited(_openAt(to.id, 0));
  }

  void _goPage(int page) {
    setState(() {
      _page = page;
      _into = 0;
      _restart();
    });
    _remember();
  }

  void _setBars(bool on) {
    setState(() => _bars = on);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  // A tap at an edge turns at once: told apart from a double tap (zoom) by
  // its place, not by waiting.
  Offset? _down;
  DateTime _downAt = DateTime(0);
  int _fingers = 0;

  static const _edge = 0.28;

  void _pointerDown(PointerDownEvent e) {
    _fingers++;
    _down = _fingers == 1 ? e.localPosition : null;
    _downAt = DateTime.now();
  }

  void _pointerUp(PointerUpEvent e, Size size) {
    _fingers = math.max(0, _fingers - 1);
    final from = _down;
    _down = null;
    if (from == null || (e.localPosition - from).distance > 12) return;
    if (DateTime.now().difference(_downAt).inMilliseconds > 350) return;
    if (_zoomed || _loading || _strip) return;
    final x = e.localPosition.dx / size.width;
    if (x > _edge && x < 1 - _edge) return;
    _turn(_rtl ? x <= _edge : x >= 1 - _edge);
  }

  Widget _paged(Size size, double dpr) {
    final cells = _cellsFor(size, dpr);
    final ctrl = _pages ??= PageController(initialPage: _cellHere());
    return NotificationListener<OverscrollNotification>(
      onNotification: (n) {
        // Pulled back past the first page.
        if (n.overscroll < -12 && n.dragDetails != null) _toPrevious();
        return false;
      },
      child: PinchArea(
        child: PageView.builder(
          key: ValueKey('pages$_rev'),
          controller: ctrl,
          reverse: _rtl,
          allowImplicitScrolling: true,
          physics: _zoomed
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
          itemCount: cells.length,
          onPageChanged: _turned,
          itemBuilder: (context, i) {
            final c = cells[i];
            if (c.pages.isEmpty) return _end(c.chapter);
            final o = _run[c.chapter];
            final list = _rtl ? c.pages.reversed.toList() : c.pages;
            return ZoomablePhoto(
              key: Key(
                'mangaPage_${o.chapter.id}_${c.pages.first}'
                '${c.half == 0 ? '' : '_${c.half}'}',
              ),
              attachmentId: '${o.chapter.id}_${c.pages.first}',
              onClose: () {},
              onZoom: (z) {
                if (z == _zoomed || i != ctrl.page?.round()) return;
                setState(() => _zoomed = z);
                if (z) keepPage(ctrl, i);
              },
              // At the edges the pages were turned already.
              onDoubleTapAt: (x) => x <= _edge || x >= 1 - _edge,
              onTap: () => _middleTap(size),
              // Close up too: at the side, and pulled on past it.
              onPast: (side) {
                final on = (side > 0) != _rtl;
                setState(() => _zoomed = false);
                _turn(on);
              },
              whole: _whole,
              onHoldStart: () => unawaited(_pageMenu(c)),
              child: Row(
                children: [
                  for (final (k, p) in list.indexed)
                    Expanded(
                      child: PagePicture(
                        PageImage.whole(o, p),
                        words: _wordsOn(o, p),
                        mark: _markOn(o, p),
                        crop: _look.shown.crop,
                        clean: _look.shown.clean,
                        half: c.half,
                        onReplace: () => unawaited(_fix(o, replace: p)),
                        // Two of them meet in the middle.
                        alignment: list.length == 1
                            ? Alignment.center
                            : k == 0
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Offset _lastTap = Offset.zero;
  void _middleTap(Size size) {
    final x = _lastTap.dx / size.width;
    if (x <= _edge || x >= 1 - _edge) {
      // Close up the edges turn too, once it is sure to be no double tap:
      // that makes the page whole.
      if (_zoomed && !_loading) {
        setState(() => _zoomed = false);
        _turn(_rtl ? x <= _edge : x >= 1 - _edge);
      }
      return;
    }
    _setBars(!_bars);
  }

  // ------------------------------------------------------------------ strip

  /// The strip is drawn wider than the screen when looked at closely.
  double _zoom = 1;
  double _live = 1;
  Offset _focus = Offset.zero;
  final _sideways = ScrollController();
  final _touch = <int, Offset>{};
  double _spread0 = 0;

  double _stripWidth(Size size) {
    final base = size.width > size.height
        ? math.min(size.width, 760.0)
        : size.width;
    return base * (1 - _look.shown.pad / 50) * _zoom;
  }

  static const _least = 0.4;

  void _zoomTo(double z, Offset spot, Size size) {
    // Smaller than the screen too: long strips are looked over so.
    z = z.clamp(_least, 3.0);
    if (z > 0.93 && z < 1.08) z = 1;
    if (z == _zoom) {
      setState(() => _live = 1);
      return;
    }
    final k = z / _zoom;
    final s = _scroll!;
    final from = _lineTops(s.offset + spot.dy);
    final side = _sideways.hasClients ? _sideways.offset : 0.0;
    setState(() {
      _zoom = z;
      _live = 1;
      _zoomed = z > 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !s.hasClients) return;
      s.jumpTo((_topOf(from) - spot.dy).clamp(0, s.position.maxScrollExtent));
      if (_sideways.hasClients) {
        _sideways.jumpTo(
          ((side + spot.dx) * k - spot.dx).clamp(
            0,
            _sideways.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  /// The cell at [y] and the share of it above.
  (int, double) _lineTops(double y) {
    final i = _cellAt(y);
    return (i, (y - _tops[i]) / _cells![i].height);
  }

  double _topOf((int, double) at) =>
      _tops[at.$1] + _cells![at.$1].height * at.$2;

  int _cellAt(double y) {
    var a = 0, b = _tops.length - 1;
    while (a < b) {
      final m = (a + b + 1) ~/ 2;
      _tops[m] <= y ? a = m : b = m - 1;
    }
    return a;
  }

  // The strip goes by itself; a finger on it holds it for that time.
  Ticker? _going;
  Duration _tickAt = Duration.zero;
  bool get _auto => _going?.isActive ?? false;

  void _startAuto() {
    _setBars(false);
    _tickAt = Duration.zero;
    (_going ??= createTicker(_tick)).start();
  }

  void _stopAuto() {
    if (!_auto) return;
    _going!.stop();
    _setBars(true);
  }

  void _tick(Duration at) {
    final passed = (at - _tickAt).inMicroseconds / 1e6;
    _tickAt = at;
    final s = _scroll;
    if (_loading || s == null || !s.hasClients) return;
    if (_touch.isNotEmpty || s.position.isScrollingNotifier.value) return;
    final max = s.position.maxScrollExtent;
    if (s.offset >= max) {
      // The next chapter may still be opening.
      if (!_more) _stopAuto();
      return;
    }
    // A long hitch must not throw the page away.
    s.jumpTo(math.min(max, s.offset + _look.perSecond * math.min(passed, 0.1)));
  }

  double _placeTop() {
    final i = _cellHere();
    final c = _cells![i];
    var h = 0.0;
    for (var k = i; k < _cells!.length; k++) {
      final o = _cells![k];
      if (o.chapter != c.chapter || !o.pages.contains(_page)) break;
      h += o.height;
    }
    return _tops[i] + h * _into;
  }

  void _scrolled() {
    final s = _scroll;
    if (s == null || !s.hasClients || _cells == null) return;
    final y = s.offset;
    final i = _cellAt(y + 1);
    final c = _cells![i];
    final bottom = y + s.position.viewportDimension;
    // The end line of a chapter came up: all of it was seen.
    for (var k = i; k < _cells!.length && _tops[k] < bottom; k++) {
      if (_cells![k].pages.isEmpty) _finished(_cells![k].chapter);
    }
    if (c.pages.isEmpty) {
      _moved(c.chapter, _last(_run[c.chapter]), 1);
      return;
    }
    var first = i;
    while (first > 0 &&
        _cells![first - 1].chapter == c.chapter &&
        _cells![first - 1].pages.contains(c.pages.first)) {
      first--;
    }
    var h = 0.0;
    for (
      var k = first;
      k < _cells!.length &&
          _cells![k].chapter == c.chapter &&
          _cells![k].pages.contains(c.pages.first);
      k++
    ) {
      h += _cells![k].height;
    }
    _moved(c.chapter, c.pages.first, ((y - _tops[first]) / h).clamp(0.0, 1.0));
  }

  Widget _long(Size size, double dpr) {
    final cells = _cellsFor(size, dpr);
    final width = _stripWidth(size);
    final ctrl = _scroll ??= ScrollController(initialScrollOffset: _placeTop())
      ..addListener(_scrolled);
    final list = CustomScrollView(
      key: ValueKey('strip$_rev'),
      controller: ctrl,
      physics: _touch.length > 1
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      scrollCacheExtent: const ScrollCacheExtent.viewport(1.5),
      slivers: [
        SliverVariedExtentList.builder(
          itemCount: cells.length,
          itemExtentBuilder: (i, _) =>
              i < cells.length ? cells[i].height : null,
          itemBuilder: (context, i) {
            final c = cells[i];
            if (c.pages.isEmpty) return _end(c.chapter);
            final o = _run[c.chapter];
            return PagePicture(
              PageImage(o, c.pages.first, c.piece),
              key: Key('strip_${o.chapter.id}_${c.pages.first}_${c.piece}'),
              fill: true,
              clean: _look.shown.clean,
              words: _wordsOn(o, c.pages.first),
              mark: _markOn(o, c.pages.first),
              onReplace: c.piece > 0
                  ? null
                  : () => unawaited(_fix(o, replace: c.pages.first)),
            );
          },
        ),
      ],
    );
    return Listener(
      onPointerDown: (e) {
        _touch[e.pointer] = e.localPosition;
        if (_touch.length == 2) {
          final l = _touch.values.toList();
          _spread0 = (l[0] - l[1]).distance;
          setState(() => _focus = (l[0] + l[1]) / 2);
        }
      },
      onPointerMove: (e) {
        if (!_touch.containsKey(e.pointer)) return;
        _touch[e.pointer] = e.localPosition;
        if (_touch.length == 2 && _spread0 > 10) {
          final l = _touch.values.toList();
          setState(
            () => _live = ((l[0] - l[1]).distance / _spread0).clamp(
              _least / _zoom * 0.9,
              3 / _zoom,
            ),
          );
        }
      },
      onPointerUp: (e) => _lift(e.pointer, size),
      onPointerCancel: (e) => _lift(e.pointer, size),
      child: GestureDetector(
        onDoubleTapDown: (d) => _focus = d.localPosition,
        onDoubleTap: () => _zoomTo(_zoom != 1 ? 1 : 2, _focus, size),
        onTapUp: (d) {
          // Up and down by a tap near the edges, bars in the middle.
          if (_auto) return _stopAuto();
          final y = d.localPosition.dy / size.height;
          if (!_bars && y < 0.2) return _turn(false);
          if (!_bars && y > 0.8) return _turn(true);
          _setBars(!_bars);
        },
        onLongPress: () {
          if (_touch.length > 1) return;
          // Held in its way by itself: only that, no menu.
          if (_auto) return;
          final (i, _) = _lineTops(ctrl.offset + size.height / 2);
          if (cells[i].pages.isNotEmpty) unawaited(_pageMenu(cells[i]));
        },
        child: Transform.scale(
          scale: _live,
          origin: _focus - size.center(Offset.zero),
          child: Center(
            child: width <= size.width
                ? SizedBox(width: width, child: list)
                : SingleChildScrollView(
                    controller: _sideways,
                    scrollDirection: Axis.horizontal,
                    physics: const ClampingScrollPhysics(),
                    child: SizedBox(width: width, child: list),
                  ),
          ),
        ),
      ),
    );
  }

  void _lift(int pointer, Size size) {
    final two = _touch.length == 2;
    _touch.remove(pointer);
    if (two && _live != 1) {
      _zoomTo(_zoom * _live, _focus, size);
    } else if (two) {
      setState(() {});
    }
  }

  // ------------------------------------------------------------- the end line

  Widget _end(int chapter) {
    final c = _run[chapter].chapter;
    final next = _beside(c.id, 1);
    final ready = chapter + 1 < _run.length;
    final text = Text(
      next == null
          ? '${c.label} — последняя из тех, что есть'
          : next.away
          ? '${next.label} в архиве'
          : ready || _strip
          ? 'Дальше: ${next.label}'
          : 'Конец: ${c.label}',
      textAlign: TextAlign.center,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white70),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _strip ? null : () => _setBars(!_bars),
      child: Container(
        key: Key('mangaEnd_${c.id}'),
        color: const Color(0xFF14181B),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            text,
            if (next != null && next.away)
              TextButton(
                onPressed: () => explainAway(context, node, next),
                child: const Text('КАК ВЕРНУТЬ'),
              )
            else if (next != null && !ready)
              TextButton(
                key: const Key('mangaNext'),
                onPressed: _toNext,
                child: Text('ОТКРЫТЬ: ${next.label}'),
              )
            else if (next == null)
              TextButton(
                onPressed: () => Navigator.maybePop(context),
                child: const Text('К ТАЙТЛУ'),
              ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- one page

  /// The pages of [o] put right; read on from the same place.
  Future<void> _fix(OpenChapter o, {int? replace, int? add}) async {
    _stopAuto();
    _flush();
    await _fixPages(o.chapter, replace: replace, add: add);
  }

  Future<void> _fixPages(Chapter c, {int? replace, int? add}) async {
    final done = await openPages(context, node, c, replace: replace, add: add);
    if (!done || !mounted) return;
    final at = mangaPlace(node);
    final here = at?.chapter == c.id ? at : null;
    await _openAt(c.id, here?.page ?? 0, into: here?.into ?? 0);
  }

  /// The page opened in the photo editor and put back into the chapter.
  Future<void> _editPage(OpenChapter o, int page) async {
    _stopAuto();
    _flush();
    final n = node, c = o.chapter, vault = _vault;
    final (w, h) = o.sizes[page];
    if (math.max(w, h) > PhotoRenderer.maxSide) {
      final go = await confirm(
        context,
        'Страница очень длинная',
        message:
            'После правки она станет меньше: до ${PhotoRenderer.maxSide} '
            'точек в высоту, мелкий текст может стать хуже. '
            'Прежнюю можно будет вернуть.',
        ok: 'ИЗМЕНИТЬ',
      );
      if (!go || !mounted) return;
    }
    final done = await editPage(
      context,
      n,
      PageSource.of(o.zip, o.pages[page]),
      (f) => replacePage(vault, _services, n, c, page, f),
    );
    if (!done || !mounted) return;
    Toasts.instance.show(
      'Страница изменена. Прежняя пока хранится',
      action: ToastAction('ВЕРНУТЬ', () async {
        if (vault.isDisposed) return;
        await oldPagesBack(vault, n, c.id);
        if (mounted) await _openAt(c.id, page);
      }),
    );
    await _openAt(c.id, page);
  }

  /// The whole picture in the middle of the screen, looked at and kept as
  /// one, whatever pages it lies on. What to do with it, and its bytes.
  /// The page in the middle of the screen of a strip and how far down it.
  (int?, double) _middle() {
    final s = _scroll;
    if (!_strip || s == null || !s.hasClients) return (null, 0.5);
    final (i, share) = _lineTops(s.offset + s.position.viewportDimension / 2);
    final cell = _cells![i];
    if (cell.pages.isEmpty) return (null, 0.5);
    final page = cell.pages.first;
    final all = _run[cell.chapter].piecesOf(page);
    return (page, (cell.piece + share) / math.max(1, all));
  }

  Future<(String, Uint8List)?> _sceneOf(OpenChapter o) async {
    final s = _scroll!;
    final (i, share) = _lineTops(s.offset + s.position.viewportDimension / 2);
    final cell = _cells![i];
    if (cell.pages.isEmpty) return null;
    final page = cell.pages.first;
    final all = o.piecesOf(page);
    final got = wholeScene(
      _services,
      o.pages.length,
      page,
      (cell.piece + share) / math.max(1, all),
      (p) => o.zip.read(o.pages[p]),
    ).catchError((Object _) => null);
    return showDialog<(String, Uint8List)>(
      context: context,
      builder: (c) => Dialog.fullscreen(
        key: const Key('mangaScene'),
        backgroundColor: Colors.black,
        child: SafeArea(
          child: FutureBuilder(
            future: got,
            builder: (c, x) {
              if (x.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final b = x.data;
              return Column(
                children: [
                  Row(
                    children: [
                      const CloseButton(color: Colors.white),
                      if (b != null) ...[
                        const Spacer(),
                        for (final (k, icon, tip) in const [
                          ('fav', Icons.favorite_border, 'В избранное'),
                          ('char', Icons.person_add_alt, 'К персонажу'),
                          ('album', Icons.photo_album_outlined, 'В альбом'),
                          ('cover', Icons.image_outlined, 'Обложка тайтла'),
                          ('save', Icons.download, 'Скачать на телефон'),
                          ('share', Icons.share, 'Поделиться'),
                        ])
                          IconButton(
                            key: Key('mangaScene_$k'),
                            tooltip: tip,
                            color: Colors.white,
                            icon: Icon(icon),
                            onPressed: () => Navigator.pop(c, (k, b)),
                          ),
                      ],
                    ],
                  ),
                  Expanded(
                    child: b == null
                        ? const Center(
                            child: Text(
                              'Кадр не собрался',
                              style: TextStyle(color: Colors.white),
                            ),
                          )
                        : InteractiveViewer(
                            maxScale: 6,
                            child: Center(child: pictureOf(b)),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _pageMenu(_Cell cell) async {
    final o = _run[cell.chapter];
    var page = cell.pages.first;
    final strip = _strip;
    final what = strip
        ? 'То, что на экране'
        : 'Страница ${page + 1}${cell.pages.length > 1 ? ' (из двух — первая)' : ''}';
    unawaited(HapticFeedback.selectionClick());
    var v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(o.chapter.label), subtitle: Text(what)),
              if (o.chapter.of.isNotEmpty)
                ListTile(
                  key: const Key('mangaPage_seam'),
                  leading: const Icon(Icons.report_outlined),
                  title: const Text('Тут косяк'),
                  subtitle: const Text('Показать это место и поправить разрез'),
                  onTap: () => Navigator.pop(c, 'seam'),
                ),
              if (strip)
                ListTile(
                  key: const Key('mangaPage_scene'),
                  leading: const Icon(Icons.fit_screen_outlined),
                  title: const Text('Кадр целиком'),
                  subtitle: const Text(
                    'Весь, даже если длиннее экрана или разрезан',
                  ),
                  onTap: () => Navigator.pop(c, 'scene'),
                ),
              for (final (k, icon, label) in [
                ('fav', Icons.favorite_border, 'В избранное'),
                ('who', Icons.face_outlined, 'Кто на странице'),
                ('char', Icons.person_add_alt, 'Добавить к персонажу…'),
                ('album', Icons.photo_album_outlined, 'В альбом'),
                ('cover', Icons.image_outlined, 'Сделать обложкой тайтла'),
                ('save', Icons.download, 'Скачать на телефон'),
                ('share', Icons.share, 'Поделиться'),
                ('words', Icons.translate, 'Перевод и слова на странице'),
                (
                  'say',
                  Icons.record_voice_over_outlined,
                  'Читать вслух отсюда',
                ),
                ('order', Icons.format_list_numbered, 'Порядок фраз'),
                ('like', Icons.image_search, 'Найти похожее у себя'),
                ('info', Icons.info_outline, 'Сведения'),
                ('edit', Icons.edit_outlined, 'Изменить в редакторе'),
                ('swap', Icons.find_replace, 'Заменить страницу'),
                ('begin', Icons.content_cut, 'Глава начинается здесь'),
                (
                  'add',
                  Icons.add_photo_alternate_outlined,
                  'Добавить фото, GIF после этой',
                ),
                ('pages', Icons.auto_stories_outlined, 'Все страницы главы'),
                if (!_strip && _look.shown.crop)
                  ('whole', Icons.crop_free, 'Не обрезать поля страниц'),
              ])
                ListTile(
                  key: Key('mangaPage_$k'),
                  leading: Icon(icon),
                  title: switch (k) {
                    'words' => Locked(const {
                      Needs.pages,
                      Needs.translate,
                    }, child: Text(label)),
                    'say' => Locked(const {Needs.voice}, child: Text(label)),
                    _ => Text(label),
                  },
                  onTap: () => Navigator.pop(c, k),
                ),
              if (strip)
                ListTile(
                  key: const Key('mangaPage_best'),
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('Лучшие кадры главы'),
                  onTap: () => Navigator.pop(c, 'best'),
                ),
              if (stripChapters(node, [_nowOf(o.chapter)]).isNotEmpty)
                ListTile(
                  key: const Key('mangaPage_scenes'),
                  leading: const Icon(Icons.vertical_split_outlined),
                  title: const Text('Умная обрезка'),
                  onTap: () => Navigator.pop(c, 'scenes'),
                ),
            ],
          ),
        ),
      ),
    );
    if (v == null || !mounted) return;
    Uint8List? scene;
    if (v == 'scene') {
      final x = await _sceneOf(o);
      if (x == null || !mounted) return;
      (v, scene) = x;
    }
    switch (v) {
      case 'seam':
        final (at, into) = _middle();
        return _seams(o, page: at ?? page, into: into);
      case 'best':
        _stopAuto();
        return openBestFrames(context, node, _nowOf(o.chapter));
      case 'scenes':
        _stopAuto();
        _flush();
        return openScenes(context, node, [_nowOf(o.chapter)]);
      case 'info':
        final e = o.pages[page];
        return showPageInfo(
          context,
          title: 'Страница ${page + 1} из ${o.pages.length}',
          name: e.name.split('/').last,
          facts: lookAtPage(PageSource.of(o.zip, e)),
          more: chapterInfo(node, o.chapter),
        );
      case 'words':
        return _editWords(o, page);
      case 'who':
        await markPagesFor(context, node, o.chapter.id, [
          (page, pageKey(o.pages[page])),
        ]);
        return;
      case 'say':
        return sayComic(context, node, _nowOf(o.chapter), page);
      case 'order':
        return _order(o, page);
      case 'like':
        return _findLike(o, page);
      case 'edit':
        return _editPage(o, page);
      case 'begin':
        return _cutHere(o, page);
      case 'swap':
        return _fix(o, replace: page);
      case 'add':
        return _fix(o, add: page);
      case 'whole':
        return _setLook(_look.copyWith(crop: false));
      case 'pages':
        return _fix(o);
    }
    if (!mounted) return;
    final Attachment a;
    Node owner = node;
    try {
      if (v == 'char') {
        final to = await pickNotes(
          context,
          _vault,
          exclude: node.id,
          kind: PickKind.characters,
          near: node,
        );
        if (to == null || to.isEmpty || !mounted) return;
        a = await _keep(o, page, strip, to, scene: scene);
        Toasts.instance.show(
          'Добавлено: ${to.map((n) => n.displayTitle).join(', ')}',
        );
        return;
      }
      a = await _keep(o, page, strip, [node], scene: scene);
      owner = node;
    } catch (_) {
      Toasts.instance.show('Страница не сохранилась');
      return;
    }
    if (!mounted) return;
    switch (v) {
      case 'fav':
        if (!_vault.media.favorites.contains(a.id)) {
          await _vault.toggleFavorite(a.id);
        }
        Toasts.instance.show('В избранном');
      case 'album':
        await pickAlbumFor(context, [(owner, a)]);
      case 'cover':
        node.gallery = [a.id, ...node.gallery.where((x) => x != a.id)];
        await _vault.save(node);
        Toasts.instance.show('Обложка поставлена');
      case 'save':
        await downloadAttachments(context, [a]);
      case 'share':
        await shareAttachment(context, a);
    }
  }

  Future<void> _findLike(OpenChapter o, int page) async {
    final Uint8List b;
    try {
      b = _strip ? await _screenPng() : await o.zip.read(o.pages[page]);
    } catch (_) {
      Toasts.instance.show('Страница не открылась');
      return;
    }
    if (!mounted) return;
    await openPhotoSearch(context, b, notPage: (o.chapter.att, page));
  }

  /// What the screen shows of a strip.
  Future<Uint8List> _screenPng() async {
    final b =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await b.toImage(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final d = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return d!.buffer.asUint8List();
  }

  /// The page (of a strip — what the screen shows) as a picture of [to].
  Future<Attachment> _keep(
    OpenChapter o,
    int page,
    bool shot,
    List<Node> to, {
    Uint8List? scene,
  }) async {
    final Uint8List bytes;
    var ext = '.png';
    var name = '${o.chapter.label}, стр. ${page + 1}';
    if (scene != null) {
      bytes = scene;
      ext = '.jpg';
      name = '$name · кадр ${(_into * 100).round()}%';
    } else if (shot) {
      bytes = await _screenPng();
      name = '$name · ${(_into * 100).round()}%';
    } else {
      bytes = await o.zip.read(o.pages[page]);
      final n = o.pages[page].name;
      ext = n.substring(n.lastIndexOf('.')).toLowerCase();
    }
    return _keepBytes(bytes, name, ext, to);
  }

  Future<Attachment> _keepBytes(
    Uint8List bytes,
    String name,
    String ext,
    List<Node> to,
  ) async {
    // Asked for twice, it is the same picture.
    final had = node.attachments
        .where((a) => a.name == '$name$ext' && a.size == bytes.length)
        .firstOrNull;
    Attachment a;
    if (had != null) {
      a = had;
    } else {
      final dir = await _services.tempDir();
      final f = File('${dir.path}/page_${newId()}$ext');
      try {
        await f.writeAsBytes(bytes);
        final got = await _vault.importFile(f);
        a = Attachment(
          id: got.id,
          kind: AttachmentKind.image,
          name: '$name$ext',
          size: got.size,
          createdAt: _vault.clock(),
        );
      } finally {
        if (await f.exists()) await f.delete();
      }
    }
    for (final n in to) {
      await _vault.attachAll(n, [a], gallery: n != node);
    }
    return a;
  }

  // ------------------------------------------------------------------- build

  void _setLook(MangaLook l) {
    if (l.light != _look.light) unawaited(_services.setBrightness(l.light));
    final (a, b) = (_look.shown, l.shown);
    setState(() {
      _look = l;
      // Other places on the way: it is built anew at the same page.
      if (a.split != b.split || a.pad != b.pad) _restart();
    });
    _keys.set(l.keys);
    unawaited(
      _app.updateSettings(
        _vault.settings.copyWith(
          manga: {
            for (final k in const ['pw', 'plain']) k: ?_vault.settings.manga[k],
            ...l.toJson(),
          },
        ),
      ),
    );
  }

  Future<void> _settings() => showMangaLook(
    context,
    node: node,
    strip: _strip,
    look: _look,
    onLook: _setLook,
    onTitle: () {
      setState(_restart);
      unawaited(_vault.save(node, touch: false));
    },
  );

  Future<void> _list() async {
    _flush();
    final to = await Navigator.push<Chapter>(
      context,
      MaterialPageRoute(
        builder: (_) => ChaptersScreen(
          nodeId: node.id,
          now: _run.isEmpty ? null : _run[_chapter].chapter.id,
          pick: true,
        ),
      ),
    );
    if (to != null && mounted) await _openAt(to.id, 0);
  }

  Widget _top(OpenChapter? c) => Material(
    color: Colors.black.withValues(alpha: 0.82),
    child: SafeArea(
      bottom: false,
      child: Row(
        children: [
          const BackButton(color: Colors.white),
          Expanded(
            child: InkWell(
              key: const Key('mangaNote'),
              // The note it lies in, wherever it was opened from.
              onTap: () {
                _stopAuto();
                _flush();
                unawaited(openNode(context, node, card: true));
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    node.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                  if (c != null)
                    Text(
                      _title(c.chapter),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('mangaWords'),
            tooltip: 'Перевод',
            color: _words.isEmpty ? Colors.white : context.accent,
            icon: const Locked.icon({
              Needs.pages,
              Needs.translate,
            }, child: Icon(Icons.translate)),
            onPressed: _wordsSheet,
          ),
          IconButton(
            key: const Key('mangaList'),
            tooltip: 'Главы',
            color: Colors.white,
            icon: const Icon(Icons.format_list_bulleted),
            onPressed: _list,
          ),
          IconButton(
            key: const Key('mangaLook'),
            tooltip: 'Как показывать',
            color: Colors.white,
            icon: const Icon(Icons.tune),
            onPressed: _settings,
          ),
        ],
      ),
    ),
  );

  List<Widget> _autoButtons() {
    Widget by(int d) => IconButton(
      key: Key(d < 0 ? 'mangaSlower' : 'mangaFaster'),
      tooltip: d < 0 ? 'Медленнее' : 'Быстрее',
      color: Colors.white,
      disabledColor: Colors.white24,
      visualDensity: VisualDensity.compact,
      icon: Icon(d < 0 ? Icons.remove : Icons.add),
      onPressed: (d < 0 ? _look.speed <= 1 : _look.speed >= MangaLook.fastest)
          ? null
          : () => _setLook(_look.copyWith(speed: _look.speed + d)),
    );
    return [
      by(-1),
      Text(
        key: const Key('mangaSpeed'),
        '${_look.speed}',
        style: const TextStyle(color: Colors.white),
      ),
      by(1),
      IconButton(
        key: const Key('mangaAuto'),
        tooltip: 'Прокручивать самому (касание — пауза)',
        color: Colors.white,
        icon: const Icon(Icons.play_circle_outline),
        onPressed: _startAuto,
      ),
    ];
  }

  Future<void> _pickPage(OpenChapter c) async {
    final to = await pickPage(context, c, now: _page, rtl: _rtl && !_strip);
    // The chapter under the sheet is still the same one.
    if (to != null && mounted && _run.isNotEmpty && _run[_chapter] == c) {
      _goPage(to);
    }
  }

  /// The row of small pages under the line.
  late bool _small = context.app.settings.views['mangaStrip'] != false;

  double? _drag;
  Chapter? _tryFor(OpenChapter o) =>
      triesOf(node).where((c) => c.of == o.chapter.id).firstOrNull;

  /// The same picture in the other cutting.
  Future<void> _otherCut(OpenChapter o) async {
    _stopAuto();
    final to = await otherPlace(_vault, node, o.chapter.id, _page, _into);
    if (to == null || !mounted) return;
    await _openAt(to.chapter, to.page, into: to.into);
  }

  Future<void> _settle(OpenChapter o, bool take) async {
    _stopAuto();
    _flush();
    await settleTries(context, node, [_nowOf(o.chapter)], take: take);
  }

  Future<void> _seams(OpenChapter o, {int? page, double into = 0}) async {
    _stopAuto();
    _flush();
    await openSeams(context, node, o.chapter.id, page: page, into: into);
  }

  Widget _tryBar(OpenChapter o) {
    final made = o.chapter.of.isNotEmpty;
    final doubt = made ? tryOf(node, o.chapter.id)?.doubt.length ?? 0 : 0;
    Widget act(String key, String text, VoidCallback go) =>
        TextButton(key: Key(key), onPressed: go, child: Text(text));
    return Material(
      key: const Key('mangaTry'),
      color: Colors.black.withValues(alpha: 0.82),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: made
              ? [
                  act('tryOther', 'КАК БЫЛО', () => unawaited(_otherCut(o))),
                  if (doubt > 0)
                    act(
                      'tryDoubt',
                      'ПРОВЕРИТЬ МЕСТА: $doubt',
                      () => unawaited(_seams(o)),
                    ),
                  act('tryNo', 'НЕ НАДО', () => unawaited(_settle(o, false))),
                  act('tryYes', 'ЗАМЕНИТЬ', () => unawaited(_settle(o, true))),
                ]
              : [
                  act(
                    'tryOther',
                    'ПОСМОТРЕТЬ НОВУЮ ОБРЕЗКУ',
                    () => unawaited(_otherCut(o)),
                  ),
                ],
        ),
      ),
    );
  }

  Widget _bottom(OpenChapter c) {
    final last = _last(c);
    final at = (_drag ?? _page.toDouble()).clamp(0.0, last.toDouble());
    final back = _rtl && !_strip;
    // On a lying phone the row would cover half of the page.
    final room = MediaQuery.sizeOf(context).height >= 500;
    Widget skip(int step) => IconButton(
      key: Key(step < 0 ? 'mangaBack' : 'mangaOn'),
      tooltip: step < 0 ? 'Предыдущая глава' : 'Следующая глава',
      color: Colors.white,
      disabledColor: Colors.white24,
      icon: Icon((step > 0) != back ? Icons.skip_next : Icons.skip_previous),
      onPressed: _beside(c.chapter.id, step) == null ? null : () => _skip(step),
    );
    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  key: const Key('mangaPages'),
                  tooltip: 'Все страницы',
                  color: Colors.white,
                  icon: const Icon(Icons.grid_view),
                  onPressed: () => _pickPage(c),
                ),
                Expanded(
                  child: Text(
                    key: const Key('mangaCount'),
                    '${at.round() + 1} из ${last + 1}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                if (_strip) ..._autoButtons(),
                if (!room)
                  SizedBox(width: _strip ? 0 : 48)
                else
                  IconButton(
                    key: const Key('mangaStripOn'),
                    tooltip: _small ? 'Убрать картинки' : 'Показать картинки',
                    color: Colors.white,
                    icon: Icon(_small ? Icons.expand_more : Icons.expand_less),
                    onPressed: () => setState(
                      () =>
                          context.app.keepView('mangaStrip', _small = !_small),
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                skip(back ? 1 : -1),
                Expanded(
                  // The line goes the way the pages do.
                  child: Directionality(
                    textDirection: back ? TextDirection.rtl : TextDirection.ltr,
                    child: Slider(
                      key: const Key('mangaSlider'),
                      value: at,
                      max: math.max(1, last).toDouble(),
                      onChanged: last == 0
                          ? null
                          : (v) => setState(() => _drag = v),
                      onChangeEnd: (v) {
                        _drag = null;
                        _goPage(v.round());
                      },
                    ),
                  ),
                ),
                skip(back ? -1 : 1),
              ],
            ),
            if (_small && room)
              PageStrip(
                key: ValueKey('strip_${c.chapter.id}_$back'),
                c,
                now: at.round(),
                rtl: back,
                onPage: _goPage,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _run.isEmpty ? null : _run[_chapter];
    final matrix = _look.shown.night.matrix;
    Widget body = LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        if (_error != null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NColors.danger),
                  ),
                  if (_failed case final c?) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('mangaRepair'),
                      onPressed: () => unawaited(_fixPages(c)),
                      child: const Text('Взять страницы из другого файла'),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        if (c == null || size.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        _keepAcross(size);
        return Listener(
          onPointerDown: (e) {
            _lastTap = e.localPosition;
            _pointerDown(e);
          },
          onPointerUp: (e) => _pointerUp(e, size),
          onPointerCancel: (_) => _fingers = math.max(0, _fingers - 1),
          child: _strip ? _long(size, dpr) : _paged(size, dpr),
        );
      },
    );
    body = RepaintBoundary(key: _shot, child: body);
    if (matrix != null) {
      body = ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix),
        child: body,
      );
    }
    return PopScope(
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(child: body),
            if (_loading && c != null)
              const Center(child: CircularProgressIndicator()),
            if (_look.clock && !_bars && c != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 3,
                child: IgnorePointer(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${_page + 1}/${_last(c) + 1}   ', style: _overPage),
                      const ClockLine(style: _overPage),
                    ],
                  ),
                ),
              ),
            if (_bars) Positioned(top: 0, left: 0, right: 0, child: _top(c)),
            if (c != null && (_bars || _speaks))
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_speaks)
                      MediaQuery.removePadding(
                        context: context,
                        removeBottom: _bars,
                        child: ComicVoiceBar(node),
                      ),
                    if (_bars &&
                        (c.chapter.of.isNotEmpty || _tryFor(c) != null))
                      _tryBar(c),
                    if (_bars) _bottom(c),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Read on white and on black pages alike.
  static const _overPage = TextStyle(
    color: Colors.white,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    shadows: [
      Shadow(blurRadius: 3),
      Shadow(blurRadius: 3),
      Shadow(blurRadius: 6),
    ],
  );

  Size? _size;

  /// The phone was turned: the same place on the new screen.
  void _keepAcross(Size size) {
    final was = _size;
    _size = size;
    if (was == null || (was.width - size.width).abs() < 1) return;
    _restart();
  }
}
