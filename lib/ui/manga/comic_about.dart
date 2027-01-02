/// Who made a comic and in what language: a window to write it by hand
/// before the comic is taken in.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/author_of.dart';
import '../../data/comic_info.dart';
import '../../data/comic_name.dart' show comicLanguages, comicName;
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/toasts.dart';

/// Fields of a title and how they are called here.
const comicFields = {
  'author': 'Автор',
  'artists': 'Художник',
  'translators': 'Перевод',
  'langs': 'Язык',
  'aliases': 'Другое название',
  'tags': 'Теги',
};

/// What [n] has in the field [key]: its tags are the note's own.
Object? comicField(Node n, String key) => key == 'tags' ? n.tags : n.data[key];

/// The title and the fields as they were left; null = nothing changed.
/// [known]: what other titles have, offered under the field.
Future<(String, Map<String, dynamic>)?> editComicAbout(
  BuildContext context,
  String title,
  Map<String, dynamic> about, {
  Map<String, Set<String>> known = const {},
  String? note,
  Widget? head,
  String folder = '',
}) => showModalBottomSheet<(String, Map<String, dynamic>)>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _About(title, about, known, note, head, folder),
);

/// What the titles here have in these fields.
Map<String, Set<String>> knownAbout(Vault v) {
  final known = {for (final k in comicFields.keys) k: <String>{}};
  for (final o in v.allNotes()) {
    if (o.data['template'] != 'title' || v.isClosed(o)) continue;
    known.forEach((k, to) {
      final x = comicField(o, k);
      to.addAll([
        for (final y in x is List ? x : [x])
          if ('${y ?? ''}'.trim().isNotEmpty) '$y'.trim(),
      ]);
    });
  }
  return known;
}

/// The same for a comic that is here already: what its name tells is filled
/// in, saved at once.
Future<void> editAboutOf(BuildContext context, Node n) async {
  final v = context.vault;
  final known = knownAbout(v);
  final name = comicName(n.title, authors: known['author']!);
  final had = {for (final k in comicFields.keys) k: ?comicField(n, k)};
  bool empty(Object? x) => x == null || x is List && x.isEmpty || x == '';
  final info = await comicInfoOf(v, n, authors: known['author']!);
  if (!context.mounted) return;
  final about = <String, dynamic>{...had}..removeWhere((_, x) => empty(x));
  final before = about.length;
  fillAbout(about, info?.data ?? const {});
  final told = about.length > before;
  fillAbout(about, name.data);
  final r = await editComicAbout(
    context,
    name.tells ? name.title : n.title,
    about,
    known: known,
    folder: authorOfFolder(v, n.parentId),
    note: [
      if (told) 'Пустое заполнено из файла, который лежит со страницами',
      if (name.tells) 'Разобрано из названия: ${n.title}',
    ].join('\n'),
  );
  if (r == null) return;
  n.title = r.$1;
  for (final k in comicFields.keys) {
    final x = r.$2[k];
    if (k == 'tags') {
      n.tags = [for (final t in x as List? ?? const []) '$t'];
    } else {
      empty(x) ? n.data.remove(k) : n.data[k] = x;
    }
  }
  await v.save(n);
  Toasts.instance.show('Сохранено');
}

/// What the first chapter of [n], or a file lying in the note, says of it.
Future<ComicInfo?> comicInfoOf(
  Vault v,
  Node n, {
  Iterable<String> authors = const [],
}) async {
  try {
    final c = chaptersOf(n).where((c) => !c.away).firstOrNull;
    if (c != null) {
      final z = await PageZip.open(sealed(v, c.att));
      final i = await comicInfoIn(z, authors: authors);
      if (i != null) return i;
    }
    for (final a in n.attachments) {
      if (!isComicInfo(a.name) || !a.hasBlob || a.size > comicInfoMost) {
        continue;
      }
      final i = readComicInfo(
        a.name,
        await v.readAttachment(a.id),
        authors: authors,
      );
      if (i != null) return i;
    }
  } catch (_) {
    // Only a hint: the window opens without it.
  }
  return null;
}

