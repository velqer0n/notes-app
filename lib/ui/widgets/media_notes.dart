import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/note_info.dart' show kindName;
import '../theme.dart';
import 'toasts.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'media_gallery.dart' show trashMedia;
import 'media_grid.dart' show MediaItem;
import 'note_multi_picker.dart';
import '../navigation.dart';
import 'quiet_builder.dart';
import '../loved.dart';

/// Notes that show [a], outside the trash and locked folders.
List<Node> openNotesWith(Vault v, Attachment a) => [
  for (final n in v.notesWith(a.id))
    if (!v.isHidden(n) && !v.isBehindLock(n)) n,
]..sort((x, y) => naturalCompare(x.displayTitle, y.displayTitle));

/// Puts [items] into the notes the user picks: the same files, not copies.
Future<bool> addMediaToNotes(
  BuildContext context,
  List<Attachment> items, {
  Iterable<Node> already = const [],
}) async {
  final vault = context.vault;
  final notes = await pickNotes(
    context,
    vault,
    exclude: '',
    already: {for (final n in already) n.id},
  );
  if (notes == null || notes.isEmpty) return false;
  var added = 0;
  for (final n in notes) {
    for (final a in items) {
      if (await vault.shareAttachmentTo(n, a)) added++;
    }
  }
  Toasts.instance.show(
    added == 0 ? 'Там это уже есть' : 'Добавлено. Места больше не занимает',
  );
  return true;
}

/// «Заметки» of the viewer: where this photo or video stands, with a way
/// into each note, out of it, and into one more.
Future<void> showMediaNotes(BuildContext context, Attachment a) async {
  final open = await showModalBottomSheet<Node>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.6,
        ),
        child: QuietBuilder(
          listenable: c.vault,
          builder: (c, _) {
            final notes = openNotesWith(c.vault, a);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    notes.isEmpty
                        ? 'Ни в одной заметке'
                        : 'В заметках: ${notes.length}',
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final n in notes)
                        ListTile(
                          key: Key('mediaNote_${n.id}'),
                          leading: SizedBox(
                            width: 40,
                            height: 40,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: n.gallery.isEmpty
                                  ? Icon(
                                      Icons.description,
                                      color: NColors.textDim,
                                    )
                                  : EncryptedImage(
                                      attachmentId: n.gallery.first,
                                      cacheWidth: 120,
                                    ),
                            ),
                          ),
                          title: Text(n.displayTitle),
                          subtitle: Text(kindName(n)),
                          onTap: () => Navigator.pop(c, n),
                          trailing: notes.length < 2
                              ? null
                              : IconButton(
                                  key: Key('mediaNoteOut_${n.id}'),
                                  tooltip: 'Убрать из этой заметки',
                                  icon: const Icon(Icons.link_off),
                                  onPressed: () =>
                                      trashMedia(c.vault, [(n, a)]),
                                ),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  key: const Key('mediaNoteAdd'),
                  leading: Icon(Icons.add, color: c.accent),
                  title: const Text('Добавить в заметку'),
                  onTap: () => addMediaToNotes(c, [a], already: notes),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  if (open != null && context.mounted) await openNode(context, open);
}

/// Deletes what is picked in the gallery. What stands in several notes is
/// asked about: gone everywhere, or only from the note shown.
Future<bool> trashFromGallery(
  BuildContext context,
  List<MediaItem> items,
) async {
  final vault = context.vault;
  final shared = [
    for (final it in items)
      if (openNotesWith(vault, it.$2).length > 1) it,
  ];
  var everywhere = false;
  if (shared.isNotEmpty) {
    final one = items.length == 1;
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('trashShared'),
        title: Text(
          one
              ? 'Стоит в нескольких заметках'
              : 'Часть стоит в нескольких заметках',
        ),
        content: Text(
          one
              ? openNotesWith(
                  vault,
                  shared.first.$2,
                ).map((n) => n.displayTitle).join(', ')
              : 'Таких: ${shared.length} из ${items.length}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('trashOne'),
            onPressed: () => Navigator.pop(c, false),
            child: Text(
              one ? 'ТОЛЬКО ИЗ «${shared.first.$1.displayTitle}»' : 'ИЗ ОДНОЙ',
            ),
          ),
          TextButton(
            key: const Key('trashAll'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('ОТОВСЮДУ'),
          ),
        ],
      ),
    );
    if (r == null) return false;
    everywhere = r;
  }
  final out = [
    for (final it in items)
      if (everywhere)
        for (final n in openNotesWith(vault, it.$2)) (n, it.$2)
      else
        it,
  ];
  if (!context.mounted ||
      !await confirmLoved(
        context,
        items.length == 1 ? 'Удалить?' : 'Удалить: ${items.length}?',
        loved: lovedFiles(vault, out),
        always: false,
      )) {
    return false;
  }
  await trashMedia(vault, out);
  return true;
}
