/// «Страницы главы»: which do not open or are poorer than the rest; others
/// put in their place, added, thrown out, set in order.
library;

import '../../data/page_who.dart' show pageKey;
import '../who/who_pick.dart' show markPagesFor;

import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../../data/boxes.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_fix.dart';
import '../../data/page_zip.dart';
import '../../data/pdf_pages.dart' show pdfToPages;
import '../../data/phone_folder.dart' show sealed;
import '../../data/vault.dart';
import '../../editor/photo_editor_screen.dart' show editPage;
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../theme.dart';
import '../widgets/attachments_view.dart' show NotePickerDialog, formatSize;
import 'better_pages_screen.dart';
import 'page_info.dart';
import 'pick_photos.dart';
import '../widgets/gone_page.dart';
import '../widgets/move_grid.dart';
import '../widgets/media_facts.dart';

/// What was seen in chapters while the app is open: a long comic is not
/// looked through twice. By the file and its weight, so a changed one is
/// looked at anew.
final _seen = <String, List<PageFacts>>{};
String _seenKey(Chapter c) => '${c.att}:${c.size}';
List<PageFacts>? pagesSeen(Chapter c) => _seen[_seenKey(c)];
void rememberPages(Chapter c, List<PageFacts> l) => _seen[_seenKey(c)] = l;

/// True when the chapter has other pages now. [replace]: the page to put
/// another one for at once. [add]: the page to put more after at once, −1 =
/// at the end; [photos]: what to put there, asked when null. [least]: how wide
/// the pages of the comic are.
Future<bool> openPages(
  BuildContext context,
  Node n,
  Chapter c, {
  int? replace,
  int? add,
  List<PageSource>? photos,
  int least = 0,
}) async =>
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PagesScreen(
          nodeId: n.id,
          chapterId: c.id,
          replace: replace,
          add: add,
          photos: photos,
          least: least,
        ),
      ),
    ) ??
    false;

/// The pictures of [files] (pages, archives, a PDF). What is written on the
/// way is told to [made], to be thrown out after.
Future<List<(String, List<PageSource>)>> donorPages(
  PlatformServices services,
  List<File> files,
  List<File> made,
  bool Function() alive,
) async {
  final temp = await services.tempDir();
  File zip() {
    final f = File('${temp.path}/pages_${newId()}.zip');
    made.add(f);
    return f;
  }

  final out = <(File, String)>[];
  for (final f in files) {
    final name = p.basename(f.path);
    final ext = p.extension(name).toLowerCase();
    if (ext == '.pdf') {
      final z = zip();
      await pdfToPages(
        () => PdfDocument.openFile(f.path),
        z,
        temp,
        (f) => services.compressImage(f, maxSide: 12000, quality: 92),
        (_) => alive(),
      );
      out.add((z, name));
    } else if (ext == '.zip' || ext == '.cbz') {
      out.add((f, name));
    } else if (looksLikeBox(name)) {
      final z = zip();
      await (await Box.open(services, f)).toZip(z, temp);
      out.add((z, name));
    } else if (isPageName(name)) {
      out.add((f, name));
    }
  }
  return donorsIn(out);
}

/// [photos] of the notebook as pages.
List<PageSource> photoSources(Vault v, List<Attachment> photos) => [
  for (final a in photos) PageSource(a.name, () => v.readAttachment(a.id)),
];

class _Page {
  final PageSource source;

  /// Its number in the chapter as it is kept; −1 = came from elsewhere.
  final int was;
  PageFacts? facts;
  final Key key = UniqueKey();
  _Page(this.source, {this.was = -1, this.facts});
}

enum _Show { all, broken, poor }

class PagesScreen extends StatefulWidget {
  final String nodeId, chapterId;
  final int? replace, add;
  final List<PageSource>? photos;
  final int least;
  const PagesScreen({
    super.key,
    required this.nodeId,
    required this.chapterId,
    this.replace,
    this.add,
    this.photos,
    this.least = 0,
  });

