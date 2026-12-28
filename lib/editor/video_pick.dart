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
    useSafeArea: true,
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

/// Photos and videos of other notes to put into [node] too.
/// [one]: a single photo.
Future<List<Attachment>?> pickOwnMedia(
  BuildContext context,
  Node node, {
  bool one = false,
}) async {
  final have = {for (final a in node.attachments) a.id};
  final seen = <String>{};
  final all = [
    for (final it in allMedia(context.vault))
      if (!have.contains(it.$2.id) &&
          (!one || it.$2.kind == AttachmentKind.image) &&
          seen.add(it.$2.id))
        it,
  ]..sort((a, b) => b.$2.createdAt.compareTo(a.$2.createdAt));
  final got = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MediaSheet(all, !one, phone: false),
  );
  return got is List<Attachment> ? got : null;
}

class _MediaSheet extends StatefulWidget {
  final List<MediaItem> all;
  final bool many;

  /// Files of the phone can be taken too; without it there is a search.
  final bool phone;
  const _MediaSheet(this.all, this.many, {this.phone = true});
  @override
  State<_MediaSheet> createState() => _MediaSheetState();
}

class _MediaSheetState extends State<_MediaSheet> {
  /// In the order they were tapped: so they go into the video.
  final _picked = <Attachment>[];
  String _q = '';

  List<MediaItem> get _shown {
    final words = _q.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    if (words.isEmpty) return widget.all;
    return [
      for (final it in widget.all)
        if (words.every(
          '${it.$1.displayTitle} ${it.$2.name} ${it.$2.caption}'
              .toLowerCase()
              .contains,
        ))
          it,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            if (!widget.phone)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: TextField(
                  key: const Key('ownMediaSearch'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Заметка, имя файла или подпись',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              )
            else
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
                itemCount: shown.length,
                itemBuilder: (c, i) {
                  final a = shown[i].$2;
                  final n = _picked.indexOf(a) + 1;
                  return GestureDetector(
                    key: Key('pickMedia_${a.id}'),
                    onTap: () {
                      if (!widget.many) return Navigator.pop(context, [a]);
                      setState(
                        () => n > 0 ? _picked.remove(a) : _picked.add(a),
                      );
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        a.kind == AttachmentKind.video
                            ? VideoStill(attachment: a)
                            : EncryptedImage(
                                attachmentId: a.id,
                                cacheWidth: 220,
                              ),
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
}
