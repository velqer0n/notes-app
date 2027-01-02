/// Which of the files found on a page to take.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/phone_folder.dart' show titleFor;
import '../../data/web_about.dart' show comicNameOf;
import '../../data/web_chapters.dart';
import '../../data/web_files.dart';
import '../../services/pc_link.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import '../widgets/slide_pick.dart';
import 'web_download.dart' show WebAsker;
import 'web_files_load.dart';
import 'web_where.dart';

class WebFilesScreen extends StatefulWidget {
  final List<WebFile> files;
  final String address, title;
  final WebAsker asker;
  final Node? node;
  final String? parentId;

  /// The pages are chapters first of all: what the links call them.
  final bool chapters;

  /// Ticked the last time, and told of each change.
  final Map<String, bool> marks;
  final void Function(Map<String, bool> marks)? onMarks;

  /// Pops with `true` when something goes on in the background, with a list
  /// of chapters to go through or of buttons to touch.
  const WebFilesScreen({
    super.key,
    required this.files,
    required this.address,
    required this.title,
    required this.asker,
    this.node,
    this.parentId,
    this.chapters = false,
    this.marks = const {},
    this.onMarks,
  });

  @override
  State<WebFilesScreen> createState() => _WebFilesScreenState();
}

class _WebFilesScreenState extends State<WebFilesScreen> {
  late final _names = webChapters(widget.files);
  late final _files = _sorted();
  late final _press = _files.every((f) => f.press > 0);
  late final _pages = _files.every((f) => f.page);
  final _picked = <String>{};
  final _scroll = ScrollController();

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    widget.onMarks?.call({
      for (final f in _files) f.key: _picked.contains(f.key),
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Why one is not ticked at first.
  final _why = <String, String>{};
  final _sizes = <String, int>{};
  final _asked = <String>{};
  final _line = <WebFile>[];
  var _asking = 0;
  WebFileKind? _only;
  int? _free;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final v = context.vault;
    final forms = otherForms(_files);
    final alike = _pages ? alikePages(_files) : const <String>{};
    final known = _files.any((f) => f.kind != WebFileKind.other);
    final waiting = {
      for (final f in PcLink.instance.incoming)
        if (!context.app.isDecoy) f.name.toLowerCase(),
    };
    final sure = _comic == null ? const <String>{} : surelyWhole(_comic);
    final old = _comic == null
        ? 0
        : _files.where((f) {
            final c = cameFrom(_comic, f.url);
            return c != null && !sure.contains(c.id);
          }).length;
    for (final f in _files) {
      if (f.size > 0) _sizes[f.key] = f.size;
      final name = f.page ? f.label : f.shown;
      // Chapters are told by their numbers, not by what links are called.
      final here = name.isEmpty || widget.chapters
          ? null
          : alreadyHere(v, name, comic: widget.title);
      final got = _comic == null ? null : cameFrom(_comic, f.url);
      final unsure =
          got != null && got.pages > 0 && !got.away && !sure.contains(got.id);
      if (got != null && got.lack > 0 && !got.away) {
        // Not all pages came then.
        _why[f.key] =
            'есть не вся: ${got.pages} стр. из ${got.pages + got.lack}';
        _picked.add(f.key);
      } else if (unsure && old <= 60) {
        // Of an earlier version, which might have stopped too soon.
        _why[f.key] = 'есть ${got.pages} стр., проверю, все ли';
        _picked.add(f.key);
      } else if (_inComic(f)) {
        _why[f.key] = got == null || got.pages == 0
            ? 'уже есть в комиксе'
            : 'уже есть, ${got.pages} стр. Отметьте, чтобы проверить, все ли';
      } else if (here != null) {
        _why[f.key] = 'уже есть: «$here»';
      } else if (!f.page && waiting.contains(name.toLowerCase())) {
        _why[f.key] = 'уже скачан, ждёт разбора';
      } else if (forms.contains(f.key)) {
        _why[f.key] = 'то же в другом виде';
      } else if (_pages && !alike.contains(f.key)) {
        _why[f.key] = 'не похоже на остальные';
      } else if (!_press && !_pages && known && f.kind == WebFileKind.other) {
        _why[f.key] = 'неясно, что это';
      } else {
        _picked.add(f.key);
      }
      if (widget.marks[f.key] case final on?) {
        on ? _picked.add(f.key) : _picked.remove(f.key);
      }
    }
    unawaited(
      context.services.freeSpace().then((n) {
        if (mounted) setState(() => _free = n);
      }),
    );
  }

  /// Chapters from the first one, whichever way the site lists them.
  List<WebFile> _sorted() {
    if (!widget.chapters ||
        _names.values.any((c) => c.number.isEmpty && c.volume.isEmpty)) {
      return widget.files;
    }
    Chapter of(WebFile f) {
      final c = _names[f]!;
      return Chapter(id: '', volume: c.volume, number: c.number, name: c.name);
    }

    return [...widget.files]..sort((a, b) => compareChapters(of(a), of(b)));
  }

  late final Node? _comic = !widget.chapters
      ? null
      : isComicNote(widget.node)
      ? widget.node
      : titleFor(context.vault, comicNameOf(widget.title));

  /// The chapter a link leads to is in the comic already.
  bool _inComic(WebFile f) {
    final n = _comic;
    return f.page && n != null && inComic(n, f.url, _names[f]!);
  }

  List<WebFile> get _chosen => [
    for (final f in _files)
      if (_picked.contains(f.key)) f,
  ];

  /// Asked for as the rows come to the screen, three at a time.
  void _size(WebFile f) {
    if (f.page || f.press > 0 || f.ext.isEmpty || _sizes.containsKey(f.key)) {
      return;
    }
    if (!_asked.add(f.key)) return;
    _line.add(f);
    unawaited(_ask());
  }

  Future<void> _ask() async {
    if (_asking >= 3) return;
    _asking++;
    while (_line.isNotEmpty && mounted) {
      final f = _line.removeLast();
      try {
        final n = await widget.asker.services.sizeWeb(
          f.url,
          agent: widget.asker.agent,
          referer: widget.asker.referer,
        );
        if (n > 0 && mounted) setState(() => _sizes[f.key] = n);
      } catch (_) {
        // It is taken without that.
      }
    }
    _asking--;
  }

  List<WebFile> get _shown => [
    for (final f in _files)
      if (_only == null || f.kind == _only) f,
  ];

  Future<void> _take() async {
    final l = _chosen;
    final need = _bytes;
    if (_free case final free? when need > free) {
      if (!await confirm(
        context,
        'Всё может не поместиться',
        message:
            'Нужно ${formatSize(need)}, свободно ${formatSize(free)}. '
            'Скачается, сколько влезет.',
        ok: 'КАЧАТЬ',
      )) {
        return;
      }
      if (!mounted) return;
    }
    loadWebFiles(
      WebFilesRun(
        asker: widget.asker,
        address: widget.address,
        title: widget.title,
        files: l,
        vault: context.vault.store.root.path,
        nodeId: widget.node?.id,
        parentId: widget.parentId,
      ),
    );
    Navigator.pop(context, true);
  }

  int get _bytes => _picked.fold(0, (a, k) => a + (_sizes[k] ?? 0));

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final all = shown.every((f) => _picked.contains(f.key));
    final kinds = {for (final f in _files) f.kind};
    final known = _picked.where(_sizes.containsKey).length;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          children: [
            Text('Выбрано ${_picked.length} из ${_files.length}'),
            if (widget.title.isNotEmpty)
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: dim,
              ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('webFilesAll'),
            tooltip: all ? 'Снять все' : 'Выбрать все',
            icon: Icon(all ? Icons.deselect : Icons.select_all),
            onPressed: () => setState(() {
              for (final f in shown) {
                all ? _picked.remove(f.key) : _picked.add(f.key);
              }
            }),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_pages)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Приложение само зайдёт на каждую страницу и соберёт её фото '
                'в главу. Браузер можно свернуть в уголок',
                style: dim,
              ),
            ),
          if (kinds.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  for (final k in WebFileKind.values)
                    if (kinds.contains(k))
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: Key('webKind_${k.name}'),
                          label: Text(
                            '${webFileWords[k]}: '
                            '${_files.where((f) => f.kind == k).length}',
                          ),
                          selected: _only == k,
                          onSelected: (on) =>
                              setState(() => _only = on ? k : null),
                        ),
                      ),
                ],
              ),
            ),
          Expanded(
            child: SlidePick(
              scroll: _scroll,
              isOn: (i) => _picked.contains(shown[i].key),
              onSet: (now) => setState(() {
                for (final e in now.entries) {
                  final k = shown[e.key].key;
                  e.value ? _picked.add(k) : _picked.remove(k);
                }
              }),
              child: ListView.builder(
                key: const Key('webFilesList'),
                controller: _scroll,
                itemCount: shown.length,
                itemBuilder: (_, i) => SlideTile(i, child: _row(shown[i], i)),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (known > 0 || _free != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    [
                      if (known > 0)
                        '${known < _picked.length ? 'Не меньше ' : 'Всего '}'
                            '${formatSize(_bytes)}',
                      if (_free case final f?) 'свободно ${formatSize(f)}',
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: dim,
                  ),
                ),
              FilledButton(
                key: Key(_pages ? 'webChaptersTake' : 'webFilesTake'),
                onPressed: _picked.isEmpty
                    ? null
                    : _pages || _press
                    ? () => Navigator.pop(context, _chosen)
                    : _take,
                child: Text(
                  _pages
                      ? 'Скачать главами: ${_picked.length}'
                      : 'Скачать: ${_picked.length}',
                ),
              ),
              if (_pages)
                TextButton(
                  key: const Key('webFilesTake'),
                  onPressed: _picked.isEmpty ? null : _take,
                  child: const Text('Там не фото, а готовые файлы'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(WebFile f, int i) {
    _size(f);
    final why = _why[f.key];
    final size = _sizes[f.key] ?? 0;
    final under = [
      if (f.press > 0)
        'кнопка «Скачать»'
      else if (!f.page)
        f.ext.isEmpty ? 'вид скажет сайт' : f.ext.toUpperCase(),
      if (size > 0) formatSize(size),
      ?why,
    ].join(' · ');
    return CheckboxListTile(
      key: Key('webFile_$i'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: _picked.contains(f.key),
      title: Text(
        f.page || f.press > 0 ? (f.label.isEmpty ? f.url : f.label) : f.shown,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15),
      ),
      subtitle: under.isEmpty ? null : Text(under),
      onChanged: (on) =>
          setState(() => on! ? _picked.add(f.key) : _picked.remove(f.key)),
    );
  }
}
