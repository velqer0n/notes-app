import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto.dart';
import '../../data/manga.dart';
import '../../data/manga_archive.dart';
import '../../data/models.dart';
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../navigation.dart' show openNode;
import 'chapters_screen.dart' show chaptersWord;

/// Asked before the files are made: how they are closed. The password, ''
/// for none; null = not now.
Future<String?> _askLock(BuildContext context, int count, int bytes) async {
  final app = context.app;
  final vault = context.vault;
  final saved = vault.settings.manga;
  final word = TextEditingController(text: '${saved['pw'] ?? ''}');
  var plain = saved['plain'] == true;
  var show = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        key: const Key('archiveAsk'),
        title: Text('В архив: ${chaptersWord(count)}, ${packSize(bytes)}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Главы соберутся в файл, откроется «Поделиться»: выберите '
                'Телеграм → «Избранное» или свой закрытый канал. С телефона '
                'пока ничего не удалится.',
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('archiveLocked'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Закрыть паролем'),
                subtitle: Text(
                  plain
                      ? 'обычный zip: откроет любой, и в других читалках тоже'
                      : 'откроется только в Notty и только с паролем',
                ),
                value: !plain,
                onChanged: (v) => set(() => plain = !v),
              ),
              if (!plain)
                TextField(
                  key: const Key('archivePassword'),
                  controller: word,
                  obscureText: !show,
                  onChanged: (_) => set(() {}),
                  decoration: InputDecoration(
                    labelText: 'Пароль архива',
                    helperText:
                        'Приложение запомнит его, но запишите и себе: на '
                        'новом телефоне без него главы не открыть.',
                    helperMaxLines: 3,
                    suffixIcon: IconButton(
                      icon: Icon(
                        show ? Icons.visibility_off : Icons.visibility,
                      ),
                      onPressed: () => set(() => show = !show),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('archiveGo'),
            onPressed: plain || word.text.trim().isNotEmpty
                ? () => Navigator.pop(c, true)
                : null,
            child: const Text('СОБРАТЬ'),
          ),
        ],
      ),
    ),
  );
  final pw = word.text.trim();
  // The dialog is still closing with it.
  Future.delayed(const Duration(seconds: 1), word.dispose);
  if (ok != true) return null;
  final now = {...vault.settings.manga};
  plain ? now['plain'] = true : now.remove('plain');
  if (!plain) now['pw'] = pw;
  await app.updateSettings(vault.settings.copyWith(manga: now));
  return plain ? '' : pw;
}

Future<Directory> _out(PlatformServices s) async {
  final d = Directory('${(await s.tempDir()).path}/manga_out');
  // What was handed over before: the other app has its copy by now.
  if (await d.exists()) await d.delete(recursive: true);
  return d.create(recursive: true);
}

/// Chapters [ids] of [n] go into files and to «Поделиться».
Future<void> sendToArchive(
  BuildContext context,
  Node n,
  Set<String> ids,
) async {
  final vault = context.vault;
  final services = context.services;
  final list = [
    for (final c in chaptersOf(n))
      if (ids.contains(c.id) && !c.away) c,
  ];
  if (list.isEmpty) return;
  final bytes = list.fold(0, (a, c) => a + c.size);
  final free = await services.freeSpace();
  if (!context.mounted) return;
  if (free != null && free < bytes + (200 << 20)) {
    showSnack(
      context,
      'Чтобы собрать файлы, нужно около ${packSize(bytes + (200 << 20))}, '
      'свободно ${packSize(free)}. Отправьте меньше глав за раз',
    );
    return;
  }
  final pw = await _askLock(context, list.length, bytes);
  if (pw == null) return;
  final work = BackgroundWork.instance;
  var stop = false;
  final task = work.start(
    services,
    '«${n.displayTitle}» · в архив',
    onStop: () => stop = true,
  );
  try {
    final files = await archiveChapters(
      vault,
      n,
      {for (final c in list) c.id},
      await _out(services),
      await services.tempDir(),
      password: pw,
      progress: (l, s) => work.update(task, line: l, progress: s),
      stopped: () => stop || vault.isDisposed,
    );
    final sent = {for (final (_, l) in files) ...l};
    Future<bool> hand() async {
      final there = [for (final (f, _) in files) f];
      if (!await services.handOver(there) || vault.isDisposed) return false;
      await markSent(vault, n, sent, vault.clock());
      return true;
    }

    task.actionLabel = 'ОТПРАВИТЬ';
    task.action = (_) => unawaited(hand());
    work.finish(
      task,
      result: files.length == 1
          ? 'Файл готов: ${chaptersWord(sent.length)}'
          : 'Готово файлов: ${files.length}',
    );
    // Still here: the list of apps opens by itself.
    if (work.inFront && context.mounted) {
      if (await hand() && context.mounted) {
        Toasts.instance.show(
          'Когда файлы появятся в Телеграме, место можно освободить',
          action: ToastAction('ОСВОБОДИТЬ', () async {
            if (context.mounted) await freeSpaceOf(context, n);
          }),
        );
      }
    }
  } on FileStoppedException {
    work.finish(task, result: 'Остановлено');
  } catch (e) {
    work.finish(task, result: 'Не удалось: $e', failed: true);
  }
}

