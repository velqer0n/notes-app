/// The pages of a PDF: put in order, turned, thrown out, added, taken out
/// into a file of their own.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../widgets/move_grid.dart';
import '../../data/models.dart';
import '../../data/pdf_pages.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'pdf_reader.dart' show askPdfPassword;
import 'scan.dart';

/// True when the file [a] has other pages now.
Future<bool> editPdfPages(
  BuildContext context,
  Node node,
  Attachment a,
) async =>
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PdfPagesScreen(nodeId: node.id, attachmentId: a.id),
      ),
    ) ??
    false;

class _Page {
  final PdfPage page;
  final Key key = UniqueKey();
  _Page(this.page);
}

class PdfPagesScreen extends StatefulWidget {
  final String nodeId, attachmentId;
  const PdfPagesScreen({
    super.key,
    required this.nodeId,
    required this.attachmentId,
  });

  @override
  State<PdfPagesScreen> createState() => _PdfPagesScreenState();
}

class _PdfPagesScreenState extends State<PdfPagesScreen> {
  late final Vault _vault;
  final _docs = <PdfDocument>[];
  var _pages = <_Page>[];
  final _picked = <Key>{};
  bool _started = false, _changed = false, _busy = true;
  String? _error;

  Node? get _node => _vault.get(widget.nodeId);
  Attachment? get _file =>
      _node?.attachments.where((a) => a.id == widget.attachmentId).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _vault = context.vault;
    unawaited(_open());
  }

  @override
  void dispose() {
    for (final d in _docs) {
      unawaited(d.dispose());
    }
    super.dispose();
  }

  bool _asked = false;
  Future<String?> _password() async {
    if (!mounted) return null;
    final again = _asked;
    _asked = true;
    return askPdfPassword(context, again: again);
  }

  /// Keeps [d] for as long as the screen is there.
  bool _keep(PdfDocument d) {
    if (!mounted) {
      unawaited(d.dispose());
      return false;
    }
    _docs.add(d);
    return true;
  }

  Future<void> _open() async {
    try {
      await preparePdf(await context.services.tempDir());
      final d = await openVaultPdf(_vault, _file!, password: _password);
      if (_keep(d)) _pages = [for (final p in d.pages) _Page(p)];
    } catch (_) {
      _error = 'Файл не открылся';
    }
    if (mounted) setState(() => _busy = false);
  }

  void _change(void Function() f) => setState(() {
    f();
    _changed = true;
  });

  void _turn() => _change(() {
    _pages = [
      for (final p in _pages)
        if (_picked.contains(p.key)) _Page(p.page.rotatedCW90()) else p,
    ];
    _picked.clear();
  });

  Future<void> _toPlace() async {
    final to = await askPlace(context, _pages.length);
    if (to == null || !mounted) return;
    _change(() {
      _pages = movedToPlace(_pages, {
        for (final p in _pages)
          if (_picked.contains(p.key)) p,
      }, to);
      _picked.clear();
    });
  }

  void _drop() {
    if (_picked.length == _pages.length) {
      showSnack(context, 'Хотя бы одна страница должна остаться');
      return;
    }
    _change(() {
      _pages = [
        for (final p in _pages)
          if (!_picked.contains(p.key)) p,
      ];
      _picked.clear();
    });
  }

  Future<File> _target() async => File(
    '${(await context.services.tempDir()).path}'
    '/pdf_${DateTime.now().microsecondsSinceEpoch}.pdf',
  );

  /// Runs [f] with the screen covered; a failure is told.
  Future<T?> _work<T>(Future<T> Function() f) async {
    setState(() => _busy = true);
    try {
      return await f();
    } catch (e) {
      if (mounted) showSnack(context, 'Не получилось: $e');
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The picked pages into a file next to this one.
  Future<void> _takeOut() async {
    final n = _node, a = _file;
    if (n == null || a == null) return;
    final base = a.name.replaceFirst(
      RegExp(r'\.pdf$', caseSensitive: false),
      '',
    );
    final name = await promptText(
      context,
      'Название нового файла',
      initial: '$base — часть',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final ok = await _work(() async {
      final f = await pagesToPdf([
        for (final p in _pages)
          if (_picked.contains(p.key)) p.page,
      ], await _target());
      try {
        await _vault.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.file,
          name: '${name.trim()}.pdf',
        );
      } finally {
        await f.delete();
      }
      return true;
    });
    if (ok != true || !mounted) return;
    setState(_picked.clear);
    showSnack(context, 'Новый файл лежит в той же заметке');
  }

  Future<void> _add() async {
    final services = context.services;
    final n = _node;
    final others = [
      for (final a in n?.attachments ?? const <Attachment>[])
        if (isPdf(a) && a.id != widget.attachmentId) a,
    ];
    final what = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.document_scanner),
                title: const Text('Снять листы'),
                onTap: () => Navigator.pop(c, 'scan'),
              ),
              ListTile(
                key: const Key('pagesPhotos'),
                leading: const Icon(Icons.photo_library),
                title: const Text('Фото из галереи'),
                onTap: () => Navigator.pop(c, 'photos'),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('Другой PDF с телефона'),
                onTap: () => Navigator.pop(c, 'files'),
              ),
              for (final a in others)
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf),
                  title: Text(a.name),
                  subtitle: const Text('Из этой заметки'),
                  onTap: () => Navigator.pop(c, a),
                ),
            ],
          ),
        ),
      ),
    );
    if (what == null || !mounted) return;
    final files = switch (what) {
      'scan' => await scanSheets(context) ?? const <File>[],
      'photos' => await services.pickImages(compress: false),
      'files' => await services.pickFiles(),
      _ => const <File>[],
    };
    if (!mounted || (what is! Attachment && files.isEmpty)) return;
    final added = await _work(() async {
      final out = <PdfDocument>[];
      if (what is Attachment) {
        out.add(await openVaultPdf(_vault, what, password: _password));
      } else if (what == 'files') {
        for (final f in files) {
          out.add(
            await PdfDocument.openData(
              await f.readAsBytes(),
              sourceName: f.path,
              passwordProvider: _password,
            ),
          );
        }
      } else {
        final f = await photosToPdf(files, await _target());
        out.add(
          await PdfDocument.openData(await f.readAsBytes(), sourceName: f.path),
        );
        await f.delete();
      }
      return out;
    });
    for (final f in files) {
      await services.discardPicked(f);
    }
    if (added == null) return;
    // After the last picked page, or at the end.
    final at = _pages.lastIndexWhere((p) => _picked.contains(p.key));
    final fresh = [
      for (final d in added)
        if (_keep(d)) ...[for (final p in d.pages) _Page(p)],
    ];
    if (mounted) {
      _change(() => _pages.insertAll(at < 0 ? _pages.length : at + 1, fresh));
    }
  }

  Future<void> _save() async {
    final n = _node, a = _file;
    if (n == null || a == null) return;
    final ok = await _work(() async {
      final f = await pagesToPdf([
        for (final p in _pages) p.page,
      ], await _target());
      try {
        await _vault.replaceEdited(n, a, f, name: a.name);
      } finally {
        await f.delete();
      }
      return true;
    });
    if (ok != true || !mounted) return;
    showSnack(context, 'Сохранено. Прежний файл можно вернуть в меню вложения');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final picking = _picked.isNotEmpty;
    return PopScope(
      canPop: !_changed && !picking,
      onPopInvokedWithResult: (done, _) async {
        if (done || _busy) return;
        if (picking) {
          setState(_picked.clear);
          return;
        }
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
          title: Text(
            picking
                ? 'Выбрано ${_picked.length}'
                : 'Страницы: ${_pages.length}',
          ),
          actions: _busy || _error != null
              ? null
              : [
                  if (picking) ...[
                    IconButton(
                      key: const Key('pagesTurn'),
                      tooltip: 'Повернуть',
                      icon: const Icon(Icons.rotate_right),
                      onPressed: _turn,
                    ),
                    IconButton(
                      key: const Key('pagesOut'),
                      tooltip: 'В отдельный файл',
                      icon: const Icon(Icons.file_copy_outlined),
                      onPressed: _takeOut,
                    ),
                    IconButton(
                      key: const Key('pagesPlace'),
                      tooltip: 'На место',
                      icon: const Icon(Icons.low_priority),
                      onPressed: _toPlace,
                    ),
                    IconButton(
                      key: const Key('pagesDrop'),
                      tooltip: 'Удалить',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _drop,
                    ),
                  ],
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
                ],
        ),
        body: _error != null
            ? Center(child: Text(_error!))
            : _busy
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        'Коснитесь, чтобы выбрать. Удержите и перетащите, '
                        'чтобы переставить.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim, fontSize: 12),
                      ),
                    ),
                    Expanded(child: _grid()),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _grid() => GridView.builder(
    padding: const EdgeInsets.all(4),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 140,
      childAspectRatio: 0.66,
    ),
    itemCount: _pages.length,
    itemBuilder: (c, i) {
      final p = _pages[i];
      final on = _picked.contains(p.key);
      final sheet = _Sheet(page: p.page, number: i + 1, picked: on);
      return MoveTile<Key>(
        key: p.key,
        item: p.key,
        gap: 8,
        together: on ? _picked.length : 1,
        size: const Size(110, 160),
        face: sheet,
        onDrop: (from, to) => _change(() {
          final by = {for (final o in _pages) o.key: o};
          final next = movedOnto(
            [for (final o in _pages) o.key],
            _picked.contains(from) ? {..._picked} : {from},
            to,
          );
          _pages
            ..clear()
            ..addAll([for (final k in next) by[k]!]);
        }),
        child: InkWell(
          key: Key('page_$i'),
          onTap: () =>
              setState(() => on ? _picked.remove(p.key) : _picked.add(p.key)),
          child: sheet,
        ),
      );
    },
  );
}

class _Sheet extends StatefulWidget {
  final PdfPage page;
  final int number;
  final bool picked;
  const _Sheet({
    required this.page,
    required this.number,
    required this.picked,
  });

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = widget.page;
    final k = 320 / (p.width > p.height ? p.width : p.height);
    final r = await p.renderForDisplay(
      fullWidth: p.width * k,
      fullHeight: p.height * k,
      backgroundColor: 0xFFFFFFFF,
    );
    if (mounted) {
      setState(() => _image = r);
    } else {
      r?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _image == null
                ? ColoredBox(color: NColors.panel)
                : RawImage(image: _image, fit: BoxFit.contain),
            if (widget.picked)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: context.accent.withValues(alpha: 0.25),
                  border: Border.all(color: context.accent, width: 3),
                ),
                child: const Icon(Icons.check_circle, size: 32),
              ),
          ],
        ),
      ),
      Text('${widget.number}'),
    ],
  );
}
