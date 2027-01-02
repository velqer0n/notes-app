/// A comic out of picked photos: a note with a hundred pictures by one
/// author, eight of them are pages of one story.
library;

import 'dart:async';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../widgets/move_grid.dart';
import '../../data/common_data.dart';
import '../../data/author_of.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show firstPageCover, putChapter;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show EncryptedImage, NotePickerDialog, formatSize;
import '../widgets/media_gallery.dart' show trashMedia;
import '../widgets/media_grid.dart' show MediaItem;
import '../web/web_where.dart';
import 'comic_about.dart';
import 'pages_screen.dart' show openPages, photoSources;

/// Can [items] be pages.
bool canBeComic(List<MediaItem> items) =>
    items.isNotEmpty &&
    items.every((it) => it.$2.kind == AttachmentKind.image && it.$2.hasBlob);

/// [photos] in their order as the pages of one chapter of [to].
Future<Chapter> photosToChapter(
  Vault v,
  Node to,
  Chapter c,
  List<Attachment> photos,
  Directory temp, {
  void Function(double share)? progress,
}) async {
  final made = File(p.join(temp.path, 'ch_${newId()}.zip'));
  try {
    final z = await ZipOut.create(made);
    var whole = false;
    try {
      for (final (i, a) in photos.indexed) {
        final ext = p.extension(a.name).toLowerCase();
        final page = File(p.join(temp.path, 'page_${newId()}'));
        try {
          await v.exportAttachment(a.id, page);
          await z.addFile(
            '${'${i + 1}'.padLeft(4, '0')}'
            '${isPageName('1$ext') ? ext : '.jpg'}',
            page,
          );
        } finally {
          if (await page.exists()) await page.delete();
        }
        progress?.call((i + 1) / photos.length);
      }
      whole = true;
    } finally {
      await z.close(whole: whole);
    }
    // Every photo has become a page: they may be taken away after this.
    if ((await PageZip.open(FileSource(made))).pages().length !=
        photos.length) {
      throw const FileSystemException('pages');
    }
    await putChapter(v, to, c, await v.importFile(made));
    return c;
  } finally {
    if (await made.exists()) await made.delete();
  }
}

