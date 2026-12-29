import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../theme.dart';

/// Edits the reminder of [node]. Returns null when cancelled; a record with
/// `reminder: null` when the reminder was removed.
Future<({Reminder? reminder})?> editReminder(
  BuildContext context,
  Node node, {
  DateTime? day,
  Repeat repeat = Repeat.none,
  String text = '',
}) async {
  final cur = node.reminder;
  final now = DateTime.now();
  // Tomorrow at 10; of today, the next hour.
  final on = day ?? DateTime(now.year, now.month, now.day + 1);
  var at =
      cur?.at ??
      (DateUtils.isSameDay(on, now) && now.hour >= 10
          ? DateTime(now.year, now.month, now.day, now.hour + 1)
          : DateTime(on.year, on.month, on.day, 10));
  if (cur != null) (repeat, text) = (cur.repeat, cur.text);
  final words = TextEditingController(text: text);
  final r = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Напоминание'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('remDate'),
                      icon: const Icon(Icons.event),
                      label: Text(DateFormat('d MMM yyyy', 'ru').format(at)),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: c,
                          initialDate: at,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (d != null) {
                          set(
                            () => at = DateTime(
                              d.year,
                              d.month,
                              d.day,
                              at.hour,
                              at.minute,
                            ),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('remTime'),
                    icon: const Icon(Icons.schedule),
                    label: Text(DateFormat('HH:mm').format(at)),
                    onPressed: () async {
                      final t = await showTimePicker(
                        context: c,
                        initialTime: TimeOfDay.fromDateTime(at),
                      );
                      if (t != null) {
                        set(
                          () => at = DateTime(
                            at.year,
                            at.month,
                            at.day,
                            t.hour,
                            t.minute,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final e in repeatLabels.entries)
                    ChoiceChip(
                      key: Key('rep_${e.key.name}'),
                      label: Text(e.value),
                      selected: repeat == e.key,
                      onSelected: (_) => set(() => repeat = e.key),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('remText'),
                controller: words,
                decoration: const InputDecoration(
                  hintText: 'Текст (необязательно)',
                ),
              ),
              if (repeat == Repeat.none && !at.isAfter(DateTime.now()))
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Это время уже прошло',
                    style: TextStyle(color: NColors.danger, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (cur != null)
            TextButton(
              key: const Key('remDelete'),
              onPressed: () => Navigator.pop(c, 'delete'),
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
            key: const Key('remSave'),
            onPressed: () => Navigator.pop(c, 'save'),
            child: const Text('ГОТОВО'),
          ),
        ],
      ),
    ),
  );
  // Not disposed here: the dialog is still animating out and uses it.
  final t = words.text.trim();
  if (r == 'delete') return (reminder: null);
  if (r != 'save') return null;
  return (reminder: Reminder(at: at, repeat: repeat, text: t));
}
