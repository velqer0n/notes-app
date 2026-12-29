import 'dart:async';

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../data/settings.dart';
import '../data/story.dart' show manyWord;
import '../data/trash_rules.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;
import 'widgets/quiet_builder.dart';
import 'loved.dart';
import 'ages/prove.dart';

String keepLabel(int days) => days == 0
    ? 'не удалять само'
    : 'через $days ${manyWord(days, 'день', 'дня', 'дней')}';

/// The conditions, and for a rule how long such things are kept. Null when
/// closed.
Future<(TrashFilter, int)?> editTrashFilter(
  BuildContext context,
  TrashFilter from, {
  int? days,
  Set<String>? kinds,
}) => showModalBottomSheet<(TrashFilter, int)>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _FilterSheet(from.copy(), days, kinds),
);

class _FilterSheet extends StatefulWidget {
  final TrashFilter filter;
  final int? days;
  final Set<String>? kinds;
  const _FilterSheet(this.filter, this.days, this.kinds);

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  static const _mb = 1024 * 1024;
  TrashFilter get f => widget.filter;

  static String _inMb(int b) => b == 0
      ? ''
      : (b / _mb)
            .toStringAsFixed(2)
            .replaceFirst(RegExp(r'\.?0+$'), '')
            .replaceAll('.', ',');
  static int _bytes(String s) =>
      ((double.tryParse(s.trim().replaceAll(',', '.')) ?? 0) * _mb).round();

  late final _over = TextEditingController(text: _inMb(f.over));
  late final _under = TextEditingController(text: _inMb(f.under));
  late final _older = TextEditingController(
    text: f.older == 0 ? '' : '${f.older}',
  );
  late final _words = TextEditingController(text: f.words);
  late final _days = TextEditingController(
    text: (widget.days ?? 0) == 0 ? '' : '${widget.days}',
  );
  late bool _never = widget.days == 0;

