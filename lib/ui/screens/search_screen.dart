import 'dart:math' as math;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/day_log.dart' show DayLog, isSecret;
import '../../data/models.dart';
import '../../data/story.dart';
import '../story/reader_screen.dart';
import '../../data/search_query.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/quiet_builder.dart';

class SearchScreen extends StatefulWidget {
  /// Opened from inside this folder: the search can stay within it.
  final String? folderId;

  /// Looked for at once.
  final String query;
  const SearchScreen({super.key, this.folderId, this.query = ''});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final _q = TextEditingController(text: widget.query);

  /// Search everywhere instead of only in [SearchScreen.folderId].
  bool _everywhere = false;

  /// Genres / tags that must all be there: «Романтика» + «Комедия».
  /// Kept while the app is open.
  static final Set<String> _marks = {};

  @override
  void dispose() {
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
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Поиск', filled: false),
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          onSubmitted: (q) {
            if (vault.search(q).any((n) => !isSecret(vault, n))) _keep();
          },
        ),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(_q.clear),
            ),
        ],
      ),
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) {
          final folder = vault.get(widget.folderId);
          final inFolder = folder != null && !_everywhere;
          final counts = <String, int>{};
          // Only what search may show: nothing behind a lock or hidden.
          final notes = vault.allNotes();
          for (final n in notes) {
            for (final m in _marksOf(n)) {
              counts[m] = (counts[m] ?? 0) + 1;
            }
          }
          _marks.removeWhere((m) => !counts.containsKey(m));
          final byMarks = _q.text.trim().isEmpty && _marks.isNotEmpty;
          final results = [
            for (final n in byMarks ? notes : vault.search(_q.text))
              if ((!inFolder ||
                      (n.id != folder.id &&
                          vault.isDescendantOrSelf(n.id, folder.id))) &&
                  !n.isFolder &&
                  _marksOf(n).containsAll(_marks))
                n,
          ];
          if (byMarks) {
            results.sort((a, b) => b.rating.compareTo(a.rating));
          }
          final marks = counts.keys.toList()
            ..sort((a, b) {
              final s =
                  (_marks.contains(b) ? 1 : 0) - (_marks.contains(a) ? 1 : 0);
              return s != 0 ? s : counts[b]!.compareTo(counts[a]!);
            });
          final markRow = marks.isEmpty
              ? null
              : SizedBox(
                  key: const Key('searchMarks'),
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    children: [
                      for (final m in marks)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            key: Key('mark_$m'),
                            label: Text('$m · ${counts[m]}'),
                            visualDensity: VisualDensity.compact,
                            selected: _marks.contains(m),
                            onSelected: (on) => setState(
                              () => on ? _marks.add(m) : _marks.remove(m),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
          final scope = folder == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('searchHere'),
                        label: Text(
                          'В «${folder.displayTitle}»',
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: !_everywhere,
                        onSelected: (_) => setState(() => _everywhere = false),
                      ),
                      ChoiceChip(
                        key: const Key('searchEverywhere'),
                        label: const Text('Во всех папках'),
                        selected: _everywhere,
                        onSelected: (_) => setState(() => _everywhere = true),
                      ),
                    ],
                  ),
                );
          // What the query was understood as: "Персонажи", "★ 9+"…
          final q = parseSearch(_q.text);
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
          Widget withScope(Widget body) =>
              scope == null && understood == null && markRow == null
              ? body
              : Column(
                  children: [
                    ?scope,
                    ?markRow,
                    ?understood,
                    Expanded(child: body),
                  ],
                );
          if (_q.text.trim().isEmpty && _marks.isEmpty) {
            final past = _past();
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
                      'Жанры и метки сверху можно выбрать сразу несколько — '
                      'найдутся тайтлы, где есть все.\n'
                      'Ищет в названиях (и других названиях), тексте, списках, логинах, записях о людях и тегах.\n'
                      'Понимает и что ищете: «персонаж кагуя», «фильм 2019», '
                      '«аниме оценка 9+», «брошено».\n'
                      'Пароли и содержимое закрытых папок в поиск не попадают.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                ],
              ),
            );
          }
          if (results.isEmpty) {
            return withScope(
              Center(
                child: Text(
                  _marks.isNotEmpty
                      ? 'Нет ничего, где есть сразу ${_marks.join(' + ')}'
                      : inFolder
                      ? 'В этой папке ничего не найдено'
                      : 'Ничего не найдено',
                ),
              ),
            );
          }
          return withScope(
            ListView.builder(
              itemCount: results.length,
              itemBuilder: (c, i) {
                final n = results[i];
                return ListTile(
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
                      if (!n.isFolder && _q.text.trim().isNotEmpty)
                        _snippet(n, _q.text)
                      else if (_marks.isNotEmpty)
                        _marksOf(n).join(' · '),
                    ].where((s) => s.isNotEmpty).join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _open(n),
                  onLongPress: () => showItemActions(context, n),
                );
              },
            ),
          );
        },
      ),
    );
  }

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

  /// A note's genres and tags, as the chips show them.
  static Set<String> _marksOf(Node n) => {
    for (final g in (n.data['genres'] as List?) ?? const []) '$g',
    ...n.tags,
  };

  /// A story opens right at the found words.
  void _open(Node n) {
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
    var text = n.searchText;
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
