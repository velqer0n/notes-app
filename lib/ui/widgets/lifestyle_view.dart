import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import 'keep_typed.dart';
import '../../data/lifestyle.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import 'item_tile.dart' show CoverIcon;
import 'relations_view.dart' show RelationsView, addRelationFlow;
import 'row_focus.dart';

const _dueSoon = Color(0xFFFFB74D);

Color dueColor(DueState s) => switch (s) {
  DueState.past => NColors.danger,
  DueState.soon => _dueSoon,
  _ => NColors.textDim,
};

/// A date field: tap to pick, × to clear; shows how much time is left.
class DateFieldView extends StatelessWidget {
  final Node node;
  final TemplateField field;
  final bool viewMode;
  final VoidCallback onChanged;
  const DateFieldView({
    super.key,
    required this.node,
    required this.field,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final day = parseDay(node.data[field.key]);
    final now = DateTime.now();
    final d = day == null ? null : Deadline(node, field, day);
    final state = d == null || field.remindDays == 0
        ? DueState.none
        : dueState(d, now);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                field.label,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
              const SizedBox(height: 2),
              InkWell(
                key: Key('date_${field.key}'),
                onTap: viewMode ? null : () => _pick(context, day),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    day == null ? 'Выбрать дату' : showDay(day),
                    style: TextStyle(
                      fontSize: 16,
                      color: day == null ? context.accent : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (day != null && field.remindDays > 0)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state != DueState.ok)
                  Icon(
                    state == DueState.past
                        ? Icons.error_outline
                        : Icons.warning_amber,
                    size: 16,
                    color: dueColor(state),
                  ),
                const SizedBox(width: 4),
                Text(
                  daysLeftLabel(day, now),
                  style: TextStyle(fontSize: 13, color: dueColor(state)),
                ),
              ],
            ),
          ),
        if (day != null && !viewMode)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () {
              node.data.remove(field.key);
              onChanged();
            },
          ),
      ],
    );
  }

  Future<void> _pick(BuildContext context, DateTime? cur) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: cur ?? now,
      firstDate: DateTime(1950),
      lastDate: DateTime(2100),
    );
    if (d == null) return;
    node.data[field.key] = storeDay(d);
    onChanged();
  }
}

/// Times of day as chips (medicine schedule).
class TimesView extends StatelessWidget {
  final Node node;
  final TemplateField field;
  final bool viewMode;
  final VoidCallback onChanged;
  const TimesView({
    super.key,
    required this.node,
    required this.field,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final times = timesOf(node, field.key);
    void save(List<String> list) {
      if (list.isEmpty) {
        node.data.remove(field.key);
      } else {
        node.data[field.key] = list;
      }
      onChanged();
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final t in times)
          InputChip(
            key: Key('time_$t'),
            avatar: const Icon(Icons.alarm, size: 16),
            label: Text(t),
            onDeleted: viewMode ? null : () => save([...times]..remove(t)),
          ),
        if (!viewMode)
          ActionChip(
            key: Key('addTime_${field.key}'),
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('Время'),
            onPressed: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: const TimeOfDay(hour: 9, minute: 0),
              );
              if (t == null) return;
              final s = formatTime(t.hour * 60 + t.minute);
              if (!times.contains(s)) save([...times, s]);
              if (context.mounted) {
                await context.services.requestNotificationPermission();
              }
            },
          ),
        if (times.isEmpty && viewMode)
          Text('—', style: TextStyle(color: NColors.textDim)),
      ],
    );
  }
}

