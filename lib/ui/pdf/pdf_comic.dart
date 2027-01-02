/// «Читать как комикс»: the pages of a PDF from a note become a chapter of a
/// title, for the reader of manga. The PDF stays where it is.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/crypto.dart' show FileStoppedException;
import '../../data/common_data.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/pdf_pages.dart';
import '../../data/phone_folder.dart';
import '../../services/background_work.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/chapters_screen.dart' show chaptersWord;
import '../manga/manga_reader.dart';
import 'pdf_reader.dart' show askPdfPassword;

/// [picked]: several of them were chosen already, nothing to ask about.
Future<void> readPdfAsComic(
  BuildContext context,
  Node node,
  Attachment a, {
  List<Attachment>? picked,
}) async {
  final vault = context.vault, services = context.services;
  final all = [
    for (final x in node.attachments)
      if (isPdf(x) && x.hasBlob) x,
  ];
  var chosen = picked ?? [a];
  if (picked == null && all.length > 1) {
    final r = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Сделать главами комикса')),
              ListTile(
                key: const Key('comicOne'),
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: const Text('Только этот PDF'),
                subtitle: Text(a.name),
                onTap: () => Navigator.pop(c, false),
              ),
              ListTile(
                key: const Key('comicAll'),
                leading: const Icon(Icons.library_books_outlined),
                title: Text('Все PDF этой заметки (${all.length})'),
                onTap: () => Navigator.pop(c, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r) chosen = all;
  }
  final names = [for (final x in chosen) p.basenameWithoutExtension(x.name)];
  final parsed = nameChapters(names);
  final own =
      node.data['template'] == 'title' &&
      const {'', 'Манга', 'Манхва'}.contains(node.str('kind'));
  final guess =
      parsed.nonNulls
          .map((n) => n.title)
          .where((t) => t.isNotEmpty)
          .firstOrNull ??
      (names.length == 1 ? names.single : node.displayTitle);
  var title = own ? node.title : guess;
  if (!own) {
    final t = await promptText(
      context,
      'Название комикса',
      initial: guess,
      ok: 'ДАЛЬШЕ',
      required: true,
    );
    if (t == null || t.trim().isEmpty || !context.mounted) return;
    title = t.trim();
  }

  // Asked once for each file, before the work goes to the background.
  final passwords = <String, String>{};
  Future<PdfDocument> open(Attachment x) {
    var tried = false, asked = false;
    return openVaultPdf(
      vault,
      x,
      password: () async {
        if (!tried && passwords[x.id] != null) {
          tried = true;
          return passwords[x.id];
        }
        if (!context.mounted) return null;
        final s = await askPdfPassword(context, again: asked);
        asked = true;
        if (s != null) passwords[x.id] = s;
        return s;
      },
    );
  }

  await preparePdf(await services.tempDir());
  final looks = <PdfLook>[];
  for (final x in chosen) {
    looks.add(await lookInPdf(() => open(x), sure: true));
  }
  if (!context.mounted) return;
  if (looks.every((l) => l.pages == 0)) {
    showSnack(context, 'PDF не открылся');
    return;
  }
  final strip = looks.where((l) => l.strip).length * 2 > looks.length;
  Node? there = own ? node : titleFor(vault, title);
  // Made with its first chapter: given up, no empty title is left behind.
  Future<Node> made() async {
    final t = there ??= await vault.createNode(
      NodeType.note,
      node.parentId,
      title: title,
      template: 'title',
    );
    fillFromFolders(vault, t);
    if (t.str('kind').isEmpty) t.data['kind'] = strip ? 'Манхва' : 'Манга';
    return t;
  }

  List<Chapter> now() => there == null ? const [] : chaptersOf(there!);
  final work = BackgroundWork.instance;
  var stop = false;
  final task = work.start(
    services,
    'Комикс: $title',
    onStop: () => stop = true,
  );
  final temp = await services.tempDir();
  var done = 0, had = 0;
  final bad = <String>[];
  String? first;
  for (final (i, x) in chosen.indexed) {
    if (stop || vault.isDisposed) break;
    if (looks[i].pages == 0) {
      bad.add(x.name);
      continue;
    }
    final n = parsed[i];
    final c = Chapter(
      id: newId(),
      volume: n?.volume ?? '',
      number: n?.number ?? (chosen.length == 1 && now().isEmpty ? '1' : ''),
      name: n == null ? (names[i] == title ? '' : names[i]) : n.name,
      strip: looks[i].strip,
    );
    final was = now().where((o) => o.key == c.key).firstOrNull;
    if (was != null && !was.away) {
      had++;
      first ??= was.id;
      continue;
    }
    final zip = File('${temp.path}/comic_${newId()}.zip');
    try {
      await pdfToPages(
        () => open(x),
        zip,
        temp,
        (f) => services.compressImage(f, maxSide: 12000, quality: 85),
        (s) {
          work.update(
            task,
            line: '${x.name}: беру страницы',
            progress: (i + s) / chosen.length,
          );
          return !stop && !vault.isDisposed;
        },
      );
      final got = await vault.importFile(zip);
      await putChapter(vault, await made(), was ?? c, got);
      first ??= (was ?? c).id;
      done++;
    } on FileStoppedException {
      break;
    } catch (_) {
      bad.add(x.name);
    } finally {
      if (await zip.exists()) await zip.delete();
    }
  }
  if (there case final t? when !vault.isDisposed && done > 0) {
    if (t.data['photoId'] == null && t.gallery.isEmpty) {
      await firstPageCover(vault, t, temp);
    }
  }
  if (first case final id?) {
    task.actionLabel = 'ЧИТАТЬ';
    task.action = (c) {
      final t = vault.isDisposed ? null : vault.get(there?.id);
      if (t == null) return;
      final ch = chaptersOf(t).where((x) => x.id == id).firstOrNull;
      if (ch != null) unawaited(readManga(c, t, ch));
    };
  }
  work.finish(
    task,
    result: [
      if (stop) 'Остановлено',
      if (done > 0) 'добавлено: ${chaptersWord(done)}',
      if (had > 0) 'уже было $had',
      if (bad.isNotEmpty) 'не вышло: ${bad.join(', ')}',
    ].join(', '),
    failed: bad.isNotEmpty,
  );
}
