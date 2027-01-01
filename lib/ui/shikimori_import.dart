import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';

import 'widgets/net_image.dart';
import '../core/image_size.dart';
import '../data/models.dart';
import '../data/anilist.dart';
import '../data/kitsu.dart';
import '../data/settings.dart' show PosterSource, posterSources, tmdbKey;
import '../data/tmdb.dart';
import '../data/char_facts.dart';
import '../data/character.dart';
import '../data/profile.dart';
import '../data/episodes.dart';
import '../data/shikimori.dart';
import '../data/templates.dart';
import 'chapters_out.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'shikimori_character.dart'
    show
        ShikiCharOptions,
        linkShikiMentions,
        originalNameKey,
        putShikiCharInfo,
        shikiCharNotes;
import '../services/background_work.dart';
import 'dialogs/dialogs.dart' show showSnack;
import 'library_refresh.dart' show runLibraryRefresh;
import 'screens/org_sort_screen.dart' show openOrgSort;
import 'poster_offers.dart';
import 'theme.dart';

/// Pause between requests: Shikimori allows about 5 a second.
Duration shikiPause = const Duration(milliseconds: 250);

/// One piece of work's «Стоп»: each background load has its own, so
/// stopping one leaves the others running, and starting one does not undo
/// another's stop. What is done by then is kept; a picture on its way is
/// dropped at once.
class ShikiRun {
  bool _stopped = false;
  final _onStop = <void Function()>[];

  bool get stopped => _stopped;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    for (final f in List.of(_onStop)) {
      f();
    }
  }

  /// Runs [f] as part of this work: [shikiStopped] inside it is this one's.
  Future<T> run<T>(Future<T> Function() f) =>
      runZoned(f, zoneValues: {#shikiRun: this});

  /// [f] (a job kept for «Повторить») run as part of this work again.
  Future<T> Function() bind<T>(Future<T> Function() f) =>
      () => run(f);
}

/// Work outside any background run: the busy dialog's «Отмена», tests.
final _outside = ShikiRun();

/// The run the calling code belongs to.
ShikiRun get shikiRun => Zone.current[#shikiRun] as ShikiRun? ?? _outside;

/// Whether the current run was stopped.
bool get shikiStopped => shikiRun.stopped;
set shikiStopped(bool v) {
  final r = shikiRun;
  if (v) {
    r.stop();
  } else {
    r._stopped = false;
  }
}

/// Whether a title can be looked up on Shikimori (anime, manga, ranobe).
/// Anime, manga and ranobe; an anime film too (Shikimori has those), but
/// not games, books, fanfics, series or dramas.
bool canUseShikimori(Node n) =>
    n.data['template'] == 'title' &&
    (n.data['shiki'] != null ||
        !const {
          'Игра',
          'Книга',
          'Фанфик',
          'Сериал',
          'Дорама',
        }.contains(n.str('kind')));

/// The Shikimori button in the bar: for anime and manga faces only (a
/// film's button fills from Wikipedia; Shikimori stays in the menu).
bool shikiInBar(Node n) =>
    canUseShikimori(n) &&
    n.data['shiki'] == null &&
    !const {'Фильм', 'Мультфильм'}.contains(n.str('kind'));

bool _mangaKind(String kind) => readKinds.contains(kind);

/// Search Shikimori and fill [title] with what was chosen. When the same
/// title is already in the notebook, it can be filled instead.
/// Returns the title that was filled, or null.
Future<Node?> fillFromShikimori(BuildContext context, Node title) async {
  final services = context.services;
  final vault = context.vault;
  // A screen of its own: with the keyboard up, a dialog left room for
  // one result.
  final item = await Navigator.push<ShikiItem>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ShikiSearchDialog(title: title),
    ),
  );
  if (item == null || !context.mounted) return null;
  final twins = {
    ...vault.sameTitles(
      title,
      names: [item.title, item.name],
      kind: shikiTitleKind(item),
    ),
    ...vault.everyNote.where(
      (n) => n.id != title.id && n.data['shiki'] == item.ref.key,
    ),
  }.toList();
  final bundle = await runBusy<ShikiBundle?>(
    context,
    'Загружаю с Shikimori…',
    (_) => loadShiki(services, item),
  );
  if (!context.mounted) return null;
  if (bundle == null) {
    if (!shikiStopped) {
      showSnack(context, 'Не удалось загрузить — проверьте интернет');
    }
    return null;
  }
  final chosen = await Navigator.push<(ShikiOptions, Node)>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ShikiOptionsDialog(
        title: title,
        bundle: bundle,
        twins: twins,
        others: vault.otherMakes(
          title,
          names: [item.title, item.name],
          kind: shikiTitleKind(item),
        ),
      ),
    ),
  );
  if (chosen == null || !context.mounted) return null;
  final (opts, target) = chosen;
  // In the background: the note can be left, the app too; the bar at the
  // bottom shows how it goes.
  final work = BackgroundWork.instance;
  // Its own «Стоп»: other loads in the bar go on.
  final run = ShikiRun();
  final task = work.start(
    services,
    // The name first: cut short in the bar, it still says which title.
    '${item.title.isNotEmpty ? item.title : title.displayTitle} · Shikimori',
    onStop: run.stop,
    beforeRetry: () => run._stopped = false,
  );
  vault.stopAtLock(run.stop);
  unawaited(
    run.run(() async {
      try {
        final pictures = <Future<bool> Function()>[];
        final report = await applyShiki(
          vault,
          services,
          target,
          bundle,
          opts,
          onStep: (line) => work.update(task, line: line),
          pictures: pictures,
        );
        if (!shikiStopped && pictures.isNotEmpty) {
          var missed = await runPieces(
            pictures,
            stopped: () => shikiStopped,
            onProgress: (n, all) =>
                work.update(task, line: 'Картинки: $n из $all'),
          );
          // What did not come is asked once more, one at a time: a line that
          // cuts many connections at once often lets a single one through.
          if (missed.isNotEmpty && !shikiStopped) {
            services.netLog?.call(
              'ещё раз по одной: ${missed.length} не дошедших',
            );
            missed = await runPieces(
              missed,
              atOnce: 1,
              stopped: () => shikiStopped,
              onProgress: (n, all) =>
                  work.update(task, line: 'Ещё раз по одной: $n из $all'),
            );
          }
          report.picturesMissed = missed.length;
          task.retry.addAll(missed.map(run.bind));
        }
        report.stopped = shikiStopped;
        // Posters came small (a cut line): one tap fetches the big ones once
        // the line is better (a VPN on).
        if (report.offered > 0) {
          // New posters beside the old: the user decides, nothing swapped.
          task.actionLabel = 'СРАВНИТЬ ПОСТЕРЫ';
          task.action = (c) => openPosterOffers(c, notes: [target]);
        } else if (report.smallPics > 0 && !report.stopped) {
          task.actionLabel = 'ЗАМЕНИТЬ НА БОЛЬШИЕ';
          task.action = (c) =>
              runLibraryRefresh(c, only: [target], force: true);
        } else if (report.created >= 8) {
          // Many characters at once: offer to put them into organisations.
          task.actionLabel = 'РАЗЛОЖИТЬ';
          task.action = (c) => openOrgSort(c, target);
        }
        work.finish(
          task,
          result: report.stopped
              ? 'Остановлено. ${report.summary}'
              : report.summary,
          failed: report.picturesMissed > 0 || report.postersMissed.isNotEmpty,
        );
      } catch (_) {
        work.finish(
          task,
          result: 'Заполнено не до конца — проверьте интернет',
          failed: true,
        );
      }
    }),
  );
  return target;
}

/// Shows a spinner with a line of text while [task] runs.
Future<T?> runBusy<T>(
  BuildContext context,
  String text,
  Future<T> Function(void Function(String) step) task,
) => showDialog<T>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _Busy<T>(text: text, task: task, services: context.services),
);

class _Busy<T> extends StatefulWidget {
  final String text;
  final Future<T> Function(void Function(String) step) task;
  final PlatformServices services;
  const _Busy({
    super.key,
    required this.text,
    required this.task,
    required this.services,
  });

  @override
  State<_Busy<T>> createState() => _BusyState<T>();
}

class _BusyState<T> extends State<_Busy<T>> {
  late String _text = widget.text;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    shikiStopped = false;
    _run();
  }

  Future<void> _run() async {
    // No auto-lock while it works: the app may be in background meanwhile.
    T? r;
    try {
      r = await widget.services.whileBusy(
        () => widget.task((s) {
          if (mounted && !_stopping) setState(() => _text = s);
        }),
      );
    } catch (_) {
      r = null;
    }
    if (mounted) Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      key: const Key('shikiBusy'),
      content: Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(_stopping ? 'Останавливаю…' : _text)),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('shikiCancel'),
          onPressed: _stopping
              ? null
              : () => setState(() {
                  _stopping = true;
                  shikiStopped = true;
                }),
          child: const Text('ОТМЕНА'),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------------ search

class ShikiSearchDialog extends StatefulWidget {
  final Node title;
  const ShikiSearchDialog({super.key, required this.title});

  @override
  State<ShikiSearchDialog> createState() => _ShikiSearchDialogState();
}

class _ShikiSearchDialogState extends State<ShikiSearchDialog> {
  late final _q = TextEditingController(text: widget.title.title.trim());
  late bool _manga = _mangaKind(widget.title.str('kind'));
  List<ShikiItem>? _found;
  String? _error;
  bool _busy = false;

  // Filters stay while the app is open, apart for anime and manga.
  static ShikiFilter _animeF = const ShikiFilter();
  static ShikiFilter _mangaF = const ShikiFilter();
  ShikiFilter get _f => _manga ? _mangaF : _animeF;
  set _f(ShikiFilter f) => _manga ? _mangaF = f : _animeF = f;
  int _page = 1;
  bool _more = false;

  /// The title and its other names, to search by any of them.
  late final List<String> _names = [
    if (widget.title.title.trim().isNotEmpty) widget.title.title.trim(),
    for (final a in (widget.title.data['aliases'] as List?) ?? const [])
      if ('$a'.trim().isNotEmpty) '$a'.trim(),
  ];

  @override
  void initState() {
    super.initState();
    if (_q.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search();
      });
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// The words of the last search, to tell a match by another name.
  List<String> _words = const [];

  Future<void> _search({bool next = false}) async {
    final q = _q.text.trim();
    if (q.isEmpty && !_f.active) return;
    _page = next ? _page + 1 : 1;
    _words = [
      for (final w
          in q.toLowerCase().replaceAll('ё', 'е').split(RegExp(r'\s+')))
        if (w.length > 2) w,
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    final services = context.services;
    try {
      final json = await shikiFetch(
        services,
        shikiFindUrl(q, _f, manga: _manga, page: _page),
      );
      final got = parseShikiList(json, manga: _manga);
      _found = next ? [...?_found, ...got] : got;
      _more = got.length >= 30;
    } catch (e) {
      if (!next) _found = null;
      _error = shikiErrorText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Scaffold(
      appBar: AppBar(title: const Text('Найти на Shikimori')),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Kind and filters on one line: room for the results.
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  key: const Key('shikiAnime'),
                  label: const Text('Аниме'),
                  selected: !_manga,
                  onSelected: (_) {
                    setState(() => _manga = false);
                    _search();
                  },
                ),
                ChoiceChip(
                  key: const Key('shikiManga'),
                  label: const Text('Манга, ранобэ'),
                  selected: _manga,
                  onSelected: (_) {
                    setState(() => _manga = true);
                    _search();
                  },
                ),
                TextButton.icon(
                  key: const Key('shikiFilters'),
                  icon: Icon(
                    Icons.tune,
                    color: _f.active ? context.accent : null,
                  ),
                  label: Text(_f.active ? 'Фильтры · ${_f.count}' : 'Фильтры'),
                  onPressed: _editFilter,
                ),
                if (_f.active)
                  IconButton(
                    key: const Key('shikiFiltersClear'),
                    tooltip: 'Сбросить фильтры',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      setState(() => _f = ShikiFilter(order: _f.order));
                      _search();
                    },
                  ),
              ],
            ),
            if (_f.active)
              Text(
                shikiFilterText(_f, manga: _manga),
                key: const Key('shikiFilterText'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            TextField(
              key: const Key('shikiQuery'),
              controller: _q,
              autofocus: _q.text.isEmpty,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _f.active
                    ? 'Название — можно пусто, ищет по фильтрам'
                    : 'Название (можно по-английски или по-японски)',
                suffixIcon: IconButton(
                  key: const Key('shikiSearch'),
                  icon: const Icon(Icons.search),
                  onPressed: _search,
                ),
              ),
              onSubmitted: (_) => _search(),
            ),
            // The note's other names: one tap searches by each.
            if (_names.length > 1)
              SizedBox(
                height: 40,
                child: ListView(
                  key: const Key('shikiNames'),
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final n in _names)
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 4),
                        child: ActionChip(
                          label: Text(n),
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _q.text = n;
                            _search();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        key: const Key('shikiError'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : found == null
                  ? const SizedBox.shrink()
                  : found.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не нашлось',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final i in found) _tile(i),
                        if (_more)
                          TextButton(
                            key: const Key('shikiMore'),
                            onPressed: () => _search(next: true),
                            child: const Text('Показать ещё'),
                          ),
                      ],
                    ),
            ),
            if (MediaQuery.viewInsetsOf(context).bottom == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  'В интернет уходит только текст поиска и фильтры.',
                  style: TextStyle(color: NColors.textDim, fontSize: 11),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _editFilter() async {
    final f = await showModalBottomSheet<ShikiFilter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ShikiFilterSheet(initial: _f, manga: _manga),
    );
    if (f == null || !mounted) return;
    setState(() => _f = f);
    _search();
  }

