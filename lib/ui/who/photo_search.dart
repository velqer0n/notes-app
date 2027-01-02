import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/page_looks.dart';
import '../../data/photo_index.dart';
import '../../data/photo_look.dart';
import '../../data/search_places.dart';
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../../services/drawn_net.dart';
import '../app_scope.dart';
import '../manga/comic_words_ui.dart' show photoWords;
import '../manga/found_page.dart';
import '../search_places_ui.dart';
import '../theme.dart';
import '../widgets/gallery_home.dart' show AlbumScreen;
import '../widgets/media_grid.dart';
import '../widgets/piece_screen.dart';
import 'who_pick.dart';
import '../widgets/picture_file.dart';

/// «Найти по фото»: a picture from the phone or the camera, and what of it
/// there is in the notes. [from]: the folder it is asked in goes first.
Future<void> searchByPhoto(BuildContext context, {String? from}) async {
  final folder = from;

  final camera = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('Найти по фото'),
            subtitle: Text(
              'Тот же кадр в заметках и на страницах комиксов, даже '
              'обрезанный, и кто из ваших рисованных персонажей на нём. '
              'Картинка никуда не отправляется',
            ),
          ),
          ListTile(
            key: const Key('searchGallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Из галереи телефона'),
            onTap: () => Navigator.pop(c, false),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Снять'),
            onTap: () => Navigator.pop(c, true),
          ),
        ],
      ),
    ),
  );
  if (camera == null || !context.mounted) return;
  final f = await context.services.pickImage(camera: camera, compress: false);
  if (f == null) return;
  final b = await f.readAsBytes();
  if (!context.mounted) return;
  await openPhotoSearch(context, b, from: folder);
}

/// [not]: the photo itself, when it is one of the notes; [notPage]: the page
/// of a comic (the chapter's file and a number).
Future<void> openPhotoSearch(
  BuildContext context,
  Uint8List bytes, {
  String? not,
  (String, int)? notPage,
  String? from,
}) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) =>
        PhotoSearchScreen(bytes, not: not, notPage: notPage, from: from),
  ),
);

class PhotoSearchScreen extends StatefulWidget {
  final Uint8List bytes;
  final String? not;
  final (String, int)? notPage;

  /// The folder looked in first.
  final String? from;
  const PhotoSearchScreen(
    this.bytes, {
    super.key,
    this.not,
    this.notPage,
    this.from,
  });

  @override
  State<PhotoSearchScreen> createState() => _PhotoSearchScreenState();
}

class _PhotoSearchScreenState extends State<PhotoSearchScreen> {
  PhotoIndex? _index;
  late final PageLooks _looks;
  late Uint8List _bytes = widget.bytes;
  final _sel = MediaSelection();
  bool _looking = true, _bad = false;
  int _run = 0;

  /// Null: a photograph, or the networks are not here.
  bool? _drawn;

  /// How many drawn faces were found on it.
  int _faceCount = 0;
  List<String> _same = const [];
  List<(String, double)> _who = const [];
  List<String> _like = const [];
  List<FoundPage> _pages = const [];

  SearchPlaces _places = const SearchPlaces();

