import 'package:material_ui/material_ui.dart';

import '../../data/covers.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'item_tile.dart' show CoverIcon;
import 'photo_gallery.dart' show hasGallery;
import '../theme.dart';
import 'item_icon.dart';

/// Picks a picture and colour for a note's icon. Returns false when the
/// dialog was dismissed, true after a change was applied to [node].
Future<bool> pickNoteIcon(BuildContext context, Node node) async {
  String? emblem = node.emblem;
  int? color = node.color;
  final vault = context.vault;
  // Those with a gallery of their own choose the main photo there.
  final (images, films) = node.isFolder || hasGallery(node)
      ? (const <Attachment>[], const <Attachment>[])
      : picturesOf(vault, node);
  final hasCover = images.isNotEmpty || films.isNotEmpty;
  String? cover = node.data[coverKey] as String?;
  String? photo = cover == null ? node.data['photoId'] as String? : null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final preview = node.clone();
        if (emblem == null) {
          preview.data.remove('emblem');
        } else {
          preview.data['emblem'] = emblem;
        }
        if (color == null) {
          preview.data.remove('color');
        } else {
          preview.data['color'] = color;
        }
        cover == null
            ? preview.data.remove(coverKey)
            : preview.data[coverKey] = cover;
        if (hasCover) {
          photo == null
              ? preview.data.remove('photoId')
              : preview.data['photoId'] = photo;
        }
        Widget kind(String? to, String label) => ChoiceChip(
          key: Key('cover_${to ?? 'auto'}'),
          label: Text(label),
          selected: photo == null && cover == to,
          onSelected: (_) => set(() {
            cover = to;
            photo = null;
          }),
        );
        return AlertDialog(
          title: Row(
            children: [
              SizedBox(
                width: 52,
                child: CoverIcon(node: preview, vault: vault, size: 44),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Text('Значок и цвет')),
            ],
          ),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasCover) ...[
                    const Text('Обложка'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        kind(null, 'Как у всех'),
                        kind('first', 'Первое'),
                        kind('last', 'Последнее'),
                        kind('none', 'Без фото'),
                      ],
                    ),
                    if (images.length > 1)
                      SizedBox(
                        height: 72,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount: images.length,
                          itemBuilder: (_, i) {
                            final a = images[i];
                            return GestureDetector(
                              key: Key('coverPhoto_$i'),
                              onTap: () => set(() {
                                photo = a.id;
                                cover = null;
                              }),
                              child: Container(
                                width: 54,
                                margin: const EdgeInsets.only(right: 6, top: 6),
                                foregroundDecoration: BoxDecoration(
                                  border: Border.all(
                                    color: photo == a.id
                                        ? context.accent
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                ),
                                child: EncryptedImage(
                                  attachmentId: a.id,
                                  cacheWidth: 160,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    const Divider(),
                    const Text('Или значок'),
                    const SizedBox(height: 6),
                  ],
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _choice(
                        selected: emblem == null,
                        onTap: () => set(() => emblem = null),
                        child: Icon(Icons.block, color: NColors.textDim),
                      ),
                      for (final e in emblems)
                        _choice(
                          key: Key('icon_${e.id}'),
                          selected: emblem == e.id,
                          onTap: () => set(() {
                            emblem = e.id;
                            // Chosen to be seen: no photo over it.
                            if (hasCover) {
                              cover = 'none';
                              photo = null;
                            }
                          }),
                          child: Icon(e.icon, color: e.color),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _choice(
                        selected: color == null,
                        onTap: () => set(() => color = null),
                        child: const Text(
                          'авто',
                          style: TextStyle(fontSize: 10),
                        ),
                      ),
                      for (final (i, col) in NColors.folderColors.indexed)
                        _choice(
                          key: Key('color_$i'),
                          selected: color == col.toARGB32(),
                          onTap: () => set(() => color = col.toARGB32()),
                          child: CircleAvatar(radius: 12, backgroundColor: col),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              key: const Key('iconOk'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ГОТОВО'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return false;
  if (hasCover) {
    cover == null ? node.data.remove(coverKey) : node.data[coverKey] = cover;
    photo == null ? node.data.remove('photoId') : node.data['photoId'] = photo;
  }
  if (emblem == null) {
    node.data.remove('emblem');
  } else {
    node.data['emblem'] = emblem;
  }
  if (color == null) {
    node.data.remove('color');
  } else {
    node.data['color'] = color;
  }
  return true;
}

Widget _choice({
  Key? key,
  required bool selected,
  required VoidCallback onTap,
  required Widget child,
}) => InkWell(
  key: key,
  onTap: onTap,
  borderRadius: BorderRadius.circular(6),
  child: Container(
    width: 40,
    height: 40,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: selected ? NColors.panelLight : null,
      border: Border.all(color: selected ? NColors.yellow : Colors.transparent),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  ),
);