  Widget _tile(ShikiItem i) {
    final sub = [
      shikiKindLabel(i),
      if (i.year > 0) '${i.year}',
      if (i.score > 0) '★ ${i.score.toStringAsFixed(1)}',
      if (i.count > 0) '${i.count} ${i.ref.manga ? 'гл.' : 'эп.'}',
      if (i.russian.isNotEmpty && i.name.isNotEmpty) i.name,
    ].join(' · ');
    // Found by a name it is not shown under (a release or English name):
    // say so, or «Жозе, тигр и рыба» for «Её заветное желание» looks wrong.
    final shown = '${i.russian} ${i.name}'.toLowerCase().replaceAll('ё', 'е');
    final byOther = _words.isNotEmpty && !_words.any((w) => shown.contains(w));
    return ListTile(
      key: Key('shikiResult_${i.ref.id}'),
      contentPadding: EdgeInsets.zero,
      leading: ShikiPoster(url: i.image),
      title: Text(i.title),
      subtitle: Text(
        byOther ? '$sub\nнашлось по другому названию' : sub,
        maxLines: byOther ? 3 : 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => Navigator.pop(context, i),
    );
  }
}

/// "Романтика, Комедия · без: Драма · Сериал · 2020–2024 · от 7".
String shikiFilterText(ShikiFilter f, {bool manga = false}) {
  final genres = manga ? shikiMangaGenres : shikiAnimeGenres;
  final kinds = manga ? shikiMangaKinds : shikiAnimeKinds;
  return [
    if (f.genres.isNotEmpty) f.genres.map((g) => genres[g] ?? '$g').join(', '),
    if (f.notGenres.isNotEmpty)
      'без: ${f.notGenres.map((g) => genres[g] ?? '$g').join(', ')}',
    if (f.kinds.isNotEmpty) f.kinds.map((k) => kinds[k] ?? k).join(', '),
    if (f.from > 0 && f.to > 0)
      f.from == f.to ? '${f.from}' : '${f.from}–${f.to}'
    else if (f.from > 0)
      'с ${f.from}'
    else if (f.to > 0)
      'до ${f.to}',
    if (f.status.isNotEmpty) shikiStatuses[f.status] ?? f.status,
    if (f.score > 0) 'оценка от ${f.score}',
  ].join(' · ');
}

/// Filters for a Shikimori search: a genre tap takes it in, a second
/// leaves it out, a third clears it.
class ShikiFilterSheet extends StatefulWidget {
  final ShikiFilter initial;
  final bool manga;
  const ShikiFilterSheet({
    super.key,
    required this.initial,
    this.manga = false,
  });

  @override
  State<ShikiFilterSheet> createState() => _ShikiFilterSheetState();
}

class _ShikiFilterSheetState extends State<ShikiFilterSheet> {
  late ShikiFilter _f = widget.initial;
  late final _from = TextEditingController(
    text: _f.from > 0 ? '${_f.from}' : '',
  );
  late final _to = TextEditingController(text: _f.to > 0 ? '${_f.to}' : '');

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _genre(int g) => setState(() {
    final inn = {..._f.genres}, out = {..._f.notGenres};
    if (inn.remove(g)) {
      out.add(g);
    } else if (!out.remove(g)) {
      inn.add(g);
    }
    _f = _f.copyWith(genres: inn, notGenres: out);
  });

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(t, style: TextStyle(color: NColors.textDim)),
  );

