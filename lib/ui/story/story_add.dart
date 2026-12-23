import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/book_reader.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../screens/editor_screen.dart';
import '../theme.dart';
import 'story_import.dart' show FoundTiles;

final _url = RegExp(r'^https?://\S+$', caseSensitive: false);

/// A link standing alone.
bool isLink(String s) => _url.hasMatch(s.trim());

/// "+ → Рассказ": stories are mostly kept from elsewhere, so it begins with
/// where from; to write one is the last choice.
Future<void> addStory(
  BuildContext context,
  String? parentId, {
  Map<String, Object>? preset,
}) async {
  final from = await _askSource(context, 'Новый рассказ');
  if (from == null || !context.mounted) return;
  if (from == 'write') {
    final vault = context.vault;
    final n = await vault.createNode(
      NodeType.note,
      parentId,
      template: 'story',
    );
    n.data['kind'] = ownKind;
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => EditorScreen(nodeId: n.id, isNew: true),
      ),
    );
    return;
  }
  final books = await _booksFrom(context, from);
  if (books == null || !context.mounted) return;
  final n = await keepBooks(context, books, parentId: parentId, preset: preset);
  if (n != null && context.mounted) await openNode(context, n);
}

/// Keeps [books]: several as stories of their own or as one, as the user
/// says; with [into] as its next parts. The story to open, if any.
Future<Node?> keepBooks(
  BuildContext context,
  List<Book> books, {
  String? parentId,
  Node? into,
  Map<String, Object>? preset,
}) async {
  if (books.isEmpty) return null;
  if (books.length > 1 && into == null) {
    final one = await _askTogether(context, books.length);
    if (one == null || !context.mounted) return null;
    if (!one) {
      await _keepAll(context, books, parentId, preset);
      return null;
    }
  }
  return _keepBook(
    context,
    _together(books),
    parentId: parentId,
    into: into,
    preset: preset,
  );
}

/// More of the story [node]: true when something was added.
Future<bool> addPartTo(
  BuildContext context,
  Node node, {
  required Future<void> Function() onWrite,
}) async {
  final from = await _askSource(context, 'Добавить часть', part: true);
  if (from == null || !context.mounted) return false;
  if (from == 'write') {
    await onWrite();
    return false;
  }
  final books = await _booksFrom(context, from);
  if (books == null || !context.mounted) return false;
  return await keepBooks(context, books, into: node) != null;
}

/// Shows [book] before it is kept: as a new story, or as the next parts of
/// [into]. Null = given up.
Future<Node?> _keepBook(
  BuildContext context,
  Book book, {
  String? parentId,
  Node? into,
  Map<String, Object>? preset,
}) => Navigator.push<Node>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        _KeepScreen(book: book, parentId: parentId, into: into, preset: preset),
  ),
);

Future<String?> _askSource(
  BuildContext context,
  String title, {
  bool part = false,
}) {
  ListTile tile(String v, IconData icon, String label, String about) =>
      ListTile(
        key: Key('from_$v'),
        leading: Icon(icon),
        title: Text(label),
        subtitle: Text(about),
        onTap: () => Navigator.pop(context, v),
      );
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(title, style: const TextStyle(fontSize: 18))),
            tile(
              'paste',
              Icons.content_paste,
              'Вставить текст',
              'То, что скопировано',
            ),
            tile(
              'file',
              Icons.upload_file,
              'Из файла',
              'fb2, epub, docx, txt, html — можно несколько',
            ),
            tile(
              'link',
              Icons.link,
              'По ссылке',
              'Текст возьмётся со страницы сайта',
            ),
            tile(
              'write',
              Icons.edit,
              'Написать самому',
              part ? 'Чистая часть' : 'Чистый лист',
            ),
          ],
        ),
      ),
    ),
  );
}

