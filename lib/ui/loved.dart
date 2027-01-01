/// What is loved is not deleted by the way: «выбрать все» leaves it out, and
/// before anything goes the favourites in it are shown.
library;

import 'package:material_ui/material_ui.dart';

import '../data/media_library.dart';
import '../data/models.dart';
import '../data/vault.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show EncryptedImage;
import 'widgets/media_grid.dart' show MediaItem, MediaSelection;
import 'widgets/media_notes.dart' show openNotesWith;
import 'widgets/note_media.dart' show iconOf;

/// A favourite about to go. [name] is null when it lies behind a password:
/// only that it is there may be told.
typedef Loved = ({String? name, String where, Attachment? file});

/// The favourites of [roots] with everything under them: notes with a star
/// and files with a heart. [trashed]: in the trash too.
List<Loved> lovedIn(Vault v, Iterable<Node> roots, {bool trashed = false}) {
  final under = <String?, List<Node>>{};
  for (final n in v.all) {
    (under[n.parentId] ??= []).add(n);
  }
  final out = <Loved>[];
  final seen = <String>{};
  void look(Node n, bool shut) {
    if (!seen.add(n.id)) return;
    if (n.starred) {
      out.add((name: shut ? null : n.displayTitle, where: '', file: null));
    }
    for (final a in n.attachments) {
      if (!v.media.favorites.contains(a.id) || !seen.add('a:${a.id}')) continue;
      out.add((
        name: shut ? null : a.name,
        where: n.displayTitle,
        file: shut ? null : a,
      ));
    }
    final inside = shut || n.isFolder && v.needsUnlock(n);
    for (final c in under[n.id] ?? const <Node>[]) {
      if (trashed || !c.isTrashed) look(c, inside);
    }
  }

  for (final n in roots) {
    look(n, v.isClosed(n));
  }
  return out;
}

/// Ids of the notes and folders with a favourite in them.
Set<String> lovedHolders(Vault v) {
  final out = <String>{};
  for (final n in v.all) {
    if (!n.starred &&
        !n.attachments.any((a) => v.media.favorites.contains(a.id))) {
      continue;
    }
    if (v.isHidden(n)) continue;
    out.addAll([for (final x in v.path(n.id)) x.id]);
  }
  return out;
}

/// The favourites among [items] that no other note would show any more.
List<Loved> lovedFiles(Vault v, Iterable<MediaItem> items) {
  final from = <String, Set<String>>{};
  for (final (n, a) in items) {
    (from[a.id] ??= {}).add(n.id);
  }
  final seen = <String>{};
  return [
    for (final (n, a) in items)
      if (v.media.favorites.contains(a.id) &&
          seen.add(a.id) &&
          openNotesWith(v, a).every((x) => from[a.id]!.contains(x.id)))
        (name: a.name, where: n.displayTitle, file: a),
  ];
}

/// The favourites in the trash of media among [list].
List<Loved> lovedTrash(Vault v, Iterable<TrashedMedia> list) => lovedFiles(v, [
  for (final t in list)
    (
      v.get(t.nodeId) ??
          Node(id: t.nodeId, type: NodeType.note, title: '(удалена)'),
      t.attachment,
    ),
]);

/// Asks before deleting what holds [loved], showing it; without any it is a
/// usual question, and none at all when [always] is false.
Future<bool> confirmLoved(
  BuildContext context,
  String title, {
  required List<Loved> loved,
  String? message,
  bool always = true,
}) async {
  if (loved.isEmpty) {
    return !always ||
        await confirm(
          context,
          title,
          message: message,
          ok: 'УДАЛИТЬ',
          danger: true,
        );
  }
  final open = [
    for (final l in loved)
      if (l.name != null) l,
  ];
  final shut = loved.length - open.length;
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      key: const Key('lovedAsk'),
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.favorite, size: 18, color: NColors.danger),
                const SizedBox(width: 8),
                Expanded(child: Text('Здесь есть избранное: ${loved.length}')),
              ],
            ),
            const SizedBox(height: 8),
            if (open.length < 8)
              for (final l in open) _row(l)
            else
              SizedBox(
                height: 300,
                child: ListView.builder(
                  itemCount: open.length,
                  itemBuilder: (c, i) => _row(open[i]),
                ),
              ),
            if (shut > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  open.isEmpty
                      ? 'Лежит в папке под паролем'
                      : 'И ещё в папке под паролем: $shut',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              'Точно удалить?${message == null ? '' : ' $message'}',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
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
          key: const Key('lovedDelete'),
          onPressed: () => Navigator.pop(c, true),
          style: TextButton.styleFrom(foregroundColor: NColors.danger),
          child: const Text('УДАЛИТЬ'),
        ),
      ],
    ),
  );
  return r ?? false;
}

Widget _row(Loved l) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    children: [
      SizedBox.square(
        dimension: 40,
        child: switch (l.file) {
          final a? when a.kind == AttachmentKind.image => ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: EncryptedImage(attachmentId: a.id, cacheWidth: 120),
          ),
          final a? => Icon(iconOf(a), color: NColors.textDim),
          _ => Icon(Icons.star, color: NColors.textDim),
        },
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.name!, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (l.where.isNotEmpty)
              Text(
                l.where,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 12.5),
              ),
          ],
        ),
      ),
    ],
  ),
);

/// What a tap on «Выбрать все» does: all but the loved, then those too, then
/// none. [left] — the loved ones not picked by it.
({List<T> pick, bool clear, List<T> left}) pickNext<T>(
  List<T> all,
  bool Function(T) has,
  bool Function(T) loved,
) {
  if (all.every(has)) return (pick: const [], clear: true, left: const []);
  final plain = [
    for (final x in all)
      if (!loved(x)) x,
  ];
  if (plain.isEmpty || plain.every(has)) {
    return (pick: all, clear: false, left: const []);
  }
  return (
    pick: plain,
    clear: false,
    left: [
      for (final x in all)
        if (loved(x) && !has(x)) x,
    ],
  );
}

/// Says that [left] favourites were not picked, and picks them if wanted.
void tellLeft(int left, VoidCallback pick) {
  if (left == 0) return;
  Toasts.instance.show(
    'Избранное не отмечено: $left',
    action: ToastAction('ОТМЕТИТЬ', pick),
  );
}

/// «Выбрать все» of files, without the loved ones at first.
void pickAllBut(Vault v, MediaSelection sel, List<MediaItem> items) {
  final r = pickNext(
    items,
    (it) => sel.has(it.$2),
    (it) => v.media.favorites.contains(it.$2.id),
  );
  if (r.clear) return sel.clear();
  sel.set([for (final it in r.pick) it.$2], true);
  final left = {for (final it in r.left) it.$2.id: it.$2};
  tellLeft(left.length, () {
    if (sel.active) sel.set(left.values, true);
  });
}
