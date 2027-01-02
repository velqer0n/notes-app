import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'manga/manga_archive_ui.dart' show takeBackFiles;
import 'manga/phone_folder_screen.dart';
import '../data/day_log.dart' show keepFolder, lastFolders;
import '../data/folder_pack.dart' show packExtension;
import '../data/book_reader.dart';
import '../data/models.dart';
import '../data/story.dart';
import '../data/templates.dart' show addWords;
import '../data/web_photos.dart' show addressIn;
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'folder_pack_ui.dart' show importFolderFlow;
import 'parts/join_flow.dart';
import 'dialogs/dialogs.dart';
import 'files/guest_screen.dart';
import 'media_add.dart';
import 'navigation.dart';
import 'story/story_add.dart';
import 'screens/translator_screen.dart';
import 'theme.dart';
import 'web/web_photos_screen.dart' show openWebPhotos;
import 'widgets/note_multi_picker.dart';
import 'widgets/photo_gallery.dart' show hasGallery;

final _url = RegExp(r'^https?://\S+$');

/// "Поделиться → Notty": asks where to put what another app shared, then
/// imports it (encrypted) and removes the temporary copies.
Future<String?> _partsOrFiles(
  BuildContext context,
  int n, {
  required bool packs,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(n == 1 ? 'Файл папки Notty' : 'Похоже на части: $n'),
        ),
        ListTile(
          key: const Key('shareParts'),
          leading: Icon(packs ? Icons.download : Icons.join_full),
          title: Text(packs ? 'Загрузить в Notty' : 'Собрать в один файл'),
          onTap: () => Navigator.pop(c, 'take'),
        ),
        ListTile(
          key: const Key('sharePartsAsIs'),
          leading: const Icon(Icons.attach_file),
          title: Text(n == 1 ? 'Оставить файлом' : 'Добавить как есть'),
          onTap: () => Navigator.pop(c, 'files'),
        ),
      ],
    ),
  ),
);

