/// «Порядок глав»: chapters pulled to another place, one or several at once.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/gone_page.dart';
import '../widgets/move_grid.dart';
import '../widgets/toasts.dart';

class ChaptersOrderScreen extends StatefulWidget {
  final String nodeId;
  const ChaptersOrderScreen({super.key, required this.nodeId});

  @override
  State<ChaptersOrderScreen> createState() => _ChaptersOrderScreenState();
}

class _ChaptersOrderScreenState extends State<ChaptersOrderScreen> {
  final _picked = <String>{};

  Future<void> _put(List<String>? ids) async {
    final v = context.vault;
    final n = v.get(widget.nodeId);
    if (n == null) return;
    final was = hasOwnOrder(n) ? [for (final c in chaptersOf(n)) c.id] : null;
    orderChapters(n, ids);
    setState(() {});
    await v.save(n);
    Toasts.instance.show(
      ids == null ? 'Снова по номерам' : 'Порядок изменён',
      action: ToastAction('ОТМЕНИТЬ', () async {
        final now = v.isDisposed ? null : v.get(widget.nodeId);
        if (now == null) return;
        orderChapters(now, was);
        await v.save(now);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return ListenableBuilder(
      listenable: v,
      builder: (context, _) {
        final n = v.get(widget.nodeId);
        if (n == null) return const GonePage();
        final list = chaptersOf(n);
        final ids = [for (final c in list) c.id];
        _picked.retainAll(ids);
        return Scaffold(
          appBar: AppBar(
            title: Text(
              _picked.isEmpty ? 'Порядок глав' : 'Выбрано ${_picked.length}',
            ),
            leading: _picked.isEmpty
                ? null
                : IconButton(
                    key: const Key('orderNone'),
                    tooltip: 'Отменить выбор',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_picked.clear),
                  ),
            actions: [
              if (_picked.isNotEmpty)
                TextButton.icon(
                  key: const Key('orderPlace'),
                  icon: const Icon(Icons.low_priority, size: 18),
                  label: const Text('Куда…'),
                  onPressed: () async {
                    final to = await askPlace(context, ids.length);
                    if (to == null || !mounted) return;
                    final next = movedToPlace(ids, {..._picked}, to);
                    _picked.clear();
                    await _put(next);
                  },
                )
              else if (hasOwnOrder(n))
                TextButton(
                  key: const Key('orderByNumbers'),
                  onPressed: () => unawaited(_put(null)),
                  child: const Text('ПО НОМЕРАМ'),
                ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'Тяните за полоски справа. Касание — выбрать несколько, '
                  'они переедут вместе. Читаться главы будут в этом порядке.',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  key: const Key('chaptersOrderList'),
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: list.length,
                  onReorderItem: (from, to) {
                    final id = ids[from], onto = ids[to];
                    final next = _picked.contains(id)
                        ? movedOnto(ids, {..._picked}, onto)
                        : movedOnto(ids, {id}, onto);
                    unawaited(_put(next));
                  },
                  itemBuilder: (context, i) {
                    final c = list[i];
                    final on = _picked.contains(c.id);
                    return ListTile(
                      key: ValueKey(c.id),
                      selected: on,
                      leading: on
                          ? Icon(Icons.check_circle, color: context.accent)
                          : SizedBox(
                              width: 24,
                              child: Text(
                                '${i + 1}',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: NColors.textDim),
                              ),
                            ),
                      title: Text(
                        c.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: c.pages > 0 ? Text('${c.pages} стр.') : null,
                      trailing: ReorderableDragStartListener(
                        key: Key('chapterDrag_$i'),
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                      onTap: () => setState(
                        () => on ? _picked.remove(c.id) : _picked.add(c.id),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
