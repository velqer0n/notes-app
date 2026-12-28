import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/ink_sheet.dart';
import '../../data/models.dart';
import '../../data/odd_pictures.dart' show isOddPicture;
import '../app_scope.dart';
import 'dialogs.dart';

/// Settings → "Сжать уже добавленные фото": every photo already in the
/// vault gets the same treatment new ones get (WebP, at most 2048 px).
/// Photos that wouldn't get noticeably smaller stay as they are.
Future<void> compressExistingPhotos(BuildContext context) async {
  final vault = context.vault;
  final services = context.services;
  final todo = [
    for (final n in vault.all)
      if (!n.isTrashed)
        for (final a in n.attachments)
          if (a.kind == AttachmentKind.image &&
              !a.name.toLowerCase().endsWith('.webp') &&
              // A raw of a camera, layers, lines: kept for what they are.
              !isOddPicture(a.name))
            (n, a),
  ];
  if (todo.isEmpty) {
    showSnack(context, 'Нечего сжимать: все фото уже сжаты');
    return;
  }
  final before = todo.fold<int>(0, (s, e) => s + e.$2.size);
  final ok = await confirm(
    context,
    'Сжать ${todo.length} фото?',
    message:
        'Сейчас они занимают ${_mb(before)}. Фото пересохранятся в WebP '
        '(до 2048 px по длинной стороне) — на экране телефона разницы не '
        'видно. Оригиналы не сохранятся: если нужны — сначала скачайте их. '
        'Фото, которые почти не уменьшатся, останутся как есть.',
    ok: 'СЖАТЬ',
  );
  if (!ok || !context.mounted) return;

  final progress = ValueNotifier(0);
  final nav = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (c, done, _) => Row(
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 16),
              Expanded(child: Text('Сжимаю фото: $done из ${todo.length}')),
            ],
          ),
        ),
      ),
    ),
  );

  var changed = 0;
  var saved = 0;
  final tmp = await services.tempDir();
  for (final (n, a) in todo) {
    final dot = a.name.lastIndexOf('.');
    final base = (dot > 0 ? a.name.substring(0, dot) : a.name).replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );
    final dir = Directory('${tmp.path}/recompress_${a.id}');
    try {
      await dir.create(recursive: true);
      final plain = await vault.exportAttachment(
        a.id,
        File('${dir.path}/$base${dot > 0 ? a.name.substring(dot) : ''}'),
      );
      // A sheet written by hand keeps its lines inside.
      if (InkSheet.from(await plain.readAsBytes()) != null) continue;
      final small = await services.compressImage(plain);
      if (small.path != plain.path) {
        final was = a.size;
        await vault.replaceAttachmentFile(n, a.id, small, name: '$base.webp');
        final now = n.attachments.firstWhere((x) => x.id == a.id).size;
        changed++;
        saved += was - now;
        await services.discardPicked(small);
      }
    } catch (_) {
      // Left as it was.
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    progress.value++;
  }
  nav.pop();
  progress.dispose();
  Toasts.instance.show(
    changed == 0
        ? 'Все фото уже компактные — менять нечего'
        : 'Сжато фото: $changed из ${todo.length}, освобождено ${_mb(saved)}',
  );
}

String _mb(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} МБ'
    : '${(bytes / 1024).round()} КБ';
