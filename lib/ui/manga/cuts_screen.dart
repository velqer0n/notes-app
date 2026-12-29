/// «Похоже, здесь 12 глав»: where the chapters of one long file begin, and
/// cutting it there when the user says so.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/chapter_cuts.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../services/background_work.dart';
import '../../services/chapter_finder.dart';
import '../../services/extra_part.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../parts.dart';
import '../theme.dart';
import 'chapters_screen.dart' show chaptersWord;
import 'manga_page.dart';
import 'page_thumbs.dart';

/// [begin]: a page (from 0) the user said a chapter begins with.
Future<void> openCuts(BuildContext context, Node n, Chapter c, {int? begin}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => CutsScreen(n.id, c.id, begin: begin)),
    );

class CutsScreen extends StatefulWidget {
  final String node, chapter;
  final int? begin;
  const CutsScreen(this.node, this.chapter, {super.key, this.begin});

  @override
  State<CutsScreen> createState() => _CutsScreenState();
}

class _CutsScreenState extends State<CutsScreen> {
  ChapterFinder? _finder;
  CutsFound? _found;
  OpenChapter? _open;
  List<Cut> _cuts = [];

  /// Said by the user, so the search must not take it back: page → on.
  final _set = <int, bool>{};
  String? _wrong;
  double? _cutting;
  bool _stop = false;