/// What the user picked, read; null = given up or nothing could be read
/// (said why).
Future<List<Book>?> _booksFrom(BuildContext context, String from) async {
  final services = context.services;
  switch (from) {
    case 'paste':
      final clip = (await services.pasteText()).trim();
      if (!context.mounted) return null;
      if (isLink(clip)) return _one(await bookFromLink(context, clip));
      // Something short is more likely a word copied for another reason.
      final text = clip.length >= 200
          ? clip
          : await Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => _PasteScreen(initial: clip)),
            );
      if (text == null || !context.mounted) return null;
      return _one(await bookFromText(context, text));
    case 'link':
      final clip = (await services.pasteText()).trim();
      if (!context.mounted) return null;
      final url = await promptText(
        context,
        'Ссылка на рассказ',
        initial: isLink(clip) ? clip : '',
        hint: 'https://…',
        keyboard: TextInputType.url,
        ok: 'ВЗЯТЬ',
      );
      if (url == null || url.trim().isEmpty || !context.mounted) return null;
      return _one(await bookFromLink(context, url.trim()));
    default:
      final files = await services.pickFiles();
      if (files.isEmpty || !context.mounted) return null;
      return booksFromFiles(context, [
        for (final f in files) (f, f.uri.pathSegments.last),
      ]);
  }
}

List<Book>? _one(Book? b) => b == null ? null : [b];

/// A big book is taken apart off the screen's thread.
Future<Book> _parse(Uint8List b, {String name = '', String type = ''}) =>
    b.length < 200 << 10
    ? Future.sync(() => readBook(b, name: name, type: type))
    : Isolate.run(() => readBook(b, name: name, type: type));

/// Reads [files] (with their names); those that cannot be read are named.
Future<List<Book>?> booksFromFiles(
  BuildContext context,
  List<(File, String)> files,
) async {
  final books = <Book>[];
  final failed = <String>[];
  await _busy(context, 'Читаю файл…', () async {
    for (final (f, name) in files) {
      try {
        books.add(await _parse(await f.readAsBytes(), name: name));
      } on BookError catch (e) {
        failed.add(files.length == 1 ? e.message : '$name: ${e.message}');
      } catch (_) {
        failed.add('$name: не читается');
      }
    }
  });
  if (failed.isNotEmpty && context.mounted) {
    await _say(context, 'Не получилось', failed.join('\n\n'));
  }
  return books.isEmpty ? null : books;
}

/// The story on the page at [url]; null when it could not be taken (said).
Future<Book?> bookFromLink(BuildContext context, String url) async {
  final services = context.services;
  if (!url.contains('://')) url = 'https://$url';
  // Browsers add where the selected words are.
  url = url.split('#:~:').first;
  Book? book;
  String? why;
  await _busy(context, 'Беру текст со страницы…', () async {
    try {
      final (bytes, type) = await services.fetchPage(url);
      final name = Uri.parse(url).pathSegments.lastOrNull ?? '';
      book = await _parse(bytes, name: name, type: type)
        ..source = url;
    } on BookError catch (e) {
      why = e.message;
    } on HttpException catch (e) {
      final m = e.message;
      why = m.contains('404')
          ? 'Такой страницы нет.'
          : m.contains('401') || m.contains('403') || m.contains('429')
          ? 'Сайт не отдаёт страницу приложениям: просит войти или проверяет, '
                'что вы человек.'
          : 'Сайт ответил ошибкой ($m).';
    } on FormatException {
      why = 'Это не похоже на ссылку.';
    } catch (_) {
      why = 'Страница не открылась — проверьте интернет.';
    }
  });
  if (!context.mounted) return null;
  final b = book;
  if (b == null) {
    await _say(
      context,
      'Текст не взялся',
      '$why\n\nОткройте страницу в браузере, скопируйте текст и выберите '
          '«Вставить текст» — или «Поделиться → Notty».',
    );
    return null;
  }
  return b;
}

