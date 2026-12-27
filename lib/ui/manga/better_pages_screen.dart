/// Pages of a chapter beside the same ones of another file: which to take.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/page_fix.dart';
import '../../data/story.dart' show manyWord;
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'page_info.dart';

String pagesWord(int n) =>
    '$n ${manyWord(n, 'страница', 'страницы', 'страниц')}';

/// What was chosen: [by] number of mine → number of theirs, or all of
/// theirs instead of mine ([whole]).
typedef BetterPages = ({Map<int, int> by, bool whole});

class BetterPagesScreen extends StatefulWidget {
  final String from;
  final List<PageSource> mine, theirs;
  final List<PageFacts?> facts;
  final PageNorm? norm;

  /// Not pages of a chapter but pictures of a book: every better one is
  /// offered, wherever in the file it stands.
  final bool pictures;

  /// Asked for these; empty: for those that are bad.
  final Set<int> only;
  const BetterPagesScreen({
    super.key,
    required this.from,
    required this.mine,
    required this.theirs,
    required this.facts,
    this.norm,
    this.pictures = false,
    this.only = const {},
  });

  @override
  State<BetterPagesScreen> createState() => _BetterPagesScreenState();
}

class _BetterPagesScreenState extends State<BetterPagesScreen> {
  late final _mine = [...widget.facts];
  late final _theirs = List<PageFacts?>.filled(widget.theirs.length, null);
  List<int?>? _to;
  bool _sure = true, _all = false;
  final _on = <int>{};
  int _looked = 0;
  late final _norm = widget.norm ?? PageNorm.of(_mine);
  String _word(int n) => widget.pictures
      ? '$n ${manyWord(n, 'картинка', 'картинки', 'картинок')}'
      : pagesWord(n);

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    for (final (l, f) in [(widget.mine, _mine), (widget.theirs, _theirs)]) {
      for (var i = 0; i < l.length; i++) {
        f[i] ??= await lookAtPage(l[i]);
        if (!mounted) return;
        setState(() => _looked++);
      }
    }
    final a = [for (final f in _mine) f!.hash];
    final b = [for (final f in _theirs) f!.hash];
    final (to, sure) = widget.pictures ? likePictures(a, b) : matchPages(a, b);
    setState(() {
      _to = to;
      _sure = sure;
      for (var i = 0; i < to.length; i++) {
        if (to[i] == null) continue;
        final asked = widget.only.contains(i);
        if (widget.only.isNotEmpty
            ? asked
            : _better(i) && (widget.pictures || _bad(i))) {
          _on.add(i);
        }
      }
    });
  }

  bool _bad(int i) => _mine[i]!.broken || _norm.poor(_mine[i]!).isNotEmpty;

  bool _better(int i) {
    final a = _mine[i]!, b = _theirs[_to![i]!]!;
    if (b.broken) return false;
    if (a.broken || b.width > a.width) return true;
    return b.width == a.width && b.bytes > a.bytes;
  }

  Future<void> _compare(int i) async {
    final now = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => _Compare(
          title: '${widget.pictures ? 'Картинка' : 'Страница'} ${i + 1}',
          mine: widget.mine[i],
          mineFacts: _mine[i]!,
          theirs: widget.theirs,
          facts: _theirs,
          at: _to![i] ?? i.clamp(0, widget.theirs.length - 1),
        ),
      ),
    );
    if (now == null || !mounted) return;
    setState(() {
      _to![i] = now;
      _on.add(i);
    });
  }

  Future<void> _whole() async {
    final bad = _theirs.where((f) => f!.broken).length;
    final ok = await confirm(
      context,
      'Заменить главу целиком?',
      message:
          'Сейчас ${pagesWord(widget.mine.length)}, станет '
          '${widget.theirs.length}.'
          '${bad == 0 ? '' : ' Не открываются там: $bad.'}'
          ' Прежние страницы можно будет вернуть.',
      ok: 'ЗАМЕНИТЬ',
    );
    if (ok && mounted) {
      Navigator.pop<BetterPages>(context, (by: const {}, whole: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final to = _to;
    final all = widget.mine.length + widget.theirs.length;
    final rows = [
      if (to != null)
        for (var i = 0; i < to.length; i++)
          if (_all || widget.only.contains(i) || _bad(i) || _on.contains(i)) i,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.from, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (to != null && !widget.pictures)
            TextButton(
              key: const Key('betterWhole'),
              onPressed: _whole,
              child: const Text('ГЛАВУ ЦЕЛИКОМ'),
            ),
        ],
      ),
      body: to == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text('Сравниваю картинки: $_looked из $all'),
                ],
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    widget.pictures
                        ? _sure
                              ? 'Такие же картинки найдены по виду, '
                                    'отмечены те, что лучше ваших. '
                                    'Коснитесь пары, чтобы сравнить крупно.'
                              : 'Похожих картинок там нет. Коснитесь своей, '
                                    'чтобы выбрать пару самому.'
                        : !_sure
                        ? to.any((x) => x != null)
                              ? 'Картинки не похожи на ваши, страницы '
                                    'поставлены по номерам. Проверьте перед '
                                    'заменой.'
                              : 'Страницы там другие или нарезаны иначе. '
                                    'Можно заменить главу целиком или выбрать '
                                    'пару для страницы самому.'
                        : 'Одинаковые страницы найдены по картинке. '
                              'Коснитесь пары, чтобы сравнить крупно.',
                    style: TextStyle(
                      color: _sure ? NColors.textDim : NColors.danger,
                      fontSize: 13,
                    ),
                  ),
                ),
                SwitchListTile(
                  key: const Key('betterAll'),
                  dense: true,
                  title: Text('Показать все: ${widget.mine.length}'),
                  value: _all,
                  onChanged: (v) => setState(() => _all = v),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? Center(
                          child: Text(
                            widget.pictures
                                ? 'Лучше ваших там нет'
                                : 'Плохих страниц нет',
                          ),
                        )
                      : ListView.builder(
                          itemCount: rows.length,
                          itemExtent: 132,
                          itemBuilder: (_, k) => _row(rows[k]),
                        ),
                ),
              ],
            ),
      bottomNavigationBar: to == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  key: const Key('betterGo'),
                  onPressed: _on.isEmpty
                      ? null
                      : () => Navigator.pop<BetterPages>(context, (
                          by: {for (final i in _on) i: to[i]!},
                          whole: false,
                        )),
                  child: Text(
                    _on.isEmpty
                        ? widget.pictures
                              ? 'Отметьте картинки'
                              : 'Отметьте страницы'
                        : 'Заменить: ${_word(_on.length)}',
                  ),
                ),
              ),
            ),
    );
  }

  Widget _row(int i) {
    final j = _to![i];
    final a = _mine[i]!, b = j == null ? null : _theirs[j]!;
    final poor = _norm.poor(a);
    Widget side(PageSource s, PageFacts f, int number, {bool warn = false}) =>
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 116,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SourceThumb(s),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    '№ ${number + 1}',
                    if (f.broken) 'битая',
                    if (f.measured) '${f.width}×${f.height}',
                    if (f.bytes > 0) factsLine(PageFacts(bytes: f.bytes)),
                  ].join('\n'),
                  style: TextStyle(
                    fontSize: 12,
                    color: warn ? NColors.danger : null,
                  ),
                ),
              ),
            ],
          ),
        );
    return InkWell(
      key: Key('better_$i'),
      onTap: () => _compare(i),
      child: Row(
        children: [
          Checkbox(
            key: Key('betterOn_$i'),
            value: _on.contains(i),
            onChanged: j == null
                ? null
                : (v) => setState(() => v! ? _on.add(i) : _on.remove(i)),
          ),
          side(widget.mine[i], a, i, warn: a.broken || poor.isNotEmpty),
          Icon(Icons.arrow_forward, size: 18, color: NColors.textDim),
          const SizedBox(width: 6),
          b == null
              ? Expanded(
                  child: Text(
                    'пары нет',
                    style: TextStyle(color: NColors.textDim),
                  ),
                )
              : side(widget.theirs[j!], b, j, warn: !_better(i)),
        ],
      ),
    );
  }
}

