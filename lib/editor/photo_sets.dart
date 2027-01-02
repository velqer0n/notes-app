import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../services/background_work.dart';
import '../services/platform_services.dart';
import '../ui/app_scope.dart';
import '../ui/dialogs/dialogs.dart' show showSnack;
import '../ui/theme.dart';
import '../ui/widgets/media_grid.dart' show MediaItem;
import '../ui/widgets/toasts.dart';
import 'editor_widgets.dart';
import 'photo_edit.dart';
import 'photo_paint.dart';

/// Work on several photos at once: a collage, and one look for all.

/// Writes [img] into a file nearly without loss, hands it to [use] and
/// clears up after it. Its name ends in .webp, or .png where the phone
/// cannot do better.
Future<T> withPhotoFile<T>(
  PlatformServices services,
  ui.Image img,
  Future<T> Function(File f, String ext) use,
) async {
  final dir = Directory('${(await services.tempDir()).path}/photo_${newId()}');
  try {
    await dir.create(recursive: true);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final f = File('${dir.path}/photo.png');
    await f.writeAsBytes(Uint8List.sublistView(png!));
    final small = await services.compressImage(
      f,
      maxSide: PhotoRenderer.maxSide,
      quality: 94,
    );
    try {
      return await use(small, small.path == f.path ? '.png' : '.webp');
    } finally {
      if (small.path != f.path) await services.discardPicked(small);
    }
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

/// The same for the photo of [bytes] edited by [e]. One that is only cut or
/// turned keeps every pixel, and its full size.
Future<T> withEdited<T>(
  PlatformServices services,
  PhotoRenderer r,
  PhotoEdit e,
  Future<Uint8List> Function() bytes,
  Future<T> Function(File f, String ext) use,
) async {
  if (e.onlyCut) {
    final f = await _cut(services, r, e, await bytes());
    if (f != null) {
      try {
        return await use(f, f.path.endsWith('.png') ? '.png' : '.webp');
      } finally {
        await services.discardPicked(f);
      }
    }
  }
  final img = await r.render(e);
  try {
    return await withPhotoFile(services, img, use);
  } finally {
    img.dispose();
  }
}

Future<File?> _cut(
  PlatformServices services,
  PhotoRenderer r,
  PhotoEdit e,
  Uint8List bytes,
) async {
  final f = await services.cutPhoto(
    bytes,
    crop: e.crop,
    turns: e.turns,
    flip: e.flip,
  );
  if (f != null) return f;
  // A kind the phone cannot take a piece of: drawn whole, if nothing was
  // made smaller for it, and written without loss.
  if (math.max(r.source.width, r.source.height) >= PhotoRenderer.maxSide) {
    return null;
  }
  final img = await r.render(e);
  try {
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    return await services.cutPhoto(Uint8List.sublistView(png!));
  } finally {
    img.dispose();
  }
}

/// [name] with [ext] where it had the ending of a picture.
String photoName(String name, String ext) => name.replaceFirst(
  RegExp(
    r'\.(jpe?g|jfif|jpe|png|webp|gif|bmp|hei[cf]|avif|tiff?)$',
    caseSensitive: false,
  ),
  ext,
);

// ------------------------------------------------------- one look for all

/// «Фильтр на все»: the same look for every photo of [items].
Future<bool> lookForAll(BuildContext context, List<MediaItem> items) async {
  final vault = context.vault, services = context.services;
  final photos = {
    for (final it in items)
      if (it.$2.kind == AttachmentKind.image) it.$2.id: it,
  }.values.toList();
  if (photos.isEmpty) return false;
  final own = vault.media.looks;
  final look = await showModalBottomSheet<Object>(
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
            ListTile(title: Text('Фильтр для ${photos.length} фото')),
            ListTile(
              key: const Key('lookImprove'),
              leading: Icon(Icons.auto_fix_high, color: c.accent),
              title: const Text('Улучшить'),
              subtitle: const Text('Каждое фото по-своему'),
              onTap: () => Navigator.pop(c, true),
            ),
            for (final e in own.entries)
              ListTile(
                leading: const Icon(Icons.bookmark),
                title: Text(e.key),
                onTap: () => Navigator.pop(c, Look.fromJson(e.value)),
              ),
            for (final f in filters.keys)
              ListTile(
                key: Key('look_$f'),
                leading: const Icon(Icons.auto_awesome),
                title: Text(f),
                onTap: () => Navigator.pop(c, Look(filter: f)),
              ),
          ],
        ),
      ),
    ),
  );
  if (look == null || !context.mounted) return false;
  final how = await askSave(context, notes: 1, here: '');
  if (how == null) return false;

  var stop = false;
  final work = BackgroundWork.instance;
  final t = work.start(services, 'Фильтр для фото', onStop: () => stop = true);
  vault.stopAtLock(() => stop = true);
  var done = 0, failed = 0;
  for (final (i, (n, a)) in photos.indexed) {
    await work.turn(t);
    if (stop) break;
    work.update(
      t,
      line: 'Готово $i из ${photos.length}',
      progress: i / photos.length,
    );
    PhotoRenderer? r;
    try {
      // One edited before gets the new look over its other changes.
      final saved = a.orig == null ? null : await vault.readEdit(a.id);
      r = await PhotoRenderer.open(
        await PhotoRenderer.decode(
          await vault.readAttachment(saved == null ? a.id : a.orig!),
        ),
      );
      var e = saved == null ? const PhotoEdit() : PhotoEdit.fromJson(saved);
      for (final id in e.photos) {
        r.pictures[id] = await PhotoRenderer.decode(
          await vault.readAttachment(id),
          side: 1600,
        );
      }
      e = e.copyWith(
        look: look is Look ? look : improved(await r.pixels(), const Look()),
      );
      final img = await r.render(e);
      await withPhotoFile(services, img, (f, ext) async {
        if (how.how == SaveAs.fresh) {
          await vault.addEdited(
            n,
            a,
            f,
            photoName(
              editedName(a.name, n.attachments.map((x) => x.name)),
              ext,
            ),
          );
        } else {
          final keep = how.how == SaveAs.replace;
          final now = await vault.replaceEdited(
            n,
            a,
            f,
            name: photoName(a.name, ext),
            keep: keep,
          );
          await vault.writeEdit(now.id, keep ? e.toJson() : null);
        }
      });
      img.dispose();
      done++;
    } catch (_) {
      failed++;
    } finally {
      r?.dispose();
    }
  }
  work.finish(
    t,
    result: [
      'Готово: $done из ${photos.length}',
      if (failed > 0) 'не вышло: $failed',
    ].join(', '),
    failed: failed > 0,
  );
  return true;
}

