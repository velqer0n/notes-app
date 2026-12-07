import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart' show CookTimer;
import '../../data/models.dart';
import '../../data/recipe.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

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

  /// Ingredients whose note field was opened from the menu.
  final Set<String> _noteOpen = {};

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
  }

  void _commit({bool rebuild = true}) {
    if (_items.isEmpty) {
      node.data.remove('ingredients');
    } else {
      node.data['ingredients'] = _items.map((e) => e.toJson()).toList();
    }
    widget.onChanged();
    if (rebuild) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scaled = _factor != 1;
    final hasAmounts = _items.any((i) => i.amount != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_base > 0 && hasAmounts) _portionBar(context),
        for (final (i, it) in _items.indexed)
          widget.viewMode || scaled ? _viewRow(it) : _editRow(i, it),
        if (!widget.viewMode && !scaled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('ingAdd'),
              icon: const Icon(Icons.add),
              label: const Text('Ингредиент'),
              onPressed: () {
                _items.add(Ingredient(unit: 'г'));
                _commit();
              },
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
          const Icon(Icons.people_outline, size: 18, color: NColors.textDim),
          const SizedBox(width: 6),
          const Expanded(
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
                        style: const TextStyle(
                          color: NColors.textDim,
                          fontSize: 13,
                        ),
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
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                key: Key('ingName_$i'),
                initialValue: it.name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  isDense: true,
                  fillColor: Colors.transparent,
                  hintText: 'Продукт',
                ),
                onChanged: (v) {
                  it.name = v;
                  _commit(rebuild: false);
                },
              ),
              if (it.note.isNotEmpty || _noteOpen.contains(it.id))
                TextFormField(
                  key: Key('ingNote_$i'),
                  initialValue: it.note,
                  autofocus: it.note.isEmpty,
                  style: const TextStyle(fontSize: 13, color: NColors.textDim),
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'примечание: мелко нарезать…',
                    contentPadding: EdgeInsets.fromLTRB(12, 0, 12, 6),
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
          width: 66,
          child: TextFormField(
            key: Key('ingAmount_$i'),
            initialValue: it.amount == null ? '' : formatAmount(it.amount!),
            enabled: it.unit != 'по вкусу',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,/ ½¼¾⅓⅔]')),
            ],
            textAlign: TextAlign.end,
            decoration: InputDecoration(
              isDense: true,
              fillColor: Colors.transparent,
              hintText: it.unit == 'по вкусу' ? '' : 'кол.',
            ),
            onChanged: (v) {
              it.amount = parseAmount(v);
              _commit(rebuild: false);
            },
          ),
        ),
        PopupMenuButton<String>(
          key: Key('ingUnit_$i'),
          tooltip: 'Единица',
          onSelected: (u) {
            if (u == _note) {
              setState(() => _noteOpen.add(it.id));
              return;
            }
            it.unit = u;
            if (u == 'по вкусу') it.amount = null;
            _commit();
          },
          itemBuilder: (_) => [
            for (final u in ingredientUnits)
              PopupMenuItem(value: u, key: Key('unit_$u'), child: Text(u)),
            if (it.note.isEmpty)
              const PopupMenuItem(value: _note, child: Text('✎ Примечание')),
          ],
          child: Container(
            constraints: const BoxConstraints(minWidth: 52),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  it.unit.isEmpty ? 'ед.' : it.unit,
                  style: TextStyle(
                    color: it.unit.isEmpty ? NColors.textDim : context.accent,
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
          onPressed: () {
            _items.remove(it);
            _commit();
          },
        ),
      ],
    );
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

  /// Version of the list, so text fields are rebuilt after a removal.
  int _gen = 0;
  Timer? _ticker;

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
    super.dispose();
  }

  void _commit({bool rebuild = true}) {
    if (_steps.isEmpty) {
      node.data.remove(widget.fieldKey);
    } else {
      node.data[widget.fieldKey] = _steps.map((e) => e.toJson()).toList();
    }
    widget.onChanged();
    if (rebuild) setState(() {});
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
            for (var i = 0; i < _steps.length; i++)
              _row(i, _steps[i], mine[_timerKey(i)], now),
            if (sum > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 2),
                child: Text(
                  'По шагам: ${formatMinutes(sum)}',
                  style: const TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
            if (!widget.viewMode)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('stepAdd'),
                  icon: const Icon(Icons.add),
                  label: const Text('Шаг'),
                  onPressed: () {
                    _steps.add(CookStep());
                    _commit();
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _row(int i, CookStep s, CookTimer? timer, DateTime now) {
    return Padding(
      key: ValueKey('step_${_gen}_$i'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 10, right: 8),
            child: CircleAvatar(
              radius: 11,
              backgroundColor: context.accent,
              child: Text(
                '${i + 1}',
                style: const TextStyle(fontSize: 12, color: Colors.black),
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
                  readOnly: widget.viewMode,
                  maxLines: null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'Что сделать',
                  ),
                  onChanged: (v) {
                    s.text = v;
                    _commit(rebuild: false);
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
              onPressed: () {
                _steps.removeAt(i);
                _gen++;
                _commit();
              },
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
              const Text(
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