  @override
  Widget build(BuildContext context) {
    final genres = widget.manga ? shikiMangaGenres : shikiAnimeGenres;
    final kinds = widget.manga ? shikiMangaKinds : shikiAnimeKinds;
    final sorted = genres.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  _label('Жанры · нажать — есть, ещё раз — без этого жанра'),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final g in sorted)
                        FilterChip(
                          key: Key('shikiGenre_${g.key}'),
                          label: Text(
                            _f.notGenres.contains(g.key)
                                ? 'без: ${g.value}'
                                : g.value,
                          ),
                          selected:
                              _f.genres.contains(g.key) ||
                              _f.notGenres.contains(g.key),
                          avatar: _f.notGenres.contains(g.key)
                              ? const Icon(Icons.block, size: 16)
                              : null,
                          showCheckmark: _f.genres.contains(g.key),
                          selectedColor: _f.notGenres.contains(g.key)
                              ? NColors.danger.withValues(alpha: 0.35)
                              : null,
                          onSelected: (_) => _genre(g.key),
                        ),
                    ],
                  ),
                  _label('Тип'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final k in kinds.entries)
                        FilterChip(
                          key: Key('shikiKind_${k.key}'),
                          label: Text(k.value),
                          selected: _f.kinds.contains(k.key),
                          onSelected: (v) => setState(
                            () => _f = _f.copyWith(
                              kinds: v
                                  ? {..._f.kinds, k.key}
                                  : ({..._f.kinds}..remove(k.key)),
                            ),
                          ),
                        ),
                    ],
                  ),
                  _label('Годы выхода'),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('shikiFrom'),
                          controller: _from,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(hintText: 'с'),
                          onChanged: (v) => _f = _f.copyWith(
                            from: int.tryParse(v.trim()) ?? 0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextField(
                          key: const Key('shikiTo'),
                          controller: _to,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(hintText: 'по'),
                          onChanged: (v) =>
                              _f = _f.copyWith(to: int.tryParse(v.trim()) ?? 0),
                        ),
                      ),
                    ],
                  ),
                  _label('Статус'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final st in {'': 'Любой', ...shikiStatuses}.entries)
                        ChoiceChip(
                          key: Key('shikiStatus_${st.key}'),
                          label: Text(st.value),
                          selected: _f.status == st.key,
                          onSelected: (_) =>
                              setState(() => _f = _f.copyWith(status: st.key)),
                        ),
                    ],
                  ),
                  _label('Оценка на Shikimori'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final sc in const [0, 6, 7, 8, 9])
                        ChoiceChip(
                          key: Key('shikiScore_$sc'),
                          label: Text(sc == 0 ? 'Любая' : 'от $sc'),
                          selected: _f.score == sc,
                          onSelected: (_) =>
                              setState(() => _f = _f.copyWith(score: sc)),
                        ),
                    ],
                  ),
                  _label('Сначала'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final o in shikiOrders.entries)
                        ChoiceChip(
                          key: Key('shikiOrder_${o.key}'),
                          label: Text(o.value),
                          selected: _f.order == o.key,
                          onSelected: (_) =>
                              setState(() => _f = _f.copyWith(order: o.key)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('shikiFilterReset'),
                    onPressed: () => setState(() {
                      _f = const ShikiFilter();
                      _from.clear();
                      _to.clear();
                    }),
                    child: const Text('Сбросить'),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('shikiFilterApply'),
                    onPressed: () => Navigator.pop(context, _f),
                    child: const Text('Показать'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ShikiPoster extends StatelessWidget {
  final String? url;
  const ShikiPoster({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    const box = SizedBox(
      width: 40,
      height: 56,
      child: Icon(Icons.movie_outlined),
    );
    final u = url;
    if (u == null) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: NetImage(
        shikiSized(u)!,
        width: 40,
        height: 56,
        fit: BoxFit.cover,
        fallback: box,
      ),
    );
  }
}

// --------------------------------------------------------------- loading

/// What was loaded about the chosen title.
class ShikiBundle {
  final ShikiDetails details;

  /// Anime of the franchise in order; empty when it is a single title.
  final List<ShikiItem> franchise;
  final List<ShikiCharacter> characters;

  /// Characters of each franchise entry, loaded when it gets checked.
  final Map<int, List<ShikiCharacter>> roles;

  /// Franchise entries that look like another title (another film linked
  /// only by an advert or a cameo): listed apart, not ticked.
  final Set<int> apart;

  /// The main story by Shikimori's links ([shikiStoryIds]); null: by kind.
  final Set<int>? story;

  /// The franchise did not come (no internet, Shikimori busy): the screen
  /// says so and offers to try again, rather than showing no parts.
  final bool franchiseFailed;
  ShikiBundle(
    this.details,
    this.franchise,
    this.characters, {
    this.apart = const {},
    this.story,
    this.franchiseFailed = false,
  }) : roles = {details.item.ref.id: characters};

  /// The same bundle with the franchise loaded again; characters already
  /// loaded stay.
  ShikiBundle withFranchise(ShikiFranchise f) => ShikiBundle(
    details,
    f.items.length > 1 ? f.items : const [],
    characters,
    apart: f.apart,
    story: f.story,
  )..roles.addAll(roles);

  /// A season or film of the main story, not an extra.
  bool isMain(ShikiItem f) =>
      !f.announced &&
      !shikiRecap(f) &&
      (story?.contains(f.ref.id) ?? shikiMainPart(f));

  /// The entries whose characters are wanted: the checked parts, or the
  /// title found when none is checked.
  List<int> rolesFor(Set<int> parts) {
    final ids = [
      for (final f in franchise)
        if (parts.contains(f.ref.id)) f.ref.id,
    ];
    return ids.isEmpty ? [details.item.ref.id] : ids;
  }

  /// Characters of the checked parts together, each once: main when main
  /// in any of them.
  List<ShikiCharacter> charactersFor(Set<int> parts) {
    final out = <int, ShikiCharacter>{};
    for (final id in rolesFor(parts)) {
      for (final c in roles[id] ?? const <ShikiCharacter>[]) {
        final had = out[c.id];
        if (had == null) {
          out[c.id] = c;
        } else if (c.main && !had.main) {
          out[c.id] = ShikiCharacter(
            id: c.id,
            name: c.name,
            russian: c.russian,
            main: true,
            image: had.image ?? c.image,
          );
        }
      }
    }
    return out.values.toList();
  }

  /// Not loaded yet for the checked parts.
  bool rolesMissing(Set<int> parts) =>
      rolesFor(parts).any((id) => !roles.containsKey(id));

  /// Loads the characters of the checked parts that are not here yet.
  Future<void> loadRoles(PlatformServices s, Set<int> parts) async {
    for (final id in rolesFor(parts)) {
      if (roles.containsKey(id) || shikiStopped) continue;
      try {
        await Future.delayed(shikiPause);
        roles[id] = parseShikiRoles(
          await shikiFetch(s, shikiRolesUrl(ShikiRef(id))),
        );
      } catch (_) {
        roles[id] = const [];
      }
    }
  }
}

Future<ShikiBundle?> loadShiki(PlatformServices s, ShikiItem item) async {
  final details = ShikiDetails.fromJson(
    await shikiFetch(s, shikiItemUrl(item.ref)),
    manga: item.ref.manga,
  );
  if (details == null || shikiStopped) return null;
  var franchise = const ShikiFranchise([], {}, null);
  var failed = false;
  if (!item.ref.manga) {
    try {
      franchise = await loadShikiFranchise(s, item.ref);
    } catch (_) {
      failed = true;
    }
  }
  if (shikiStopped) return null;
  var chars = <ShikiCharacter>[];
  try {
    await Future.delayed(shikiPause);
    chars = parseShikiRoles(await shikiFetch(s, shikiRolesUrl(item.ref)));
  } catch (_) {}
  return ShikiBundle(
    details,
    franchise.items.length > 1 ? franchise.items : const [],
    chars,
    apart: franchise.apart,
    story: franchise.story,
    franchiseFailed: failed,
  );
}

/// An anime's franchise: its entries in order, those linked only by an
/// advert or a cameo, and the main story.
class ShikiFranchise {
  final List<ShikiItem> items;
  final Set<int> apart;
  final Set<int>? story;
  const ShikiFranchise(this.items, this.apart, this.story);
}

/// Throws when the franchise itself did not come; missing episode counts
/// only leave the entries as they are.
Future<ShikiFranchise> loadShikiFranchise(
  PlatformServices s,
  ShikiRef ref,
) async {
  await Future.delayed(shikiPause);
  final json = await shikiFetch(s, shikiFranchiseUrl(ref));
  var franchise = parseShikiFranchise(json)
      .where((f) => f.kind != 'music')
      .toList();
  final apart = shikiApartIds(json, ref.id);
  final story = shikiStoryIds(json, ref.id);
  // The franchise has no episode counts or status: ask for them at once.
  if (franchise.length > 1) {
    try {
      final info = <int, ShikiItem>{};
      for (var i = 0; i < franchise.length; i += 50) {
        if (shikiStopped) break;
        await Future.delayed(shikiPause);
        final ids = franchise.skip(i).take(50).map((f) => f.ref.id);
        for (final x in parseShikiList(
          await shikiFetch(s, shikiAnimesUrl(ids)),
        )) {
          info[x.ref.id] = x;
        }
      }
      franchise = [
        for (final f in franchise)
          if (info[f.ref.id] case final x?) f.withInfo(x) else f,
      ].where((f) => f.kind != 'music').toList();
    } catch (_) {}
  }
  return ShikiFranchise(franchise, apart, story);
}

// --------------------------------------------------------------- options

/// Which parts get posters at a fill.
enum PartPics {
  all('Всем'),
  main('Без допов'),
  first('Первому сезону'),
  none('Никому');

  final String label;
  const PartPics(this.label);

  /// The ids of [parts] that get one. A title of one part shows its poster
  /// there anyway.
  Set<String> of(List<TitlePart> parts) {
    if (parts.length < 2) return {for (final p in parts) p.id};
    final story = parts.where((p) => !p.extra);
    return switch (this) {
      all => {for (final p in parts) p.id},
      main => {for (final p in story) p.id},
      first => {
        (story.where((p) => p.kind == 'Сезон').firstOrNull ??
                story.firstOrNull ??
                parts.first)
            .id,
      },
      none => {},
    };
  }
}

class ShikiOptions {
  bool info = true;
  bool name = false;
  bool text = false;
  bool poster = false;

  /// Which seasons / films get their own poster.
  PartPics partPics = PartPics.all;

  /// Found, but they belong to another title (shown via its franchise).
  final elsewhere = <String>[];
  bool main = true;
  bool supporting = false;

  /// How many supporting characters: the first N (0 = all) as Shikimori
  /// lists them, unless picked one by one ([pickedSupporting]).
  int supportingLimit = 40;
  Set<int>? pickedSupporting;

  /// The supporting characters that will be loaded, from all of them.
  List<ShikiCharacter> supportingOf(List<ShikiCharacter> rest) {
    final picked = pickedSupporting;
    if (picked != null) {
      return [
        for (final c in rest)
          if (picked.contains(c.id)) c,
      ];
    }
    return supportingLimit > 0 ? rest.take(supportingLimit).toList() : rest;
  }

  bool charPhotos = true;

  /// Who gets the details (description, names, voice): 'none', 'main' or
  /// 'all' of those loaded. One request per character.
  String charDetails = 'main';
  bool charText = true;
  bool charNames = true;
  bool charSeyu = true;
  bool charRels = true;

  /// Gender, age, birthday, height… for everyone loaded: from AniList (all
  /// at once, a request per 50) and from the descriptions.
  bool charFacts = true;

  /// OVA and specials, announcements: ticked for a note without parts.
  bool extras = false;
  bool soon = false;

  /// The ticks that become your defaults next time.
  Map<String, Object> get defaults => {
    'info': info,
    'extras': extras,
    'soon': soon,
    'partPics': partPics.name,
    'main': main,
    'supporting': supporting,
    'supportingLimit': supportingLimit,
    'charPhotos': charPhotos,
    'charDetails': charDetails,
    'charText': charText,
    'charNames': charNames,
    'charSeyu': charSeyu,
    'charRels': charRels,
    'charFacts': charFacts,
  };

  void useDefaults(Map<String, Object> d) {
    bool b(String k, bool v) => d[k] is bool ? d[k] as bool : v;
    info = b('info', info);
    extras = b('extras', extras);
    soon = b('soon', soon);
    partPics =
        PartPics.values.where((x) => x.name == d['partPics']).firstOrNull ??
        partPics;
    main = b('main', main);
    supporting = b('supporting', supporting);
    if (d['supportingLimit'] case final num n) supportingLimit = n.toInt();
    charPhotos = b('charPhotos', charPhotos);
    if (d['charDetails'] case final String v
        when const {'none', 'main', 'all'}.contains(v)) {
      charDetails = v;
    }
    charText = b('charText', charText);
    charNames = b('charNames', charNames);
    charSeyu = b('charSeyu', charSeyu);
    charRels = b('charRels', charRels);
    charFacts = b('charFacts', charFacts);
  }

  /// Franchise entries to make parts of (ids); empty = no parts.
  Set<int> parts = {};

  /// Franchise entries already in the note: entry id → the part's id.
  Map<int, String> have = {};
}

/// Which franchise entries the title's parts already are: by their link
/// to Shikimori, else (parts made by hand) by kind, and among those by the
/// same number of episodes and year, else in order. Entry id → part id.
Map<int, String> shikiPartsInNote(List<TitlePart> parts, List<ShikiItem> all) {
  final out = <int, String>{};
  final used = <String>{};
  for (final f in all) {
    for (final p in parts) {
      if (p.src.isNotEmpty && p.src == f.ref.key && used.add(p.id)) {
        out[f.ref.id] = p.id;
        break;
      }
    }
  }
  for (final p in parts) {
    if (p.src.isNotEmpty || used.contains(p.id)) continue;
    final free = [
      for (final f in all)
        if (!out.containsKey(f.ref.id) &&
            !f.announced &&
            (shikiPartKind(f.kind) == p.kind ||
                shikiPartKind(f.kind, main: true) == p.kind))
          f,
    ];
    if (free.isEmpty) continue;
    final y = int.tryParse(p.year) ?? 0;
    final f =
        free.where((f) => f.episodes == p.count && f.year == y).firstOrNull ??
        free.where((f) => p.count > 0 && f.episodes == p.count).firstOrNull ??
        free.where((f) => y > 0 && f.year == y).firstOrNull ??
        free.first;
    out[f.ref.id] = p.id;
    used.add(p.id);
  }
  return out;
}

/// One screen: what will be added, who is already in the notebook, and —
/// when the same title is already there — that it is filled instead.
/// Pops (options, the title to fill).
class ShikiOptionsDialog extends StatefulWidget {
  final Node title;
  final ShikiBundle bundle;
  final List<Node> twins;

  /// The same work made otherwise: the anime of this manga.
  final List<Node> others;
  const ShikiOptionsDialog({
    super.key,
    required this.title,
    required this.bundle,
    this.twins = const [],
    this.others = const [],
  });

  @override
  State<ShikiOptionsDialog> createState() => _ShikiOptionsDialogState();
}

class _ShikiOptionsDialogState extends State<ShikiOptionsDialog> {
  final _o = ShikiOptions();
  late Node _target = widget.twins.firstOrNull ?? widget.title;
  late ShikiBundle _bundle = widget.bundle;
  bool _allParts = false;

  /// Apart entries (advert, cameo) are shown when asked.
  bool _showApart = false;

  /// The franchise is being loaded again.
  bool _partsBusy = false;
  bool _partsFailedAgain = false;

  Future<void> _retryParts() async {
    setState(() => _partsBusy = true);
    final services = context.services;
    try {
      final f = await loadShikiFranchise(services, _bundle.details.item.ref);
      if (!mounted) return;
      setState(() {
        _bundle = _bundle.withFranchise(f);
        _partsFailedAgain = false;
        _reset();
      });
    } catch (_) {
      _partsFailedAgain = true;
    }
    if (mounted) setState(() => _partsBusy = false);
  }

  /// Characters of newly checked parts are being loaded.
  bool _rolesBusy = false;

  bool _main(ShikiItem f) => _bundle.isMain(f);

  /// Loads the characters of the checked parts (the list follows them).
  Future<void> _syncRoles() async {
    if (_rolesBusy) return;
    setState(() => _rolesBusy = true);
    final services = context.services;
    while (_bundle.rolesMissing(_o.parts) && !shikiStopped) {
      await _bundle.loadRoles(services, {..._o.parts});
      if (!mounted) return;
    }
    if (mounted) setState(() => _rolesBusy = false);
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _o.useDefaults(context.vault.settings.shikiDefaults);
    _reset();
  }

  /// Defaults for the title being filled.
  void _reset() {
    final t = _target;
    _o.name = t.title.trim().isEmpty;
    _o.text = t.text.trim().isEmpty;
    // No picture yet, or only Shikimori's small one: a better one is due.
    final cur = t.str('photoId');
    _o.poster =
        !t.attachments.any((a) => a.kind == AttachmentKind.image) ||
        (cur.isNotEmpty && shikiPicBig(t, cur, 'Постер') == false);
    // What is in the note stays (and is brought up to date); nothing new
    // is ticked then — what to add is up to you. A note without parts
    // gets the seasons and films; OVA, specials and collabs when asked.
    _o.have = shikiPartsInNote(t.titleParts, _bundle.franchise);
    _o.parts = {
      ..._o.have.keys,
      if (!t.hasParts)
        for (final f in _bundle.franchise)
          if (!_bundle.apart.contains(f.ref.id) &&
              !partsGone(t).contains(f.ref.key) &&
              (f.announced ? _o.soon : _main(f) || _o.extras))
            f.ref.id,
    };
  }

  Widget _check(
    String key,
    String label,
    bool v,
    void Function(bool) set, {
    String? sub,
    Widget? trailing,
    Widget? below,
  }) => InkWell(
    key: Key(key),
    onTap: () => setState(() => set(!v)),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            v ? Icons.check_box : Icons.check_box_outline_blank,
            color: v ? context.accent : NColors.textDim,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 15)),
                if (sub != null && sub.isNotEmpty)
                  Text(
                    sub,
                    style: TextStyle(color: NColors.textDim, fontSize: 12.5),
                  ),
                ?below,
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    decoration: BoxDecoration(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  /// Characters of this title already in the notebook (by name or id).
  List<String> _known(Iterable<ShikiCharacter> list) {
    final names = <String>{};
    for (final n in context.vault.everyNote) {
      if (n.data['template'] != 'character') continue;
      names.add(n.title.trim().toLowerCase());
      for (final a in (n.data['aliases'] as List?) ?? const []) {
        names.add('$a'.toLowerCase());
      }
      if (n.data['shikiChar'] != null) names.add('#${n.data['shikiChar']}');
    }
    return [
      for (final c in list)
        if (names.contains('#${c.id}') ||
            names.contains(c.russian.toLowerCase()) ||
            names.contains(c.name.toLowerCase()))
          c.title.split(' ').first,
    ];
  }

  Widget _faces(List<ShikiCharacter> list) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        for (final c in list.take(7))
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: ClipOval(
              child: SizedBox(
                width: 32,
                height: 32,
                child: c.image == null
                    ? ColoredBox(
                        color: NColors.panelLight,
                        child: const Icon(Icons.person, size: 18),
                      )
                    : NetImage(
                        shikiSized(c.image)!,
                        fit: BoxFit.cover,
                        fallback: ColoredBox(
                          color: NColors.panelLight,
                          child: const Icon(Icons.person, size: 18),
                        ),
                      ),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final b = _bundle;
    final d = b.details;
    if (!_rolesBusy && b.rolesMissing(_o.parts)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncRoles();
      });
    }
    final all = b.charactersFor(_o.parts);
    final main = all.where((c) => c.main).toList();
    final rest = all.where((c) => !c.main).toList();
    bool ours(ShikiItem f) => !b.apart.contains(f.ref.id);
    final seasons = b.franchise.where((f) => ours(f) && _main(f)).toList();
    final extras = b.franchise
        .where((f) => ours(f) && !_main(f) && !f.announced)
        .toList();
    final soon = b.franchise.where((f) => ours(f) && f.announced).toList();
    final apart = b.franchise.where((f) => !ours(f)).toList();
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    final vault = context.vault;
    final knownMain = _known(main);
    final knownRest = _known(rest);
    // Seasons are counted in this title's own story only.
    final story = b.franchise.where(ours).toList();
    final groups = shikiSeasonGroups(story);
    final seasonNo = shikiSeasonNumbers(story);
    String label(ShikiItem f) {
      // Not in this title's own story (an advert, a cameo): no season
      // number of its own, its name says what it is.
      if (f.kind != 'tv' || seasonNo[f.ref.id] == null) {
        return shortPartName(f.title, [d.item.title, d.item.russian]);
      }
      final g = groups[f.ref.id];
      if (g == null) return '${seasonNo[f.ref.id]} сезон';
      return '${seasonNo[f.ref.id]} сезон · '
          '${g.name.isEmpty ? g.season : g.name}';
    }

    String names(List<ShikiItem> l) => l.map(label).join(' · ');
    final have = _o.have;
    String yours(ShikiItem f) {
      final p = _target.titleParts
          .where((p) => p.id == have[f.ref.id])
          .firstOrNull;
      return p == null ? '' : partLabel(_target, p);
    }

    final gone = partsGone(_target);
    String about(ShikiItem f) => [
      shikiKindLabel(f),
      if (f.year > 0) '${f.year}',
      if (shikiEpisodesLabel(f) case final e when e.isNotEmpty) e,
      if (gone.contains(f.ref.key) && !have.containsKey(f.ref.id))
        'вы удалили — отметьте, чтобы вернуть',
    ].join(' · ');
    Widget partRow(ShikiItem f) => have.containsKey(f.ref.id)
        // Already a part of the note: stays, can't be unticked.
        ? Padding(
            key: Key('shikiPart_${f.ref.id}'),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Icon(Icons.check_box, color: NColors.textDim),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label(f), style: const TextStyle(fontSize: 15)),
                      Text(
                        '${about(f)} · уже в заметке'
                        '${yours(f) == label(f) ? '' : ' («${yours(f)}»)'}',
                        style: dim,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        : _check(
            'shikiPart_${f.ref.id}',
            label(f),
            _o.parts.contains(f.ref.id),
            (v) => v ? _o.parts.add(f.ref.id) : _o.parts.remove(f.ref.id),
            sub: about(f),
            trailing: have.isEmpty
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      'новое',
                      style: TextStyle(
                        color: context.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
          );
    int eps(Iterable<ShikiItem> l) =>
        l.fold(0, (n, f) => n + (f.announced ? 0 : f.episodes));
    String epsText(int n) => n > 0 ? ' · $n эп.' : '';
    Widget group(String key, String title, List<ShikiItem> l) => _check(
      key,
      '$title — ${l.length}',
      l.every((f) => _o.parts.contains(f.ref.id)),
      (v) {
        for (final f in l) {
          v ? _o.parts.add(f.ref.id) : _o.parts.remove(f.ref.id);
        }
      },
      sub: '${names(l)}${epsText(eps(l))}',
    );
    final picked = [
      for (final f in b.franchise)
        if (_o.parts.contains(f.ref.id)) f,
    ];
    final added = [
      for (final f in picked)
        if (!have.containsKey(f.ref.id)) f,
    ];
    bool isNew(ShikiItem f) => !have.containsKey(f.ref.id);
    final newSeasons = seasons.where(isNew).toList();
    final newExtras = extras.where(isNew).toList();
    final newSoon = soon.where(isNew).toList();
    final newApart = apart.where(isNew).toList();
    final inNote = [
      for (final f in b.franchise)
        if (have.containsKey(f.ref.id)) f,
    ];
    final twin = _target.id != widget.title.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Заполнить из Shikimori')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 100),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 78,
                  height: 112,
                  child: d.item.image == null
                      ? ColoredBox(color: NColors.panel)
                      : NetImage(
                          shikiSized(d.item.image, size: 'preview')!,
                          fit: BoxFit.cover,
                          fallback: ColoredBox(color: NColors.panel),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.item.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        shikiKindLabel(d.item),
                        if (d.item.year > 0) '${d.item.year}',
                        if (d.item.count > 0)
                          '${d.item.count} ${d.item.ref.manga ? 'гл.' : 'эп.'}',
                        ...d.studios.take(1),
                      ].join(' · '),
                      style: dim,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.others.isNotEmpty)
            Padding(
              key: const Key('shikiOthers'),
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Ещё у вас есть: ${[for (final t in widget.others.take(3)) '«${t.displayTitle}»${t.str('kind').isEmpty ? '' : ' (${t.str('kind').toLowerCase()})'}'].join(', ')}. '
                'Это останется отдельной заметкой, а персонажи будут видны в обеих.',
                style: dim,
              ),
            ),
          if (widget.twins.isNotEmpty)
            Container(
              key: const Key('shikiTwinNote'),
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
              decoration: BoxDecoration(
                color: context.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: context.accent.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    twin
                        ? 'У тебя уже есть «${_target.displayTitle}» '
                              '(${vault.get(_target.parentId ?? '')?.displayTitle ?? 'Главная'}, '
                              'персонажей: ${vault.charactersOf(_target.id).length}). '
                              'Дополню его — второй не создаётся.'
                        : 'Заполню этот тайтл, хотя такой уже есть.',
                  ),
                  Wrap(
                    children: [
                      for (final t in widget.twins)
                        if (t.id != _target.id)
                          TextButton(
                            key: Key('shikiTwin_${t.id}'),
                            onPressed: () => setState(() {
                              _target = t;
                              _reset();
                            }),
                            child: Text('Дополнить «${t.displayTitle}»'),
                          ),
                      if (twin)
                        TextButton(
                          key: const Key('shikiKeepThis'),
                          onPressed: () => setState(() {
                            _target = widget.title;
                            _reset();
                          }),
                          child: const Text('Нет, заполнить новый'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          _card([
            _check(
              'shikiOptInfo',
              'Тип, год, жанры, студия',
              _o.info,
              (v) => _o.info = v,
              sub: d.genres.take(5).join(' · '),
            ),
            _check(
              'shikiOptName',
              'Название «${d.item.title}»',
              _o.name,
              (v) => _o.name = v,
              sub: _target.title.trim().isEmpty
                  ? null
                  : 'сейчас: «${_target.title.trim()}»',
            ),
            if (d.description.isNotEmpty)
              _check(
                'shikiOptText',
                'Описание',
                _o.text,
                (v) => _o.text = v,
                sub: _target.text.trim().isEmpty
                    ? null
                    : 'добавится в конец текста',
              ),
            if (d.item.image != null)
              _check(
                'shikiOptPoster',
                b.franchise.isEmpty ? 'Постер' : 'Главный постер',
                _o.poster,
                (v) => _o.poster = v,
              ),
          ]),
          if (b.franchise.isEmpty && b.franchiseFailed)
            _card([
              Padding(
                key: const Key('shikiPartsFailed'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _partsFailedAgain
                            ? 'Части снова не загрузились — проверьте '
                                  'интернет'
                            : 'Сезоны и фильмы не загрузились',
                      ),
                    ),
                    if (_partsBusy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      TextButton(
                        key: const Key('shikiPartsRetry'),
                        onPressed: _retryParts,
                        child: const Text('ПОВТОРИТЬ'),
                      ),
                  ],
                ),
              ),
            ]),
          if (b.franchise.isNotEmpty)
            _card([
              if (_allParts) ...[
                for (final (title, l) in [
                  ('Сезоны, фильмы, ТВ-спецвыпуски', seasons),
                  ('OVA, спешлы, реклама, промо', extras),
                  ('Анонсы — ещё не вышли', soon),
                  ('Похоже, другой тайтл (связан рекламой или камео)', apart),
                ])
                  if (l.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(title, style: dim),
                    ),
                    for (final f in l) partRow(f),
                  ],
              ] else ...[
                if (inNote.isNotEmpty)
                  Padding(
                    key: const Key('shikiHave'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.check_box, color: NColors.textDim),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Уже в заметке — ${inNote.length}',
                                style: const TextStyle(fontSize: 15),
                              ),
                              Text(
                                '${names(inNote)} · остаются, обновятся '
                                'число серий и год',
                                style: dim,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (inNote.isNotEmpty &&
                    newSeasons.isEmpty &&
                    newExtras.isEmpty &&
                    newSoon.isEmpty)
                  Padding(
                    key: const Key('shikiNothingNew'),
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Нового на Shikimori нет — всё уже в заметке',
                      style: dim,
                    ),
                  ),
                if (newSeasons.isNotEmpty)
                  group(
                    'shikiOptSeasons',
                    inNote.isEmpty
                        ? 'Основная история'
                        : 'Новое: сезоны, фильмы',
                    newSeasons,
                  ),
                if (newExtras.isNotEmpty)
                  group(
                    'shikiOptExtras',
                    inNote.isEmpty
                        ? 'OVA, спешлы, реклама'
                        : 'Новое: OVA, спешлы, реклама',
                    newExtras,
                  ),
                if (newSoon.isNotEmpty)
                  group(
                    'shikiOptSoon',
                    inNote.isEmpty ? 'Анонсы' : 'Новое: анонсы',
                    newSoon,
                  ),
                if (newApart.isNotEmpty) ...[
                  // Folded: mostly other titles; the list is there when
                  // one of them belongs here after all.
                  InkWell(
                    key: const Key('shikiApart'),
                    onTap: () => setState(() => _showApart = !_showApart),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Ещё ${newApart.length} связаны с ним только '
                              'рекламой или камео — скорее всего, другие '
                              'тайтлы',
                              style: dim,
                            ),
                          ),
                          Text(
                            _showApart ? 'скрыть' : 'показать',
                            style: TextStyle(
                              color: context.accent,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showApart || newApart.any(picked.contains))
                    for (final f in newApart) partRow(f),
                ],
              ],
              if (inNote.isNotEmpty)
                Container(
                  key: const Key('shikiPartsTotal'),
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    added.isEmpty
                        ? 'Новых частей не добавится · ваши ${inNote.length} '
                              'остаются'
                        : 'Добавится: ${names(added)}${epsText(eps(added))}'
                              ' · ваши ${inNote.length} остаются',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                )
              else if (picked.isNotEmpty)
                Container(
                  key: const Key('shikiPartsTotal'),
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Будет частей: ${picked.length}${epsText(eps(picked))}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('shikiPartsMore'),
                  onPressed: () => setState(() => _allParts = !_allParts),
                  child: Text(_allParts ? 'Свернуть' : 'Выбрать по одной'),
                ),
              ),
              if (inNote.length + added.length > 1 || picked.length > 1) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: Text('Постеры сезонам и фильмам', style: dim),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final w in PartPics.values)
                      ChoiceChip(
                        key: Key('shikiPartPics_${w.name}'),
                        label: Text(w.label),
                        selected: _o.partPics == w,
                        onSelected: (_) => setState(() => _o.partPics = w),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 8),
                  child: Text(
                    'Что уже стоит — остаётся. Выбор запомнится.',
                    style: dim,
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Оценки серий и что уже просмотрено — сохранятся.',
                  style: dim,
                ),
              ),
            ]),
          if (all.isNotEmpty || _rolesBusy)
            _card([
              if (_rolesBusy)
                Padding(
                  key: const Key('shikiRolesBusy'),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Персонажи отмеченных частей…', style: dim),
                      ),
                    ],
                  ),
                ),
              if (main.isNotEmpty)
                _check(
                  'shikiOptMain',
                  'Главные герои — ${main.length}',
                  _o.main,
                  (v) => _o.main = v,
                  below: _faces(main),
                  sub: knownMain.isEmpty
                      ? null
                      : 'уже есть: ${knownMain.take(4).join(', ')}'
                            '${knownMain.length > 4 ? '…' : ''} — без копий',
                ),
              if (rest.isNotEmpty)
                _check(
                  'shikiOptSupporting',
                  'Второстепенные — '
                      '${_o.supportingOf(rest).length < rest.length ? '${_o.supportingOf(rest).length} из ${rest.length}' : rest.length}',
                  _o.supporting,
                  (v) => _o.supporting = v,
                  below: _faces(
                    _o.supportingOf(rest).isEmpty
                        ? rest
                        : _o.supportingOf(rest),
                  ),
                  sub: knownRest.isEmpty
                      ? null
                      : 'уже есть: ${knownRest.length}',
                ),
              if (rest.isNotEmpty && _o.supporting)
                Padding(
                  padding: const EdgeInsets.only(left: 36, bottom: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (n, label) in [
                        if (rest.length > 40) (40, '40'),
                        if (rest.length > 100) (100, '100'),
                        (0, 'Все'),
                      ])
                        ChoiceChip(
                          key: Key('shikiSupLimit_$n'),
                          label: Text(label),
                          selected:
                              _o.pickedSupporting == null &&
                              (_o.supportingLimit == n ||
                                  (n == 0 &&
                                      _o.supportingLimit >= rest.length)),
                          onSelected: (_) => setState(() {
                            _o.pickedSupporting = null;
                            _o.supportingLimit = n;
                          }),
                        ),
                      ActionChip(
                        key: const Key('shikiSupPick'),
                        avatar: const Icon(Icons.checklist, size: 18),
                        label: Text(
                          _o.pickedSupporting == null
                              ? 'Выбрать по одному'
                              : 'Выбрано: ${_o.pickedSupporting!.length}',
                        ),
                        onPressed: () async {
                          final r = await pickShikiCharacters(
                            context,
                            rest,
                            {for (final c in _o.supportingOf(rest)) c.id},
                            known: {
                              for (final c in rest)
                                if (_known([c]).isNotEmpty) c.id,
                            },
                          );
                          if (r != null) {
                            setState(() => _o.pickedSupporting = r);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              _check(
                'shikiOptCharPhotos',
                'С фото',
                _o.charPhotos,
                (v) => _o.charPhotos = v,
              ),
              _check(
                'shikiOptCharFacts',
                'Анкета всем: пол, возраст, день рождения, рост — '
                    'из AniList и описаний (быстро)',
                _o.charFacts,
                (v) => _o.charFacts = v,
              ),
              const Divider(height: 8),
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Text('Подробно о персонажах', style: dim),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final (k, label) in const [
                    ('none', 'Никому'),
                    ('main', 'Главным'),
                    ('all', 'Всем'),
                  ])
                    ChoiceChip(
                      key: Key('shikiDetails_$k'),
                      label: Text(label),
                      selected: _o.charDetails == k,
                      onSelected: (_) => setState(() => _o.charDetails = k),
                    ),
                ],
              ),
              if (_o.charDetails != 'none') ...[
                _check(
                  'shikiOptCharText',
                  'Описание',
                  _o.charText,
                  (v) => _o.charText = v,
                ),
                _check(
                  'shikiOptCharNames',
                  'Другие имена и имя в оригинале',
                  _o.charNames,
                  (v) => _o.charNames = v,
                ),
                _check(
                  'shikiOptCharSeyu',
                  'Сэйю (кто озвучивает)',
                  _o.charSeyu,
                  (v) => _o.charSeyu = v,
                ),
                _check(
                  'shikiOptCharRels',
                  'Связи между ними (семья, друзья, учителя…) — из описаний',
                  _o.charRels,
                  (v) => _o.charRels = v,
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Для уже добавленных — только чего не хватает, '
                    'написанное не меняется. На каждого — отдельный запрос, '
                    'это дольше.',
                    style: dim,
                  ),
                ),
              ],
            ]),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: FilledButton(
            key: const Key('shikiApply'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: () {
              // Your ticks are the defaults next time: extras and
              // announcements too, when there were any to tick.
              final b = _bundle;
              bool all(bool Function(ShikiItem) want) {
                final l = [
                  for (final f in b.franchise)
                    if (!b.apart.contains(f.ref.id) && want(f)) f,
                ];
                return l.isNotEmpty &&
                    l.every((f) => _o.parts.contains(f.ref.id));
              }

              if (b.franchise.any((f) => !f.announced && !_main(f))) {
                _o.extras = all((f) => !f.announced && !_main(f));
              }
              if (b.franchise.any((f) => f.announced)) {
                _o.soon = all((f) => f.announced);
              }
              final app = context.app;
              final d = _o.defaults;
              final was = app.vault.settings.shikiDefaults;
              if (d.length != was.length ||
                  d.entries.any((e) => was[e.key] != e.value)) {
                app.updateSettings(
                  app.vault.settings.copyWith(shikiDefaults: d),
                );
              }
              Navigator.pop(context, (_o, _target));
            },
            child: Text(twin ? 'Дополнить' : 'Заполнить'),
          ),
        ),
      ),
    );
  }
}

