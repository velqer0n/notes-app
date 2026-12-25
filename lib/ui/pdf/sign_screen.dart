/// Signing a document (a PDF or a photo) and marking a copy of it. The
/// document itself stays, the signed one lies beside it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:pdfrx/pdfrx.dart';

import '../../data/ink.dart';
import '../../data/models.dart';
import '../../data/pdf_pages.dart';
import '../../data/pdf_stamp.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show decryptToTemp, shareAttachment;
import 'pdf_reader.dart' show askPdfPassword;
import 'sign_make.dart';
import 'sign_parts.dart';

/// Whether [a] can be signed or marked.
bool isPaper(Attachment a) => isPdf(a) || a.kind == AttachmentKind.image;

Future<void> signPaper(BuildContext context, Node node, Attachment a) =>
    _open(context, node, a, (p) => SignScreen(paper: p));

Future<void> markPaper(BuildContext context, Node node, Attachment a) =>
    _open(context, node, a, (p) => MarkScreen(paper: p));

Future<void> _open(
  BuildContext context,
  Node node,
  Attachment a,
  Widget Function(Paper) screen,
) async {
  Paper? paper;
  try {
    paper = await Paper.open(context, node, a);
  } catch (e) {
    if (context.mounted) showSnack(context, 'Документ не открылся: $e');
    return;
  }
  if (paper == null) return;
  if (!context.mounted) return paper.close();
  final done = await Navigator.push<Attachment>(
    context,
    MaterialPageRoute(builder: (_) => screen(paper!)),
  );
  final locked = paper.locked;
  await paper.close();
  if (done == null || !context.mounted) return;
  Toasts.instance.show(
    'Готово: «${done.name}» во вложениях, исходный не тронут'
    '${locked ? '. Пароля на новом файле нет' : ''}',
    action: ToastAction('ПОДЕЛИТЬСЯ', () {
      if (context.mounted) unawaited(shareAttachment(context, done));
    }),
  );
}

/// The document being signed: pages as pictures, and making the new file.
class Paper {
  final Vault vault;
  final Node node;
  final Attachment file;
  final Directory temp;
  final PdfDocument? _doc;
  final ui.Image? _photo;
  final String? _password;
  Paper._(
    this.vault,
    this.node,
    this.file,
    this.temp,
    this._doc,
    this._photo,
    this._password,
  );

