import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart' show AppState;
import '../../app_state.dart' show CookTimer;
import '../../data/models.dart';
import '../../data/recipe.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'row_focus.dart';

/// Ingredients with amounts and units, and a portion calculator.
class IngredientsView extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const IngredientsView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<IngredientsView> createState() => _IngredientsViewState();
}

class _IngredientsViewState extends State<IngredientsView> {
  late List<Ingredient> _items = ingredientsOf(widget.node);

  static const _note = '\u0000note';
  static const _own = '\u0000own';

  /// Ingredients whose note field was opened from the menu.
  final Set<String> _noteOpen = {};

  final _names = RowFocus();
  final _amounts = RowFocus();

  @override
  void dispose() {
    _names.dispose();
    _amounts.dispose();
    super.dispose();
  }

  /// A new ingredient after [after] (the last one when null), with the
  /// cursor in it. One empty already is used instead of making another.
  void _add([Ingredient? after]) {
    // Written in one line and «+» pressed at once.
    if (after == null && _items.isNotEmpty) _split(_items.last);
    final at = after == null ? _items.length : _items.indexOf(after) + 1;
    final near = after == null ? _items.lastOrNull : _items.elementAtOrNull(at);
    if (near != null && near.name.trim().isEmpty && near.amount == null) {
      _names.ask(near.id);
      return;
    }
    final it = Ingredient();
    _items.insert(at, it);
    _commit();
    _names.ask(it.id);
  }

  /// "1 лук большой", "2 ложки сахара" written as one name: put into the
  /// name, the amount and the unit. The row that stands there now.
  Ingredient _split(Ingredient it) {
    if (it.amount != null || it.unit.isNotEmpty) return it;
    final p = parseIngredient(it.name);
    if (p == null || (p.amount == null && p.unit.isEmpty)) return it;
    if (it.note.isNotEmpty) p.note = it.note;
    p.done = it.done;
    _items[_items.indexOf(it)] = p;
    _commit();
    return p;
  }

  /// «Далее» on the keyboard: name → amount → the next ingredient.
  void _next(Ingredient it, {required bool fromName}) {
    if (fromName) {
      final p = _split(it);
      if (p != it) {
        final i = _items.indexOf(p);
        if (i + 1 < _items.length) {
          _names.ask(_items[i + 1].id);
        } else {
          _add(p);
        }
        return;
      }
    }
    if (fromName && it.unit != 'по вкусу') {
      _amounts.of(it.id).requestFocus();
      return;
    }
    final i = _items.indexOf(it);
    if (i + 1 < _items.length) {
      _names.of(_items[i + 1].id).requestFocus();
    } else if (it.name.trim().isNotEmpty) {
      _add(it);
    } else {
      FocusScope.of(context).unfocus();
    }
  }

  void _remove(Ingredient it) {
    final at = _items.indexOf(it);
    _items.removeAt(at);
    _commit();
    if (it.name.trim().isEmpty && it.amount == null) return;
    Toasts.instance.show(
      'Удалено: ${it.name.trim().isEmpty ? 'ингредиент' : it.name.trim()}',
      action: ToastAction('ВЕРНУТЬ', () {
        if (!mounted) _items = ingredientsOf(node);
        _items.insert(at.clamp(0, _items.length), it);
        _commit();
      }),
    );
  }

  /// A whole list pasted into one name: each line its own ingredient.
  void _spread(Ingredient it, String text) {
    final got = [for (final l in text.split('\n')) ?parseIngredient(l)];
    if (got.isEmpty) return;
    final before = [..._items];
    final at = _items.indexOf(it);
    final one = got.first;
    // A single line with a stray break: only the name.
    if (got.length == 1) {
      if (it.amount != null) one.amount = it.amount;
      if (one.unit.isEmpty) one.unit = it.unit;
      if (one.note.isEmpty) one.note = it.note;
    }
    _items.replaceRange(at, at + 1, got);
    _commit();
    _names.ask(got.last.id);
    if (got.length < 2) return;
    Toasts.instance.show(
      'Разложено по строкам: ${got.length}',
      action: ToastAction('ВЕРНУТЬ', () {
        it.name = text.replaceAll(RegExp(r'\s*\n\s*'), ', ');
        _items = before;
        _commit();
      }),
    );
  }