  @override
  State<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<PagesScreen> {
  late final Vault _vault;
  late final PlatformServices _services;
  PageZip? _zip;
  var _pages = <_Page>[];
  final _picked = <Key>{};
  var _show = _Show.all;
  bool _started = false, _changed = false;
  String? _busy = 'Открываю…';

  final _scroll = ScrollController();

  /// Files chosen, needed until the pages are written.
  final _files = <File>[];
  final _made = <File>[];

  Node? get _node => _vault.get(widget.nodeId);
  Chapter? get _chapter => _node == null
      ? null
      : chaptersOf(_node!).where((c) => c.id == widget.chapterId).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _vault = context.vault;
    _services = context.services;
    unawaited(_open());
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final f in _files) {
      unawaited(_services.discardPicked(f).catchError((Object _) {}));
    }
    for (final f in _made) {
      unawaited(f.delete().then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }

  Future<void> _open() async {
    final c = _chapter!;
    try {
      _zip = await PageZip.open(sealed(_vault, c.att));
    } catch (_) {
      // Nothing can be read: the pages of another file can be put here.
    }
    final had = pagesSeen(c);
    final l = _zip?.pages() ?? const <ZipEntry>[];
    if (!mounted) return;
    setState(() {
      _pages = [
        for (final (i, e) in l.indexed)
          _Page(
            PageSource.of(_zip!, e),
            was: i,
            facts: had?.length == l.length ? had![i] : null,
          ),
      ];
      _busy = null;
    });
    unawaited(_look());
    if (widget.replace case final i? when i < _pages.length) {
      _picked.add(_pages[i].key);
      await _replace();
    } else if (widget.add case final i?) {
      if (widget.photos case final l?) {
        _insert(l, i < 0 ? _pages.length : i + 1);
      } else {
        if (i >= 0 && i < _pages.length) _picked.add(_pages[i].key);
        await _add();
        if (mounted) setState(_picked.clear);
      }
    }
  }

  bool _looking = false;

  /// Page by page; what came meanwhile is looked at too.
  Future<void> _look() async {
    if (_looking) return;
    _looking = true;
    while (mounted) {
      final x = _pages.where((x) => x.facts == null).firstOrNull;
      if (x == null) break;
      final f = await lookAtPage(x.source);
      if (!mounted) return;
      setState(() => x.facts = f);
    }
    _looking = false;
    final c = mounted ? _chapter : null;
    if (c != null && !_changed) {
      rememberPages(c, [for (final x in _pages) x.facts!]);
    }
  }

  PageNorm get _norm =>
      PageNorm.of([for (final x in _pages) x.facts], least: widget.least);

  void _change(void Function() f) {
    setState(() {
      f();
      _changed = true;
    });
    unawaited(_look());
  }

  List<_Page> get _chosen => [
    for (final x in _pages)
      if (_picked.contains(x.key)) x,
  ];

  // ---------------------------------------------------------- where from

  Future<T?> _work<T>(String line, Future<T> Function() f) async {
    setState(() => _busy = line);
    try {
      return await f();
    } on BoxException catch (e) {
      if (mounted) showSnack(context, '$e');
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Не получилось: $e', color: NColors.danger);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    return null;
  }

  /// Pages of files that were chosen; asks when several chapters are there.
  Future<(String, List<PageSource>)?> _ask(String title) async {
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(title)),
              for (final (k, icon, label, sub) in [
                (
                  'photos',
                  Icons.photo_library_outlined,
                  'Фото и GIF из галереи',
                  '',
                ),
                (
                  'file',
                  Icons.folder_open,
                  'Файл с телефона',
                  'картинки, архив главы (zip, cbz, rar, 7z) или PDF',
                ),
                if (photosIn(context, _node!).isNotEmpty)
                  (
                    'here',
                    Icons.collections_outlined,
                    'Фото этого комикса',
                    'те, что лежат в нём отдельно',
                  ),
                (
                  'note',
                  Icons.sticky_note_2_outlined,
                  'Фото из другой заметки',
                  '',
                ),
                if (chaptersOf(_node!).length > 1)
                  (
                    'chapter',
                    Icons.menu_book_outlined,
                    'Другая глава этого комикса',
                    '',
                  ),
              ])
                ListTile(
                  key: Key('pagesFrom_$k'),
                  leading: Icon(icon),
                  title: Text(label),
                  subtitle: sub.isEmpty ? null : Text(sub),
                  onTap: () => Navigator.pop(c, k),
                ),
            ],
          ),
        ),
      ),
    );
    if (what == null || !mounted) return null;
    if (what == 'chapter') return _fromChapter();
    if (what == 'here') return _fromNote(_node!);
    if (what == 'note') {
      final n = await showDialog<Node>(
        context: context,
        builder: (c) => NotePickerDialog(
          vault: _vault,
          exclude: widget.nodeId,
          filter: (n) => !n.isFolder && photosIn(context, n).isNotEmpty,
          hint: 'В какой заметке фото',
        ),
      );
      return n == null || !mounted ? null : _fromNote(n);
    }
    final files = what == 'photos'
        ? await _services.pickImages(compress: false)
        : await _services.pickFiles();
    _files.addAll(files);
    if (files.isEmpty || !mounted) return null;
    final got = await _work(
      'Открываю файл…',
      () => donorPages(_services, files, _made, () => mounted),
    );
    if (got == null || !mounted) return null;
    if (got.isEmpty) {
      showSnack(context, 'Страниц там не нашлось');
      return null;
    }
    if (got.length == 1) return got.single;
    return _oneOf([
      for (final d in got) (d.$1, pagesWord(d.$2.length), d),
    ], 'Там несколько глав. Какая?');
  }

  Future<T?> _oneOf<T>(List<(String, String, T)> l, String title) =>
      showDialog<T>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.only(top: 12),
          content: SizedBox(
            width: 420,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: l.length,
              itemBuilder: (_, i) => ListTile(
                key: Key('pagesOf_$i'),
                title: Text(l[i].$1),
                subtitle: Text(l[i].$2),
                onTap: () => Navigator.pop(c, l[i].$3),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ОТМЕНА'),
            ),
          ],
        ),
      );

  Future<(String, List<PageSource>)?> _fromNote(Node n) async {
    final l = await pickPhotosOf(context, n);
    return l == null || l.isEmpty
        ? null
        : (n.displayTitle, photoSources(_vault, l));
  }

  Future<(String, List<PageSource>)?> _fromChapter() async {
    final c = await _oneOf([
      for (final c in chaptersOf(_node!))
        if (c.id != widget.chapterId && !c.away)
          (c.label, '${c.pages} стр. · ${packSize(c.size)}', c),
    ], 'Из какой главы?');
    if (c == null || !mounted) return null;
    return _work('Открываю главу…', () async {
      final z = await PageZip.open(sealed(_vault, c.att));
      return (c.label, [for (final e in z.pages()) PageSource.of(z, e)]);
    });
  }

  // -------------------------------------------------------------- changes

  Future<void> _replace() async {
    final to = _chosen;
    final got = await _ask(
      to.isEmpty
          ? 'Взять страницы получше'
          : 'Чем заменить: ${pagesWord(to.length)}',
    );
    if (got == null || !mounted) return;
    final (name, from) = got;
    // A picture for a page: no need to look for the pairs.
    if (to.isNotEmpty && from.length <= to.length) {
      _change(() {
        for (final (i, s) in from.indexed) {
          _put(_pages.indexOf(to[i]), s);
        }
        _picked.clear();
      });
      showSnack(
        context,
        from.length < to.length
            ? 'Картинок ${from.length}: заменены первые из выбранных'
            : 'Заменено. Осталось сохранить',
      );
      return;
    }
    if (_pages.isEmpty) {
      _change(() => _pages = [for (final s in from) _Page(s)]);
      return;
    }
    final r = await Navigator.push<BetterPages>(
      context,
      MaterialPageRoute(
        builder: (_) => BetterPagesScreen(
          from: name,
          mine: [for (final x in _pages) x.source],
          theirs: from,
          facts: [for (final x in _pages) x.facts],
          norm: _norm,
          only: {for (final x in to) _pages.indexOf(x)},
        ),
      ),
    );
    if (r == null || !mounted) return;
    _change(() {
      if (r.whole) {
        _pages = [for (final s in from) _Page(s)];
      } else {
        r.by.forEach((i, j) => _put(i, from[j]));
      }
      _picked.clear();
      _show = _Show.all;
    });
  }

  /// The place stays that of the page that was there.
  void _put(int i, PageSource s) => _pages[i] = _Page(s, was: _pages[i].was);

  Future<void> _add() async {
    final got = await _ask('Добавить страницы');
    if (got == null || !mounted) return;
    // After the last picked page, or at the end.
    final at = _pages.lastIndexWhere((x) => _picked.contains(x.key));
    _insert(got.$2, at < 0 ? _pages.length : at + 1);
  }

  void _insert(List<PageSource> l, int at) {
    final fresh = [for (final s in l) _Page(s)];
    final i = at.clamp(0, _pages.length);
    final end = i == _pages.length;
    _change(() {
      _pages.insertAll(i, fresh);
      _picked.clear();
      _show = _Show.all;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      _scroll.jumpTo(
        end
            ? p.maxScrollExtent
            : (p.maxScrollExtent * i / _pages.length)
                  .clamp(0, p.maxScrollExtent)
                  .toDouble(),
      );
    });
    showSnack(
      context,
      'Добавлено ${end ? 'в конец' : 'после страницы $i'}: '
      '${pagesWord(l.length)}. Осталось сохранить',
      action: ToastAction('НА ДРУГОЕ МЕСТО', () async {
        if (!mounted) return;
        setState(
          () => _picked
            ..clear()
            ..addAll([for (final x in fresh) x.key]),
        );
        await _toPlace();
        if (mounted) setState(_picked.clear);
      }),
    );
  }

  void _drop() {
    if (_picked.length >= _pages.length) {
      showSnack(context, 'Хотя бы одна страница должна остаться');
      return;
    }
    final was = _pages, changed = _changed;
    final n = _picked.length;
    _change(() {
      _pages = [
        for (final x in _pages)
          if (!_picked.contains(x.key)) x,
      ];
      _picked.clear();
    });
    showSnack(
      context,
      'Убрано: ${pagesWord(n)}',
      action: ToastAction('ОТМЕНИТЬ', () {
        if (!mounted) return;
        setState(() {
          _pages = was;
          _changed = changed;
        });
      }),
    );
  }

  Future<void> _toPlace() async {
    final to = await askPlace(context, _pages.length);
    if (to == null || !mounted) return;
    final moving = _chosen;
    _change(() {
      _pages.removeWhere(moving.contains);
      _pages.insertAll((to - 1).clamp(0, _pages.length), moving);
      _picked.clear();
    });
  }

  Future<void> _info([_Page? of]) async {
    final x = of ?? _chosen.single;
    final i = _pages.indexOf(x);
    final c = _chapter!;
    await showPageInfo(
      context,
      title: 'Страница ${i + 1} из ${_pages.length}',
      name: x.source.name,
      facts: x.facts == null ? lookAtPage(x.source) : Future.value(x.facts!),
      poor: _norm.poor,
      more: chapterInfo(_node!, c),
    );
  }

  Future<void> _edit() async {
    final x = _chosen.single;
    await editPage(context, _node!, x.source, (f) async {
      // The editor throws its own file away.
      final own = await f.copy(
        '${(await _services.tempDir()).path}/page_${newId()}'
        '${p.extension(f.path)}',
      );
      _made.add(own);
      if (!mounted) return;
      _change(() {
        _put(_pages.indexOf(x), PageSource.file(own));
        _picked.clear();
      });
    });
  }

  Future<void> _view() => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => _Look(
        pages: _pages,
        at: _pages.indexOf(_chosen.single),
        norm: _norm,
        info: (x) => unawaited(_info(x)),
      ),
    ),
  );

  Future<void> _save() async {
    final n = _node, c = _chapter;
    if (n == null || c == null) return;
    var bytes = 0;
    for (final x in _pages) {
      bytes += x.facts?.bytes ?? 0;
    }
    final need = bytes * 2 + (50 << 20);
    final free = await _services.freeSpace();
    if (!mounted) return;
    if (free != null && free < need) {
      showSnack(
        context,
        'Чтобы переписать главу, нужно ${packSize(need)}, '
        'свободно ${packSize(free)}',
      );
      return;
    }
    final to = {
      for (final (i, x) in _pages.indexed)
        if (x.was >= 0) x.was: i,
    };
    final ok = await _work('Сохраняю…', () async {
      final f = File(
        '${(await _services.tempDir()).path}/pages_${newId()}.zip',
      );
      try {
        await writePages(
          f,
          [for (final x in _pages) x.source],
          rest: _zip,
          onPage: (d) {
            if (mounted && d % 5 == 0) {
              setState(() => _busy = 'Сохраняю: $d из ${_pages.length}');
            }
          },
        );
        await putPages(_vault, n, c.id, f, placeOf: (was) => _near(to, was));
      } finally {
        if (await f.exists()) await f.delete();
      }
      return true;
    });
    if (ok != true || !mounted) return;
    final vault = _vault;
    showSnack(
      context,
      'Глава сохранена. Прежние страницы пока хранятся',
      action: ToastAction('ВЕРНУТЬ', () {
        if (!vault.isDisposed) unawaited(oldPagesBack(vault, n, c.id));
      }),
    );
    Navigator.pop(context, true);
  }

  /// Where page [was] is now; when it is gone, where the one before it is.
  int _near(Map<int, int> to, int was) {
    for (var i = was; i >= 0; i--) {
      if (to[i] case final at?) return at;
    }
    return to.isEmpty ? was : 0;
  }

  Future<void> _back() async {
    final n = _node!, c = _chapter!;
    final ok = await confirm(
      context,
      'Вернуть прежние страницы?',
      message: 'Глава станет такой, какой была до первой правки.',
      ok: 'ВЕРНУТЬ',
    );
    if (!ok || !mounted) return;
    final done = await _work('Возвращаю…', () => oldPagesBack(_vault, n, c.id));
    if (done == true && mounted) Navigator.pop(context, true);
  }

  Future<void> _forget() async {
    final n = _node!;
    await askDropOldPages(context, n, {widget.chapterId});
    if (mounted) setState(() {});
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final picking = _picked.isNotEmpty;
    final norm = _norm;
    final broken = _pages.where((x) => x.facts?.broken ?? false).length;
    final poor = _pages
        .where((x) => x.facts != null && norm.poor(x.facts!).isNotEmpty)
        .length;
    final looked = _pages.where((x) => x.facts != null).length;
    final shown = [
      for (final (i, x) in _pages.indexed)
        if (switch (_show) {
          _Show.all => true,
          _Show.broken => x.facts?.broken ?? false,
          _Show.poor => x.facts != null && norm.poor(x.facts!).isNotEmpty,
        })
          (i, x),
    ];
    final n = _node, c = _chapter;
    if (n == null || c == null) return const GonePage(leave: false);
    final old = oldPagesOf(n)[c.id];
    return PopScope(
      canPop: !_changed && !picking && _busy == null,
      onPopInvokedWithResult: (done, _) async {
        if (done || _busy != null) return;
        if (picking) return setState(_picked.clear);
        if (await confirm(
              context,
              'Выйти без сохранения?',
              message: 'Страницы останутся как были.',
              ok: 'ВЫЙТИ',
            ) &&
            context.mounted) {
          Navigator.pop(context, false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: picking
              ? Text('Выбрано ${_picked.length}')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17),
                    ),
                    Text(
                      '${pagesWord(_pages.length)} · ${packSize(c.size)}',
                      style: TextStyle(fontSize: 12.5, color: NColors.textDim),
                    ),
                  ],
                ),
          actions: _busy != null
              ? null
              : [
                  if (picking)
                    IconButton(
                      key: const Key('pagesAll'),
                      tooltip: 'Выбрать все показанные',
                      icon: const Icon(Icons.select_all),
                      onPressed: () => setState(
                        () => _picked.addAll([for (final x in shown) x.$2.key]),
                      ),
                    ),
                  IconButton(
                    key: const Key('pagesAdd'),
                    tooltip: 'Добавить страницы',
                    icon: const Icon(Icons.add),
                    onPressed: _add,
                  ),
                  if (_changed && !picking)
                    TextButton(
                      key: const Key('pagesSave'),
                      onPressed: _save,
                      child: const Text('СОХРАНИТЬ'),
                    ),
                  if (old != null && !_changed && !picking)
                    PopupMenuButton<String>(
                      key: const Key('pagesMenu'),
                      onSelected: (v) =>
                          unawaited(v == 'back' ? _back() : _forget()),
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          key: Key('pagesBack'),
                          value: 'back',
                          child: Text('Вернуть прежние страницы'),
                        ),
                        PopupMenuItem(
                          key: const Key('pagesForget'),
                          value: 'forget',
                          child: Text('Убрать прежние · ${formatSize(old)}'),
                        ),
                      ],
                    ),
                ],
        ),
        body: _busy != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(_busy!),
                  ],
                ),
              )
            : Column(
                children: [
                  _head(looked, broken, poor),
                  Expanded(
                    child: _pages.isEmpty
                        ? const SizedBox.shrink()
                        : _grid(shown, norm),
                  ),
                ],
              ),
        bottomNavigationBar: _busy != null || !picking ? null : _bar(),
      ),
    );
  }

  Widget _head(int looked, int broken, int poor) {
    final bad = broken + poor;
    Widget chip(_Show s, String label, int count) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: Key('pagesShow_${s.name}'),
        label: Text('$label $count'),
        selected: _show == s,
        onSelected: (_) => setState(() => _show = s),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_pages.isEmpty)
            const Text(
              'Файл этой главы испорчен, страниц в нём не видно. '
              'Возьмите их из другого файла.',
            )
          else if (looked < _pages.length)
            Text(
              'Проверяю страницы: $looked из ${_pages.length}',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            )
          else
            Text(
              key: const Key('pagesSum'),
              bad == 0
                  ? 'Все страницы открываются, слабых нет'
                  : [
                      if (broken > 0) 'не открываются или обрезаны: $broken',
                      if (poor > 0) 'хуже остальных: $poor',
                    ].join(', '),
              style: TextStyle(
                color: bad == 0 ? NColors.textDim : null,
                fontSize: 13,
              ),
            ),
          if (_pages.isEmpty || bad > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: FilledButton.icon(
                key: const Key('pagesBetter'),
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: const Text('Взять получше из другого файла'),
                onPressed: () {
                  _picked.clear();
                  unawaited(_replace());
                },
              ),
            ),
          if (bad > 0)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip(_Show.all, 'Все', _pages.length),
                  if (broken > 0) chip(_Show.broken, 'Битые', broken),
                  if (poor > 0) chip(_Show.poor, 'Хуже', poor),
                ],
              ),
            ),
          if (_picked.isEmpty)
            TextButton.icon(
              key: const Key('pagesMore'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
              label: const Text('Добавить фото, GIF, файл'),
              onPressed: _add,
            ),
          if (_pages.isNotEmpty)
            Text(
              'Коснитесь, чтобы выбрать. Удержите и перетащите, чтобы '
              'переставить.',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Future<void> _who() async {
    final n = _node, z = _zip;
    if (n == null || z == null) return;
    final l = z.pages();
    final done = await markPagesFor(context, n, widget.chapterId, [
      for (final x in _pages)
        if (_picked.contains(x.key) && x.was >= 0 && x.was < l.length)
          (x.was, pageKey(l[x.was])),
    ]);
    if (done && mounted) setState(_picked.clear);
  }

  Widget _bar() {
    final one = _picked.length == 1;
    Widget act(String key, IconData icon, String label, VoidCallback? f) =>
        Expanded(
          child: TextButton(
            key: Key(key),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2),
            ),
            onPressed: f,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        );
    return BottomAppBar(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          act('pgLook', Icons.zoom_in, 'Открыть', one ? _view : null),
          act('pgInfo', Icons.info_outline, 'Сведения', one ? _info : null),
          act('pgEdit', Icons.edit_outlined, 'Изменить', one ? _edit : null),
          act('pgSwap', Icons.find_replace, 'Заменить', _replace),
          act('pgMove', Icons.low_priority, 'На место', _toPlace),
          act(
            'pgWho',
            Icons.face_outlined,
            'Кто здесь',
            _changed ? null : _who,
          ),
          act('pgDrop', Icons.delete_outline, 'Удалить', _drop),
        ],
      ),
    );
  }

  Widget _grid(List<(int, _Page)> shown, PageNorm norm) => GridView.builder(
    controller: _scroll,
    key: ValueKey(_show),
    padding: const EdgeInsets.all(4),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 130,
      childAspectRatio: 0.58,
    ),
    itemCount: shown.length,
    itemBuilder: (c, k) {
      final (i, x) = shown[k];
      final on = _picked.contains(x.key);
      final face = _Face(x, i + 1, on, norm);
      final tap = InkWell(
        key: Key('page_$i'),
        onTap: () =>
            setState(() => on ? _picked.remove(x.key) : _picked.add(x.key)),
        child: face,
      );
      final many = on ? _picked.length : 1;
      return MoveTile<Key>(
        key: x.key,
        item: x.key,
        gap: 8,
        together: many,
        size: const Size(100, 160),
        face: face,
        onDrop: (from, to) => _change(() {
          final by = {for (final o in _pages) o.key: o};
          _pages = [
            for (final k in movedOnto(
              [for (final o in _pages) o.key],
              _picked.contains(from) ? {..._picked} : {from},
              to,
            ))
              by[k]!,
          ];
        }),
        child: tap,
      );
    },
  );
}