  static Future<Paper?> open(
    BuildContext context,
    Node node,
    Attachment a,
  ) async {
    final vault = context.vault;
    final services = context.services;
    if (!isPdf(a)) {
      final f = await decryptToTemp(context, a);
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        await f.readAsBytes(),
      );
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          final k = math.min(1.0, 4000 / math.max(w, h));
          return ui.TargetImageSize(
            width: math.max(1, (w * k).round()),
            height: math.max(1, (h * k).round()),
          );
        },
      );
      final im = (await codec.getNextFrame()).image;
      codec.dispose();
      return Paper._(vault, node, a, await services.tempDir(), null, im, null);
    }
    final temp = await services.tempDir();
    await preparePdf(temp);
    String? word;
    var gaveUp = false, asked = false;
    try {
      final doc = await openVaultPdf(
        vault,
        a,
        password: () async {
          if (!context.mounted) return null;
          if (asked) showSnack(context, 'Пароль не подошёл');
          asked = true;
          word = await askPdfPassword(context);
          gaveUp = word == null;
          return word;
        },
      );
      return Paper._(vault, node, a, temp, doc, null, word);
    } catch (_) {
      if (gaveUp) return null;
      rethrow;
    }
  }

  bool get isPhoto => _photo != null;
  bool get locked => _password != null;
  int get pages => _doc?.pages.length ?? 1;

  /// Shape of page [i] as it is seen.
  Size size(int i) => _doc == null
      ? Size(_photo!.width.toDouble(), _photo.height.toDouble())
      : Size(_doc.pages[i].width, _doc.pages[i].height);

  Future<ui.Image> picture(int i, {double side = 1800}) async {
    if (_doc == null) return _photo!.clone();
    final p = _doc.pages[i];
    final k = side / math.max(p.width, p.height);
    final im = await p.render(
      fullWidth: p.width * k,
      fullHeight: p.height * k,
      backgroundColor: 0xFFFFFFFF,
    );
    if (im == null) throw const FormatException('страница не открылась');
    final done = await im.createImage();
    im.dispose();
    return done;
  }

  /// Whether an electronic signature is inside: a change breaks it.
  Future<bool> sealed() async {
    final d = _doc;
    return d != null && await hasSeal(d);
  }

  String _name(String what, String ext) {
    final n = file.name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '');
    return '${n.trim().isEmpty ? 'Документ' : n} ($what).$ext';
  }

  Future<Attachment> _add(Uint8List bytes, String name) async {
    final f = File(
      '${temp.path}/signed_${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await f.writeAsBytes(bytes, flush: true);
      return await vault.addFileAttachment(
        vault.get(node.id) ?? node,
        f,
        kind: isPhoto ? AttachmentKind.image : AttachmentKind.file,
        name: name,
      );
    } finally {
      if (await f.exists()) await f.delete();
    }
  }

  Future<Attachment> sign(List<Stamp> stamps) async {
    final d = _doc;
    if (d == null) {
      final im = await _paint(_photo!, (c, s) async {
        for (final x in stamps) {
          final pic = await inkImage(x.ink, x.color);
          paintStamp(c, pic, x, Offset.zero & s);
          pic.dispose();
        }
      });
      return _add(im, _name('подписан', 'jpg'));
    }
    // A copy of its own: the shown one stays as it was.
    final copy = await openVaultPdf(
      vault,
      file,
      password: () async => _password,
    );
    try {
      return await _add(await stampPdf(copy, stamps), _name('подписан', 'pdf'));
    } finally {
      await copy.dispose();
    }
  }

  /// A copy with [mark] across every page. Pages become pictures: words laid
  /// over a page could be taken off again.
  Future<Attachment> mark(
    PaperMark mark, {
    void Function(double done)? progress,
  }) async {
    if (_doc == null) {
      final im = await _paint(_photo!, (c, s) async => mark.paint(c, s));
      return _add(im, _name('с пометкой', 'jpg'));
    }
    final files = <File>[];
    try {
      for (var i = 0; i < pages; i++) {
        final page = await picture(i, side: 2200);
        final bytes = await _paint(page, (c, s) async => mark.paint(c, s));
        page.dispose();
        final f = File(
          '${temp.path}/mark_${DateTime.now().microsecondsSinceEpoch}_$i.jpg',
        );
        files.add(f);
        await f.writeAsBytes(bytes);
        progress?.call((i + 1) / pages * .8);
      }
      final out = File(
        '${temp.path}/mark_${DateTime.now().microsecondsSinceEpoch}.pdf',
      );
      files.add(out);
      await photosToPdf(
        files.sublist(0, pages),
        out,
        progress: (v) => progress?.call(.8 + v * .2),
      );
      return await _add(await out.readAsBytes(), _name('с пометкой', 'pdf'));
    } finally {
      for (final f in files) {
        if (await f.exists()) await f.delete();
      }
    }
  }

  static Future<Uint8List> _paint(
    ui.Image under,
    Future<void> Function(Canvas c, Size s) over,
  ) async {
    final rec = ui.PictureRecorder();
    final s = Size(under.width.toDouble(), under.height.toDouble());
    final c = Canvas(rec)
      ..drawColor(Colors.white, BlendMode.src)
      ..drawImage(under, Offset.zero, Paint());
    await over(c, s);
    final im = await rec.endRecording().toImage(under.width, under.height);
    final raw = (await im.toByteData())!.buffer;
    im.dispose();
    return jpegOf(raw, under.width, under.height);
  }

  Future<void> close() async {
    _photo?.dispose();
    await _doc?.dispose();
  }
}

/// [s] on the page lying in [page] of the canvas.
void paintStamp(Canvas c, ui.Image pic, Stamp s, Rect page) {
  final w = s.size * page.width;
  c
    ..save()
    ..translate(
      page.left + s.at.dx * page.width,
      page.top + s.at.dy * page.height,
    )
    ..rotate(s.angle);
  paintImage(
    canvas: c,
    rect: Rect.fromCenter(
      center: Offset.zero,
      width: w,
      height: w * s.ink.height / s.ink.width,
    ),
    image: pic,
    fit: BoxFit.fill,
    filterQuality: FilterQuality.medium,
  );
  c.restore();
}

