import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'manga/manga_archive_ui.dart' show takeBackFiles;
import '../core/crypto.dart';
import '../data/exported_packs.dart';
import '../data/folder_pack.dart';
import '../data/models.dart';
import '../data/pack_parts.dart';
import '../data/pack_resume.dart';
import '../data/parts.dart';
import '../data/story.dart' show manyWord;
import '../services/background_work.dart';
import '../services/platform_services.dart';
import 'navigation.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'parts/join_flow.dart';
import 'parts/split_screen.dart';
import 'widgets/video_view.dart' show VideoStills;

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

/// "Выгрузить в файл", a folder or a note alone: asks a password (twice) and shares the file.
Future<void> exportFolderFlow(BuildContext context, Node folder) async {
  final vault = context.vault;
  final services = context.services;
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
    final f = await _busy(
      context,
      'Упаковываю «${folder.displayTitle}»…',
      () => exportFolder(
        vault,
        folder,
        pw,
        File('${dir.path}/${_fileName(folder.displayTitle)}'),
        dir,
      ),
    );
    // Kept a day: it can be sent or saved again from «Выгруженные файлы».
    final kept = await keepExport(await services.appDir(), folder.id, f);
    final size = await kept.length();
    if (size > twoGb && context.mounted) {
      final r = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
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
    await services.shareFile(
      kept,
      text: '${alone ? 'Заметка' : 'Папка'} Notty: ${folder.displayTitle}',
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось: $e');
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
    final work = BackgroundWork.instance;
    var stop = false;
    final task = work.start(
      services,
      '«${info.title}» · из файла',
      onStop: () => stop = true,
    );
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