  @override
  void dispose() {
    for (final c in [_over, _under, _older, _words, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _num(String key, TextEditingController c, String label, String unit) =>
      TextField(
        key: Key(key),
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(
            RegExp(unit == 'МБ' ? '[0-9.,]' : '[0-9]'),
          ),
        ],
        decoration: InputDecoration(labelText: label, suffixText: unit),
        onChanged: (_) => setState(() {}),
      );

  Widget _quick(List<(String, String)> of, TextEditingController c) => Wrap(
    spacing: 8,
    children: [
      for (final (label, v) in of)
        ActionChip(
          visualDensity: VisualDensity.compact,
          label: Text(label),
          onPressed: () => setState(() {
            c.text = v;
            if (c == _days) _never = false;
          }),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final rule = widget.days != null;
    final days = int.tryParse(_days.text) ?? 0;
    final ready = !rule || _never || days > 0 && days <= 36500;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        12 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                rule ? 'Правило корзины' : 'Что показать',
                style: const TextStyle(fontSize: 17),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final MapEntry(:key, :value) in trashKinds.entries)
                    if (widget.kinds?.contains(key) ?? true)
                      FilterChip(
                        key: Key('tf_$key'),
                        visualDensity: VisualDensity.compact,
                        label: Text(value),
                        selected: f.kinds.contains(key),
                        onSelected: (on) => setState(
                          () => on ? f.kinds.add(key) : f.kinds.remove(key),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _num('tfOver', _over, 'Больше', 'МБ')),
                  const SizedBox(width: 12),
                  Expanded(child: _num('tfUnder', _under, 'Меньше', 'МБ')),
                ],
              ),
              const SizedBox(height: 4),
              _quick(const [
                ('> 1 МБ', '1'),
                ('> 10 МБ', '10'),
                ('> 100 МБ', '100'),
              ], _over),
              const SizedBox(height: 8),
              if (!rule) ...[
                _num('tfOlder', _older, 'Лежит в корзине дольше', 'дней'),
                const SizedBox(height: 8),
              ],
              TextField(
                key: const Key('tfWords'),
                controller: _words,
                decoration: const InputDecoration(
                  labelText: 'Слово в названии файла или заметки',
                ),
              ),
              if (rule) ...[
                const SizedBox(height: 14),
                const Text('Удалять навсегда'),
                RadioGroup<bool>(
                  groupValue: _never,
                  onChanged: (v) => setState(() => _never = v!),
                  child: Column(
                    children: [
                      RadioListTile(
                        contentPadding: EdgeInsets.zero,
                        value: false,
                        title: _num(
                          'tfDays',
                          _days,
                          'Сколько лежит в корзине',
                          'дней',
                        ),
                      ),
                      const RadioListTile(
                        key: Key('tfNever'),
                        contentPadding: EdgeInsets.zero,
                        value: true,
                        title: Text('Никогда само'),
                      ),
                    ],
                  ),
                ),
                if (!_never)
                  _quick(const [
                    ('День', '1'),
                    ('3 дня', '3'),
                    ('Неделя', '7'),
                    ('Месяц', '30'),
                  ], _days),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!rule && !f.isEmpty)
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(context, (TrashFilter(), 0)),
                      child: const Text('СБРОСИТЬ'),
                    ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('tfOk'),
                    onPressed: !ready
                        ? null
                        : () {
                            f
                              ..over = _bytes(_over.text)
                              ..under = _bytes(_under.text)
                              ..older = int.tryParse(_older.text) ?? 0
                              ..words = _words.text.trim();
                            Navigator.pop(context, (
                              f,
                              _never ? 0 : int.tryParse(_days.text) ?? days,
                            ));
                          },
                    child: Text(rule ? 'Сохранить' : 'Показать'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Above what is shown: the conditions, how much was found, and what can be
/// done with all of it at once.
class TrashFilterLine extends StatelessWidget {
  final TrashFilter filter;
  final List<Trashed> found;
  final Set<String> kinds;
  final ValueChanged<TrashFilter> onChanged;
  final Future<void> Function() onPurge;
  const TrashFilterLine({
    super.key,
    required this.filter,
    required this.found,
    required this.kinds,
    required this.onChanged,
    required this.onPurge,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = found.fold(0, (a, t) => a + t.bytes);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InputChip(
            key: const Key('trashFilterChip'),
            avatar: const Icon(Icons.filter_alt, size: 18),
            label: Text(
              '${filter.label(formatSize)} · ${found.length}, '
              '${formatSize(bytes)}',
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () async {
              final r = await editTrashFilter(context, filter, kinds: kinds);
              if (r != null) onChanged(r.$1);
            },
            onDeleted: () => onChanged(TrashFilter()),
          ),
          if (found.isNotEmpty)
            TextButton(
              key: const Key('trashPurgeFound'),
              onPressed: onPurge,
              child: Text('УДАЛИТЬ ЭТО (${found.length})'),
            ),
          TextButton(
            key: const Key('trashMakeRule'),
            onPressed: () => addTrashRule(context, filter),
            child: const Text('СДЕЛАТЬ ПРАВИЛОМ'),
          ),
        ],
      ),
    );
  }
}

/// Saves the rules; what they would remove at once is asked about first.
Future<bool> _keepRules(BuildContext context, List<TrashRule> rules) async {
  final app = context.app;
  final vault = app.vault;
  final AppSettings next = vault.settings.copyWith(
    trashRules: [for (final r in rules) r.toJson()],
  );
  final was = {
    for (final t in expired(vault)) (t.node?.id ?? t.media!.attachment.id),
  };
  final gone = [
    for (final t in expired(vault, next))
      if (!was.contains(t.node?.id ?? t.media!.attachment.id)) t,
  ];
  if (gone.isNotEmpty) {
    final ok = await confirm(
      context,
      'Удалить сейчас: ${gone.length}?',
      message:
          'Уже лежит в корзине дольше срока: '
          '${formatSize(gone.fold(0, (a, t) => a + t.bytes))}. Удалится '
          'насовсем',
      ok: 'Удалить',
      danger: true,
    );
    if (!ok) return false;
  }
  await app.updateSettings(next);
  await vault.purgeExpiredTrash();
  return true;
}

Future<void> addTrashRule(BuildContext context, TrashFilter from) async {
  final vault = context.vault;
  final r = await editTrashFilter(
    context,
    from.copy()..older = 0,
    days: from.older > 0 ? from.older : 7,
  );
  if (r == null || !context.mounted) return;
  final ok = await _keepRules(context, [
    // The new one goes first: it is what is wanted now.
    TrashRule(r.$1, r.$2),
    ...trashRules(vault.settings),
  ]);
  if (ok && context.mounted) showSnack(context, 'Правило добавлено');
}

/// The user's own terms for different things in the trash.
class TrashRulesScreen extends StatelessWidget {
  const TrashRulesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final rules = trashRules(vault.settings);
        final common = vault.settings.trashDays;
        return Scaffold(
          appBar: AppBar(title: const Text('Правила корзины')),
          floatingActionButton: FloatingActionButton(
            key: const Key('ruleAdd'),
            onPressed: () => addTrashRule(context, TrashFilter()),
            child: const Icon(Icons.add),
          ),
          body: ReorderableListView(
            padding: const EdgeInsets.only(bottom: 96),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Действует первое подходящее правило сверху, поменять порядок '
                '— удержать и перетащить. Что не подошло ни под одно — '
                '${keepLabel(common)}.',
                style: TextStyle(fontSize: 13, color: NColors.textDim),
              ),
            ),
            onReorderItem: (a, b) {
              final l = [...rules];
              l.insert(b, l.removeAt(a));
              unawaited(_keepRules(context, l));
            },
            children: [
              for (final (i, r) in rules.indexed)
                ListTile(
                  key: ValueKey('rule_$i'),
                  title: Text(r.what.label(formatSize)),
                  subtitle: Text(
                    r.days == 0
                        ? 'Не удаляется само'
                        : 'Удалять ${keepLabel(r.days)}',
                  ),
                  leading: Switch(
                    value: r.on,
                    onChanged: (on) {
                      rules[i].on = on;
                      unawaited(_keepRules(context, rules));
                    },
                  ),
                  trailing: IconButton(
                    key: Key('ruleDrop_$i'),
                    tooltip: 'Убрать правило',
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        unawaited(_keepRules(context, [...rules]..removeAt(i))),
                  ),
                  onTap: () async {
                    final e = await editTrashFilter(
                      context,
                      r.what,
                      days: r.days,
                    );
                    if (e == null || !context.mounted) return;
                    rules[i] = TrashRule(e.$1, e.$2, on: r.on);
                    await _keepRules(context, rules);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

/// What was found by the filter goes for good, after a question.
Future<void> purgeFound(BuildContext context, List<Trashed> found) async {
  final vault = context.vault;
  if (!await proveIf(context, AskAt.purge, 'Удалить навсегда') ||
      !context.mounted) {
    return;
  }
  if (!await confirmLoved(
    context,
    'Удалить навсегда: ${found.length}?',
    message: formatSize(found.fold(0, (a, t) => a + t.bytes)),
    loved: [
      ...lovedIn(vault, [for (final t in found) ?t.node], trashed: true),
      ...lovedTrash(vault, [for (final t in found) ?t.media]),
    ],
  )) {
    return;
  }
  await vault.purgeTrashed(found);
}