/// Asks what the comic is called and whose it is, and makes it beside the
/// note of the photos. False = nothing was made.
Future<bool> makeComic(BuildContext context, List<MediaItem> picked) async {
  final v = context.vault;
  final from = {for (final it in picked) it.$1.id: it.$1}.values.toList();
  // What is behind a lock stays behind it.
  final home =
      from.where((n) => v.path(n.id).any((f) => f.isLocked)).firstOrNull ??
      from.first;
  final one = from.length == 1 ? from.single : null;
  final about = <String, dynamic>{};
  String? note;
  if (one != null) {
    for (final k in comicFields.keys) {
      final x = comicField(one, k);
      if (x != null && k != 'aliases') about[k] = x;
    }
    final folder = authorHere(v, one.parentId);
    if ('${about['author'] ?? ''}'.isEmpty && folder.isNotEmpty) {
      about['author'] = folder;
    }
    if ('${about['author'] ?? ''}'.isEmpty &&
        one.data['template'] == null &&
        one.title.trim().isNotEmpty) {
      about['author'] = one.title.trim();
      note = 'Автор взят из названия заметки — поправьте, если это не он';
    }
  }
  final pages = [...picked];
  final plan = _Plan();
  // Photos that lie in a comic are its next chapter.
  final inside = isComicNote(one);
  WebPlace? place;
  if (inside) {
    plan.take = true;
    place = await askWebPlace(
      context,
      node: one,
      parentId: one!.parentId,
      title: one.title,
      head: _Pages(pages, plan, inside: true),
      ok: 'Сделать главой',
    );
    if (plan.chapter && context.mounted) {
      return _intoChapter(context, one, pages, plan);
    }
    if (place == null || !context.mounted) return false;
  }
  final said = inside
      ? (place!.title, <String, dynamic>{'author': ?_word(place.author)})
      : await editComicAbout(
          context,
          '',
          about,
          known: knownAbout(v),
          folder: authorOfFolder(v, home.parentId),
          note: note,
          head: _Pages(pages, plan),
        );
  if (!context.mounted) return false;
  if (plan.chapter) return _intoChapter(context, null, pages, plan);
  Node? to = place?.into;
  var number = '';
  if (plan.existing) {
    to = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: v,
        exclude: '',
        filter: (n) => !n.isFolder && chaptersOf(n).isNotEmpty,
        rank: (n) =>
            n.parentId == home.parentId ||
                n.data['author'] != null && n.data['author'] == about['author']
            ? 1
            : 0,
        hint: 'К какому комиксу добавить',
      ),
    );
    if (to == null || !context.mounted) return false;
    var next = 0;
    for (final c in chaptersOf(to)) {
      final n = double.tryParse(c.number)?.floor() ?? 0;
      if (n > next) next = n;
    }
    String tidy(String x) => x.trim().replaceAll(',', '.');
    final had = {
      for (final c in chaptersOf(to))
        if (c.number.isNotEmpty) c.number,
    };
    final got = await promptText(
      context,
      'Номер главы',
      initial: '${next == 0 ? chaptersOf(to).length + 1 : next + 1}',
      ok: 'ДОБАВИТЬ',
      check: (x) => had.contains(tidy(x)) ? 'Такая глава там уже есть' : null,
    );
    if (got == null || !context.mounted) return false;
    number = tidy(got);
  } else if (said == null) {
    return false;
  }
  final temp = await context.services.tempDir();
  if (!context.mounted) return false;
  final nav = Navigator.of(context, rootNavigator: true);
  final done = ValueNotifier(0.0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Собираю комикс'),
        content: ValueListenableBuilder(
          valueListenable: done,
          builder: (_, x, _) => LinearProgressIndicator(value: x),
        ),
      ),
    ),
  );
  final fresh = to == null;
  try {
    if (to == null) {
      final author = '${said!.$2['author'] ?? ''}';
      to = await v.createNode(
        NodeType.note,
        home.parentId,
        title: said.$1.isNotEmpty
            ? said.$1
            : author.isEmpty
            ? 'Комикс'
            : 'Комикс · $author',
        template: 'title',
      );
      to.data.addAll({...said.$2}..remove('tags'));
      to.tags = [for (final x in said.$2['tags'] as List? ?? const []) '$x'];
      fillFromFolders(v, to);
      if (to.str('kind').isEmpty) to.data['kind'] = 'Манга';
      await v.save(to);
    }
    // A number that is a word is the name of the chapter.
    final counted = double.tryParse(number) != null;
    await photosToChapter(
      v,
      to,
      Chapter(
        id: newId(),
        volume: place?.name.volume ?? '',
        number: place?.name.number ?? (counted ? number : ''),
        name: place != null && '${place.name.number}${place.name.name}' != ''
            ? place.name.name
            : counted
            ? ''
            : number.isNotEmpty
            ? number
            : fresh
            ? to.title
            : 'Глава ${chaptersOf(to).length + 1}',
      ),
      [for (final it in pages) it.$2],
      temp,
      progress: (x) => done.value = x,
    );
    if (fresh) await firstPageCover(v, to, temp);
  } catch (_) {
    // Nothing half made is left behind.
    if (fresh && to != null && chaptersOf(to).isEmpty) {
      await v.trash(to.id);
    }
    nav.pop();
    Toasts.instance.show('Комикс не собрался. Фото остались на месте');
    return false;
  }
  if (plan.take) await trashMedia(v, pages);
  nav.pop();
  final made = to;
  Toasts.instance.show(
    '${fresh ? 'Комикс собран' : 'Глава добавлена'}: '
    'страниц ${pages.length}'
    '${plan.take ? '. Фото — в корзине файлов' : ''}',
    action: ToastAction('ОТКРЫТЬ', () {
      if (nav.mounted) openNode(nav.context, made);
    }),
  );
  return true;
}

