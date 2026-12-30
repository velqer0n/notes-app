/// «Общие данные»: the author, the language, the tags… of many notes at
/// once, or of all that lies in a folder.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/common_data.dart';
import '../../data/day_log.dart';
import '../../data/models.dart';
import '../ages/age_mark.dart' show markAgeOfNotes;
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/toasts.dart';

/// True = something was written.
Future<bool> openCommonData(BuildContext context, List<String> ids) async =>
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CommonDataScreen(ids)),
    ) ??
    false;

class CommonDataScreen extends StatefulWidget {
  /// Notes and folders.
  final List<String> ids;
  const CommonDataScreen(this.ids, {super.key});

  @override
  State<CommonDataScreen> createState() => _CommonDataScreenState();
}

class _CommonDataScreenState extends State<CommonDataScreen> {
  final _by = {
    for (final f in commonFieldsOfAll) f.key: TextEditingController(),
  };
  final _offers = <String, List<String>>{};
  final _off = <CommonKind>{};
  var _notes = <Node>[];
  Node? _folder;
  var _replace = false;
  var _later = true;
  var _busy = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final v = context.vault;
    _notes = commonNotes(v, widget.ids);
    final only = widget.ids.length == 1 ? v.get(widget.ids.single) : null;
    if (only != null && only.isFolder) {
      _folder = only;
      // What it gives already.
      final given = givenBy(only);
      for (final MapEntry(:key, :value) in given.entries) {
        _by[key]?.text = value.join(', ');
      }
      // An author of drawings is no studio.
      if (_kinds.length > 1) _off.add(CommonKind.screen);
    }
    for (final f in commonFieldsOfAll) {
      _offers[f.key] = commonOffers(v, f);
    }
    // A folder is often called after the author: offered, not written.
    final name = _folder?.title.trim() ?? '';
    if (name.isNotEmpty) {
      _offers['author'] = [
        name,
        for (final x in _offers['author']!)
          if (x.toLowerCase() != name.toLowerCase()) x,
      ];
    }
  }

  /// The folder gives something to what comes in.
  bool get _gives => _folder != null && givenBy(_folder!).isNotEmpty;

  Set<CommonKind> get _kinds => {for (final n in _notes) CommonKind.of(n)};

  List<Node> get _live => [
    for (final n in _notes)
      if (!_off.contains(CommonKind.of(n))) n,
  ];

  @override
  void dispose() {
    for (final c in _by.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, List<String>> get _values => {
    for (final f in commonFieldsOfAll)
      if (_by[f.key]!.text.trim() case final t when t.isNotEmpty)
        f.key: f.list
            ? {
                for (final x in t.split(','))
                  if (x.trim().replaceFirst('#', '') case final s
                      when s.isNotEmpty)
                    s,
              }.toList()
            : [t],
  };

  Future<void> _save() async {
    final v = context.vault;
    final nav = Navigator.of(context);
    final values = _values, folder = _folder;
    setState(() => _busy = true);
    final notes = _live;
    final saved = v.remember([for (final n in notes) n.id]);
    final had = folder == null ? null : givenBy(folder);
    final done = await giveCommon(v, notes, values, replace: _replace);
    if (folder != null) await setGiven(v, folder, _later ? values : const {});
    final entry = logChange(v, 'Общие данные сразу у нескольких', saved);
    Toasts.instance.show(
      [
        if (done.was.isEmpty)
          folder != null && _later
              ? 'Новое здесь получит эти данные'
              : 'Менять нечего'
        else
          'Изменено: ${done.was.length}',
        if (done.kept > 0) 'своё осталось у ${done.kept}',
      ].join(', '),
      action: done.was.isEmpty
          ? null
          : ToastAction('ОТМЕНИТЬ', () async {
              await takeCommonBack(v, done);
              if (folder != null) await setGiven(v, folder, had!);
              if (entry != null) forgetChange(v, entry);
            }),
    );
    if (nav.mounted) nav.pop(true);
  }

  String _now(CommonField f, List<Node> notes) {
    final (:values, :empty, :all) = commonNow(notes, f);
    String said(String x) => f.choice?[x] ?? x;
    if (values.isEmpty) return 'сейчас пусто';
    if (values.first.$2 == all && (values.length == 1 || f.list)) {
      final same = [
        for (final (x, n) in values)
          if (n == all) said(x),
      ];
      final more = values.length - same.length;
      return 'у всех: ${same.take(4).join(', ')}'
          '${more > 0 ? ' и разное' : ''}';
    }
    return [
      '${values.length > 1 ? 'разное: ' : ''}${[for (final (x, n) in values.take(3)) '${said(x)} · $n'].join(', ')}'
          '${values.length > 3 ? '…' : ''}',
      if (empty > 0) 'пусто у $empty',
    ].join(', ');
  }

  /// Values that go on what is being typed after the last comma.
  List<String> _next(CommonField f) {
    final parts = f.list ? _by[f.key]!.text.split(',') : [_by[f.key]!.text];
    final had = {for (final x in parts) x.trim().toLowerCase()};
    final now = parts.last.trim().toLowerCase();
    final all = _offers[f.key]!;
    final open = all.any((x) => x.toLowerCase() == now) ? '' : now;
    if (!f.list && now.isNotEmpty && open.isEmpty) return const [];
    return [
      for (final x in all)
        if (!had.contains(x.toLowerCase()) && x.toLowerCase().contains(open)) x,
    ].take(8).toList();
  }

  void _put(CommonField f, String x) {
    final c = _by[f.key]!;
    var t = x;
    if (f.list) {
      final parts = c.text.split(',');
      final last = parts.last.trim().toLowerCase();
      if (!_offers[f.key]!.any((o) => o.toLowerCase() == last)) {
        parts.removeLast();
      }
      t = [
        for (final p in parts)
          if (p.trim().isNotEmpty) p.trim(),
        x,
      ].join(', ');
    }
    setState(() {
      c.value = TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: t.length),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final notes = _live, kinds = _kinds;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    final values = _values;
    final fields = [
      for (final f in commonFieldsOfAll)
        if (notes.any((n) => fieldSuits(f, n)) || _folder != null) f,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Общие данные')),
      body: ListView(
        key: const Key('commonData'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          Text(
            _folder == null
                ? 'Выбрано: ${_notes.length}. Пустые поля ничего не меняют.'
                : 'Всё в «${_folder!.displayTitle}» и вложенных папках: '
                      '${_notes.length}. Пустые поля ничего не меняют.',
            style: dim,
          ),
          if (kinds.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final k in CommonKind.values)
                  if (kinds.contains(k))
                    FilterChip(
                      key: Key('commonKind_${k.name}'),
                      label: Text(
                        '${k.label} · ${_notes.where((n) => CommonKind.of(n) == k).length}',
                      ),
                      selected: !_off.contains(k),
                      onSelected: (on) =>
                          setState(() => on ? _off.remove(k) : _off.add(k)),
                    ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: false,
                label: Text('Дописать', key: Key('commonAdd')),
              ),
              ButtonSegment(
                value: true,
                label: Text('Заменить', key: Key('commonReplace')),
              ),
            ],
            selected: {_replace},
            onSelectionChanged: (s) => setState(() => _replace = s.first),
          ),
          const SizedBox(height: 4),
          Text(
            _replace
                ? 'Прежнее в заполненных ниже полях заменится у всех'
                : 'Жанры, теги и художники добавятся к своим, остальное '
                      'впишется только там, где пусто',
            style: dim,
          ),
          for (final f in fields) ...[
            const SizedBox(height: 14),
            if (f.choice case final choice?) ...[
              Text(f.label),
              Text(_now(f, notes), style: dim),
              Wrap(
                spacing: 6,
                children: [
                  for (final MapEntry(:key, :value) in choice.entries)
                    ChoiceChip(
                      key: Key('common_${f.key}_$key'),
                      label: Text(value),
                      selected: _by[f.key]!.text == key,
                      onSelected: (on) =>
                          setState(() => _by[f.key]!.text = on ? key : ''),
                    ),
                ],
              ),
            ] else ...[
              TextField(
                key: Key('common_${f.key}'),
                controller: _by[f.key],
                keyboardType: f.key == 'year' ? TextInputType.number : null,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: f.label,
                  helperText: _now(f, notes),
                  helperMaxLines: 2,
                  suffixIcon: _by[f.key]!.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() => _by[f.key]!.clear()),
                        ),
                ),
              ),
              if (_next(f) case final l when l.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      for (final x in l)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            key: Key('common_${f.key}_$x'),
                            label: Text(x),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _put(f, x),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ],
          const SizedBox(height: 10),
          ListTile(
            key: const Key('commonAge'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.eighteen_up_rating_outlined),
            title: const Text('Возраст'),
            subtitle: const Text('Обычное, 16+ или 18+. Ставится сразу'),
            onTap: notes.isEmpty
                ? null
                : () => unawaited(
                    markAgeOfNotes(
                      context,
                      _folder != null && _off.isEmpty ? [_folder!] : notes,
                    ),
                  ),
          ),
          if (_folder != null)
            CheckboxListTile(
              key: const Key('commonLater'),
              contentPadding: EdgeInsets.zero,
              value: _later,
              title: const Text('И комиксам, которые добавлю сюда потом'),
              onChanged: (x) => setState(() => _later = x ?? false),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            12 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FilledButton(
            key: const Key('commonSave'),
            onPressed: _busy || values.isEmpty && !_gives ? null : _save,
            child: Text(
              values.isEmpty
                  ? _gives
                        ? 'Больше не давать новым'
                        : 'Заполните хотя бы одно поле'
                  : 'Записать: ${notes.length}',
            ),
          ),
        ),
      ),
    );
  }
}
