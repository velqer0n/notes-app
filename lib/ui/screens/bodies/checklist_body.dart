import 'package:material_ui/material_ui.dart';

import '../../../data/models.dart';
import '../../theme.dart';

class ChecklistBody extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const ChecklistBody({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<ChecklistBody> createState() => _ChecklistBodyState();
}

class _ChecklistBodyState extends State<ChecklistBody> {
  late final List<ChecklistItem> _items = widget.node.items;
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, FocusNode> _focus = {};
  bool _hideDone = false;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  // Lines of a photo or a voice came in from outside.
  @override
  void didUpdateWidget(ChecklistBody old) {
    super.didUpdateWidget(old);
    final had = {for (final i in _items) i.id};
    _items.addAll(widget.node.items.where((i) => !had.contains(i.id)));
  }

  void _commit() {
    widget.node.items = _items;
    widget.onChanged();
  }

  void _add({int? after}) {
    final item = ChecklistItem();
    setState(() {
      if (after == null) {
        _items.add(item);
      } else {
        _items.insert(after + 1, item);
      }
    });
    _commit();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _focus[item.id]?.requestFocus(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final done = _items.where((i) => i.done).length;
    final visible = _hideDone ? _items.where((i) => !i.done).toList() : _items;
    return Container(
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_items.isNotEmpty)
            Row(
              children: [
                const SizedBox(width: 12),
                Text(
                  'Готово $done из ${_items.length}',
                  style: TextStyle(color: NColors.textDim),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => _hideDone = !_hideDone),
                  child: Text(
                    _hideDone ? 'Показать выполненные' : 'Скрыть выполненные',
                  ),
                ),
              ],
            ),
          ReorderableListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: !widget.viewMode && !_hideDone,
            onReorderItem: (a, b) {
              setState(() {
                _items.insert(b, _items.removeAt(a));
              });
              _commit();
            },
            children: [for (final item in visible) _row(item)],
          ),
          if (!widget.viewMode)
            TextButton.icon(
              key: const Key('addItem'),
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Пункт'),
            ),
        ],
      ),
    );
  }

  Widget _row(ChecklistItem item) {
    final c = _controllers.putIfAbsent(
      item.id,
      () => TextEditingController(text: item.text),
    );
    final f = _focus.putIfAbsent(item.id, FocusNode.new);
    return Row(
      key: ValueKey(item.id),
      children: [
        Checkbox(
          value: item.done,
          onChanged: (v) {
            setState(() => item.done = v ?? false);
            _commit();
          },
        ),
        Expanded(
          child: TextField(
            controller: c,
            focusNode: f,
            readOnly: widget.viewMode,
            maxLines: null,
            textInputAction: TextInputAction.next,
            style: TextStyle(
              decoration: item.done ? TextDecoration.lineThrough : null,
              color: item.done ? NColors.textDim : NColors.text,
            ),
            decoration: const InputDecoration(
              hintText: 'Пункт списка',
              isDense: true,
              fillColor: Colors.transparent,
            ),
            onChanged: (v) {
              item.text = v;
              _commit();
            },
            onSubmitted: (_) => _add(after: _items.indexOf(item)),
          ),
        ),
        if (!widget.viewMode)
          IconButton(
            icon: Icon(Icons.close, size: 18, color: NColors.textDim),
            onPressed: () {
              setState(() => _items.remove(item));
              _commit();
            },
          ),
        if (!widget.viewMode && !_hideDone) const SizedBox(width: 24),
      ],
    );
  }
}