class _About extends StatefulWidget {
  final String title;
  final Map<String, dynamic> about;
  final Map<String, Set<String>> known;

  /// Where what is filled in came from.
  final String? note;

  /// Stands above the fields.
  final Widget? head;

  /// What the folder it lies in says of the author: offered first.
  final String folder;
  const _About(
    this.title,
    this.about,
    this.known,
    this.note,
    this.head,
    this.folder,
  );

  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  late final _title = TextEditingController(text: widget.title);
  late final _by = {
    for (final k in comicFields.keys)
      k: TextEditingController(
        text: switch (widget.about[k]) {
          final List l => l.join(', '),
          final v => '${v ?? ''}',
        },
      ),
  };

  @override
  void dispose() {
    _title.dispose();
    for (final c in _by.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final t = _title.text.trim();
    final out = {...widget.about};
    for (final MapEntry(:key, value: c) in _by.entries) {
      final s = c.text.trim();
      final l = {
        for (final x in s.split(','))
          if (x.trim().isNotEmpty) x.trim(),
      }.toList();
      if (l.isEmpty) {
        out.remove(key);
      } else {
        out[key] = key == 'author' ? s : l;
      }
    }
    Navigator.pop(context, (t.isEmpty ? widget.title : t, out));
  }

  /// Those that go on what is being typed after the last comma.
  List<String> _offers(String key) {
    final all = {
      ...?widget.known[key],
      if (key == 'langs') ...comicLanguages.keys,
    };
    if (key == 'aliases') return const [];
    final parts = _by[key]!.text.split(',');
    final had = {for (final x in parts) x.trim().toLowerCase()};
    final now = parts.last.trim().toLowerCase();
    final open = all.any((x) => x.toLowerCase() == now) ? '' : now;
    final first = key == 'author' ? widget.folder : '';
    return {
      if (first.isNotEmpty && !had.contains(first.toLowerCase())) first,
      for (final x in all)
        if (!had.contains(x.toLowerCase()) && x.toLowerCase().startsWith(open))
          x,
    }.take(6).toList();
  }

  void _put(String key, String x) {
    final c = _by[key]!;
    // The folder's author is instead of a wrong one, not beside it.
    if (key == 'author' && x == widget.folder) {
      return setState(() {
        c.value = TextEditingValue(
          text: x,
          selection: TextSelection.collapsed(offset: x.length),
        );
      });
    }
    final parts = c.text.split(',');
    final last = parts.last.trim().toLowerCase();
    final whole = {
      ...?widget.known[key],
      if (key == 'langs') ...comicLanguages.keys,
    }.any((o) => o.toLowerCase() == last);
    if (!whole) parts.removeLast();
    final t = [
      for (final p in parts)
        if (p.trim().isNotEmpty) p.trim(),
      x,
    ].join(', ');
    setState(() {
      c.value = TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: t.length),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = TextField(
      key: const Key('about_title'),
      controller: _title,
      maxLines: null,
      decoration: InputDecoration(
        labelText: widget.head == null ? 'Название' : 'Название комикса',
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Over a long row of pages it was not found.
                    if (widget.head case final h?) ...[
                      name,
                      const SizedBox(height: 14),
                      h,
                    ],
                    if (widget.note case final t? when t.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          t,
                          key: const Key('aboutNote'),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (widget.head == null) name,
                    for (final MapEntry(:key, value: label)
                        in comicFields.entries) ...[
                      const SizedBox(height: 10),
                      TextField(
                        key: Key('about_$key'),
                        controller: _by[key],
                        maxLines: key == 'tags' ? null : 1,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: label,
                          helperText: key == 'artists'
                              ? 'Несколько — через запятую'
                              : null,
                        ),
                      ),
                      if (_offers(key) case final l when l.isNotEmpty)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              for (final x in l)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ActionChip(
                                    key: Key('about_${key}_$x'),
                                    label: Text(x),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => _put(key, x),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            // Always in sight, however long the list above is.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: FilledButton(
                key: const Key('aboutSave'),
                onPressed: _save,
                child: Text(widget.head == null ? 'Готово' : 'Собрать комикс'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