  Node? get _node => context.vault.get(widget.node);
  Chapter? get _chapter => _node == null
      ? null
      : chaptersOf(_node!).where((c) => c.id == widget.chapter).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_finder != null) return;
    _finder = ChapterFinder.of(context.vault)..addListener(_changed);
    unawaited(_look());
  }

  @override
  void dispose() {
    _finder?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(_take);
  }

  void _take() {
    final f = _found;
    if (f == null) return;
    _cuts = f.cuts;
    for (final c in _cuts) {
      if (_set[c.page] case final on?) c.on = on;
    }
  }

  Future<void> _look() async {
    final v = context.vault, s = context.services;
    final n = _node, c = _chapter;
    if (n == null || c == null) return;
    try {
      final o = await OpenChapter.open(v, s, c);
      final f = await _finder!.look(n, c);
      if (!mounted) return;
      if (widget.begin case final b? when b > 0) _byHand(f, b);
      setState(() {
        _open = o;
        _found = f;
        _take();
      });
    } catch (e) {
      if (mounted) setState(() => _wrong = 'Файл не открылся: $e');
    }
  }

  void _byHand(CutsFound f, int page) {
    if (f.hand.any((c) => c.page == page)) return;
    if (f.cuts.any((c) => c.page == page)) {
      _set[page] = true;
      return;
    }
    f.hand.add(Cut(page, why: CutWhy.hand));
    _set[page] = true;
  }

  Future<void> _read() async {
    final s = context.services;
    if (!await partReady(context, ExtraPart.pages) || !mounted) return;
    unawaited(_finder!.run(s, _node!, _chapter!));
  }

  Future<void> _add() async {
    final p = await pickPage(context, _open!, title: 'С какой страницы');
    if (p == null || !mounted) return;
    setState(() {
      _byHand(_found!, p);
      _take();
    });
  }

  Future<void> _every() async {
    final t = await promptText(
      context,
      'По сколько страниц в главе',
      initial: '20',
      ok: 'РАЗМЕТИТЬ',
      required: true,
    );
    final k = int.tryParse(t?.trim() ?? '');
    if (t == null || !mounted) return;
    if (k == null || k < 2 || k >= _found!.pages) {
      showSnack(context, 'Нужно число от 2 до ${_found!.pages - 1}');
      return;
    }
    setState(() {
      for (final c in _cuts) {
        _set[c.page] = false;
      }
      _found!.hand
        ..clear()
        ..addAll(cutsEvery(_found!.pages, k));
      for (final c in _found!.hand) {
        _set[c.page] = true;
      }
      _take();
    });
  }

  Future<void> _edit(Cut c) async {
    // Left to be forgotten by themselves: the sheet still moves away.
    final no = TextEditingController(text: c.number);
    final name = TextEditingController(text: c.name);
    var page = c.page;
    final others = {
      for (final x in _cuts)
        if (x != c) x.page,
    };
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (b) => StatefulBuilder(
        builder: (b, set) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            16 + MediaQuery.viewInsetsOf(b).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (page > 0 || c.page > 0)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        key: const Key('cutBack'),
                        tooltip: 'На страницу раньше',
                        icon: const Icon(Icons.chevron_left),
                        onPressed: page <= 1 || others.contains(page - 1)
                            ? null
                            : () => set(() => page--),
                      ),
                      SizedBox(
                        width: 130,
                        height: 190,
                        child: PageThumb(_open!, page, key: ValueKey(page)),
                      ),
                      IconButton(
                        key: const Key('cutOn'),
                        tooltip: 'На страницу дальше',
                        icon: const Icon(Icons.chevron_right),
                        onPressed:
                            page + 1 >= _found!.pages ||
                                others.contains(page + 1)
                            ? null
                            : () => set(() => page++),
                      ),
                    ],
                  ),
                TextField(
                  key: const Key('cutNumber'),
                  controller: no,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Номер главы'),
                ),
                TextField(
                  key: const Key('cutName'),
                  controller: name,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Название'),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('cutSave'),
                    onPressed: () => Navigator.pop(b, true),
                    child: const Text('ГОТОВО'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final number = chapterNumber(no.text), title = name.text.trim();
    if (ok != true || !mounted) return;
    if (number == null) {
      showSnack(context, 'Номер — это число: 5 или 5.5');
      return;
    }
    setState(() {
      final f = _found!;
      _set[c.page] = false;
      f.hand.removeWhere((x) => x.page == c.page || x.page == page);
      f.hand.add(Cut(page, number: number, name: title, why: CutWhy.hand));
      _set[page] = true;
      _take();
      if (page != c.page) {
        // Where it was is not a beginning any more.
        for (final x in _cuts) {
          if (x.page == c.page) x.on = false;
        }
      }
    });
  }

  Future<void> _cut() async {
    final v = context.vault, s = context.services;
    final n = _node!, c = _chapter!;
    final parts = chaptersBy(_cuts, _found!.pages);
    if (!await confirm(
          context,
          'Разрезать на ${chaptersWord(parts.length)}?',
          message:
              'Страницы не меняются и не пропадают, отметки и место чтения '
              'останутся. Соединить обратно можно в любой момент: выделите '
              'главы и нажмите «Соединить»',
          ok: 'РАЗРЕЗАТЬ',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      _cutting = 0;
      _stop = false;
    });
    try {
      final undo = await cutChapter(
        v,
        s,
        n,
        c.id,
        parts,
        stopped: () => _stop || v.isDisposed,
        progress: (x) {
          if (mounted) setState(() => _cutting = x);
        },
      );
      if (undo == null) return;
      Toasts.instance.show(
        'Теперь здесь ${chaptersWord(parts.length)}',
        duration: const Duration(seconds: 10),
        action: ToastAction('ВЕРНУТЬ', () async {
          final now = v.get(undo.node);
          final back = now == null
              ? null
              : await joinChapters(
                  v,
                  s,
                  now,
                  undo.ids,
                  as: undo.was,
                  place: undo.place,
                );
          Toasts.instance.show(
            back == null
                ? 'Главы с тех пор изменились: соедините нужные вручную'
                : 'Снова одним файлом',
          );
        }),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Не разрезалось, всё осталось как было: $e');
      }
    } finally {
      if (mounted) setState(() => _cutting = null);
    }
  }

  String _says(int many) => many < 2
      ? 'Начала глав пока не видны'
      : 'Похоже, здесь ${chaptersWord(many)}';

  @override
  Widget build(BuildContext context) {
    final f = _found, o = _open, finder = _finder!;
    final c = _chapter;
    final mine = finder.working && finder.now == c?.att;
    final parts = f == null || _cuts.where((c) => c.on).length < 2
        ? const <({int page, int to, String number, String name, bool made})>[]
        : chaptersBy(_cuts, f.pages);
    final by = {for (final p in parts) p.page: p};
    final gone = missing(_cuts);
    return PopScope(
      canPop: _cutting == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('Разбить на главы')),
        body: _wrong != null
            ? Center(child: Text(_wrong!))
            : f == null || o == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      _says(parts.length),
                      key: const Key('cutsSays'),
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      [
                        '${c?.label ?? ''}, страниц: ${f.pages}',
                        if (gone.isNotEmpty)
                          gone.length > 8
                              ? 'Не нашёл глав: ${gone.length}'
                              : 'Не нашёл: глава ${gone.join(', ')}',
                        if (_cuts.any((c) => !c.on))
                          'Без галочки — то, в чём я не уверен',
                      ].join('. '),
                      key: const Key('cutsMore'),
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  if (mine)
                    ListTile(
                      key: const Key('cutsWorking'),
                      title: Text('Читаю: ${finder.task!.line}'),
                      subtitle: LinearProgressIndicator(
                        value: finder.task!.progress,
                      ),
                      trailing: TextButton(
                        onPressed: () =>
                            BackgroundWork.instance.stop(finder.task!),
                        child: const Text('СТОП'),
                      ),
                    )
                  else if (!f.done)
                    ListTile(
                      key: const Key('cutsRead'),
                      enabled: !finder.working && _cutting == null,
                      leading: const Icon(Icons.document_scanner_outlined),
                      title: Text(
                        f.read.isEmpty
                            ? 'Искать надписи на страницах'
                            : 'Продолжить с страницы ${f.read.length + 1}',
                      ),
                      subtitle: Text(
                        finder.working
                            ? 'Сейчас читаю другой файл'
                            : '«Глава 5», «Chapter 5», «第5話». На телефоне, '
                                  'несколько секунд на страницу',
                      ),
                      onTap: _read,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Wrap(
                      children: [
                        TextButton.icon(
                          key: const Key('cutsAdd'),
                          onPressed: _cutting == null ? _add : null,
                          icon: const Icon(Icons.add),
                          label: const Text('НАЧАЛО ГЛАВЫ'),
                        ),
                        TextButton.icon(
                          key: const Key('cutsEvery'),
                          onPressed: _cutting == null ? _every : null,
                          icon: const Icon(Icons.straighten),
                          label: const Text('ПОРОВНУ'),
                        ),
                      ],
                    ),
                  ),
                  for (final x in _cuts)
                    InkWell(
                      key: Key('cut_${x.page}'),
                      onTap: _cutting == null ? () => _edit(x) : null,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 58,
                              height: 82,
                              child: PageThumb(o, x.page),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    [
                                      if (by[x.page] case final p?)
                                        'Глава ${p.number}'
                                      else if (x.number.isNotEmpty)
                                        'Глава ${x.number}?'
                                      else
                                        'Начало главы?',
                                      if (x.name.isNotEmpty) x.name,
                                    ].join(' · '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: x.on ? null : NColors.textDim,
                                    ),
                                  ),
                                  Text(
                                    [
                                      if (by[x.page] case final p?)
                                        'Стр. ${p.page + 1}–${p.to}'
                                      else
                                        'С ${x.page + 1}-й страницы',
                                      x.why.said,
                                      if (by[x.page]?.made ?? false)
                                        'номер подставлен по порядку',
                                    ].join(', '),
                                    style: TextStyle(
                                      color: NColors.textDim,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Checkbox(
                              key: Key('cutTick_${x.page}'),
                              value: x.on || x.page == 0,
                              onChanged: x.page == 0 || _cutting != null
                                  ? null
                                  : (on) => setState(() {
                                      _set[x.page] = on!;
                                      x.on = on;
                                    }),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: parts.length < 2 && _cutting == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _cutting != null
                      ? Row(
                          children: [
                            Expanded(
                              child: LinearProgressIndicator(value: _cutting),
                            ),
                            TextButton(
                              onPressed: () => _stop = true,
                              child: const Text('СТОП'),
                            ),
                          ],
                        )
                      : FilledButton.icon(
                          key: const Key('cutsGo'),
                          onPressed: mine ? null : _cut,
                          icon: const Icon(Icons.content_cut),
                          label: Text(
                            'Разрезать на ${chaptersWord(parts.length)}',
                          ),
                        ),
                ),
              ),
      ),
    );
  }
}

/// A small picture of one page.
class PageThumb extends StatefulWidget {
  final OpenChapter chapter;
  final int page;
  const PageThumb(this.chapter, this.page, {super.key});

  @override
  State<PageThumb> createState() => _PageThumbState();
}

class _PageThumbState extends State<PageThumb> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PageThumb old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page || old.chapter != widget.chapter) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final p = widget.page;
    try {
      final i = await widget.chapter.thumb(p, () => mounted);
      if (mounted && p == widget.page) setState(() => _image = i);
    } catch (_) {
      // The place stays empty.
    }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: ColoredBox(
      color: Colors.black26,
      child: _image == null
          ? const SizedBox.expand()
          : RawImage(
              image: _image,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
    ),
  );
}
