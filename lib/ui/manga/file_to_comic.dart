/// An archive of pages lying in a note as a file: read as it is, or made a
/// comic, with its chapters, place and marks.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/boxes.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart';
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../screens/editor_screen.dart';
import '../story/story_add.dart' show isBookFile;
import '../widgets/attachments_view.dart' show formatSize;
import 'chapters_screen.dart' show chaptersWord;

/// May turn out to be a comic: an archive that is no book.
bool mayBeComic(Attachment a) =>
    a.kind == AttachmentKind.file &&
    a.hasBlob &&
    looksLikeBox(a.name) &&
    !isBookFile(a);

final _known = <String, Future<bool>>{};

/// Whether pages lie in it. Only its list is read, not the file.
Future<bool> isComicFile(Vault v, Attachment a) {
  if (!mayBeComic(a)) return Future.value(false);
  final ext = p.extension(a.name).toLowerCase();
  if (comicTypes.contains(ext)) return Future.value(true);
  // Rar and others only the phone reads, and only whole.
  if (!zipTypes.contains(ext)) return Future.value(false);
  return _known[a.id] ??= () async {
    try {
      final z = await PageZip.open(sealed(v, a.id));
      final pages = z.pages().length;
      final all = z.entries.where((e) => !e.name.endsWith('/')).length;
      return pages > 1 && pages * 2 >= all;
    } catch (_) {
      return false;
    }
  }();
}

/// «Читать» and «Сделать комиксом» under the line of such a file.
class ComicFileButtons extends StatefulWidget {
  final Node node;
  final Attachment file;
  final VoidCallback onRead;
  const ComicFileButtons({
    super.key,
    required this.node,
    required this.file,
    required this.onRead,
  });

  @override
  State<ComicFileButtons> createState() => _ComicFileButtonsState();
}

class _ComicFileButtonsState extends State<ComicFileButtons> {
  late final _is = isComicFile(context.vault, widget.file);

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _is,
    builder: (context, s) => s.data != true
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Wrap(
              children: [
                TextButton.icon(
                  key: Key('comicRead_${widget.file.id}'),
                  icon: const Icon(Icons.menu_book),
                  label: const Text('Читать'),
                  onPressed: widget.onRead,
                ),
                TextButton.icon(
                  key: Key('comicMake_${widget.file.id}'),
                  icon: const Icon(Icons.auto_stories),
                  label: const Text('Сделать комиксом'),
                  onPressed: () =>
                      fileToComic(context, widget.node, widget.file),
                ),
              ],
            ),
          ),
  );
}

bool _comicNote(Node n) =>
    n.data['template'] == 'title' &&
    const {'', 'Манга', 'Манхва'}.contains(n.str('kind'));