/// Copied or shared words: the link a browser puts after them is where they
/// are from, and its quotes are not theirs.
Future<Book?> bookFromText(
  BuildContext context,
  String text, {
  String title = '',
}) async {
  var t = text.trim();
  var source = '';
  final end = RegExp(r'\s(https?://\S+)$').firstMatch(t);
  if (end != null) {
    source = end[1]!.split('#:~:').first;
    t = t.substring(0, end.start).trim();
    if (t.length > 1 && t.startsWith('"') && t.endsWith('"')) {
      t = t.substring(1, t.length - 1);
    }
  }
  final (clean, n) = tidyText(t.replaceAll(RegExp('[\uE000-\uF8FF]'), ''));
  if (clean.isEmpty) {
    showSnack(context, 'Текста нет');
    return null;
  }
  final b = Book(title: title.trim(), text: clean, source: source)..cleaned = n;
  // A short first line with no full stop, set apart: the name, and it need
  // not stand in the text again.
  final first = RegExp(r'^([^\n]{2,70})\n\n').firstMatch(clean);
  final line = first == null ? '' : plainText(first[1]!).trim();
  if (line.isNotEmpty &&
      !line.startsWith('#') &&
      !isPartHeading(line) &&
      !isSceneBreak(line) &&
      !RegExp(r'^[-–—]|[.,;:…]$').hasMatch(line) &&
      (b.title.isEmpty || _plain(b.title) == _plain(line))) {
    b
      ..title = line
      ..text = clean.substring(first!.end);
  }
  return b;
}

Future<void> _busy(
  BuildContext context,
  String what,
  Future<void> Function() work,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(what)),
        ],
      ),
    ),
  );
  unawaited(nav.push(route));
  try {
    await work();
  } finally {
    // Locked meanwhile: the dialog is gone with the rest.
    if (route.isActive) nav.removeRoute(route);
  }
}

Future<void> _say(BuildContext context, String title, String text) =>
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ПОНЯТНО'),
          ),
        ],
      ),
    );

/// Several files: true = one story of them, false = a story each.
Future<bool?> _askTogether(BuildContext context, int count) =>
    showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('Выбрано файлов: $count')),
            ListTile(
              key: const Key('booksEach'),
              leading: const Icon(Icons.auto_stories),
              title: const Text('Отдельные рассказы'),
              subtitle: const Text('Каждый файл — свой рассказ'),
              onTap: () => Navigator.pop(c, false),
            ),
            ListTile(
              key: const Key('booksOne'),
              leading: const Icon(Icons.library_books),
              title: const Text('Один рассказ'),
              subtitle: const Text('Файлы — его части по порядку'),
              onTap: () => Navigator.pop(c, true),
            ),
          ],
        ),
      ),
    );

/// Several books as one: each begins with its name, when it has no
/// chapters of its own.
Book _together(List<Book> books) {
  if (books.length == 1) return books.single;
  final out = StringBuffer();
  final all = Book(
    author: books.first.author,
    genres: books.first.genres,
    source: books.first.source,
  )..cover = books.map((b) => b.cover).nonNulls.firstOrNull;
  for (final b in books) {
    var text = b.text;
    // Each counts its pictures from the same letter.
    for (final MapEntry(:key, :value) in b.pics.entries.toList().reversed) {
      final ch = String.fromCharCode(0xE000 + all.pics.length);
      all.pics[ch] = value;
      // Letters above any book's own, so that none is changed twice.
      text = text.replaceAll(key, '\u{F0000}${all.pics.length - 1}\u{F0001}');
    }
    text = text.replaceAllMapped(
      RegExp('\u{F0000}(\\d+)\u{F0001}', unicode: true),
      (m) => String.fromCharCode(0xE000 + int.parse(m[1]!)),
    );
    if (findParts(text).firstOrNull?.title.isEmpty ?? true) {
      out.writeln('# ${b.title}');
    }
    out.writeln(text);
    all.cleaned += b.cleaned;
  }
  all.text = '$out';
  return all;
}

// ---- keeping ----