  /// The step of the places looked in now or last, and what was found where.
  int _step = 0;
  String _where = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_index != null) return;
    _places = keptPlaces(
      context,
      'photo',
    ).first(widget.from).shown(context.vault);
    _index = PhotoIndex.of(context.vault)..addListener(_changed);
    _looks = PageLooks.of(context.vault)..addListener(_changed);
    unawaited(_look());
  }

  @override
  void dispose() {
    _index?.removeListener(_changed);
    _looks.removeListener(_changed);
    if (_own) {
      if (_looks.task case final t?) BackgroundWork.instance.stop(t);
    }
    ++_run;
    _sel.dispose();
    super.dispose();
  }

  bool _was = false, _wasPages = false;

  /// The step the last search began with, and how many pages it gave.
  int _begin = 0, _had = 0;

  /// The pages are looked at because nothing was found among those seen: that
  /// stops by itself with the first find, or when one leaves.
  bool _own = false;
  Pixels? _what;

  /// How many of the chapters looked at now were searched, and whether that
  /// goes on.
  int _tried = 0;
  bool _trying = false;

  /// Chapters just looked at are searched at once, not at the end of all.
  Future<void> _try() async {
    final p = _what;
    if (_trying || _looking || p == null) return;
    _trying = true;
    final run = _run;
    try {
      while (mounted && run == _run && _tried < _looks.fresh.length) {
        final files = _looks.fresh.sublist(_tried).toSet();
        _tried = _looks.fresh.length;
        final v = context.vault;
        final l = await _looks.find(
          p,
          not: widget.notPage,
          files: files,
          where: (n) => _places.stepOf(v, n) >= 0,
          stopped: () => !mounted || run != _run,
        );
        if (!mounted || run != _run) return;
        final had = {for (final f in _pages) (f.chapter.att, f.page)};
        var now = [
          for (final f in l)
            if (!had.contains((f.chapter.att, f.page))) f,
        ];
        if (now.isEmpty) continue;
        // One place at a time, as the search itself goes.
        int at(FoundPage f) => _places.stepOf(v, f.comic);
        final first = _pages.isEmpty && _same.isEmpty
            ? now.map(at).reduce(math.min)
            : _step;
        now = [
          for (final f in now)
            if (at(f) <= first) f,
        ];
        if (now.isEmpty) continue;
        setState(() {
          _pages = [..._pages, ...now];
          _step = first;
          _where = _places.steps(v).elementAtOrNull(_step)?.displayTitle ?? '';
        });
        if (_own) {
          if (_looks.task case final t?) BackgroundWork.instance.stop(t);
        }
      }
    } finally {
      _trying = false;
    }
  }

  int _unseen(Vault v) => _places.everywhere
      ? _looks.left()
      : _looks.left(where: (n) => _places.stepOf(v, n) >= 0);

  void _lookFurther() {
    final v = context.vault, places = _places;
    unawaited(
      _looks.run(
        context.services,
        rank: places.everywhere ? null : (n) => places.stepOf(v, n),
      ),
    );
  }

  void _changed() {
    // Photos looked through to the end are searched anew; of the pages each
    // chapter was, as it came, and at the end all together once more, for what
    // is not quite the same.
    final now = _index!.working, pages = _looks.working;
    final ended = _was && !now, over = _wasPages && !pages;
    _was = now;
    _wasPages = pages;
    if (over) _own = false;
    if (ended) {
      unawaited(_look());
    } else if (over && _pages.length == _had && !_looking) {
      unawaited(_look(again: true));
    } else {
      unawaited(_try());
    }
    if (mounted) setState(() {});
  }

  static Future<List<(String, double)>> _rough(Grey q, Map<String, Grey> m) =>
      Isolate.run(() => roughFrames(q, m));
  static Future<List<(String, double)>> _fine(
    Grey q,
    Map<String, Grey> m,
    List<(String, double)> r,
  ) => Isolate.run(() => findFrame(q, m, rough: r));
  static Future<Grey> _grey(Pixels p) =>
      Isolate.run(() => Grey.of(p, box: insideOf(p)));

  /// [groups]: the faces of each picture asked about. With several of them
  /// a character is to be like someone on every one: a chance likeness to
  /// one picture falls away.
  static Future<(List<(String, double)>, List<String>)> _faces(
    List<List<Face>> groups,
    List<Face> all,
    Map<String, List<Int8List>> known,
  ) => Isolate.run(() {
    final by = <String, List<double>>{};
    for (final g in groups) {
      final here = <String, double>{};
      for (final (_, w, c) in guessWho(g, known)) {
        here[w] = math.max(here[w] ?? 0, c);
      }
      for (final e in here.entries) {
        (by[e.key] ??= []).add(e.value);
      }
    }
    final who = [
      for (final e in by.entries)
        // On most of them.
        if (e.value.length * 2 > groups.length)
          (e.key, e.value.reduce(math.max)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final looks = [
      for (final g in groups) [for (final f in g) lookOf(f.look)],
    ];
    final best = <String, double>{};
    for (final f in all) {
      final l = lookOf(f.look);
      final c =
          looks.fold(
            0.0,
            (sum, g) => sum + g.fold(-1.0, (m, x) => math.max(m, alike(l, x))),
          ) /
          looks.length;
      if (c >= maybeSame && c > (best[f.file] ?? 0)) best[f.file] = c;
    }
    final ids = best.keys.toList()
      ..sort((a, b) => best[b]!.compareTo(best[a]!));
    return (who, ids);
  });

  /// More pictures of the same character, and how many of all had a face.
  final _more = <Uint8List>[];
  int _used = 1;

  Future<void> _addMore() async {
    final files = await context.services.pickImages(compress: false);
    if (files.isEmpty) return;
    for (final f in files.take(9 - _more.length)) {
      _more.add(await f.readAsBytes());
    }
    if (mounted) await _look();
  }

  /// Only a part of the picture: a face, one frame of a page.
  Future<void> _piece() async {
    final r = await pickPiece(
      context,
      widget.bytes,
      title: 'Что искать',
      ok: 'НАЙТИ',
    );
    if (r == null) return;
    final b = await cutPiece(widget.bytes, r);
    if (b == null || !mounted) return;
    setState(() {
      _bytes = b;
    });
    await _look();
  }

  Future<void> _askPlaces() async {
    final p = await askPlaces(context, _places, start: widget.from);
    if (p == null || !mounted) return;
    keepPlaces(context, 'photo', p);
    _places = p;
    await _look();
  }

  /// [on]: the places after those looked in already, all else kept.
  /// [again]: the last search once more, now that there is more to search.
  Future<void> _look({bool on = false, bool again = false}) async {
    final run = ++_run;
    if (!on && !(again && _begin > 0)) {
      _step = 0;
      _same = _like = const [];
      _pages = const [];
      _who = const [];
      _where = '';
    }
    final index = _index!, s = context.services;
    if (mounted) setState(() => _looking = true);
    await index.load();
    final store = DrawnStore.instance;
    await store.look(s);
    final p = await pixelsOf(_bytes);
    if (p == null) {
      if (mounted) {
        setState(() {
          _bad = true;
          _looking = false;
        });
      }
      return;
    }
    final q = await _grey(p);
    if (!mounted || run != _run) return;
    _what = p;
    _tried = _looks.fresh.length;
    final v = context.vault;
    final steps = _places.steps(v);
    var step = again
        ? _begin
        : on
        ? _step + 1
        : 0;
    _begin = step;
    var found = false;
    for (; step < steps.length; step++) {
      final at = step;
      setState(() => _step = at);
      final here = await _lookIn(
        run,
        p,
        q,
        _places.everywhere ? null : (n) => _places.stepOf(v, n) == at,
      );
      if (here == null) return;
      if (here) {
        found = true;
        _where = steps[at]?.displayTitle ?? '';
        break;
      }
    }
    if (step == steps.length) step--;
    _step = step;
    await _lookWho(run, p, v, step);
    if (!mounted || run != _run) return;
    setState(() => _looking = false);
    _had = _pages.length;
    final none = _same.isEmpty && _pages.isEmpty || on && !found;
    if (none && !again && !_looks.working && _unseen(v) > 0) {
      _own = true;
      _lookFurther();
    }
    unawaited(_try());
  }

  /// The frame itself in one of the places. Null: not wanted any more.
  Future<bool?> _lookIn(
    int run,
    Pixels p,
    Grey q,
    bool Function(Node)? where,
  ) async {
    final index = _index!;
    final here = where == null ? null : index.photos(where: where);
    final greys = index.greys()
      ..removeWhere(
        (id, _) => id == widget.not || here != null && !here.containsKey(id),
      );
    // Shared between three threads.
    final parts = [for (var i = 0; i < 3; i++) <String, Grey>{}];
    var i = 0;
    for (final e in greys.entries) {
      parts[i++ % 3][e.key] = e.value;
    }
    final rough = [
      for (final l in await Future.wait([
        for (final m in parts)
          if (m.isNotEmpty) _rough(q, m),
      ]))
        ...l,
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final few = {for (final (id, _) in rough.take(60)) id: greys[id]!};
    final same = few.isEmpty
        ? const <(String, double)>[]
        : await _fine(q, few, rough.take(60).toList());
    if (!mounted || run != _run) return null;
    setState(() => _same = [..._same, for (final (id, _) in same) id]);
    final pages = await _looks.find(
      p,
      not: widget.notPage,
      where: where,
      stopped: () => !mounted || run != _run,
    );
    if (!mounted || run != _run) return null;
    setState(() => _pages = [..._pages, ...pages]);
    return same.isNotEmpty || pages.isNotEmpty;
  }

  /// The drawn characters on it, in the places looked in so far.
  Future<void> _lookWho(int run, Pixels p, Vault v, int last) async {
    final index = _index!, store = DrawnStore.instance;
    if (!store.ready) return;
    final net = store.open();
    try {
      final f = await drawnFaces(net, p);
      _drawn = f != null;
      _faceCount = f?.length ?? 0;
      if (f == null || f.isEmpty) return;
      final groups = [
        [for (final (b, l) in f) Face('', b, l)],
      ];
      for (final b in _more) {
        final q = await pixelsOf(b);
        if (q == null || run != _run) continue;
        final g = await drawnFaces(net, q);
        if (g == null || g.isEmpty) continue;
        groups.add([for (final (b, l) in g) Face('', b, l)]);
      }
      _used = groups.length;
      final here = _places.everywhere
          ? null
          : index.photos(
              where: (n) {
                final s = _places.stepOf(v, n);
                return s >= 0 && s <= last;
              },
            );
      final (who, like) = await _faces(groups, [
        for (final x in index.faces())
          if (x.file != widget.not && (here?.containsKey(x.file) ?? true)) x,
      ], index.known());
      if (run != _run) return;
      _who = who;
      _like = like;
    } catch (_) {
      // The network does not start here: the frame itself is found anyway.
    } finally {
      await net.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault, index = _index!;
    final store = DrawnStore.instance;
    final steps = _places.steps(v);
    final left = index.left(faces: store.ready);
    final pagesLeft = _looks.working ? 0 : _unseen(v);
    List<MediaItem> items(List<String> ids) {
      final by = {for (final it in v.filesShown(ids.toSet())) it.$2.id: it};
      return [for (final id in ids) ?by[id]];
    }

    final same = items(_same);
    final like = items([
      for (final id in _like)
        if (!_same.contains(id)) id,
    ]).take(300).toList();
    final who = [
      for (final (id, c) in _who)
        if (v.whoName(id) != null) (id, c),
    ];
    final shown = [...same, ...like];
    final sameIds = _same.toSet();
    return ListenableBuilder(
      listenable: _sel,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Поиск по фото')),
        body: MediaGrid(
          items: shown,
          selection: _sel,
          groupOf: (it) =>
              sameIds.contains(it.$2.id) ? 'Тот же кадр' : 'Похожий персонаж',
          header: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: pictureOf(
                      _bytes,
                      width: 110,
                      height: 140,
                      cacheWidth: 330,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const SizedBox(width: 110, height: 140),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _bad
                          ? 'Эта картинка не открывается'
                          : _looking
                          ? steps.length > 1
                                ? 'Ищу: ${steps.elementAtOrNull(_step)?.displayTitle ?? 'всё остальное'}…'
                                : 'Ищу…'
                          : [
                              if (same.isNotEmpty)
                                'Кадр есть в заметках: ${same.length}',
                              if (_pages.isNotEmpty)
                                'Страниц комиксов: ${_pages.length}',
                              if (same.isEmpty &&
                                  _pages.isEmpty &&
                                  _looks.working)
                                'Среди просмотренного такого кадра нет. Смотрю '
                                    'остальные страницы комиксов, сначала '
                                    'недавно открытые'
                              else if (same.isEmpty &&
                                  _pages.isEmpty &&
                                  pagesLeft > 0)
                                'Пока не нашёл: часть страниц комиксов ещё не '
                                    'просмотрена'
                              else if (same.isEmpty && _pages.isEmpty)
                                _places.everywhere || _places.rest
                                    ? 'Такого кадра в заметках и комиксах нет'
                                    : 'Такого кадра в этих папках нет',
                              if (!store.ready)
                                'Чтобы узнавать рисованных персонажей, '
                                    'скачайте распознавание: «Галерея › '
                                    'Альбомы › Кто на фото»'
                              else if (_drawn == false)
                                'Это фотография: ищу только сам кадр, людей '
                                    'по лицу не сличаю'
                              else if (_faceCount == 0)
                                'Рисованных лиц на картинке не нашёл'
                              else
                                [
                                  'Персонажей на картинке: $_faceCount',
                                  if (who.isEmpty)
                                    'никого из известных не узнаю'
                                  else ...[
                                    'узнал: ${[for (final (id, _) in who) v.whoName(id)!].join(', ')}',
                                    if (_faceCount > who.length)
                                      'не узнал: ${_faceCount - who.length}',
                                  ],
                                ].join(', '),
                            ].join('.\n\n'),
                      key: const Key('searchSays'),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                children: [
                  TextButton.icon(
                    key: const Key('searchPiece'),
                    onPressed: _bad ? null : _piece,
                    icon: const Icon(Icons.crop_free),
                    label: const Text('ИСКАТЬ ПО КУСКУ'),
                  ),
                  TextButton.icon(
                    key: const Key('searchWords'),
                    onPressed: _bad
                        ? null
                        : () => photoWords(
                            context,
                            () async => _bytes,
                            look: true,
                          ),
                    icon: const Icon(Icons.text_fields),
                    label: const Text('ПО СЛОВАМ'),
                  ),
                ],
              ),
            ),
            if (store.ready && _drawn == true && _faceCount > 0)
              ListTile(
                key: const Key('searchMore'),
                dense: true,
                leading: const Icon(Icons.add_photo_alternate_outlined),
                title: Text(
                  _more.isEmpty
                      ? 'Добавить фото этого же персонажа'
                      : 'Ищу персонажа по нескольким фото: $_used',
                ),
                subtitle: Text(
                  _more.isEmpty
                      ? 'По нескольким узнаёт точнее: случайно похожие отпадут'
                      : [
                          'Показаны похожие на все сразу',
                          if (_used <= _more.length)
                            'без лица: ${_more.length + 1 - _used}',
                        ].join(', '),
                ),
                trailing: _more.isEmpty
                    ? null
                    : IconButton(
                        key: const Key('searchMoreOff'),
                        tooltip: 'Только первое фото',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _more.clear();
                          unawaited(_look());
                        },
                      ),
                onTap: _looking || _more.length >= 9 ? null : _addMore,
              ),
            ListTile(
              key: const Key('searchPlaces'),
              dense: true,
              leading: const Icon(Icons.folder_open),
              title: const Text('Где искать'),
              subtitle: Text(
                _places.said(v),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _askPlaces,
            ),
            if (_looking) const LinearProgressIndicator(),
            if (!_looking && _where.isNotEmpty && _step + 1 < steps.length)
              ListTile(
                key: const Key('searchOn'),
                leading: const Icon(Icons.playlist_play),
                title: Text('Нашлось в «$_where», дальше не смотрел'),
                subtitle: Text(
                  'Дальше: '
                  '${steps[_step + 1]?.displayTitle ?? 'всё остальное'}',
                ),
                trailing: Text(
                  'ИСКАТЬ ДАЛЬШЕ',
                  style: TextStyle(color: context.accent),
                ),
                onTap: () => unawaited(_look(on: true)),
              ),
            if (_pages.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text('На страницах комиксов'),
              ),
              FoundPages(_pages),
            ],
            for (final (id, c) in who)
              ListTile(
                key: Key('searchWho_${v.whoName(id)}'),
                leading: WhoFace(faceOf(v, id), size: 46),
                title: Text(v.whoName(id)!),
                subtitle: Text(
                  c >= 0.75
                      ? 'очень похоже'
                      : c >= 0.67
                      ? 'похоже'
                      : 'возможно',
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AlbumScreen(title: v.whoName(id)!, who: id),
                  ),
                ),
              ),
            if (left > 0 && !index.working)
              ListTile(
                key: const Key('searchFill'),
                leading: const Icon(Icons.hourglass_empty),
                title: Text('Ещё не просмотрено фото: $left'),
                subtitle: const Text('Их пока не найти'),
                trailing: Text(
                  'ПОСМОТРЕТЬ',
                  style: TextStyle(color: context.accent),
                ),
                onTap: () => unawaited(index.run(context.services)),
              ),
            if (pagesLeft > 0 && !_looks.working)
              ListTile(
                key: const Key('searchFillPages'),
                leading: const Icon(Icons.auto_stories_outlined),
                title: Text('Ещё не просмотрено страниц комиксов: $pagesLeft'),
                subtitle: const Text(
                  'Один раз, на телефоне; можно остановить и продолжить',
                ),
                trailing: Text(
                  'ПОСМОТРЕТЬ',
                  style: TextStyle(color: context.accent),
                ),
                onTap: _lookFurther,
              ),
            if (_looks.working)
              ListTile(
                leading: const Icon(Icons.hourglass_top),
                title: Text('Смотрю страницы: ${_looks.task!.line}'),
                subtitle: const Text('Найденное появится сразу'),
                trailing: TextButton(
                  key: const Key('searchPagesStop'),
                  onPressed: () => BackgroundWork.instance.stop(_looks.task!),
                  child: const Text('СТОП'),
                ),
              ),
            if (index.working)
              ListTile(
                leading: const Icon(Icons.hourglass_top),
                title: Text('Смотрю фото: ${index.task!.line}'),
                subtitle: const Text('Когда закончу, поищу ещё раз'),
              ),
          ],
          empty: const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Finds what is like the photo [a] of a note.
Future<void> searchLike(BuildContext context, Attachment a) async {
  final b = await context.vault.readAttachment(a.id);
  if (context.mounted) await openPhotoSearch(context, b, not: a.id);
}
