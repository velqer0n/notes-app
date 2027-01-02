/// Photos that lie in a note, picked by taps in the order they will stand.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../ages/age_gate.dart' show agesIn;
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;

/// Pictures of [n] that can be shown now.
List<Attachment> photosIn(BuildContext context, Node n) => [
  for (final a in agesIn(context.vault, n.attachments))
    if (a.kind == AttachmentKind.image && a.hasBlob) a,
];

/// Null or none = changed one's mind.
Future<List<Attachment>?> pickPhotosOf(BuildContext context, Node n) =>
    Navigator.push<List<Attachment>>(
      context,
      MaterialPageRoute(
        builder: (c) => PickPhotosScreen(
          title: n.displayTitle,
          photos: photosIn(context, n),
        ),
      ),
    );

class PickPhotosScreen extends StatefulWidget {
  final String title;
  final List<Attachment> photos;
  const PickPhotosScreen({
    super.key,
    required this.title,
    required this.photos,
  });

  @override
  State<PickPhotosScreen> createState() => _PickPhotosScreenState();
}

class _PickPhotosScreenState extends State<PickPhotosScreen> {
  final _picked = <Attachment>[];

  @override
  Widget build(BuildContext context) {
    final all = widget.photos;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _picked.isEmpty ? widget.title : 'Выбрано ${_picked.length}',
        ),
        actions: [
          IconButton(
            key: const Key('photosAll'),
            tooltip: 'Выбрать все',
            icon: const Icon(Icons.select_all),
            onPressed: () => setState(() {
              final full = _picked.length == all.length;
              _picked.clear();
              if (!full) _picked.addAll(all);
            }),
          ),
          TextButton(
            key: const Key('photosTake'),
            onPressed: _picked.isEmpty
                ? null
                : () => Navigator.pop(context, [..._picked]),
            child: const Text('ДОБАВИТЬ'),
          ),
        ],
      ),
      body: GridView.builder(
        padding: const EdgeInsets.all(4),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 130,
          childAspectRatio: 0.75,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
        ),
        itemCount: all.length,
        itemBuilder: (_, i) {
          final a = all[i], at = _picked.indexOf(a);
          return InkWell(
            key: Key('photoOf_$i'),
            onTap: () =>
                setState(() => at < 0 ? _picked.add(a) : _picked.removeAt(at)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                EncryptedImage(attachmentId: a.id, cacheWidth: 300),
                if (at >= 0)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.accent.withValues(alpha: 0.25),
                      border: Border.all(color: context.accent, width: 3),
                    ),
                    child: Center(
                      child: CircleAvatar(radius: 16, child: Text('${at + 1}')),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
