/// Making a signature: drawn with a finger, or taken from a photo of a
/// card or paper; then straightened by its corners, rubbed clean, made
/// thicker or thinner.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Ink;

import '../../core/avif.dart';
import '../../data/ink.dart';
import '../../data/models.dart';
import '../../editor/video_pick.dart' show pickOwnMedia;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show decryptToTemp;
import 'sign_parts.dart';

/// The kept signatures, and making a new one. Null: closed.
Future<Sign?> pickSign(BuildContext context) => showModalBottomSheet<Sign>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => const _Signs(),
);

class _Signs extends StatefulWidget {
  const _Signs();
  @override
  State<_Signs> createState() => _SignsState();
}

class _SignsState extends State<_Signs> {
  List<Sign>? _all;
  final _pics = <String, ui.Image>{};
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_all == null) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = await loadSigns(context.vault);
      for (final s in all) {
        _pics[s.id] = await inkImage(s.ink, s.color);
      }
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _error = 'Подписи не прочитались: $e');
    }
  }

  @override
  void dispose() {
    for (final p in _pics.values) {
      p.dispose();
    }
    super.dispose();
  }

  Future<void> _keep(Ink? ink, int color, {Sign? was}) async {
    if (ink == null || !mounted) return;
    final vault = context.vault;
    final s = await keepSign(
      vault,
      Sign(
        was?.id ?? '',
        was?.name ?? 'Подпись ${(_all?.length ?? 0) + 1}',
        ink,
        color,
      ),
    );
    if (!mounted) return;
    if (was == null) return Navigator.pop(context, s);
    await _load();
  }

  Future<void> _draw() async {
    final r = await Navigator.push<(Ink, int)>(
      context,
      MaterialPageRoute(builder: (_) => const SignPad()),
    );
    await _keep(r?.$1, r?.$2 ?? 0);
  }

  Future<void> _fromPhoto() async {
    final r = await signFromPhoto(context);
    await _keep(r?.$1, r?.$2 ?? 0);
  }

  Future<void> _more(Sign s, String what) async {
    if (what == 'edit') {
      final r = await Navigator.push<(Ink, int)>(
        context,
        MaterialPageRoute(
          builder: (_) => SignEditor(ink: s.ink, color: s.color),
        ),
      );
      return _keep(r?.$1, r?.$2 ?? 0, was: s);
    }
    if (what == 'name') {
      final n = await promptText(
        context,
        'Название',
        initial: s.name,
        ok: 'ГОТОВО',
      );
      if (n == null || n.trim().isEmpty || !mounted) return;
      await keepSign(context.vault, Sign(s.id, n.trim(), s.ink, s.color));
      return _load();
    }
    if (!await confirm(
      context,
      'Удалить «${s.name}»?',
      message: 'В уже подписанных документах она останется.',
      ok: 'Удалить',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    await dropSign(context.vault, s.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(title: Text('Подпись')),
          if (_error case final e?)
            Padding(padding: const EdgeInsets.all(16), child: Text(e))
          else if (_all == null)
            const LinearProgressIndicator(),
          for (final s in _all ?? const <Sign>[])
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: s.name,
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: Key('sign_${s.name}'),
                          onTap: () => Navigator.pop(context, s),
                          child: SizedBox(
                            height: 72,
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: RawImage(image: _pics[s.id]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: Key('signMore_${s.name}'),
                    tooltip: s.name,
                    onSelected: (r) => _more(s, r),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text('Поправить: углы, ластик, толщина'),
                      ),
                      PopupMenuItem(
                        value: 'name',
                        child: Text('Переименовать'),
                      ),
                      PopupMenuItem(value: 'drop', child: Text('Удалить')),
                    ],
                  ),
                ],
              ),
            ),
          if (_error == null) ...[
            ListTile(
              key: const Key('signDraw'),
              leading: const Icon(Icons.gesture),
              title: const Text('Нарисовать пальцем'),
              onTap: _draw,
            ),
            ListTile(
              key: const Key('signPhoto'),
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Взять с фото'),
              subtitle: const Text(
                'С удостоверения или бумаги: останутся одни чернила',
              ),
              onTap: _fromPhoto,
            ),
          ],
        ],
      ),
    ),
  );
}

