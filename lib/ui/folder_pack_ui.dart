import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/crypto.dart';
import '../data/exported_packs.dart';
import '../data/folder_pack.dart';
import '../data/models.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';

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

/// "Выгрузить в файл": asks a password (twice) and shares the file.
Future<void> exportFolderFlow(BuildContext context, Node folder) async {
  final vault = context.vault;
  final services = context.services;
  final count = packContents(vault, folder).length - 1;
  final pw = await promptText(
    context,
    'Пароль для файла',
    hint: 'его спросят при загрузке ($count зап.)',
    obscure: true,
    required: true,
    ok: 'ДАЛЕЕ',
  );
  if (pw == null || !context.mounted) return;
  final again = await promptText(
    context,
    'Повторите пароль',
    obscure: true,
    required: true,
    ok: 'ВЫГРУЗИТЬ',
  );
  if (again == null || !context.mounted) return;
  if (again != pw) {
    showSnack(context, 'Пароли не совпали');
    return;
  }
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
    await services.shareFile(kept, text: 'Папка Notty: ${folder.displayTitle}');
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось: $e');
  }
}

/// "Загрузить папку из файла" into [parentId] (null = home).
Future<Node?> importFolderFlow(BuildContext context, String? parentId) async {
  final vault = context.vault;
  final services = context.services;
  final f = await services.pickBackup();
  if (f == null || !context.mounted) return null;
  final dir = await services.tempDir();
  PackInfo info;
  try {
    info = await readPackInfo(f, dir);
  } catch (e) {
    if (context.mounted) showSnack(context, '$e');
    return null;
  }
  if (!context.mounted) return null;
  final pw = await promptText(
    context,
    '«${info.title}»: записей ${info.notes}, файлов ${info.files}',
    hint: 'Пароль от файла',
    obscure: true,
    required: true,
    ok: 'ЗАГРУЗИТЬ',
  );
  if (pw == null || !context.mounted) return null;
  try {
    var added = 0, updated = 0;
    final root = await _busy(
      context,
      'Загружаю «${info.title}»…',
      () => importFolder(
        vault,
        f,
        pw,
        parentId,
        dir,
        report: (a, u) {
          added = a;
          updated = u;
        },
      ),
    );
    if (context.mounted) {
      showSnack(
        context,
        updated > 0
            ? 'Добавлено в «${root.displayTitle}»: новых $added, '
                  'дополнено $updated'
            : 'Папка «${root.displayTitle}» загружена',
      );
    }
    return root;
  } on WrongPasswordException {
    if (context.mounted) showSnack(context, 'Неверный пароль от файла');
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось: $e');
  }
  return null;
}