  /// Portions the amounts are shown for (null = as written).
  int? _portions;

  Node get node => widget.node;
  int get _base => int.tryParse(node.str('servings')) ?? 0;
  double get _factor =>
      _portions == null || _base <= 0 ? 1 : _portions! / _base;

  @override
  void didUpdateWidget(IngredientsView old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) _items = ingredientsOf(widget.node);
    // Amounts are written as they are in the recipe.
    if (!widget.viewMode) _portions = null;
  }

  void _commit({bool rebuild = true}) {
    if (_items.isEmpty) {
      node.data.remove('ingredients');
    } else {
      node.data['ingredients'] = _items.map((e) => e.toJson()).toList();
    }
    widget.onChanged();
    if (rebuild && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scaled = _factor != 1;
    final hasAmounts = _items.any((i) => i.amount != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.viewMode && _base > 0 && hasAmounts) _portionBar(context),
        if (widget.viewMode || scaled)
          for (final it in _items)
            if (it.name.trim().isNotEmpty || it.amount != null)
              _viewRow(it)
            else
              const SizedBox.shrink()
        else
          ReorderableListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (a, b) {
              _items.insert(b, _items.removeAt(a));
              _commit();
            },
            children: [for (final (i, it) in _items.indexed) _editRow(i, it)],
          ),
        if (!widget.viewMode && !scaled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('ingAdd'),
              icon: const Icon(Icons.add),
              label: const Text('Ингредиент'),
              onPressed: _add,
            ),
          ),
        if (_items.any((i) => i.done))
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                for (final i in _items) {
                  i.done = false;
                }
                _commit();
              },
              child: const Text('Снять отметки'),
            ),
          ),
      ],
    );
  }

  Widget _portionBar(BuildContext context) {
    final shown = _portions ?? _base;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(Icons.people_outline, size: 18, color: NColors.textDim),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Пересчитать на порций',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          IconButton(
            key: const Key('servMinus'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: shown <= 1
                ? null
                : () => setState(() {
                    _portions = shown - 1 == _base ? null : shown - 1;
                  }),
          ),
          Text(
            '$shown',
            key: const Key('servCount'),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: _portions == null ? null : context.accent,
            ),
          ),
          IconButton(
            key: const Key('servPlus'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => setState(() {
              _portions = shown + 1 == _base ? null : shown + 1;
            }),
          ),
          if (_portions != null)
            TextButton(
              key: const Key('servReset'),
              onPressed: () => setState(() => _portions = null),
              child: const Text('Как в рецепте'),
            ),
        ],
      ),
    );
  }

  Widget _viewRow(Ingredient it) {
    final q = it.quantity(_factor);
    return InkWell(
      key: ValueKey('ingView_${it.id}'),
      onTap: () {
        it.done = !it.done;
        _commit();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Checkbox(
              value: it.done,
              onChanged: (v) {
                it.done = v ?? false;
                _commit();
              },
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: it.name.trim().isEmpty ? '—' : it.name.trim(),
                  children: [
                    if (it.note.trim().isNotEmpty)
                      TextSpan(
                        text: '  ${it.note.trim()}',
                        style: TextStyle(color: NColors.textDim, fontSize: 13),
                      ),
                  ],
                ),
                style: TextStyle(
                  fontSize: 15,
                  decoration: it.done ? TextDecoration.lineThrough : null,
                  color: it.done ? NColors.textDim : null,
                ),
              ),
            ),
            if (q.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8, right: 6),
                child: Text(
                  q,
                  key: Key('ingQty_${it.name.trim()}'),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: it.done ? NColors.textDim : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _editRow(int i, Ingredient it) {
    return Row(
      key: ValueKey(it.id),
      children: [
        ReorderableDragStartListener(
          key: Key('ingDrag_$i'),
          index: i,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Icon(Icons.drag_indicator, size: 18, color: NColors.textDim),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                key: Key('ingName_$i'),
                initialValue: it.name,
                focusNode: _names.of(it.id),
                // A long name goes on below; a pasted list keeps its lines.
                maxLines: null,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                onEditingComplete: () => _next(it, fromName: true),
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  isDense: true,
                  fillColor: Colors.transparent,
                  hintText: '1 лук большой',
                  hintMaxLines: 1,
                  contentPadding: EdgeInsets.fromLTRB(6, 10, 4, 10),
                ),
                onChanged: (v) {
                  if (v.contains('\n')) {
                    _spread(it, v);
                    return;
                  }
                  it.name = v;
                  _commit(rebuild: false);
                },
              ),
              if (it.note.isNotEmpty || _noteOpen.contains(it.id))
                TextFormField(
                  key: Key('ingNote_$i'),
                  initialValue: it.note,
                  focusNode: _amounts.of('note ${it.id}'),
                  style: TextStyle(fontSize: 13, color: NColors.textDim),
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'примечание: мелко нарезать…',
                    contentPadding: EdgeInsets.fromLTRB(6, 0, 4, 6),
                  ),
                  onChanged: (v) {
                    it.note = v;
                    _commit(rebuild: false);
                  },
                ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          key: Key('ingAmount_$i'),
          width: 58,
          child: TextFormField(
            // «По вкусу» clears the amount: the field starts anew.
            key: ValueKey((it.id, it.unit == 'по вкусу')),
            initialValue: it.amount == null ? '' : formatAmount(it.amount!),
            focusNode: _amounts.of(it.id),
            enabled: it.unit != 'по вкусу',
            textInputAction: TextInputAction.next,
            onEditingComplete: () => _next(it, fromName: false),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,/ ½¼¾⅓⅔]')),
            ],
            textAlign: TextAlign.end,
            decoration: InputDecoration(
              isDense: true,
              fillColor: Colors.transparent,
              hintText: it.unit == 'по вкусу' ? '' : 'кол.',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 10,
              ),
            ),
            onChanged: (v) {
              it.amount = parseAmount(v);
              _commit(); // «ложка» → «ложки»
            },
          ),
        ),
        const SizedBox(width: 4),
        InkWell(
          key: Key('ingUnit_$i'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => _pickUnit(it),
          child: Container(
            constraints: const BoxConstraints(minWidth: 52, maxWidth: 92),
            padding: const EdgeInsets.fromLTRB(8, 7, 2, 7),
            decoration: BoxDecoration(
              border: Border.all(color: NColors.textDim.withValues(alpha: .4)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    it.unit.isEmpty ? 'ед.' : unitWord(it.unit, it.amount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: it.unit.isEmpty ? NColors.textDim : context.accent,
                    ),
                  ),
                ),
                const Icon(Icons.arrow_drop_down, size: 18),
              ],
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => _remove(it),
        ),
      ],
    );
  }

  /// Every unit at once, spoons first; one's own can be written.
  Future<void> _pickUnit(Ingredient it) async {
    final known = {for (final l in ingredientUnitGroups.values) ...l};
    // Units of one's own, used in this recipe.
    final own = {
      for (final x in _items)
        if (x.unit.isNotEmpty && !known.contains(x.unit)) x.unit,
    };
    final u = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final MapEntry(key: title, value: units) in {
                ...ingredientUnitGroups,
                if (own.isNotEmpty) 'Свои': own.toList(),
              }.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: Text(
                    title,
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (title == 'Штуки')
                      ChoiceChip(
                        key: const Key('unit_none'),
                        label: const Text('без единицы'),
                        selected: it.unit.isEmpty,
                        onSelected: (_) => Navigator.pop(c, ''),
                      ),
                    for (final u in units)
                      ChoiceChip(
                        key: Key('unit_$u'),
                        label: Text(unitNames[u] ?? u),
                        selected: it.unit == u,
                        onSelected: (_) => Navigator.pop(c, u),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    key: const Key('unitOwn'),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Своя единица'),
                    onPressed: () => Navigator.pop(c, _own),
                  ),
                  if (it.note.isEmpty)
                    TextButton.icon(
                      key: const Key('unitNote'),
                      icon: const Icon(Icons.edit_note, size: 20),
                      label: const Text('Примечание'),
                      onPressed: () => Navigator.pop(c, _note),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (u == null || !mounted) return;
    if (u == _note) {
      setState(() => _noteOpen.add(it.id));
      _amounts.ask('note ${it.id}');
      return;
    }
    var unit = u;
    if (u == _own) {
      final t = await promptText(context, 'Своя единица');
      if (t == null || t.trim().isEmpty || !mounted) return;
      unit = t.trim();
    }
    it.unit = unit;
    if (unit == 'по вкусу') it.amount = null;
    _commit();
    // Nothing written yet: the amount is next.
    if (unit != 'по вкусу' && it.amount == null) _amounts.ask(it.id);
  }
}

/// Recipe steps; each may have a time (with a timer), a temperature and a
/// cooking mode.
class CookStepsView extends StatefulWidget {
  final Node node;
  final String fieldKey;
  final bool viewMode;
  final VoidCallback onChanged;
  const CookStepsView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    this.fieldKey = 'steps',
  });

  @override
  State<CookStepsView> createState() => _CookStepsViewState();
}

