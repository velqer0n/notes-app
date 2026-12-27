import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';

/// What was typed in a window the locking closed: nothing of it is lost.
Future<void> showUnsaved(BuildContext context, String text) async {
  final vault = context.vault;
  final what = await showDialog<String>(
    context: context,
    // Not to be lost to a tap beside it.
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      key: const Key('unsaved'),
      title: const Text('Не успело сохраниться'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Блокировка закрыла окно, где вы это набирали:'),
            const SizedBox(height: 12),
            SelectableText(text),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('НЕ НУЖНО'),
        ),
        TextButton(
          key: const Key('unsavedNote'),
          onPressed: () => Navigator.pop(c, 'note'),
          child: const Text('В НОВУЮ ЗАМЕТКУ'),
        ),
        TextButton(
          key: const Key('unsavedCopy'),
          onPressed: () => Navigator.pop(c, 'copy'),
          child: const Text('СКОПИРОВАТЬ'),
        ),
      ],
    ),
  );
  if (what == 'copy') await Clipboard.setData(ClipboardData(text: text));
  if (what != 'note') return;
  final n = await vault.createNode(NodeType.note, null, title: '');
  n.text = text;
  await vault.save(n);
  if (context.mounted) await openNode(context, n);
}
