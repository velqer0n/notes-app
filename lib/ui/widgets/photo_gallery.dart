import 'dart:async';

import '../part_lock.dart';
import '../shared_delete.dart';

import 'package:material_ui/material_ui.dart';

import '../../data/covers.dart' show coverKey;
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../editor/photo_editor_screen.dart';
import '../../editor/video_pick.dart' show pickOwnMedia;
import '../app_scope.dart';
import '../theme.dart';
import '../media_add.dart';
import 'attachments_view.dart';
import 'move_grid.dart';
import 'media_gallery.dart' show openGalleryScreen, trashMedia;
import '../who/who_pick.dart' show markWhoFor;
import 'note_media.dart' show attachmentAction;
import 'title_header.dart' show choosePicture;
import '../ages/age_chip.dart';

/// Templates whose notes get a photo gallery at the top.
const galleryTemplates = {
  'character',
  'group',
  'title',
  'technique',
  'location',
  'place',
  'car',
  'story',
};

bool hasGallery(Node n) =>
    n.type == NodeType.person ||
    (n.type == NodeType.note && galleryTemplates.contains(n.template?.id));

/// All photos of [node] for its «Фото» tab: the gallery in its order, then
/// any other picture attached to the note itself (not to a section, map
/// or episode).
List<String> allPhotoIds(Node node) {
  final ids = node.gallery;
  final parts = picturesInParts(node);
  for (final a in node.attachments) {
    if (a.kind == AttachmentKind.image &&
        !ids.contains(a.id) &&
        !parts.contains(a.id)) {
      ids.add(a.id);
    }
  }
  return ids;
}

/// Opens the photos of [node]'s gallery (or [ids]), starting at [index].
void openGallery(
  BuildContext context,
  Node node,
  int index, {
  List<String>? ids,
}) {
  final byId = {for (final a in node.attachments) a.id: a};
  final images = [for (final id in ids ?? node.gallery) ?byId[id]];
  if (images.isEmpty) return;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ImageViewer(node: node, images: images, initial: index),
    ),
  );
}

/// Adds photos to the end of [node]'s gallery (videos stand beside it).
/// They come in one by one, in the background.
Future<void> addGalleryPhoto(BuildContext context, Node node) =>
    showAddSheet(context, node, gallery: true);

/// The main photo of [node] (its cover) anew: one of its pictures, one of
/// another note, or a new one. Those it had stay.
Future<void> changeMainPhoto(
  BuildContext context,
  Node node,
  VoidCallback onChanged,
) async {
  final vault = context.vault, services = context.services;
  final now = node.gallery.firstOrNull;
  final images = [
    for (final a in node.attachments)
      if (a.kind == AttachmentKind.image) a.id,
  ];
  // Nothing to choose from yet: every way to add, several at once.
  if (images.isEmpty) {
    await addGalleryPhoto(context, node);
    return onChanged();
  }
  final what = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, icon, title, sub) in [
              if (images.any((x) => x != now))
                (
                  'here',
                  Icons.photo_library_outlined,
                  'Из фото этой записи',
                  'Уже добавлено: ${images.length}',
                ),
              (
                'notty',
                Icons.collections_bookmark,
                'Из других заметок',
                'Без второй копии',
              ),
              ('phone', Icons.add_a_photo, 'Из галереи телефона', null),
              ('camera', Icons.photo_camera, 'Сфотографировать', null),
            ])
              ListTile(
                key: Key('mainPhoto_$id'),
                leading: Icon(icon, color: c.accent),
                title: Text(title),
                subtitle: sub == null ? null : Text(sub),
                onTap: () => Navigator.pop(c, id),
              ),
          ],
        ),
      ),
    ),
  );
  if (what == null || !context.mounted) return;
  String? id;
  switch (what) {
    case 'here':
      id = await choosePicture(context, images, now, title: 'Главное фото');
    case 'notty':
      final got = await pickOwnMedia(context, node, one: true);
      if (got == null || got.isEmpty) return;
      await vault.attachAll(node, [Attachment.fromJson(got.first.toJson())]);
      id = got.first.id;
    case 'phone' || 'camera':
      final f = await services.pickImage(
        camera: what == 'camera',
        compress: vault.settings.compressImages,
      );
      if (f == null) return;
      id = (await vault.addFileAttachment(
        node,
        f,
        kind: AttachmentKind.image,
      )).id;
  }
  if (id == null) return;
  makeMainPhoto(node, id);
  await vault.save(node);
  onChanged();
}