String _plain(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

String _start(String s) {
  final t = _plain(plainText(s));
  return t.length < 150 ? t : t.substring(0, 150);
}

/// The story there already is: from the same page, of the same beginning,
/// or of the same name and author.
Node? sameStory(Vault vault, Book b, {String? title}) {
  final name = _plain(title ?? b.title);
  final parts = findParts(b.text);
  final begins = parts.isEmpty ? '' : _start(parts.first.text);
  for (final n in vault.allNotes()) {
    if (!isStory(n)) continue;
    if (b.source.isNotEmpty && sourceOf(n)?.url == b.source) return n;
    final first = n.sections.where((s) => s.text.trim().isNotEmpty).firstOrNull;
    if (begins.length > 40 && first != null && _start(first.text) == begins) {
      return n;
    }
    if (name.isEmpty || _plain(n.title) != name) continue;
    final author = _plain(n.str('author'));
    if (author.isEmpty || b.author.isEmpty || author == _plain(b.author)) {
      return n;
    }
  }
  return null;
}

/// The page the story was taken from.
Attachment? sourceOf(Node n) => n.attachments
    .where((a) => a.kind == AttachmentKind.link && a.name == 'Источник')
    .firstOrNull;

/// Writes [found] of [book] into [n], pictures and all.
Future<void> _fill(
  Vault vault,
  PlatformServices services,
  Node n,
  Book book,
  List<FoundPart> found, {
  bool cover = true,
}) => services.whileBusy(() async {
  final dir = await services.tempDir();
  Future<Attachment> image(Uint8List b, String name) async {
    final raw = File('${dir.path}/story_${newId()}.jpg');
    await raw.writeAsBytes(b);
    final f = vault.settings.compressImages
        ? await services.compressImage(raw)
        : raw;
    try {
      return await vault.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: name,
      );
    } finally {
      for (final x in {raw.path, f.path}) {
        final file = File(x);
        if (await file.exists()) await file.delete();
      }
    }
  }

  final used = found.map((p) => p.text).join();
  final pics = <String, Block>{};
  for (final MapEntry(:key, :value) in book.pics.entries) {
    if (!used.contains(key)) continue;
    final a = await image(value, 'Иллюстрация ${pics.length + 1}');
    pics[key] = Block(kind: BlockKind.image, ref: a.id);
  }
  if (cover && book.cover != null) {
    n.gallery = [(await image(book.cover!, 'Обложка')).id, ...n.gallery];
  }
  addParts(n, found, DateTime.now(), pics: pics);
  if (book.source.isNotEmpty && sourceOf(n) == null) {
    await vault.addLink(n, book.source, name: 'Источник');
  }
  await vault.save(n);
});

Future<Node> _create(
  BuildContext context,
  Book book,
  List<FoundPart> found, {
  required String? parentId,
  required String title,
  required String author,
  required String status,
  Map<String, Object>? preset,
}) async {
  final vault = context.vault;
  final services = context.services;
  final n = await vault.createNode(
    NodeType.note,
    parentId,
    title: title,
    template: 'story',
  );
  if (preset != null) n.data.addAll(preset);
  if (author.isNotEmpty) n.data['author'] = author;
  if (status.isNotEmpty) n.data['status'] = status;
  if (book.genres.isNotEmpty) n.data['genres'] = book.genres;
  n.text = book.about;
  await _fill(vault, services, n, book, found);
  return n;
}

String _nameFor(Book b) {
  if (b.title.isNotEmpty) return b.title;
  final first = plainText(b.text)
      .split('\n')
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
  final l = first.trim();
  // «Глава 1» is no name for a story: better asked than guessed.
  if (l.startsWith('#') || isPartHeading(l)) return '';
  return l.length <= 60 ? l : '${l.substring(0, 60).trimRight()}…';
}

