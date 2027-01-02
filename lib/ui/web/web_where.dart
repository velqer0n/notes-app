/// Where what a site gave goes: a chapter of a comic, a new comic or plain
/// photos of a note.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/common_data.dart';
import '../../data/author_of.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/phone_folder.dart' show keepCover, titleFor;
import '../../data/vault.dart';
import '../../data/web_about.dart';
import '../../data/web_chapters.dart';
import '../../data/web_photos.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show NotePickerDialog;
import 'web_download.dart' show WebAsker;

/// «До конца»: no site has more.
const webAllAhead = 999;

/// What was decided.
class WebPlace {
  /// Plain photos and no chapter.
  final bool photos;

  /// Null = a new one called [title].
  final Node? into;
  final String title, author;
  final WebChapterName name;

  /// How many chapters after this one to take too.
  final int more;

  /// What the site says of the comic and is to be written down; [only]: and
  /// no chapters.
  final Set<String> about;
  final bool only;

  /// Nothing yet: the user wants to show how chapters go here.
  final bool teach;
  const WebPlace({
    this.about = const {},
    this.only = false,
    this.teach = false,
    this.more = 0,
    this.photos = false,
    this.into,
    this.title = '',
    this.author = '',
    this.name = (volume: '', number: '', name: ''),
  });

  /// The comic the chapters go into, made if there is none.
  Future<Node> comic(Vault v, String? parentId) async {
    if (into != null) return into!;
    final n = await v.createNode(
      NodeType.note,
      parentId,
      title: title.isEmpty ? 'Комикс с сайта' : title,
      template: 'title',
    );
    if (author.isNotEmpty) n.data['author'] = author;
    fillFromFolders(v, n);
    if (n.str('kind').isEmpty) n.data['kind'] = 'Манга';
    await v.save(n);
    return n;
  }
}

/// Writes [keys] of what the site said down in [n]; false = the cover did
/// not come.
Future<bool> putAbout(
  Vault v,
  Node n,
  WebAbout about,
  Set<String> keys,
  WebAsker asker,
) async {
  about.put(n, keys);
  await v.save(n);
  if (!keys.contains('cover')) return true;
  File? f;
  try {
    final a = await asker.picture(about.cover, tries: 2);
    final ext = a.ok ? pictureEnding(a.bytes) : null;
    if (ext == null) return false;
    f = File(p.join((await asker.services.tempDir()).path, 'cover_${newId()}'));
    await f.writeAsBytes(a.bytes);
    final had = n.gallery.length;
    await keepCover(v, n, f, 'Обложка$ext');
    if (n.gallery.length > had) {
      n.data['photoId'] = n.gallery.last;
      // Chosen by the user, not made up.
      n.data.remove('coverMade');
      await v.save(n, touch: false);
    }
    return true;
  } catch (_) {
    return false;
  } finally {
    if (f != null && await f.exists()) await f.delete();
  }
}

/// A note chapters are read in.
bool isComicNote(Node? n) =>
    n != null &&
    (chaptersOf(n).isNotEmpty ||
        n.data['template'] == 'title' &&
            const {'Манга', 'Манхва'}.contains(n.str('kind')));