/// Supporting characters one by one: a list with checks and a search.
/// Pops the chosen ids, null when closed.
Future<Set<int>?> pickShikiCharacters(
  BuildContext context,
  List<ShikiCharacter> all,
  Set<int> chosen, {
  Set<int> known = const {},
}) => Navigator.push<Set<int>>(
  context,
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _CharPicker(all: all, chosen: chosen, known: known),
  ),
);

class _CharPicker extends StatefulWidget {
  final List<ShikiCharacter> all;
  final Set<int> chosen;
  final Set<int> known;
  const _CharPicker({
    required this.all,
    required this.chosen,
    required this.known,
  });

  @override
  State<_CharPicker> createState() => _CharPickerState();
}

class _CharPickerState extends State<_CharPicker> {
  late final Set<int> _on = {...widget.chosen};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final c in widget.all)
        if (q.isEmpty ||
            c.russian.toLowerCase().contains(q) ||
            c.name.toLowerCase().contains(q))
          c,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text('Выбрано ${_on.length} из ${widget.all.length}'),
        actions: [
          TextButton(
            key: const Key('charPickDone'),
            onPressed: () => Navigator.pop(context, _on),
            child: const Text('ГОТОВО'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: TextField(
              key: const Key('charPickSearch'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Имя',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Row(
            children: [
              TextButton(
                key: const Key('charPickAll'),
                onPressed: () =>
                    setState(() => _on.addAll(shown.map((c) => c.id))),
                child: const Text('Отметить все'),
              ),
              TextButton(
                key: const Key('charPickNone'),
                onPressed: () =>
                    setState(() => _on.removeAll(shown.map((c) => c.id))),
                child: const Text('Снять все'),
              ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final c = shown[i];
                return CheckboxListTile(
                  key: Key('charPick_${c.id}'),
                  value: _on.contains(c.id),
                  onChanged: (v) => setState(
                    () => v == true ? _on.add(c.id) : _on.remove(c.id),
                  ),
                  secondary: ClipOval(
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: c.image == null
                          ? const Icon(Icons.person)
                          : NetImage(
                              shikiSized(c.image)!,
                              fit: BoxFit.cover,
                              fallback: const Icon(Icons.person),
                            ),
                    ),
                  ),
                  title: Text(c.title),
                  subtitle: widget.known.contains(c.id)
                      ? const Text('уже есть — без копии')
                      : (c.russian.isNotEmpty && c.name.isNotEmpty
                            ? Text(c.name)
                            : null),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- apply

class ShikiReport {
  bool stopped = false;
  int detailed = 0;
  int relations = 0;
  int parts = 0;
  int created = 0;
  int linked = 0;
  bool poster = false;

  /// Pictures that did not come.
  int picturesMissed = 0;

  /// Posters that did not come, with why: label → «у TMDB нет постера».
  final postersMissed = <String, String>{};

  /// Filled in characters' «Анкета», sections and appearances.
  final facts = FactsCount();

  /// Posters (title, parts) that came only small (~225 px): Shikimori had
  /// no big one or the line cut it, and AniList did not help either.
  int smallPics = 0;

  /// New posters waiting for a yes beside the ones they would replace.
  int offered = 0;

  /// Found, but they belong to another title (shown via its franchise).
  final elsewhere = <String>[];

  String get summary {
    final bits = [
      if (parts > 0) 'частей: $parts',
      if (created > 0) 'новых персонажей: $created',
      if (linked > 0) 'привязано существующих: $linked',
      if (detailed > 0) 'с подробностями: $detailed',
      if (relations > 0) 'связей: $relations',
      ...facts.bits,
      if (elsewhere.isNotEmpty)
        'уже у другого тайтла: ${elsewhere.take(3).join(', ')}'
            '${elsewhere.length > 3 ? '…' : ''}',
    ];
    if (smallPics > 0) bits.add('маленьких постеров: $smallPics');
    if (offered > 0) bits.add('новых постеров на проверку: $offered');
    if (picturesMissed > 0) {
      final why = postersMissed.entries
          .take(3)
          .map(
            (e) =>
                '${e.key} — '
                '${e.value.isEmpty ? 'не пришла' : e.value}',
          );
      bits.add(
        'не дошло картинок: $picturesMissed'
        '${why.isEmpty ? '' : ' (${why.join('; ')}'
                  '${postersMissed.length > 3 ? '; …' : ''})'}',
      );
    }
    return bits.isEmpty
        ? 'Заполнено из Shikimori'
        : 'Заполнено из Shikimori — ${bits.join(', ')}';
  }
}

/// The part the title is about when the one found is not checked: the
/// first checked season or film (its details), else null.
Future<ShikiDetails?> shikiLeadDetails(
  PlatformServices s,
  ShikiBundle b,
  ShikiOptions o,
) async {
  final chosen = [
    for (final f in b.franchise)
      if (o.parts.contains(f.ref.id)) f,
  ];
  if (chosen.isEmpty || chosen.any((f) => f.ref == b.details.item.ref)) {
    return null;
  }
  final lead = chosen.where(b.isMain).firstOrNull ?? chosen.first;
  if (shikiStopped) return null;
  try {
    await Future.delayed(shikiPause);
    return ShikiDetails.fromJson(
      await shikiFetch(s, shikiItemUrl(lead.ref)),
      manga: lead.ref.manga,
    );
  } catch (_) {
    return null;
  }
}

/// The one part of an anime that is a single film or season; null for
/// what is neither (a clip, an advert).
/// Franchise entries the note has seen: those it lacks were left out.
const shikiSeenKey = 'shikiSeen';

/// "2 сезон" as on Shikimori when the first season is not in the note.
void numberShikiSeasons(List<TitlePart> ordered, List<ShikiItem> own) {
  final numbers = shikiSeasonNumbers(own);
  for (final (a, z) in seasonRuns(ordered)) {
    if (ordered[a].kind != 'Сезон' && ordered[a].season.isEmpty) continue;
    final run = ordered.sublist(a, z + 1);
    if (run.any((p) => p.seasonNo > 0)) continue;
    final want = numbers[ShikiRef.parse(run.first.src)?.id] ?? 0;
    if (want > 0 && seasonNumber(ordered, run.first) != want) {
      run.first.seasonNo = want;
    }
  }
}

TitlePart? singlePart(ShikiRef ref, String kind, int count, int year) {
  // A single ONA series is a season too.
  final k = shikiPartKind(kind, main: true);
  if (k != 'Сезон' && k != 'Фильм') return null;
  return TitlePart(
    kind: k,
    count: count > 0 ? count : (k == 'Фильм' ? 1 : 0),
    year: year > 0 ? '$year' : '',
    src: ref.key,
  );
}

/// Puts what was chosen into [t]. Fields the user already filled stay
/// unless they are lists (genres are merged).
Future<ShikiReport> applyShiki(
  Vault vault,
  PlatformServices s,
  Node t,
  ShikiBundle b,
  ShikiOptions o, {
  void Function(String)? onStep,
  // Pictures are put here to be fetched by the caller (in the background)
  // instead of before this returns.
  List<Future<bool> Function()>? pictures,
}) async {
  final r = ShikiReport();
  final d = b.details;
  final item = d.item;
  t.data['shiki'] = item.ref.key;
  if (o.name && item.title.isNotEmpty) t.title = item.title;
  // Found as "Блич", but only «Тысячелетняя кровавая война» is checked:
  // its poster, year, studio and story, not the first season's.
  final lead = await shikiLeadDetails(s, b, o);
  final ld = lead ?? d;
  final li = ld.item;
  if (o.info) {
    t.data['kind'] = shikiTitleKind(item);
    if (li.year > 0) t.data['year'] = '${li.year}';
    if (li.ongoing && ld.nextEpisodeAt != null) {
      setAiring(t, ld.nextEpisodeAt);
    } else if (!li.ongoing) {
      setAiring(t, null);
    }
    if (ld.studios.isNotEmpty) t.data['author'] = ld.studios.join(', ');
    final genres = [
      for (final g in (t.data['genres'] as List?) ?? const []) '$g',
    ];
    for (final g in {...ld.genres, ...d.genres}) {
      if (!genres.any((x) => x.toLowerCase() == g.toLowerCase())) {
        genres.add(g);
      }
    }
    if (genres.isNotEmpty) t.data['genres'] = genres;
    final aliases = [
      for (final a in (t.data['aliases'] as List?) ?? const []) '$a',
    ];
    // Its original name and the Russian release name («Её заветное
    // желание»): what it may be looked for by.
    for (final n in [item.name, d.licenseRu]) {
      if (n.isNotEmpty &&
          n.toLowerCase() != t.title.trim().toLowerCase() &&
          n.toLowerCase() != item.title.toLowerCase() &&
          !aliases.any((a) => a.toLowerCase() == n.toLowerCase())) {
        aliases.add(n);
      }
    }
    if (aliases.isNotEmpty) t.data['aliases'] = aliases;
  }
  final story = ld.description.isNotEmpty ? ld.description : d.description;
  if (o.text && story.isNotEmpty) {
    final now = t.text.trimRight();
    if (!now.contains(story)) {
      t.text = now.isEmpty ? story : '$now\n\n$story';
    }
  }

  // Parts from the franchise, else just the episode count.
  final chosen = [
    for (final f in b.franchise)
      if (o.parts.contains(f.ref.id)) f,
  ];
  // Seasons counted in this title's own story (as the dialog showed).
  final own = [
    for (final f in b.franchise)
      if (!b.apart.contains(f.ref.id)) f,
  ];
  if (chosen.isNotEmpty) {
    final groups = shikiSeasonGroups(own);
    final parts = <TitlePart>[];
    final old = t.titleParts;
    final used = <String>{};
    // What each part is about and when announced ones come out: one
    // request for all of them.
    final minutes = <int, int>{};
    final about = await shikiPartInfo(s, [
      for (final f in chosen) f.ref.id,
    ], minutes: minutes);
    if (minutes[item.ref.id] case final m?) t.data['epMin'] = m;
    for (final f in chosen) {
      onStep?.call('Части: ${parts.length + 1} из ${chosen.length}…');
      var info = f.ref == item.ref
          ? item
          : f.status.isNotEmpty
          ? f
          : null;
      if (info == null && !shikiStopped) {
        try {
          await Future.delayed(shikiPause);
          info = ShikiItem.fromJson(await shikiFetch(s, shikiItemUrl(f.ref)));
        } catch (_) {}
      }
      // An announced season of the main story is a season, not an extra.
      final isMain =
          b.isMain(f) ||
          (f.announced &&
              !shikiRecap(f) &&
              (b.story?.contains(f.ref.id) ??
                  const {'tv', 'movie', 'tv_special'}.contains(f.kind)));
      final kind = shikiPartKind(f.kind, main: isMain);
      final key = f.ref.key;
      // The part it already is (as the dialog showed), else by its link;
      // by kind only when nothing was matched beforehand.
      final mine =
          old
              .where((p) => p.id == o.have[f.ref.id] && used.add(p.id))
              .firstOrNull ??
          old.where((p) => p.src == key && used.add(p.id)).firstOrNull ??
          (o.have.isNotEmpty
              ? null
              : old
                    .where((p) => p.src.isEmpty && p.kind == kind)
                    .where((p) => used.add(p.id))
                    .firstOrNull);
      final part = mine ?? TitlePart(kind: kind);
      // A new TV special is main story, a new ONA an extra — whatever
      // its kind here says.
      if (mine == null && isMain == extraKinds.contains(kind)) {
        part.extraSet = !isMain;
      }
      // An ONA season written as «OVA / спешл» before: a season now.
      final fixKind =
          mine != null &&
          kind == 'Сезон' &&
          mine.kind == 'OVA / спешл' &&
          f.kind == 'ona' &&
          !mine.extra;
      part
        ..src = key
        ..kind = mine == null || fixKind ? kind : mine.kind;
      if (groups[f.ref.id] case final g? when part.season.isEmpty) {
        part.season = g.season;
        if (part.name.isEmpty) part.name = g.name;
      }
      // Not out yet: an announcement, no episodes; out now: not any more.
      part.soon = info?.announced ?? f.announced;
      final count = info?.count ?? 0;
      // A number set by hand stays (e.g. a special aired in two halves).
      if (count > 0 && !part.ownCount && !part.soon) part.count = count;
      // Length from Shikimori unless set by hand.
      if (minutes[f.ref.id] case final m? when !part.ownMinutes) {
        part.minutes = m;
      }
      final year = (info?.year ?? 0) > 0 ? info!.year : f.year;
      if (year > 0) part.year = '$year';
      // An announced part with its day: «Сегодня выходит» on that day.
      final (text, due) = about[f.ref.id] ?? ('', '');
      final day = (info?.airedOn ?? '').isNotEmpty ? info!.airedOn : due;
      if (part.soon && day.length > 4) part.out = day;
      if (!part.soon && part.out.isNotEmpty) part.out = '';
      if (part.about.isEmpty && text.isNotEmpty) part.about = text;
      if (part.year.isEmpty && due.length >= 4) part.year = due.substring(0, 4);
      if (part.name.isEmpty && kind != 'Сезон') {
        part.name = shortPartName(info?.title ?? f.title, [
          d.item.title,
          d.item.russian,
          t.title,
        ]);
      }
      parts.add(part);
    }
    for (final p in old) {
      if (!used.contains(p.id)) parts.add(p);
    }
    final ordered = seasonsTogether(parts);
    numberShikiSeasons(ordered, own);
    applyParts(t, ordered);
    // Ticked again: one deleted before is back for good.
    keepParts(t, {for (final f in chosen) f.ref.key});
    r.parts = chosen.length;
  } else if (o.info && !t.hasParts && !item.ref.manga) {
    // A single film or season still gets its card (poster, year, dates)
    // as a title of several does.
    final part = singlePart(
      item.ref,
      item.kind,
      item.count > 0 ? item.count : progressOf(t).total,
      item.year,
    );
    if (part != null) {
      part.soon = item.announced;
      applyParts(t, [part]);
    }
  } else if (o.info && !t.hasParts && item.count > 0) {
    setProgressTotal(t, item.count);
  } else if (o.info && !t.hasParts && item.ref.manga && !shikiStopped) {
    // Still coming out: Shikimori says nothing of the count then.
    onStep?.call('Узнаю, сколько глав вышло…');
    try {
      final out = await findChaptersOut(s, [
        item.name,
        ...namesOf(t),
      ], year: item.year);
      if (out != null) keepChaptersOut(t, out, vault.clock());
    } catch (_) {
      // Can be asked for later, from the title itself.
    }
  }

  // What the franchise had: the library update adds only what comes after.
  if (b.franchise.isNotEmpty) {
    t.data[shikiSeenKey] = [for (final f in b.franchise) f.ref.id];
  }

  // Parts left without a poster on purpose: the library update does not
  // put one there either.
  final withPics = o.partPics.of(t.titleParts);
  if (t.hasParts) {
    t.titleParts = [
      for (final p in t.titleParts)
        p..noPoster = p.poster.isEmpty && !withPics.contains(p.id),
    ];
  }
  String? posterId;
  // Full-size pictures where Shikimori has them (else the small ones).
  final wantsPictures = (o.poster && li.image != null) || (withPics.isNotEmpty);
  final big = wantsPictures && !shikiStopped
      ? await shikiBigPictures(s, [
          li.ref.id,
          for (final p in t.titleParts)
            if (ShikiRef.parse(p.src) case final r?) r.id,
        ], kind: item.ref.manga ? 'mangas' : 'animes')
      : const <int, String>{};
  // AniList's posters by the same ids: the second source of pictures.
  final manga = item.ref.manga;
  final malIds = [
    li.ref.id,
    for (final p in t.titleParts)
      if (ShikiRef.parse(p.src) case final r?) r.id,
  ];
  // Characters' pictures on AniList: asked for only when Shikimori's do not
  // come, once for the whole title.
  Future<List<AniChar>>? aniCast;
  Future<String?> aniPhoto(ShikiCharacter c) async {
    aniCast ??= anilistCast(s, malIds, manga: manga);
    final m = matchAniChar(await aniCast!, [c.name, c.russian]);
    return m == null || m.image.isEmpty ? null : m.image;
  }

  // Pictures from Shikimori are swapped for better ones; the user's own
  // never are. Old ones nobody shows any more go away after.
  final replaced = <String>{};
  // Pictures of parts and characters: fetched after the text, in the
  // background once the dialog is closed ([shikiPicturesLater]).
  final later = <Future<bool> Function()>[];
  // Parts that are the anime of the title itself, with the poster they had:
  // they get the title's poster once it has come.
  final titlesParts = <(String, String)>[];
  if (o.poster && li.image != null && !shikiStopped) {
    final cur = t.str('photoId');
    final has = cur.isNotEmpty && t.attachments.any((a) => a.id == cur);
    final curShiki = has ? shikiPicBig(t, cur, 'Постер') : null;
    final isBig = big[li.ref.id] != null;
    if (has && (curShiki == true || (curShiki == false && !isBig))) {
      // Already the best there is.
      posterId = cur;
    } else {
      final url = big[li.ref.id] ?? li.image!;
      final small = li.image;
      r.poster = true;
      later.add(() async {
        final misses = <String>[];
        final got = await shikiPicture(
          vault,
          s,
          t,
          url,
          'Постер',
          misses: misses,
          fallback: small,
          backup: () => aniCover(s, li.ref.id, manga: manga, also: malIds),
          kitsu: () => kitsuCover(s, li.ref.id, manga: manga),
          tmdb: manga
              ? null
              : () => tmdbCover(
                  s,
                  names: [li.russian, li.name],
                  year: li.year,
                  movie: li.kind == 'movie',
                ),
          preferBackup: !isBig,
        );
        if (got == null) {
          r.postersMissed['постер тайтла'] = [
            ...{...misses},
            if (has) 'прежний оставлен',
          ].join(', ');
          return false;
        }
        r.postersMissed.remove('постер тайтла');
        if (!(isBig && got.first) && await _narrow(vault, got)) {
          r.smallPics++;
        }
        // The user put another poster meanwhile: theirs stays. Kitsu's or
        // AniList's in place of one as good: nothing gained.
        if (t.str('photoId') != cur ||
            (has && shikiPicNoGain(t, cur, got.src))) {
          await vault.removeAttachment(t, got.id);
          return true;
        }
        noteShikiPic(t, got.id, isBig && got.first, src: got.src);
        // One there already: not swapped silently, shown beside the new.
        if (has &&
            !await offerPoster(vault, t, at: '', cur: cur, got: got.id)) {
          r.offered++;
          await vault.save(t);
          return true;
        }
        if (!has || curShiki != null) {
          // First in the gallery: setting only photoId left the old one
          // shown first when the note had a gallery.
          t.gallery = [
            got.id,
            for (final g in t.gallery)
              if (g != cur && g != got.id) g,
          ];
        }
        // Parts that are this very anime show the same picture.
        if (titlesParts.isNotEmpty) {
          final now = t.titleParts;
          var changed = false;
          for (final (id, was) in titlesParts) {
            final q = now.where((x) => x.id == id).firstOrNull;
            if (q != null && q.poster == was) {
              q.poster = got.id;
              changed = true;
            }
          }
          if (changed) t.titleParts = now;
        }
        for (final old in {
          if (has && curShiki != null) cur,
          for (final (_, was) in titlesParts) was,
        }) {
          if (old.isNotEmpty && !_picUsed(t, old)) {
            await vault.removeAttachment(t, old);
            final m = t.data['shikiImg'];
            if (m is Map) m.remove(old);
          }
        }
        await vault.save(t);
        return true;
      });
    }
  }
  // The parts chosen get their own poster (the title's own one is reused).
  if (withPics.isNotEmpty) {
    final parts = t.titleParts;
    var changed = false;
    final have = {for (final a in t.attachments) a.id};
    for (final p in parts) {
      if (p.src.isEmpty || !withPics.contains(p.id)) continue;
      final cur = p.poster;
      final has = have.contains(cur);
      final curShiki = has ? shikiPicBig(t, cur, partLabel(t, p)) : null;
      // The user's own picture, or already a full-size one.
      if (has && curShiki != false) continue;
      final ref = ShikiRef.parse(p.src);
      final isBig = big[ref?.id] != null;
      if (ref == li.ref && posterId != null) {
        if (cur != posterId) {
          if (has) replaced.add(cur);
          p.poster = posterId;
          changed = true;
        }
        continue;
      }
      if (ref == li.ref && r.poster) {
        // The title's poster is on its way: it goes here too.
        titlesParts.add((p.id, cur));
        continue;
      }
      final f = b.franchise.where((x) => x.ref == ref).firstOrNull;
      final small = f?.image ?? (ref == li.ref ? li.image : null);
      final url = big[ref?.id] ?? small;
      if (url == null || url.contains('missing')) continue;
      final partId = p.id;
      final label = partLabel(t, p);
      final fallback = small != null && !small.contains('missing')
          ? small
          : null;
      final mal = ref?.id;
      final tm = f ?? (ref == li.ref ? li : null);
      later.add(() async {
        final misses = <String>[];
        final got = await shikiPicture(
          vault,
          s,
          t,
          url,
          label,
          misses: misses,
          fallback: fallback,
          backup: mal == null
              ? null
              : () => aniCover(s, mal, manga: manga, also: malIds),
          kitsu: mal == null ? null : () => kitsuCover(s, mal, manga: manga),
          tmdb: manga || tm == null
              ? null
              : () => tmdbCover(
                  s,
                  names: [tm.russian, tm.name],
                  year: tm.year,
                  movie: tm.kind == 'movie',
                ),
          preferBackup: !isBig,
        );
        if (got == null) {
          r.postersMissed[label] = [
            ...{...misses},
            if (has) 'прежний оставлен',
          ].join(', ');
          return false;
        }
        r.postersMissed.remove(label);
        if (!(isBig && got.first) && await _narrow(vault, got)) {
          r.smallPics++;
        }
        // Read again: the user may have changed the parts meanwhile.
        final now = t.titleParts;
        final q = now.where((x) => x.id == partId).firstOrNull;
        if (q == null ||
            q.poster != cur ||
            // A small one that stood in for a small one: nothing gained
            // (the full-size one comes with «Обновить всю библиотеку»).
            (has &&
                    curShiki == false &&
                    got.src == PosterSource.shiki &&
                    !(isBig && got.first) ||
                // Kitsu's or AniList's in place of one as good.
                (has && shikiPicNoGain(t, cur, got.src)))) {
          await vault.removeAttachment(t, got.id);
          return true;
        }
        noteShikiPic(t, got.id, isBig && got.first, src: got.src);
        if (has &&
            !await offerPoster(vault, t, at: partId, cur: cur, got: got.id)) {
          r.offered++;
          await vault.save(t);
          return true;
        }
        q.poster = got.id;
        t.titleParts = now;
        if (has && !_picUsed(t, cur)) {
          await vault.removeAttachment(t, cur);
          final m = t.data['shikiImg'];
          if (m is Map) m.remove(cur);
        }
        await vault.save(t);
        return true;
      });
    }
    if (changed) t.titleParts = parts;
  }
  for (final id in replaced) {
    if (!_picUsed(t, id)) {
      await vault.removeAttachment(t, id);
      final m = t.data['shikiImg'];
      if (m is Map) m.remove(id);
    }
  }
  await vault.save(t);

  await b.loadRoles(s, o.parts);
  final cast = b.charactersFor(o.parts);
  final want = [
    ...cast.where((c) => c.main && o.main),
    if (o.supporting) ...o.supportingOf(cast.where((c) => !c.main).toList()),
  ];
  final bigChars = o.charPhotos && want.isNotEmpty && !shikiStopped
      ? await shikiBigPictures(s, [
          for (final c in want) c.id,
        ], kind: 'characters')
      : const <int, String>{};
  final everyone = vault.everyNote.where(
    (n) => n.data['template'] == 'character',
  );
  // The same title saved twice: its characters move here.
  final twins = {
    for (final x in vault.sameTitles(t, names: [item.title, item.name])) x.id,
  };
  final info = ShikiCharOptions(
    text: o.charText,
    names: o.charNames,
    seyu: o.charSeyu,
    photo: false,
  );
  final mentions = <(Node, List<ShikiMention>)>[];
  final loaded = <(Node, ShikiCharacter)>[];
  Future<void> details(Node ch, ShikiCharacter c) async {
    if (shikiStopped) return;
    if (o.charDetails == 'none' || (o.charDetails == 'main' && !c.main)) {
      return;
    }
    if (!o.charText && !o.charNames && !o.charSeyu && !o.charRels) return;
    try {
      await Future.delayed(shikiPause);
      final d = ShikiCharDetails.fromJson(
        await shikiFetch(s, shikiCharUrl(c.id)),
      );
      if (d != null) {
        putShikiCharInfo(ch, d, info);
        if (o.charRels) mentions.add((ch, d.mentions));
        r.detailed++;
      }
    } catch (_) {}
  }

  var i = 0;
  for (final c in want) {
    if (shikiStopped) break;
    i++;
    onStep?.call('Персонажи: $i из ${want.length}…');
    final names = {
      for (final x in [c.russian, c.name])
        if (x.isNotEmpty) x.toLowerCase(),
    };
    Node? same(bool sameTitle) => everyone
        .where(
          (n) =>
              (!sameTitle || n.data['sourceId'] == t.id) &&
              (n.data['shikiChar'] == c.id ||
                  names.contains(n.title.trim().toLowerCase()) ||
                  [
                    for (final a in (n.data['aliases'] as List?) ?? const [])
                      '$a'.toLowerCase(),
                  ].any(names.contains)),
        )
        .firstOrNull;
    final found = same(true) ?? same(false);
    if (found != null) {
      final src = found.data['sourceId'];
      if (src == null || src == '' || twins.contains(src)) {
        found.data['sourceId'] = t.id;
      } else if (src != t.id) {
        r.elsewhere.add(found.displayTitle);
      }
      found.data['shikiChar'] = c.id;
      await details(found, c);
      await vault.save(found);
      loaded.add((found, c));
      if (src != t.id) r.linked++;
      continue;
    }
    final n = await vault.createNode(
      NodeType.note,
      t.parentId,
      title: c.title,
      template: 'character',
    );
    n.data
      ..['sourceId'] = t.id
      ..['role'] = c.main ? 'Главный герой' : 'Второстепенный'
      ..['shikiChar'] = c.id;
    if (c.russian.isNotEmpty && c.name.isNotEmpty && c.name != c.russian) {
      n.data['aliases'] = [c.name];
    }
    if (o.charPhotos && c.image != null) {
      final url = bigChars[c.id] ?? c.image!;
      later.add(() async {
        final got = await shikiPicture(
          vault,
          s,
          n,
          url,
          c.title,
          fallback: c.image,
          backup: () => aniPhoto(c),
          // Characters: not posters, Kitsu has none.
          sources: const [PosterSource.shiki, PosterSource.anilist],
        );
        if (got == null) return false;
        // The user put a photo of their own meanwhile: theirs stays first.
        if (n.str('photoId').isEmpty) n.data['photoId'] = got.id;
        await vault.save(n);
        return true;
      });
    }
    await details(n, c);
    await vault.save(n);
    loaded.add((n, c));
    r.created++;
  }
  // Relations once everyone is in: a link may point to one added later.
  if (mentions.isNotEmpty) {
    final known = shikiCharNotes(vault);
    for (final (ch, ms) in mentions) {
      r.relations += await linkShikiMentions(vault, ch, ms, known: known);
    }
  }
  r.facts.add(
    await enrichCast(
      vault,
      s,
      t,
      loaded,
      roles: b.roles,
      animeIds: b.rolesFor(o.parts),
      manga: item.ref.manga,
      facts: o.charFacts,
      sections: o.charText && o.charDetails != 'none',
      onStep: onStep,
    ),
  );
  if (pictures != null) {
    pictures.addAll(later);
  } else {
    r.picturesMissed = (await runPieces(
      later,
      stopped: () => shikiStopped,
      onProgress: (n, all) => onStep?.call('Картинки: $n из $all'),
    )).length;
  }
  r.stopped = shikiStopped;
  // Characters came into its folder: the title stays on top, not lost
  // among them.
  if (r.created > 0 && !t.pinned) {
    await vault.togglePin(t.id);
  }
  return r;
}

/// Runs [go] on [url], and when it fails, on Shikimori's other addresses;
/// the one that answered is used from then on.
Future<T> _shikiTry<T>(
  String url,
  Future<T> Function(String) go, {
  bool Function()? given,
}) async {
  Object? last;
  for (final u in shikiTries(url)) {
    // Given up (time is out, «Стоп»): the other address is not asked.
    if (given?.call() ?? false) break;
    try {
      final r = await go(u);
      _keep(u);
      return r;
    } catch (e) {
      // Not there is the answer on every address: no use asking them.
      if ('$e'.contains('HTTP 404')) rethrow;
      last = e;
    }
  }
  throw last ?? StateError('Shikimori');
}

void _keep(String u) {
  for (final m in shikiMirrors) {
    if (u.startsWith(m)) shikiBase = m;
  }
}

/// How many anime per request when descriptions come along.
/// Four: an answer of ten with descriptions passes the size a cutting
/// provider stalls at, and each such request then costs its whole wait.
const shikiTextBatch = 4;

/// How long the address in use may stay silent before the next one is
/// asked too.
Duration shikiHedge = const Duration(seconds: 5);

/// For data (not files): asks the address in use, and when it has not
/// answered within [shikiHedge], the next one as well; the first good
/// answer wins and its address is kept. A blocked or slowed address then
/// costs seconds, not the whole wait.
Future<T> _shikiRace<T>(String url, Future<T> Function(String) go) {
  final tries = shikiTries(url);
  final done = Completer<T>();
  var left = tries.length;
  Object? last;
  final timers = <Timer>[];
  void stop() {
    for (final t in timers) {
      t.cancel();
    }
  }

  done.future.then((_) => stop(), onError: (_) => stop());
  void start(int i) {
    if (i >= tries.length || done.isCompleted) return;
    final u = tries[i];
    var moved = false;
    void next() {
      if (moved) return;
      moved = true;
      start(i + 1);
    }

    timers.add(Timer(shikiHedge, next));
    go(u).then(
      (r) {
        if (done.isCompleted) return;
        _keep(u);
        done.complete(r);
      },
      onError: (Object e) {
        last = e;
        left--;
        if (done.isCompleted) return;
        if ('$e'.contains('HTTP 404')) {
          done.completeError(e);
          return;
        }
        if (left == 0) {
          done.completeError(last ?? StateError('Shikimori'));
        } else {
          next();
        }
      },
    );
  }

  start(0);
  return done.future;
}

/// What went wrong, for a person: no internet, or Shikimori said no.
String shikiErrorText(Object e) {
  final m = RegExp(r'HTTP (\d+)').firstMatch('$e');
  final sites = shikiMirrors.map((m) => m.split('//').last).join(', ');
  if (e is FormatException) {
    return 'Shikimori ответил страницей вместо данных (проверка на бота) — '
        'попробуйте позже';
  }
  if (m != null) {
    final code = m.group(1);
    return 'Shikimori не пускает (ответ $code) — пробовал $sites. '
        'Если сайт открывается в браузере, пришлите этот текст.';
  }
  return 'Не удалось связаться с Shikimori ($sites) — '
      'нет интернета или сайт заблокирован у вашего провайдера';
}

/// GET from Shikimori, trying its other addresses when one is blocked.
Future<Object?> shikiFetch(PlatformServices s, String url) =>
    _slow(s, url, _shikiRace(url, s.fetchJson));

/// POST to Shikimori (GraphQL), the same way.
Future<Object?> shikiPost(PlatformServices s, String url, Object body) =>
    _slow(s, url, _shikiRace(url, (u) => s.postJson(u, body)));

/// A request that took long goes into the journal: what the wait before
/// the pictures was spent on.
Future<T> _slow<T>(PlatformServices s, String url, Future<T> f) async {
  final w = Stopwatch()..start();
  try {
    return await f;
  } finally {
    if (w.elapsed > const Duration(seconds: 2)) {
      final u = Uri.parse(url);
      s.netLog?.call(
        'запрос ${u.path.replaceFirst('/api/', '')}: '
        '${(w.elapsedMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} с',
      );
    }
  }
}

/// Full-size pictures by id from Shikimori's GraphQL, 50 at a time; what
/// it cannot give stays out (the small REST pictures are used then).
Future<Map<int, String>> shikiBigPictures(
  PlatformServices s,
  List<int> ids, {
  String kind = 'animes',
}) async {
  final out = <int, String>{};
  final all = ids.where((i) => i > 0).toSet().toList();
  // Asked again, ten at a time, for what a slow line lost: without these
  // links only the small copies (or AniList's) are left.
  for (final step in const [50, 10]) {
    final ask = all.where((i) => !out.containsKey(i)).toList();
    for (var i = 0; i < ask.length; i += step) {
      if (shikiStopped) return out;
      try {
        await Future.delayed(shikiPause);
        out.addAll(
          parseShikiPosters(
            await shikiPost(
              s,
              shikiGraphqlUrl,
              shikiPostersQuery(ask.skip(i).take(step), kind: kind),
            ),
            kind: kind,
          ),
        );
      } catch (_) {}
    }
    if (out.length == all.length) break;
  }
  return out;
}

/// Description and release day of each anime (see [parseShikiPartInfo]).
Future<Map<int, (String, String)>> shikiPartInfo(
  PlatformServices s,
  List<int> ids, {
  Map<int, int>? minutes,
}) async {
  final out = <int, (String, String)>{};
  final all = ids.where((i) => i > 0).toSet().toList();
  // A few at a time: with descriptions, fifty make ~36 KB even packed,
  // more than a cutting provider lets through in one answer.
  for (var i = 0; i < all.length; i += shikiTextBatch) {
    if (shikiStopped) break;
    try {
      await Future.delayed(shikiPause);
      final json = await shikiPost(
        s,
        shikiGraphqlUrl,
        shikiPartInfoQuery(all.skip(i).take(shikiTextBatch)),
      );
      out.addAll(parseShikiPartInfo(json));
      minutes?.addAll(parseShikiMinutes(json));
    } catch (_) {}
  }
  return out;
}

bool _picUsed(Node t, String id) =>
    t.str('photoId') == id ||
    t.titleParts.any((p) => p.poster == id) ||
    episodePhotoIds(t).contains(id);

/// How long the first source's picture may take before the next one's is
/// taken: all of it runs in the background, so a slow Shikimori is waited
/// for (five seconds swapped it for another site's picture at random).
Duration shikiBigLimit = const Duration(seconds: 20);

/// Downloads a picture into [n]'s photos; null if it did not work.
Future<String?> shikiPhoto(
  Vault vault,
  PlatformServices s,
  Node n,
  String url,
  String name, {
  Future<String?> Function()? backup,
}) async => (await shikiPicture(
  vault,
  s,
  n,
  url,
  name,
  backup: backup,
  // This very picture, whatever the order of poster sources.
  sources: [PosterSource.shiki, if (backup != null) PosterSource.anilist],
))?.id;

/// How long Shikimori's small copy may bring nothing before it is given up.
Duration shikiSmallLimit = const Duration(seconds: 15);

/// With no other site to ask, a picture is let come for as long as it does
/// come, up to this.
const _shikiPatience = Duration(seconds: 90);

/// How long a picture from AniList may take.
Duration shikiAniLimit = const Duration(seconds: 10);

final _aniCovers = <String, Future<String?>>{};

/// AniList's poster of the anime (or manga) [id] (MyAnimeList's, the same
/// as Shikimori's); [also] are asked in the same request, for later.
Future<String?> aniCover(
  PlatformServices s,
  int id, {
  bool manga = false,
  Iterable<int> also = const [],
}) {
  String key(int x) => '${manga ? 'm' : 'a'}$x';
  final have = _aniCovers[key(id)];
  if (have != null) return have;
  final ids = [
    id,
    for (final x in also)
      if (x != id && !_aniCovers.containsKey(key(x))) x,
  ].take(50).toList();
  final all = () async {
    try {
      return parseAnilistCovers(
        await s.postJson(anilistUrl, anilistCoversQuery(ids, manga: manga)),
      );
    } catch (_) {
      // Not kept: asked again next time.
      for (final x in ids) {
        _aniCovers.remove(key(x));
      }
      rethrow; // «не ответил», not «нет постера»
    }
  }();
  for (final x in ids) {
    // Those asked along may never be awaited: their failure is not loose.
    _aniCovers[key(x)] = all.then((m) => m[x])..ignore();
  }
  return _aniCovers[key(id)]!;
}

final _kitsuCovers = <String, Future<String?>>{};

/// Kitsu's poster of the anime (or manga) [mal] (MyAnimeList's id).
Future<String?> kitsuCover(PlatformServices s, int mal, {bool manga = false}) {
  final key = '${manga ? 'm' : 'a'}$mal';
  return _kitsuCovers[key] ??= () async {
    try {
      return parseKitsuPoster(
        await s.fetchJson(kitsuMappingUrl(mal, manga: manga)),
      );
    } catch (_) {
      _kitsuCovers.remove(key); // asked again next time
      rethrow; // «не ответил», not «нет постера»
    }
  }();
}

final _tmdbCovers = <String, Future<String?>>{};

/// "Атака титанов 2" / "Shingeki no Kyojin Season 2" → the series' name,
/// to find a season inside the series.
String tmdbBaseName(String n) => n
    .replaceAll(
      RegExp(
        r'(\s*:\s.*$)|(\s+[\-–—]\s.*$)|(\s+(\d+(st|nd|rd|th)\s+season|season\s*\d+|'
        r'\d+\s*сезон|сезон\s*\d+|part\s*\d+|часть\s*\d+|\d+))+$',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

/// TMDB's poster of a film ([movie]) or series season by its [names] and
/// [year]: the film or series of that year; else the series by its name
/// and, in it, the season that came out that year. Nothing is guessed:
/// no match — null. An error (no answer, a wrong key) is thrown.
Future<String?> tmdbCover(
  PlatformServices s, {
  required List<String> names,
  required int year,
  required bool movie,
}) {
  final key = tmdbKey;
  final ns = {
    for (final n in names)
      if (n.trim().isNotEmpty) n.trim(),
  }.toList();
  final k = '${movie ? 'm' : 't'}$year|${ns.join('|')}';
  return _tmdbCovers[k] ??= () async {
    try {
      for (final n in ns) {
        final hits = parseTmdbSearch(
          await s.fetchJson(
            tmdbSearchUrl(key, n, movie: movie, year: year > 0 ? year : null),
          ),
        );
        if (hits.isEmpty) continue;
        if (movie) return hits.first.poster;
        // A series' own poster is its latest season's: the first season
        // got the second's. This season's, or the series' when it has
        // only the one.
        final tv = await s.fetchJson(tmdbTvUrl(key, hits.first.id));
        final p =
            parseTmdbSeasonPoster(tv, year) ??
            (tmdbSeasonCount(tv) <= 1 ? hits.first.poster : null);
        if (p != null) return p;
      }
      if (!movie && year > 0) {
        final bases = {
          for (final n in ns) ...{n, tmdbBaseName(n)},
        }.where((n) => n.isNotEmpty);
        for (final n in bases) {
          final hits = parseTmdbSearch(
            await s.fetchJson(tmdbSearchUrl(key, n, movie: false)),
          );
          // Only an anime (or the one there is): not some namesake.
          final h =
              hits.where((h) => h.asian).firstOrNull ??
              (hits.length == 1 ? hits.first : null);
          if (h == null) continue;
          final p = parseTmdbSeasonPoster(
            await s.fetchJson(tmdbTvUrl(key, h.id)),
            year,
          );
          if (p != null) return p;
        }
      }
      return null;
    } catch (_) {
      _tmdbCovers.remove(k); // asked again next time
      rethrow;
    }
  }();
}

/// For tests: forgets the state of the line and AniList's answers.
@visibleForTesting
void resetShikiPictures() {
  _aniCovers.clear();
  _kitsuCovers.clear();
  _tmdbCovers.clear();
}

/// Picture record: [first] — [url] itself came; [src] — where from;
/// [late] — the first source in order had one but it did not come in time
/// (asked again at the end of «Обновить библиотеку»).
typedef ShikiPic = ({String id, bool first, PosterSource src, bool late});

/// A poster into [n]'s photos from the sources the user turned on, in their
/// order ([posterSources], or [sources]): Shikimori's [url], Kitsu's
/// ([kitsu]), AniList's ([backup]). One that does not come within
/// [shikiBigLimit] gives way to the next; Shikimori's small copy
/// ([fallback]) is the last resort. [preferBackup]: Shikimori has only a
/// small one, so it goes after the others. «Отмена» drops the download at
/// once.
Future<ShikiPic?> shikiPicture(
  Vault vault,
  PlatformServices s,
  Node n,
  String url,
  String name, {
  String? fallback,
  Future<String?> Function()? backup,
  Future<String?> Function()? kitsu,
  Future<String?> Function()? tmdb,
  bool preferBackup = false,
  Duration? limit,
  List<PosterSource>? sources,
  // Why nothing came, site by site («у TMDB нет постера»), for the report.
  List<String>? misses,
}) async {
  if (shikiStopped) return null;
  final order = [...sources ?? posterSources];
  final userFirst = order.first;
  final useShiki = order.contains(PosterSource.shiki);
  if (preferBackup && order.remove(PosterSource.shiki)) {
    order.add(PosterSource.shiki);
  }
  final steps = [
    for (final p in order)
      if (p == PosterSource.shiki ||
          (p == PosterSource.kitsu && kitsu != null) ||
          (p == PosterSource.anilist && backup != null) ||
          (p == PosterSource.tmdb && tmdb != null && tmdbKey.isNotEmpty))
        p,
  ];
  final alt = useShiki && fallback != null && fallback != url ? fallback : null;

  Future<ShikiPic?> small(bool late) async {
    final id = await _shikiPic(
      vault,
      s,
      n,
      alt!,
      name,
      shikiSmallLimit,
      patient: true,
    );
    return id == null
        ? null
        : (id: id, first: false, src: PosterSource.shiki, late: late);
  }

  // A cutting line with nothing but Shikimori: its small one at once.
  if (steps.length == 1 &&
      steps.first == PosterSource.shiki &&
      alt != null &&
      s.lineCuts(url)) {
    s.netLog?.call('«$name»: связь режется — маленькая с Shikimori');
    final got = await small(false);
    if (got == null) misses?.add('связь режется, с Shikimori не пришла');
    return got;
  }
  var late = false;
  String? why;
  for (var i = 0; i < steps.length; i++) {
    if (shikiStopped) return null;
    final p = steps[i];
    final more = i < steps.length - 1 || alt != null;
    String? u;
    if (p == PosterSource.shiki) {
      u = url;
    } else {
      try {
        u = await switch (p) {
          PosterSource.kitsu => kitsu!,
          PosterSource.tmdb => tmdb!,
          _ => backup!,
        }();
      } catch (e) {
        s.netLog?.call('«$name»: ${p.label} не ответил ($e)');
        misses?.add('${p.label} не ответил');
        continue;
      }
      if (u == null || u.isEmpty) {
        s.netLog?.call('«$name»: у ${p.label} нет постера');
        misses?.add('у ${p.label} нет постера');
        continue;
      }
      if (shikiStopped) return null;
      if (why != null) s.netLog?.call('«$name»: $why — беру с ${p.label}');
    }
    final wait = more
        ? shikiBigLimit
        : (p == PosterSource.shiki ? limit : (limit ?? shikiAniLimit));
    final id = await _shikiPic(
      vault,
      s,
      n,
      u,
      name,
      wait,
      patient: steps.length == 1,
    );
    if (id != null) {
      return (id: id, first: p == PosterSource.shiki, src: p, late: late);
    }
    if (shikiStopped) return null;
    if (p == userFirst && !(preferBackup && p == PosterSource.shiki)) {
      late = true;
    }
    why = wait == null
        ? 'с ${p.label} не пришла'
        : 'с ${p.label} не пришла за ${wait.inSeconds} с';
    s.netLog?.call('«$name»: $why');
    misses?.add(why);
  }
  if (alt == null || shikiStopped) {
    if (steps.isEmpty) {
      misses?.add(
        order.contains(PosterSource.tmdb) && tmdbKey.isEmpty
            ? 'для TMDB нет ключа'
            : 'включённым сайтам не по чему искать',
      );
    }
    return null;
  }
  final got = await small(late);
  if (got == null) misses?.add('маленькая с Shikimori не пришла');
  return got;
}

/// Pictures on their way: the same one twice at once gets a file each.
final _picFiles = <String>{};

/// [patient]: [limit] is how long it may bring nothing, not how long it may
/// take.
Future<String?> _shikiPic(
  Vault vault,
  PlatformServices s,
  Node n,
  String url,
  String name,
  Duration? limit, {
  bool patient = false,
}) async {
  final dir = await s.tempDir();
  // Named after the address: given up halfway, the next try goes on.
  final key = url.replaceAll(RegExp('[^A-Za-z0-9]+'), '_');
  var path = '${dir.path}/shiki_${key.substring(max(0, key.length - 150))}';
  final own = _picFiles.add(path);
  if (!own) path = '${path}_${DateTime.now().microsecondsSinceEpoch}';
  if (own) s.goOn.add(path);
  final f = File(path);
  var over = false;
  final done = Completer<bool>();
  void end(bool ok) {
    if (!done.isCompleted) done.complete(ok);
  }

  // A plain clock, outside any test's fake one: it ends on its own.
  final clock = Stopwatch()..start();
  Timer? timer;
  void wait() {
    if (limit == null || over) return;
    timer?.cancel();
    final left = _shikiPatience - clock.elapsed;
    timer = Zone.root.createTimer(patient && left < limit ? left : limit, () {
      over = true;
      end(false);
    });
  }

  wait();
  void stop() => end(false);
  // Its own run, also when the downloader calls back from elsewhere.
  final run = shikiRun;
  run._onStop.add(stop);
  var asked = false;
  try {
    await Future.delayed(shikiPause);
    if (shikiStopped) return null;
    var had = 0;
    asked = true;
    _shikiTry(
          url,
          (u) => s.download(
            u,
            f,
            cancelled: () => over || run.stopped,
            onProgress: (got, _) {
              if (patient && got > had) wait();
              had = got;
            },
          ),
          given: () => over || run.stopped,
        )
        .whenComplete(() {
          // Only now is the file free for another try.
          if (own) _picFiles.remove(path);
        })
        .then((_) => end(true), onError: (_) => end(false));
    if (!await done.future) return null;
    final ext = url.split('?').first.split('.').last.toLowerCase();
    final a = await vault.addFileAttachment(
      n,
      f,
      kind: AttachmentKind.image,
      name: '$name.${ext.length <= 4 ? ext : 'jpg'}',
    );
    return a.id;
  } catch (_) {
    return null;
  } finally {
    over = true;
    timer?.cancel();
    run._onStop.remove(stop);
    if (own && !asked) _picFiles.remove(path);
    if (f.existsSync()) f.deleteSync();
  }
}

/// Is picture [id] of [t] one from Shikimori (null: the user's own), and
/// full-size? Older ones were not noted: named "Постер" or as their part
/// ([label]) they are Shikimori's, taken as small.
bool? shikiPicBig(Node t, String id, String label) {
  final m = t.data['shikiImg'];
  if (m is Map && m.containsKey(id)) return m[id] == 1;
  final a = t.attachments.where((a) => a.id == id).firstOrNull;
  if (a == null) return null;
  final dot = a.name.lastIndexOf('.');
  final base = dot > 0 ? a.name.substring(0, dot) : a.name;
  return base == 'Постер' || base == label ? false : null;
}

/// Whether [p] is really a small one: a wide poster of another site is as
/// good as Shikimori's, there is nothing to replace.
Future<bool> _narrow(Vault vault, ShikiPic p) async {
  try {
    final size = imageSize(await vault.readAttachment(p.id));
    if (size != null) return size.$1 < smallPosterWidth;
  } catch (_) {}
  return p.src == PosterSource.shiki;
}

/// A poster narrower than this looks blurred on the title's screen.
const smallPosterWidth = 300;

/// Notes where picture [id] came from: Shikimori's full-size (1) or small
/// (0) one, AniList's (2) or Kitsu's (3) copy — those two are taken as not
/// full-size: the first source's replaces them when it comes.
void noteShikiPic(
  Node t,
  String id,
  bool big, {
  PosterSource src = PosterSource.shiki,
}) {
  final m = t.data['shikiImg'] is Map
      ? Map<String, dynamic>.from(t.data['shikiImg'] as Map)
      : <String, dynamic>{};
  m[id] = switch (src) {
    PosterSource.anilist => 2,
    PosterSource.kitsu => 3,
    PosterSource.tmdb => 4,
    PosterSource.shiki => big ? 1 : 0,
  };
  t.data['shikiImg'] = m;
}

/// Where picture [id] came from, as [noteShikiPic] noted (null: not noted).
PosterSource? shikiPicSrc(Node t, String id) {
  final m = t.data['shikiImg'];
  if (m is! Map) return null;
  return switch (m[id]) {
    0 || 1 => PosterSource.shiki,
    2 => PosterSource.anilist,
    3 => PosterSource.kitsu,
    4 => PosterSource.tmdb,
    _ => null,
  };
}

/// Picture [id] is Kitsu's or AniList's copy that stood in for the first
/// source's (worth asking that one again).
bool shikiPicStandIn(Node t, String id) {
  final src = shikiPicSrc(t, id);
  return src != null && src != PosterSource.shiki && src != posterSources.first;
}

/// [got] in place of [cur] gains nothing: both copies from Kitsu or
/// AniList, [got]'s from a source not ahead of [cur]'s.
bool shikiPicNoGain(Node t, String cur, PosterSource got) {
  final was = shikiPicSrc(t, cur);
  if (was == null || was == PosterSource.shiki) return false;
  if (got == PosterSource.shiki) return false;
  int rank(PosterSource p) {
    final i = posterSources.indexOf(p);
    return i < 0 ? 99 : i;
  }

  return rank(got) >= rank(was);
}

/// "Госпожа Кагуя: в любви как на войне — Первый поцелуй" → "Первый поцелуй".
String shortPartName(String name, List<String> titles) {
  var best = name.trim();
  for (final t in titles) {
    final p = t.trim();
    if (p.length < 4 || !best.toLowerCase().startsWith(p.toLowerCase())) {
      continue;
    }
    final rest = best
        .substring(p.length)
        .replaceFirst(RegExp(r'^[\s:.,—–\-]+'), '')
        .trim();
    if (rest.isNotEmpty) best = rest;
  }
  return best;
}

/// After the characters of [t] are in: their «Анкета» and gender from
/// AniList and from their descriptions ([facts]), descriptions cut into
/// sections by their own headings ([sections]), and the parts of [t] each
/// one appears in (from the casts in [roles]). Only what is missing.
Future<FactsCount> enrichCast(
  Vault vault,
  PlatformServices s,
  Node t,
  List<(Node, ShikiCharacter)> cast, {
  required Map<int, List<ShikiCharacter>> roles,
  required List<int> animeIds,
  bool manga = false,
  bool facts = true,
  bool sections = true,
  void Function(String)? onStep,
}) async {
  final count = FactsCount();
  if (cast.isEmpty) return count;
  final ani = <AniChar>[];
  if (facts && !shikiStopped) {
    onStep?.call('Анкеты персонажей…');
    ani.addAll(await anilistCast(s, animeIds, manga: manga, want: cast.length));
  }
  for (final (ch, c) in cast) {
    if (facts) {
      final names = [
        c.name,
        c.russian,
        ch.title,
        ch.profileValue(originalNameKey),
        for (final a in (ch.data['aliases'] as List?) ?? const []) '$a',
      ];
      final f = matchAniChar(ani, names)?.facts ?? CharFacts();
      f.addFrom(factsFromText(ch.text));
      count.add(putCharFacts(ch, f));
    }
    if (sections) count.sections += splitIntoSections(ch);
    // Seasons and films whose cast has the character: «Появления».
    final set = ch.appears;
    final before = set.length;
    for (final p in t.titleParts) {
      final ref = ShikiRef.parse(p.src);
      if (ref == null || ref.manga != manga) continue;
      final key = '${t.id}:${p.id}';
      if (set.contains('!$key')) continue;
      if ((roles[ref.id] ?? const []).any((x) => x.id == c.id)) set.add(key);
    }
    if (set.length > before) {
      count.appears += set.length - before;
      ch.appears = set;
    }
    await vault.save(ch);
  }
  return count;
}

/// AniList's characters of these anime (MyAnimeList ids), up to [want]
/// found or a few pages each; nothing when AniList does not answer.
Future<List<AniChar>> anilistCast(
  PlatformServices s,
  List<int> ids, {
  bool manga = false,
  int want = 0,
}) async {
  final out = <AniChar>[];
  final seen = <int>{};
  for (final id in ids.take(8)) {
    for (var page = 1; page <= 4; page++) {
      if (shikiStopped) return out;
      try {
        final r = parseAnilistCharacters(
          await s.postJson(
            anilistUrl,
            anilistCharactersQuery(id, manga: manga, page: page),
          ),
        );
        for (final c in r.chars) {
          if (seen.add(c.id)) out.add(c);
        }
        if (!r.more) break;
      } catch (_) {
        break;
      }
    }
    if (want > 0 && out.length >= want * 2) break;
  }
  return out;
}

/// Characters of [t] loaded from Shikimori earlier: what they still lack —
/// descriptions (one request each), «Анкета» and gender (AniList, all at
/// once), sections, appearances in the parts. Nothing written is changed.
Future<void> enrichTitleCharacters(BuildContext context, Node t) async {
  final vault = context.vault;
  final services = context.services;
  final chars = [
    for (final c in vault.workCharacters(t))
      if (c.data['shikiChar'] is int) c,
  ];
  final ref = ShikiRef.parse(t.data['shiki']);
  if (chars.isEmpty || ref == null) return;
  final bare = chars.where((c) => c.text.trim().isEmpty).length;
  var texts = bare > 0;
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Дополнить персонажей'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Персонажей с Shikimori: ${chars.length}. Пол, возраст, день '
              'рождения, рост — из AniList и описаний; появления в сезонах. '
              'Что уже написано — не меняется.',
            ),
            if (bare > 0)
              CheckboxListTile(
                key: const Key('enrichTexts'),
                contentPadding: EdgeInsets.zero,
                value: texts,
                onChanged: (v) => set(() => texts = v ?? false),
                title: Text('Описание, имена, сэйю — тем, у кого нет ($bare)'),
                subtitle: const Text('По запросу на каждого — дольше'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ОТМЕНА'),
          ),
          FilledButton(
            key: const Key('enrichGo'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Дополнить'),
          ),
        ],
      ),
    ),
  );
  if (go != true || !context.mounted) return;
  final run = ShikiRun();
  context.vault.stopAtLock(run.stop);
  BackgroundWork.instance.run<ShikiReport>(
    services,
    'Дополняю персонажей: ${t.displayTitle}',
    onStop: run.stop,
    summary: (report) {
      final bits = [
        if (report.detailed > 0) 'описаний: ${report.detailed}',
        if (report.relations > 0) 'связей: ${report.relations}',
        ...report.facts.bits,
      ];
      final what = bits.isEmpty
          ? 'Нового не нашлось — всё, что есть, уже заполнено'
          : 'Дополнено — ${bits.join(', ')}';
      return report.stopped ? 'Остановлено. $what' : what;
    },
    (step) => run.run(() async {
      final r = ShikiReport();
      final mentions = <(Node, List<ShikiMention>)>[];
      final info = ShikiCharOptions(photo: false);
      final cast = <(Node, ShikiCharacter)>[];
      var i = 0;
      for (final ch in chars) {
        i++;
        final id = ch.data['shikiChar'] as int;
        if (texts && ch.text.trim().isEmpty && !shikiStopped) {
          step('Описания: $i из ${chars.length}…');
          try {
            await Future.delayed(shikiPause);
            final d = ShikiCharDetails.fromJson(
              await shikiFetch(services, shikiCharUrl(id)),
            );
            if (d != null) {
              putShikiCharInfo(ch, d, info);
              mentions.add((ch, d.mentions));
              r.detailed++;
            }
          } catch (_) {}
        }
        final aliases = [
          for (final a in (ch.data['aliases'] as List?) ?? const []) '$a',
        ];
        cast.add((
          ch,
          ShikiCharacter(
            id: id,
            name: aliases.firstOrNull ?? '',
            russian: ch.title,
          ),
        ));
      }
      // The casts of the parts, for «Появления».
      final ids = <int>[
        for (final p in t.titleParts)
          if (ShikiRef.parse(p.src) case final pr? when pr.manga == ref.manga)
            pr.id,
      ];
      if (ids.isEmpty) ids.add(ref.id);
      final roles = <int, List<ShikiCharacter>>{};
      if (t.hasParts) {
        for (final id in ids) {
          if (shikiStopped) break;
          step('Кто в каких частях…');
          try {
            await Future.delayed(shikiPause);
            roles[id] = parseShikiRoles(
              await shikiFetch(services, shikiRolesUrl(ShikiRef(id))),
            );
          } catch (_) {}
        }
      }
      r.facts.add(
        await enrichCast(
          vault,
          services,
          t,
          cast,
          roles: roles,
          animeIds: ids,
          manga: ref.manga,
          onStep: step,
        ),
      );
      if (mentions.isNotEmpty) {
        final known = shikiCharNotes(vault);
        for (final (ch, ms) in mentions) {
          r.relations += await linkShikiMentions(vault, ch, ms, known: known);
        }
      }
      r.stopped = shikiStopped;
      return r;
    }),
  );
}
