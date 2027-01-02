import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/odd_pictures.dart' show isOddPicture;
import '../data/templates.dart' show addWords;
import '../services/extra_part.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'parts.dart';
import 'screens/translator_screen.dart';
import 'theme.dart';

/// The text of [images] one after another; null: it did not work.
Future<String?> recognizeAll(BuildContext context, List<File> images) async {
  final services = context.services;
  if (!await partReady(context, ExtraPart.text) || !context.mounted) {
    return null;
  }
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('Распознаю текст… (на телефоне)')),
          ],
        ),
      ),
    ),
  );
  try {
    final parts = <String>[];
    for (final f in images) {
      final t = (await services.recognizeText(f)).trim();
      if (t.isNotEmpty) parts.add(t);
    }
    return parts.join('\n\n');
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось распознать: $e');
    return null;
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

/// Adds [text] at the end of the note's text.
Future<void> appendToNote(BuildContext context, Node node, String text) {
  addWords(node, text);
  return context.vault.save(node);
}

/// "Текст с фото" from the editor bar: a new photo (or one from the
/// gallery) is read, the text can be fixed and goes into the note; the
/// photo may be kept as an attachment.
Future<void> ocrNewPhoto(BuildContext context, Node node) async {
  final vault = context.vault;
  final services = context.services;
  // Asked first, not once the photo is taken.
  if (!await partReady(context, ExtraPart.text) || !context.mounted) return;
  final camera = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Текст с фото'),
              subtitle: Text('Русский и английский, без интернета'),
            ),
            ListTile(
              key: const Key('ocrCamera'),
              leading: const Icon(Icons.photo_camera),
              title: const Text('Сфотографировать'),
              onTap: () => Navigator.pop(c, true),
            ),
            ListTile(
              key: const Key('ocrGallery'),
              leading: const Icon(Icons.photo_library),
              title: const Text('Из галереи'),
              onTap: () => Navigator.pop(c, false),
            ),
          ],
        ),
      ),
    ),
  );
  if (camera == null) return;
  // The original is read best: no compression here.
  final f = camera
      ? await services.pickImage(camera: true, compress: false)
      : (await services.pickImages(compress: false)).firstOrNull;
  if (f == null || !context.mounted) return;
  try {
    final text = await recognizeAll(context, [f]);
    if (text == null || !context.mounted) return;
    final r = await showOcrResult(context, text, canKeepPhoto: true);
    if (r == null || !context.mounted) return;
    if (r.keepPhoto) {
      await vault.addFileAttachment(node, f, kind: AttachmentKind.image);
    }
    if (r.text.isNotEmpty && context.mounted) {
      await appendToNote(context, node, r.text);
    }
  } finally {
    await services.discardPicked(f);
  }
}

/// "Текст с фото" for a photo already in the note.
Future<void> ocrAttachment(
  BuildContext context,
  Node node,
  Attachment a,
) async {
  final vault = context.vault;
  final dir = await context.services.tempDir();
  final ext = a.name.contains('.') ? a.name.split('.').last : 'img';
  final plain = File(
    '${dir.path}/ocr_${DateTime.now().microsecondsSinceEpoch}.$ext',
  );
  try {
    if (isOddPicture(a.name)) {
      await plain.writeAsBytes(await vault.readAttachment(a.id));
    } else {
      await vault.exportAttachment(a.id, plain);
    }
    if (!context.mounted) return;
    await ocrFile(context, node, plain);
  } finally {
    if (await plain.exists()) await plain.delete();
  }
}

/// Reads the picture [f] and offers its text for the note.
Future<void> ocrFile(BuildContext context, Node node, File f) async {
  final text = await recognizeAll(context, [f]);
  if (text == null || !context.mounted) return;
  final r = await showOcrResult(context, text);
  if (r == null || r.text.isEmpty || !context.mounted) return;
  await appendToNote(context, node, r.text);
  if (context.mounted) showSnack(context, 'Текст добавлен в заметку');
}

/// The same for words that came some other way; null: not wanted.
Future<String?> showFoundText(
  BuildContext context,
  String text, {
  required String none,
}) async => (await showOcrResult(context, text, none: none))?.text;

class OcrResult {
  final String text;
  final bool keepPhoto;
  const OcrResult(this.text, this.keepPhoto);
}

/// The recognised text, editable, with "в заметку" / "скопировать".
Future<OcrResult?> showOcrResult(
  BuildContext context,
  String text, {
  bool canKeepPhoto = false,
  String none = 'Текст не найден. Попробуйте снять ровнее и светлее.',
}) {
  final c = TextEditingController(text: text);
  var keep = true;
  return showModalBottomSheet<OcrResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
      child: SafeArea(
        child: StatefulBuilder(
          builder: (sheet, set) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    text.isEmpty ? none : 'Найденный текст — можно поправить',
                    style: TextStyle(color: NColors.textDim),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(sheet).size.height * 0.5,
                    ),
                    child: TextField(
                      key: const Key('ocrText'),
                      controller: c,
                      maxLines: null,
                      minLines: 4,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (canKeepPhoto)
                    CheckboxListTile(
                      key: const Key('ocrKeepPhoto'),
                      contentPadding: EdgeInsets.zero,
                      value: keep,
                      onChanged: (v) => set(() => keep = v ?? true),
                      title: const Text('Прикрепить и само фото'),
                    ),
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: [
                      TextButton.icon(
                        key: const Key('ocrCopy'),
                        onPressed: () async {
                          await context.services.copy(c.text);
                          if (sheet.mounted) Navigator.pop(sheet);
                          if (context.mounted) {
                            showSnack(context, 'Скопировано');
                          }
                        },
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Копировать'),
                      ),
                      if (context.services.lightTranslator != null)
                        TextButton.icon(
                          key: const Key('ocrTranslate'),
                          onPressed: () => Navigator.push<void>(
                            sheet,
                            MaterialPageRoute(
                              builder: (_) => TranslatorScreen(text: c.text),
                            ),
                          ),
                          icon: const Icon(Icons.translate, size: 18),
                          label: const Text('Перевести'),
                        ),
                      FilledButton.icon(
                        key: const Key('ocrInsert'),
                        onPressed: () => Navigator.pop(
                          sheet,
                          OcrResult(c.text.trim(), canKeepPhoto && keep),
                        ),
                        icon: const Icon(Icons.playlist_add),
                        label: const Text('В заметку'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