/// What is said of the chapter under what is said of its page.
List<(IconData, String, String)> chapterInfo(Node n, Chapter c) {
  final a = chapterFile(n, c);
  return [
    (
      Icons.menu_book_outlined,
      'Глава',
      '${c.label} · ${pagesWord(c.pages)} · ${packSize(c.size)}',
    ),
    if (a != null)
      (
        Icons.event,
        'Добавлено',
        DateFormat('d MMM y, HH:mm', 'ru').format(a.createdAt),
      ),
  ];
}

/// Asks, then frees the room of the former pages.
Future<void> askDropOldPages(
  BuildContext context,
  Node n,
  Set<String> ids,
) async {
  final vault = context.vault;
  final bytes = [
    for (final MapEntry(:key, :value) in oldPagesOf(n).entries)
      if (ids.contains(key)) value,
  ].fold(0, (a, b) => a + b);
  final ok = await confirm(
    context,
    'Убрать прежние страницы?',
    message:
        'Освободится ${formatSize(bytes)}. Нынешние страницы останутся, '
        'но вернуть прежние будет нельзя.',
    ok: 'УБРАТЬ',
    danger: true,
  );
  if (!ok || vault.isDisposed) return;
  await dropOldPages(vault, n, ids);
  Toasts.instance.show('Освобождено ${formatSize(bytes)}');
}