/// The pages of sent chapters go, once the user has seen them safe.
Future<void> freeSpaceOf(BuildContext context, Node n) async {
  final vault = context.vault;
  final list = [
    for (final c in chaptersOf(n))
      if (!c.away && c.sent > 0) c,
  ];
  if (list.isEmpty) {
    showSnack(context, 'Сначала отправьте главы в архив');
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      key: const Key('freeAsk'),
      title: Text(
        'Освободить ${packSize(list.fold(0, (a, c) => a + c.size))}?',
      ),
      content: Text(
        'С телефона уйдут страницы: ${chaptersWord(list.length)}. Обложка, '
        'список глав, оценки и место чтения останутся.\n\n'
        'Откройте Телеграм и посмотрите, что файлы загрузились до конца: '
        'проверить это сама Notty не может, а другой копии не будет.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('НЕ СЕЙЧАС'),
        ),
        TextButton(
          key: const Key('freeGo'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('ФАЙЛЫ НА МЕСТЕ, ОСВОБОДИТЬ'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final bytes = await freeChapters(vault, n, {for (final c in list) c.id});
  Toasts.instance.show('Освобождено ${packSize(bytes)}');
}

/// «Вернуть главы из файла»: files chosen by hand.
Future<void> takeBackFromFile(BuildContext context) async {
  final services = context.services;
  final files = await services.pickFiles();
  if (files.isEmpty || !context.mounted) return;
  if (!await takeBackFiles(context, files, services.discardPicked) &&
      context.mounted) {
    showSnack(context, 'Это не файл архива глав Notty');
  }
}

/// Files that came from the archive go to their places; false when none of
/// [files] is one (then nothing was touched). [discard] is called for each
/// file once it is not needed.
Future<bool> takeBackFiles(
  BuildContext context,
  List<File> files,
  Future<void> Function(File) discard,
) async {
  final vault = context.vault;
  final app = context.app;
  final services = context.services;
  final found = <(File, ArchiveInfo)>[];
  for (final f in files) {
    final a = await readArchive(f);
    if (a == null) return false;
    found.add((f, a));
  }
  if (found.isEmpty || !context.mounted) return false;
  final work = BackgroundWork.instance;
  var stop = false;
  final task = work.start(
    services,
    'Главы из архива',
    onStop: () => stop = true,
  );
  final temp = await services.tempDir();
  var back = 0, had = 0;
  Node? title;
  try {
    for (final (_, a) in found) {
      var pw = '${vault.settings.manga['pw'] ?? ''}';
      var asked = pw.isEmpty && a.locked;
      var wrong = false;
      while (true) {
        if (asked) {
          if (!context.mounted) return true;
          final t = await promptText(
            context,
            'Пароль архива',
            hint: 'тот, с которым отправляли',
            obscure: true,
            required: true,
            ok: 'ВЕРНУТЬ',
            error: wrong ? 'Пароль не подошёл' : null,
          );
          if (t == null) {
            work.finish(task, result: 'Без пароля не открыть', failed: true);
            return true;
          }
          pw = t.trim();
        }
        try {
          final r = await takeBack(
            vault,
            a,
            temp,
            password: pw,
            progress: (l, s) => work.update(task, line: l, progress: s),
            stopped: () => stop || vault.isDisposed,
          );
          title = r.title;
          back += r.back + r.fresh;
          had += r.had;
          if (asked) {
            await app.updateSettings(
              vault.settings.copyWith(
                manga: {...vault.settings.manga, 'pw': pw},
              ),
            );
          }
          break;
        } on WrongPasswordException {
          asked = wrong = true;
        }
      }
      if (stop) break;
    }
    if (title case final t?) {
      task.actionLabel = 'ОТКРЫТЬ';
      task.action = (c) {
        final n = vault.isDisposed ? null : vault.get(t.id);
        if (n != null) unawaited(openNode(c, n));
      };
    }
    work.finish(
      task,
      result: [
        'Вернулось: ${chaptersWord(back)}',
        if (had > 0) 'уже было $had',
        if (stop) 'остановлено',
      ].join(', '),
    );
  } catch (e) {
    work.finish(task, result: 'Не удалось: $e', failed: true);
  } finally {
    for (final f in files) {
      await discard(f);
    }
  }
  return true;
}