Future<void> receiveShared(BuildContext context, SharedData d) async {
  final vault = context.vault;
  // Chapters sent to the archive before: they know their places.
  // Pictures, videos and texts are never such files: not looked into.
  final media = RegExp('^(image|video|audio|text)/');
  if (d.files.isNotEmpty &&
      !d.files.any((f) => media.hasMatch(f.mime)) &&
      await takeBackFiles(context, [for (final f in d.files) File(f.path)], (
        f,
      ) async {
        if (await f.exists()) await f.delete();
      })) {
    return;
  }
  if (!context.mounted) return;
  // A folder of Notty, or parts of any big file: loaded or put together.
  bool isPack(SharedFile f) => f.name.toLowerCase().endsWith('.$packExtension');
  if (d.files.isNotEmpty) {
    final packs = d.files.every(isPack);
    final several = d.files.length > 1;
    // One part of an archive or a comic is a file like any other.
    if (packs ||
        several &&
            // Photos and videos are never looked into: there may be hundreds.
            !d.files.any((f) => media.hasMatch(f.mime)) &&
            await areParts([for (final f in d.files) (f.name, File(f.path))])) {
      if (!context.mounted) return;
      final r = d.view && packs && !several
          ? 'take'
          : await _partsOrFiles(context, d.files.length, packs: packs);
      if (r == null) return d.giveUp();
      if (!context.mounted) return;
      if (r == 'take') {
        final picked = [
          for (final (i, f) in d.files.indexed)
            PickedFile(
              File(f.path),
              // What came from the computer stays there till deleted.
              i == 0 ? d.giveUp : () async {},
              name: f.name,
            ),
        ];
        return several
            ? joinPartsFlow(context, given: picked)
            : importFolderFlow(context, null, picked: picked);
      }
    }
    if (!context.mounted) return;
  }
  if (d.view && d.files.isNotEmpty) return openGuest(context, d);
  // «Открыть в Notty» of the little translator.
  if (d.view) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => TranslatorScreen(text: d.text.trim())),
    );
    return;
  }
  final zips =
      d.files.isNotEmpty &&
      d.files.every(
        (f) =>
            RegExp(r'\.(zip|cbz|pdf|rar|cbr|7z|cb7)$')
                .hasMatch(f.name.toLowerCase()),
      );
  final text = d.text.trim();
  final link = d.files.isEmpty && RegExp('https?://').hasMatch(text)
      ? addressIn(text)
      : null;
  final images = d.files.where((f) => f.isImage).length;
  final others = d.files.length - images;
  final what = [
    if (text.isNotEmpty) _url.hasMatch(text) ? 'ссылка' : 'текст',
    if (images > 0) '$images фото',
    if (others > 0) '$others ${manyWord(others, 'файл', 'файла', 'файлов')}',
  ].join(', ');
  // Words, a page or book files may be a story.
  final books = [
    for (final f in d.files)
      if (looksLikeBook(f.name)) (File(f.path), f.name),
  ];
  final story =
      images == 0 &&
      books.length == d.files.length &&
      (books.isNotEmpty || text.isNotEmpty);
  final hasStories = story && vault.allNotes().any(isStory);
  // What is surely one is offered first.
  final sure = books.isNotEmpty || text.length > 400;
  final storyTiles = [
    if (story)
      ListTile(
        key: const Key('shareStory'),
        leading: const Icon(Icons.auto_stories),
        title: const Text('Рассказ'),
        subtitle: Text(
          _url.hasMatch(text) && books.isEmpty
              ? 'текст возьмётся со страницы'
              : 'новый, для чтения',
        ),
        onTap: () => Navigator.pop(context, 'story'),
      ),
    if (hasStories)
      ListTile(
        key: const Key('sharePart'),
        leading: const Icon(Icons.library_add),
        title: const Text('Следующая часть к рассказу…'),
        onTap: () => Navigator.pop(context, 'part'),
      ),
  ];
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('Сохранить в Notty'),
              subtitle: Text(what),
            ),
            if (text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            if (zips)
              ListTile(
                key: const Key('shareManga'),
                leading: const Icon(Icons.auto_stories),
                title: const Text('Манга, манхва или комикс'),
                subtitle: const Text('главы соберутся в тайтл, для чтения'),
                onTap: () => Navigator.pop(c, 'manga'),
              ),
            if (link != null && isTextSite(link))
              ListTile(
                key: const Key('shareTale'),
                leading: const Icon(Icons.auto_stories_outlined),
                title: const Text('Взять рассказ с сайта'),
                subtitle: const Text('части на выбор, без рекламы и отзывов'),
                onTap: () => Navigator.pop(c, 'tale'),
              )
            else if (link != null)
              ListTile(
                key: const Key('shareWhole'),
                leading: const Icon(Icons.library_books_outlined),
                title: const Text('Скачать комикс целиком'),
                subtitle: const Text('все главы, которых ещё нет, по порядку'),
                onTap: () => Navigator.pop(c, 'whole'),
              ),
            if (link != null)
              ListTile(
                key: const Key('shareArticle'),
                leading: const Icon(Icons.article_outlined),
                title: const Text('Сохранить статью или рецепт'),
                subtitle: const Text('текст с картинками, без рекламы и меню'),
                onTap: () => Navigator.pop(c, 'article'),
              ),
            if (link != null)
              ListTile(
                key: const Key('shareWeb'),
                leading: const Icon(Icons.travel_explore),
                title: const Text('Собрать фото, главы или файлы'),
                subtitle: const Text('страница откроется здесь'),
                onTap: () => Navigator.pop(c, 'web'),
              ),
            if (sure) ...storyTiles,
            ListTile(
              key: const Key('shareNew'),
              leading: const Icon(Icons.note_add),
              title: const Text('Новая заметка на Главной'),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            for (final f in lastFolders(vault))
              ListTile(
                key: Key('shareIn_${f.id}'),
                leading: const Icon(Icons.folder_open),
                title: Text(
                  'Новая заметка в «${f.displayTitle}»',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(c, 'in:${f.id}'),
              ),
            ListTile(
              key: const Key('shareFolder'),
              leading: const Icon(Icons.create_new_folder),
              title: const Text('Новая заметка в папке…'),
              onTap: () => Navigator.pop(c, 'folder'),
            ),
            ListTile(
              key: const Key('shareMaybe'),
              leading: const Icon(Icons.lightbulb_outline),
              title: const Text('Может посмотрю'),
              subtitle: const Text('новый тайтл: что зацепило — эта ссылка'),
              onTap: () => Navigator.pop(c, 'maybe'),
            ),
            ListTile(
              key: const Key('shareExisting'),
              leading: const Icon(Icons.playlist_add),
              title: Text(
                images > 0
                    ? 'Добавить в заметку… (фото — в галерею персонажа)'
                    : 'Добавить в заметку…',
              ),
              onTap: () => Navigator.pop(c, 'existing'),
            ),
            if (!sure) ...storyTiles,
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || r == null) {
    await d.giveUp();
    return;
  }
  if (r == 'web' || r == 'whole' || r == 'tale' || r == 'article') {
    await d.discard();
    if (context.mounted) {
      await openWebPhotos(
        context,
        look: link,
        whole: r == 'whole',
        text: r == 'tale',
        article: r == 'article',
      );
    }
    return;
  }
  if (r == 'manga') {
    // The screen takes the files over and removes them.
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PhoneFolderScreen(
          parentId: null,
          files: d.stays
              ? null
              : [for (final f in d.files) (File(f.path), f.name)],
          given: d.stays
              ? [for (final f in d.files) (File(f.path), f.name)]
              : null,
          onTaken: d.stays ? d.taken : null,
        ),
      ),
    );
    return;
  }
  if (r == 'story' || r == 'part') {
    var kept = false;
    try {
      kept = await _shareStory(context, d, books, part: r == 'part');
    } finally {
      await (kept ? d.discard() : d.giveUp());
    }
    return;
  }
  Node? target;
  var isNew = false;
  var maybe = false;
  if (r == 'existing') {
    final picked = await pickNotes(context, vault, exclude: '');
    target = picked == null || picked.isEmpty ? null : picked.first;
  } else if (r == 'maybe') {
    final name = await promptText(
      context,
      'Как называется?',
      hint: 'можно потом',
      ok: 'ГОТОВО',
    );
    if (name == null) {
      await d.giveUp();
      return;
    }
    target = await vault.createNode(
      NodeType.note,
      null,
      title: name.trim(),
      template: 'title',
    );
    target.data['status'] = 'Может быть';
    if (text.isNotEmpty) {
      target.data[_url.hasMatch(text) ? 'hookUrl' : 'hook'] = text;
    }
    isNew = true;
    maybe = true;
  } else {
    String? parent;
    if (r.startsWith('in:')) {
      parent = r.substring(3);
      keepFolder(vault, parent);
    } else if (r == 'folder') {
      final p = await pickFolder(context, vault, title: 'В какую папку?');
      if (p == null || !p.$1) {
        await d.giveUp();
        return;
      }
      parent = p.$2;
    }
    target = await vault.createNode(NodeType.note, parent, title: _titleFor(d));
    isNew = true;
  }
  if (target == null || !context.mounted) {
    await d.giveUp();
    return;
  }
  final n = target;
  await context.services.whileBusy(() async {
    if (text.isNotEmpty && !maybe) {
      if (_url.hasMatch(text)) {
        await vault.addLink(n, text);
      } else if (!(isNew && text == n.title)) {
        // In an account or a person it goes where their words are seen.
        addWords(n, text);
      }
    }
    await vault.save(n);
  });
  final batch = d.files.isEmpty || !context.mounted
      ? null
      : await addFilesTo(
          context,
          n,
          [for (final f in d.files) File(f.path)],
          names: [for (final f in d.files) f.name],
          as: [
            for (final f in d.files)
              f.isImage
                  ? AttachmentKind.image
                  : f.isAudio
                  ? AttachmentKind.audio
                  : f.isVideo
                  ? AttachmentKind.video
                  : AttachmentKind.file,
          ],
          gallery: hasGallery(n),
        );
  if (batch == null) {
    await d.giveUp();
  } else {
    // Saved while the note is open already.
    unawaited(batch.gone.then((_) => d.discard()));
    if (maybe) {
      // A frame shared for "may watch" becomes its picture.
      unawaited(
        batch.tried.then((_) async {
          final first = batch.added
              .where((a) => a.kind == AttachmentKind.image)
              .firstOrNull;
          final now = vault.get(n.id);
          if (first == null || now == null) return;
          if (now.data['photoId'] != null) return;
          now.data['photoId'] = first.id;
          await vault.save(now);
        }),
      );
    }
  }
  if (context.mounted) await openNode(context, n);
}