/// Every book a story of its own; those there already are left out.
Future<void> _keepAll(
  BuildContext context,
  List<Book> books,
  String? parentId,
  Map<String, Object>? preset,
) async {
  final had = <String>[];
  var kept = 0;
  await _busy(context, 'Сохраняю…', () async {
    for (final b in books) {
      if (!context.mounted) return;
      if (sameStory(context.vault, b) case final n?) {
        had.add(n.displayTitle);
        continue;
      }
      await _create(
        context,
        b,
        findParts(b.text),
        parentId: parentId,
        title: _nameFor(b),
        author: b.author,
        status: storyToRead,
        preset: preset,
      );
      kept++;
    }
  });
  if (!context.mounted) return;
  if (had.isEmpty) {
    showSnack(context, 'Сохранено рассказов: $kept');
  } else {
    await _say(
      context,
      'Сохранено: $kept',
      'Уже были, второй раз не добавлены:\n${had.join('\n')}',
    );
  }
}

/// A place to paste into, when nothing long is copied.
class _PasteScreen extends StatefulWidget {
  final String initial;
  const _PasteScreen({required this.initial});
  @override
  State<_PasteScreen> createState() => _PasteScreenState();
}

class _PasteScreenState extends State<_PasteScreen> {
  late final _c = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Текст рассказа'),
      actions: [
        TextButton(
          key: const Key('pasteOk'),
          onPressed: () => Navigator.pop(context, _c.text),
          child: const Text('ДАЛЬШЕ'),
        ),
      ],
    ),
    body: SafeArea(
      child: TextField(
        key: const Key('pasteField'),
        controller: _c,
        autofocus: true,
        expands: true,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textAlignVertical: TextAlignVertical.top,
        decoration: const InputDecoration(
          hintText: 'Вставьте сюда текст',
          contentPadding: EdgeInsets.all(16),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    ),
  );
}

/// What was read, before it is kept: name, author, where to, its parts.
class _KeepScreen extends StatefulWidget {
  final Book book;
  final String? parentId;
  final Node? into;
  final Map<String, Object>? preset;
  const _KeepScreen({
    required this.book,
    required this.parentId,
    required this.into,
    required this.preset,
  });
  @override
  State<_KeepScreen> createState() => _KeepScreenState();
}

class _KeepScreenState extends State<_KeepScreen> {
  Book get book => widget.book;
  late final _found = findParts(book.text);
  late final _keep = {for (var i = 0; i < _found.length; i++) i};
  late final _title = TextEditingController(
    text: widget.into == null ? _nameFor(book) : _partTitle(),
  );
  late final _author = TextEditingController(text: book.author);
  late String? _parent = widget.parentId;
  late String _status = widget.preset?['status'] as String? ?? storyToRead;
  Node? _same;
  bool _ready = false;
  bool _saving = false;

  /// One chapter taken from a page is called as the page is.
  String _partTitle() {
    if (_found.length != 1) return '';
    final own = _found.single.title;
    if (own.isNotEmpty) return own;
    return _plain(book.title) == _plain(widget.into!.title) ? '' : book.title;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _look();
  }