/// [id] first among the photos of [node].
void makeMainPhoto(Node node, String id) {
  node.data.remove(coverKey);
  node.gallery = [id, ...node.gallery.where((x) => x != id)];
}

/// The photos of a character, group, person… The first is the main one:
/// big here (unless [compact], where the caller shows it) and the note's
/// icon. The others are thumbnails below; a tap opens them full screen.
class PhotoGallery extends StatelessWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;

  /// Only the strip of thumbnails (the person screen has its own avatar).
  final bool compact;

  const PhotoGallery({
    super.key,
    required this.node,
    required this.readOnly,
    required this.onChanged,
    this.compact = false,
  });

  Future<void> _add(BuildContext context) async {
    await addGalleryPhoto(context, node);
    onChanged();
  }

  Future<void> _menu(BuildContext context, String id) =>
      photoMenu(context, node, id, node.gallery, onChanged);

  @override
  Widget build(BuildContext context) {
    final off = context.vault.ages.files;
    final ids = [
      for (final id in node.gallery)
        if (!off.contains(id)) id,
    ];
    if (ids.isEmpty) {
      if (readOnly || compact) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton.icon(
          key: const Key('galleryAdd'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            foregroundColor: NColors.textDim,
            side: BorderSide(color: NColors.panelLight),
          ),
          icon: const Icon(Icons.add_a_photo),
          label: Text(
            node.template?.id == 'story' ? 'Обложка' : 'Добавить фото',
          ),
          onPressed: () => _add(context),
        ),
      );
    }
    // People show the main photo as their avatar: smaller strip there.
    final h = compact ? 96.0 : 200.0;
    if (compact && readOnly && ids.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A long row is not swiped to its end to see them all.
          if (ids.length > 6)
            InkWell(
              key: const Key('galleryAllTop'),
              onTap: () => openGalleryScreen(context, node),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Фото: ${ids.length}',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    Text('Все', style: TextStyle(color: context.accent)),
                    Icon(Icons.chevron_right, color: context.accent, size: 20),
                  ],
                ),
              ),
            ),
          SizedBox(
            height: h,
            child: ListView(
              key: const Key('galleryStrip'),
              scrollDirection: Axis.horizontal,
              children: [
                for (final (i, id) in ids.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      key: Key('galleryThumb_$i'),
                      onTap: () => openGallery(context, node, i, ids: ids),
                      onLongPress: readOnly ? null : () => _menu(context, id),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          children: [
                            Container(
                              color: NColors.panel,
                              child: EncryptedImage(
                                attachmentId: id,
                                height: h,
                              ),
                            ),
                            if (i == 0 && ids.length > 1)
                              Positioned(
                                left: 6,
                                top: 6,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(
                                    color: Colors.black54,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.star,
                                    size: 14,
                                    color: context.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (ids.length > 4)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      key: const Key('galleryAll'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => openGalleryScreen(context, node),
                      child: Container(
                        width: compact ? 72 : 96,
                        decoration: BoxDecoration(
                          color: NColors.panel,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.grid_view, color: NColors.textDim),
                            const SizedBox(height: 4),
                            Text(
                              'Все ${ids.length}',
                              style: TextStyle(
                                color: NColors.textDim,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (!readOnly)
                  InkWell(
                    key: const Key('galleryMore'),
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _add(context),
                    child: Container(
                      width: compact ? 72 : 96,
                      decoration: BoxDecoration(
                        color: NColors.panel,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(Icons.add_a_photo, color: NColors.textDim),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Long-press menu of a photo in [ids] (the order shown): make main, move,
/// download, delete. The new order is saved as the gallery.
Future<void> photoMenu(
  BuildContext context,
  Node node,
  String id,
  List<String> ids,
  VoidCallback onChanged,
) async {
  final vault = context.vault;
  ids = [...ids];
  final fav = vault.media.favorites.contains(id);
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (ids.first != id)
              ListTile(
                key: const Key('photoMain'),
                leading: const Icon(Icons.star),
                title: const Text('Сделать главным'),
                onTap: () => Navigator.pop(c, 'main'),
              ),
            ListTile(
              key: const Key('photoEdit'),
              leading: const Icon(Icons.edit),
              title: const Text('Изменить'),
              subtitle: const Text('Обрезка, фон, цвет, рисунок, текст'),
              onTap: () => Navigator.pop(c, 'edit'),
            ),
            if (node.attachments.any((a) => a.id == id && a.orig != null))
              ListTile(
                key: const Key('photoRevert'),
                leading: const Icon(Icons.settings_backup_restore),
                title: const Text('Вернуть оригинал'),
                onTap: () => Navigator.pop(c, 'revert'),
              ),
            if (ids.indexOf(id) > 0)
              ListTile(
                leading: const Icon(Icons.arrow_back),
                title: const Text('Сдвинуть левее'),
                onTap: () => Navigator.pop(c, 'left'),
              ),
            if (ids.indexOf(id) < ids.length - 1)
              ListTile(
                leading: const Icon(Icons.arrow_forward),
                title: const Text('Сдвинуть правее'),
                onTap: () => Navigator.pop(c, 'right'),
              ),
            ListTile(
              key: const Key('photoDownload'),
              leading: const Icon(Icons.download),
              title: const Text('Скачать на телефон'),
              onTap: () => Navigator.pop(c, 'download'),
            ),
            if (ids.length > 1)
              ListTile(
                key: const Key('photoDownloadAll'),
                leading: const Icon(Icons.download_for_offline),
                title: Text('Скачать все фото (${ids.length})'),
                onTap: () => Navigator.pop(c, 'downloadAll'),
              ),
            ListTile(
              key: const Key('photoCaption'),
              leading: const Icon(Icons.notes),
              title: const Text('Подпись'),
              onTap: () => Navigator.pop(c, 'caption'),
            ),
            ListTile(
              key: const Key('photo_favorite'),
              leading: Icon(fav ? Icons.favorite : Icons.favorite_border),
              title: Text(fav ? 'Убрать из избранного' : 'В избранное'),
              onTap: () => Navigator.pop(c, 'favorite'),
            ),
            ListTile(
              key: const Key('photo_share'),
              leading: const Icon(Icons.share),
              title: const Text('Поделиться'),
              onTap: () => Navigator.pop(c, 'share'),
            ),
            ListTile(
              key: const Key('photo_album'),
              leading: const Icon(Icons.photo_album_outlined),
              title: const Text('В альбом'),
              onTap: () => Navigator.pop(c, 'album'),
            ),
            ListTile(
              key: const Key('photo_tags'),
              leading: const Icon(Icons.label_outline),
              title: const Text('Теги'),
              onTap: () => Navigator.pop(c, 'tags'),
            ),
            ListTile(
              key: const Key('photo_who'),
              leading: const Icon(Icons.face),
              title: const Text('Кто на фото'),
              onTap: () => Navigator.pop(c, 'who'),
            ),
            ListTile(
              key: const Key('photo_translate'),
              leading: const Icon(Icons.translate),
              title: const Locked({
                Needs.pages,
                Needs.translate,
              }, child: Text('Перевести надписи')),
              onTap: () => Navigator.pop(c, 'translate'),
            ),
            ListTile(
              key: const Key('photo_info'),
              leading: const Icon(Icons.info_outline),
              title: const Text('Сведения'),
              onTap: () => Navigator.pop(c, 'info'),
            ),
            ListTile(
              key: const Key('photoPick'),
              leading: const Icon(Icons.checklist),
              title: const Text('Выбрать несколько'),
              onTap: () => Navigator.pop(c, 'pick'),
            ),
            ListTile(
              key: const Key('photoDelete'),
              leading: const Icon(Icons.delete, color: NColors.danger),
              title: const Text(
                'Удалить фото',
                style: TextStyle(color: NColors.danger),
              ),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  if (const {
    'favorite',
    'share',
    'album',
    'who',
    'translate',
    'info',
    'tags',
  }.contains(r)) {
    final a = node.attachments.where((a) => a.id == id).firstOrNull;
    if (a == null) return;
    await switch (r) {
      'who' => markWhoFor(context, [(node, a)]),
      'translate' => translatePhoto(context, node, a),
      'info' => photoFacts(context, node, a),
      _ => attachmentAction(context, node, a, r),
    };
    onChanged();
    return;
  }
  if (r == 'caption' || r == 'pick') {
    final a = node.attachments.where((a) => a.id == id).firstOrNull;
    if (a == null) return;
    r == 'caption'
        ? await editCaption(context, a)
        : openGalleryScreen(context, node, pick: a);
    onChanged();
    return;
  }
  if (r == 'edit' || r == 'revert') {
    final a = node.attachments.where((a) => a.id == id).firstOrNull;
    if (a == null) return;
    r == 'edit'
        ? await editPhoto(context, node, a)
        : await revertPhoto(vault, a);
    onChanged();
    return;
  }
  if (r == 'download' || r == 'downloadAll') {
    final want = r == 'download' ? [id] : ids;
    await downloadAttachments(context, [
      for (final x in want)
        ?node.attachments.where((a) => a.id == x).firstOrNull,
    ]);
    return;
  }
  final i = ids.indexOf(id);
  switch (r) {
    case 'main':
      node.gallery = [id, ...ids.where((x) => x != id)];
    case 'left':
      ids
        ..removeAt(i)
        ..insert(i - 1, id);
      node.gallery = ids;
    case 'right':
      ids
        ..removeAt(i)
        ..insert(i + 1, id);
      node.gallery = ids;
    case 'delete':
      final a = node.attachments.where((a) => a.id == id).firstOrNull;
      if (a == null || !context.mounted) return;
      final out = await askDelete(context, [(node, a)]);
      if (out == null) return;
      await trashMedia(vault, out);
      onChanged();
      return;
  }
  await vault.save(node);
  onChanged();
}

/// The «Фото» tab of a character: the main photo big, the others in a
/// grid of squares. «Порядок» lets photos be dragged to another place; the
/// first one is the main photo and the note's icon.
class PhotoGrid extends StatefulWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const PhotoGrid({
    super.key,
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends State<PhotoGrid> {
  bool _order = false;

  Node get node => widget.node;

  void _changed() {
    if (mounted) setState(() {});
    widget.onChanged();
  }

  Future<void> _add() async {
    await addFromPhone(context, node, gallery: true);
    _changed();
  }

  Future<void> _move(List<String> ids, String id, int to) async {
    final from = ids.indexOf(id);
    if (from < 0 || from == to) return;
    final next = [...ids]..removeAt(from);
    next.insert(to.clamp(0, next.length), id);
    node.gallery = next;
    await context.vault.save(node);
    _changed();
  }

  Widget _picture(String id, {bool main = false}) => ClipRRect(
    borderRadius: BorderRadius.circular(main ? 10 : 6),
    child: Container(
      color: NColors.panel,
      child: EncryptedImage(
        attachmentId: id,
        // Faces are usually in the upper part.
        alignment: const Alignment(0, -0.5),
      ),
    ),
  );

  Widget _star(BuildContext context, {String? label}) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: label == null ? 3 : 8,
      vertical: 3,
    ),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star, size: 14, color: context.accent),
        if (label != null) ...[
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ],
    ),
  );

  Widget _tile(BuildContext context, List<String> ids, int i) {
    final id = ids[i];
    Widget pic = Stack(
      fit: StackFit.expand,
      children: [
        _picture(id),
        if (!_order)
          if (node.attachments.where((a) => a.id == id).firstOrNull
              case final a?)
            Positioned(right: 4, bottom: 4, child: AgeBadge(node, a)),
        if (i == 0) Positioned(left: 4, top: 4, child: _star(context)),
        if (_order)
          Positioned(
            right: 4,
            bottom: 4,
            child: CircleAvatar(
              radius: 11,
              backgroundColor: Colors.black54,
              child: Text(
                '${i + 1}',
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          ),
      ],
    );
    if (!_order) {
      return GestureDetector(
        key: Key('galleryThumb_$i'),
        onTap: () => openGallery(context, node, i, ids: ids),
        onLongPress: widget.readOnly
            ? null
            : () => photoMenu(context, node, id, ids, _changed),
        child: pic,
      );
    }
    return MoveTile<String>(
      item: id,
      delay: const Duration(milliseconds: 150),
      size: const Size(96, 96),
      face: pic,
      onDrop: (from, to) => unawaited(_move(ids, from, ids.indexOf(to))),
      child: KeyedSubtree(key: Key('galleryThumb_$i'), child: pic),
    );
  }

  @override
  Widget build(BuildContext context) {
    final every = allPhotoIds(node), off = context.vault.ages.files;
    final ids = [
      for (final id in every)
        if (!off.contains(id)) id,
    ];
    final by = {for (final a in node.attachments) a.id: a};
    final dim = TextStyle(color: NColors.textDim, fontSize: 13);
    if (ids.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: OutlinedButton.icon(
          key: const Key('galleryAdd'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            foregroundColor: NColors.textDim,
            side: BorderSide(color: NColors.panelLight),
          ),
          icon: const Icon(Icons.add_a_photo),
          label: const Text('Добавить фото и видео'),
          onPressed: _add,
        ),
      );
    }
    final rest = _order ? ids.length : ids.length - 1;
    final first = _order ? 0 : 1;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _order
                      ? 'Зажмите фото и перетащите на нужное место. '
                            'Первое — главное.'
                      : '${ids.length} фото',
                  style: dim,
                ),
              ),
              if (!_order && ids.length > 4)
                IconButton(
                  key: const Key('photoGallery'),
                  tooltip: 'Галерея',
                  icon: const Icon(Icons.grid_view),
                  onPressed: () => openGalleryScreen(context, node),
                ),
              if (!widget.readOnly &&
                  ids.length > 1 &&
                  ids.length == every.length)
                TextButton.icon(
                  key: const Key('photoOrder'),
                  icon: Icon(_order ? Icons.check : Icons.swap_horiz, size: 18),
                  label: Text(_order ? 'Готово' : 'Порядок'),
                  onPressed: () => setState(() => _order = !_order),
                ),
              if (!_order)
                IconButton(
                  key: const Key('galleryCamera'),
                  tooltip: 'Снять',
                  icon: const Icon(Icons.photo_camera_outlined),
                  onPressed: () async {
                    await addFromCamera(context, node, gallery: true);
                    _changed();
                  },
                ),
              if (!_order)
                IconButton(
                  key: const Key('galleryMore'),
                  tooltip: 'Добавить фото и видео',
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  onPressed: _add,
                ),
            ],
          ),
          PendingMedia(
            node: node,
            padding: const EdgeInsets.symmetric(vertical: 4),
          ),
          if (!_order) ...[
            const SizedBox(height: 4),
            AspectRatio(
              aspectRatio: 4 / 3,
              child: GestureDetector(
                key: const Key('galleryThumb_0'),
                onTap: () => openGallery(context, node, 0, ids: ids),
                onLongPress: widget.readOnly
                    ? null
                    : () => photoMenu(context, node, ids.first, ids, _changed),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _picture(ids.first, main: true),
                    if (by[ids.first] case final a?)
                      Positioned(right: 8, bottom: 8, child: AgeBadge(node, a)),
                    if (ids.length > 1)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: _star(context, label: 'Главное'),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (rest > 0) ...[
            const SizedBox(height: 6),
            GridView.count(
              padding: EdgeInsets.zero,
              key: const Key('photoGrid'),
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              children: [
                for (var i = first; i < ids.length; i++) _tile(context, ids, i),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