class _Face extends StatelessWidget {
  final _Page page;
  final int number;
  final bool on;
  final PageNorm norm;
  const _Face(this.page, this.number, this.on, this.norm);

  @override
  Widget build(BuildContext context) {
    final f = page.facts;
    final broken = f?.broken ?? false;
    final poor = f != null && norm.poor(f).isNotEmpty;
    const warn = Color(0xFFE0A030);
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SourceThumb(page.source),
              ),
              if (broken || poor)
                Positioned(
                  left: 4,
                  top: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: broken ? NColors.danger : warn,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      broken ? 'битая' : 'хуже',
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if (on)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.accent.withValues(alpha: 0.25),
                    border: Border.all(color: context.accent, width: 3),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.check_circle, size: 32),
                ),
            ],
          ),
        ),
        Text('$number', style: const TextStyle(fontSize: 13)),
        Text(
          f == null
              ? ' '
              : [
                  if (f.measured) '${f.width}×${f.height}',
                  if (f.bytes > 0) formatSize(f.bytes),
                ].join('\n'),
          maxLines: 2,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, height: 1.15, color: NColors.textDim),
        ),
      ],
    );
  }
}

/// The pages one after another, large.
class _Look extends StatefulWidget {
  final List<_Page> pages;
  final int at;
  final PageNorm norm;
  final void Function(_Page) info;
  const _Look({
    required this.pages,
    required this.at,
    required this.norm,
    required this.info,
  });

  @override
  State<_Look> createState() => _LookState();
}

class _LookState extends State<_Look> {
  late int _at = widget.at;
  late final _ctrl = PageController(initialPage: _at);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.pages[_at].facts;
    final poor = f == null ? '' : widget.norm.poor(f);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text('Страница ${_at + 1} из ${widget.pages.length}'),
        actions: [factsButton(() => widget.info(widget.pages[_at]))],
      ),
      body: PageView.builder(
        controller: _ctrl,
        onPageChanged: (i) => setState(() => _at = i),
        itemCount: widget.pages.length,
        itemBuilder: (_, i) => SourceView(widget.pages[i].source),
      ),
      bottomNavigationBar: Material(
        color: NColors.panel,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(
              f == null
                  ? 'Смотрю…'
                  : [
                      factsLine(f),
                      if (f.broken) f.fault else if (poor.isNotEmpty) poor,
                    ].where((s) => s.isNotEmpty).join('\n'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
