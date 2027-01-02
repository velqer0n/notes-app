/// «Сведения» wherever a file can be chosen: of one all that is known, of
/// several what they are together.
library;

import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/image_size.dart' show imageSize;
import '../../data/page_fix.dart' show pictureFormat;
import '../../data/page_zip.dart' show SealedSource;
import '../../data/vault.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart' show openNode;
import '../theme.dart';
import 'attachments_view.dart';
import 'media_grid.dart' show MediaItem;

typedef Fact = (IconData, String, String);

String _day(DateTime t) => DateFormat('d MMM y', 'ru').format(t);

Future<void> showMediaFacts(BuildContext context, List<MediaItem> items) async {
  if (items.isEmpty) return;
  if (items.length == 1) {
    final (n, a) = items.single;
    if (a.kind == AttachmentKind.image) return photoFacts(context, n, a);
    final open = await showFileFacts(context, n, a, () async => const []);
    if (open && context.mounted) await openNode(context, n);
    return;
  }
  final v = context.vault;
  await showFacts(
    context,
    'Выбрано: ${items.length}',
    _together(items),
    more: _pictures(v, [for (final (_, a) in items) a]),
  );
}

List<Fact> _together(List<MediaItem> items) {
  // One file may stand in several notes.
  final files = {for (final (_, a) in items) a.id: a}.values.toList();
  final kinds = <AttachmentKind, int>{};
  for (final a in files) {
    kinds[a.kind] = (kinds[a.kind] ?? 0) + 1;
  }
  final bytes = files.fold(0, (s, a) => s + a.size);
  final days = [for (final a in files) a.createdAt]..sort();
  final from = _day(days.first), to = _day(days.last);
  final notes = {for (final (n, _) in items) n.id: n.displayTitle};
  return [
    (
      Icons.perm_media_outlined,
      'Что это',
      [
        for (final (k, label) in const [
          (AttachmentKind.image, 'фото'),
          (AttachmentKind.video, 'видео'),
          (AttachmentKind.audio, 'аудио'),
          (AttachmentKind.file, 'файлы'),
          (AttachmentKind.link, 'ссылки'),
          (AttachmentKind.noteLink, 'заметки'),
        ])
          if (kinds[k] case final n?) '$label: $n',
      ].join(', '),
    ),
    (Icons.sd_storage, 'Весят', formatSize(bytes)),
    if (bytes > 0)
      (Icons.scale_outlined, 'В среднем', formatSize(bytes ~/ files.length)),
    (Icons.event, 'Добавлены', from == to ? from : '$from — $to'),
    (
      Icons.description,
      'Заметки',
      notes.length > 4
          ? '${notes.values.take(3).join(', ')} и ещё ${notes.length - 3}'
          : notes.values.join(', '),
    ),
  ];
}

/// Sizes and kinds of the pictures, by the beginnings of their files.
Future<List<Fact>> _pictures(Vault v, List<Attachment> all) async {
  final l = {
    for (final a in all)
      if (a.kind == AttachmentKind.image && a.hasBlob) a.id,
  };
  if (l.isEmpty || l.length > 1000) return const [];
  final formats = <String, int>{};
  (int, int)? small, big;
  for (final id in l) {
    try {
      final head = await SealedSource(
        v.cipher,
        v.store.attachmentFile(id),
      ).read(0, 1 << 16);
      final f = pictureFormat(head);
      if (f.isNotEmpty) formats[f] = (formats[f] ?? 0) + 1;
      final s = imageSize(head);
      if (s == null || s.$1 <= 0 || s.$2 <= 0) continue;
      if (small == null || s.$1 * s.$2 < small.$1 * small.$2) small = s;
      if (big == null || s.$1 * s.$2 > big.$1 * big.$2) big = s;
    } catch (_) {
      // Not on the phone: told of the others.
    }
  }
  String words((int, int) s) => '${s.$1} × ${s.$2}';
  return [
    if (small != null && big != null)
      (
        Icons.photo_size_select_large,
        'Размер',
        small == big ? words(big) : 'от ${words(small)} до ${words(big)}',
      ),
    if (formats.isNotEmpty)
      (
        Icons.image_outlined,
        'Формат',
        formats.length == 1
            ? formats.keys.single
            : [for (final e in formats.entries) '${e.key}: ${e.value}']
                  .join(', '),
      ),
  ];
}

/// Of a file of the phone, not taken in yet.
Future<void> showPhoneFacts(
  BuildContext context, {
  required String name,
  int size = 0,
  DateTime? date,
  String album = '',
  String path = '',
  Duration length = Duration.zero,
  File? file,
}) => showFacts(
  context,
  name.isEmpty ? 'Без названия' : name,
  [
    if (size > 0) (Icons.sd_storage, 'Весит', formatSize(size)),
    if (date != null)
      (Icons.event, 'Дата', DateFormat('d MMM y, HH:mm', 'ru').format(date)),
    if (length > Duration.zero)
      (
        Icons.schedule,
        'Длится',
        '${length.inMinutes}:${'${length.inSeconds % 60}'.padLeft(2, '0')}',
      ),
    if (album.isNotEmpty) (Icons.photo_album_outlined, 'Альбом', album),
    if (path.isNotEmpty) (Icons.folder_outlined, 'Где лежит', path),
  ],
  more: file == null && path.isEmpty
      ? null
      : () async {
          try {
            final f = await (file ?? File(path)).open();
            try {
              final head = await f.read(1 << 18);
              final s = imageSize(head), kind = pictureFormat(head);
              return <Fact>[
                if (s != null)
                  (
                    Icons.photo_size_select_large,
                    'Размер',
                    '${s.$1} × ${s.$2}',
                  ),
                if (kind.isNotEmpty) (Icons.image_outlined, 'Формат', kind),
              ];
            } finally {
              await f.close();
            }
          } on FileSystemException {
            return const <Fact>[];
          }
        }(),
);

Future<void> showFacts(
  BuildContext context,
  String title,
  List<Fact> facts, {
  Future<List<Fact>>? more,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      key: const Key('mediaFacts'),
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 8),
          for (final (i, l, t) in facts) infoRow(i, l, t),
          if (more != null)
            FutureBuilder(
              future: more,
              builder: (_, s) => Column(
                children: s.connectionState == ConnectionState.done
                    ? [
                        for (final (i, l, t) in s.data ?? const <Fact>[])
                          infoRow(i, l, t),
                      ]
                    : [infoRow(Icons.hourglass_empty, 'Размер', 'смотрю…')],
              ),
            ),
        ],
      ),
    ),
  ),
);

/// «Сведения» as a button of a bar.
Widget factsButton(VoidCallback onPressed, {Key? key}) => IconButton(
  key: key,
  tooltip: 'Сведения',
  icon: Icon(Icons.info_outline, color: NColors.text),
  onPressed: onPressed,
);
