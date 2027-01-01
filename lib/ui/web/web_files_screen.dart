/// Which of the files found on a page to take.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/web_files.dart';
import '../../services/pc_link.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'web_download.dart' show WebAsker;
import 'web_files_load.dart';

class WebFilesScreen extends StatefulWidget {
  final List<WebFile> files;
  final String address, title;
  final WebAsker asker;
  final Node? node;
  final String? parentId;
  const WebFilesScreen({
    super.key,
    required this.files,
    required this.address,
    required this.title,
    required this.asker,
    this.node,
    this.parentId,
  });

  @override
  State<WebFilesScreen> createState() => _WebFilesScreenState();
}

class _WebFilesScreenState extends State<WebFilesScreen> {
  late final _files = widget.files;
  late final _pages = _files.every((f) => f.page);
  final _picked = <String>{};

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
    for (final f in _files) {
      if (f.size > 0) _sizes[f.key] = f.size;
      final name = f.page ? f.label : f.shown;
      final here = name.isEmpty
          ? null
          : alreadyHere(v, name, comic: widget.title);
      if (here != null) {
        _why[f.key] = 'уже есть: «$here»';
      } else if (!f.page && waiting.contains(name.toLowerCase())) {
        _why[f.key] = 'уже скачан, ждёт разбора';
      } else if (forms.contains(f.key)) {
        _why[f.key] = 'то же в другом виде';
      } else if (_pages && !alike.contains(f.key)) {
        _why[f.key] = 'не похоже на остальные';
      } else if (!_pages && known && f.kind == WebFileKind.other) {
        _why[f.key] = 'неясно, что это';
      } else {
        _picked.add(f.key);
      }
    }
    unawaited(
      context.services.freeSpace().then((n) {
        if (mounted) setState(() => _free = n);
      }),
    );
  }

  /// Asked for as the rows come to the screen, three at a time.
  void _size(WebFile f) {
    if (f.page || f.ext.isEmpty || _sizes.containsKey(f.key)) return;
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
    final l = [
      for (final f in _files)
        if (_picked.contains(f.key)) f,
    ];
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
                'Приложение само зайдёт на каждую страницу и возьмёт оттуда '
                'файл. Это дольше, чем по прямым ссылкам',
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
            child: ListView.builder(
              key: const Key('webFilesList'),
              itemCount: shown.length,
              itemBuilder: (_, i) => _row(shown[i], i),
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
                key: const Key('webFilesTake'),
                onPressed: _picked.isEmpty ? null : _take,
                child: Text(
                  _pages
                      ? 'Искать на страницах: ${_picked.length}'
                      : 'Скачать: ${_picked.length}',
                ),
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
      if (!f.page) f.ext.isEmpty ? 'вид скажет сайт' : f.ext.toUpperCase(),
      if (size > 0) formatSize(size),
      ?why,
    ].join(' · ');
    return CheckboxListTile(
      key: Key('webFile_$i'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: _picked.contains(f.key),
      title: Text(
        f.page ? (f.label.isEmpty ? f.url : f.label) : f.shown,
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
