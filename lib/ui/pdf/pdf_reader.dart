/// Reading a PDF of the vault inside the app.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../data/day_log.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/pdf_pages.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../ocr.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart';
import 'pdf_comic.dart';
import 'pdf_pages_screen.dart';
import 'sign_screen.dart';

Future<void> openPdf(BuildContext context, Node node, Attachment a) {
  addRecent(context.vault, node, file: a.id);
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => PdfReader(nodeId: node.id, attachmentId: a.id),
    ),
  );
}

/// The password of a file that has one; [again] when the last did not fit.
Future<String?> askPdfPassword(BuildContext context, {bool again = false}) =>
    promptText(
      context,
      'Файл под паролем',
      hint: 'Пароль этого PDF',
      obscure: true,
      required: true,
      ok: 'ОТКРЫТЬ',
      error: again ? 'Пароль не подошёл' : null,
    );

/// Pages of one width right after another. Each goes a hair under the next
/// one: between two edges what is behind would show through.
class _OneStrip extends PdfPageLayoutStrategy {
  const _OneStrip();

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final wide = context.pages.fold(1.0, (w, p) => math.max(w, p.width));
    final at = <Rect>[];
    var y = 0.0;
    for (final p in context.pages) {
      final h = p.height * wide / p.width;
      at.add(Rect.fromLTWH(0, y, wide, h));
      y += h - 0.5;
    }
    return PdfPageLayout(
      pageLayouts: at,
      documentSize: Size(wide, y + 0.5),
      margin: 0,
    );
  }

  @override
  bool operator ==(Object other) => other is _OneStrip;
  @override
  int get hashCode => 1;
}

class PdfReader extends StatefulWidget {
  final String nodeId, attachmentId;
  const PdfReader({
    super.key,
    required this.nodeId,
    required this.attachmentId,
  });

  @override
  State<PdfReader> createState() => PdfReaderState();
}

class PdfReaderState extends State<PdfReader> {
  final _view = PdfViewerController();
  late final Vault _vault;
  PdfTextSearcher? _search;
  final _words = TextEditingController();
  Timer? _save, _typed;
  PdfDocument? _doc;
  Object? _error;
  PdfPlace _place = const PdfPlace();

  /// The pages are laid out: there is where to go.
  bool _ready = false;
  bool _bars = true, _started = false, _gaveUp = false, _asked = false;

  /// The file looks like a strip cut into pages.
  bool _strip = false;
  bool get _joined => _place.joined ?? _strip;

