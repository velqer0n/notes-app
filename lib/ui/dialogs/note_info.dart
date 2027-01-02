import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/marks.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'dialogs.dart';
import 'selection_info.dart';

/// "1,2 МБ", "340 КБ", "56 Б".
String humanSize(int bytes) {
  if (bytes < 1024) return '$bytes Б';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} КБ';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} МБ';
}

String kindName(Node n) =>
    n.template?.name ??
    switch (n.type) {
      NodeType.folder => 'Папка',
      NodeType.note => 'Заметка',
      NodeType.checklist => 'Список',
      NodeType.account => 'Учётка',
      NodeType.person => 'Человек',
    };

/// Files of [notes] that were changed (edited, a comic's pages replaced):
/// what each was before still lies on the phone. Each once.
Map<String, Attachment> formerOf(Iterable<Node> notes) => {
  for (final n in notes)
    for (final a in n.attachments)
      if (a.hasBlob && a.orig != null) a.id: a,
};

int formerBytes(Map<String, Attachment> l) =>
    l.values.fold(0, (s, a) => s + (a.origSize ?? 0));

/// «Прежние файлы» with a way to let them go; [onGone]: they went.
Widget formerRow(
  BuildContext context,
  Map<String, Attachment> former,
  VoidCallback onGone,
) {
  final vault = context.vault;
  final size = humanSize(formerBytes(former));
  return Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Прежние файлы: $size', key: const Key('infoFormer')),
            Text(
              'какими они были до правки или замены страниц — '
              'чтобы можно было вернуть',
              style: TextStyle(color: NColors.textDim, fontSize: 12.5),
            ),
          ],
        ),
      ),
      TextButton(
        key: const Key('infoFormerDrop'),
        onPressed: () async {
          if (!await confirm(
            context,
            'Убрать прежние файлы?',
            message:
                'Освободится $size. Нынешние файлы останутся, '
                'но вернуть прежние будет нельзя.',
            ok: 'УБРАТЬ',
            danger: true,
          )) {
            return;
          }
          for (final a in former.values) {
            if (vault.isDisposed) return;
            await vault.dropOriginal(a);
          }
          Toasts.instance.show('Освобождено $size');
          onGone();
        },
        child: const Text('УБРАТЬ'),
      ),
    ],
  );
}

/// Facts about a note: kind, place, dates, size on the phone and so on.
Future<void> showNoteInfo(BuildContext context, Node node) async {
  final vault = context.vault;
  final got = await whileCounting(context, () async {
    final sizes = await vault.storageOf(node);
    return (sizes, (await vault.versions(node.id)).length);
  }());
  if (got == null) return;
  final (sizes, versions) = got;
  if (!context.mounted) return;
  final fmt = DateFormat('d MMMM yyyy, HH:mm', 'ru');
  final path = vault.path(node.parentId).map((n) => n.displayTitle);
  final text = node.readText.trim();
  final words = text.isEmpty ? 0 : text.split(RegExp(r'\s+')).length;
  final photos = node.attachments
      .where((a) => a.kind == AttachmentKind.image)
      .length;
  final audio = node.attachments
      .where((a) => a.kind == AttachmentKind.audio)
      .length;
  final files = node.attachments
      .where((a) => a.kind == AttachmentKind.file)
      .length;
  final videos = node.attachments
      .where((a) => a.kind == AttachmentKind.video)
      .length;
  final links = node.attachments.length - photos - audio - files - videos;
  final relations = vault.relationsOf(node).length;
  final backlinks = vault.backlinks(node.id).length;
  final former = formerOf([node]);
  final was = formerBytes(former).clamp(0, sizes.files);
  final total = sizes.note + sizes.files + sizes.history;

  Widget row(String label, String value, {Key? key}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(label, style: TextStyle(color: NColors.textDim)),
        ),
        Expanded(child: Text(value, key: key)),
      ],
    ),
  );
  Widget header(String t) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 2),
    child: Text(
      t,
      style: TextStyle(color: context.accent, fontWeight: FontWeight.bold),
    ),
  );

  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(node.displayTitle, maxLines: 2),
      content: SingleChildScrollView(
        child: Column(
          key: const Key('noteInfo'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            row('Тип', kindName(node)),
            row('Где', path.isEmpty ? 'Главная' : path.join(' › ')),
            if (node.str('author').trim() case final a when a.isNotEmpty)
              row('Автор', a),
            row('Создано', fmt.format(node.createdAt)),
            row('Изменено', fmt.format(node.updatedAt)),
            if (text.isNotEmpty)
              row('Текст', '$words сл. · ${text.length} симв.'),
            if (node.tags.isNotEmpty)
              row('Теги', node.tags.map((t) => '#$t').join(' ')),
            if (node.attachments.isNotEmpty)
              row(
                'Вложения',
                [
                  if (photos > 0) 'фото $photos',
                  if (videos > 0) 'видео $videos',
                  if (audio > 0) 'аудио $audio',
                  if (files > 0) 'файлы $files',
                  if (links > 0) 'ссылки $links',
                ].join(' · '),
              ),
            if (relations > 0) row('Связи', '$relations'),
            if (backlinks > 0) row('Ссылаются', '$backlinks'),
            if (versions > 0) row('Версий', '$versions в истории'),
            header('Место на телефоне'),
            row('Заметка', humanSize(sizes.note)),
            if (sizes.files > 0) row('Вложения', humanSize(sizes.files - was)),
            if (was > 0)
              formerRow(c, former, () {
                if (!c.mounted) return;
                Navigator.pop(c);
                if (context.mounted) showNoteInfo(context, node);
              }),
            if (sizes.history > 0) row('История', humanSize(sizes.history)),
            row('Всего', humanSize(total), key: const Key('infoTotal')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('ЗАКРЫТЬ'),
        ),
      ],
    ),
  );
}