Future<bool> _shareStory(
  BuildContext context,
  SharedData d,
  List<(File, String)> files, {
  required bool part,
}) async {
  final into = part ? await pickStory(context) : null;
  if (part && into == null || !context.mounted) return false;
  final text = d.text.trim();
  final List<Book>? books;
  if (files.isNotEmpty) {
    books = await booksFromFiles(context, files);
  } else {
    final b = isLink(text)
        ? await bookFromLink(context, text)
        : await bookFromText(context, text, title: d.subject);
    books = b == null ? null : [b];
  }
  if (books == null || !context.mounted) return false;
  final n = await keepBooks(context, books, into: into);
  if (n != null && context.mounted) unawaited(openNode(context, n));
  return n != null;
}

/// Subject, the first line of the text, a link's site or "Фото".
String _titleFor(SharedData d) {
  if (d.subject.trim().isNotEmpty) return _cut(d.subject.trim());
  final text = d.text.trim();
  if (_url.hasMatch(text)) {
    final u = Uri.tryParse(text);
    return u?.host.replaceFirst('www.', '') ?? 'Ссылка';
  }
  if (text.isNotEmpty) return _cut(text.split('\n').first.trim());
  final images = d.files.where((f) => f.isImage).length;
  if (images == d.files.length) return images == 1 ? 'Фото' : 'Фото ($images)';
  return _cut(d.files.first.name);
}

String _cut(String s) => s.length <= 60 ? s : '${s.substring(0, 60)}…';