/// Workout exercises: name, sets × reps, weight; personal records.
class ExercisesView extends StatefulWidget {
  final Node node;
  final TemplateField field;
  final bool viewMode;
  final VoidCallback onChanged;
  const ExercisesView({
    super.key,
    required this.node,
    required this.field,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<ExercisesView> createState() => _ExercisesViewState();
}

class _ExercisesViewState extends State<ExercisesView> {
  late List<Exercise> _items = exercisesOf(widget.node, widget.field.key);
  final _names = RowFocus();

  @override
  void dispose() {
    _names.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ExercisesView old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) {
      _items = exercisesOf(widget.node, widget.field.key);
    }
  }

  void _commit({bool rebuild = true}) {
    if (_items.isEmpty) {
      widget.node.data.remove(widget.field.key);
    } else {
      widget.node.data[widget.field.key] = _items
          .map((e) => e.toJson())
          .toList();
    }
    widget.onChanged();
    if (rebuild) setState(() {});
  }

  /// The best weight for [name] in other workouts.
  double _best(String name) {
    final others = context.vault.all.where(
      (n) => n.template?.id == 'workout' && n.id != widget.node.id,
    );
    var best = 0.0;
    for (final (_, e) in exerciseHistory(others, name)) {
      if (e.weight > best) best = e.weight;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, e) in _items.indexed)
          widget.viewMode ? _viewRow(e) : _editRow(i, e),
        if (!widget.viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('exAdd'),
              icon: const Icon(Icons.add),
              label: const Text('Упражнение'),
              onPressed: () {
                final e = Exercise();
                _items.add(e);
                _commit();
                _names.ask(e.id);
              },
            ),
          ),
      ],
    );
  }

  Widget _record(Exercise e) {
    if (e.weight <= 0 || e.name.trim().isEmpty) return const SizedBox.shrink();
    final best = _best(e.name);
    // Only a real record: heavier than any earlier workout.
    if (best <= 0 || e.weight <= best) return const SizedBox.shrink();
    return Tooltip(
      message: 'Рекорд! Было ${formatWeight(best)} кг',
      child: Icon(
        Icons.emoji_events,
        key: Key('exRecord_${e.name.trim()}'),
        size: 18,
        color: const Color(0xFFFFD54F),
      ),
    );
  }

  Widget _viewRow(Exercise e) => InkWell(
    key: ValueKey('exView_${e.id}'),
    onTap: () => showExerciseHistory(context, e.name),
    child: Row(
      children: [
        Checkbox(
          value: e.done,
          onChanged: (v) {
            e.done = v ?? false;
            _commit();
          },
        ),
        Expanded(
          child: Text(
            e.name.trim().isEmpty ? '—' : e.name.trim(),
            style: TextStyle(
              fontSize: 15,
              decoration: e.done ? TextDecoration.lineThrough : null,
              color: e.done ? NColors.textDim : null,
            ),
          ),
        ),
        _record(e),
        const SizedBox(width: 6),
        Text(e.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(width: 6),
      ],
    ),
  );

  Widget _num(
    String key,
    String hint,
    String initial,
    double width,
    void Function(String) onChanged, {
    bool decimal = false,
  }) => SizedBox(
    width: width,
    child: TextFormField(
      key: Key(key),
      initialValue: initial,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(decimal ? r'[0-9.,]' : r'\d')),
      ],
      textAlign: TextAlign.center,
      decoration: InputDecoration(
        isDense: true,
        fillColor: Colors.transparent,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 12),
        contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
      ),
      onChanged: onChanged,
    ),
  );

  Widget _editRow(int i, Exercise e) => Row(
    key: ValueKey(e.id),
    children: [
      Expanded(
        child: TextFormField(
          key: Key('exName_$i'),
          initialValue: e.name,
          focusNode: _names.of(e.id),
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            isDense: true,
            fillColor: Colors.transparent,
            hintText: 'Упражнение',
          ),
          onChanged: (v) {
            e.name = v;
            _commit(rebuild: false);
          },
        ),
      ),
      _num('exSets_$i', 'подх', e.sets > 0 ? '${e.sets}' : '', 42, (v) {
        e.sets = int.tryParse(v) ?? 0;
        _commit(rebuild: false);
      }),
      Text('×', style: TextStyle(color: NColors.textDim)),
      _num('exReps_$i', 'повт', e.reps > 0 ? '${e.reps}' : '', 46, (v) {
        e.reps = int.tryParse(v) ?? 0;
        _commit(rebuild: false);
      }),
      _num(
        'exWeight_$i',
        'кг',
        e.weight > 0 ? formatWeight(e.weight) : '',
        56,
        (v) {
          e.weight = double.tryParse(v.replaceAll(',', '.')) ?? 0;
          _commit(rebuild: false);
        },
        decimal: true,
      ),
      IconButton(
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.close, size: 18),
        onPressed: () {
          _items.remove(e);
          _commit();
        },
      ),
    ],
  );
}