// ----------------------------------------------------------------- the pad

class SignPad extends StatefulWidget {
  const SignPad({super.key});
  @override
  State<SignPad> createState() => _SignPadState();
}

class _Dot {
  final Offset at;
  final double w;
  const _Dot(this.at, this.w);
}

class _SignPadState extends State<SignPad> {
  final _lines = <List<_Dot>>[];
  var _color = inkColors.first;
  double _pen = 5;
  Duration _last = Duration.zero;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    // Lying down there is room for the whole of it.
    unawaited(
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }

  @override
  void dispose() {
    unawaited(SystemChrome.setPreferredOrientations([]));
    super.dispose();
  }

  void _add(PointerEvent e, {bool first = false}) => setState(() {
    if (first) {
      _lines.add([_Dot(e.localPosition, 1)]);
    } else if (_lines.isNotEmpty) {
      final l = _lines.last, p = l.last;
      final d = (e.localPosition - p.at).distance;
      if (d < 1.5) return;
      final ms = math.max(1, (e.timeStamp - _last).inMilliseconds);
      // A quick stroke is a thin one, as with a pen; not all at once.
      final want = (1.25 - d / ms * .28).clamp(.55, 1.25);
      l.add(_Dot(e.localPosition, p.w + (want - p.w) * .3));
    }
    _last = e.timeStamp;
  });