class _CookStepsViewState extends State<CookStepsView> {
  late List<CookStep> _steps = stepsOf(widget.node, widget.fieldKey);

  final _texts = RowFocus();
  Timer? _ticker;

  /// Kept: «ВЕРНУТЬ» of a message may come after the note was left.
  late AppState _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = context.app;
  }

  Node get node => widget.node;

  @override
  void didUpdateWidget(CookStepsView old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) {
      _steps = stepsOf(widget.node, widget.fieldKey);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _texts.dispose();
    super.dispose();
  }

  void _add() {
    final last = _steps.lastOrNull;
    if (last != null && last.text.trim().isEmpty && !last.hasParams) {
      _texts.ask(last);
      return;
    }
    final s = CookStep();
    _steps.add(s);
    _commit();
    _texts.ask(s);
  }

  /// Changes the list; timers running go with their steps.
  void _change(VoidCallback f) {
    final before = [..._steps];
    f();
    unawaited(
      _app.moveCookTimers(node.id, (i) {
        final to = i < before.length ? _steps.indexOf(before[i]) : -1;
        return to < 0 ? null : to;
      }),
    );
    _commit();
  }

  void _remove(CookStep s) {
    final at = _steps.indexOf(s);
    _change(() => _steps.removeAt(at));
    if (s.text.trim().isEmpty && !s.hasParams) return;
    Toasts.instance.show(
      'Удалён шаг ${at + 1}',
      action: ToastAction('ВЕРНУТЬ', () {
        if (!mounted) _steps = stepsOf(node, widget.fieldKey);
        _change(() => _steps.insert(at.clamp(0, _steps.length), s));
      }),
    );
  }

  /// The whole recipe pasted into one step: offered as steps, a paragraph
  /// each.
  void _pasted(CookStep s, String was) {
    int lines(String t) =>
        t.split('\n').where((l) => l.trim().isNotEmpty).length;
    if (lines(s.text) - lines(was) < 1 || s.text.length - was.length < 20) {
      return;
    }
    final parts = parseSteps(s.text);
    if (parts.length < 2) return;
    Toasts.instance.show(
      'Абзацев: ${parts.length}',
      action: ToastAction('РАЗБИТЬ НА ШАГИ', () {
        final at = _steps.indexOf(s);
        if (at < 0) return;
        _change(
          () => _steps.replaceRange(at, at + 1, [
            CookStep(
              text: parts.first,
              minutes: s.minutes,
              temp: s.temp,
              mode: s.mode,
            ),
            for (final p in parts.skip(1)) CookStep(text: p),
          ]),
        );
      }),
    );
  }

  void _commit({bool rebuild = true}) {
    if (_steps.isEmpty) {
      node.data.remove(widget.fieldKey);
    } else {
      node.data[widget.fieldKey] = _steps.map((e) => e.toJson()).toList();
    }
    widget.onChanged();
    if (rebuild && mounted) setState(() {});
  }

  String _timerKey(int i) => '${node.id}#$i';

  /// Ticks once a second while a timer of this note runs.
  void _syncTicker(bool running) {
    if (running && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!running && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final now = app.clock();
        final mine = {
          for (final e in app.cookTimers.entries)
            if (e.key.startsWith('${node.id}#') && e.value.at.isAfter(now))
              e.key: e.value,
        };
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _syncTicker(mine.isNotEmpty && mounted),
        );
        final sum = _steps.fold<int>(0, (a, s) => a + s.minutes);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReorderableListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorderItem: (a, b) =>
                  _change(() => _steps.insert(b, _steps.removeAt(a))),
              children: [
                for (var i = 0; i < _steps.length; i++)
                  if (widget.viewMode &&
                      _steps[i].text.trim().isEmpty &&
                      !_steps[i].hasParams)
                    SizedBox.shrink(key: ObjectKey(_steps[i]))
                  else
                    _row(i, _steps[i], mine[_timerKey(i)], now),
              ],
            ),
            if (sum > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 2),
                child: Text(
                  'По шагам: ${formatMinutes(sum)}',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
            if (!widget.viewMode)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('stepAdd'),
                  icon: const Icon(Icons.add),
                  label: const Text('Шаг'),
                  onPressed: _add,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _row(int i, CookStep s, CookTimer? timer, DateTime now) {
    return Padding(
      key: ObjectKey(s),
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The number is what the step is dragged by.
          ReorderableDragStartListener(
            key: Key('stepDrag_$i'),
            index: i,
            enabled: !widget.viewMode,
            child: Padding(
              padding: const EdgeInsets.only(top: 10, right: 8, bottom: 6),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: context.accent,
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(fontSize: 12, color: Colors.black),
                    ),
                  ),
                  if (!widget.viewMode && _steps.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.drag_indicator,
                        size: 18,
                        color: NColors.textDim,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  key: Key('stepText_$i'),
                  initialValue: s.text,
                  focusNode: _texts.of(s),
                  readOnly: widget.viewMode,
                  maxLines: null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'Что сделать',
                  ),
                  onChanged: (v) {
                    final was = s.text;
                    s.text = v;
                    _commit(rebuild: false);
                    _pasted(s, was);
                  },
                ),
                if (s.hasParams || !widget.viewMode)
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (s.minutes > 0) _timerChip(i, s, timer, now),
                      if (s.temp > 0)
                        _paramChip(Icons.thermostat, '${s.temp} °C', i),
                      if (s.mode.isNotEmpty)
                        _paramChip(_modeIcon(s.mode), s.mode, i),
                      if (!widget.viewMode)
                        ActionChip(
                          key: Key('stepParams_$i'),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          labelStyle: const TextStyle(fontSize: 13),
                          avatar: const Icon(Icons.tune, size: 16),
                          label: Text(
                            s.hasParams ? 'Изменить' : 'Время, °C, режим',
                          ),
                          onPressed: () => _editParams(i),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (!widget.viewMode)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => _remove(s),
            ),
        ],
      ),
    );
  }

  Widget _paramChip(IconData icon, String label, int i) => ActionChip(
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    labelStyle: const TextStyle(fontSize: 13),
    avatar: Icon(icon, size: 16),
    label: Text(label),
    onPressed: widget.viewMode ? null : () => _editParams(i),
  );

  Widget _timerChip(int i, CookStep s, CookTimer? timer, DateTime now) {
    final running = timer != null;
    String label;
    if (running) {
      final left = timer.at.difference(now);
      final m = left.inMinutes;
      final sec = left.inSeconds % 60;
      label = '$m:${sec.toString().padLeft(2, '0')}';
    } else {
      label = formatMinutes(s.minutes);
    }
    return ActionChip(
      key: Key('stepTimer_$i'),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      avatar: Icon(
        running ? Icons.stop_circle_outlined : Icons.timer_outlined,
        size: 16,
        color: running ? context.accent : null,
      ),
      label: Text(
        label,
        style: running
            ? TextStyle(color: context.accent, fontWeight: FontWeight.w600)
            : null,
      ),
      tooltip: running ? 'Остановить таймер' : 'Запустить таймер',
      onPressed: () => running ? _stopTimer(i) : _startTimer(i, s),
    );
  }

  Future<void> _startTimer(int i, CookStep s) async {
    final app = context.app;
    final services = context.services;
    final title = node.displayTitle;
    final text = s.text.trim();
    await app.startCookTimer(
      _timerKey(i),
      noteId: node.id,
      title: title,
      body: 'Шаг ${i + 1} готов${text.isEmpty ? '' : ': $text'}',
      duration: Duration(minutes: s.minutes),
    );
    final ok = await services.requestNotificationPermission();
    if (!mounted) return;
    showSnack(
      context,
      ok
          ? 'Таймер на ${formatMinutes(s.minutes)}: придёт уведомление'
          : 'Таймер запущен, но уведомления запрещены в настройках телефона',
    );
  }

  Future<void> _stopTimer(int i) async {
    await context.app.stopCookTimer(_timerKey(i));
  }

  IconData _modeIcon(String mode) {
    if (mode.startsWith('Духовка') || mode == 'Аэрогриль') {
      return Icons.microwave_outlined;
    }
    if (mode.startsWith('Сковорода')) return Icons.local_fire_department;
    if (mode.startsWith('Кастрюля') || mode == 'На пару') {
      return Icons.soup_kitchen_outlined;
    }
    if (mode == 'Холодильник' || mode == 'Морозилка') return Icons.ac_unit;
    return Icons.kitchen;
  }

  Future<void> _editParams(int i) async {
    final s = _steps[i];
    final r = await editStepParams(context, s);
    if (r == null || !mounted) return;
    s
      ..minutes = r.minutes
      ..temp = r.temp
      ..mode = r.mode;
    _commit();
  }
}

