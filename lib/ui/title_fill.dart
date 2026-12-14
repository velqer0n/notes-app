import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/templates.dart';
import '../data/title_parts.dart' show readKinds;
import '../data/title_faces.dart';
import '../data/title_info.dart';
import '../data/title_sources.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'shikimori_import.dart' show runBusy, shikiPhoto;
import 'theme.dart';

/// Films, series and dramas come from Wikipedia; books from Google Books
/// (Open Library when Google says no); fanfics from their page by link.
bool canFillOnline(Node n) =>
    n.data['template'] == 'title' &&
    const {TitleFace.screen, TitleFace.book}.contains(faceOf(n));

String onlineSourceName(Node n) => switch (n.str('kind')) {
  'Фанфик' => 'по ссылке (Фикбук, AO3)',
  'Книга' => 'из Google Книг',
  _ => 'из Википедии',
};

/// Not filled from outside yet: the button in the bar shows.
bool notFilledOnline(Node n) => n.data['web'] == null;

/// Searches the source for [t] and fills it with what was chosen.
Future<bool> fillTitleOnline(BuildContext context, Node t) async {
  final services = context.services;
  final kind = t.str('kind');
  TitleInfo? info;
  if (kind == 'Фанфик') {
    final url = await promptText(
      context,
      'Ссылка на фанфик',
      initial: t.str('url'),
      hint: 'https://ficbook.net/readfic/…',
      ok: 'ЗАГРУЗИТЬ',
      keyboard: TextInputType.url,
    );
    if (url == null || url.trim().isEmpty || !context.mounted) return false;
    info = await runBusy<TitleInfo?>(context, 'Загружаю страницу…', (_) async {
      try {
        return parseFicPage(await services.fetchText(url.trim()), url.trim());
      } catch (_) {
        return null;
      }
    });
  } else {
    final book = faceOf(t) == TitleFace.book;
    final picked = await showDialog<TitleInfo>(
      context: context,
      builder: (_) => _SearchDialog(query: t.title.trim(), books: book),
    );
    if (picked == null || !context.mounted) return false;
    info = book
        ? picked
        : await runBusy<TitleInfo?>(
            context,
            'Загружаю из Википедии…',
            (_) => wikiDetails(services, picked),
          );
  }
  if (!context.mounted) return false;
  if (info == null || (info.title.isEmpty && info.values.isEmpty)) {
    showSnack(context, 'Не удалось загрузить — проверьте ссылку или интернет');
    return false;
  }
  final got = info;
  final keys = await showDialog<(Set<String>, Set<String>)>(
    context: context,
    builder: (_) => _ApplyDialog(title: t, info: got),
  );
  if (keys == null || !context.mounted) return false;
  final (take, replace) = keys;
  final vault = context.vault;
  await runBusy<void>(context, 'Заполняю…', (_) async {
    applyTitleInfo(t, got, take, replace: replace);
    if (take.contains('fandom')) {
      final f = got.fandom.toLowerCase();
      final match = vault.allNotes().where(
        (n) =>
            n.id != t.id &&
            n.data['template'] == 'title' &&
            n.displayTitle.toLowerCase() == f,
      );
      if (match.isNotEmpty) {
        t.data['fandom'] = match.first.id;
      } else if (t.str('franchise').isEmpty) {
        t.data['franchise'] = got.fandom;
      }
    }
    if (take.contains('poster') && got.poster.isNotEmpty) {
      final id = await shikiPhoto(vault, services, t, got.poster, 'Постер');
      if (id != null) t.data['photoId'] = id;
    }
    t.data['web'] = '${got.source}:${got.ref}';
    await vault.save(t);
  });
  return true;
}

/// A Wikipedia page found: its first paragraphs and picture, and from
/// Wikidata the kind, year, director, cast, country, genres, length.
Future<TitleInfo?> wikiDetails(PlatformServices s, TitleInfo found) async {
  final i = TitleInfo('Википедия')
    ..title = found.title
    ..ref = found.ref
    ..poster = found.poster;
  try {
    final id = int.tryParse(found.url.replaceFirst('pageid:', '')) ?? 0;
    if (id > 0) parseWikiPage(await s.fetchJson(wikiPageUrl(id)), i);
    if (found.ref.startsWith('Q')) {
      final c = parseWikidataClaims(
        await s.fetchJson(wikidataClaimsUrl(found.ref)),
        found.ref,
      );
      final need = c.needLabels.toList();
      final labels = need.isEmpty
          ? const <String, String>{}
          : parseWikidataLabels(
              await s.fetchJson(wikidataLabelsUrl(need.take(50))),
            );
      putWikiClaims(i, c, labels);
    }
    // «Название (фильм, 2019)» → «Название».
    i.title = i.title.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '');
    return i;
  } catch (_) {
    return i.description.isEmpty ? null : i;
  }
}