/// [pages] put at the end of a chapter that is there; where they stand and
/// whether it is kept is decided among its pages.
Future<bool> _intoChapter(
  BuildContext context,
  Node? comic,
  List<MediaItem> pages,
  _Plan plan,
) async {
  final v = context.vault;
  final n =
      comic ??
      await showDialog<Node>(
        context: context,
        builder: (_) => NotePickerDialog(
          vault: v,
          exclude: '',
          filter: (n) => !n.isFolder && chaptersOf(n).any((c) => !c.away),
          hint: 'В каком комиксе глава',
        ),
      );
  if (n == null || !context.mounted) return false;
  final all = [
    for (final c in chaptersOf(n))
      if (!c.away) c,
  ];
  final c = all.length == 1
      ? all.single
      : await showDialog<Chapter>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('В какую главу?'),
            contentPadding: const EdgeInsets.only(top: 12),
            content: SizedBox(
              width: 420,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: all.length,
                itemBuilder: (_, i) => ListTile(
                  key: Key('intoChapter_$i'),
                  title: Text(all[i].label),
                  subtitle: Text('${all[i].pages} стр.'),
                  onTap: () => Navigator.pop(c, all[i]),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('ОТМЕНА'),
              ),
            ],
          ),
        );
  if (c == null || !context.mounted) return false;
  final done = await openPages(
    context,
    n,
    c,
    add: -1,
    photos: photoSources(v, [for (final it in pages) it.$2]),
  );
  if (done && plan.take) await trashMedia(v, pages);
  return done;
}

String? _word(String s) => s.isEmpty ? null : s;

class _Plan {
  /// Pages of a comic there is.
  bool existing = false;

  /// Pages of a chapter there is.
  bool chapter = false;

  /// The photos leave the note.
  bool take = false;
}

/// The pages in order, dragged to another place by hand.
class _Pages extends StatefulWidget {
  final List<MediaItem> pages;
  final _Plan plan;

  /// They go into the comic they lie in.
  final bool inside;
  const _Pages(this.pages, this.plan, {this.inside = false});

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  Future<void> _wide() async {
    final l = widget.pages;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (c) => StatefulBuilder(
          builder: (c, redraw) => Scaffold(
            appBar: AppBar(
              title: const Text('Порядок страниц'),
              actions: [
                TextButton(
                  key: const Key('orderDone'),
                  onPressed: () => Navigator.pop(c),
                  child: const Text('ГОТОВО'),
                ),
              ],
            ),
            body: OrderGrid<MediaItem>(
              items: l,
              onOrder: (next) => redraw(
                () => l
                  ..clear()
                  ..addAll(next),
              ),
              face: (x, _) =>
                  EncryptedImage(attachmentId: x.$2.id, cacheWidth: 300),
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.pages;
    final size = l.fold(0, (n, it) => n + it.$2.size);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.inside
              ? 'Глава из фото: ${l.length}'
              : 'Комикс из выбранных: ${l.length}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(
          l.length > 1
              ? 'Страницы в том порядке, как выбирали. Подержите и потяните, '
                    'чтобы переставить'
              : 'Одна страница',
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 122,
          child: ReorderableListView.builder(
            key: const Key('comicPages'),
            scrollDirection: Axis.horizontal,
            itemCount: l.length,
            onReorderItem: (from, to) =>
                setState(() => l.insert(to, l.removeAt(from))),
            itemBuilder: (_, i) => Padding(
              key: ValueKey('comicPage_${l[i].$2.id}'),
              padding: const EdgeInsets.only(right: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 84,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      EncryptedImage(attachmentId: l[i].$2.id, cacheWidth: 260),
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (l.length > 4)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('comicOrder'),
              icon: const Icon(Icons.grid_view, size: 18),
              label: const Text('Расставить на весь экран'),
              onPressed: () => unawaited(_wide()),
            ),
          ),
        CheckboxListTile(
          key: const Key('comicTake'),
          contentPadding: EdgeInsets.zero,
          value: widget.plan.take,
          title: const Text('Убрать эти фото из заметки'),
          subtitle: Text(
            widget.plan.take
                ? 'Уйдут в корзину файлов, оттуда можно вернуть'
                : 'Останутся и там, и в комиксе: ещё ${formatSize(size)}',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          onChanged: (x) => setState(() => widget.plan.take = x ?? false),
        ),
        if (!widget.inside)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('comicExisting'),
              icon: const Icon(Icons.playlist_add),
              label: const Text('Добавить главой к имеющемуся комиксу'),
              onPressed: () {
                widget.plan.existing = true;
                Navigator.pop(context);
              },
            ),
          ),
        if (!widget.inside || chaptersOf(l.first.$1).any((c) => !c.away))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('comicToChapter'),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Добавить в главу, которая уже есть'),
              onPressed: () {
                widget.plan.chapter = true;
                Navigator.pop(context);
              },
            ),
          ),
        const SizedBox(height: 6),
      ],
    );
  }
}
