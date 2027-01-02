import 'dart:math' as math;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/comic_search.dart';
import '../manga/manga_reader.dart';
import '../../data/day_log.dart' show DayLog, isSecret;
import '../../data/models.dart';
import '../../data/story.dart';
import '../story/reader_screen.dart';
import '../../data/note_filter.dart';
import '../../data/search_places.dart';
import '../../data/search_query.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../filter/filter_bar.dart';
import '../filter/found_folders.dart';
import '../navigation.dart';
import '../search_places_ui.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/quiet_builder.dart';
import '../who/photo_search.dart' show searchByPhoto;
import '../widgets/up_button.dart';

/// All that fits [f], in the search, where more can be asked.
void openFound(BuildContext context, NoteFilter f) => unawaited(
  Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => SearchScreen(filter: f)),
  ),
);

class SearchScreen extends StatefulWidget {
  /// Opened from inside this folder: the search can stay within it.
  final String? folderId;

  /// Looked for at once.
  final String query;

  /// Asked for at once: all by an author, all with a tag.
  final NoteFilter? filter;
  const SearchScreen({super.key, this.folderId, this.query = '', this.filter});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final _q = TextEditingController(text: widget.query);

  late final _vault = context.vault;
  late final _comics = ComicSearch.of(_vault);
  void _more() {
    if (mounted) setState(() {});
  }

  void _readComics() {
    if (_q.text.trim().length > 1) {
      unawaited(Future.microtask(_comics.load));
    }
  }

  /// Search everywhere instead of only in [SearchScreen.folderId].
  bool _everywhere = false;