/// Makes [a] of [node] chapters: in the note itself when it is a plain one or
/// a comic already, else in a new one beside.
/// [picked]: several of them were chosen already.
Future<void> fileToComic(
  BuildContext context,
  Node node,
  Attachment a, {
  List<Attachment>? picked,
}) async {
  final vault = context.vault, services = context.services;
  final nav = Navigator.of(context);
  final route = ModalRoute.of(context);
  final chapters = chapterFiles(node);
  final all = [
    ...?picked,
    for (final x in picked == null ? node.attachments : const <Attachment>[])
      if (x.id == a.id ||
          !chapters.contains(x.id) && await isComicFile(vault, x))
        x,
  ];
  if (!context.mounted) return;
  final comic = _comicNote(node);
  final plain = node.type == NodeType.note && node.data['template'] == null;
  final empty =
      node.title.trim().isEmpty &&
      node.text.trim().isEmpty &&
      node.sections.every(
        (s) =>
            s.title.trim().isEmpty &&
            s.blocks.every(
              (b) => b.kind == BlockKind.text && b.text.trim().isEmpty,
            ),
      );
  var chosen = picked ?? [a];
  var here = comic || plain;
  if (picked == null && all.length > 1 || plain && !empty) {
    final r = await _ask(
      context,
      a,
      all,
      choosePlace: plain && !empty,
      here: here,
      picked: picked != null,
    );
    if (r == null || !context.mounted) return;
    if (r.all) chosen = all;
    here = r.here;
  }
  final bytes = chosen.fold(0, (x, f) => x + f.size);
  final need = bytes * 2 + (100 << 20);
  final free = await services.freeSpace();
  if (!context.mounted) return;
  if (free != null && free < need) {
    showSnack(
      context,
      'Мало места: нужно ${formatSize(need)}, свободно ${formatSize(free)}',
    );
    return;
  }
  var stop = false;
  final work = BackgroundWork.instance;
  final task = work.start(services, 'Делаю комикс', onStop: () => stop = true);
  final top = await services.tempDir();
  final dir = await top.createTemp('comic_');
  final was = (title: node.title, kind: node.data['kind']);
  String? made;
  try {
    final given = <(File, String)>[];
    final of = <String, Attachment>{};
    for (final (i, x) in chosen.indexed) {
      work.update(task, line: x.name);
      final f = File('${dir.path}/$i${p.extension(x.name)}');
      await vault.exportAttachment(x.id, f);
      // Two of one name would be one file.
      final name = x.name.replaceAll('/', '_');
      final path = of.containsKey(name)
          ? '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}'
          : name;
      of[path] = x;
      given.add((f, path));
    }
    // What has no number is called by the name of the file.
    final found = await scanFolder(
      Directory('/${p.basenameWithoutExtension(chosen.first.name)}'),
      given: given,
      boxes: unboxer(services, top),
      report: (_) => !stop && !vault.isDisposed,
    );
    final groups = [
      for (final g in found?.groups ?? const <FoundGroup>[])
        if (g.kind == FoundKind.chapters) g,
    ];
    if (found == null || stop) {
      work.finish(task, result: 'Остановлено');
      return;
    }
    if (groups.isEmpty) {
      work.finish(
        task,
        result:
            'Страниц внутри не нашлось: в архиве не картинки, он под '
            'паролем или испорчен',
        failed: true,
      );
      return;
    }
    found.groups
      ..clear()
      ..addAll(groups);
    if (here && !comic) {
      node.data['template'] = 'title';
      if (node.title.trim().isEmpty) node.title = groups.first.title;
    }
    // Several chapters out of one file: the file had them in its own way.
    final cut = {
      for (final g in groups)
        for (final i in g.items)
          if (i.dir != null) i.files.single.path,
    };
    final left = {for (final x in chosen) x.id};
    final r = await takeIn(
      vault,
      found,
      node.parentId,
      top,
      title: here ? node : null,
      byAuthor: !here,
      boxes: unboxer(services, top),
      // The very same file is the chapter now: not kept twice.
      onExact: !here
          ? null
          : (f) async {
              final x = of[f.path];
              if (x == null || cut.contains(f.path)) return;
              left.remove(x.id);
              await vault.removeAttachment(node, x.id);
            },
      progress: (l, s) => work.update(task, line: l, progress: s),
      stopped: () => stop || vault.isDisposed,
    );
    if (vault.isDisposed) return;
    if (r.chapters == 0 && here && !comic) {
      // Nothing came: the note is as it was.
      node.data.remove('template');
      node.title = was.title;
      was.kind == null
          ? node.data.remove('kind')
          : node.data['kind'] = was.kind;
      await vault.save(node);
    }
    made = r.chapters + r.repeats > 0 ? r.firstNode : null;
    if (made case final id?) {
      task.actionLabel = 'ОТКРЫТЬ';
      task.action = (c) {
        final n = vault.isDisposed ? null : vault.get(id);
        if (n != null) unawaited(openNode(c, n));
      };
    }
    work.finish(
      task,
      result: [
        if (r.stopped) 'Остановлено',
        if (r.chapters > 0) 'Готово: ${chaptersWord(r.chapters)}',
        if (r.repeats > 0) 'уже было ${r.repeats}',
        if (r.failed.isNotEmpty) 'не прочиталось ${r.failed.length}',
        if (r.chapters > 0 && left.isNotEmpty)
          left.length == 1
              ? 'сам файл остался во вложениях'
              : 'файлы остались во вложениях: ${left.length}',
      ].join(', '),
      failed: r.failed.isNotEmpty,
    );
  } catch (e) {
    work.finish(task, result: 'Не удалось: $e', failed: true);
  } finally {
    SealedSource.forget();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
  // Still in the note: it is shown as a comic at once.
  if (made == null || !nav.mounted || route?.isCurrent != true) return;
  final next = MaterialPageRoute<void>(
    builder: (_) => EditorScreen(nodeId: made!),
  );
  if (made != node.id) {
    unawaited(nav.push(next));
  } else if (!comic) {
    unawaited(nav.pushReplacement(next));
  }
}

Future<({bool all, bool here})?> _ask(
  BuildContext context,
  Attachment a,
  List<Attachment> all, {
  required bool choosePlace,
  required bool here,
  required bool picked,
}) {
  var whole = picked && all.length > 1;
  return showModalBottomSheet<({bool all, bool here})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Сделать комиксом'),
                subtitle: Text(
                  whole ? 'файлов: ${all.length}' : a.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (all.length > 1 && !picked)
                SwitchListTile(
                  key: const Key('comicAllFiles'),
                  title: Text('Все архивы этой заметки: ${all.length}'),
                  subtitle: const Text('каждый станет главой'),
                  value: whole,
                  onChanged: (x) => set(() => whole = x),
                ),
              if (here)
                ListTile(
                  key: const Key('comicHere'),
                  leading: const Icon(Icons.auto_stories),
                  title: Text(
                    choosePlace ? 'Из этой заметки' : 'Добавить главы',
                  ),
                  subtitle: Text(
                    choosePlace
                        ? 'текст и остальное в ней сохранятся'
                        : 'в эту заметку',
                  ),
                  onTap: () => Navigator.pop(c, (all: whole, here: true)),
                ),
              if (choosePlace || !here)
                ListTile(
                  key: const Key('comicBeside'),
                  leading: const Icon(Icons.note_add_outlined),
                  title: const Text('Новой заметкой рядом'),
                  subtitle: const Text('файл останется и здесь'),
                  onTap: () => Navigator.pop(c, (all: whole, here: false)),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
