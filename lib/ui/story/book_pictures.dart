/// Pictures of a story put right: better ones found in another file of the
/// same book (or in its own one), the former kept to be brought back.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/book_reader.dart';
import '../../data/models.dart';
import '../../data/page_fix.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../manga/better_pages_screen.dart';
import '../manga/pages_screen.dart' show donorPages;
import 'story_add.dart' show busyWith, originalsOf, parseBook;

/// The cover and the illustrations of [n], in the order they are met.
List<Attachment> picturesOfStory(Node n) {
  final by = {
    for (final a in n.attachments)
      if (a.kind == AttachmentKind.image && a.hasBlob) a.id: a,
  };
  return [
    for (final id in {
      ...n.gallery,
      for (final s in storyParts(n))
        for (final b in s.blocks)
          if (b.kind == BlockKind.image) b.ref,
    })
      ?by[id],
  ];
}

/// Pictures of a book: its cover, then as they stand in the text.
List<PageSource> picturesOfBook(Book b) {
  final at = {for (final k in b.pics.keys) k: b.text.indexOf(k)};
  final keys = at.keys.where((k) => at[k]! >= 0).toList()
    ..sort((x, y) => at[x]!.compareTo(at[y]!));
  return [
    if (b.cover case final c?) PageSource('Обложка', () async => c),
    for (final (i, k) in keys.indexed)
      PageSource('Иллюстрация ${i + 1}', () async => b.pics[k]!),
  ];
}

/// Puts [by] (attachment → the picture for it) in place; the former stay.
/// Those that could not be written are counted.
Future<int> putPictures(
  Vault v,
  Node n,
  Map<Attachment, PageSource> by,
  Directory temp,
) async {
  var failed = 0;
  for (final MapEntry(key: a, value: s) in by.entries) {
    final f = File('${temp.path}/pic_${newId()}');
    try {
      await f.writeAsBytes(await s.read());
      final now = await v.replaceEdited(n, a, f, name: a.name);
      if (!await v.sameContent(f, now.id)) {
        await v.revertEdited(now);
        failed++;
      }
    } catch (_) {
      failed++;
    } finally {
      if (await f.exists()) await f.delete();
    }
  }
  await v.save(n);
  return failed;
}

/// What can be done with the pictures of [n]. True = they are others now.
Future<bool> bookPictures(BuildContext context, Node n) async {
  final vault = context.vault;
  final services = context.services;
  final mine = picturesOfStory(n);
  final own = originalsOf(n);
  final former = mine.where((a) => a.orig != null).toList();
  final weight = packSize(former.fold(0, (s, a) => s + (a.origSize ?? 0)));
  ListTile tile(
    BuildContext c,
    String key,
    IconData icon,
    String title, [
    String about = '',
  ]) => ListTile(
    key: Key('pics_$key'),
    leading: Icon(icon),
    title: Text(title),
    subtitle: about.isEmpty ? null : Text(about),
    onTap: () => Navigator.pop(c, key),
  );
  final what = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Картинки рассказа: ${mine.length}'),
              subtitle: Text(
                'Вместе весят ${packSize(mine.fold(0, (s, a) => s + a.size))}',
              ),
            ),
            tile(
              c,
              'file',
              Icons.auto_fix_high,
              'Взять получше из файла',
              'Та же книга в другом качестве (epub, fb2, docx), архив или PDF '
                  'с иллюстрациями',
            ),
            tile(
              c,
              'gallery',
              Icons.photo_library_outlined,
              'Взять получше из галереи',
            ),
            if (own.isNotEmpty)
              tile(
                c,
                'own',
                Icons.settings_backup_restore,
                'Сверить с исходным файлом',
                'Если при добавлении картинки сжались',
              ),
            if (former.isNotEmpty) ...[
              tile(c, 'back', Icons.undo, 'Вернуть прежние: ${former.length}'),
              tile(
                c,
                'drop',
                Icons.delete_outline,
                'Удалить прежние',
                'Освободится $weight',
              ),
            ],
          ],
        ),
      ),
    ),
  );
  if (what == null || !context.mounted) return false;
  if (what == 'back') {
    await busyWith(context, 'Возвращаю…', () async {
      for (final a in former) {
        await vault.revertEdited(a);
      }
    });
    if (context.mounted) showSnack(context, 'Прежние картинки на месте');
    return true;
  }
  if (what == 'drop') {
    final ok = await confirm(
      context,
      'Удалить прежние картинки?',
      message: 'Останутся те, что стоят сейчас. Вернуть прежние будет нельзя.',
      ok: 'УДАЛИТЬ',
      danger: true,
    );
    if (!ok) return false;
    for (final a in former) {
      await vault.dropOriginal(a);
    }
    if (context.mounted) showSnack(context, 'Освобождено $weight');
    return true;
  }

  final temp = await services.tempDir();
  final made = <File>[];
  final theirs = <PageSource>[];
  var name = '';
  try {
    final files = what == 'own'
        ? const <File>[]
        : what == 'gallery'
        ? await services.pickImages(compress: false)
        : await services.pickFiles();
    made.addAll(files);
    if (what != 'own' && files.isEmpty || !context.mounted) return false;
    String? why;
    await busyWith(context, 'Ищу картинки…', () async {
      try {
        for (final a in what == 'own' ? own : const <Attachment>[]) {
          name = a.name;
          final b = await parseBook(
            await vault.readAttachment(a.id),
            name: a.name,
          );
          theirs.addAll(picturesOfBook(b));
        }
        final others = <File>[];
        for (final f in files) {
          name = p.basename(f.path);
          // A PDF is taken by its pages, not as a text.
          if (looksLikeBook(name) && !name.toLowerCase().endsWith('.pdf')) {
            final b = await parseBook(await f.readAsBytes(), name: name);
            theirs.addAll(picturesOfBook(b));
          } else {
            others.add(f);
          }
        }
        if (others.isNotEmpty) {
          final got = await donorPages(
            services,
            others,
            made,
            () => context.mounted,
          );
          for (final (_, l) in got) {
            theirs.addAll(l);
          }
        }
      } catch (e) {
        why = e is BookError ? e.message : '$e';
      }
    });
    if (!context.mounted) return false;
    if (theirs.isEmpty) {
      showSnack(context, why ?? 'Картинок там не нашлось');
      return false;
    }
    final r = await Navigator.push<BetterPages>(
      context,
      MaterialPageRoute(
        builder: (_) => BetterPagesScreen(
          from: files.length > 1 ? 'Файлов: ${files.length}' : name,
          pictures: true,
          mine: [
            for (final a in mine)
              PageSource(a.name, () => vault.readAttachment(a.id)),
          ],
          theirs: theirs,
          facts: List.filled(mine.length, null),
        ),
      ),
    );
    if (r == null || r.by.isEmpty || !context.mounted) return false;
    var failed = 0;
    await busyWith(context, 'Заменяю…', () async {
      failed = await putPictures(vault, n, {
        for (final MapEntry(:key, :value) in r.by.entries)
          mine[key]: theirs[value],
      }, temp);
    });
    if (context.mounted) {
      showSnack(
        context,
        failed == 0
            ? 'Заменено: ${r.by.length}. Прежние можно вернуть в «Картинках»'
            : 'Заменено: ${r.by.length - failed}, не записалось: $failed',
      );
    }
    return true;
  } finally {
    for (final f in made) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
}
