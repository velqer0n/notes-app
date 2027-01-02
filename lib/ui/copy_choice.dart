import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/copy_parts.dart';
import 'app_scope.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;

/// What goes into a copy, with how much each part takes. Gives what is to be
/// left out; null: changed one's mind.
Future<Set<CopyPart>?> chooseCopyParts(
  BuildContext context, {
  required Set<CopyPart> skip,
  required String title,
  required String ok,
}) async {
  final v = context.vault;
  final sum = <CopyPart, int>{};
  final count = <CopyPart, int>{};
  final out = {...skip};
  // The window comes at once, how much it takes a little later: a touch
  // that nothing answers is made again.
  int? notes;
  final counted = ValueNotifier(false);
  Future<void> measure() async {
    final sizes = await v.store.fileSizes();
    final own = await v.store.backupSize(without: sizes.keys.toSet());
    final parts = copyPartsOf(v.all, v.media.toJson());
    for (final MapEntry(key: id, value: p) in parts.entries) {
      final s = sizes[id];
      if (s == null) continue;
      sum[p] = (sum[p] ?? 0) + s;
      count[p] = (count[p] ?? 0) + 1;
    }
    notes = own;
    counted.value = true;
  }

  unawaited(measure().catchError((_) {}));
  return showModalBottomSheet<Set<CopyPart>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ValueListenableBuilder(
      valueListenable: counted,
      builder: (_, ready, _) => StatefulBuilder(
        builder: (c, set) {
          final total = [
            for (final p in CopyPart.values)
              if (!out.contains(p)) sum[p] ?? 0,
          ].fold(notes ?? 0, (a, b) => a + b);
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(title: Text(title)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          key: const Key('copyAll'),
                          label: const Text('Всё'),
                          selected: out.isEmpty,
                          onSelected: (_) => set(out.clear),
                        ),
                        ChoiceChip(
                          key: const Key('copyNotes'),
                          label: const Text('Только записи'),
                          selected: out.length == CopyPart.values.length,
                          onSelected: (_) =>
                              set(() => out.addAll(CopyPart.values)),
                        ),
                      ],
                    ),
                  ),
                  CheckboxListTile(
                    value: true,
                    onChanged: null,
                    title: const Text('Записи'),
                    subtitle: Text(
                      'Все данные и тексты, рассказы тоже: есть в каждой копии '
                      '· ${ready ? formatSize(notes!) : 'считаю…'}',
                    ),
                  ),
                  for (final p in CopyPart.values)
                    CheckboxListTile(
                      key: Key('copyPart_${p.name}'),
                      value: !out.contains(p),
                      onChanged: (on) =>
                          set(() => on! ? out.remove(p) : out.add(p)),
                      title: Text(p.label),
                      subtitle: Text(
                        !ready
                            ? 'Считаю…'
                            : count[p] == null
                            ? 'Пока нет'
                            : '${count[p]} шт. · ${formatSize(sum[p]!)}',
                      ),
                    ),
                  if (out.any((p) => count[p] != null))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Text(
                        'Без галочки — останется только на этом телефоне. '
                        'Если он потеряется, из копии это не вернуть.',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                      key: const Key('copyPartsOk'),
                      onPressed: () => Navigator.pop(c, out),
                      child: Text(ready ? '$ok · ${formatSize(total)}' : ok),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
