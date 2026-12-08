import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'attachments_view.dart';

/// Templates whose notes get a photo gallery at the top.
const galleryTemplates = {
  'character',
  'group',
  'title',
  'technique',
  'location',
  'place',
  'car',
};

bool hasGallery(Node n) =>
    n.type == NodeType.person ||
    (n.type == NodeType.note && galleryTemplates.contains(n.template?.id));

/// Opens the photos of [node]'s gallery, starting at [index].
void openGallery(BuildContext context, Node node, int index) {
  final byId = {for (final a in node.attachments) a.id: a};
  final images = [for (final id in node.gallery) ?byId[id]];
  if (images.isEmpty) return;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ImageViewer(node: node, images: images, initial: index),
    ),
  );
}

/// Adds photos (one from the camera, or several from the gallery) to the
/// end of [node]'s gallery.
Future<bool> addGalleryPhoto(BuildContext context, Node node) async {
  final vault = context.vault;
  final services = context.services;
  final camera = await chooseImageSource(context);
  if (camera == null) return false;
  final compress = vault.settings.compressImages;
  final files = camera
      ? [?await services.pickImage(camera: true, compress: compress)]
      : await services.pickImages(compress: compress);
  if (files.isEmpty) return false;
  final ids = node.gallery;
  for (final f in files) {
    final a = await vault.addFileAttachment(
      node,
      f,
      kind: AttachmentKind.image,
      name: 'Фото ${ids.length + 1}',
    );
    await services.discardPicked(f);
    ids.add(a.id);
  }
  node.gallery = ids;
  await vault.save(node);
  return true;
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
    if (await addGalleryPhoto(context, node)) onChanged();
  }

  Future<void> _menu(BuildContext context, String id) async {
    final vault = context.vault;
    final ids = node.gallery;
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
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
    );
    if (r == null || !context.mounted) return;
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
        if (!await confirm(context, 'Удалить фото?', ok: 'УДАЛИТЬ')) return;
        await vault.removeAttachment(node, id);
        onChanged();
        return;
    }
    await vault.save(node);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final ids = node.gallery;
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
          label: const Text('Добавить фото'),
          onPressed: () => _add(context),
        ),
      );
    }
    // People show the main photo as their avatar: smaller strip there.
    final h = compact ? 96.0 : 200.0;
    if (compact && readOnly && ids.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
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
                  onTap: () => openGallery(context, node, i),
                  onLongPress: readOnly ? null : () => _menu(context, id),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      children: [
                        Container(
                          color: NColors.panel,
                          child: EncryptedImage(attachmentId: id, height: h),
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
    );
  }
}
