import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'manga/manga_archive_ui.dart' show takeBackFiles;
import '../core/crypto.dart';
import '../data/exported_packs.dart';
import '../data/folder_pack.dart';
import '../data/models.dart';
import '../data/pack_marks.dart' show marksToSend;
import '../data/pack_parts.dart';
import '../data/pack_resume.dart';
import '../data/parts.dart';
import '../data/smart.dart' show SmartNode;
import '../data/story.dart' show manyWord;
import '../data/vault.dart' show jsonClone;
import 'widgets/media_grid.dart' show MediaItem;
import '../services/background_work.dart';
import '../services/platform_services.dart';
import 'navigation.dart';
import 'app_scope.dart';
import 'theme.dart';
import 'dialogs/dialogs.dart';
import 'parts/join_flow.dart';
import 'parts/split_screen.dart';
import 'widgets/video_view.dart' show VideoStills;
import 'ages/age_go.dart';

Future<T> _busy<T>(
  BuildContext context,
  String text,
  Future<T> Function() f,
) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
  try {
    return await f();
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

String _fileName(String title) {
  final clean = title
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
  return '${clean.isEmpty ? 'folder' : clean}.$packExtension';
}

void _sayLost(BuildContext context, int files) {
  if (files == 0) return;
  showSnack(
    context,
    'Файлов не вошло: $files. В приложении они не открываются или ещё не '
    'докачаны, остальное в файле есть',
  );
}

/// Folders with a password inside [tops]: opened, left out knowingly, or the
/// whole thing is given up (false).
Future<bool> _askShut(BuildContext context, List<Node> tops) async {
  final vault = context.vault;
  final skip = <String>{};
  while (true) {
    final shut = {
      for (final n in tops)
        for (final f in packShut(vault, n))
          if (!skip.contains(f.id)) f.id: f,
    }.values.toList();
    if (shut.isEmpty) return true;
    final open = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        key: const Key('packShut'),
        title: Text('Внутри папки под паролем: ${shut.length}'),
        content: const Text(
          'Закрытые папки в файл не войдут. Откройте их, чтобы взять и их: '
          'в файле они останутся под своими паролями.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('БЕЗ НИХ'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('ОТКРЫТЬ'),
          ),
        ],
      ),
    );
    if (open == null || !context.mounted) return false;
    if (!open) return true;
    for (final f in shut) {
      if (!await ensureFolderOpen(context, vault, f)) skip.add(f.id);
      if (!context.mounted) return false;
    }
  }
}

/// Whether hearts, albums and marks go along; asked only when there are any.
/// Null = changed one's mind.
Future<bool?> _askMarks(BuildContext context, List<Node> tops) async {
  final vault = context.vault;
  if (marksToSend(vault, [for (final n in tops) ...packContents(vault, n)]) ==
      null) {
    return false;
  }
  return showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      key: const Key('packMarks'),
      title: const Text('Взять и ваши отметки?'),
      content: const Text(
        'Избранное, альбомы, кто на фото, возраст 16+/18+, закладки в видео. '
        'Для себя берите, для другого человека лучше без них.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('БЕЗ НИХ'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('ВЗЯТЬ'),
        ),
      ],
    ),
  );
}