/// Books: Google first; Open Library when it fails or finds nothing.
Future<List<TitleInfo>> searchBooks(PlatformServices s, String q) async {
  try {
    final r = parseGoogleBooks(await s.fetchJson(googleBooksUrl(q)));
    if (r.isNotEmpty) return r;
  } catch (_) {}
  return parseOpenLibrary(await s.fetchJson(openLibraryUrl(q)));
}

class _SearchDialog extends StatefulWidget {
  final String query;
  final bool books;
  const _SearchDialog({required this.query, required this.books});

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  late final _q = TextEditingController(text: widget.query);
  List<TitleInfo>? _found;
  String? _error;
  bool _busy = false;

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

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final s = context.services;
    try {
      _found = widget.books
          ? await searchBooks(s, q)
          : parseWikiSearch(await s.fetchJson(wikiSearchUrl(q)));
    } catch (_) {
      _found = null;
      _error = 'Не удалось связаться — нет интернета или сайт недоступен';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return AlertDialog(
      title: Text(widget.books ? 'Найти книгу' : 'Найти в Википедии'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('webSearchField'),
              controller: _q,
              autofocus: _q.text.isEmpty,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: widget.books ? 'Название или автор' : 'Название',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: _search,
                ),
              ),
              onSubmitted: (_) => _search(),
            ),
            const SizedBox(height: 8),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(_error!, style: TextStyle(color: NColors.textDim)),
              ),
            if (found != null && found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  'Ничего не нашлось — попробуйте иначе',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  for (final (i, f) in (found ?? const <TitleInfo>[]).indexed)
                    ListTile(
                      key: Key('webFound_$i'),
                      contentPadding: EdgeInsets.zero,
                      leading: SizedBox(
                        width: 36,
                        height: 52,
                        child: f.poster.isEmpty
                            ? Container(color: NColors.panel)
                            : Image.network(
                                f.poster,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    Container(color: NColors.panel),
                              ),
                      ),
                      title: Text(f.title),
                      subtitle: f.subtitle.isEmpty
                          ? null
                          : Text(
                              f.subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: () => Navigator.pop(context, f),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
      ],
    );
  }
}

/// What was found, with checkboxes: empty fields are ticked, filled ones
/// can be replaced. Pops (what to take, what to replace).
class _ApplyDialog extends StatefulWidget {
  final Node title;
  final TitleInfo info;
  const _ApplyDialog({required this.title, required this.info});

  @override
  State<_ApplyDialog> createState() => _ApplyDialogState();
}

class _ApplyDialogState extends State<_ApplyDialog> {
  final _take = <String>{};
  final _replace = <String>{};
  late final List<(String, String, String, bool)>
  _rows; // key, label, value, filled

  @override
  void initState() {
    super.initState();
    final t = widget.title;
    final i = widget.info;
    final labels = {
      for (final f in templateById('title')!.fields) f.key: f.label,
    };
    String show(Object v) => v is List ? v.join(', ') : '$v';
    bool filled(String k) {
      final v = t.data[k];
      return v != null &&
          !(v is String && v.isEmpty) &&
          !(v is List && v.isEmpty);
    }

    _rows = [
      if (i.title.isNotEmpty && i.title != t.title.trim())
        ('name', 'Название', i.title, t.title.trim().isNotEmpty),
      for (final e in i.values.entries)
        (e.key, labels[e.key] ?? e.key, show(e.value), filled(e.key)),
      if (i.fandom.isNotEmpty) ('fandom', 'Фандом', i.fandom, filled('fandom')),
      if (i.episodes > 0)
        (
          'episodes',
          readKinds.contains(t.str('kind')) ? 'Частей / глав' : 'Серий',
          '${i.episodes}',
          progressOf(t).total > 0,
        ),
      if (i.description.isNotEmpty) ('text', 'Описание', i.description, false),
      if (i.poster.isNotEmpty)
        ('poster', 'Постер', 'картинка', t.str('photoId').isNotEmpty),
    ];
    for (final (k, _, _, isFilled) in _rows) {
      if (!isFilled) _take.add(k);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return AlertDialog(
      title: Text('Нашлось · ${widget.info.source}'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (k, label, value, isFilled) in _rows)
              CheckboxListTile(
                key: Key('webTake_$k'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _take.contains(k),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _take.add(k);
                    if (isFilled) _replace.add(k);
                  } else {
                    _take.remove(k);
                    _replace.remove(k);
                  }
                }),
                title: Text(
                  value,
                  maxLines: k == 'text' ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  isFilled ? '$label · заменить то, что есть' : label,
                  style: dim,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        FilledButton(
          key: const Key('webApply'),
          onPressed: () => Navigator.pop(context, (_take, _replace)),
          child: const Text('Заполнить'),
        ),
      ],
    );
  }
}