/// Words across a copy, in rows.
class PaperMark {
  final String text;

  /// 0..1: how dark, how large.
  final double strength, size;
  const PaperMark(this.text, {this.strength = .4, this.size = .4});

  void paint(Canvas c, Size s) {
    final t = text.trim();
    if (t.isEmpty) return;
    final px = math.min(s.width, s.height) * (.025 + .05 * size);
    TextPainter words(Paint p) => TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: px,
          fontWeight: FontWeight.w600,
          foreground: p,
          letterSpacing: 0,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final a = .12 + .5 * strength;
    // A light edge, so it is seen on dark places too.
    final edge = words(
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = px * .1
        ..color = Colors.white.withValues(alpha: a),
    );
    final fill = words(
      Paint()..color = const Color(0xFF3A3A3A).withValues(alpha: a),
    );
    final step = Offset(fill.width + px * 2.2, px * 3.2);
    final far = s.longestSide * .8;
    c
      ..save()
      ..clipRect(Offset.zero & s)
      ..translate(s.width / 2, s.height / 2)
      ..rotate(-math.pi / 6);
    var row = 0;
    for (var y = -far; y < far; y += step.dy, row++) {
      // Every other row begins elsewhere: no clean strip is left.
      for (
        var x = -far - (row.isOdd ? step.dx / 2 : 0);
        x < far;
        x += step.dx
      ) {
        edge.paint(c, Offset(x, y));
        fill.paint(c, Offset(x, y));
      }
    }
    c.restore();
    edge.dispose();
    fill.dispose();
  }
}

/// Shows «Сохраняю» while [work] goes; null when it failed (said).
Future<T?> _saving<T>(
  BuildContext context,
  Future<T> Function(ValueNotifier<double?> done) work,
) async {
  final done = ValueNotifier<double?>(null);
  final nav = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Сохраняю'),
          content: ValueListenableBuilder(
            valueListenable: done,
            builder: (_, v, _) => LinearProgressIndicator(value: v),
          ),
        ),
      ),
    ),
  );
  try {
    return await context.services.whileBusy(() => work(done));
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не получилось: $e');
    return null;
  } finally {
    if (nav.mounted) nav.pop();
  }
}

/// The page shown, and turning over to another.
class _PageShown extends ChangeNotifier {
  final Paper paper;
  _PageShown(this.paper);
  int page = 0;
  ui.Image? image;
  bool _gone = false;

  Future<void> go(int i) async {
    page = i;
    image?.dispose();
    image = null;
    notifyListeners();
    try {
      final im = await paper.picture(i);
      if (_gone || page != i) return im.dispose();
      image = im;
      notifyListeners();
    } catch (_) {}
  }

  @override
  void dispose() {
    _gone = true;
    image?.dispose();
    super.dispose();
  }
}

Widget _pager(_PageShown p, void Function(int) go) => p.paper.pages < 2
    ? const SizedBox.shrink()
    : Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            key: const Key('signPrev'),
            tooltip: 'Предыдущая страница',
            icon: const Icon(Icons.chevron_left),
            onPressed: p.page == 0 ? null : () => go(p.page - 1),
          ),
          Text('${p.page + 1} из ${p.paper.pages}'),
          IconButton(
            key: const Key('signNext'),
            tooltip: 'Следующая страница',
            icon: const Icon(Icons.chevron_right),
            onPressed: p.page + 1 == p.paper.pages
                ? null
                : () => go(p.page + 1),
          ),
        ],
      );

// ----------------------------------------------------------------- signing

class SignScreen extends StatefulWidget {
  final Paper paper;
  const SignScreen({super.key, required this.paper});
  @override
  State<SignScreen> createState() => _SignScreenState();
}

class _Placed {
  Stamp stamp;
  ui.Image pic;
  _Placed(this.stamp, this.pic);
}

enum _Hold { none, move, knob }

