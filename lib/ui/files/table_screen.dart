import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/table_file.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show decryptToTemp;

Future<void> openTable(BuildContext context, Attachment a) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => TableScreen(file: a)),
    );

/// A table of Excel or a text one: sheets, search, a row as a card.
class TableScreen extends StatefulWidget {
  final Attachment file;
  const TableScreen({super.key, required this.file});

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  List<TableSheet>? _sheets;
  String? _error;
  int _sheet = 0;
  bool _started = false;
  final _words = TextEditingController();
  bool _searching = false;

  /// Rows shown, by their numbers; null = all.
  List<int>? _found;
  List<double> _widths = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final vault = context.vault;
    try {
      final b = await vault.readAttachment(widget.file.id);
      final name = widget.file.name;
      final s = b.length < 100 << 10
          ? readTable(b, name)
          : await Isolate.run(() => readTable(b, name));
      if (mounted) {
        setState(() {
          _sheets = s;
          _measure();
        });
      }
    } on TableError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Таблица не читается');
    }
  }

  TableSheet get _now => _sheets![_sheet];

  void _measure() {
    final longest = List.filled(_now.columns, 2);
    for (final r in _now.rows.take(300)) {
      for (final (i, c) in r.indexed) {
        if (c.length > longest[i]) longest[i] = c.length;
      }
    }
    _widths = [for (final n in longest) (n * 8.5 + 20).clamp(56, 240)];
  }

  void _search(String s) {
    final w = s.trim().toLowerCase();
    setState(
      () => _found = w.isEmpty
          ? null
          : [
              for (final (i, r) in _now.rows.indexed)
                if (r.any((c) => c.toLowerCase().contains(w))) i,
            ],
    );
  }

  /// A row read as a card: a wide one does not fit the phone.
  void _card(int row) {
    final head = _now.rows.first;
    final r = _now.rows[row];
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text('Строка ${row + 1}')),
              for (final (i, v) in r.indexed)
                if (v.isNotEmpty)
                  ListTile(
                    dense: true,
                    title: Text(v, style: const TextStyle(fontSize: 16)),
                    subtitle: Text(
                      row > 0 && i < head.length && head[i].isNotEmpty
                          ? head[i]
                          : 'Столбец ${columnName(i)}',
                    ),
                    trailing: const Icon(Icons.copy, size: 18),
                    onTap: () {
                      unawaited(Clipboard.setData(ClipboardData(text: v)));
                      showSnack(context, 'Скопировано');
                    },
                  ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _other() async {
    final services = context.services;
    final f = await decryptToTemp(context, widget.file);
    final e = await services.openFile(f);
    if (e != null && mounted) {
      showSnack(context, 'Нет приложения для открытия: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _sheets;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                key: const Key('tableWords'),
                controller: _words,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Найти в таблице'),
                onChanged: _search,
              )
            : Text(widget.file.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (s != null)
            IconButton(
              key: const Key('tableSearch'),
              tooltip: 'Поиск',
              icon: Icon(_searching ? Icons.close : Icons.search),
              onPressed: () {
                _words.clear();
                setState(() {
                  _searching = !_searching;
                  _found = null;
                });
              },
            ),
          IconButton(
            tooltip: 'Открыть в другом приложении',
            icon: const Icon(Icons.open_in_new),
            onPressed: _other,
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : s == null
          ? const Center(child: CircularProgressIndicator())
          : _table(),
      bottomNavigationBar: s == null || s.length < 2
          ? null
          : SafeArea(
              child: SizedBox(
                height: 52,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final (i, x) in s.indexed)
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: ChoiceChip(
                          key: Key('tableSheet_$i'),
                          label: Text(x.name),
                          selected: i == _sheet,
                          onSelected: (_) => setState(() {
                            _sheet = i;
                            _measure();
                            _search(_words.text);
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _table() {
    final rows = _now.rows, found = _found;
    if (rows.isEmpty) return const Center(child: Text('Лист пустой'));
    final count = found?.length ?? rows.length;
    const no = 52.0;
    final width = _widths.fold(no, (a, w) => a + w);
    final line = BorderSide(color: NColors.textDim.withValues(alpha: 0.25));
    Widget cell(double w, String s, {TextStyle? style}) => Container(
      width: w,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        border: Border(right: line, bottom: line),
      ),
      child: Text(
        s.replaceAll('\n', ' '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    Widget row(int i) => InkWell(
      key: Key('tableRow_$i'),
      onTap: () => _card(i),
      child: Row(
        children: [
          cell(no, '${i + 1}', style: dim),
          for (final (k, w) in _widths.indexed)
            cell(
              w,
              rows[i].elementAtOrNull(k) ?? '',
              style: i == 0
                  ? const TextStyle(fontWeight: FontWeight.w600)
                  : null,
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (found != null || _now.cut)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              [
                if (found != null)
                  found.isEmpty ? 'Ничего не нашлось' : 'Строк: $count',
                if (_now.cut) 'показаны первые $maxTableRows строк',
              ].join(' · '),
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width < box.maxWidth ? box.maxWidth : width,
                child: Column(
                  children: [
                    Container(
                      height: 28,
                      color: NColors.panel,
                      child: Row(
                        children: [
                          cell(no, '', style: dim),
                          for (final (i, w) in _widths.indexed)
                            cell(w, columnName(i), style: dim),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        padding: EdgeInsets.zero,
                        itemExtent: 40,
                        itemCount: count,
                        itemBuilder: (_, i) => row(found?[i] ?? i),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