/// "Выгрузить в файл", a folder or a note alone: asks a password (twice) and shares the file.
Future<void> exportFolderFlow(BuildContext context, Node folder) async {
  final vault = context.vault;
  final services = context.services;
  if (folder.isFolder && !await ensureFolderOpen(context, vault, folder)) {
    return;
  }
  if (!context.mounted) return;
  if (!await agesGoOut(context, [folder.id]) || !context.mounted) return;
  if (!await _askShut(context, [folder]) || !context.mounted) return;
  final marks = await _askMarks(context, [folder]);
  if (marks == null || !context.mounted) return;
  final alone = !folder.isFolder;
  final count = packContents(vault, folder).length - 1;
  final pw = await askNewPassword(
    context,
    'Пароль для файла',
    hint: alone
        ? 'его спросят при загрузке'
        : 'его спросят при загрузке ($count зап.)',
    again: 'Повторите пароль',
    ok: 'ВЫГРУЗИТЬ',
  );
  if (pw == null || !context.mounted) return;
  try {
    final dir = await services.tempDir();
    if (!context.mounted) return;
    var lost = 0;
    final f = await _busy(
      context,
      'Упаковываю «${folder.displayTitle}»…',
      () => exportFolder(
        vault,
        folder,
        pw,
        File('${dir.path}/${_fileName(folder.displayTitle)}'),
        dir,
        marks: marks,
        onLost: (n) => lost += n,
      ),
    );
    // Kept a day: it can be sent or saved again from «Выгруженные файлы».
    final kept = await keepExport(await services.appDir(), folder.id, f);
    if (!context.mounted) return;
    _sayLost(context, lost);
    await _hand(
      context,
      kept,
      '${alone ? 'Заметка' : 'Папка'} Notty: ${folder.displayTitle}',
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось: $e');
  }
}

/// The photos and videos of an album, each once, in one sealed file: they
/// come back as a note of its name.
Future<void> exportAlbumFlow(
  BuildContext context,
  String name,
  List<MediaItem> items,
) => exportFolderFlow(
  context,
  // Made up for the file, it is not in the vault.
  Node(
    id: newId(),
    type: NodeType.note,
    title: name,
    attachments: [
      for (final (_, a) in items) Attachment.fromJson(jsonClone(a.toJson())),
    ],
  ),
);

/// Gives [kept] away; one too big for Telegram may be cut first.
Future<void> _hand(BuildContext context, File kept, String text) async {
  final services = context.services;
  final size = await kept.length();
  if (size > twoGb && context.mounted) {
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        key: const Key('packBig'),
        title: Text('Файл готов: ${packSize(size)}'),
        content: const Text(
          'Telegram берёт файлы до 2 ГБ, с Premium до 4 ГБ. Можно '
          'разделить на части: при загрузке они снова станут целым.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, 'whole'),
            child: const Text('ОТПРАВИТЬ ЦЕЛИКОМ'),
          ),
          TextButton(
            key: const Key('packBigSplit'),
            onPressed: () => Navigator.pop(c, 'split'),
            child: const Text('РАЗДЕЛИТЬ'),
          ),
        ],
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'split') {
      return await splitFile(context, PickedFile(kept, () async {}));
    }
  }
  await services.shareFile(kept, text: text);
}

/// Several chosen: in one file, or each in its own. Null = changed one's
/// mind.
Future<bool?> askTogether(BuildContext context, int count, String title) =>
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(title), subtitle: Text('Выбрано: $count')),
            ListTile(
              key: const Key('outTogether'),
              leading: Icon(Icons.inventory_2_outlined, color: c.accent),
              title: const Text('Одним файлом'),
              subtitle: const Text('всё выбранное вместе'),
              onTap: () => Navigator.pop(c, true),
            ),
            ListTile(
              key: const Key('outApart'),
              leading: Icon(Icons.file_copy_outlined, color: c.accent),
              title: const Text('По отдельности'),
              subtitle: Text('файлов будет $count, по одному на каждое'),
              onTap: () => Navigator.pop(c, false),
            ),
          ],
        ),
      ),
    );

/// Those of [ids] that can go out: a folder with a password asks for it,
/// smart folders hold nothing of their own. Null = changed one's mind.
Future<List<Node>?> chosenToGoOut(
  BuildContext context,
  Iterable<String> ids,
) async {
  final vault = context.vault;
  final tops = [
    for (final n in packTops(vault, ids))
      if (!n.isSmart) n,
  ];
  for (final n in tops) {
    if (!n.isFolder) continue;
    if (!context.mounted || !await ensureFolderOpen(context, vault, n)) {
      return null;
    }
  }
  if (tops.isEmpty && context.mounted) {
    showSnack(context, 'Среди выбранного нечего выгружать');
  }
  return tops.isEmpty ? null : tops;
}