/// Mine and theirs in turn at the same place; theirs can be another page.
class _Compare extends StatefulWidget {
  final String title;
  final PageSource mine;
  final PageFacts mineFacts;
  final List<PageSource> theirs;
  final List<PageFacts?> facts;
  final int at;
  const _Compare({
    required this.title,
    required this.mine,
    required this.mineFacts,
    required this.theirs,
    required this.facts,
    required this.at,
  });

  @override
  State<_Compare> createState() => _CompareState();
}

class _CompareState extends State<_Compare> {
  late int _at = widget.at;
  bool _new = true;

  @override
  Widget build(BuildContext context) {
    final f = _new ? widget.facts[_at]! : widget.mineFacts;
    Widget step(int by, IconData icon, String tip) => IconButton(
      key: Key(by < 0 ? 'compareBack' : 'compareOn'),
      tooltip: tip,
      icon: Icon(icon),
      onPressed: !_new || _at + by < 0 || _at + by >= widget.theirs.length
          ? null
          : () => setState(() => _at += by),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: Colors.black,
      body: SourceView(_new ? widget.theirs[_at] : widget.mine),
      bottomNavigationBar: Material(
        color: NColors.panel,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  f.broken ? f.fault : factsLine(f),
                  textAlign: TextAlign.center,
                ),
                Row(
                  children: [
                    step(-1, Icons.chevron_left, 'Предыдущая из файла'),
                    Expanded(
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          const ButtonSegment(
                            value: false,
                            label: Text('Сейчас'),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('Новая · № ${_at + 1}'),
                          ),
                        ],
                        selected: {_new},
                        onSelectionChanged: (s) =>
                            setState(() => _new = s.single),
                      ),
                    ),
                    step(1, Icons.chevron_right, 'Следующая из файла'),
                  ],
                ),
                FilledButton(
                  key: const Key('compareTake'),
                  onPressed: widget.facts[_at]!.broken
                      ? null
                      : () => Navigator.pop(context, _at),
                  child: const Text('Взять новую'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