class _SignScreenState extends State<SignScreen> {
  late final _shown = _PageShown(widget.paper);
  final _view = PaperView();
  final _all = <_Placed>[];
  _Placed? _sel;
  _Hold _hold = _Hold.none;
  final _way = FingerWay();
  double _scale = 1, _turn = 0;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_shown.go(0));
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  @override
  void dispose() {
    for (final p in _all) {
      p.pic.dispose();
    }
    _shown.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    if (await widget.paper.sealed()) {
      if (!mounted) return;
      if (!await confirm(
        context,
        'В документе уже есть ЭЦП',
        message:
            'Если поставить подпись поверх, в новом файле ЭЦП станет '
            'недействительной. Исходный файл останется как есть.',
        ok: 'ВСЁ РАВНО',
      )) {
        if (mounted) Navigator.pop(context);
        return;
      }
    }
    if (mounted) await _put();
  }

  Future<void> _put() async {
    final s = await pickSign(context);
    if (s == null || !mounted) return;
    final pic = await inkImage(s.ink, s.color);
    if (!mounted) return pic.dispose();
    final p = widget.paper.size(_shown.page);
    // Low on the page, no higher than a tenth of it.
    final size = math.min(
      .34,
      .1 * p.height / p.width * s.ink.width / s.ink.height,
    );
    setState(() {
      _sel = _Placed(
        Stamp(
          s.ink,
          color: s.color,
          page: _shown.page,
          at: const Offset(.65, .78),
          size: size,
        ),
        pic,
      );
      _all.add(_sel!);
      _view.reset();
    });
  }

  bool _here(_Placed p) => p.stamp.page == null || p.stamp.page == _shown.page;

  Rect get _rect {
    final s = widget.paper.size(_shown.page);
    return _view.rect(_size, s.width, s.height);
  }

  /// The point [at] of the screen as [p] sees it: from its middle, unturned.
  Offset _toward(_Placed p, Offset at) {
    final r = _rect, s = p.stamp;
    final d =
        at - Offset(r.left + s.at.dx * r.width, r.top + s.at.dy * r.height);
    final c = math.cos(-s.angle), n = math.sin(-s.angle);
    return Offset(d.dx * c - d.dy * n, d.dx * n + d.dy * c);
  }

  Size _half(_Placed p) {
    final w = p.stamp.size * _rect.width / 2;
    return Size(w, w * p.stamp.ink.height / p.stamp.ink.width);
  }

  bool _on(_Placed p, Offset at) {
    final d = _toward(p, at), h = _half(p);
    // A small one still has to be caught by a finger.
    return d.dx.abs() < math.max(28, h.width + 8) &&
        d.dy.abs() < math.max(28, h.height + 8);
  }

  void _start(ScaleStartDetails d) {
    _scale = 1;
    _turn = 0;
    _hold = _Hold.none;
    final at = _way.start(d);
    if (_sel case final s? when _here(s)) {
      final h = _half(s);
      final knob = Offset(h.width, h.height) + const Offset(6, 6);
      if ((_toward(s, at) - knob).distance < 28) {
        _hold = _Hold.knob;
        return;
      }
      if (_on(s, at)) {
        _hold = _Hold.move;
        return;
      }
    }
    final hit = _all.reversed.where((p) => _here(p) && _on(p, at)).firstOrNull;
    if (hit == null) return;
    setState(() => _sel = hit);
    _hold = _Hold.move;
  }

  void _update(ScaleUpdateDetails d) => setState(() {
    final by = _way.step(d);
    final p = _sel;
    if (_hold == _Hold.none || p == null) {
      _view.pinch(_size, d.localFocalPoint, by, d.scale / _scale);
      _scale = d.scale;
      return;
    }
    final r = _rect, s = p.stamp;
    if (_hold == _Hold.knob) {
      final mid = Offset(
        r.left + s.at.dx * r.width,
        r.top + s.at.dy * r.height,
      );
      final to = d.localFocalPoint - mid;
      final h = _half(p);
      final diag = math.atan2(h.height, h.width);
      final w = 2 * (to.distance - 8) * math.cos(diag);
      p.stamp = s.copyWith(
        size: (w / r.width).clamp(.03, 1.5),
        angle: _level(to.direction - diag),
      );
      return;
    }
    p.stamp = s.copyWith(
      at: Offset(
        (s.at.dx + by.dx / r.width).clamp(0, 1),
        (s.at.dy + by.dy / r.height).clamp(0, 1),
      ),
      size: (s.size * d.scale / _scale).clamp(.03, 1.5),
      angle: s.angle + d.rotation - _turn,
    );
    _scale = d.scale;
    _turn = d.rotation;
  });

  /// Almost level is level.
  double _level(double a) {
    final x = math.atan2(math.sin(a), math.cos(a));
    return x.abs() < .035 ? 0 : x;
  }

  Future<void> _fix() async {
    final p = _sel;
    if (p == null) return;
    final r = await Navigator.push<(Ink, int)>(
      context,
      MaterialPageRoute(
        builder: (_) => SignEditor(ink: p.stamp.ink, color: p.stamp.color),
      ),
    );
    if (r == null || !mounted) return;
    final pic = await inkImage(r.$1, r.$2);
    if (!mounted) return pic.dispose();
    setState(() {
      p.pic.dispose();
      p.pic = pic;
      p.stamp = p.stamp.copyWith(ink: r.$1, color: r.$2);
    });
  }

  Future<void> _save() async {
    final done = await _saving(
      context,
      (_) => widget.paper.sign([for (final p in _all) p.stamp]),
    );
    if (done == null || !mounted) return;
    Navigator.pop(context, done);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _all.isEmpty,
    onPopInvokedWithResult: (popped, _) async {
      if (popped) return;
      final nav = Navigator.of(context);
      if (await confirm(
        context,
        'Выйти без сохранения?',
        ok: 'ВЫЙТИ',
        danger: true,
      )) {
        setState(_all.clear);
        WidgetsBinding.instance.addPostFrameCallback((_) => nav.pop());
      }
    },
    child: ListenableBuilder(
      listenable: _shown,
      builder: (context, _) {
        final sel = _sel != null && _here(_sel!) ? _sel : null;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Подписать'),
            actions: [
              TextButton(
                key: const Key('signSave'),
                onPressed: _all.isEmpty ? null : _save,
                child: const Text('СОХРАНИТЬ'),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      _size = box.biggest;
                      return Listener(
                        onPointerDown: _way.down,
                        child: GestureDetector(
                          key: const Key('signPage'),
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => setState(() {
                            _sel = _all.reversed
                                .where(
                                  (p) => _here(p) && _on(p, d.localPosition),
                                )
                                .firstOrNull;
                          }),
                          onScaleStart: _start,
                          onScaleUpdate: _update,
                          onScaleEnd: (_) {
                            final p = _sel;
                            if (_hold == _Hold.none || p == null) return;
                            setState(
                              () => p.stamp = p.stamp.copyWith(
                                angle: _level(p.stamp.angle),
                              ),
                            );
                          },
                          child: ClipRect(
                            child: CustomPaint(
                              size: box.biggest,
                              painter: _PagePainter(
                                _shown.image,
                                _rect,
                                [
                                  for (final p in _all)
                                    if (_here(p)) p,
                                ],
                                sel,
                                context.accent,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                _pager(_shown, (i) => unawaited(_shown.go(i))),
                if (sel != null)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      InkColors(
                        value: sel.stamp.color,
                        onChanged: (c) async {
                          final pic = await inkImage(sel.stamp.ink, c);
                          if (!mounted) return pic.dispose();
                          setState(() {
                            sel.pic.dispose();
                            sel.pic = pic;
                            sel.stamp = sel.stamp.copyWith(color: c);
                          });
                        },
                      ),
                    ],
                  ),
                Row(
                  children: [
                    Expanded(
                      child: SignTool(
                        key: const Key('signAdd'),
                        Icons.draw_outlined,
                        'Подпись',
                        onTap: _put,
                      ),
                    ),
                    Expanded(
                      child: SignTool(
                        key: const Key('signFix'),
                        Icons.tune,
                        'Поправить',
                        onTap: sel == null ? null : _fix,
                      ),
                    ),
                    if (widget.paper.pages > 1)
                      Expanded(
                        child: SignTool(
                          key: const Key('signEvery'),
                          Icons.copy_all,
                          'На всех',
                          on: sel != null && sel.stamp.page == null,
                          onTap: sel == null
                              ? null
                              : () => setState(() {
                                  final here = sel.stamp.page == null
                                      ? _shown.page
                                      : null;
                                  sel.stamp = sel.stamp.copyWith(
                                    page: () => here,
                                  );
                                }),
                        ),
                      ),
                    Expanded(
                      child: SignTool(
                        key: const Key('signDrop'),
                        Icons.delete_outline,
                        'Убрать',
                        onTap: sel == null
                            ? null
                            : () => setState(() {
                                _all.remove(sel);
                                sel.pic.dispose();
                                _sel = null;
                              }),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _PagePainter extends CustomPainter {
  final ui.Image? page;
  final Rect rect;
  final List<_Placed> all;
  final _Placed? sel;
  final Color color;
  const _PagePainter(this.page, this.rect, this.all, this.sel, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(rect, Paint()..color = Colors.white);
    if (page case final im?) {
      paintImage(
        canvas: canvas,
        rect: rect,
        image: im,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      );
    }
    for (final p in all) {
      paintStamp(canvas, p.pic, p.stamp, rect);
    }
    final p = sel;
    if (p == null) return;
    final s = p.stamp;
    final w = s.size * rect.width, h = w * s.ink.height / s.ink.width;
    final frame = Rect.fromCenter(
      center: Offset.zero,
      width: w + 12,
      height: h + 12,
    );
    canvas
      ..save()
      ..translate(
        rect.left + s.at.dx * rect.width,
        rect.top + s.at.dy * rect.height,
      )
      ..rotate(s.angle)
      ..drawRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.black54,
      );
    paintKnob(canvas, frame.bottomRight, color, icon: Icons.open_in_full);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PagePainter old) => true;
}

// ------------------------------------------------------------------ marking

class MarkScreen extends StatefulWidget {
  final Paper paper;
  const MarkScreen({super.key, required this.paper});
  @override
  State<MarkScreen> createState() => _MarkScreenState();
}

class _MarkScreenState extends State<MarkScreen> {
  late final _shown = _PageShown(widget.paper);
  final _text = TextEditingController(
    text: 'Копия для … ${DateFormat('dd.MM.yyyy').format(DateTime.now())}',
  );
  double _strength = .4, _size = .4;

  PaperMark get _mark =>
      PaperMark(_text.text, strength: _strength, size: _size);

  @override
  void initState() {
    super.initState();
    // The first thing to type is whom it is for.
    final i = _text.text.indexOf('…');
    _text.selection = TextSelection(baseOffset: i, extentOffset: i + 1);
    unawaited(_shown.go(0));
  }

  @override
  void dispose() {
    _shown.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final mark = _mark;
    if (mark.text.contains('…')) {
      showSnack(context, 'Вместо «…» напишите, для кого эта копия');
      return;
    }
    final done = await _saving(
      context,
      (p) => widget.paper.mark(mark, progress: (v) => p.value = v),
    );
    if (done != null && mounted) Navigator.pop(context, done);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Водяной знак'),
      actions: [
        TextButton(
          key: const Key('markSave'),
          onPressed: _text.text.trim().isEmpty ? null : _save,
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    ),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _shown,
        builder: (context, _) => Column(
          children: [
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: AspectRatio(
                    aspectRatio: widget.paper.size(_shown.page).aspectRatio,
                    child: CustomPaint(
                      painter: _MarkPainter(_shown.image, _mark),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
            _pager(_shown, (i) => unawaited(_shown.go(i))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: TextField(
                key: const Key('markText'),
                controller: _text,
                maxLength: 60,
                decoration: InputDecoration(
                  labelText: 'Что написать',
                  helperText: widget.paper.isPhoto
                      ? 'Снять знак с копии нельзя, исходное фото останется'
                      : 'Страницы станут картинками, чтобы знак не сняли',
                  helperMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            for (final (label, v, to) in [
              ('Заметность', _strength, (double v) => _strength = v),
              ('Размер', _size, (double v) => _size = v),
            ])
              Row(
                children: [
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 92,
                    child: Text(
                      label,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: v,
                      onChanged: (x) => setState(() => to(x)),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  final ui.Image? page;
  final PaperMark mark;
  const _MarkPainter(this.page, this.mark);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    if (page case final im?) {
      paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: im,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      );
    }
    mark.paint(canvas, size);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => true;
}