/// How what was chosen in [from] is called as one thing.
String chosenName(Node? from, int count) =>
    '${from?.displayTitle ?? 'Выбранное'} — $count шт';

/// "Выгрузить в файл" of several notes and folders. Returns whether it was
/// done.
Future<bool> exportSeveralFlow(
  BuildContext context,
  Iterable<String> ids, {
  Node? from,
}) async {
  final vault = context.vault;
  final services = context.services;
  final tops = await chosenToGoOut(context, ids);
  if (tops == null || !context.mounted) return false;
  if (tops.length > 1 &&
      (!await agesGoOut(context, [for (final n in tops) n.id]) ||
          !context.mounted)) {
    return false;
  }
  if (tops.length == 1) {
    await exportFolderFlow(context, tops.single);
    return true;
  }
  final together = await askTogether(
    context,
    tops.length,
    'Выгрузить в файл (с паролем)',
  );
  if (together == null || !context.mounted) return false;
  if (!await _askShut(context, tops) || !context.mounted) return false;
  final marks = await _askMarks(context, tops);
  if (marks == null || !context.mounted) return false;
  final pw = await askNewPassword(
    context,
    together ? 'Пароль для файла' : 'Пароль для файлов',
    hint: together
        ? 'его спросят при загрузке'
        : 'один на все, его спросят при загрузке',
    again: 'Повторите пароль',
    ok: 'ВЫГРУЗИТЬ',
  );
  if (pw == null || !context.mounted) return false;
  try {
    final dir = await services.tempDir();
    final app = await services.appDir();
    if (!context.mounted) return false;
    var lost = 0;
    if (together) {
      final all = Node(
        id: newId(),
        type: NodeType.folder,
        title: chosenName(from, tops.length),
        parentId: from?.id,
      );
      final f = await _busy(
        context,
        'Упаковываю «${all.title}»…',
        () => exportFolder(
          vault,
          all,
          pw,
          File('${dir.path}/${_fileName(all.title)}'),
          dir,
          tops: tops,
          marks: marks,
          onLost: (n) => lost += n,
        ),
      );
      final kept = await keepExport(app, all.id, f);
      if (!context.mounted) return false;
      _sayLost(context, lost);
      await _hand(context, kept, 'Папка Notty: ${all.title}');
      return true;
    }
    final names = <String>{};
    final out = await _busy(context, 'Упаковываю: ${tops.length}…', () async {
      final out = <File>[];
      for (final n in tops) {
        // Two notes may be called the same.
        var name = _fileName(n.displayTitle);
        for (var i = 2; !names.add(name.toLowerCase()); i++) {
          name = _fileName('${n.displayTitle} $i');
        }
        final f = await exportFolder(
          vault,
          n,
          pw,
          File('${dir.path}/$name'),
          dir,
          marks: marks,
          onLost: (n) => lost += n,
        );
        out.add(await keepExport(app, n.id, f));
      }
      return out;
    });
    if (context.mounted) _sayLost(context, lost);
    await services.shareFiles(out);
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось: $e');
    return false;
  }
}

