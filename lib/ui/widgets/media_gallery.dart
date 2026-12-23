import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import 'media_grid.dart';
import '../theme.dart';
import 'attachments_view.dart';
import 'photo_gallery.dart' show allPhotoIds;
import 'video_view.dart';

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

void openGalleryScreen(BuildContext context, Node node) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => MediaGalleryScreen(node: node, items: noteMedia(node)),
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
/// «Все» opening them in a gallery: a note with thirty frames stays short.
class MediaStrip extends StatelessWidget {
  final Node node;
  final List<Attachment> items;
  final void Function(Attachment a)? onMenu;
  const MediaStrip({
    super.key,
    required this.node,
    required this.items,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final photos = items.where((a) => a.kind == AttachmentKind.image).length;
    final videos = items.length - photos;
    const h = 112.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                [
                  if (photos > 0) 'Фото $photos',
                  if (videos > 0) 'Видео $videos',
                ].join(' · '),
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
            TextButton.icon(
              key: const Key('mediaAll'),
              icon: const Icon(Icons.grid_view, size: 18),
              label: Text('Все ${items.length}'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MediaGalleryScreen(node: node, items: items),
                ),
              ),
            ),
          ],
        ),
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
                onLongPress: onMenu == null ? null : () => onMenu!(items[i]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// All photos and videos of a note: «Все / Фото / Видео», two tiles a
/// row in the shape of a frame; grouped by episode when they come from
/// episodes.
class MediaGalleryScreen extends StatefulWidget {
  final Node node;
  final List<Attachment> items;
  const MediaGalleryScreen({
    super.key,
    required this.node,
    required this.items,
  });

  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  /// null = all.
  AttachmentKind? _kind;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.vault,
    builder: (context, _) => _page(context),
  );

  Widget _page(BuildContext context) {
    // Without what was deleted since.
    final here = {for (final a in widget.node.attachments) a.id};
    final all = [
      for (final a in widget.items)
        if (here.contains(a.id)) a,
    ];
    final shown = _kind == null
        ? all
        : all.where((a) => a.kind == _kind).toList();
    final photos = all.where((a) => a.kind == AttachmentKind.image).length;
    final videos = all.length - photos;
    // Runs of one episode get a heading; others go under none.
    final groups = <(int?, List<Attachment>)>[];
    for (final a in shown) {
      final ep = episodeOf(a);
      if (groups.isEmpty || groups.last.$1 != ep) groups.add((ep, []));
      groups.last.$2.add(a);
    }
    final grouped = groups.any((g) => g.$1 != null);
    Widget chip(String label, AttachmentKind? k) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: Key('mediaKind_${k?.name ?? 'all'}'),
        label: Text(label),
        selected: _kind == k,
        onSelected: (_) => setState(() => _kind = k),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.node.title)),
      body: CustomScrollView(
        slivers: [
          if (photos > 0 && videos > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    chip('Все ${all.length}', null),
                    chip('Фото $photos', AttachmentKind.image),
                    chip('Видео $videos', AttachmentKind.video),
                  ],
                ),
              ),
            ),
          for (final (ep, items) in groups) ...[
            if (grouped)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                  child: Text(
                    ep == null ? 'Другое' : 'Серия $ep',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 16 / 9,
                ),
                itemCount: items.length,
                itemBuilder: (c, i) => MediaTile(
                  node: widget.node,
                  items: shown,
                  attachment: items[i],
                ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

/// Deletes photos, videos or sounds into the media trash, with «Отменить»
/// right away; files and links (no file kept) are removed as before.
Future<void> trashMedia(Vault vault, List<(Node, Attachment)> list) async {
  for (final (n, a) in list) {
    await vault.trashAttachment(n, a.id);
  }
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
      for (final t
          in vault.media.trash
              .where((t) => ids.contains((t.nodeId, t.attachment.id)))
              .toList()
              .reversed) {
        await vault.restoreMedia(t);
      }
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
                leading: const Icon(Icons.photo_album_outlined),
                title: Text(al.name),
                trailing: Text('${al.items.length}'),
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
        : '«${album.name}»: +$added, остальные уже там',
  );
  return true;
}