// ---------------------------------------------------------------- collage

/// Ways to lay [n] photos: rows of one to three (or four), and the same
/// turned into columns. Each is a list of places, 0…1.
List<List<Rect>> collageLayouts(int n) {
  final splits = <List<int>>[];
  void split(List<int> had, int left) {
    if (left == 0) {
      splits.add(had);
      return;
    }
    if (had.length == 3 && n < 10) return;
    for (var k = math.min(n <= 4 ? n : 4, left); k >= 1; k--) {
      split([...had, k], left - k);
    }
  }

  split([], n);
  // Even ones first: they look best.
  int uneven(List<int> s) => s.reduce(math.max) - s.reduce(math.min);
  splits.sort((a, b) {
    final e = uneven(a).compareTo(uneven(b));
    return e != 0 ? e : (a.length - 2).abs().compareTo((b.length - 2).abs());
  });
  final out = <List<Rect>>[];
  final seen = <String>{};
  for (final s in splits.take(12)) {
    final rows = [
      for (final (y, k) in s.indexed)
        for (var x = 0; x < k; x++)
          Rect.fromLTWH(x / k, y / s.length, 1 / k, 1 / s.length),
    ];
    final cols = [
      for (final r in rows) Rect.fromLTWH(r.top, r.left, r.height, r.width),
    ];
    for (final l in [rows, cols]) {
      final key = ({
        for (final r in l)
          '${r.left.toStringAsFixed(3)},${r.top.toStringAsFixed(3)},'
              '${r.width.toStringAsFixed(3)}',
      }.toList()..sort()).join(';');
      if (seen.add(key)) out.add(l);
    }
  }
  return out;
}

const collageMost = 9;

/// Pictures of [shapes] (width to height) whole, one under another or in a
/// row, and the proportion of the sheet they make.
(List<Rect>, double) collageStrip(List<double> shapes, {required bool down}) {
  final parts = [for (final s in shapes) down ? 1 / s : s];
  final all = parts.reduce((a, b) => a + b);
  final out = <Rect>[];
  var at = 0.0;
  for (final p in parts) {
    out.add(
      down
          ? Rect.fromLTWH(0, at / all, 1, p / all)
          : Rect.fromLTWH(at / all, 0, p / all, 1),
    );
    at += p;
  }
  return (out, down ? 1 / all : all);
}

/// Opens the collage of [items]; the result is a new photo in the note of
/// the first of them.
Future<Attachment?> makeCollage(BuildContext context, List<MediaItem> items) =>
    Navigator.push<Attachment>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CollageScreen(items: items),
      ),
    );

