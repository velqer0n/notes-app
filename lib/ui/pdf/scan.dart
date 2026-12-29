/// Paper into the vault: sheets are shot, cut out and straightened, then
/// become a PDF, photos or text. The same way photos become a PDF.
library;

import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/net_gate.dart';
import '../../services/extra_part.dart';
import '../parts.dart';
import '../../data/models.dart';
import '../../data/pdf_pages.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../media_add.dart';
import '../navigation.dart';
import '../ocr.dart';
import '../widgets/attachments_view.dart';

/// Sheets shot with the camera; null or none: given up. A phone without the
/// scanner gets the ordinary camera.
Future<List<File>?> scanSheets(BuildContext context) async {
  final services = context.services;
  try {
    return await services.scanSheets();
  } catch (e) {
    if (!context.mounted) return null;
    if (!await confirm(
      context,
      e is OfflineException ? 'Сканер закрыт' : 'Сканер не открылся',
      message: e is OfflineException
          ? 'Включено «Без интернета», а сканер — часть Google и сообщает '
                'ему, как работал (снимки не отправляет). Можно снять '
                'обычной камерой, но края и тени тогда останутся.'
          : 'Он работает через сервисы Google Play и в первый раз '
                'докачивается: нужен интернет. Можно снять обычной камерой, но '
                'края и тени тогда останутся.',
      ok: 'ОБЫЧНОЙ КАМЕРОЙ',
    )) {
      return null;
    }
    return [?await services.pickImage(camera: true, compress: false)];
  }
}

String _scanName() =>
    'Скан ${DateFormat('dd.MM.yyyy HH.mm').format(DateTime.now())}';

/// Shoots sheets and puts them into [node], or into a new note of [parentId].
Future<void> scanInto(
  BuildContext context, {
  Node? node,
  String? parentId,
  bool gallery = false,
}) async {
  final vault = context.vault;
  final services = context.services;
  final sheets = await scanSheets(context);
  if (sheets == null || sheets.isEmpty || !context.mounted) return;
  var how = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('Снято листов: ${sheets.length}')),
            ListTile(
              key: const Key('scanPdf'),
              leading: const Icon(Icons.picture_as_pdf),
              title: const Text('Одним PDF'),
              onTap: () => Navigator.pop(c, 'pdf'),
            ),
            ListTile(
              key: const Key('scanPhotos'),
              leading: const Icon(Icons.photo_library),
              title: const Text('Как фото'),
              onTap: () => Navigator.pop(c, 'photos'),
            ),
            ListTile(
              key: const Key('scanText'),
              leading: const Icon(Icons.text_fields),
              title: const Text('Только текст'),
              subtitle: const Text('Печатный: русский и английский'),
              onTap: () => Navigator.pop(c, 'text'),
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Не сохранять'),
              onTap: () => Navigator.pop(c),
            ),
          ],
        ),
      ),
    ),
  );
  Future<void> drop() async {
    for (final f in sheets) {
      await services.discardPicked(f);
    }
  }

  if (how == null || !context.mounted) return drop();
  if (how == 'text' && !await partReady(context, ExtraPart.text)) {
    // Nothing to read with: the sheets are not thrown away for that.
    how = 'photos';
    if (!context.mounted) return drop();
    showSnack(context, 'Листы сохраняются как фото');
  }
  if (!context.mounted) return drop();
  Future<Node> target() async =>
      node ??
      await vault.createNode(NodeType.note, parentId, title: _scanName());
  Node? into;
  if (how == 'text') {
    final text = await recognizeAll(context, sheets);
    if (text == null || !context.mounted) return drop();
    final t = await showFoundText(
      context,
      text,
      none: 'Текст не найден. Попробуйте снять ровнее и светлее.',
    );
    if (t != null && t.isNotEmpty) {
      into = await target();
      if (context.mounted) await appendToNote(context, into, t);
    }
    await drop();
  } else if (how == 'photos') {
    into = await target();
    // The adder takes the files away itself.
    if (context.mounted) {
      await addFilesTo(context, into, sheets, gallery: gallery);
    }
  } else {
    final f = await _makePdf(context, sheets);
    if (f != null) {
      into = await target();
      await vault.addFileAttachment(
        into,
        f,
        kind: AttachmentKind.file,
        name: '${_scanName()}.pdf',
      );
      await f.delete();
      await drop();
    }
  }
  if (into == null || !context.mounted) return;
  if (node == null) {
    await openNode(context, into);
  } else if (how != 'photos') {
    showSnack(
      context,
      how == 'pdf' ? 'PDF лежит во вложениях' : 'Текст добавлен в заметку',
    );
  }
}

/// Photos of the note into one PDF beside them.
Future<bool> photosOfNoteToPdf(
  BuildContext context,
  Node node,
  List<Attachment> photos,
) async {
  final vault = context.vault;
  final name = await promptText(
    context,
    'Название PDF',
    initial: node.title.trim().isEmpty ? _scanName() : node.title.trim(),
  );
  if (name == null || name.trim().isEmpty || !context.mounted) return false;
  final files = <File>[];
  for (final a in photos) {
    if (!context.mounted) return false;
    files.add(await decryptToTemp(context, a));
  }
  if (!context.mounted) return false;
  final f = await _makePdf(context, files);
  if (f == null) return false;
  await vault.addFileAttachment(
    node,
    f,
    kind: AttachmentKind.file,
    name: '${name.trim()}.pdf',
  );
  await f.delete();
  if (context.mounted) showSnack(context, 'PDF лежит во вложениях');
  return true;
}

/// Photos of an album as one PDF, given to wherever the user says.
Future<void> albumToPdf(
  BuildContext context,
  String title,
  List<Attachment> photos,
) async {
  final services = context.services;
  if (photos.length > 200 &&
      !await confirm(
        context,
        'Страниц будет ${photos.length}',
        message: 'Это надолго, и файл выйдет большой.',
        ok: 'СОБРАТЬ',
      )) {
    return;
  }
  final files = <File>[];
  for (final a in photos) {
    if (!context.mounted) return;
    files.add(await decryptToTemp(context, a));
  }
  if (!context.mounted) return;
  final f = await _makePdf(context, files);
  if (f == null) return;
  final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  final named = await f.rename(
    '${f.parent.path}/${safe.isEmpty ? 'Альбом' : safe}.pdf',
  );
  await services.shareFile(named);
}

Future<File?> _makePdf(BuildContext context, List<File> photos) async {
  final dir = await context.services.tempDir();
  if (!context.mounted) return null;
  final done = ValueNotifier(0.0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Собираю PDF'),
        content: ValueListenableBuilder(
          valueListenable: done,
          builder: (_, v, _) => LinearProgressIndicator(value: v),
        ),
      ),
    ),
  );
  try {
    return await photosToPdf(
      photos,
      File('${dir.path}/pdf_${DateTime.now().microsecondsSinceEpoch}.pdf'),
      progress: (v) => done.value = v,
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'PDF не собрался: $e');
    return null;
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}
