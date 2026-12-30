import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/vault.dart' show jsonClone;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import 'note_multi_picker.dart';
import 'item_tile.dart' show CoverIcon;

/// Tier list: rows S/A/B/C/D with items; drag an item onto a row to move it.
class TierListView extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;

  /// Static picture for sharing: no buttons, no drag.
  final bool forImage;
  const TierListView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    this.forImage = false,
  });

  @override
  State<TierListView> createState() => _TierListViewState();
}

/// Where an item currently is: a row id, or null for "не распределены".
typedef _Drag = ({String itemId, String? fromRow});

class _TierListViewState extends State<TierListView> {
  late List<TierRow> _rows = tierRows(widget.node);
  late List<RankEntry> _pool = tierPool(widget.node);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(TierListView old) {
    super.didUpdateWidget(old);
    _rows = tierRows(widget.node);
    _pool = tierPool(widget.node);
    _sync();
  }

  /// Automatic part: new notes with the mark, placement by score.
  void _sync({bool relayout = false}) {
    if (widget.forImage) return;
    if (!syncTier(widget.node, context.vault, relayout: relayout)) return;
    _rows = tierRows(widget.node);
    _pool = tierPool(widget.node);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged();
    });
  }

  bool get _hasAuto =>
      tierGathers(widget.node) || _rows.any((r) => r.min != null);

  bool get _hasItems =>
      _pool.isNotEmpty || _rows.any((r) => r.items.isNotEmpty);

  /// «Сбросить» / «Очистить», with a way back.
  void _wipe({required bool clear}) {
    final n = widget.node;
    final before = {
      for (final k in const ['tiers', 'tierPool', 'tierOut'])
        if (n.data.containsKey(k)) k: jsonClone(n.data[k]),
    };
    final changed = widget.onChanged;
    clear ? clearTier(n, context.vault) : resetTier(n);
    _rows = tierRows(n);
    _pool = tierPool(n);
    widget.onChanged();
    setState(() {});
    Toasts.instance.show(
      clear ? 'Список очищен' : 'Все снова не распределены',
      action: ToastAction('ОТМЕНИТЬ', () {
        for (final k in const ['tiers', 'tierPool', 'tierOut']) {
          n.data.remove(k);
        }
        n.data.addAll(before);
        // Saved also when the note has been left by now.
        changed();
        if (!mounted) return;
        _rows = tierRows(n);
        _pool = tierPool(n);
        setState(() {});
      }),
    );
  }

  Widget _wipeBar() => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton.icon(
          key: const Key('tierReset'),
          icon: const Icon(Icons.restart_alt, size: 18),
          label: const Text('Сбросить'),
          onPressed: () => _wipe(clear: false),
        ),
        TextButton.icon(
          key: const Key('tierClear'),
          icon: const Icon(Icons.clear_all, size: 18),
          label: const Text('Очистить'),
          style: TextButton.styleFrom(foregroundColor: NColors.danger),
          onPressed: () => _wipe(clear: true),
        ),
      ],
    ),
  );

  void _commit() {
    setTiers(widget.node, _rows, _pool);
    widget.onChanged();
    setState(() {});
  }

  List<RankEntry> _list(String? rowId) =>
      rowId == null ? _pool : _rows.firstWhere((r) => r.id == rowId).items;

  void _move(_Drag d, String? toRow, {int? index}) {
    final from = _list(d.fromRow);
    final i = from.indexWhere((e) => e.id == d.itemId);
    if (i < 0) return;
    final e = from.removeAt(i);
    if (d.fromRow != toRow) e.pinned = true;
    final to = _list(toRow);
    to.insert((index ?? to.length).clamp(0, to.length), e);
    _commit();
  }

  /// Puts the dragged item right before [beforeId] (also within one row).
  void _moveBefore(_Drag d, String? toRow, String beforeId) {
    if (d.itemId == beforeId) return;
    final from = _list(d.fromRow);
    final i = from.indexWhere((e) => e.id == d.itemId);
    if (i < 0) return;
    final e = from.removeAt(i);
    if (d.fromRow != toRow) e.pinned = true;
    final to = _list(toRow);
    final at = to.indexWhere((x) => x.id == beforeId);
    to.insert(at < 0 ? to.length : at, e);
    _commit();
  }

  /// Moves an item one place left (-1) or right (1) in its row.
  void _shift(RankEntry e, String? rowId, int by) {
    final l = _list(rowId);
    final i = l.indexWhere((x) => x.id == e.id);
    final j = i + by;
    if (i < 0 || j < 0 || j >= l.length) return;
    l.insert(j, l.removeAt(i));
    _commit();
  }

  Future<void> _add(String? rowId) async {
    final vault = context.vault;
    final how = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('tierAddNote'),
                leading: const Icon(Icons.link),
                title: const Text('Из заметок (персонаж, тайтл…)'),
                onTap: () => Navigator.pop(c, 'note'),
              ),
              ListTile(
                key: const Key('tierAddText'),
                leading: const Icon(Icons.text_fields),
                title: const Text('Просто текстом'),
                onTap: () => Navigator.pop(c, 'text'),
              ),
            ],
          ),
        ),
      ),
    );
    if (how == null || !mounted) return;
    RankEntry? e;
    if (how == 'note') {
      final already = {
        for (final x in [..._pool, for (final r in _rows) ...r.items])
          ?x.targetId,
      };
      final picked = await pickNotes(
        context,
        vault,
        exclude: widget.node.id,
        already: already,
        kind: pickKindFor(widget.node.str('category')),
        category: widget.node.str('category'),
      );
      if (picked == null || picked.isEmpty) return;
      _list(rowId).addAll([
        for (final n in picked) RankEntry(text: n.displayTitle, targetId: n.id),
      ]);
      _commit();
      return;
    } else {
      final t = await promptText(context, 'Название');
      if (t != null && t.trim().isNotEmpty) e = RankEntry(text: t.trim());
    }
    if (e == null) return;
    _list(rowId).add(e);
    _commit();
  }

  Future<void> _itemMenu(RankEntry e, String? rowId) async {
    final vault = context.vault;
    final target = vault.get(e.targetId);
    final linked = target != null && !vault.isHidden(target);
    final inRow = _list(rowId);
    final pos = inRow.indexWhere((x) => x.id == e.id);
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(linked ? vault.nameOf(target.id) : e.text),
                subtitle: e.comment.isEmpty ? null : Text(e.comment),
              ),
              if (linked)
                ListTile(
                  leading: const Icon(Icons.open_in_new),
                  title: const Text('Открыть'),
                  onTap: () => Navigator.pop(c, 'open'),
                ),
              if (!widget.viewMode) ...[
                const Divider(height: 1),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Переместить в',
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final row in _rows)
                        if (row.id != rowId)
                          ActionChip(
                            key: Key('moveTo_${row.name}'),
                            backgroundColor: Color(row.color),
                            label: Text(
                              row.name,
                              style: const TextStyle(color: Colors.black),
                            ),
                            onPressed: () => Navigator.pop(c, 'to:${row.id}'),
                          ),
                      if (rowId != null)
                        ActionChip(
                          label: const Text('Не распределены'),
                          onPressed: () => Navigator.pop(c, 'to:'),
                        ),
                    ],
                  ),
                ),
                if (inRow.length > 1)
                  Row(
                    children: [
                      Expanded(
                        child: ListTile(
                          key: const Key('tierLeft'),
                          enabled: pos > 0,
                          leading: const Icon(Icons.arrow_back),
                          title: const Text('Левее'),
                          onTap: () => Navigator.pop(c, 'left'),
                        ),
                      ),
                      Expanded(
                        child: ListTile(
                          key: const Key('tierRight'),
                          enabled: pos < inRow.length - 1,
                          leading: const Icon(Icons.arrow_forward),
                          title: const Text('Правее'),
                          onTap: () => Navigator.pop(c, 'right'),
                        ),
                      ),
                    ],
                  ),
                if (e.pinned)
                  ListTile(
                    key: const Key('tierUnpin'),
                    leading: const Icon(Icons.push_pin_outlined),
                    title: const Text('Открепить (пусть встанет по оценке)'),
                    onTap: () => Navigator.pop(c, 'unpin'),
                  ),
                ListTile(
                  leading: const Icon(Icons.comment),
                  title: const Text('Комментарий'),
                  onTap: () => Navigator.pop(c, 'comment'),
                ),
                ListTile(
                  leading: const Icon(Icons.delete, color: NColors.danger),
                  title: const Text(
                    'Убрать из списка',
                    style: TextStyle(color: NColors.danger),
                  ),
                  onTap: () => Navigator.pop(c, 'remove'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'open' && linked) {
      await openNode(context, target);
    } else if (r.startsWith('to:')) {
      final to = r.substring(3);
      _move((itemId: e.id, fromRow: rowId), to.isEmpty ? null : to);
    } else if (r == 'left' || r == 'right') {
      _shift(e, rowId, r == 'left' ? -1 : 1);
    } else if (r == 'unpin') {
      // The rows may have been re-read while the menu was open.
      for (final x in [..._rows.expand((row) => row.items), ..._pool]) {
        if (x.targetId == e.targetId) x.pinned = false;
      }
      e.pinned = false;
      setTiers(widget.node, _rows, _pool);
      _sync();
      _commit();
    } else if (r == 'comment') {
      final t = await promptText(context, 'Комментарий', initial: e.comment);
      if (t != null) {
        e.comment = t.trim();
        _commit();
      }
    } else if (r == 'remove') {
      _list(rowId).removeWhere((x) => x.id == e.id);
      // One the list gathers by itself would come straight back.
      if (e.targetId != null && tierGathers(widget.node)) {
        final out = [
          ...((widget.node.data['tierOut'] as List?) ?? const [])
              .whereType<String>(),
          e.targetId!,
        ];
        widget.node.data['tierOut'] = out;
      }
      _commit();
    }
  }

  Future<void> _rowMenu(TierRow row) async {
    final i = _rows.indexOf(row);
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('Переименовать'),
                onTap: () => Navigator.pop(c, 'rename'),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final col in tierColors)
                      InkWell(
                        onTap: () => Navigator.pop(c, 'color:$col'),
                        child: CircleAvatar(
                          radius: 16,
                          backgroundColor: Color(col),
                          child: col == row.color
                              ? const Icon(Icons.check, color: Colors.black)
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                key: const Key('tierAbove'),
                leading: const Icon(Icons.add),
                title: const Text('Добавить уровень выше'),
                onTap: () => Navigator.pop(c, 'above'),
              ),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Добавить уровень ниже'),
                onTap: () => Navigator.pop(c, 'below'),
              ),
              if (i > 0)
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Выше'),
                  onTap: () => Navigator.pop(c, 'up'),
                ),
              if (i < _rows.length - 1)
                ListTile(
                  leading: const Icon(Icons.arrow_downward),
                  title: const Text('Ниже'),
                  onTap: () => Navigator.pop(c, 'down'),
                ),
              if (_rows.length > 1)
                ListTile(
                  leading: const Icon(Icons.delete, color: NColors.danger),
                  title: const Text(
                    'Удалить уровень (элементы — в «не распределены»)',
                    style: TextStyle(color: NColors.danger),
                  ),
                  onTap: () => Navigator.pop(c, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'rename') {
      final t = await promptText(context, 'Название уровня', initial: row.name);
      if (t != null && t.trim().isNotEmpty) {
        row.name = t.trim();
        _commit();
      }
    } else if (r.startsWith('color:')) {
      row.color = int.parse(r.substring(6));
      _commit();
    } else if (r == 'above') {
      // Above "S" the natural next one is "S+" (above "S+" — "S++").
      final suggested = '${row.name}+';
      final t = await promptText(
        context,
        'Название уровня',
        initial: suggested,
      );
      if (t != null && t.trim().isNotEmpty) {
        _rows.insert(
          i,
          TierRow(
            name: t.trim(),
            color: row.name == 'S' || t.trim() == 'S+'
                ? sPlusColor
                : tierColors[(i + tierColors.length - 1) % tierColors.length],
          ),
        );
        _commit();
      }
    } else if (r == 'below') {
      final t = await promptText(context, 'Название уровня', initial: '?');
      if (t != null && t.trim().isNotEmpty) {
        _rows.insert(
          i + 1,
          TierRow(
            name: t.trim(),
            color: tierColors[(i + 1) % tierColors.length],
          ),
        );
        _commit();
      }
    } else if (r == 'up') {
      _rows.insert(i - 1, _rows.removeAt(i));
      _commit();
    } else if (r == 'down') {
      _rows.insert(i + 1, _rows.removeAt(i));
      _commit();
    } else if (r == 'delete') {
      _pool.addAll(row.items);
      _rows.removeAt(i);
      _commit();
    }
  }

  bool get _editable => !widget.viewMode && !widget.forImage;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_editable || (_hasAuto && !widget.forImage)) _autoBar(),
        if (_editable && _hasItems) _wipeBar(),
        for (final row in _rows) _row(row),
        if (_pool.isNotEmpty || _editable) _poolArea(),
        if (_editable &&
            (_pool.isNotEmpty || _rows.any((r) => r.items.isNotEmpty)))
          Padding(
            padding: EdgeInsets.only(top: 4, left: 4),
            child: Text(
              'Перетащите на уровень (в конец) или на другой элемент (встанет перед ним); нажмите — меню',
              style: TextStyle(fontSize: 11, color: NColors.textDim),
            ),
          ),
      ],
    );
  }

  Widget _row(TierRow row) {
    return DragTarget<_Drag>(
      onWillAcceptWithDetails: (_) => _editable,
      onAcceptWithDetails: (d) => _move(d.data, row.id),
      builder: (c, cand, _) => Container(
        key: Key('tier_${row.name}'),
        margin: const EdgeInsets.only(bottom: 2),
        constraints: const BoxConstraints(minHeight: 64),
        color: cand.isEmpty
            ? NColors.panelLight.withValues(alpha: 0.5)
            : NColors.panelLight,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: _editable ? () => _rowMenu(row) : null,
                child: Container(
                  width: 56,
                  color: Color(row.color),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        row.name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                          fontSize: row.name.length <= 2 ? 24 : 13,
                        ),
                      ),
                      if (row.min != null && !widget.forImage)
                        Text(
                          '≥ ${scoreText(row.min!)}',
                          key: Key('tierMinLabel_${row.name}'),
                          style: const TextStyle(
                            color: Colors.black87,
                            fontSize: 10,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final e in row.items) _item(e, row.id),
                      if (_editable)
                        IconButton(
                          key: Key('tierAdd_${row.name}'),
                          tooltip: 'Добавить',
                          icon: Icon(Icons.add, color: NColors.textDim),
                          onPressed: () => _add(row.id),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _poolArea() {
    return DragTarget<_Drag>(
      onWillAcceptWithDetails: (_) => _editable,
      onAcceptWithDetails: (d) => _move(d.data, null),
      builder: (c, cand, _) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          border: Border.all(
            color: cand.isEmpty ? NColors.border : context.accent,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Не распределены (${_pool.length})',
              style: TextStyle(fontSize: 12, color: NColors.textDim),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final e in _pool) _item(e, null),
                if (_editable)
                  TextButton.icon(
                    key: const Key('tierAdd_pool'),
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить'),
                    onPressed: () => _add(null),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(RankEntry e, String? rowId) {
    final vault = context.vault;
    final target = vault.get(e.targetId);
    final linked = target != null && !vault.isHidden(target);
    final label = linked ? vault.nameOf(target.id) : e.text;
    final chip = Container(
      key: Key('tierItem_$label'),
      width: 66,
      padding: const EdgeInsets.all(2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: _cover(
                    linked && !vault.isClosed(target),
                    target,
                    label,
                  ),
                ),
                if (e.pinned && _hasAuto && !widget.forImage)
                  const Positioned(
                    right: 0,
                    top: -2,
                    child: Icon(
                      Icons.push_pin,
                      size: 13,
                      color: NColors.yellow,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            label,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, height: 1.1),
          ),
        ],
      ),
    );
    if (widget.forImage) return chip;
    final tappable = InkWell(onTap: () => _itemMenu(e, rowId), child: chip);
    if (!_editable) return tappable;
    // Dropping another item here puts it before this one.
    final dropHere = DragTarget<_Drag>(
      onWillAcceptWithDetails: (d) => d.data.itemId != e.id,
      onAcceptWithDetails: (d) => _moveBefore(d.data, rowId, e.id),
      builder: (c, cand, _) => Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: cand.isEmpty ? Colors.transparent : context.accent,
              width: 3,
            ),
          ),
        ),
        child: tappable,
      ),
    );
    return LongPressDraggable<_Drag>(
      data: (itemId: e.id, fromRow: rowId),
      feedback: Material(color: Colors.transparent, child: chip),
      childWhenDragging: Opacity(opacity: 0.3, child: chip),
      child: dropHere,
    );
  }

  Widget _cover(bool linked, Node? target, String label) => linked
      ? FittedBox(
          child: CoverIcon(node: target!, vault: context.vault),
        )
      : Container(
          width: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: NColors.panel,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label.isEmpty ? '?' : label.characters.first.toUpperCase(),
            style: const TextStyle(fontSize: 20),
          ),
        );

  Widget _autoBar() {
    final a = tierAuto(widget.node);
    final steps = _rows.where((r) => r.min != null).length;
    final folder = context.vault.get(a.folder);
    final parts = [
      if (folder != null) 'из «${folder.displayTitle}»',
      if (a.kind.isNotEmpty) (tierKinds[a.kind] ?? a.kind).toLowerCase(),
      if (a.mark.isNotEmpty)
        a.type.isNotEmpty
            ? '«${a.mark}» · ${a.type}'
            : '${folder == null && a.kind.isEmpty ? 'все ' : ''}с меткой «${a.mark}»',
      if (steps > 0)
        'по ${a.score == ScoreKind.personal ? 'личной оценке' : 'критериям'}',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        key: const Key('tierAuto'),
        onTap: _editable ? _autoDialog : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.auto_awesome,
                size: 20,
                color: parts.isEmpty ? NColors.textDim : NColors.yellow,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  parts.isEmpty
                      ? 'Набирать и раскладывать само: папка, вид, метка, оценки'
                      : 'Авто: ${parts.join(' · ')}',
                  style: TextStyle(
                    color: parts.isEmpty ? NColors.textDim : NColors.text,
                  ),
                ),
              ),
              if (_editable) Icon(Icons.tune, color: NColors.textDim),
            ],
          ),
        ),
      ),
    );
  }

  /// Usual thresholds for the classic tier names.
  static const _usualMin = {
    'S+': 9.5,
    'S': 9.0,
    'A': 8.2,
    'B': 7.0,
    'C': 5.5,
    'D': 4.0,
    'E': 2.5,
    'F': 0.5,
  };

  Future<void> _autoDialog() async {
    final v = context.vault;
    final cur = tierAuto(widget.node);
    var mark = cur.mark;
    var type = cur.type;
    var score = cur.score;
    var folder = cur.folder;
    var kind = cur.kind;
    final ctrls = {
      for (final r in _rows)
        r.id: TextEditingController(
          text: r.min == null ? '' : scoreText(r.min!),
        ),
    };
    final marks = <String>{waifuMark};
    for (final n in v.inSight) {
      for (final m in [...((n.data['traits'] as List?) ?? []), ...n.tags]) {
        if (m is String && m.trim().isNotEmpty) marks.add(m.trim());
      }
    }
    final markList = marks.toList()..sort();
    final r = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final dim = TextStyle(color: NColors.textDim, fontSize: 12);
          return AlertDialog(
            title: const Text('Раскладывать само'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Кто войдёт: всё, что подходит под выбранное '
                      '(папка с подпапками, вид, метка), попадёт в '
                      '«Не распределены»',
                      style: dim,
                    ),
                    const SizedBox(height: 6),
                    Text('Из папки', style: dim),
                    Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(
                          key: const Key('tierFolder_any'),
                          label: const Text('Любая'),
                          selected: folder.isEmpty,
                          onSelected: (_) => set(() => folder = ''),
                        ),
                        ActionChip(
                          key: const Key('tierFolder_pick'),
                          avatar: const Icon(Icons.folder, size: 18),
                          label: Text(
                            v.get(folder) == null
                                ? 'Выбрать…'
                                : v.nameOf(folder),
                          ),
                          onPressed: () async {
                            final p = await pickFolder(
                              c,
                              v,
                              title: 'Из какой папки',
                              okLabel: 'ВЫБРАТЬ',
                              start: folder.isEmpty ? null : folder,
                            );
                            if (p != null) set(() => folder = p.$2 ?? '');
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('Что', style: dim),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        ChoiceChip(
                          key: const Key('tierKind_any'),
                          label: const Text('Всё'),
                          selected: kind.isEmpty,
                          onSelected: (_) => set(() => kind = ''),
                        ),
                        for (final e in tierKinds.entries)
                          ChoiceChip(
                            key: Key('tierKind_${e.key}'),
                            label: Text(e.value),
                            selected: kind == e.key,
                            onSelected: (_) => set(() => kind = e.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('С меткой', style: dim),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        ChoiceChip(
                          key: const Key('tierMark_none'),
                          label: const Text('Без метки'),
                          selected: mark.isEmpty,
                          onSelected: (_) => set(() {
                            mark = '';
                            type = '';
                          }),
                        ),
                        for (final m in markList)
                          ChoiceChip(
                            key: Key('tierMark_$m'),
                            label: Text(m),
                            selected: mark.toLowerCase() == m.toLowerCase(),
                            onSelected: (_) => set(() {
                              mark = m;
                              if (m.toLowerCase() != waifuMark.toLowerCase()) {
                                type = '';
                              }
                            }),
                          ),
                      ],
                    ),
                    if (mark.toLowerCase() == waifuMark.toLowerCase()) ...[
                      const SizedBox(height: 8),
                      Text('Типаж', style: dim),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final t in ['', ...archetypes.keys])
                            ChoiceChip(
                              key: Key('tierType_${t.isEmpty ? 'all' : t}'),
                              label: Text(t.isEmpty ? 'Все' : t),
                              selected: type == t,
                              onSelected: (_) => set(() => type = t),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text('По какой оценке', style: dim),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final (k, label) in const [
                          (ScoreKind.personal, 'Личная'),
                          (ScoreKind.criteria, 'По критериям'),
                        ])
                          ChoiceChip(
                            key: Key('tierScore_${k.name}'),
                            label: Text(label),
                            selected: score == k,
                            onSelected: (_) => set(() => score = k),
                          ),
                      ],
                    ),
                    Text(
                      'Нет одной — берётся другая. Без оценки элемент '
                      'остаётся на месте.',
                      style: dim,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text('С какой оценки уровень', style: dim),
                        ),
                        TextButton(
                          key: const Key('tierMinUsual'),
                          onPressed: () => set(() {
                            for (final r in _rows) {
                              final m = _usualMin[r.name];
                              if (m != null) ctrls[r.id]!.text = scoreText(m);
                            }
                          }),
                          child: const Text('Обычные'),
                        ),
                      ],
                    ),
                    for (final r in _rows)
                      Row(
                        children: [
                          Container(
                            width: 44,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            margin: const EdgeInsets.only(right: 10, top: 4),
                            alignment: Alignment.center,
                            color: Color(r.color),
                            child: Text(
                              r.name,
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const Text('от '),
                          SizedBox(
                            width: 80,
                            child: TextField(
                              key: Key('tierMin_${r.name}'),
                              controller: ctrls[r.id],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                hintText: '—',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'Перетащенные вручную закрепляются 📌 и стоят, где '
                      'поставили. «Разложить заново» снимает закрепления.',
                      style: dim,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                key: const Key('tierRelayout'),
                onPressed: () => Navigator.pop(c, 'relayout'),
                child: const Text('Разложить заново'),
              ),
              FilledButton(
                key: const Key('tierAutoOk'),
                onPressed: () => Navigator.pop(c, 'ok'),
                child: const Text('Готово'),
              ),
            ],
          );
        },
      ),
    );
    // Controllers are left to the GC: the closing dialog still uses them.
    if (r == null || !mounted) return;
    final n = widget.node;
    void put(String key, String value) =>
        value.isEmpty ? n.data.remove(key) : n.data[key] = value;
    final gatheredBefore = (cur.mark, cur.folder, cur.kind, cur.type);
    put('tierTag', mark);
    put('tierType', type);
    put('tierFolder', folder);
    put('tierKind', kind);
    // Gathered anew: those kept out after «Очистить» may come back.
    if (gatheredBefore != (mark, folder, kind, type)) n.data.remove('tierOut');
    put('tierScore', score == ScoreKind.criteria ? 'criteria' : '');
    for (final row in _rows) {
      final t = ctrls[row.id]!.text.trim().replaceAll(',', '.');
      final m = double.tryParse(t);
      row.min = m?.clamp(0, 10).toDouble();
    }
    setTiers(n, _rows, _pool);
    syncTier(n, context.vault, relayout: r == 'relayout');
    _rows = tierRows(n);
    _pool = tierPool(n);
    _commit();
  }
}
