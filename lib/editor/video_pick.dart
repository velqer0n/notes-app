import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../ui/app_scope.dart';
import '../ui/theme.dart';
import '../ui/widgets/attachments_view.dart' show EncryptedImage;
import '../ui/widgets/gallery_home.dart' show allMedia;
import '../ui/widgets/media_grid.dart' show MediaItem;
import '../ui/widgets/video_view.dart' show VideoStill;

/// Videos and photos chosen for an edit: files from the phone, or ones of
/// the notes, those of [node] first.
typedef PickedMedia = ({List<File> files, List<Attachment> own});

Future<PickedMedia?> pickMedia(
  BuildContext context,
  Node node, {
  bool videos = true,
  bool many = true,
}) async {
  final vault = context.vault, services = context.services;
  final seen = <String>{};
  final all =
      <MediaItem>[
        for (final a in node.attachments) (node, a),
        ...allMedia(vault),
      ].where((it) {
        final k = it.$2.kind;
        return (k == AttachmentKind.image ||
                (videos && k == AttachmentKind.video)) &&
            seen.add(it.$2.id);
      }).toList();
  final got = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _MediaSheet(all, many),
  );
  if (got is List<Attachment>) return (files: <File>[], own: got);
  if (got != true) return null;
  if (!videos) {
    final f = await services.pickImage(camera: false, compress: true);
    return f == null ? null : (files: [f], own: <Attachment>[]);
  }
  final files = await services.pickFiles();
  return files.isEmpty ? null : (files: files, own: <Attachment>[]);
}

class _MediaSheet extends StatefulWidget {
  final List<MediaItem> all;
  final bool many;
  const _MediaSheet(this.all, this.many);
  @override
  State<_MediaSheet> createState() => _MediaSheetState();
}

class _MediaSheetState extends State<_MediaSheet> {
  /// In the order they were tapped: so they go into the video.
  final _picked = <Attachment>[];

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        children: [
          ListTile(
            key: const Key('mediaFromPhone'),
            leading: Icon(Icons.folder_open, color: context.accent),
            title: const Text('С телефона'),
            onTap: () => Navigator.pop(context, true),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(6),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              itemCount: widget.all.length,
              itemBuilder: (c, i) {
                final a = widget.all[i].$2;
                final n = _picked.indexOf(a) + 1;
                return GestureDetector(
                  key: Key('pickMedia_${a.id}'),
                  onTap: () {
                    if (!widget.many) return Navigator.pop(context, [a]);
                    setState(() => n > 0 ? _picked.remove(a) : _picked.add(a));
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      a.kind == AttachmentKind.video
                          ? VideoStill(attachment: a)
                          : EncryptedImage(attachmentId: a.id, cacheWidth: 220),
                      if (a.kind == AttachmentKind.video)
                        const Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(
                              Icons.play_circle,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      if (n > 0)
                        ColoredBox(
                          color: Colors.black45,
                          child: Center(
                            child: CircleAvatar(
                              radius: 15,
                              backgroundColor: context.accent,
                              child: Text(
                                '$n',
                                style: const TextStyle(color: Colors.black),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (widget.many)
            Padding(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('mediaPicked'),
                  onPressed: _picked.isEmpty
                      ? null
                      : () => Navigator.pop(context, _picked),
                  child: Text(
                    _picked.isEmpty
                        ? 'Выберите по порядку'
                        : 'Добавить: ${_picked.length}',
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
