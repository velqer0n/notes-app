import 'package:material_ui/material_ui.dart';

import '../../data/lyrics.dart';
import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import 'media_grid.dart';
import '../theme.dart';
import 'attachments_view.dart';
import 'note_media.dart';
import 'photo_gallery.dart' show allPhotoIds;
import 'video_view.dart';
import 'gallery_home.dart' show albumItems;
import '../ages/age_chip.dart';

/// «Серия 15 · 07:20» -> 15: frames and clips cut from episodes are named
/// so, and the gallery groups them by episode.
int? episodeOf(Attachment a) =>
    int.tryParse(RegExp(r'^Серия (\d+)').firstMatch(a.name)?[1] ?? '');

/// Every photo (gallery order first) and video of the note itself.
List<Attachment> noteMedia(Node node) {
  final byId = {for (final a in node.attachments) a.id: a};
  final parts = picturesInParts(node);
  return [
    for (final id in allPhotoIds(node)) ?byId[id],
    for (final a in node.attachments)
      if (a.kind == AttachmentKind.video && !parts.contains(a.id)) a,
  ];
}

/// [noteMedia] and the sounds, files and links after it.
List<Attachment> noteFiles(Node node) {
  final texts = lyricsFiles(node);
  return [
    ...noteMedia(node),
    for (final a in node.attachments)
      if (!isPicture(a) && !texts.contains(a.id)) a,
  ];
}

/// Everything of the note on a screen of its own.
void openGalleryScreen(
  BuildContext context,
  Node node, {
  List<Attachment> Function(Node) items = noteFiles,
  bool gallery = true,
  Attachment? pick,
}) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) =>
        NoteMediaScreen(node: node, items: items, gallery: gallery, pick: pick),
  ),
);

/// «Серия 15 · 07:20» -> «07:20».
String? _at(Attachment a) =>
    RegExp(r'^Серия \d+ · (\d+:\d\d)').firstMatch(a.name)?[1];

void openMedia(
  BuildContext context,
  Node node,
  List<Attachment> items,
  Attachment a,
) {
  final same = items.where((x) => x.kind == a.kind).toList();
  final i = same.indexOf(a);
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => a.kind == AttachmentKind.video
          ? VideoViewer(node: node, videos: same, initial: i)
          : ImageViewer(node: node, images: same, initial: i),
    ),
  );
}

/// One photo or video as a tile; a video plays from its own button.
class MediaTile extends StatelessWidget {
  final Node node;
  final List<Attachment> items;
  final Attachment attachment;
  final VoidCallback? onLongPress;
  const MediaTile({
    super.key,
    required this.node,
    required this.items,
    required this.attachment,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: Key('mediaTile_${attachment.id}'),
    onTap: () => openMedia(context, node, items, attachment),
    onLongPress: onLongPress,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        color: NColors.panel,
        child: attachment.kind == AttachmentKind.video
            ? VideoThumb(
                attachment: attachment,
                onOpen: () => openMedia(context, node, items, attachment),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  EncryptedImage(attachmentId: attachment.id),
                  if (attachment.caption.isNotEmpty)
                    const Positioned(right: 4, bottom: 4, child: CaptionMark()),
                  Positioned(
                    right: attachment.caption.isEmpty ? 4 : 26,
                    bottom: 4,
                    child: AgeBadge(node, attachment),
                  ),
                  // When in the episode the frame is.
                  if (_at(attachment) case final at?)
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          at,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    ),
  );
}

/// Photos and videos of a note as one strip that scrolls sideways, with
/// all of them on a screen behind it: a note with thirty frames stays short.
class MediaStrip extends StatelessWidget {
  final Node node;
  final List<Attachment> items;

  /// Opens all of them; with one held, that one is picked.
  final void Function([Attachment? pick]) onAll;
  const MediaStrip({
    super.key,
    required this.node,
    required this.items,
    required this.onAll,
  });

  @override
  Widget build(BuildContext context) {
    const h = 112.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: h,
          child: ListView.separated(
            key: const Key('mediaStrip'),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (c, i) => SizedBox(
              width: h * 16 / 9,
              child: MediaTile(
                node: node,
                items: items,
                attachment: items[i],
                onLongPress: () => onAll(items[i]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Deletes photos, videos or sounds into the media trash, with «Отменить»
/// right away; files and links (no file kept) are removed as before.
Future<void> trashMedia(Vault vault, List<(Node, Attachment)> list) async {
  await vault.trashAttachments(list);
  if (list.isEmpty) return;
  final kinds = {for (final (_, a) in list) a.kind};
  final what = list.length > 1
      ? 'Удалено: ${list.length}'
      : switch (kinds.first) {
          AttachmentKind.image => 'Фото в корзине',
          AttachmentKind.video => 'Видео в корзине',
          AttachmentKind.audio => 'Аудио в корзине',
          _ => 'Файл в корзине',
        };
  final ids = {for (final (n, a) in list) (n.id, a.id)};
  Toasts.instance.show(
    what,
    action: ToastAction('ОТМЕНИТЬ', () async {
      await vault.restoreAll([
        for (final t in vault.media.trash)
          if (ids.contains((t.nodeId, t.attachment.id))) t,
      ]);
    }),
  );
}

/// «Добавить в альбом»: own albums (playlists for sounds) and a new one.
Future<bool> pickAlbumFor(BuildContext context, List<MediaItem> items) async {
  if (items.isEmpty) return false;
  final vault = context.vault;
  final sounds = items.every((it) => it.$2.kind == AttachmentKind.audio);
  final kind = sounds ? 'playlist' : 'album';
  final own = [
    for (final al in vault.media.albums)
      if (al.kind == kind && vault.albumOpen(al)) al,
  ];
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                sounds
                    ? 'В плейлист · ${items.length}'
                    : 'В альбом · ${items.length}',
              ),
              subtitle: const Text('Без копии файла: заметки не меняются'),
            ),
            ListTile(
              key: const Key('albumNew'),
              leading: const Icon(Icons.add),
              title: Text(sounds ? 'Новый плейлист' : 'Новый альбом'),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            for (final al in own)
              ListTile(
                key: Key('albumPick_${al.id}'),
                leading: Icon(
                  sounds ? Icons.queue_music : Icons.photo_album_outlined,
                ),
                title: Text(al.name),
                trailing: Text(
                  // Seen before the tap: nothing would be added.
                  items.every(
                        (it) => vault.media.filesOf(al).contains(it.$2.id),
                      )
                      ? 'уже там'
                      : '${albumItems(vault, al).length}',
                ),
                onTap: () => Navigator.pop(c, al),
              ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return false;
  final refs = [for (final (n, a) in items) MediaRef(n.id, a.id)];
  MediaAlbum album;
  if (r == 'new') {
    final name = await promptText(
      context,
      sounds ? 'Новый плейлист' : 'Новый альбом',
      hint: 'Название',
      ok: 'СОЗДАТЬ',
      required: true,
    );
    if (name == null || name.trim().isEmpty) return false;
    album = await vault.createAlbum(name.trim(), kind: kind, items: refs);
    Toasts.instance.show('«${album.name}»: ${refs.length}');
    return true;
  }
  album = r as MediaAlbum;
  final added = await vault.addToAlbum(album, refs);
  Toasts.instance.show(
    added == refs.length
        ? '«${album.name}»: +$added'
        : added == 0
        ? 'В «${album.name}» это уже есть'
        : '«${album.name}»: +$added, остальные уже там',
  );
  return true;
}
