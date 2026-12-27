/// Help on the way through a story: what was before, who it is, all its
/// pictures. Nothing of what is not read yet is given away.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/spoilers.dart';
import '../../data/story.dart';
import '../../data/story_names.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/item_tile.dart' show CoverIcon;

/// The last paragraphs before the place read.
List<StoryItem> before(List<Section> parts, int part, int index) {
  final out = <StoryItem>[];
  var size = 0;
  for (var p = part; p >= 0 && size < 1600; p--) {
    for (final i in storyItems(parts[p], p).reversed) {
      if (p == part && i.index >= index) continue;
      if (i.kind != ItemKind.text) continue;
      out.insert(0, i);
      size += i.size;
      if (size >= 1600) break;
    }
  }
  return out;
}

Widget _sheet(BuildContext c, String title, List<Widget> children) => SafeArea(
  child: ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  ),
);

Future<void> showBefore(
  BuildContext context,
  List<Section> parts,
  int part,
  int index,
) {
  final list = before(parts, part, index);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => _sheet(c, 'Что было перед этим', [
      if (list.isEmpty)
        Text('Вы в самом начале', style: TextStyle(color: NColors.textDim)),
      for (final (k, i) in list.indexed) ...[
        if (k == 0 || list[k - 1].part != i.part)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Text(
              partName(i.part, parts[i.part]),
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(i.text, style: const TextStyle(height: 1.45)),
        ),
      ],
    ]),
  );
}

/// «Кто это»: the notes about [name] and where it was met. The place chosen.
Future<Place?> showName(
  BuildContext context,
  Node story,
  List<Section> parts,
  String name, {
  required int part,
  required int index,
}) {
  final v = context.vault;
  final notes = notesOfName(v, story, name);
  final met = mentionsOf(parts, name, part: part, index: index);
  Widget row(BuildContext c, String label, Mention m) => ListTile(
    key: Key('met_${m.part}_${m.item.index}'),
    contentPadding: EdgeInsets.zero,
    title: Text(m.item.text, maxLines: 3, overflow: TextOverflow.ellipsis),
    subtitle: Text('$label · ${partName(m.part, parts[m.part])}'),
    onTap: () => Navigator.pop(c, Place.at(parts[m.part].id, m.item)),
  );
  return showModalBottomSheet<Place>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => _sheet(c, name, [
      for (final n in notes)
        if (spoilerEpisode(v, n) != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.visibility_off_outlined),
            title: const Text('Карточка скрыта'),
            subtitle: const Text('Там то, до чего вы ещё не дошли'),
            onTap: () => openNode(c, n),
          )
        else
          ListTile(
            key: Key('nameNote_${n.id}'),
            contentPadding: EdgeInsets.zero,
            leading: CoverIcon(node: n, vault: v, size: 48),
            title: Text(n.displayTitle),
            subtitle: Text(
              n.str('role').isEmpty ? 'Открыть карточку' : n.str('role'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openNode(c, n),
          ),
      if (met.isEmpty)
        Text(
          'До этого места не встречалось',
          style: TextStyle(color: NColors.textDim),
        )
      else ...[
        Text(
          'До этого места: ${met.length} '
          '${manyWord(met.length, 'абзац', 'абзаца', 'абзацев')}',
          style: TextStyle(color: NColors.textDim, fontSize: 13),
        ),
        row(c, 'Впервые', met.first),
        for (final m in met.skip(1).toList().reversed.take(6))
          row(c, 'Раньше', m),
      ],
    ]),
  );
}

/// All pictures of a story; those further on stay covered until asked for.
class StoryPicturesScreen extends StatefulWidget {
  final Node node;
  final List<Section> parts;
  final int part, index;
  const StoryPicturesScreen({
    super.key,
    required this.node,
    required this.parts,
    required this.part,
    required this.index,
  });

  @override
  State<StoryPicturesScreen> createState() => _StoryPicturesScreenState();
}

class _StoryPicturesScreenState extends State<StoryPicturesScreen> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final read = readParts(widget.node);
    final list = [
      for (final (p, s) in widget.parts.indexed)
        for (final i in storyItems(s, p))
          if (i.kind == ItemKind.image) i,
    ];
    bool open(StoryItem i) =>
        _all ||
        i.part < widget.part ||
        i.part == widget.part && i.index <= widget.index ||
        read.contains(widget.parts[i.part].id);
    final shown = list.where(open).toList();
    final more = list.length - shown.length;
    return Scaffold(
      appBar: AppBar(title: Text('Картинки · ${list.length}')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(8),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200,
                childAspectRatio: 0.68,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: shown.length,
              itemBuilder: (context, k) {
                final i = shown[k];
                return InkWell(
                  key: Key('storyPic_$k'),
                  onTap: () => Navigator.pop(
                    context,
                    Place(widget.parts[i.part].id, i.index),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: EncryptedImage(
                            attachmentId: i.image!.ref,
                            cacheWidth: 480,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          partName(i.part, widget.parts[i.part]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: NColors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (more > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                child: OutlinedButton.icon(
                  key: const Key('storyPicsAll'),
                  icon: const Icon(Icons.visibility_off_outlined),
                  label: Text('Дальше по тексту ещё $more. Показать'),
                  onPressed: () => setState(() => _all = true),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