/// "Загрузить папку из файла" into [parentId] (null = home). The pack is
/// read where it lies; its notes and files go in as background work (a
/// pack with videos takes minutes), with a bar, «Стоп» and an outcome.
/// Cut off, it goes on from the same place when the file is given again.
/// [given] is a file that is here already; [whenIn] runs once all of it
/// has come in.
Future<void> importFolderFlow(
  BuildContext context,
  String? parentId, {
  PickedFile? given,
  List<PickedFile>? picked,
  Future<void> Function()? whenIn,
}) async {
  final vault = context.vault;
  final services = context.services;
  final all = picked ?? (given == null ? await services.pickPacks() : [given]);
  if (all.isEmpty) return;
  Future<void> release() async {
    for (final x in all) {
      await x.release();
    }
  }

  var handed = false;
  try {
    if (!context.mounted) return;
    if (all.any((x) => pieceOf(x.name) != null)) {
      // Pieces of a file: it has to be put together first.
      handed = true;
      return await joinPartsFlow(context, given: all);
    }
    final f = all.first.file;
    final more = [for (final x in all.skip(1)) x.file];
    final dir = await services.tempDir();
    PackInfo info;
    try {
      info = await readPackInfo(f, dir, more: more);
    } catch (e) {
      // Chapters sent to the archive have files with the same ending.
      if (context.mounted &&
          await takeBackFiles(context, [f, ...more], (_) async {
            await release();
            await whenIn?.call();
          })) {
        handed = true;
        return;
      }
      if (context.mounted) showSnack(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final before = await PackResume.of(vault, info.meta);
    final had = before.done.length;
    final free = await services.freeSpace();
    final need = info.spaceNeeded - before.bytes;
    if (free != null && free < need) {
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            scrollable: true,
            key: const Key('packNoSpace'),
            title: const Text('Не хватает места'),
            content: Text(
              '«${info.title}» займёт ${packSize(info.bytes)}, на время '
              'загрузки нужно около ${packSize(need)}. Свободно '
              '${packSize(free)}. Освободите место и загрузите снова.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('ПОНЯТНО'),
              ),
            ],
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final waiting = await PackWaiting.find(vault, info.meta);
    if (!context.mounted) return;
    final mark = info.mark;
    final about = [
      '${info.fix ? 'Исправление. ' : ''}'
          '«${info.title}»: записей ${info.notes}, файлов ${info.files}'
          '${info.bytes > 0 ? ', ${packSize(info.bytes)}' : ''}',
      if (mark != null && info.missing.isEmpty) 'Все части здесь: ${mark.of}',
      if (mark != null && info.missing.isNotEmpty) ...[
        'Здесь ${all.length == 1 ? 'часть ${mark.no}' : 'частей ${all.length}'} '
            'из ${mark.of}${mark.label.isEmpty || all.length > 1 ? '' : ' («${mark.label}»)'}',
        if (waiting != null)
          'Фото и файлы встанут в уже загруженные записи'
        else
          'Записи загрузятся все, остальные части можно догрузить потом',
      ],
      if (had > 0) 'Продолжится с места обрыва: уже загружено $had',
    ];
    final pw = await promptText(
      context,
      about.join('.\n'),
      hint: 'Пароль от файла',
      obscure: true,
      required: true,
      ok: 'ЗАГРУЗИТЬ',
      check: (s) async =>
          await packOpens(f, s, dir) ? null : 'Неверный пароль от файла',
    );
    if (pw == null || !context.mounted) return;
    final place = await packPlace(vault, f, pw);
    if (!context.mounted) return;
    final to = await _whereTo(context, parentId, place, info.title);
    if (to == null || !context.mounted) return;
    parentId = to.$1;
    var freed = false;
    if (place.freed > 0) {
      final r = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const Key('packFreed'),
          title: const Text('Вернуть убранное?'),
          content: Text(
            'Из ${place.freed} ${manyWord(place.freed, 'записи', 'записей', 'записей')} '
            'этого набора вы убирали фото и видео, чтобы освободить место.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('НЕ ВОЗВРАЩАТЬ'),
            ),
            TextButton(
              key: const Key('packFreedBack'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ВЕРНУТЬ'),
            ),
          ],
        ),
      );
      if (r == null || !context.mounted) return;
      freed = r;
    }
    final work = BackgroundWork.instance;
    var stop = false;
    final task = work.start(
      services,
      '«${info.title}» · из файла',
      onStop: () => stop = true,
    );
    vault.stopAtLock(() => stop = true);
    handed = true;
    unawaited(() async {
      var done = PackReport();
      try {
        final root = await importFolder(
          vault,
          f,
          pw,
          parentId,
          dir,
          more: more,
          freed: freed,
          report: (r) => done = r,
          progress: (n, all) => work.update(
            task,
            line: all == 0 ? 'Заметки' : 'Файлы: $n из $all',
            progress: all == 0 ? null : n / all,
          ),
          stopped: () => stop,
          // The preview at once, while the video lies here unpacked.
          onFile: (a, plain) async {
            if (a.kind == AttachmentKind.video) {
              await VideoStills.take(vault, services, a, plain);
            }
          },
        );
        await whenIn?.call();
        task.actionLabel = 'ОТКРЫТЬ';
        task.action = (c) {
          final n = vault.get(root.id);
          if (n != null) unawaited(openNode(c, n));
        };
        work.finish(
          task,
          result: done.filled != null
              ? done.filled == 0 && done.waiting > 0
                    ? 'Эта часть уже загружена. ${_still(done.waiting)}'
                    : 'Добавлено файлов: ${done.filled}. '
                          '${done.waiting > 0 ? _still(done.waiting) : 'Теперь всё на месте'}'
              : done.waiting > 0
              ? 'Загружено: «${root.displayTitle}». ${_still(done.waiting)}'
              : done.updated > 0
              ? [
                  'Обновлено ${done.updated}, новых ${done.added}',
                  if (done.removed > 0) 'лишних в корзине ${done.removed}',
                  if (done.kept > 0)
                    'оставлено ваших ${done.kept}, в наборе их больше нет',
                ].join(', ')
              : 'Загружено: «${root.displayTitle}»',
        );
      } on PackNeedsWholeException catch (e) {
        work.finish(
          task,
          result:
              'Это исправление, а самого набора здесь нет (не хватает '
              'файлов: ${e.missing}). Загрузите полный файл',
          failed: true,
        );
      } on PackStoppedException {
        work.finish(task, result: _cutOff('Остановлено.'));
      } on WrongPasswordException {
        work.finish(task, result: 'Неверный пароль от файла', failed: true);
      } on PackBusyException catch (e) {
        work.finish(task, result: '$e', failed: true);
      } on PartsException catch (e) {
        work.finish(task, result: e.message, failed: true);
      } on NotAPackException {
        work.finish(task, result: 'Это не файл папки Notty', failed: true);
      } catch (e) {
        work.finish(task, result: _cutOff('Прервалось: $e.'), failed: true);
      } finally {
        await release();
      }
    }());
  } finally {
    if (!handed) await release();
  }
}

