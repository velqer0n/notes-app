import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'note_info.dart';

/// What several items (or one folder) hold: notes by kind, photos, videos
/// and other files with their weight, the heaviest notes and titles that
/// have no poster yet. Folders count with everything inside.
class SelectionStats {
  int folders = 0;
  int locked = 0;
  final kinds = <String, int>{};
  final files = <AttachmentKind, ({int count, int bytes})>{};
  final heavy = <(Node, int)>[];
  final noPoster = <Node>[];

  /// Edited files whose earlier ones are still kept.
  Map<String, Attachment> former = {};
  int noteBytes = 0, fileBytes = 0, historyBytes = 0;

  int get notes => kinds.values.fold(0, (a, b) => a + b);
  int get total => noteBytes + fileBytes + historyBytes;
}

/// The items [ids] and everything inside the folders among them, once
/// each; trashed ones and locked folders' insides are left out.
List<Node> selectionContents(Vault v, Iterable<String> ids) {
  final seen = <String>{};
  final out = <Node>[];
  final kids = <String, List<Node>>{};
  for (final n in v.all) {
    if (!n.isTrashed && n.parentId != null) {
      (kids[n.parentId!] ??= []).add(n);
    }
  }
  void walk(Node n) {
    if (!seen.add(n.id)) return;
    out.add(n);
    if (n.isFolder && !v.needsUnlock(n)) {
      for (final c in kids[n.id] ?? const <Node>[]) {
        walk(c);
      }
    }
  }

  for (final id in ids) {
    final n = v.get(id);
    if (n != null && !n.isTrashed) walk(n);
  }
  return out;
}

Future<SelectionStats> selectionStats(Vault v, Iterable<String> ids) async {
  final s = SelectionStats();
  final counted = <String>{};
  final inside = selectionContents(v, ids);
  s.former = formerOf(inside);
  final sizes = (await v.storagesOf([
    for (final n in inside)
      if (!n.isFolder) n,
  ])).iterator;
  for (final n in inside) {
    var twice = 0;
    if (n.isFolder) {
      s.folders++;
      if (v.needsUnlock(n)) s.locked++;
      continue;
    }
    final k = kindName(n);
    s.kinds[k] = (s.kinds[k] ?? 0) + 1;
    for (final a in n.attachments.where((a) => a.hasBlob)) {
      // A file of several notes takes its space once.
      if (!counted.add(a.id)) {
        twice += a.size;
        continue;
      }
      final was = s.files[a.kind] ?? (count: 0, bytes: 0);
      s.files[a.kind] = (count: was.count + 1, bytes: was.bytes + a.size);
    }
    sizes.moveNext();
    final size = sizes.current;
    s.noteBytes += size.note;
    s.fileBytes += math.max(0, size.files - twice);
    s.historyBytes += size.history;
    s.heavy.add((n, size.note + size.files + size.history));
    if (n.template?.id == 'title' && n.gallery.isEmpty) s.noPoster.add(n);
  }
  s.heavy.sort((a, b) => b.$2.compareTo(a.$2));
  if (s.heavy.length > 5) s.heavy.removeRange(5, s.heavy.length);
  s.noPoster.sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
  return s;
}

/// What [work] gives; when it takes a while, a small window tells so, and
/// closing it gives up (null).
Future<T?> whileCounting<T>(BuildContext context, Future<T> work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  Route<void>? shown;
  var over = false;
  final given = Completer<T?>();
  final late = Timer(const Duration(milliseconds: 250), () {
    if (over || !nav.mounted) return;
    final r = shown = DialogRoute<void>(
      context: nav.context,
      builder: (_) => const AlertDialog(
        key: Key('counting'),
        content: Row(
          children: [
            SizedBox.square(dimension: 24, child: CircularProgressIndicator()),
            SizedBox(width: 16),
            Text('Считаю…'),
          ],
        ),
      ),
    );
    unawaited(
      nav.push(r).then((_) {
        if (!given.isCompleted) given.complete(null);
      }),
    );
  });
  unawaited(
    work.then(
      (v) {
        if (!given.isCompleted) given.complete(v);
      },
      onError: (Object e, StackTrace s) {
        if (!given.isCompleted) given.completeError(e, s);
      },
    ),
  );
  try {
    return await given.future;
  } finally {
    over = true;
    late.cancel();
    if (shown case final r? when r.isActive) nav.removeRoute(r);
  }
}

const _kindLabels = {
  AttachmentKind.image: 'Фото',
  AttachmentKind.video: 'Видео',
  AttachmentKind.audio: 'Аудио',
  AttachmentKind.file: 'Файлы',
};

Future<void> showSelectionInfo(
  BuildContext context,
  List<String> ids, {
  String? title,
}) async {
  final vault = context.vault;
  final s = await whileCounting(context, selectionStats(vault, ids));
  if (s == null || !context.mounted) return;
  final was = formerBytes(s.former).clamp(0, s.fileBytes);

  Widget row(String label, String value, {Key? key}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: NColors.textDim)),
        ),
        const SizedBox(width: 8),
        Text(value, key: key),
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
  final kinds = s.kinds.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  const maxPosterless = 10;

  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title ?? 'Выбрано: ${ids.length}', maxLines: 2),
      content: SingleChildScrollView(
        child: Column(
          key: const Key('selectionInfo'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            row('Заметок', '${s.notes}', key: const Key('selNotes')),
            if (s.folders > 0) row('Папок', '${s.folders}'),
            if (s.locked > 0)
              row('Закрыты паролем', '${s.locked} (внутрь не считал)'),
            if (kinds.length > 1 || (kinds.isNotEmpty && s.folders > 0)) ...[
              header('По видам'),
              for (final e in kinds) row(e.key, '${e.value}'),
            ],
            if (s.files.isNotEmpty) ...[
              header('Вложения'),
              for (final k in _kindLabels.keys)
                if (s.files[k] case final f?)
                  row(
                    _kindLabels[k]!,
                    '${f.count} · ${humanSize(f.bytes)}',
                    key: Key('selFiles_${k.name}'),
                  ),
            ],
            header('Место на телефоне'),
            row('Заметки', humanSize(s.noteBytes)),
            if (s.fileBytes > was)
              row('Вложения', humanSize(s.fileBytes - was)),
            if (was > 0)
              formerRow(c, s.former, () {
                if (!c.mounted) return;
                Navigator.pop(c);
                if (context.mounted) {
                  showSelectionInfo(context, ids, title: title);
                }
              }),
            if (s.historyBytes > 0) row('История', humanSize(s.historyBytes)),
            row('Всего', humanSize(s.total), key: const Key('selTotal')),
            if (s.heavy.length > 1 && s.heavy.first.$2 > 0) ...[
              header('Самые тяжёлые'),
              for (final (n, b) in s.heavy)
                if (b > 0) row(n.displayTitle, humanSize(b)),
            ],
            if (s.noPoster.isNotEmpty) ...[
              header('Тайтлы без постера: ${s.noPoster.length}'),
              for (final n in s.noPoster.take(maxPosterless))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(n.displayTitle),
                ),
              if (s.noPoster.length > maxPosterless)
                Text(
                  'и ещё ${s.noPoster.length - maxPosterless}',
                  style: TextStyle(color: NColors.textDim),
                ),
            ],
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