  Node? get _node => _vault.get(widget.nodeId);
  Attachment? get _file =>
      _node?.attachments.where((a) => a.id == widget.attachmentId).firstOrNull;
  int get page => _place.page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _vault = context.vault;
    final n = _node;
    if (n != null) _place = PdfPlace.read(n, widget.attachmentId);
    unawaited(_open());
  }

  Future<void> _open() async {
    final a = _file;
    if (a == null) return;
    PdfDocument? doc;
    try {
      await preparePdf(await context.services.tempDir());
      doc = await openVaultPdf(
        _vault,
        a,
        password: () async {
          if (!mounted) return null;
          final p = await askPdfPassword(context, again: _asked);
          _asked = true;
          _gaveUp = p == null;
          return p;
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = e);
      return;
    }
    if (!mounted) {
      await doc.dispose();
      return;
    }
    final of = doc.pages.length;
    final strip = _place.joined == null && await isStripPdf(doc);
    if (!mounted) {
      await doc.dispose();
      return;
    }
    setState(() {
      _strip = strip;
      _doc = doc;
      _place = _place.copyWith(page: _place.page.clamp(1, of), of: of);
    });
    _remember();
  }

  /// Written a little later: pages fly by when leafing.
  void _remember() {
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 600), _write);
  }

  void _write() {
    _save?.cancel();
    _save = null;
    final n = _node;
    if (n == null || _file == null) return;
    _place.write(n, widget.attachmentId);
    unawaited(_vault.save(n, touch: false));
  }

  @override
  void dispose() {
    if (_save?.isActive ?? false) scheduleMicrotask(_write);
    _typed?.cancel();
    _search?.dispose();
    _words.dispose();
    // The viewer lets the file go together with itself.
    SealedSource.forget();
    super.dispose();
  }

  void _mark() {
    final p = _place.page;
    final has = _place.marks.contains(p);
    setState(
      () => _place = _place.copyWith(
        marks: has
            ? [
                for (final x in _place.marks)
                  if (x != p) x,
              ]
            : ([..._place.marks, p]..sort()),
      ),
    );
    _write();
    showSnack(context, has ? 'Закладка убрана' : 'Закладка: страница $p');
  }

  Future<void> _contents() async {
    final doc = _doc;
    if (doc == null) return;
    List<PdfOutlineNode> outline;
    try {
      outline = await doc.loadOutline();
    } catch (_) {
      outline = const [];
    }
    if (!mounted) return;
    Widget part(BuildContext c, PdfOutlineNode o, int deep) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.only(left: 16 + 16.0 * deep, right: 16),
      title: Text(o.title),
      trailing: o.dest == null ? null : Text('${o.dest!.pageNumber}'),
      onTap: o.dest == null ? null : () => Navigator.pop(c, o.dest!.pageNumber),
    );
    Iterable<Widget> parts(
      BuildContext c,
      List<PdfOutlineNode> list, [
      int deep = 0,
    ]) sync* {
      for (final o in list) {
        yield part(c, o, deep);
        yield* parts(c, o.children, deep + 1);
      }
    }

    final to = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Закладки')),
              if (_place.marks.isEmpty)
                const ListTile(
                  dense: true,
                  title: Text('Пока нет: значок закладки вверху'),
                ),
              for (final p in _place.marks)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.bookmark),
                  title: Text('Страница $p'),
                  onTap: () => Navigator.pop(c, p),
                ),
              if (outline.isNotEmpty) ...[
                const Divider(),
                const ListTile(title: Text('Содержание')),
                ...parts(c, outline),
              ],
            ],
          ),
        ),
      ),
    );
    if (to != null) await goTo(to);
  }

  Future<void> goTo(int p) async {
    if (_ready) await _view.goToPage(pageNumber: p);
  }

  Future<void> _ask() async {
    final t = await promptText(
      context,
      'На страницу',
      hint: '1–${_place.of}',
      keyboard: TextInputType.number,
      ok: 'ПЕРЕЙТИ',
    );
    final p = int.tryParse(t?.trim() ?? '');
    if (p != null) await goTo(p.clamp(1, _place.of));
  }

  /// The words of the page: its own, or recognised when it is a picture.
  Future<void> _text() async {
    final node = _node, doc = _doc;
    if (node == null || doc == null) return;
    final p = doc.pages[_place.page - 1];
    final own = (await p.loadText())?.fullText.trim() ?? '';
    if (!mounted) return;
    if (own.isNotEmpty) {
      final t = await showFoundText(context, own, none: '');
      if (t == null || t.isEmpty || !mounted) return;
      await appendToNote(context, node, t);
      if (mounted) showSnack(context, 'Текст добавлен в заметку');
      return;
    }
    final dir = await context.services.tempDir();
    final f = File(
      '${dir.path}/page_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    try {
      await pagePicture(p, f);
      if (mounted) await ocrFile(context, node, f);
    } catch (e) {
      if (mounted) showSnack(context, 'Не получилось: $e');
    } finally {
      if (await f.exists()) await f.delete();
    }
  }

  Future<void> _pages() async {
    final n = _node, a = _file;
    if (n == null || a == null) return;
    _write();
    final changed = await editPdfPages(context, n, a);
    if (!changed || !mounted) return;
    // The same file with other pages: opened anew.
    setState(() {
      _doc = null;
      _ready = false;
      _search?.dispose();
      _search = null;
    });
    SealedSource.forget();
    await _open();
  }

  void _find(String t) {
    _typed?.cancel();
    _typed = Timer(const Duration(milliseconds: 300), () {
      if (t.trim().isEmpty) {
        _search?.resetTextSearch();
      } else {
        _from = _place.page;
        _search?.startTextSearch(
          t.trim(),
          caseInsensitive: true,
          goToFirstMatch: false,
        );
      }
    });
  }

  void _closeSearch() {
    _typed?.cancel();
    _from = null;
    _search?.removeListener(_found);
    _search?.dispose();
    _words.clear();
    setState(() => _search = null);
    _view.invalidate();
  }

  /// The page the search began at: its first find is the nearest one on.
  int? _from;

  void _found() {
    final s = _search, from = _from;
    if (s != null && from != null && s.matches.isNotEmpty) {
      final i = s.matches.indexWhere((m) => m.pageNumber >= from);
      if (i >= 0 || !s.isSearching) {
        _from = null;
        unawaited(s.goToMatchOfIndex(i < 0 ? 0 : i));
      }
    }
    if (mounted) setState(() {});
  }

  PreferredSizeWidget _searchBar(PdfTextSearcher s) => AppBar(
    leading: IconButton(
      key: const Key('pdfSearchClose'),
      icon: const Icon(Icons.close),
      onPressed: _closeSearch,
    ),
    title: TextField(
      key: const Key('pdfWords'),
      controller: _words,
      autofocus: true,
      decoration: const InputDecoration(
        hintText: 'Найти в файле',
        border: InputBorder.none,
      ),
      onChanged: _find,
    ),
    actions: [
      if (_words.text.trim().isNotEmpty)
        Center(
          child: Text(
            s.matches.isEmpty
                ? (s.isSearching ? '…' : 'нет')
                : '${(s.currentIndex ?? 0) + 1}/${s.matches.length}',
          ),
        ),
      IconButton(
        tooltip: 'Выше',
        icon: const Icon(Icons.keyboard_arrow_up),
        onPressed: s.hasMatches ? s.goToPrevMatch : null,
      ),
      IconButton(
        key: const Key('pdfNext'),
        tooltip: 'Ниже',
        icon: const Icon(Icons.keyboard_arrow_down),
        onPressed: s.hasMatches ? s.goToNextMatch : null,
      ),
    ],
  );

  PreferredSizeWidget _bar(Attachment a) => AppBar(
    title: Text(a.name, overflow: TextOverflow.ellipsis),
    actions: [
      if (_doc != null) ...[
        IconButton(
          key: const Key('pdfSearch'),
          tooltip: 'Найти',
          icon: const Icon(Icons.search),
          onPressed: () => setState(
            () => _search = PdfTextSearcher(_view)..addListener(_found),
          ),
        ),
        IconButton(
          key: const Key('pdfMark'),
          tooltip: 'Закладка',
          icon: Icon(
            _place.marks.contains(_place.page)
                ? Icons.bookmark
                : Icons.bookmark_border,
          ),
          onPressed: _mark,
        ),
      ],
      PopupMenuButton<String>(
        key: const Key('pdfMenu'),
        onSelected: (v) async {
          switch (v) {
            case 'contents':
              await _contents();
            case 'text':
              await _text();
            case 'comic':
              await readPdfAsComic(context, _node!, a);
            case 'sign':
              await signPaper(context, _node!, a);
            case 'mark':
              await markPaper(context, _node!, a);
            case 'pages':
              await _pages();
            case 'dark':
              setState(() => _place = _place.copyWith(dark: !_place.dark));
              _write();
            case 'joined':
              setState(() => _place = _place.copyWith(joined: !_joined));
              _write();
            case 'share':
              await shareAttachment(context, a);
            case 'download':
              await downloadAttachments(context, [a]);
            case 'other':
              await openOther(context, a);
          }
        },
        itemBuilder: (_) => [
          if (_doc != null) ...[
            const PopupMenuItem(
              value: 'contents',
              child: Text('Закладки и содержание'),
            ),
            const PopupMenuItem(
              value: 'comic',
              child: Text('Читать как комикс или мангу'),
            ),
            const PopupMenuItem(
              value: 'sign',
              child: Text('Поставить подпись'),
            ),
            const PopupMenuItem(
              value: 'mark',
              child: Text('Водяной знак на копию'),
            ),
            const PopupMenuItem(value: 'text', child: Text('Текст страницы')),
            const PopupMenuItem(
              value: 'pages',
              child: Text('Страницы: порядок, удалить, добавить'),
            ),
            CheckedPopupMenuItem(
              value: 'dark',
              checked: _place.dark,
              child: const Text('Тёмные страницы'),
            ),
            CheckedPopupMenuItem(
              value: 'joined',
              checked: _joined,
              child: const Text('Страницы вплотную'),
            ),
          ],
          const PopupMenuItem(value: 'share', child: Text('Поделиться')),
          const PopupMenuItem(
            value: 'download',
            child: Text('Скачать на телефон'),
          ),
          const PopupMenuItem(
            value: 'other',
            child: Text('Открыть в другом приложении'),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final a = _file;
    if (a == null) return Scaffold(appBar: AppBar());
    final doc = _doc, s = _search;
    final bars = _bars || s != null;
    return Scaffold(
      appBar: !bars ? null : (s == null ? _bar(a) : _searchBar(s)),
      backgroundColor: _place.dark ? Colors.black : null,
      body: SafeArea(
        child: _error != null
            ? _failed(a)
            : doc == null
            ? const Center(child: CircularProgressIndicator())
            // Left loose, the viewer shrinks to nothing.
            : SizedBox.expand(
                child: PdfViewer(
                  PdfDocumentRefDirect(doc),
                  key: ValueKey(doc.sourceName),
                  controller: _view,
                  initialPageNumber: _place.page,
                  params: PdfViewerParams(
                    backgroundColor: _place.dark ? Colors.black : NColors.panel,
                    // Pages of a chapter go on one into another; sheets of
                    // a document keep a line between.
                    layoutStrategy: _joined
                        ? const _OneStrip()
                        : const SequentialPagesLayout(),
                    pageDropShadow: _joined
                        ? null
                        : const PdfViewerParams().pageDropShadow,
                    darkMode: _place.dark ? const PdfDarkModeSettings() : null,
                    onViewerReady: (_, _) => _ready = true,
                    onPageChanged: (p) {
                      if (p == null || p == _place.page || !mounted) return;
                      setState(() => _place = _place.copyWith(page: p));
                      _remember();
                    },
                    onGeneralTap: (_, _, d) {
                      if (d.type != PdfViewerGeneralTapType.tap) return false;
                      if (_search == null) setState(() => _bars = !_bars);
                      return false;
                    },
                    pagePaintCallbacks: [?s?.pageTextMatchPaintCallback],
                  ),
                ),
              ),
      ),
      bottomNavigationBar: doc == null || !_bars || s != null
          ? null
          // A slider takes all the height it is given.
          : SafeArea(
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Expanded(
                      child: _place.of < 2
                          ? const SizedBox(height: 40)
                          : Slider(
                              key: const Key('pdfSlider'),
                              min: 1,
                              max: _place.of.toDouble(),
                              value: _place.page.clamp(1, _place.of).toDouble(),
                              onChanged: (v) {
                                final p = v.round();
                                if (p == _place.page) return;
                                setState(
                                  () => _place = _place.copyWith(page: p),
                                );
                                if (_ready) {
                                  _view.goToPage(
                                    pageNumber: p,
                                    duration: Duration.zero,
                                  );
                                }
                                _remember();
                              },
                            ),
                    ),
                    TextButton(
                      key: const Key('pdfPage'),
                      onPressed: _ask,
                      child: Text('${_place.page} из ${_place.of}'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _failed(Attachment a) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _gaveUp
                ? 'Файл под паролем'
                : 'Файл не открылся: возможно, он повреждён.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () {
              setState(() {
                _error = null;
                _asked = false;
              });
              unawaited(_open());
            },
            child: const Text('ЕЩЁ РАЗ'),
          ),
          TextButton(
            onPressed: () => openOther(context, a),
            child: const Text('ОТКРЫТЬ В ДРУГОМ ПРИЛОЖЕНИИ'),
          ),
        ],
      ),
    ),
  );
}