/// Every workout with this exercise: how the weight grew.
Future<void> showExerciseHistory(BuildContext context, String name) {
  final vault = context.vault;
  final hist = exerciseHistory(
    vault.all.where((n) => n.template?.id == 'workout' && !vault.isHidden(n)),
    name,
  );
  final best = hist.fold<double>(
    0,
    (a, h) => h.$2.weight > a ? h.$2.weight : a,
  );
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(c).size.height * .7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              name.trim(),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Text(
              best > 0
                  ? 'Лучший вес: ${formatWeight(best)} кг · раз: ${hist.length}'
                  : 'Раз: ${hist.length}',
              style: TextStyle(color: NColors.textDim),
            ),
            const SizedBox(height: 8),
            for (final (w, e) in hist.reversed)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  e.weight == best && best > 0
                      ? Icons.emoji_events
                      : Icons.fitness_center,
                  color: e.weight == best && best > 0
                      ? const Color(0xFFFFD54F)
                      : NColors.textDim,
                ),
                title: Text(e.summary.isEmpty ? '—' : e.summary),
                subtitle: Text('${showDay(workoutDay(w))} · ${w.displayTitle}'),
                onTap: () {
                  Navigator.pop(c);
                  openNode(context, w);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

/// Dated records: what was done, mileage, cost; total spent.
class LogView extends StatelessWidget {
  final Node node;
  final TemplateField field;
  final bool viewMode;
  final VoidCallback onChanged;
  const LogView({
    super.key,
    required this.node,
    required this.field,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final items = logOf(node, field.key);
    final total = items.fold<int>(0, (a, e) => a + e.cost);
    void save() {
      if (items.isEmpty) {
        node.data.remove(field.key);
      } else {
        node.data[field.key] = items.map((e) => e.toJson()).toList();
      }
      onChanged();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in items)
          InkWell(
            key: ValueKey(e.id),
            onTap: viewMode
                ? null
                : () async {
                    final r = await _editEntry(context, e);
                    if (r == null) return;
                    if (r == _delete) {
                      items.remove(e);
                    }
                    save();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.text.isEmpty ? '—' : e.text),
                        Text(
                          [
                            if (parseDay(e.day) case final d?) showDay(d),
                            if (e.mileage > 0) '${groupDigits(e.mileage)} км',
                          ].join(' · '),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (e.cost > 0)
                    Text(
                      '${groupDigits(e.cost)} ₸',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        if (total > 0)
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Всего: ${groupDigits(total)} ₸',
              key: const Key('logTotal'),
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        if (!viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('logAdd'),
              icon: const Icon(Icons.add),
              label: const Text('Запись'),
              onPressed: () async {
                final e = LogEntry(
                  day: storeDay(DateTime.now()),
                  mileage: int.tryParse(node.str('mileage')) ?? 0,
                );
                final r = await _editEntry(context, e);
                if (r == null || r == _delete) return;
                items.add(e);
                save();
              },
            ),
          ),
      ],
    );
  }

  static const _delete = 'delete';

  Future<String?> _editEntry(BuildContext context, LogEntry e) async {
    final text = TextEditingController(text: e.text);
    final km = TextEditingController(text: e.mileage > 0 ? '${e.mileage}' : '');
    final cost = TextEditingController(text: e.cost > 0 ? '${e.cost}' : '');
    var day = parseDay(e.day) ?? DateTime.now();
    final r = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => KeepTyped(
          entered: () => '${text.text}|${km.text}|${cost.text}|$day',
          onSave: () => Navigator.pop(c, 'save'),
          texts: () => [text.text, km.text, cost.text],
          child: AlertDialog(
            title: const Text('Запись'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const Key('logText'),
                    controller: text,
                    autofocus: e.text.isEmpty,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Что сделано',
                      hintText: 'Замена масла и фильтров',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event),
                    label: Text(showDay(day)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: c,
                        initialDate: day,
                        firstDate: DateTime(1990),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) set(() => day = d);
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('logKm'),
                          controller: km,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Пробег',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('logCost'),
                          controller: cost,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Стоимость',
                            suffixText: '₸',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              if (e.text.isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.pop(c, _delete),
                  child: const Text(
                    'УДАЛИТЬ',
                    style: TextStyle(color: NColors.danger),
                  ),
                ),
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('ОТМЕНА'),
              ),
              TextButton(
                key: const Key('logSave'),
                onPressed: () => Navigator.pop(c, 'save'),
                child: const Text('ГОТОВО'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == 'save') {
      e
        ..text = text.text.trim()
        ..day = storeDay(day)
        ..mileage = int.tryParse(km.text) ?? 0
        ..cost = int.tryParse(cost.text) ?? 0;
    }
    return r;
  }
}

// ------------------------------------------------------------------ wifi

/// Black-on-white QR code.
class QrView extends StatelessWidget {
  final String data;
  final double size;
  const QrView({super.key, required this.data, this.size = 220});

  @override
  Widget build(BuildContext context) {
    final img = QrImage(
      QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(14),
      child: CustomPaint(size: Size.square(size), painter: _QrPainter(img)),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage img;
  _QrPainter(this.img);

  @override
  void paint(Canvas canvas, Size size) {
    final n = img.moduleCount;
    final cell = size.width / n;
    final p = Paint()..color = Colors.black;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (img.isDark(r, c)) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + .5, cell + .5),
            p,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.img != img;
}

/// "Показать QR": guests scan it with the camera and connect.
class WifiActions extends StatelessWidget {
  final Node node;
  const WifiActions({super.key, required this.node});

  String get _qr => wifiQr(
    ssid: node.str('ssid'),
    password: node.str('password'),
    security: node.str('security'),
  );

  @override
  Widget build(BuildContext context) {
    if (node.str('ssid').isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FilledButton.tonalIcon(
        key: const Key('wifiQr'),
        icon: const Icon(Icons.qr_code_2),
        label: const Text('Показать QR для подключения'),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(node.str('ssid'), textAlign: TextAlign.center),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                QrView(key: const Key('wifiQrCode'), data: _qr),
                const SizedBox(height: 10),
                Text(
                  'Наведите камеру другого телефона — он подключится сам',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('ЗАКРЫТЬ'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- car/place

/// Oil change countdown and deadlines at the top of a car.
class CarSummary extends StatelessWidget {
  final Node node;
  const CarSummary({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final left = oilLeft(node);
    final now = DateTime.now();
    final lines = <(IconData, String, Color)>[
      if (left != null)
        (
          Icons.oil_barrel,
          left > 0
              ? 'Масло: через ${groupDigits(left)} км'
              : 'Масло: пора менять (${groupDigits(-left)} км сверх)',
          left <= 0
              ? NColors.danger
              : left <= 1000
              ? _dueSoon
              : NColors.textDim,
        ),
      for (final d in deadlinesOf(node))
        (
          Icons.event,
          '${d.field.label} ${showDay(d.day)} — ${daysLeftLabel(d.day, now)}',
          dueColor(dueState(d, now)),
        ),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('carSummary'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (icon, text, color) in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        color: color == NColors.textDim ? null : color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Open the address in maps / call.
class PlaceActions extends StatelessWidget {
  final Node node;
  const PlaceActions({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final address = node.str('address');
    final phone = node.str('phone');
    if (address.isEmpty && phone.isEmpty) return const SizedBox.shrink();
    final services = context.services;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 8,
        children: [
          if (address.isNotEmpty)
            FilledButton.tonalIcon(
              key: const Key('placeMap'),
              icon: const Icon(Icons.map),
              label: const Text('На карте'),
              onPressed: () => services.openUrl(
                'geo:0,0?q=${Uri.encodeComponent('${node.displayTitle}, $address')}',
              ),
            ),
          if (phone.isNotEmpty)
            FilledButton.tonalIcon(
              key: const Key('placeCall'),
              icon: const Icon(Icons.call),
              label: const Text('Позвонить'),
              onPressed: () => services.openUrl(
                'tel:${phone.replaceAll(RegExp(r'[^\d+]'), '')}',
              ),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ lore

/// A strip of notes with an add button (technique owners, residents…).
class NodeStrip extends StatelessWidget {
  final String label;
  final List<Node> nodes;
  final Map<String, String> notes;
  final List<Widget> actions;
  const NodeStrip({
    super.key,
    required this.label,
    required this.nodes,
    this.notes = const {},
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$label (${nodes.length})',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          if (nodes.isNotEmpty)
            SizedBox(
              height: 112,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final m in nodes)
                    SizedBox(
                      width: 84,
                      child: InkWell(
                        onTap: () => openNode(context, m),
                        child: Column(
                          children: [
                            Expanded(
                              child: FittedBox(
                                child: CoverIcon(node: m, vault: vault),
                              ),
                            ),
                            Text(
                              m.displayTitle,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (notes[m.id] case final note?)
                              Text(
                                note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: NColors.textDim,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (actions.isNotEmpty) Wrap(spacing: 4, children: actions),
        ],
      ),
    );
  }
}

/// Who uses a technique.
class TechniqueHub extends StatelessWidget {
  final Node node;
  final bool viewMode;
  const TechniqueHub({super.key, required this.node, required this.viewMode});

  @override
  Widget build(BuildContext context) => RelationsView(
    node: node,
    viewMode: viewMode,
    cards: true,
    onlyKinds: const {'usedBy'},
    title: 'Владельцы',
    addType: 'usedBy',
    addLabel: 'Владелец',
    addKey: const Key('addOwner'),
  );
}

/// Who lives in a location and what lies inside it.
class LocationHub extends StatelessWidget {
  final Node node;
  final bool viewMode;
  const LocationHub({super.key, required this.node, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final rels = vault
        .relationsOf(node)
        .where((r) => r.kind.id == 'resident')
        .toList();
    final inside = vault.all
        .where(
          (n) =>
              n.template?.id == 'location' &&
              n.data['partOf'] == node.id &&
              !vault.isHidden(n) &&
              !vault.isAgeOut(n),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inside.isNotEmpty) NodeStrip(label: 'Внутри', nodes: inside),
        NodeStrip(
          label: 'Кто здесь живёт',
          nodes: [for (final r in rels) r.other],
          notes: {
            for (final r in rels)
              if (r.note.isNotEmpty) r.other.id: r.note,
          },
          actions: [
            if (!viewMode)
              TextButton.icon(
                key: const Key('addResident'),
                icon: const Icon(Icons.person_add),
                label: const Text('Житель'),
                onPressed: () =>
                    addRelationFlow(context, node, type: 'resident'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Copies a field value; secrets leave the clipboard after the set time.
Future<void> copyField(
  BuildContext context,
  String value,
  String label, {
  required bool secret,
  required Duration? clearAfter,
  required String note,
}) async {
  await context.services.copy(value, clearAfter: secret ? clearAfter : null);
  if (context.mounted) {
    showSnack(
      context,
      secret && note.isNotEmpty
          ? '$label: скопировано, $note'
          : '$label: скопировано',
    );
  }
}
