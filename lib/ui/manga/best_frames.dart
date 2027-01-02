import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/strip_scenes.dart';
import '../../services/strip_maker.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/picture_file.dart';

/// The pictures of a chapter of a strip, the richest first or all in order:
/// ticked ones are kept in the note or on the phone.
Future<void> openBestFrames(BuildContext context, Node n, Chapter c) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BestFramesScreen(n.id, c)),
    );

typedef _Frame = ({ScenePage scene, ui.Image small, double worth});

class BestFramesScreen extends StatefulWidget {
  final String nodeId;
  final Chapter chapter;
  const BestFramesScreen(this.nodeId, this.chapter, {super.key});

  @override
  State<BestFramesScreen> createState() => _BestFramesScreenState();
}

class _BestFramesScreenState extends State<BestFramesScreen> {
  late final _vault = context.vault;
  late final _services = context.services;
  static const _best = 12;

  final _frames = <_Frame>[];
  final _picked = <int>{};
  PageZip? _zip;
  List<ZipEntry> _pages = const [];
  int _width = 0;
  bool _all = false, _busy = false;
  double _share = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_look()));
  }

  @override
  void dispose() {
    for (final f in _frames) {
      f.small.dispose();
    }
    super.dispose();
  }

  Future<void> _look() async {
    try {
      final zip = _zip = await PageZip.open(sealed(_vault, widget.chapter.att));
      final list = _pages = zip.pages();
      final rows = <StripRows>[], small = <(Uint8List, int)>[];
      for (final (i, e) in list.indexed) {
        final x = await lookAtStrip(_services, await zip.read(e));
        if (!mounted) return;
        if (x == null) {
          throw FormatException('страница ${i + 1} не открывается');
        }
        rows.add(x.rows);
        small.add((x.small, x.smallHeight));
        setState(() => _share = (i + 1) / list.length);
      }
      keepStripRows(widget.chapter, rows);
      final plan = planScenes(rows, mode: SceneMode.scenes);
      _width = plan.width;
      for (final s in plan.pages) {
        // The small pictures of its parts, one under another.
        final b = BytesBuilder(copy: false);
        for (final x in s.parts) {
          final (rgba, h) = small[x.page];
          final k = h / rows[x.page].height;
          final from = (x.top * k).floor().clamp(0, h - 1);
          final to = ((x.top + x.rows) * k).ceil().clamp(from + 1, h);
          b.add(
            Uint8List.sublistView(
              rgba,
              from * smallWide * 4,
              to * smallWide * 4,
            ),
          );
        }
        final px = b.takeBytes(), h = px.length ~/ (smallWide * 4);
        final done = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          px,
          smallWide,
          h,
          ui.PixelFormat.rgba8888,
          done.complete,
        );
        final im = await done.future;
        if (!mounted) return im.dispose();
        _frames.add((
          scene: s,
          small: im,
          worth: sceneWorth(px, smallWide, 0, h),
        ));
      }
      setState(() {});
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'Глава не открылась: ${e is FormatException ? e.message : e}',
        );
      }
    }
  }

  /// The numbers of those shown, in the order of the chapter.
  List<int> get _shown {
    final l = [for (var i = 0; i < _frames.length; i++) i];
    if (_all || l.length <= _best) return l;
    l.sort((a, b) => _frames[b].worth.compareTo(_frames[a].worth));
    return l.take(_best).toList()..sort();
  }

  String _name(int i) => '${widget.chapter.label}, кадр ${i + 1}.jpg';

  Future<T> _file<T>(int i, Future<T> Function(File f) use) async {
    final f = File('${(await _services.tempDir()).path}/best_${newId()}.jpg');
    try {
      await writeScene(
        _services,
        _frames[i].scene.parts,
        _width,
        (p) => _zip!.read(_pages[p]),
        f,
      );
      return await use(f);
    } finally {
      if (await f.exists()) await f.delete();
    }
  }

  Future<void> _keep({required bool phone}) async {
    setState(() => _busy = true);
    var done = 0;
    try {
      for (final i in _picked.toList()..sort()) {
        final n = _vault.isDisposed ? null : _vault.get(widget.nodeId);
        if (n == null) break;
        await _file(
          i,
          (f) => phone
              ? _services.saveToDevice(f, _name(i), image: true)
              : _vault.addFileAttachment(
                  n,
                  f,
                  kind: AttachmentKind.image,
                  name: _name(i),
                ),
        );
        done++;
      }
      Toasts.instance.show(
        phone ? 'Скачано кадров: $done' : 'Кадров в заметке комикса: $done',
      );
      if (mounted) setState(_picked.clear);
    } catch (e) {
      Toasts.instance.show('Сохранено кадров: $done, дальше не вышло: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(int i) => showDialog<void>(
    context: context,
    builder: (c) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: CloseButton(color: Colors.white),
            ),
            Expanded(
              child: FutureBuilder(
                future: _file(i, (f) => f.readAsBytes()),
                builder: (_, s) => s.data == null
                    ? Center(
                        child: s.hasError
                            ? const Icon(Icons.broken_image_outlined)
                            : const CircularProgressIndicator(),
                      )
                    : InteractiveViewer(
                        maxScale: 6,
                        child: Center(child: pictureOf(s.data!)),
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = _shown;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _picked.isEmpty ? 'Лучшие кадры' : 'Выбрано: ${_picked.length}',
        ),
        actions: [
          if (_frames.length > _best)
            TextButton(
              key: const Key('bestAll'),
              onPressed: () => setState(() => _all = !_all),
              child: Text(_all ? 'ЛУЧШИЕ' : 'ВСЕ: ${_frames.length}'),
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
          : _frames.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: LinearProgressIndicator(
                value: _share == 0 ? null : _share,
              ),
            )
          : GridView.builder(
              key: const Key('bestGrid'),
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 190,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.72,
              ),
              itemCount: l.length,
              itemBuilder: (_, k) {
                final i = l[k], on = _picked.contains(i);
                return GestureDetector(
                  key: Key('best_$i'),
                  onTap: () => unawaited(_open(i)),
                  onLongPress: () =>
                      setState(() => on ? _picked.remove(i) : _picked.add(i)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ColoredBox(
                          color: NColors.panel,
                          child: RawImage(
                            image: _frames[i].small,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.topRight,
                        child: IconButton(
                          key: Key('bestPick_$i'),
                          tooltip: 'Выбрать',
                          icon: Icon(
                            on
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            color: on ? context.accent : Colors.white,
                            shadows: const [Shadow(blurRadius: 6)],
                          ),
                          onPressed: () => setState(
                            () => on ? _picked.remove(i) : _picked.add(i),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
      bottomNavigationBar: _picked.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('bestPhone'),
                        onPressed: _busy
                            ? null
                            : () => unawaited(_keep(phone: true)),
                        child: const Text('СКАЧАТЬ'),
                      ),
                    ),
                    Expanded(
                      child: FilledButton(
                        key: const Key('bestNote'),
                        onPressed: _busy
                            ? null
                            : () => unawaited(_keep(phone: false)),
                        child: const Text('В ЗАМЕТКУ'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