  /// By folders, one after another.
  SearchPlaces _places = const SearchPlaces();
  bool _had = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_had) return;
    _had = true;
    if (widget.filter case final f?) _filter.setTo(f);
    _comics.addListener(_more);
    // Only read when something is looked for.
    _q.addListener(_readComics);
    _readComics();
    // The folder it was opened from goes before what was chosen once.
    if (context.vault.get(widget.folderId) == null) {
      _places = keptPlaces(context, 'text');
    }
  }

  /// Empty each time the search is opened; the last ones are kept apart.
  final _filter = NoteFilter();

  void _keepFilter() {
    final folder = _vault.get(widget.folderId);
    if (folder != null && isSecret(_vault, folder)) return;
    keepFilter(_vault, _filter);
  }

  /// Whole tags typed after «#» go to the filter; what is being typed stays.
  void _typed({bool done = false}) {
    final t = splitTags(_q.text, done: done);
    if (t.yes.isEmpty && t.no.isEmpty) return;
    final p = FilterPool(context.vault, context.vault.allNotes());
    _filter.pick(Facet.marks)
      ..yes.addAll([for (final x in t.yes) tagWritten(p, x)])
      ..no.addAll([for (final x in t.no) tagWritten(p, x)]);
    final text = [
      t.rest.trim(),
      if (t.typing != null) '${t.minus ? '-' : ''}#${t.typing}',
    ].where((x) => x.isNotEmpty).join(' ');
    _q.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _offer(String tag) {
    final t = splitTags(_q.text);
    final p = _filter.pick(Facet.marks);
    (t.minus ? p.no : p.yes).add(tag);
    final text = t.rest.trim();
    setState(
      () => _q.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
  }

  @override
  void dispose() {
    _keepFilter();
    _comics.removeListener(_more);
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          key: const Key('searchField'),
          controller: _q,
          autofocus: widget.filter == null,
          decoration: const InputDecoration(hintText: 'Поиск', filled: false),
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(_typed),
          onSubmitted: (q) {
            if (q.contains('#')) return setState(() => _typed(done: true));
            if (vault.search(q).any((n) => !isSecret(vault, n))) _keep();
          },
        ),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(_q.clear),
            ),
          if (_q.text.trim().isNotEmpty || !_filter.isEmpty)
            IconButton(
              key: const Key('searchSave'),
              tooltip: 'Сохранить поиск',
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: _saveSearch,
            )
          else
            IconButton(
              key: const Key('searchPhoto'),
              tooltip: 'Найти по фото',
              icon: const Icon(Icons.image_search),
              onPressed: () => searchByPhoto(context, from: widget.folderId),
            ),
        ],
      ),
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) {
          final folder = vault.get(widget.folderId);
          final places = _places.shown(vault);
          final byPlaces = !places.everywhere;
          final inFolder = folder != null && !_everywhere && !byPlaces;
          bool here(Node n) =>
              !n.isFolder &&
              (!inFolder ||
                  (n.id != folder.id &&
                      vault.isDescendantOrSelf(n.id, folder.id))) &&
              (!byPlaces || places.stepOf(vault, n) >= 0);
          // A tag being typed is not looked for in the text yet.
          final typed = splitTags(_q.text);
          final text = typed.rest.trim();
          // Only what search may show: nothing behind a lock or hidden.
          final pool = FilterPool(vault, [
            for (final n
                in text.isEmpty ? vault.allNotes() : vault.search(text))
              if (here(n)) n,
          ]);
          final byFilter = text.isEmpty && !_filter.isEmpty;
          final results = text.isEmpty && _filter.isEmpty
              ? <Node>[]
              : pool.found(_filter);
          if (byFilter) {
            results.sort((a, b) => b.shownRating.compareTo(a.shownRating));
          }
          pool.sort(results, _filter);
          // Folder after folder, each with what was found in it.
          final heads = <int, String>{};
          if (byPlaces) {
            final steps = places.steps(vault);
            final by = [for (final _ in steps) <Node>[]];
            for (final n in results) {
              final i = places.stepOf(vault, n);
              if (i >= 0) by[i].add(n);
            }
            results.clear();
            for (final (i, l) in by.indexed) {
              if (l.isEmpty) continue;
              heads[results.length] =
                  '${steps[i]?.displayTitle ?? 'Всё остальное'} · ${l.length}';
              results.addAll(l);
            }
          }
          // Folders have no score or genre: found by what lies in them.
          final folders = _filter.isEmpty
              ? const <FoundFolder>[]
              : foldersOf(vault, results, but: inFolder ? folder.id : null);
          // What is written on the pages of comics, after the notes.
          final comics = ComicSearch.of(vault);
          final said = text.length < 2
              ? const <ComicHit>[]
              : comics.find(text, (n) => here(n) && pool.fits(n, _filter));
          final bar = FilterBar(filter: _filter, pool: pool, onChanged: _more);
          final offers = typed.typing == null
              ? null
              : _Offers(
                  tagOffers(pool, _filter, typed.typing!),
                  minus: typed.minus,
                  onTap: _offer,
                );
          final scope = Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 8,
              children: [
                if (folder != null)
                  ChoiceChip(
                    key: const Key('searchHere'),
                    label: Text(
                      'В «${folder.displayTitle}»',
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: inFolder,
                    onSelected: (_) => setState(() {
                      _everywhere = false;
                      _places = const SearchPlaces();
                    }),
                  ),
                ChoiceChip(
                  key: const Key('searchEverywhere'),
                  label: const Text('Во всех папках'),
                  selected: !inFolder && !byPlaces,
                  onSelected: (_) => setState(() {
                    _everywhere = true;
                    _places = const SearchPlaces();
                    if (folder == null) {
                      keepPlaces(context, 'text', _places);
                    }
                  }),
                ),
                ChoiceChip(
                  key: const Key('searchPlaces'),
                  label: Text(
                    byPlaces ? places.said(vault) : 'По папкам…',
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: byPlaces,
                  onSelected: (_) => _askPlaces(),
                ),
              ],
            ),
          );
          // What the query was understood as: "Персонажи", "★ 9+"…
          final q = parseSearch(text);
          final understood = q.labels.isEmpty
              ? null
              : Padding(
                  key: const Key('searchFilters'),
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final l in q.labels)
                        Chip(
                          avatar: const Icon(Icons.filter_alt, size: 16),
                          label: Text(l),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                );
          Widget withScope(Widget body) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              scope,
              bar,
              ?offers,
              ?understood,
              if (folders.isNotEmpty) FoundFolders(folders),
              Expanded(child: body),
            ],
          );
          if (text.isEmpty && _filter.isEmpty) {
            final past = [..._pastFilters(pool), ..._past()];
            return withScope(
              ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                children: [
                  ...past,
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      past.isEmpty ? 120 : 24,
                      24,
                      0,
                    ),
                    child: Text(
                      'Кнопки сверху отбирают по типу, оценке, жанрам, автору '
                      'и другому. «#» покажет теги, «-#драма» уберёт драму.\n'
                      'Ищет в названиях (и других названиях), тексте, списках, логинах, записях о людях и тегах.\n'
                      'Понимает и что ищете: «персонаж кагуя», «фильм 2019», '
                      '«аниме оценка 9+», «брошено», '
                      '«непрочитанные комиксы».\n'
                      'Пароли и содержимое закрытых папок в поиск не попадают.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                ],
              ),
            );
          }
          if (results.isEmpty && said.isEmpty) {
            return withScope(
              _Nothing(
                byPlaces && !places.rest
                    ? 'В этих папках ничего не найдено'
                    : comics.loading && text.length > 1
                    ? 'Смотрю надписи комиксов…'
                    : inFolder
                    ? 'В этой папке ничего не найдено'
                    : 'Ничего не найдено',
                pool.easier(_filter, words: text.isNotEmpty),
                onDrop: _more,
              ),
            );
          }
          return withScope(
            UpButton(
              child: ListView.builder(
                itemCount: results.length + said.length,
                itemBuilder: (c, i) {
                  if (i >= results.length) {
                    return _comicLine(said, i - results.length);
                  }
                  final n = results[i];
                  final tile = ListTile(
                    leading: SizedBox(
                      width: 40,
                      child: CoverIcon(node: n, vault: context.vault, size: 34),
                    ),
                    title: Text(
                      n.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        pathLabel(vault, n),
                        if (text.isNotEmpty)
                          _snippet(n, text)
                        else
                          _about(pool, n),
                      ].where((s) => s.isNotEmpty).join('\n'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _open(n),
                    onLongPress: () => showItemActions(context, n),
                  );
                  final head = heads[i];
                  return head == null
                      ? tile
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                              child: Text(
                                head,
                                style: TextStyle(
                                  color: context.accent,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            tile,
                          ],
                        );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _comicLine(List<ComicHit> l, int i) {
    final h = l[i];
    final tile = ListTile(
      key: Key('comicHit_$i'),
      leading: SizedBox(
        width: 40,
        child: CoverIcon(node: h.node, vault: context.vault, size: 34),
      ),
      title: Text(h.said, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${h.node.displayTitle} · ${h.chapter.label}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => _openHit(h),
    );
    if (i > 0) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Text(
            'На страницах комиксов',
            style: TextStyle(color: context.accent, fontSize: 13),
          ),
        ),
        tile,
      ],
    );
  }

  Future<void> _openHit(ComicHit h) async {
    _keep();
    int? page;
    try {
      page = await ComicSearch.of(context.vault).pageOf(h);
    } catch (_) {}
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => MangaReader(
          nodeId: h.node.id,
          chapterId: h.chapter.id,
          page: page ?? 0,
        ),
      ),
    );
  }

  Future<void> _askPlaces() async {
    final p = await askPlaces(
      context,
      _places.shown(context.vault),
      start: widget.folderId,
    );
    if (p == null || !mounted) return;
    setState(() => _places = p);
    keepPlaces(context, 'text', p);
  }

  /// The words, the marks and the places, under a name.
  Future<void> _saveSearch() async {
    final v = context.vault, q = _q.text.trim();
    final here = v.get(widget.folderId);
    final p = !_places.everywhere
        ? _places.shown(v)
        : here != null && !_everywhere
        ? SearchPlaces([here.id], false)
        : const SearchPlaces();
    if (here != null && isSecret(v, here)) {
      return showSnack(context, 'Из папки с паролем поиски не сохраняю');
    }
    final name = await promptText(
      context,
      'Название поиска',
      initial: [
        if (q.isNotEmpty) q,
        for (final x in _filter.said) x.said,
        if (!p.everywhere) '· ${v.get(p.folders.first)?.displayTitle}',
      ].join(' '),
      required: true,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final s = SavedSearch(
      name.trim(),
      q,
      places: p,
      filter: NoteFilter()..setTo(_filter),
    );
    _log.saved = [s, ..._log.saved.where((x) => x.name != s.name)];
    _save();
    showSnack(context, 'Поиск сохранён: он сверху, когда строка пустая');
  }

  void _goSaved(SavedSearch s) => setState(() {
    _filter
      ..setTo(s.filter ?? NoteFilter.of(Facet.marks, s.marks))
      ..seed = DateTime.now().millisecond + 1;
    _places = s.places;
    _everywhere = s.places.everywhere;
    _q.text = s.query;
    FocusScope.of(context).unfocus();
  });

  static const _most = 12;

  DayLog get _log => context.vault.log;
  void _save({List<String>? recent, List<String>? pins}) {
    _log
      ..searches = recent ?? _log.searches
      ..searchPins = pins ?? _log.searchPins;
    unawaited(context.vault.saveLog());
    setState(() {});
  }

  /// What was searched for and led somewhere stays at hand.
  void _keep() {
    final q = _q.text.trim();
    final folder = context.vault.get(widget.folderId);
    if (q.length < 2) return;
    if (folder != null && isSecret(context.vault, folder)) return;
    bool same(String x) => x.toLowerCase() == q.toLowerCase();
    if (_log.searchPins.any(same)) return;
    _save(
      recent: [q, ..._log.searches.where((x) => !same(x))].take(_most).toList(),
    );
  }

  /// Searches pinned and made before, to repeat with a tap.
  List<Widget> _past() {
    final pins = _log.searchPins, recent = _log.searches;
    Widget line(String q, bool pinned) => ListTile(
      key: Key('past_$q'),
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(
        pinned ? Icons.push_pin : Icons.history,
        size: 20,
        color: pinned ? NColors.yellow : NColors.textDim,
      ),
      title: Text(
        q,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('pastPin_$q'),
            tooltip: pinned ? 'Открепить' : 'Закрепить',
            icon: Icon(
              pinned ? Icons.push_pin : Icons.push_pin_outlined,
              size: 20,
              color: NColors.textDim,
            ),
            onPressed: () {
              if (pinned) {
                _save(pins: [...pins]..remove(q), recent: [q, ...recent]);
              } else {
                _save(pins: [...pins, q], recent: [...recent]..remove(q));
              }
            },
          ),
          IconButton(
            key: Key('pastDrop_$q'),
            tooltip: 'Убрать',
            icon: Icon(Icons.close, size: 20, color: NColors.textDim),
            onPressed: () => pinned
                ? _save(pins: [...pins]..remove(q))
                : _save(recent: [...recent]..remove(q)),
          ),
        ],
      ),
      onTap: () => setState(
        () => _q.value = TextEditingValue(
          text: q,
          selection: TextSelection.collapsed(offset: q.length),
        ),
      ),
    );
    return [
      for (final s in _log.saved)
        ListTile(
          key: Key('saved_${s.name}'),
          visualDensity: VisualDensity.compact,
          leading: const Icon(Icons.bookmark, color: NColors.yellow),
          title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: s.places.everywhere
              ? null
              : Text(
                  s.places.shown(context.vault).said(context.vault),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          trailing: IconButton(
            key: Key('savedDrop_${s.name}'),
            tooltip: 'Убрать',
            icon: Icon(Icons.close, size: 20, color: NColors.textDim),
            onPressed: () {
              final was = _log.saved;
              _log.saved = [...was]..remove(s);
              _save();
              Toasts.instance.show(
                'Поиск «${s.name}» убран',
                action: ToastAction('ВЕРНУТЬ', () {
                  _log.saved = was;
                  unawaited(context.vault.saveLog());
                  if (mounted) setState(() {});
                }),
              );
            },
          ),
          onTap: () => _goSaved(s),
        ),
      for (final q in pins) line(q, true),
      if (recent.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Недавно искали',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              TextButton(
                key: const Key('pastClear'),
                onPressed: () => _save(recent: const []),
                child: const Text('Очистить'),
              ),
            ],
          ),
        ),
      for (final q in recent) line(q, false),
    ];
  }

  /// What a filtered note is, to tell why it is here.
  String _about(FilterPool p, Node n) => [
    if (n.rating > 0) '★ ${n.shownRating}',
    p.has(n, Facet.kind).first,
    if (p.number(n, Range.parts) case final x?) '$x сер./гл.',
    ...p.has(n, Facet.people).take(2),
    ...p.has(n, Facet.marks).take(4),
  ].join(' · ');

  /// The last filters, to be put on again.
  List<Widget> _pastFilters(FilterPool p) {
    final l = filtersShown(p);
    if (l.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Последние фильтры',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
            TextButton(
              key: const Key('filtersClear'),
              onPressed: () {
                _log.filters = const [];
                _save();
              },
              child: const Text('Очистить'),
            ),
          ],
        ),
      ),
      for (final (i, f) in l.indexed)
        ListTile(
          key: Key('pastFilter_$i'),
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: Icon(Icons.tune, size: 20, color: NColors.textDim),
          title: Text(
            [
              for (final x in f.said) x.said,
              if (f.order != FoundOrder.best) '⇅ ${f.order.label}',
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
          trailing: IconButton(
            key: Key('pastFilterDrop_$i'),
            tooltip: 'Убрать',
            icon: Icon(Icons.close, size: 20, color: NColors.textDim),
            onPressed: () {
              _log.filters = [..._log.filters]..remove(f);
              _save();
            },
          ),
          onTap: () {
            FocusScope.of(context).unfocus();
            setState(
              () => _filter
                ..setTo(f)
                ..seed = DateTime.now().millisecond + 1,
            );
          },
        ),
    ];
  }

  /// A story opens right at the found words.
  void _open(Node n) {
    _keepFilter();
    if (!isSecret(context.vault, n)) _keep();
    final q = _q.text.trim();
    final parts = isStory(n) && q.isNotEmpty ? storyParts(n) : <Section>[];
    final hit = findInStory(parts, q, limit: 1).firstOrNull;
    if (hit == null || n.title.toLowerCase().contains(q.toLowerCase())) {
      unawaited(openNode(context, n));
      return;
    }
    final id = parts[hit.part].id;
    final item = storyItems(parts[hit.part], hit.part)[hit.index];
    unawaited(openReader(context, n, at: Place.at(id, item), find: q));
  }

  String _snippet(Node n, String q) {
    final word = q.trim().split(RegExp(r'\s+')).first.toLowerCase();
    var text = context.vault.searchTextOf(n);
    // Only what stands around the word is tidied, not a whole book.
    final at = text.toLowerCase().indexOf(word);
    if (at < 0) return '';
    text = text.substring(
      math.max(0, at - 300),
      math.min(text.length, at + 300),
    );
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final i = text.toLowerCase().indexOf(word);
    if (i < 0) return '';
    final start = (i - 30).clamp(0, text.length);
    final end = (i + 60).clamp(0, text.length);
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
  }
}