  void _look() => _same = widget.into == null
      ? sameStory(context.vault, book, title: _title.text)
      : null;

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final nav = Navigator.of(context);
    var found = joinUnticked(_found, _keep);
    final into = widget.into;
    final Node n;
    if (into == null) {
      n = await _create(
        context,
        book,
        found,
        parentId: _parent,
        title: _title.text.trim(),
        author: _author.text.trim(),
        status: _status,
        preset: widget.preset,
      );
    } else {
      if (found.length == 1) {
        found = [
          FoundPart(
            _title.text.trim(),
            found.single.text,
            volume: found.single.volume,
          ),
        ];
      }
      n = into;
      await _fill(
        context.vault,
        context.services,
        n,
        book,
        found,
        cover: false,
      );
      // There is something new in it.
      if (n.str('status') == storyRead) {
        n.data['status'] = storyReading;
        await _vaultOf?.save(n);
      }
    }
    if (nav.mounted) nav.pop(n);
  }

  Vault? get _vaultOf => mounted ? context.vault : null;

  Future<void> _folder() async {
    final r = await pickFolder(
      context,
      context.vault,
      title: 'Куда сохранить?',
      start: _parent,
    );
    if (r == null || !r.$1 || !mounted) return;
    setState(() => _parent = r.$2);
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: NColors.textDim);
    final into = widget.into;
    final words = countWords(plainText(book.text));
    final many = _found.length > 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          into == null ? 'Новый рассказ' : 'В «${into.displayTitle}»',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
        children: [
          if (_same case final same?)
            Card(
              key: const Key('sameStory'),
              color: NColors.panel,
              margin: const EdgeInsets.only(bottom: 16),
              child: ListTile(
                leading: Icon(Icons.info_outline, color: context.accent),
                title: Text('Похоже, он уже есть: «${same.displayTitle}»'),
                subtitle: const Text('Нажмите, чтобы открыть его'),
                onTap: () => unawaited(openNode(context, same)),
              ),
            ),
          if (into == null || !many)
            TextField(
              key: const Key('keepTitle'),
              controller: _title,
              decoration: InputDecoration(
                labelText: into == null ? 'Название' : 'Название части',
                hintText: into == null ? 'Как называется рассказ?' : null,
              ),
              onChanged: (_) => setState(_look),
            ),
          if (into == null) ...[
            const SizedBox(height: 8),
            TextField(
              key: const Key('keepAuthor'),
              controller: _author,
              decoration: const InputDecoration(labelText: 'Автор'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final s in storyStatuses.take(4))
                  ChoiceChip(
                    key: Key('keep_$s'),
                    label: Text(s),
                    selected: _status == s,
                    onSelected: (on) => setState(() => _status = on ? s : ''),
                  ),
              ],
            ),
            ListTile(
              key: const Key('keepFolder'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder, color: NColors.yellow),
              title: Text(
                context.vault.get(_parent)?.displayTitle ?? 'Главная',
              ),
              trailing: const Text('Изменить'),
              onTap: _folder,
            ),
          ],
          const SizedBox(height: 8),
          Text(
            [
              if (many) partsLabel(_keep.length),
              wordsLabel(words),
              'читать ${readingTime(words)}',
              if (book.pics.isNotEmpty) 'картинок ${book.pics.length}',
              if (book.cleaned > 0) 'лишних строк убрано ${book.cleaned}',
            ].join(' · '),
            key: const Key('keepTotal'),
            style: dim,
          ),
          const SizedBox(height: 8),
          if (many) ...[
            Text(
              'Если строка — не начало части, снимите галочку: кусок '
              'останется в предыдущей.',
              style: dim,
            ),
            FoundTiles(
              found: _found,
              keep: _keep,
              onChanged: () => setState(() {}),
            ),
          ] else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: NColors.panel,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                plainText(book.text),
                maxLines: 14,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(height: 1.4),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            8,
            12,
            8 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FilledButton(
            key: const Key('keepOk'),
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? 'Сохраняю…'
                  : into != null
                  ? 'Добавить'
                  : _same != null
                  ? 'Всё равно сохранить'
                  : 'Сохранить',
            ),
          ),
        ),
      ),
    );
  }
}

/// Which story the next part goes to; null = given up.
Future<Node?> pickStory(BuildContext context) {
  final list = context.vault.allNotes().where(isStory).toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return showModalBottomSheet<Node>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('К какому рассказу?')),
            for (final n in list)
              ListTile(
                key: Key('toStory_${n.id}'),
                leading: const Icon(Icons.auto_stories),
                title: Text(n.displayTitle),
                subtitle: Text(
                  [
                    if (n.str('author').isNotEmpty) n.str('author'),
                    partsLabel(n.sections.length),
                  ].join(' · '),
                ),
                onTap: () => Navigator.pop(c, n),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Tells of blank lines taken out, with the way back.
void dropBlanksOf(BuildContext context, Node n, VoidCallback changed) {
  final vault = context.vault;
  final count = extraBlanks(n);
  final old = n.clone().sections;
  dropExtraBlanks(n);
  changed();
  Toasts.instance.show(
    'Лишних строк убрано: $count',
    action: ToastAction('ВЕРНУТЬ', () {
      if (vault.isDisposed || vault.get(n.id) == null) return;
      n.sections = old;
      unawaited(vault.save(n));
      changed();
    }),
  );
}
