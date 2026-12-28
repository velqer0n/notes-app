import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/exported_packs.dart';
import '../../data/parts.dart';
import '../../data/phone_folder.dart' show kindOfName;
import '../../data/models.dart' show AttachmentKind;
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../files/guest_screen.dart';
import '../folder_pack_ui.dart' show importFolderFlow;
import '../widgets/attachments_view.dart' show formatSize;
import '../widgets/toasts.dart';

/// A new folder for what is made now; kept a day (see [listMade]).
Future<Directory> madeFolder(PlatformServices s) async =>
    freshPartsDir(madeDir(await s.appDir()));

/// Puts [f] into the phone's folder; what went wrong, or null.
Future<String?> saveMade(PlatformServices s, File f) async {
  try {
    final r = await s.saveToDevice(f, p.basename(f.path), image: false);
    Toasts.instance.show(
      'Сохранено «${r.name}»\nГде: ${r.place}',
      action: r.uri.isEmpty
          ? null
          : ToastAction('ОТКРЫТЬ', () => s.openSaved(r)),
    );
    return null;
  } catch (e) {
    return 'Не удалось сохранить: $e';
  }
}

/// Runs [work] over [bytes] bytes with a bar at the bottom: it goes on when
/// the screen is left. Null when stopped or failed (said in the bar).
Future<T?> partsWork<T>(
  PlatformServices services,
  String title,
  int bytes,
  Future<T> Function(
    void Function(String line, int done) tell,
    bool Function() stopped,
  )
  work, {
  required String Function(T) said,
  void Function(WorkTask, T)? after,
}) async {
  final bg = BackgroundWork.instance;
  var stop = false;
  final task = bg.start(services, title, onStop: () => stop = true);
  try {
    final r = await work(
      (line, done) => bg.update(
        task,
        line: line,
        progress: bytes <= 0 ? null : (done / bytes).clamp(0.0, 1.0),
      ),
      () => stop,
    );
    after?.call(task, r);
    bg.finish(task, result: said(r));
    return r;
  } on PartsStopped {
    bg.finish(task, result: 'Остановлено');
  } on PartsException catch (e) {
    bg.finish(task, result: e.message, failed: true);
  } on FileSystemException catch (e) {
    bg.finish(
      task,
      result: e.osError?.errorCode == 28
          ? 'Не хватает места на телефоне'
          : 'Файл не читается',
      failed: true,
    );
  } catch (e) {
    bg.finish(task, result: 'Не получилось: $e', failed: true);
  }
  return null;
}

/// True when there is room for [need] more bytes; says so when not.
Future<bool> roomFor(BuildContext context, int need) async {
  final free = await context.services.freeSpace();
  if (free == null || free >= need + (100 << 20)) return true;
  if (context.mounted) {
    showSnack(
      context,
      'Не хватает места: нужно ${formatSize(need)}, свободно '
      '${formatSize(free)}',
    );
  }
  return false;
}

/// What to do with a file put together from its parts.
Future<void> showMade(BuildContext context, File f) async {
  final services = context.services;
  final name = p.basename(f.path);
  final size = await f.length();
  if (!context.mounted) return;
  final pack = name.toLowerCase().endsWith('.notty');
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          key: const Key('madeSheet'),
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_circle_outline),
              title: Text(name),
              subtitle: Text('Проверено · ${formatSize(size)}'),
            ),
            ListTile(
              key: const Key('madeOpen'),
              leading: Icon(pack ? Icons.download : Icons.open_in_new),
              title: Text(pack ? 'Загрузить в Notty' : 'Открыть'),
              onTap: () => Navigator.pop(c, 'open'),
            ),
            ListTile(
              key: const Key('madeSave'),
              leading: const Icon(Icons.save_alt),
              title: const Text('Сохранить на телефон'),
              onTap: () => Navigator.pop(c, 'save'),
            ),
            ListTile(
              key: const Key('madeShare'),
              leading: const Icon(Icons.share),
              title: const Text('Отправить'),
              onTap: () => Navigator.pop(c, 'share'),
            ),
            const ListTile(
              dense: true,
              title: Text(
                'Здесь хранится сутки: Настройки → Что сколько занимает → '
                'Выгруженные файлы',
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  switch (r) {
    case 'save':
      final e = await saveMade(services, f);
      if (e != null && context.mounted) showSnack(context, e);
    case 'share':
      await services.shareFile(f);
    case 'open' when pack:
      await importFolderFlow(context, null, given: PickedFile(f, () async {}));
    case 'open':
      await openGuest(
        context,
        _Stays(
          files: [
            SharedFile(f.path, name, switch (kindOfName(name)) {
              AttachmentKind.image => 'image/*',
              AttachmentKind.video => 'video/*',
              AttachmentKind.audio => 'audio/*',
              _ => 'application/octet-stream',
            }),
          ],
          view: true,
        ),
      );
  }
}

/// Looked at, the file itself stays where it is.
class _Stays extends SharedData {
  const _Stays({super.files, super.view});
  @override
  bool get stays => true;
  @override
  Future<void> discard() async {}
}