/// Tags for what is typed after «#», with how many notes have each.
class _Offers extends StatelessWidget {
  final List<(String, int)> tags;
  final bool minus;
  final void Function(String tag) onTap;
  const _Offers(this.tags, {required this.minus, required this.onTap});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.35,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Wrap(
        key: const Key('tagOffers'),
        spacing: 6,
        runSpacing: 4,
        children: [
          if (tags.isEmpty)
            Text(
              'Такого тега или жанра здесь нет',
              style: TextStyle(color: NColors.textDim),
            ),
          for (final (t, n) in tags)
            ActionChip(
              key: Key('offer_$t'),
              label: Text('${minus ? '−' : ''}#$t · $n'),
              visualDensity: VisualDensity.compact,
              onPressed: () => onTap(t),
            ),
        ],
      ),
    ),
  );
}

/// Nothing found: what of the filter is in the way.
class _Nothing extends StatelessWidget {
  final String said;
  final List<({String said, int gives, void Function() drop})> easier;
  final VoidCallback onDrop;
  const _Nothing(this.said, this.easier, {required this.onDrop});

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(said, textAlign: TextAlign.center),
          if (easier.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Если убрать условие:',
              style: TextStyle(color: NColors.textDim),
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final e in easier.take(6))
                  ActionChip(
                    key: Key('easier_${e.said}'),
                    avatar: const Icon(Icons.close, size: 16),
                    label: Text('${e.said} → ${e.gives}'),
                    onPressed: () {
                      e.drop();
                      onDrop();
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
