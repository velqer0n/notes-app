import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A line in [ItemsOrderScreen].
class OrderItem {
  final String id;
  final IconData icon;
  final Color color;
  final String label;

  /// Always shown; its switch is disabled.
  final bool required;
  const OrderItem(
    this.id,
    this.icon,
    this.color,
    this.label, {
    this.required = false,
  });
}

/// The current state: every item in order, and which of them are shown.
typedef OrderState = ({List<OrderItem> items, Set<String> shown});

/// Pick which items are shown and in what order (side menu, "+" menu).
class ItemsOrderScreen extends StatefulWidget {
  final String title;
  final String hint;

  /// Prefix of the switches' keys ("drawerOn" → "drawerOn_settings").
  final String keyPrefix;
  final String requiredNote;
  final OrderState Function(BuildContext context) load;

  /// Called after every change with all ids in order and the shown ones.
  final Future<void> Function(
    BuildContext context,
    List<String> order,
    Set<String> shown,
  )
  save;
  final Future<void> Function(BuildContext context) reset;
  const ItemsOrderScreen({
    super.key,
    required this.title,
    required this.hint,
    required this.keyPrefix,
    required this.load,
    required this.save,
    required this.reset,
    this.requiredNote = 'Всегда показывается',
  });

  @override
  State<ItemsOrderScreen> createState() => _ItemsOrderScreenState();
}

class _ItemsOrderScreenState extends State<ItemsOrderScreen> {
  late List<OrderItem> _all;
  late Set<String> _on;
  bool _loaded = false;

  /// Where the switched-off items started when the screen opened.
  int _firstOff = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) _load();
  }

  void _load() {
    final s = widget.load(context);
    _all = List.of(s.items);
    _on = Set.of(s.shown);
    _firstOff = _all.indexWhere((i) => !_on.contains(i.id));
    _loaded = true;
  }

  Future<void> _save() =>
      widget.save(context, [for (final i in _all) i.id], Set.of(_on));

  Future<void> _reset() async {
    await widget.reset(context);
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            key: Key('${widget.keyPrefix}Reset'),
            onPressed: _reset,
            child: const Text('СБРОСИТЬ'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              widget.hint,
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: _all.length,
              onReorderItem: (a, b) {
                setState(() => _all.insert(b, _all.removeAt(a)));
                _save();
              },
              itemBuilder: (context, i) {
                final item = _all[i];
                final on = _on.contains(item.id);
                final tile = ListTile(
                  leading: Icon(
                    item.icon,
                    color: on ? item.color : NColors.textDim,
                  ),
                  title: Text(
                    item.label,
                    style: TextStyle(color: on ? null : NColors.textDim),
                  ),
                  subtitle: item.required ? Text(widget.requiredNote) : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        key: Key('${widget.keyPrefix}_${item.id}'),
                        value: on,
                        onChanged: item.required
                            ? null
                            : (v) {
                                setState(
                                  () => v
                                      ? _on.add(item.id)
                                      : _on.remove(item.id),
                                );
                                _save();
                              },
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle,
                            color: NColors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                return Column(
                  key: ValueKey(item.id),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (i == _firstOff)
                      Padding(
                        key: const Key('canAddHeader'),
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Text(
                          'МОЖНО ДОБАВИТЬ — включите переключателем',
                          style: TextStyle(
                            color: context.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    tile,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
