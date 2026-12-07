import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../theme.dart';
import 'item_icon.dart';

/// Picks a picture and colour for a note's icon. Returns false when the
/// dialog was dismissed, true after a change was applied to [node].
Future<bool> pickNoteIcon(BuildContext context, Node node) async {
  String? emblem = node.emblem;
  int? color = node.color;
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
        return AlertDialog(
          title: Row(
            children: [
              SizedBox(width: 48, child: ItemIcon(node: preview, size: 44)),
              const SizedBox(width: 12),
              const Expanded(child: Text('Значок и цвет')),
            ],
          ),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _choice(
                        selected: emblem == null,
                        onTap: () => set(() => emblem = null),
                        child: const Icon(Icons.block, color: NColors.textDim),
                      ),
                      for (final e in emblems)
                        _choice(
                          key: Key('icon_${e.id}'),
                          selected: emblem == e.id,
                          onTap: () => set(() => emblem = e.id),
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