/// Dialog for a step's time, temperature and mode.
Future<({int minutes, int temp, String mode})?> editStepParams(
  BuildContext context,
  CookStep step,
) async {
  final minutes = TextEditingController(
    text: step.minutes > 0 ? '${step.minutes}' : '',
  );
  final temp = TextEditingController(text: step.temp > 0 ? '${step.temp}' : '');
  var mode = step.mode;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Время, температура, режим'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('spMinutes'),
                      controller: minutes,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Минут',
                        prefixIcon: Icon(Icons.timer_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('spTemp'),
                      controller: temp,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: '°C',
                        prefixIcon: Icon(Icons.thermostat),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final t in const [160, 180, 200, 220])
                    ActionChip(
                      label: Text('$t°'),
                      onPressed: () => set(() => temp.text = '$t'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Режим',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final m in {...cookModes, if (mode.isNotEmpty) mode})
                    ChoiceChip(
                      key: Key('spMode_$m'),
                      label: Text(m),
                      selected: mode == m,
                      onSelected: (v) => set(() => mode = v ? m : ''),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('Свой'),
                    onPressed: () async {
                      final t = await promptText(c, 'Свой режим');
                      if (t != null && t.trim().isNotEmpty) {
                        set(() => mode = t.trim());
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('spSave'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('ГОТОВО'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  return (
    minutes: int.tryParse(minutes.text) ?? 0,
    temp: int.tryParse(temp.text) ?? 0,
    mode: mode,
  );
}