  Future<void> _done() async {
    const k = 3.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(k);
    _LinesPainter(_lines, _pen, Colors.black).paint(c, _size);
    final im = await rec.endRecording().toImage(
      (_size.width * k).ceil(),
      (_size.height * k).ceil(),
    );
    final ink = (await inkOf(im)).trimmed(air: 12);
    im.dispose();
    if (mounted) Navigator.pop(context, (ink, _color));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Распишитесь'),
      actions: [
        IconButton(
          key: const Key('padUndo'),
          tooltip: 'Убрать последнюю черту',
          icon: const Icon(Icons.undo),
          onPressed: _lines.isEmpty
              ? null
              : () => setState(() => _lines.removeLast()),
        ),
        TextButton(
          key: const Key('padDone'),
          onPressed: _lines.isEmpty ? null : _done,
          child: const Text('ГОТОВО'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              clipBehavior: Clip.antiAlias,
              child: LayoutBuilder(
                builder: (_, box) {
                  _size = box.biggest;
                  return Listener(
                    key: const Key('pad'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _add(e, first: true),
                    onPointerMove: _add,
                    child: CustomPaint(
                      size: box.biggest,
                      painter: _LinesPainter(
                        _lines,
                        _pen,
                        Color(0xFF000000 | _color),
                        line: true,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Row(
            children: [
              const SizedBox(width: 12),
              InkColors(
                value: _color,
                onChanged: (c) => setState(() => _color = c),
              ),
              const SizedBox(width: 8),
              Text('Толщина', style: TextStyle(color: NColors.textDim)),
              Expanded(
                child: Slider(
                  value: _pen,
                  min: 2,
                  max: 12,
                  onChanged: (v) => setState(() => _pen = v),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _LinesPainter extends CustomPainter {
  final List<List<_Dot>> lines;
  final double pen;
  final Color color;

  /// The line to write on, only on the screen.
  final bool line;
  const _LinesPainter(this.lines, this.pen, this.color, {this.line = false});

  @override
  void paint(Canvas canvas, Size size) {
    if (line) {
      final y = size.height * .72;
      canvas.drawLine(
        Offset(24, y),
        Offset(size.width - 24, y),
        Paint()..color = const Color(0x33000000),
      );
    }
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final l in lines) {
      if (l.length == 1) {
        canvas.drawCircle(l.first.at, pen * .6, Paint()..color = color);
        continue;
      }
      // Through the middles of its pieces: no corners.
      var from = l.first.at;
      for (var i = 1; i < l.length; i++) {
        final a = l[i - 1], b = l[i];
        final to = i == l.length - 1 ? b.at : (a.at + b.at) / 2;
        canvas.drawPath(
          Path()
            ..moveTo(from.dx, from.dy)
            ..quadraticBezierTo(a.at.dx, a.at.dy, to.dx, to.dy),
          p..strokeWidth = pen * (a.w + b.w) / 2,
        );
        from = to;
      }
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => true;
}

// -------------------------------------------------------------- from a photo

/// Decoded, no side longer than 3000.
Future<({ui.Image image, Uint8List rgba})> _decode(File f) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await drawable(await f.readAsBytes()),
  );
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final k = math.min(1.0, 3000 / math.max(w, h));
      return ui.TargetImageSize(
        width: math.max(1, (w * k).round()),
        height: math.max(1, (h * k).round()),
      );
    },
  );
  final im = (await codec.getNextFrame()).image;
  codec.dispose();
  return (image: im, rgba: (await im.toByteData())!.buffer.asUint8List());
}

Future<(Ink, int)?> signFromPhoto(BuildContext context) async {
  final from = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('signCamera'),
              leading: const Icon(Icons.photo_camera),
              title: const Text('Снять сейчас'),
              subtitle: const Text('Ближе к подписи, без бликов'),
              onTap: () => Navigator.pop(c, 'camera'),
            ),
            ListTile(
              key: const Key('signGallery'),
              leading: const Icon(Icons.photo_library),
              title: const Text('Из галереи телефона'),
              onTap: () => Navigator.pop(c, 'gallery'),
            ),
            ListTile(
              key: const Key('signOwn'),
              leading: const Icon(Icons.sticky_note_2_outlined),
              title: const Text('Из заметок Notty'),
              onTap: () => Navigator.pop(c, 'own'),
            ),
          ],
        ),
      ),
    ),
  );
  if (from == null || !context.mounted) return null;
  final services = context.services;
  File? f;
  if (from == 'own') {
    final got = await pickOwnMedia(context, Node(id: '', type: NodeType.note));
    final a = got?.where((a) => a.kind == AttachmentKind.image).firstOrNull;
    if (a == null || !context.mounted) return null;
    f = await decryptToTemp(context, a);
  } else {
    f = await services.pickImage(camera: from == 'camera', compress: false);
  }
  if (f == null || !context.mounted) return null;
  try {
    final p = await _decode(f);
    if (!context.mounted) return null;
    return await Navigator.push<(Ink, int)>(
      context,
      MaterialPageRoute(
        builder: (_) => _SignCrop(image: p.image, rgba: p.rgba),
      ),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Фото не открылось: $e');
    return null;
  } finally {
    if (from != 'own') await services.discardPicked(f);
  }
}

/// Four corners around the signature on the photo.
class _SignCrop extends StatefulWidget {
  final ui.Image image;
  final Uint8List rgba;
  const _SignCrop({required this.image, required this.rgba});
  @override
  State<_SignCrop> createState() => _SignCropState();
}

class _SignCropState extends State<_SignCrop> {
  final _view = PaperView();
  final _c = [
    const Offset(.2, .35),
    const Offset(.8, .35),
    const Offset(.8, .65),
    const Offset(.2, .65),
  ];
  int? _held;
  final _way = FingerWay();
  double _was = 1;
  Size _size = Size.zero;

  Rect get _rect => _view.rect(
    _size,
    widget.image.width.toDouble(),
    widget.image.height.toDouble(),
  );
  Offset _on(Offset o) {
    final r = _rect;
    return Offset(r.left + o.dx * r.width, r.top + o.dy * r.height);
  }

  @override
  void dispose() {
    widget.image.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    final r = await Navigator.push<(Ink, int)>(
      context,
      MaterialPageRoute(
        builder: (_) => SignEditor(
          photo: (
            rgba: widget.rgba,
            w: widget.image.width,
            h: widget.image.height,
            corners: List.of(_c),
          ),
          color: inkColors.first,
        ),
      ),
    );
    if (r != null && mounted) Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Где подпись?'),
      actions: [
        TextButton(
          key: const Key('cropNext'),
          onPressed: _next,
          child: const Text('ДАЛЬШЕ'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Поставьте углы вокруг подписи, вплотную. Двумя пальцами фото '
              'приближается. Снято под углом — ведите рамку вдоль строки, '
              'подпись выпрямится.',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (_, box) {
                _size = box.biggest;
                return Listener(
                  onPointerDown: _way.down,
                  child: GestureDetector(
                    key: const Key('crop'),
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      _was = 1;
                      _held = null;
                      final at = _way.start(d);
                      if (d.pointerCount > 1) return;
                      var best = 40.0;
                      for (var i = 0; i < 4; i++) {
                        final far = (_on(_c[i]) - at).distance;
                        if (far < best) {
                          best = far;
                          _held = i;
                        }
                      }
                    },
                    onScaleUpdate: (d) => setState(() {
                      final by = _way.step(d);
                      if (_held case final i? when d.pointerCount == 1) {
                        final r = _rect;
                        final o =
                            _c[i] + Offset(by.dx / r.width, by.dy / r.height);
                        _c[i] = Offset(o.dx.clamp(0, 1), o.dy.clamp(0, 1));
                      } else {
                        _view.pinch(
                          _size,
                          d.localFocalPoint,
                          by,
                          d.scale / _was,
                        );
                        _was = d.scale;
                      }
                    }),
                    child: ClipRect(
                      child: CustomPaint(
                        size: box.biggest,
                        painter: _CropPainter(widget.image, _rect, [
                          for (final o in _c) _on(o),
                        ], context.accent),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _CropPainter extends CustomPainter {
  final ui.Image image;
  final Rect rect;
  final List<Offset> c;
  final Color color;
  const _CropPainter(this.image, this.rect, this.c, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    paintImage(canvas: canvas, rect: rect, image: image, fit: BoxFit.fill);
    final quad = Path()..addPolygon(c, true);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(rect), quad),
      Paint()..color = const Color(0x88000000),
    );
    canvas.drawPath(
      quad,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    for (final o in c) {
      paintKnob(canvas, o, color);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => true;
}

// --------------------------------------------------------------- the editor

typedef SignPhoto = ({Uint8List rgba, int w, int h, List<Offset> corners});

// Outside of the screen: what goes to an isolate must not hold it.
Future<Ink> _off(SignPhoto p, double keep) =>
    Isolate.run(() => inkFromPhoto(p.rgba, p.w, p.h, p.corners, keep: keep));
Future<Ink> _shaped(Ink base, List<List<Offset>> rub, double thick) =>
    Isolate.run(() {
      var k = base;
      for (final l in rub) {
        k = k.erased(l, .035);
      }
      return k.thicker(thick);
    });

/// Straightens, cleans and thickens; closes with the ink and its colour.
class SignEditor extends StatefulWidget {
  final Ink? ink;
  final SignPhoto? photo;
  final int color;
  const SignEditor({super.key, this.ink, this.photo, required this.color});
  @override
  State<SignEditor> createState() => _SignEditorState();
}

const _square = [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)];

class _SignEditorState extends State<SignEditor> {
  Ink? _base;

  /// The base rubbed and thickened, as shown.
  Ink? _now;
  ui.Image? _pic;
  late int _color = widget.color;
  double _keep = .5, _thick = 0;
  final _rubbed = <List<Offset>>[];
  var _c = List.of(_square);
  bool _rub = false, _busy = false, _again = false;
  int? _held;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_take());
  }

  @override
  void dispose() {
    _pic?.dispose();
    super.dispose();
  }

  /// The ink off the photo anew.
  Future<void> _take() async {
    final p = widget.photo, keep = _keep;
    if (p == null) {
      _base = widget.ink;
    } else {
      _base = await _off(p, keep);
    }
    await _show();
  }

  /// One at a time; asked meanwhile, once more at the end.
  Future<void> _show() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    do {
      _again = false;
      final base = _base;
      if (base == null) break;
      final rub = [for (final l in _rubbed) List.of(l)];
      final thick = _thick, color = _color;
      final now = await _shaped(base, rub, thick);
      final pic = await inkImage(now, color);
      if (!mounted) {
        pic.dispose();
        return;
      }
      setState(() {
        _pic?.dispose();
        _pic = pic;
        _now = now;
      });
    } while (_again);
    _busy = false;
  }

  void _done() {
    final k = _now;
    if (k == null) return;
    if (k.isBlank) {
      showSnack(context, 'Подписи не видно: сдвиньте «Линии» вправо');
      return;
    }
    final same = Iterable.generate(4).every((i) => _c[i] == _square[i]);
    Navigator.pop(context, ((same ? k : k.pulled(_c)).trimmed(), _color));
  }

  /// The frame stands in the middle with room for the corners to go out.
  Rect get _rect {
    final k = _now!;
    return PaperView().rect(
      _size,
      k.width.toDouble(),
      k.height.toDouble(),
      pad: 56,
    );
  }

  Offset _on(Offset o) =>
      _rect.topLeft + Offset(o.dx * _rect.width, o.dy * _rect.height);
  Offset _in(Offset p) => Offset(
    (p.dx - _rect.left) / _rect.width,
    (p.dy - _rect.top) / _rect.height,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Поправить'),
      actions: [
        TextButton(
          key: const Key('signDone'),
          onPressed: _now == null ? null : _done,
          child: const Text('ГОТОВО'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              clipBehavior: Clip.antiAlias,
              child: LayoutBuilder(
                builder: (context, box) {
                  _size = box.biggest;
                  final pic = _pic;
                  if (pic == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return GestureDetector(
                    key: const Key('signBoard'),
                    // From where the finger came down: corners are small.
                    dragStartBehavior: DragStartBehavior.down,
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (d) {
                      _held = null;
                      if (_rub) {
                        _rubbed.add([_in(d.localPosition)]);
                        return;
                      }
                      var best = 48.0;
                      for (var i = 0; i < 4; i++) {
                        final far = (_on(_c[i]) - d.localPosition).distance;
                        if (far < best) {
                          best = far;
                          _held = i;
                        }
                      }
                    },
                    onPanUpdate: (d) => setState(() {
                      if (_rub) {
                        _rubbed.last.add(_in(d.localPosition));
                      } else if (_held case final i?) {
                        final o =
                            _c[i] +
                            Offset(
                              d.delta.dx / _rect.width,
                              d.delta.dy / _rect.height,
                            );
                        // Corners that cross would fold the picture.
                        _c[i] = Offset(
                          i == 0 || i == 3
                              ? o.dx.clamp(-.4, .4)
                              : o.dx.clamp(.6, 1.4),
                          i < 2 ? o.dy.clamp(-1.0, .4) : o.dy.clamp(.6, 2.0),
                        );
                      }
                    }),
                    onPanEnd: (_) {
                      if (_rub) unawaited(_show());
                    },
                    onPanCancel: () {
                      if (_rub) unawaited(_show());
                    },
                    child: CustomPaint(
                      size: box.biggest,
                      painter: _BoardPainter(
                        pic,
                        _rub ? _square : _c,
                        _rect,
                        context.accent,
                        _rub ? _rubbed : null,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _rub
                  ? 'Сотрите пальцем лишнее вокруг подписи.'
                  : 'Криво сверху или снизу? Тяните углы, пока подпись не '
                        'ляжет вдоль серой черты.',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: SignTool(
                  key: const Key('signCorners'),
                  Icons.crop_free,
                  'Углы',
                  on: !_rub,
                  onTap: () => setState(() => _rub = false),
                ),
              ),
              Expanded(
                child: SignTool(
                  key: const Key('signRub'),
                  Icons.auto_fix_normal,
                  'Ластик',
                  on: _rub,
                  onTap: () => setState(() => _rub = true),
                ),
              ),
              Expanded(
                child: SignTool(
                  key: const Key('signUndo'),
                  Icons.undo,
                  _rub ? 'Отменить' : 'Как было',
                  onTap: _rub
                      ? (_rubbed.isEmpty
                            ? null
                            : () {
                                setState(() => _rubbed.removeLast());
                                unawaited(_show());
                              })
                      : () => setState(() => _c = List.of(_square)),
                ),
              ),
              InkColors(
                value: _color,
                onChanged: (c) {
                  setState(() => _color = c);
                  unawaited(_show());
                },
              ),
              const SizedBox(width: 8),
            ],
          ),
          _slide('Толщина', _thick, -1, 1, (v) {
            _thick = v;
            unawaited(_show());
          }),
          if (widget.photo != null)
            _slide('Линии', _keep, 0, 1, (v) {
              _keep = v;
            }, end: _take),
        ],
      ),
    ),
  );

  Widget _slide(
    String label,
    double v,
    double min,
    double max,
    ValueChanged<double> to, {
    VoidCallback? end,
  }) => Row(
    children: [
      const SizedBox(width: 16),
      SizedBox(
        width: 72,
        child: Text(label, style: TextStyle(color: NColors.textDim)),
      ),
      Expanded(
        child: Slider(
          key: Key('slide_$label'),
          value: v,
          min: min,
          max: max,
          onChanged: (x) => setState(() => to(x)),
          onChangeEnd: end == null ? null : (_) => end(),
        ),
      ),
    ],
  );
}

class _BoardPainter extends CustomPainter {
  final ui.Image pic;
  final List<Offset> c;
  final Rect rect;
  final Color color;
  final List<List<Offset>>? rubbed;
  const _BoardPainter(this.pic, this.c, this.rect, this.color, this.rubbed);

  @override
  void paint(Canvas canvas, Size size) {
    final guide = Paint()..color = const Color(0x40000000);
    for (final y in [rect.center.dy, rect.bottom]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guide);
    }
    Offset on(Offset o) =>
        rect.topLeft + Offset(o.dx * rect.width, o.dy * rect.height);
    final w = pic.width.toDouble(), h = pic.height.toDouble();
    final to = [for (final o in c) on(o)];
    final m = Homography.between([
      Offset.zero,
      Offset(w, 0),
      Offset(w, h),
      Offset(0, h),
    ], to);
    if (m != null) {
      final v = m.m;
      canvas
        ..save()
        ..transform(
          Float64List.fromList([
            v[0], v[3], 0, v[6], //
            v[1], v[4], 0, v[7], //
            0, 0, 1, 0, //
            v[2], v[5], 0, v[8],
          ]),
        )
        ..drawImage(
          pic,
          Offset.zero,
          Paint()..filterQuality = FilterQuality.medium,
        )
        ..restore();
    }
    if (rubbed case final all?) {
      final p = Paint()
        ..color = const Color(0x66FF8A80)
        ..strokeWidth = rect.width * .035
        ..strokeCap = StrokeCap.round;
      for (final l in all) {
        canvas.drawPoints(ui.PointMode.polygon, [for (final o in l) on(o)], p);
      }
      return;
    }
    canvas.drawPath(
      Path()..addPolygon(to, true),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x55000000),
    );
    for (final o in to) {
      paintKnob(canvas, o, color);
    }
  }

  @override
  bool shouldRepaint(_BoardPainter old) => true;
}