class _Cell {
  final ui.Image image;
  double zoom = 1;

  /// Which part shows, −1…1 each way.
  Offset at = Offset.zero;
  _Cell(this.image);
}

class CollageScreen extends StatefulWidget {
  final List<MediaItem> items;
  const CollageScreen({super.key, required this.items});

  @override
  State<CollageScreen> createState() => _CollageScreenState();
}

class _CollageScreenState extends State<CollageScreen> {
  List<_Cell>? _cells;
  late final _layouts = collageLayouts(widget.items.length);

  /// −1: a strip downwards, −2: a strip sideways, both without cropping.
  int _layout = 0;
  double _own = 1, _gap = 0.012, _round = 0;
  Color _back = Colors.white;
  bool _busy = false;
  int? _held;
  int? _over;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_open());
  }

  Future<void> _open() async {
    final vault = context.vault;
    final cells = <_Cell>[];
    try {
      for (final (_, a) in widget.items) {
        cells.add(
          _Cell(
            await PhotoRenderer.decode(
              await vault.readAttachment(a.id),
              side: 1800,
            ),
          ),
        );
      }
      if (mounted) setState(() => _cells = cells);
    } catch (_) {
      if (!mounted) return;
      showSnack(context, 'Одно из фото не открылось');
      Navigator.pop(context);
    }
  }

  (List<Rect>, double) _strip(bool down) => collageStrip([
    for (final c in _cells!) c.image.width / c.image.height,
  ], down: down);

  List<Rect> get _places =>
      _layout < 0 ? _strip(_layout == -1).$1 : _layouts[_layout];
  double get _ratio => _layout < 0 ? _strip(_layout == -1).$2 : _own;

  Rect _place(int i, Size s) {
    final r = _places[i], g = _gap * s.shortestSide;
    // The gap is the same between photos and around them.
    final room = Rect.fromLTRB(g / 2, g / 2, s.width - g / 2, s.height - g / 2);
    return Rect.fromLTWH(
      room.left + r.left * room.width,
      room.top + r.top * room.height,
      r.width * room.width,
      r.height * room.height,
    ).deflate(g / 2);
  }

  Rect _source(_Cell c, Rect to) {
    final w = c.image.width.toDouble(), h = c.image.height.toDouble();
    final k = math.min(w / to.width, h / to.height) / c.zoom;
    final sw = to.width * k, sh = to.height * k;
    return Rect.fromCenter(
      center: Offset(
        w / 2 + c.at.dx * (w - sw) / 2,
        h / 2 + c.at.dy * (h - sh) / 2,
      ),
      width: sw,
      height: sh,
    );
  }

  void _paint(Canvas c, Size s, {bool marks = false}) {
    c.drawRect(Offset.zero & s, Paint()..color = _back);
    for (final (i, cell) in _cells!.indexed) {
      final to = _place(i, s);
      final shape = RRect.fromRectAndRadius(
        to,
        Radius.circular(to.shortestSide / 2 * _round),
      );
      c.save();
      c.clipRRect(shape);
      c.drawImageRect(
        cell.image,
        _source(cell, to),
        to,
        Paint()..filterQuality = FilterQuality.medium,
      );
      c.restore();
      if (marks && i == _over) {
        c.drawRRect(
          shape,
          Paint()
            ..color = NColors.yellow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4,
        );
      }
    }
  }

  int? _at(Offset p, Size s) {
    for (var i = 0; i < _cells!.length; i++) {
      if (_place(i, s).contains(p)) return i;
    }
    return null;
  }

  double _zoom0 = 1;

  Future<void> _save() async {
    setState(() => _busy = true);
    final vault = context.vault, services = context.services;
    try {
      // A long strip keeps its photos readable.
      final side = _layout < 0 ? 4096.0 : 2400.0;
      final s = _ratio >= 1
          ? Size(side, side / _ratio)
          : Size(side * _ratio, side);
      final rec = ui.PictureRecorder();
      _paint(Canvas(rec), s);
      final img = await rec.endRecording().toImage(
        s.width.round(),
        s.height.round(),
      );
      final (n, first) = widget.items.first;
      final a = await withPhotoFile(
        services,
        img,
        (f, ext) => vault.addEdited(
          n,
          first,
          f,
          editedName('Коллаж', n.attachments.map((x) => x.name)),
        ),
      );
      Toasts.instance.show('Коллаж сохранён в «${n.displayTitle}»');
      if (mounted) Navigator.pop(context, a);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showSnack(context, 'Не получилось сохранить: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cells = _cells;
    return Scaffold(
      backgroundColor: const Color(0xFF141414),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141414),
        foregroundColor: Colors.white,
        title: const Text('Коллаж'),
        actions: [
          TextButton(
            key: const Key('collageSave'),
            onPressed: cells == null || _busy ? null : _save,
            child: Text('СОХРАНИТЬ', style: TextStyle(color: context.accent)),
          ),
        ],
      ),
      body: cells == null || _busy
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: _ratio,
                          child: LayoutBuilder(
                            builder: (c, box) => _board(box.biggest),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      'Двигайте фото внутри ячейки, двумя пальцами — крупнее. '
                      'Зажмите и перетащите, чтобы поменять местами',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                  SizedBox(
                    height: 66,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final (i, l) in [
                          (-1, _strip(true).$1),
                          (-2, _strip(false).$1),
                          ..._layouts.indexed,
                        ])
                          GestureDetector(
                            key: Key('layout_$i'),
                            onTap: () => setState(() => _layout = i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: CustomPaint(
                                size: const Size(50, 50),
                                painter: _LayoutIcon(
                                  l,
                                  i == _layout
                                      ? context.accent
                                      : Colors.white54,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_layout < 0)
                    const SizedBox(
                      height: 46,
                      child: Center(
                        child: Text(
                          'Лента: фото целиком, без обрезки',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height: 46,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          for (final (n, r) in const [
                            ('1:1', 1.0),
                            ('3:4', 3 / 4),
                            ('4:3', 4 / 3),
                            ('9:16', 9 / 16),
                            ('16:9', 16 / 9),
                          ])
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: ChoiceChip(
                                label: Text(n),
                                showCheckmark: false,
                                selected: _ratio == r,
                                onSelected: (_) => setState(() => _own = r),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ValueSlider(
                    label: 'Промежуток',
                    value: _gap,
                    min: 0,
                    max: 0.08,
                    reset: 0.012,
                    show: (v) => '${(v * 1000).round()}',
                    onChanged: (v) => setState(() => _gap = v),
                  ),
                  ValueSlider(
                    label: 'Скругление',
                    value: _round,
                    min: 0,
                    onChanged: (v) => setState(() => _round = v),
                  ),
                  ColorRow(
                    value: _back,
                    onChanged: (c) => setState(() => _back = c),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _board(Size s) => GestureDetector(
    key: const Key('collageBoard'),
    onScaleStart: (d) {
      _held = _at(d.localFocalPoint, s);
      if (_held != null) _zoom0 = _cells![_held!].zoom;
    },
    onScaleUpdate: (d) {
      final i = _held;
      if (i == null) return;
      final cell = _cells![i], to = _place(i, s);
      setState(() {
        if (d.pointerCount > 1) {
          cell.zoom = (_zoom0 * d.scale).clamp(1.0, 6.0);
        }
        final src = _source(cell, to), k = src.width / to.width;
        double go(double at, double by, double whole, double part) {
          final room = (whole - part) / 2;
          return room < 0.5 ? 0 : (at - by * k / room).clamp(-1.0, 1.0);
        }

        cell.at = Offset(
          go(
            cell.at.dx,
            d.focalPointDelta.dx,
            cell.image.width.toDouble(),
            src.width,
          ),
          go(
            cell.at.dy,
            d.focalPointDelta.dy,
            cell.image.height.toDouble(),
            src.height,
          ),
        );
      });
    },
    onLongPressStart: (d) =>
        setState(() => _held = _over = _at(d.localPosition, s)),
    onLongPressMoveUpdate: (d) =>
        setState(() => _over = _at(d.localPosition, s) ?? _over),
    onLongPressEnd: (_) => setState(() {
      final a = _held, b = _over;
      if (a != null && b != null && a != b) {
        final x = _cells![a];
        _cells![a] = _cells![b];
        _cells![b] = x;
      }
      _over = null;
    }),
    child: CustomPaint(size: s, painter: _Board(this)),
  );
}

class _Board extends CustomPainter {
  final _CollageScreenState s;
  _Board(this.s);
  @override
  bool shouldRepaint(_Board old) => true;
  @override
  void paint(Canvas canvas, Size size) => s._paint(canvas, size, marks: true);
}

class _LayoutIcon extends CustomPainter {
  final List<Rect> places;
  final Color color;
  _LayoutIcon(this.places, this.color);
  @override
  bool shouldRepaint(_LayoutIcon o) => o.color != color || o.places != places;
  @override
  void paint(Canvas c, Size s) {
    for (final r in places) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            r.left * s.width,
            r.top * s.height,
            r.width * s.width,
            r.height * s.height,
          ).deflate(1.5),
          const Radius.circular(2),
        ),
        Paint()..color = color,
      );
    }
  }
}