String _still(int n) =>
    'Ждут остальные части: $n ${manyWord(n, 'файл', 'файла', 'файлов')}';

/// The folder to load into: asked only when the pack lay somewhere else
/// before. Null = changed one's mind.
Future<(String?,)?> _whereTo(
  BuildContext context,
  String? here,
  PackPlace place,
  String title,
) async {
  final home = place.home;
  if (place.found != null || home == null || home.id == here) return (here,);
  final vault = context.vault;
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(title: Text('Куда положить «$title»?')),
          ListTile(
            key: const Key('packHome'),
            leading: const Icon(Icons.history),
            title: Text('Туда, где была: «${home.displayTitle}»'),
            onTap: () => Navigator.pop(c, 'home'),
          ),
          ListTile(
            key: const Key('packHere'),
            leading: const Icon(Icons.subdirectory_arrow_right),
            title: Text(
              here == null
                  ? 'На главную'
                  : 'Сюда: «${vault.get(here)?.displayTitle ?? ''}»',
            ),
            onTap: () => Navigator.pop(c, 'here'),
          ),
          ListTile(
            key: const Key('packOther'),
            leading: const Icon(Icons.folder_open),
            title: const Text('Выбрать папку…'),
            onTap: () => Navigator.pop(c, 'other'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted) return null;
  switch (r) {
    case 'home':
      return (home.id,);
    case 'here':
      return (here,);
    case 'other':
      final x = await pickFolder(context, vault, title: 'Куда загрузить?');
      return x == null || !x.$1 ? null : (x.$2,);
    default:
      return null;
  }
}

String _cutOff(String why) =>
    '$why Загрузите тот же файл снова — продолжится с этого места. '
    'Убрать начатое: Настройки → Место';

/// «1,2 ГБ», «340 МБ».
String packSize(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) {
    return '${(bytes / 1024 / mb).toStringAsFixed(1).replaceAll('.', ',')} ГБ';
  }
  return '${(bytes / mb).ceil()} МБ';
}