/// «Кано: глава 2 — читать онлайн» → «Кано».
String comicNameOf(String page) {
  var s = page
      .replaceAll(
        RegExp(
          r'(читать|смотреть|скачать)?\s*(мангу|манга|манхву|манхва|комикс)?\s+'
          r'(онлайн|бесплатно|на русском( языке)?|read online|online)',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceFirst(
        RegExp(
          r'^\s*((читать|мангу|манга|манхву|манхва|комикс)\s+)+',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final c = parseChapterName(s);
  if (c != null && c.title.isNotEmpty) s = c.title;
  return s.replaceAll(RegExp(r'^[\s\-–—|:,.]+|[\s\-–—|:,.]+$'), '');
}

/// Do these look like the pages of a chapter and not like an album.
/// [own]: its pages among them, where they are known.
bool looksLikeChapter(List<WebPhoto> l, {List<WebPhoto>? own}) {
  own ??= chapterPages(l);
  if (own.length < 4 || own.length * 2 < l.length) return false;
  final known = own.where((p) => p.width > 0 && p.height > 0);
  return known.where((p) => p.height > p.width * 1.2).length * 2 > known.length;
}

/// Asks. [chapters]: how many there are; 0 = photos of one page, which may
/// be a chapter ([comic] at first) or not. [head]: what stands above the
/// fields; then it is a chapter in any case.
Future<WebPlace?> askWebPlace(
  BuildContext context, {
  required Node? node,
  required String? parentId,
  required String title,
  int chapters = 0,
  bool comic = true,
  WebChapterName name = (volume: '', number: '', name: ''),
  Widget? head,
  String ok = 'Скачать',
  String url = '',
  bool ahead = false,
  bool teach = false,
  int more = 0,
  int rest = 0,
  WebAbout? about,
  bool only = false,
}) {
  final v = context.vault;
  final called = comicNameOf(title);
  return showModalBottomSheet<WebPlace>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _Place(
      node: node,
      into: isComicNote(node) ? node : titleFor(v, called) ?? comicFrom(v, url),
      title: called,
      photosTitle: title,
      author: authorHere(v, parentId ?? node?.parentId),
      chapters: chapters,
      comic: comic,
      name: name,
      head: head,
      ok: ok,
      ahead: ahead,
      teach: teach,
      more: more,
      rest: rest,
      about: about,
      only: only,
    ),
  );
}

class _Place extends StatefulWidget {
  final Node? node, into;
  final String title, photosTitle, author;
  final int chapters;
  final bool comic;
  final WebChapterName name;
  final Widget? head;
  final String ok;
  final bool ahead, teach;
  final int more;

  /// How many chapters are after this one; 0 = not known.
  final int rest;
  final WebAbout? about;

  /// Only what is said of it was asked for.
  final bool only;
  const _Place({
    required this.about,
    required this.only,
    required this.rest,
    required this.teach,
    required this.more,
    required this.ahead,
    required this.node,
    required this.into,
    required this.title,
    required this.photosTitle,
    required this.author,
    required this.chapters,
    required this.comic,
    required this.name,
    required this.head,
    required this.ok,
  });

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> {
  late final _title = TextEditingController(
    text: widget.comic ? widget.title : widget.photosTitle,
  );
  late final _author = TextEditingController(
    text: widget.author.isEmpty
        ? widget.about?.words('author') ?? ''
        : widget.author,
  );
  late final _number = TextEditingController(text: widget.name.number);
  late final _volume = TextEditingController(text: widget.name.volume);
  late final _name = TextEditingController(text: widget.name.name);
  late var _comic = widget.comic;
  late var _into = widget.into;
  late var _more = widget.more;

  /// What to take: 'all', 'chapters' or 'about'.
  late var _take = widget.about == null
      ? 'chapters'
      : widget.only
      ? 'about'
      : '${context.vault.settings.views['webTakes'] ?? 'all'}';

  /// Ticked and unticked by hand.
  final _ticks = <String, bool>{};

  /// What is there already is not written over by itself; tags of a site are
  /// many and vague, so they are only offered.
  bool _on(String k) =>
      _ticks[k] ??
      (k != 'tags' && (_into == null || WebAbout.now(_into!, k).isEmpty));

  /// The description stands in place of the one there was.
  var _instead = false;
  bool _has(String k) =>
      _into != null &&
      WebAbout.now(_into!, k).isNotEmpty &&
      !widget.about!.same(_into!, k);

  List<Widget> _about(WebAbout a) => [
    if (!widget.only) ...[
      Wrap(
        spacing: 8,
        children: [
          for (final (k, words) in const [
            ('all', 'Главы и описание'),
            ('chapters', 'Только главы'),
            ('about', 'Только описание'),
          ])
            ChoiceChip(
              key: Key('webTake_$k'),
              label: Text(words),
              selected: _take == k,
              onSelected: (_) {
                context.app.keepView('webTakes', k);
                setState(() => _take = k);
              },
            ),
        ],
      ),
      const SizedBox(height: 6),
    ],
    if (_take != 'chapters') ...[
      for (final k in webAboutNames.keys)
        // Of a new one it stands in a field of its own.
        if (a.data.containsKey(k) && (k != 'author' || _into != null))
          CheckboxListTile(
            key: Key('webAbout_$k'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            visualDensity: VisualDensity.compact,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(webAboutNames[k]!),
            subtitle: Text(
              [
                if (k != 'cover') a.words(k).replaceAll('\n', ' '),
                if (_into case final n?)
                  if (a.same(n, k))
                    'Это уже записано'
                  else if (WebAbout.now(n, k) case final now
                      when now.isNotEmpty)
                    switch (k) {
                      'cover' =>
                        'Сейчас своя. Новая встанет первой, прежняя '
                            'останется в фото',
                      'about' =>
                        _instead
                            ? 'Встанет вместо прежнего текста'
                            : 'Добавится после прежнего текста',
                      _ =>
                        a.data[k] is List
                            ? 'Добавится к тому, что есть'
                            : 'Сейчас: $now',
                    },
              ].join('\n'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            value: _on(k),
            onChanged: (x) => setState(() => _ticks[k] = x ?? false),
          ),
      if (a.data.containsKey('about') && _on('about') && _has('about'))
        SwitchListTile(
          key: const Key('webInstead'),
          contentPadding: const EdgeInsets.only(left: 12),
          dense: true,
          title: const Text('Заменить прежнее описание'),
          subtitle: const Text('Прежнее останется в «Истории версий»'),
          value: _instead,
          onChanged: (x) => setState(() => _instead = x),
        ),
      const SizedBox(height: 6),
    ],
  ];

  @override
  void initState() {
    super.initState();
    if (widget.chapters == 0 && _number.text.isEmpty) _number.text = _next();
  }

  /// After the last one there.
  String _next() {
    final n = _into;
    if (n == null) return '1';
    var last = 0;
    for (final c in chaptersOf(n)) {
      final x = double.tryParse(c.number)?.floor() ?? 0;
      if (x > last) last = x;
    }
    return '${last == 0 ? chaptersOf(n).length + 1 : last + 1}';
  }

  @override
  void dispose() {
    for (final c in [_title, _author, _number, _volume, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _other() async {
    final n = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: context.vault,
        exclude: '',
        filter: (n) => !n.isFolder && isComicNote(n),
        hint: 'К какому комиксу добавить',
      ),
    );
    if (n == null || !mounted) return;
    setState(() {
      _into = n;
      if (widget.name.number.isEmpty) _number.text = _next();
    });
  }

  /// This chapter is there already.
  bool get _twice {
    final n = _into, no = _number.text.trim().replaceAll(',', '.');
    return n != null &&
        no.isNotEmpty &&
        chaptersOf(n)
            .any((c) => c.isOf(no, _volume.text.trim(), _name.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.chapters > 0;
    final dim = TextStyle(color: NColors.textDim, fontSize: 13);
    final node = widget.node;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?widget.head,
              if (widget.head == null)
                Text(
                  widget.only
                      ? 'Описание с сайта'
                      : many
                      ? 'Глав: ${widget.chapters}. Куда?'
                      : 'Куда скачать?',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 12),
              if (widget.about case final a?) ..._about(a),
              if (!many && widget.head == null && !widget.only) ...[
                SegmentedButton<bool>(
                  key: const Key('webAs'),
                  segments: const [
                    ButtonSegment(value: true, label: Text('Глава комикса')),
                    ButtonSegment(value: false, label: Text('Просто фото')),
                  ],
                  selected: {_comic},
                  onSelectionChanged: (x) => setState(() => _comic = x.single),
                ),
                const SizedBox(height: 12),
              ],
              if (_comic) ...[
                if (_into case final n?)
                  ListTile(
                    key: const Key('webInto'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_stories_outlined),
                    title: Text(n.displayTitle),
                    subtitle: Text('Сейчас глав: ${chaptersOf(n).length}'),
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      key: const Key('webOther'),
                      label: Text(
                        _into == null ? 'В комикс, который есть' : 'В другой',
                      ),
                      onPressed: _other,
                    ),
                    if (_into != null)
                      ActionChip(
                        key: const Key('webNew'),
                        label: const Text('Новый комикс'),
                        onPressed: () => setState(() {
                          _into = null;
                          if (widget.name.number.isEmpty) _number.text = '1';
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              if (_comic ? _into == null : node == null) ...[
                TextField(
                  key: const Key('webTitle'),
                  controller: _title,
                  decoration: InputDecoration(
                    labelText: _comic ? 'Название комикса' : 'Название',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('webAuthor'),
                  controller: _author,
                  decoration: const InputDecoration(
                    labelText: 'Автор (можно не писать)',
                  ),
                ),
                const SizedBox(height: 10),
              ] else if (!_comic)
                Text('В «${node!.displayTitle}», к фото', style: dim),
              if (_comic && !many && !widget.only) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('webNumber'),
                        controller: _number,
                        decoration: const InputDecoration(labelText: 'Глава'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        key: const Key('webVolume'),
                        controller: _volume,
                        decoration: const InputDecoration(labelText: 'Том'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('webName'),
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Название главы (можно не писать)',
                  ),
                ),
                if (!widget.ahead && widget.teach)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('webTeach'),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      icon: const Icon(Icons.double_arrow),
                      label: const Text('Нужны и следующие: показать вторую'),
                      onPressed: () => Navigator.pop(
                        context,
                        const WebPlace(teach: true, photos: false),
                      ),
                    ),
                  ),
                if (widget.ahead) ...[
                  const SizedBox(height: 12),
                  Text('И следующие главы', style: dim),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (n, words) in const [
                        (0, 'Только эта'),
                        (3, 'Ещё 3'),
                        (10, 'Ещё 10'),
                        (webAllAhead, 'До конца'),
                      ])
                        if (widget.rest == 0 || n < widget.rest || n > 900)
                          ChoiceChip(
                            key: Key('webMore_$n'),
                            label: Text(
                              n == webAllAhead && widget.rest > 0
                                  ? '$words: ${widget.rest}'
                                  : words,
                            ),
                            selected: _more == n,
                            onSelected: (_) => setState(() => _more = n),
                          ),
                    ],
                  ),
                  if (_more > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Браузер можно свернуть в уголок',
                        style: dim,
                      ),
                    ),
                ],
                if (_twice)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Глава ${_number.text.trim()} там уже есть. Эта станет '
                      'рядом, прежняя останется',
                      key: const Key('webTwice'),
                      style: dim,
                    ),
                  ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('webSave'),
                onPressed: () {
                  final no = _number.text.trim().replaceAll(',', '.');
                  // A number that is a word is the name of the chapter.
                  final counted = double.tryParse(no) != null;
                  Navigator.pop(
                    context,
                    WebPlace(
                      photos: !_comic,
                      only: _take == 'about',
                      about: {
                        if (widget.about case final a? when _take != 'chapters')
                          for (final k in a.data.keys)
                            if (_on(k) && (k != 'author' || _into != null)) k,
                        if (_instead && _on('about') && _has('about'))
                          webAboutInstead,
                      },
                      more: _comic && widget.ahead ? _more : 0,
                      into: _comic ? _into : node,
                      title: _title.text.trim(),
                      author: _author.text.trim(),
                      name: (
                        volume: _volume.text.trim(),
                        number: counted ? no : '',
                        name: _name.text.trim().isEmpty && !counted
                            ? no
                            : _name.text.trim(),
                      ),
                    ),
                  );
                },
                child: Text(_take == 'about' ? 'Взять описание' : widget.ok),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
