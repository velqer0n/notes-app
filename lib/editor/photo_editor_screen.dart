import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/page_fix.dart' show PageSource;
import '../data/vault.dart';
import '../services/extra_part.dart';
import '../ui/parts.dart';
import '../ui/app_scope.dart';
import '../ui/dialogs/dialogs.dart' show showSnack;
import '../ui/theme.dart';
import '../ui/widgets/attachments_view.dart' show EncryptedImage;
import '../ui/widgets/media_notes.dart' show openNotesWith;
import '../ui/widgets/toasts.dart';
import 'editor_widgets.dart';
import 'figure_cut.dart';
import 'photo_edit.dart';
import 'photo_paint.dart';
import 'photo_sets.dart';
import 'smart_cut.dart';

/// What came out of the editor: the file that now shows the result, and
/// whether it is a new one next to the old.
typedef EditedPhoto = ({Attachment file, bool fresh});

/// Opens [a] of [node] in the photo editor; null: nothing was saved.
Future<EditedPhoto?> editPhoto(BuildContext context, Node node, Attachment a) =>
    Navigator.push<EditedPhoto>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PhotoEditorScreen(node: node, attachment: a),
      ),
    );

/// Opens a page of a comic in the editor. It is no file of the note: what
/// comes out is given to [save]. True: saved.
Future<bool> editPage(
  BuildContext context,
  Node node,
  PageSource page,
  Future<void> Function(File f) save,
) async =>
    await Navigator.push<EditedPhoto>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PhotoEditorScreen(
          node: node,
          attachment: Attachment(
            id: newId(),
            kind: AttachmentKind.image,
            name: page.name,
            size: 0,
            createdAt: DateTime.now(),
          ),
          read: page.read,
          save: save,
        ),
      ),
    ) !=
    null;

enum _Tool {
  crop(Icons.crop_rotate, 'Обрезка'),
  cut(Icons.gesture, 'Вырезать'),
  filter(Icons.auto_awesome, 'Фильтры'),
  tone(Icons.tune, 'Цвет'),
  draw(Icons.brush, 'Кисть'),
  hide(Icons.grid_on, 'Мозаика'),
  text(Icons.title, 'Текст'),
  sticker(Icons.emoji_emotions, 'Наклейки'),
  heal(Icons.healing, 'Пятна'),
  spot(Icons.center_focus_strong, 'Местами'),
  frame(Icons.filter_frames, 'Рамка');

  final IconData icon;
  final String label;
  const _Tool(this.icon, this.label);
}

/// What a finger does while cutting out.
enum _Cut { smart, hand, add, erase }

class PhotoEditorScreen extends StatefulWidget {
  final Node node;
  final Attachment attachment;

  /// Of a picture that is not a file of its own: where it comes from and
  /// where it goes. There is no draft of such a one.
  final Future<Uint8List> Function()? read;
  final Future<void> Function(File f)? save;
  const PhotoEditorScreen({
    super.key,
    required this.node,
    required this.attachment,
    this.read,
    this.save,
  });

  /// Tests put their own here.
  static FigureNet Function() figureNet = OnnxFigureNet.new;

  @override
  State<PhotoEditorScreen> createState() => PhotoEditorScreenState();
}

class PhotoEditorScreenState extends State<PhotoEditorScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  PhotoRenderer? _r;
  String? _error;

  PhotoEdit _edit = const PhotoEdit();
  final _undo = <PhotoEdit>[], _redo = <PhotoEdit>[];

  /// The state before the change going on (a slider held, a stroke drawn).
  PhotoEdit? _from;

  /// What was there when the editor opened.
  PhotoEdit _opened = const PhotoEdit();

  _Tool _tool = _Tool.crop;
  bool _compare = false;
  String? _busy;

  // The view: zoom and shift of the picture on the screen.
  double _zoom = 1;
  Offset _pan = Offset.zero;
  Size _view = Size.zero;

  /// The crop tool: the frame fills the screen (else the whole photo does).
  bool _near = true;
  (double, Offset) _fitFrom = (1, Offset.zero), _fitTo = (1, Offset.zero);
  late final _fit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(_fitting);

  /// Moves the photo on while a side of the frame is held at the edge.
  Timer? _beyond;

  /// Four corners being put on a page or a screen, in parts of the photo's
  /// sides, and the edit they were begun with.
  List<Offset>? _quad;
  PhotoEdit? _quadFrom;
  int? _corner;

  /// A line drawn along what must be level: waited for, then drawn.
  bool _levels = false;
  (Offset, Offset)? _line;

  DateTime _tapped = DateTime(0);

  /// The row under the photo in the crop tool: 'ratio', 'tilt', 'tall', 'wide'.
  String _cropTab = 'ratio';

  // Tools.
  _Cut _cut = _Cut.smart;
  List<Offset> _lasso = [];
  double _brush = 0.04;
  CutMask? _maskWork;
  FigureCutter? _cutter;

  /// The user has already mended a cut by a tap: no need to tell of it.
  static bool _knowsTap = false;
  bool _maskSending = false;
  LayerKind _penKind = LayerKind.pen, _coverKind = LayerKind.mosaic;

  /// Mosaic and blur have a button of their own below.
  LayerKind get _pen => _tool == _Tool.hide ? _coverKind : _penKind;
  bool get _pens => _tool == _Tool.draw || _tool == _Tool.hide;
  bool _rubber = false;
  Color _penColor = swatches[2];
  double _penSize = 0.012;
  Layer? _drawing;
  int? _picked;
  Tone _tone = Tone.bright;

  /// 'tone', 'curves', 'hues', 'only'.
  String _toneTab = 'tone';
  int _curveOf = 0;
  int _hueOf = 0;
  double _healSize = 0.02;
  int? _spot;
  int _spotValue = 0;
  void Function(Color c)? _pipette;
  Offset? _finger;
  String? _grip;
  Map<String, ui.Image> _filterTiles = {};

  PhotoEdit get edit => _edit;

  @override
  void initState() {
    super.initState();
    Toasts.instance.raise(true);
    WidgetsBinding.instance.addObserver(this);
  }

  bool _started = false;
  late Vault _vault;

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
    WidgetsBinding.instance.removeObserver(this);
    _draftTimer?.cancel();
    _beyond?.cancel();
    _fit.dispose();
    if (_cutter case final c?) unawaited(c.close().catchError((Object _) {}));
    _r?.dispose();
    Toasts.instance.raise(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_saveDraft());
  }

  Attachment get _a => widget.attachment;

  Future<void> _open() async {
    try {
      // An edited photo opens as it was, with what was changed on top.
      var saved = _a.orig == null ? null : await _vault.readEdit(_a.id);
      final bytes =
          await (widget.read?.call() ??
              _vault.readAttachment(saved == null ? _a.id : _a.orig!));
      final draft = await _vault.readEdit(_a.id, draft: true);
      final r = await PhotoRenderer.open(await PhotoRenderer.decode(bytes));
      if (!mounted) return r.dispose();
      PhotoEdit read(Map j) {
        try {
          return PhotoEdit.fromJson(j);
        } catch (_) {
          return const PhotoEdit();
        }
      }

      final start = saved == null ? const PhotoEdit() : read(saved);
      final now = draft == null ? start : read(draft);
      for (final id in {...start.photos, ...now.photos}) {
        try {
          r.pictures[id] = await PhotoRenderer.decode(
            await _vault.readAttachment(id),
            side: 1600,
          );
        } catch (_) {
          // A picture deleted since: left out.
        }
      }
      await r.prepare(now);
      if (!mounted) return r.dispose();
      setState(() {
        _r = r;
        _opened = start;
        _edit = now;
        if (draft != null) _undo.add(start);
      });
      if (draft != null) {
        Toasts.instance.show(
          'Продолжаем прошлую правку',
          action: ToastAction('СБРОСИТЬ', () async {
            if (!mounted) return;
            _undo.clear();
            _redo.clear();
            _show(_opened);
            await _vault.writeEdit(_a.id, null, draft: true);
          }),
        );
      }
      if (_gif(bytes)) {
        Toasts.instance.show('Картинка движется: сохранится один кадр');
      }
      unawaited(_makeTiles());
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  static bool _gif(Uint8List b) =>
      b.length > 4 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46;

  /// The photo under each ready filter, small.
  Future<void> _makeTiles() async {
    final r = _r;
    if (r == null) return;
    final k = 150 / math.max(r.source.width, r.source.height);
    final w = math.max(1, (r.source.width * k).round());
    final h = math.max(1, (r.source.height * k).round());
    final tiles = <String, ui.Image>{};
    for (final f in ['', ...filters.keys]) {
      tiles[f] = r.shaded(
        Look(filter: f),
        w: w,
        h: h,
      );
    }
    if (mounted) setState(() => _filterTiles = tiles);
  }

  // -------------------------------------------------------------- steps

  /// A change that is not finished (a slider still moves).
  void _live(PhotoEdit e) {
    _from ??= _edit;
    setState(() => _edit = e);
    // By a slider, not by a finger on the photo.
    if (_touching == 0) _refit(smooth: false);
  }

  /// The change is done: one step for «Отменить».
  void _done() {
    final from = _from;
    _from = null;
    if (from == null || identical(from, _edit)) return;
    setState(() {
      _undo.add(from);
      if (_undo.length > 100) _undo.removeAt(0);
      _redo.clear();
    });
    _draftSoon();
  }

  void _set(PhotoEdit e) {
    _from ??= _edit;
    setState(() => _edit = e);
    _refit();
    _done();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    await _r?.prepare(_edit);
  }

  void _show(PhotoEdit e) {
    setState(() {
      _edit = e;
      _from = null;
      if (_picked != null && _picked! >= e.layers.length) _picked = null;
      if (_spot != null && _spot! >= e.spots.length) _spot = null;
    });
    _refit();
    unawaited(_prepare());
    _draftSoon();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_edit);
    _show(_undo.removeLast());
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_edit);
    _show(_redo.removeLast());
  }

  bool get _changed => !identical(_edit, _opened) && _undo.isNotEmpty;

  Timer? _draftTimer;
  void _draftSoon() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 2), _saveDraft);
  }

  Future<void> _saveDraft() async {
    _draftTimer?.cancel();
    if (_closed || _r == null || widget.save != null) return;
    await _vault.writeEdit(
      _a.id,
      _changed ? (_quadFrom ?? _edit).toJson() : null,
      draft: true,
    );
  }

  bool _closed = false;

  Future<void> _leave() async {
    if (_quad != null) return _quadOff();
    if (_busy != null) return;
    if (!_changed) {
      _closed = true;
      _draftTimer?.cancel();
      Navigator.pop(context);
      return;
    }
    final drop = await askLeave(context, later: widget.save == null);
    if (drop == null || !mounted) return;
    if (drop) {
      _closed = true;
      _draftTimer?.cancel();
      await _vault.writeEdit(_a.id, null, draft: true);
      await _vault.dropEditPictures(_a.id, keep: _opened.photos);
    } else {
      await _saveDraft();
      _closed = true;
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _savePage(
    PhotoRenderer r,
    Future<void> Function(File f) save,
  ) async {
    final services = context.services;
    setState(() => _busy = 'Сохраняю…');
    try {
      final img = await r.render(_edit);
      try {
        await withPhotoFile<void>(services, img, (f, _) => save(f));
      } finally {
        img.dispose();
      }
      _closed = true;
      await _vault.dropEditPictures(_a.id);
      if (mounted) Navigator.pop(context, (file: _a, fresh: false));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      final full = '$e'.contains('No space') || '$e'.contains('errno = 28');
      showSnack(
        context,
        full ? 'Не хватает места на телефоне' : 'Страница не сохранилась',
        color: NColors.danger,
      );
    }
  }

  Future<void> _save() async {
    final r = _r;
    if (r == null || _busy != null) return;
    if (_edit.isPlain && !_changed) {
      Toasts.instance.show('Пока ничего не изменено');
      return;
    }
    if (widget.save case final save?) return _savePage(r, save);
    final how = await askSave(
      context,
      notes: openNotesWith(_vault, _a).length,
      here: widget.node.displayTitle,
    );
    if (how == null || !mounted) return;
    final services = context.services;
    setState(() => _busy = 'Сохраняю…');
    try {
      final img = await r.render(_edit);
      final res = await withPhotoFile<EditedPhoto>(services, img, (
        f,
        ext,
      ) async {
        final base = _a.origName ?? _a.name;
        if (how.how == SaveAs.fresh) {
          final now = await _vault.addEdited(
            widget.node,
            _a,
            f,
            photoName(
              editedName(base, widget.node.attachments.map((x) => x.name)),
              ext,
            ),
          );
          await _vault.dropEditPictures(_a.id, keep: _opened.photos);
          return (file: now, fresh: true);
        }
        final keep = how.how == SaveAs.replace;
        final now = await _vault.replaceEdited(
          widget.node,
          _a,
          f,
          name: photoName(base, ext),
          everywhere: how.everywhere,
          keep: keep,
        );
        // With the untouched photo at hand the edit can be gone on with.
        await _vault.writeEdit(now.id, keep ? _edit.toJson() : null);
        if (now.id == _a.id) {
          await _vault.dropEditPictures(
            _a.id,
            keep: keep ? _edit.photos : const {},
          );
        }
        return (file: now, fresh: false);
      });
      img.dispose();
      _closed = true;
      _draftTimer?.cancel();
      await _vault.writeEdit(_a.id, null, draft: true);
      Toasts.instance.show(
        res.fresh ? 'Сохранено новым фото' : 'Фото заменено',
      );
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      // The photo itself is replaced only after the new one is written.
      if (mounted) {
        setState(() => _busy = null);
        final full = '$e'.contains('No space') || '$e'.contains('errno = 28');
        showSnack(
          context,
          full
              ? 'Не хватает места на телефоне. Фото не изменилось'
              : 'Не получилось сохранить: $e',
        );
      }
    }
  }

  // ------------------------------------------------------------- places

  bool get _wholeShown => _tool == _Tool.crop && !_compare;

  Size get _shownSize {
    final r = _r!;
    if (_compare) return r.size;
    return _wholeShown ? _edit.frameSize(r.size) : _edit.outSize(r.size);
  }

  /// Where the picture is on the screen.
  Rect _rect() {
    final s = _shownSize;
    final room = _wholeShown ? _cropRoom : 8.0;
    final box = Size(
      math.max(20, _view.width - room * 2),
      math.max(20, _view.height - room * 2),
    );
    final k = math.min(box.width / s.width, box.height / s.height) * _zoom;
    return Rect.fromCenter(
      center: _view.center(Offset.zero) + _pan,
      width: s.width * k,
      height: s.height * k,
    );
  }

  @visibleForTesting
  Rect get pictureRect => _rect();

  static const _cropRoom = 20.0;

  /// The frame of the crop tool on the screen.
  Rect _cropBox() {
    final r = _rect(), c = _edit.crop;
    return Rect.fromLTRB(
      r.left + c.left * r.width,
      r.top + c.top * r.height,
      r.left + c.right * r.width,
      r.top + c.bottom * r.height,
    );
  }

  /// The zoom and the shift with which the frame fills the screen.
  (double, Offset) _fitted() {
    if (!_near || _view.isEmpty) return (1, Offset.zero);
    final s = _shownSize, c = _edit.crop;
    final w = math.max(20.0, _view.width - _cropRoom * 2);
    final h = math.max(20.0, _view.height - _cropRoom * 2);
    final k = math.min(w / s.width, h / s.height);
    final z = math.min(
      w / (s.width * c.width * k),
      h / (s.height * c.height * k),
    );
    return (
      z,
      Offset(
        (0.5 - c.center.dx) * s.width * k * z,
        (0.5 - c.center.dy) * s.height * k * z,
      ),
    );
  }

  /// Brings the frame of the crop tool back to fill the screen.
  void _refit({bool smooth = true}) {
    if (_tool != _Tool.crop || _r == null || _quad != null) return;
    _fitTo = _fitted();
    if (smooth) {
      _fitFrom = (_zoom, _pan);
      unawaited(_fit.forward(from: 0));
    } else {
      _fit.stop();
      _zoom = _fitTo.$1;
      _pan = _fitTo.$2;
    }
  }

  void _fitting() {
    final t = Curves.easeOutCubic.transform(_fit.value);
    setState(() {
      _zoom = _fitFrom.$1 + (_fitTo.$1 - _fitFrom.$1) * t;
      _pan = Offset.lerp(_fitFrom.$2, _fitTo.$2, t)!;
    });
  }

  /// Where the photo itself is on the screen, without the fields around it.
  Rect _photoRect() {
    final r = _rect();
    return _wholeShown || _compare
        ? r
        : _edit.inner(_r!.size, r.size).shift(r.topLeft);
  }

  /// From the screen to the turned photo, 0…1.
  Offset _toFrame(Offset p) {
    final r = _photoRect();
    final u = Offset((p.dx - r.left) / r.width, (p.dy - r.top) / r.height);
    if (_wholeShown) return u;
    final c = _edit.crop;
    return Offset(c.left + u.dx * c.width, c.top + u.dy * c.height);
  }

  /// From the screen to the photo itself, in parts of its width.
  Offset _toPhoto(Offset p) {
    final src = _r!.size, f = _edit.frameSize(src);
    final u = _toFrame(p);
    return PhotoEdit.unmapPoint(
          _edit.matrix(src),
          Offset(u.dx * f.width, u.dy * f.height),
        ) /
        src.width;
  }

  /// From the photo (parts of its width) to the screen.
  Offset _toScreen(Offset q) {
    final src = _r!.size, f = _edit.frameSize(src);
    final p = PhotoEdit.mapPoint(_edit.matrix(src), q * src.width);
    var u = Offset(p.dx / f.width, p.dy / f.height);
    if (!_wholeShown) {
      final c = _edit.crop;
      u = Offset((u.dx - c.left) / c.width, (u.dy - c.top) / c.height);
    }
    final r = _photoRect();
    return Offset(r.left + u.dx * r.width, r.top + u.dy * r.height);
  }

  /// How many of the photo's widths one screen pixel is, about [p].
  double _photoPerPixel(Offset p) =>
      (_toPhoto(p + const Offset(10, 0)) - _toPhoto(p)).distance / 10;

  // ------------------------------------------------------------ gestures

  Offset? _down;
  int _fingers = 0;

  /// Fingers on the picture; after a pinch the one that stays longer does
  /// not draw.
  int _touching = 0;
  bool _pinched = false;
  double _zoom0 = 1;
  Offset _pan0 = Offset.zero, _focal0 = Offset.zero;
  Layer? _layer0;

  void _start(ScaleStartDetails d) {
    if (_r == null || _busy != null) return;
    final p = d.pointerCount == 1
        ? (_down ?? d.localFocalPoint)
        : d.localFocalPoint;
    _fingers = d.pointerCount;
    _fit.stop();
    _zoom0 = _zoom;
    _pan0 = _pan;
    _focal0 = d.localFocalPoint;
    _crop0 = _edit.crop;
    _box0 = _tool == _Tool.crop ? _cropBox() : Rect.zero;
    _layer0 = _picked == null ? null : _edit.layers[_picked!];
    if (_fingers > 1) return _cancelStroke();
    if (_pinched) {
      _fingers = 0;
      return;
    }
    if (_pipette != null) return;
    final q = _toPhoto(p);
    switch (_tool) {
      case _Tool.crop when _quad != null:
        _takeCorner(p);
      case _Tool.crop when _levels:
        _line = (p, p);
      case _Tool.crop:
        _grip = _gripAt(p);
        _focal0 = p;
        _frame0 = _toFrame(p);
      case _Tool.cut:
        _finger = p;
        if (_cut == _Cut.smart || _cut == _Cut.hand) {
          _lasso = [q];
        } else {
          _maskWork = (_edit.mask ?? _fullMask()).copy();
          _maskAt = q;
          _brushMask(q);
        }
      case _Tool.draw || _Tool.hide:
        if (_rubber) {
          _rub(q);
        } else {
          _drawing = Layer(
            _pen,
            points: [q],
            color: _penColor,
            size:
                _penSize *
                (_pen == LayerKind.marker ||
                        _pen == LayerKind.blur ||
                        _pen == LayerKind.mosaic
                    ? 3
                    : 1),
          );
        }
      case _Tool.text || _Tool.sticker:
        final hit = _layerAt(p);
        if (hit != null) {
          setState(() => _picked = hit);
          _layer0 = _edit.layers[hit];
        }
      case _Tool.heal:
        _finger = p;
        _healNow = [(q.dx, q.dy, _healSize)];
      case _Tool.spot:
        final i = _spotAt(p);
        if (i != null) setState(() => _spot = i);
        _grip = i == null ? null : 'spot';
      case _Tool.filter || _Tool.tone || _Tool.frame:
        break;
    }
    setState(() {});
  }

  void _cancelStroke() {
    _beyond?.cancel();
    _beyond = null;
    setState(() {
      _lasso = [];
      _drawing = null;
      _finger = null;
      _healNow = [];
      _grip = null;
      _corner = null;
      _line = null;
      if (_maskWork != null) {
        _maskWork = null;
        unawaited(_r!.setMask(_edit.mask));
      }
    });
  }

  void _update(ScaleUpdateDetails d) {
    if (_r == null || _busy != null) return;
    if (d.pointerCount > 1 && _fingers == 1) {
      // A second finger came: it was not a stroke after all.
      _cancelStroke();
      _fingers = d.pointerCount;
      _zoom0 = _zoom;
      _pan0 = _pan;
      _focal0 = d.localFocalPoint;
      _crop0 = _edit.crop;
      _box0 = _tool == _Tool.crop ? _cropBox() : Rect.zero;
      return;
    }
    if (_fingers == 0 || d.pointerCount < _fingers) return;
    final p = d.localFocalPoint;
    if (_fingers > 1) {
      if (_tool == _Tool.crop && _quad == null) {
        return _pinchCrop(p, d.scale);
      }
      final l = _layer0;
      if (l != null && (_tool == _Tool.text || _tool == _Tool.sticker)) {
        final move = _toPhoto(p) - _toPhoto(_focal0);
        _changeLayer(
          l.copyWith(
            size: (l.size * d.scale).clamp(0.008, 3.0),
            angle: l.angle + (_mirrored ? -d.rotation : d.rotation),
            at: l.at + move,
          ),
        );
        return;
      }
      final z = (_zoom0 * d.scale).clamp(1.0, 12.0);
      final mid = _view.center(Offset.zero);
      setState(() {
        _zoom = z;
        // What was between the fingers stays there.
        _pan = z == 1
            ? Offset.zero
            : p - mid - (_focal0 - mid - _pan0) * (z / _zoom0);
      });
      return;
    }
    if (_pipette != null) {
      setState(() => _finger = p);
      return;
    }
    final q = _toPhoto(p);
    switch (_tool) {
      case _Tool.crop when _quad != null:
        _moveCorner(p);
      case _Tool.crop when _levels:
        setState(() => _line = (_line?.$1 ?? p, p));
      case _Tool.crop:
        if (_grip == 'm') return _moveUnder(p);
        _dragCrop(_toFrame(p));
        _stretch(p);
      case _Tool.cut:
        _finger = p;
        if (_lasso.isNotEmpty) {
          if ((q - _lasso.last).distance > _photoPerPixel(p) * 2) {
            setState(() => _lasso = [..._lasso, q]);
          } else {
            setState(() {});
          }
        } else if (_maskWork != null) {
          _brushMask(q);
        }
      case _Tool.draw || _Tool.hide:
        if (_rubber) return _rub(q);
        final l = _drawing;
        if (l == null) return;
        final free =
            l.kind == LayerKind.pen ||
            l.kind == LayerKind.marker ||
            l.kind == LayerKind.blur ||
            l.kind == LayerKind.mosaic;
        if (free && (q - l.points.last).distance < _photoPerPixel(p) * 1.5) {
          return;
        }
        setState(
          () => _drawing = l.copyWith(
            points: free ? [...l.points, q] : [l.points.first, q],
          ),
        );
      case _Tool.text || _Tool.sticker:
        final l = _layer0;
        if (l == null) return _slide(p);
        _changeLayer(l.copyWith(at: l.at + _toPhoto(p) - _toPhoto(_focal0)));
      case _Tool.heal:
        _finger = p;
        final (x, y, r) = _healNow.last;
        if ((q - Offset(x, y)).distance > r * 0.8) {
          _healNow = [..._healNow, (q.dx, q.dy, _healSize)];
        }
        setState(() {});
      case _Tool.spot:
        if (_grip != 'spot' || _spot == null) return _slide(p);
        _changeSpot((s) => s.copyWith(x: q.dx, y: q.dy));
      case _Tool.filter || _Tool.tone || _Tool.frame:
        _slide(p);
    }
  }

  void _slide(Offset p) {
    if (_zoom <= 1) return;
    setState(() => _pan = _pan0 + p - _focal0);
  }

  void _end(ScaleEndDetails d) {
    if (_r == null || _busy != null) return;
    if (d.pointerCount > 0) return;
    if (_fingers != 1) {
      _done();
      _refit();
      return;
    }
    if (_pipette != null) {
      final p = _finger ?? _down;
      if (p != null) unawaited(_takeColor(p));
      return;
    }
    switch (_tool) {
      case _Tool.crop when _quad != null:
        _corner = null;
        _finger = null;
      case _Tool.crop when _levels:
        _level();
      case _Tool.crop:
        _grip = null;
        _beyond?.cancel();
        _beyond = null;
        _done();
        _refit();
      case _Tool.cut:
        _finger = null;
        if (_maskWork != null) {
          final m = _maskWork!;
          _maskWork = null;
          _set(_edit.copyWith(mask: () => m));
        } else if (_lasso.isNotEmpty) {
          unawaited(_finishLasso());
        }
      case _Tool.draw || _Tool.hide:
        final l = _drawing;
        _drawing = null;
        if (_rubber) {
          _done();
        } else if (l != null &&
            (l.points.length > 1 ||
                l.kind == LayerKind.pen ||
                l.kind == LayerKind.marker)) {
          _set(_edit.copyWith(layers: [..._edit.layers, l]));
        }
      case _Tool.heal:
        _finger = null;
        final add = _healNow;
        _healNow = [];
        if (add.isNotEmpty) {
          _set(_edit.copyWith(heals: [..._edit.heals, ...add]));
        }
      case _Tool.spot:
        _grip = null;
        _done();
      case _Tool.text || _Tool.sticker:
      case _Tool.filter || _Tool.tone || _Tool.frame:
        _done();
    }
    setState(() {});
  }

  /// A tap, when no drag came of the finger.
  void _tap(Offset p) {
    if (_r == null || _busy != null) return;
    if (_pipette != null) {
      unawaited(_takeColor(p));
      return;
    }
    // Where a single tap does nothing, two bring the place nearer.
    if (_tool == _Tool.filter ||
        _tool == _Tool.tone ||
        _tool == _Tool.frame ||
        _pens && !_rubber) {
      final now = DateTime.now();
      final twice = now.difference(_tapped).inMilliseconds < 350;
      _tapped = twice ? DateTime(0) : now;
      if (twice) _nearer(p);
      return;
    }
    final q = _toPhoto(p);
    switch (_tool) {
      case _Tool.text || _Tool.sticker:
        setState(() => _picked = _layerAt(p));
      case _Tool.heal:
        _set(_edit.copyWith(heals: [..._edit.heals, (q.dx, q.dy, _healSize)]));
      case _Tool.spot:
        final i = _spotAt(p);
        if (i != null) {
          setState(() => _spot = i);
        } else {
          _addSpot(q);
        }
      case _Tool.draw || _Tool.hide:
        if (_rubber) {
          _rub(q);
          _done();
        }
      case _Tool.cut:
        if (_cut == _Cut.smart) {
          unawaited(_tapFigure(q));
        } else if (_cut == _Cut.add || _cut == _Cut.erase) {
          _maskWork = (_edit.mask ?? _fullMask()).copy();
          _maskAt = q;
          _brushMask(q);
          final m = _maskWork!;
          _maskWork = null;
          _set(_edit.copyWith(mask: () => m));
        }
      default:
        break;
    }
  }

  void _nearer(Offset p) => setState(() {
    if (_zoom > 1.01) {
      _zoom = 1;
      _pan = Offset.zero;
    } else {
      const k = 3.0;
      _pan = (p - _view.center(Offset.zero)) * (1 - k);
      _zoom = k;
    }
  });

  Future<void> _takeColor(Offset p) async {
    final r = _r!, q = _toPhoto(p) * r.size.width;
    final px = await r.pixels();
    final x = q.dx.round().clamp(0, r.source.width - 1);
    final y = q.dy.round().clamp(0, r.source.height - 1);
    final i = (y * r.source.width + x) * 4;
    final take = _pipette;
    if (!mounted) return;
    setState(() {
      _pipette = null;
      _finger = null;
    });
    take?.call(Color.fromARGB(255, px[i], px[i + 1], px[i + 2]));
  }

  // ------------------------------------------------------------- corners

  void _quadOn() {
    final from = _edit;
    setState(() {
      _levels = false;
      _quadFrom = from;
      _quad =
          from.quad ??
          const [
            Offset(0.12, 0.12),
            Offset(0.88, 0.12),
            Offset(0.88, 0.88),
            Offset(0.12, 0.88),
          ];
      // The photo as it is, only turned.
      _edit = from.copyWith(
        quad: () => null,
        tilt: 0,
        tall: 0,
        wide: 0,
        crop: const Rect.fromLTWH(0, 0, 1, 1),
      );
      _zoom = 1;
      _pan = Offset.zero;
      _fit.stop();
    });
  }

  void _quadOff() {
    final from = _quadFrom;
    if (from == null) return;
    setState(() {
      _edit = from;
      _quad = _quadFrom = null;
      _corner = null;
      _finger = null;
    });
    _refit(smooth: false);
  }

  void _quadDone() {
    final q = _quad;
    if (q == null) return;
    _quadOff();
    const all = Rect.fromLTWH(0, 0, 1, 1);
    final whole = [all.topLeft, all.topRight, all.bottomRight, all.bottomLeft];
    final none = [for (var i = 0; i < 4; i++) (q[i] - whole[i]).distance]
        .every((d) => d < 0.004);
    _set(
      _edit.copyWith(
        quad: () => none ? null : q,
        tilt: 0,
        tall: 0,
        wide: 0,
        crop: all,
        ratio: () => null,
        exact: () => null,
        round: false,
      ),
    );
  }

  /// A corner, from parts of the photo's sides to the screen.
  Offset _cornerAt(Offset q) {
    final s = _r!.size;
    return _toScreen(Offset(q.dx, q.dy * s.height / s.width));
  }

  Offset _cornerFrom = Offset.zero;

  void _takeCorner(Offset p) {
    _corner = null;
    var near = 70.0;
    for (final (i, q) in _quad!.indexed) {
      final d = (_cornerAt(q) - p).distance;
      if (d < near) {
        near = d;
        _corner = i;
        _cornerFrom = _cornerAt(q) - p;
      }
    }
    if (_corner != null) _finger = p + _cornerFrom;
  }

  void _moveCorner(Offset p) {
    final i = _corner;
    if (i == null) return _slide(p);
    // The corner keeps its distance from the finger: it is not covered.
    final s = _r!.size, u = _toPhoto(p + _cornerFrom);
    final q = [..._quad!]
      ..[i] = Offset(
        u.dx.clamp(0.0, 1.0),
        (u.dy * s.width / s.height).clamp(0.0, 1.0),
      );
    if (!PhotoEdit.fitQuad(q)) return;
    setState(() {
      _quad = q;
      _finger = _cornerAt(q[i]);
    });
  }

  /// The line drawn becomes level, or upright when it was nearer to that.
  void _level() {
    final l = _line;
    _line = null;
    if (l == null || (l.$2 - l.$1).distance < 40) return;
    final a = (l.$2 - l.$1).direction * 180 / math.pi;
    final off = a - (a / 90).round() * 90;
    _levels = false;
    _cropTab = 'tilt';
    _set(
      _edit.copyWith(
        tilt: (((_edit.tilt - off) * 10).round() / 10).clamp(-45.0, 45.0),
      ),
    );
  }

  /// «Свой размер»: the picture exactly so many pixels.
  Future<void> _ownSize() async {
    final phone = View.of(context).display.size;
    final now = _edit.exact ?? _edit.outSize(_r!.size);
    final got = await showDialog<(Size, bool)>(
      context: context,
      builder: (_) => _SizeDialog(now: now, phone: phone),
    );
    if (got == null || !mounted) return;
    final (size, fields) = got;
    final r = size.width / size.height;
    var e = _edit.copyWith(
      exact: () => size,
      field: () => fields ? r : null,
      round: false,
    );
    if (!fields) {
      e = e.copyWith(ratio: () => r);
      e = e.copyWith(crop: e.cropFor(r, _r!.size));
    }
    _set(e);
  }

  // ---------------------------------------------------------------- crop

  Rect _crop0 = Rect.zero;
  Offset _frame0 = Offset.zero;
  Rect _box0 = Rect.zero;

  /// The photo goes after the finger, the frame stays where it is.
  void _moveUnder(Offset p) {
    final r = _box0, c = _crop0;
    final d = Offset(
      (p.dx - _focal0.dx) / r.width * c.width,
      (p.dy - _focal0.dy) / r.height * c.height,
    );
    _keepBox(
      Offset(
        (c.left - d.dx).clamp(0.0, 1 - c.width),
        (c.top - d.dy).clamp(0.0, 1 - c.height),
      ),
      1,
    );
  }

  /// Two fingers make the photo larger or smaller under the frame.
  void _pinchCrop(Offset p, double scale) {
    final c = _crop0, b = _box0;
    final least = math.max(c.width, c.height);
    final most = math.max(least, math.min(c.width, c.height) / 0.04);
    final k = scale.clamp(least, most);
    // The place of the photo between the fingers stays there.
    final x = c.left + (_focal0.dx - b.left) / b.width * c.width;
    final y = c.top + (_focal0.dy - b.top) / b.height * c.height;
    final w = c.width / k, h = c.height / k;
    _keepBox(
      Offset(
        (x - (p.dx - b.left) / b.width * w).clamp(0.0, 1 - w),
        (y - (p.dy - b.top) / b.height * h).clamp(0.0, 1 - h),
      ),
      k,
    );
  }

  /// The crop from [at], [k] times less than it was, in the frame that does
  /// not move on the screen.
  void _keepBox(Offset at, double k) {
    final b = _box0;
    final w = _crop0.width / k, h = _crop0.height / k;
    final size = Size(b.width / w, b.height / h);
    _live(_edit.copyWith(crop: Rect.fromLTWH(at.dx, at.dy, w, h)));
    setState(() {
      _zoom = _zoom0 * k;
      _pan =
          Offset(
            b.left - at.dx * size.width + size.width / 2,
            b.top - at.dy * size.height + size.height / 2,
          ) -
          _view.center(Offset.zero);
    });
  }

  /// Which way the finger holds the frame beyond the edge of the screen.
  bool _pulls(Offset p) {
    const near = _cropRoom - 6;
    final g = _grip ?? '', c = _edit.crop;
    return g.contains('l') && p.dx < near && c.left > 0 ||
        g.contains('r') && p.dx > _view.width - near && c.right < 1 ||
        g.contains('t') && p.dy < near && c.top > 0 ||
        g.contains('b') && p.dy > _view.height - near && c.bottom < 1;
  }

  /// A side of the frame at the edge of the screen: the photo becomes smaller
  /// by itself so that there is somewhere to pull it.
  void _stretch(Offset p) {
    _pullAt = p;
    if (!_pulls(p)) {
      _beyond?.cancel();
      _beyond = null;
      return;
    }
    _beyond ??= Timer.periodic(const Duration(milliseconds: 16), (t) {
      if (!mounted || !_pulls(_pullAt) || _zoom < 0.4) {
        t.cancel();
        _beyond = null;
        return;
      }
      const k = 0.985;
      final b = _cropBox(), g = _grip!;
      // The side across from the held one stays.
      final a =
          Offset(
            g.contains('l') ? b.right : b.left,
            g.contains('t') ? b.bottom : b.top,
          ) -
          _view.center(Offset.zero);
      _zoom *= k;
      _pan = a - (a - _pan) * k;
      _dragCrop(_toFrame(_pullAt));
    });
  }

  Offset _pullAt = Offset.zero;

  /// Which side or corner of the frame is held: letters l t r b, or «m».
  String _gripAt(Offset p) {
    final box = _cropBox();
    const near = 30.0;
    if (!box.inflate(near).contains(p)) return 'm';
    // On a small frame the middle still can be held.
    final x = math.min(near, box.width / 3), y = math.min(near, box.height / 3);
    final s = StringBuffer();
    if (p.dx < box.left + x) s.write('l');
    if (p.dx > box.right - x) s.write('r');
    if (p.dy < box.top + y) s.write('t');
    if (p.dy > box.bottom - y) s.write('b');
    return s.isEmpty ? 'm' : '$s';
  }

  void _dragCrop(Offset now) {
    final g = _grip!, d = now - _frame0, c = _crop0;
    if (g == 'm') {
      final x = (c.left + d.dx).clamp(0.0, 1 - c.width);
      final y = (c.top + d.dy).clamp(0.0, 1 - c.height);
      return _live(
        _edit.copyWith(crop: Rect.fromLTWH(x, y, c.width, c.height)),
      );
    }
    const min = 0.04;
    var l = c.left, t = c.top, r = c.right, b = c.bottom;
    if (g.contains('l')) l = (l + d.dx).clamp(0.0, r - min);
    if (g.contains('r')) r = (r + d.dx).clamp(l + min, 1.0);
    if (g.contains('t')) t = (t + d.dy).clamp(0.0, b - min);
    if (g.contains('b')) b = (b + d.dy).clamp(t + min, 1.0);
    if (_edit.ratio case final ratio?) {
      final f = _edit.frameSize(_r!.size);
      // Width of the frame for one of its height, in its own parts.
      final k = ratio * f.height / f.width;
      var w = r - l, h = b - t;
      if (g == 't' || g == 'b') {
        w = h * k;
      } else if (g == 'l' || g == 'r') {
        h = w / k;
      } else {
        w / k > h ? h = w / k : w = h * k;
      }
      // Grows from the side that is not held; as far as there is room.
      final fx = g.contains('l')
          ? r
          : g.contains('r')
          ? l
          : c.center.dx;
      final fy = g.contains('t')
          ? b
          : g.contains('b')
          ? t
          : c.center.dy;
      final roomX = g.contains('l')
          ? fx
          : g.contains('r')
          ? 1 - fx
          : 2 * math.min(fx, 1 - fx);
      final roomY = g.contains('t')
          ? fy
          : g.contains('b')
          ? 1 - fy
          : 2 * math.min(fy, 1 - fy);
      final s = math.min(1.0, math.min(roomX / w, roomY / h));
      w *= s;
      h *= s;
      l = g.contains('l')
          ? fx - w
          : g.contains('r')
          ? fx
          : fx - w / 2;
      t = g.contains('t')
          ? fy - h
          : g.contains('b')
          ? fy
          : fy - h / 2;
      r = l + w;
      b = t + h;
    }
    _live(_edit.copyWith(crop: Rect.fromLTRB(l, t, r, b)));
  }

  void _ratio(double? r, {bool round = false}) {
    var e = _edit.copyWith(ratio: () => r, round: round, exact: () => null);
    if (r != null) e = e.copyWith(crop: e.cropFor(r, _r!.size));
    _set(e);
  }

  // ------------------------------------------------------------- cut out

  Offset _maskAt = Offset.zero;

  (int, int) get _maskSize {
    final s = _r!.source;
    final k = math.min(1.0, 1280 / math.max(s.width, s.height));
    return (
      math.max(8, (s.width * k).round()),
      math.max(8, (s.height * k).round()),
    );
  }

  /// With nothing cut out yet the whole photo is kept.
  CutMask _fullMask() {
    final (w, h) = _maskSize;
    final m = CutMask(w, h);
    m.a.fillRange(0, m.a.length, 255);
    return m;
  }

  void _brushMask(Offset q) {
    final m = _maskWork!;
    strokeMask(
      m,
      _maskAt.dx * m.w,
      _maskAt.dy * m.w,
      q.dx * m.w,
      q.dy * m.w,
      _brush / _zoom / 2 * m.w,
      add: _cut == _Cut.add,
    );
    _maskAt = q;
    setState(() {});
    if (_maskSending) return;
    _maskSending = true;
    unawaited(_r!.setMask(m.copy()).whenComplete(() => _maskSending = false));
  }

  Future<void> _finishLasso() async {
    final line = _lasso;
    final r = _r!;
    final (w, h) = _maskSize;
    var len = 0.0;
    for (var i = 1; i < line.length; i++) {
      len += (line[i] - line[i - 1]).distance;
    }
    final smart = _cut == _Cut.smart;
    if (line.length < 4 || len < 0.05) {
      setState(() => _lasso = []);
      // A finger that trembled on a tap.
      if (smart && line.isNotEmpty && len < 0.03) await _tapFigure(line.first);
      return;
    }
    if (smart) {
      await _askForNet();
      if (!mounted) return;
      setState(() => _busy = 'Ищу контур…');
    }
    try {
      final px = await r.pixels();
      final sw = r.source.width, sh = r.source.height;
      final pts = [for (final p in line) (p.dx, p.dy * sw / sh)];
      CutMask? found;
      if (smart) {
        try {
          found = await (await _figures()).outline(pts);
        } catch (e) {
          // The network does not run here: by colours, as well as it goes.
          debugPrint('figure net: $e');
        }
      }
      if (!mounted) return;
      var m = found == null || found.isEmpty
          ? await _outline(px, sw, sh, w, h, pts, smart)
          : found;
      if (!mounted) return;
      if (m.isEmpty) {
        Toasts.instance.show('Не получилось: обведите чуть шире');
        return;
      }
      // One more outlined figure joins those already cut out.
      if (_edit.mask case final old? when old.w == w && old.h == h) {
        m = m.copy();
        for (var i = 0; i < m.a.length; i++) {
          if (old.a[i] > m.a[i]) m.a[i] = old.a[i];
        }
      }
      _set(_edit.copyWith(mask: () => m));
    } finally {
      if (mounted) {
        setState(() {
          _lasso = [];
          _busy = null;
        });
      }
    }
  }

  bool _netAsked = false;

  /// Offers the exact way once, while it is not on the phone; without it the
  /// figure is cut out by colours.
  Future<void> _askForNet() async {
    if (_netAsked) return;
    _netAsked = true;
    await partReady(context, ExtraPart.cut);
  }

  Future<FigureCutter> _figures() async {
    if (_cutter case final c?) return c;
    final r = _r!;
    final (w, h) = _maskSize;
    final px = await r.pixels();
    final sw = r.source.width, sh = r.source.height;
    final small = await _shrink(px, sw, sh, w, h);
    return _cutter ??= FigureCutter(PhotoEditorScreen.figureNet(), small, w, h);
  }

  static Future<Uint8List> _shrink(
    Uint8List px,
    int sw,
    int sh,
    int w,
    int h,
  ) => Isolate.run(() => shrinkRgba(px, sw, sh, w, h));

  /// A tap on something extra takes it away whole; on something missing,
  /// brings it back. What to begin with is told by an outline: from one
  /// point it is not clear whether a hat is meant or the whole figure.
  Future<void> _tapFigure(Offset q) async {
    final s = _r!.source;
    final x = q.dx, y = q.dy * s.width / s.height;
    if (x < 0 || y < 0 || x >= 1 || y >= 1) return;
    final (w, h) = _maskSize;
    final old = _edit.mask;
    if (old == null) {
      Toasts.instance.show('Сначала обведите персонажа пальцем');
      return;
    }
    final now = scaleMask(old, w, h);
    setState(() => _busy = 'Смотрю, что здесь…');
    CutMask? m;
    var works = true;
    try {
      m = await (await _figures()).tap(x, y, now);
    } catch (e) {
      debugPrint('figure net: $e');
      works = false;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (m == null || m.isEmpty) {
      Toasts.instance.show(
        !works
            ? ExtraPart.cut.ready
                  ? 'Касанием здесь не выйдет: поправьте кистью'
                  : 'Касание работает с «Точным вырезанием»: скачать можно '
                        'в Настройках, «Дополнительные части»'
            : 'Не понял, что здесь: поправьте кистью',
      );
      return;
    }
    _knowsTap = true;
    _set(_edit.copyWith(mask: () => m));
  }

  static Future<CutMask> _outline(
    Uint8List px,
    int sw,
    int sh,
    int w,
    int h,
    List<(double, double)> pts,
    bool smart,
  ) => Isolate.run(() {
    if (smart) return smartCut(shrinkRgba(px, sw, sh, w, h), w, h, pts);
    final m = CutMask(w, h);
    fillPolygon(m, [for (final (x, y) in pts) (x * w, y * h)]);
    // One pixel of softness, or the edge is a staircase.
    final f = Float32List(m.a.length);
    for (var i = 0; i < f.length; i++) {
      f[i] = m.a[i].toDouble();
    }
    final s = boxBlur(f, w, h, 1);
    for (var i = 0; i < f.length; i++) {
      m.a[i] = s[i].round();
    }
    return m;
  });

  void _invertMask() {
    final m = _edit.mask;
    if (m == null) return;
    final n = m.copy();
    for (var i = 0; i < n.a.length; i++) {
      n.a[i] = 255 - n.a[i];
    }
    _set(_edit.copyWith(mask: () => n));
  }

  /// The frame right around what was cut out.
  void _cropToMask() {
    final m = _edit.mask, box = m?.bounds;
    if (m == null || box == null) return;
    final src = _r!.size, f = _edit.frameSize(src), t = _edit.matrix(src);
    final (l, tt, r, b) = box;
    var out = Rect.fromLTRB(1, 1, 0, 0);
    for (final p in [
      Offset(l / m.w, tt / m.h),
      Offset(r / m.w, tt / m.h),
      Offset(l / m.w, b / m.h),
      Offset(r / m.w, b / m.h),
    ]) {
      final q = PhotoEdit.mapPoint(
        t,
        Offset(p.dx * src.width, p.dy * src.height),
      );
      final x = q.dx / f.width, y = q.dy / f.height;
      out = Rect.fromLTRB(
        math.min(out.left, x),
        math.min(out.top, y),
        math.max(out.right, x),
        math.max(out.bottom, y),
      );
    }
    const pad = 0.01;
    _set(
      _edit.copyWith(
        ratio: () => null,
        round: false,
        crop: Rect.fromLTRB(
          (out.left - pad).clamp(0.0, 0.95),
          (out.top - pad).clamp(0.0, 0.95),
          (out.right + pad).clamp(0.05, 1.0),
          (out.bottom + pad).clamp(0.05, 1.0),
        ),
      ),
    );
    _resetView();
  }

  void _resetView() => setState(() {
    _zoom = 1;
    _pan = Offset.zero;
    _refit(smooth: false);
  });

  // -------------------------------------------------------------- layers

  bool get _mirrored => _edit.flip;

  /// How a new text must be turned to stand upright on the screen.
  double get _upright {
    final a = _edit.turns * math.pi / 2;
    final t = _edit.tilt * math.pi / 180;
    return _edit.flip ? a + t : -(a + t);
  }

  int? _layerAt(Offset p) {
    final src = _r!.size, q = _toPhoto(p);
    for (var i = _edit.layers.length - 1; i >= 0; i--) {
      final l = _edit.layers[i];
      if (!l.movable) continue;
      final s = _r!.layerSize(l, src) / src.width;
      final d = q - l.at;
      final c = math.cos(-l.angle), n = math.sin(-l.angle);
      final x = d.dx * c - d.dy * n, y = d.dx * n + d.dy * c;
      final more = _photoPerPixel(p) * 14;
      if (x.abs() < s.width / 2 + more && y.abs() < s.height / 2 + more) {
        return i;
      }
    }
    return null;
  }

  void _changeLayer(Layer l) {
    final i = _picked;
    if (i == null) return;
    _live(_edit.copyWith(layers: [..._edit.layers]..[i] = l));
  }

  void _addLayer(Layer l) {
    _set(_edit.copyWith(layers: [..._edit.layers, l]));
    setState(() => _picked = _edit.layers.length - 1);
  }

  /// The middle of what is seen, and how wide it is in the photo's widths.
  (Offset, double) _middle() {
    final mid = _view.center(Offset.zero);
    final r = _rect().intersect(Offset.zero & _view);
    return (
      _toPhoto(r.isEmpty ? mid : r.center),
      _photoPerPixel(mid) * (r.isEmpty ? _view.width : r.width),
    );
  }

  Future<void> _addText() async {
    final t = await askLayerText(context, '');
    if (t == null || t.trim().isEmpty || !mounted) return;
    final (at, wide) = _middle();
    _addLayer(
      Layer(
        LayerKind.text,
        text: t.trim(),
        at: at,
        size: wide * 0.09,
        angle: _upright,
        mirrored: _mirrored,
        color: Colors.white,
      ),
    );
  }

  /// Removes the drawn line under the finger.
  void _rub(Offset q) {
    final near = 14 * _photoPerPixel(_view.center(Offset.zero));
    final left = [
      for (final l in _edit.layers)
        if (l.movable || !_touches(l, q, near)) l,
    ];
    if (left.length < _edit.layers.length) {
      _live(_edit.copyWith(layers: left));
    }
  }

  static bool _touches(Layer l, Offset q, double near) {
    final r = l.size / 2 + near;
    var pts = l.points;
    if (pts.length == 2 &&
        (l.kind == LayerKind.rect || l.kind == LayerKind.oval)) {
      final b = Rect.fromPoints(pts[0], pts[1]);
      pts = l.kind == LayerKind.rect
          ? [b.topLeft, b.topRight, b.bottomRight, b.bottomLeft, b.topLeft]
          : [
              for (var i = 0; i <= 24; i++)
                b.center +
                    Offset(
                      math.cos(i * math.pi / 12) * b.width / 2,
                      math.sin(i * math.pi / 12) * b.height / 2,
                    ),
            ];
    }
    for (var i = 0; i < pts.length; i++) {
      final a = pts[math.max(0, i - 1)], d = pts[i] - a;
      final n = d.distanceSquared;
      final k = n == 0
          ? 0.0
          : (((q - a).dx * d.dx + (q - a).dy * d.dy) / n).clamp(0.0, 1.0);
      if ((q - a - d * k).distance < r) return true;
    }
    return false;
  }

  /// A picture for the photo: from this note (cut-out ones are handy) or
  /// from the phone. Returns its key.
  Future<String?> _pickPicture() async {
    final own = [
      for (final a in widget.node.attachments)
        if (a.kind == AttachmentKind.image && a.id != _a.id) a,
    ];
    final services = context.services;
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('pictureFromPhone'),
                leading: Icon(Icons.photo_library, color: c.accent),
                title: const Text('С телефона'),
                onTap: () => Navigator.pop(c, ''),
              ),
              if (own.isNotEmpty)
                Flexible(
                  child: GridView.count(
                    crossAxisCount: 4,
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(8),
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                    children: [
                      for (final a in own)
                        GestureDetector(
                          onTap: () => Navigator.pop(c, a.id),
                          child: EncryptedImage(
                            attachmentId: a.id,
                            cacheWidth: 200,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (id == null || !mounted) return null;
    try {
      var key = id;
      if (id.isEmpty) {
        final f = await services.pickImage(camera: false, compress: true);
        if (f == null) return null;
        key = _vault.editPictureId(_a.id);
        await _vault.storePlainAttachment(f, key);
        await services.discardPicked(f);
      }
      _r!.pictures[key] ??= await PhotoRenderer.decode(
        await _vault.readAttachment(key),
        side: 1600,
      );
      return mounted ? key : null;
    } catch (e) {
      if (mounted) showSnack(context, 'Не получилось открыть картинку');
      return null;
    }
  }

  // --------------------------------------------------------------- spots

  List<Heal> _healNow = [];

  int? _spotAt(Offset p) {
    for (final (i, s) in _edit.spots.indexed) {
      if ((_toScreen(Offset(s.x, s.y)) - p).distance < 28) return i;
    }
    return null;
  }

  void _addSpot(Offset q) {
    if (_edit.spots.length == 4) {
      Toasts.instance.show('Больше четырёх мест не поставить');
      return;
    }
    _set(_edit.copyWith(spots: [..._edit.spots, Spot(q.dx, q.dy, r: 0.2)]));
    setState(() => _spot = _edit.spots.length - 1);
  }

  void _changeSpot(Spot Function(Spot) f) {
    final i = _spot;
    if (i == null) return;
    _live(_edit.copyWith(spots: [..._edit.spots]..[i] = f(_edit.spots[i])));
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) unawaited(_leave());
      },
      child: Theme(
        data: Theme.of(context),
        child: Scaffold(
          backgroundColor: const Color(0xFF141414),
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            backgroundColor: const Color(0xFF141414),
            foregroundColor: Colors.white,
            leading: IconButton(
              key: const Key('editorClose'),
              tooltip: 'Закрыть',
              icon: const Icon(Icons.close),
              onPressed: _leave,
            ),
            actions: [
              IconButton(
                key: const Key('editorUndo'),
                tooltip: 'Отменить',
                color: Colors.white,
                disabledColor: Colors.white24,
                icon: const Icon(Icons.undo),
                onPressed: _undo.isEmpty || _busy != null || _quad != null
                    ? null
                    : undo,
              ),
              IconButton(
                key: const Key('editorRedo'),
                tooltip: 'Вернуть',
                color: Colors.white,
                disabledColor: Colors.white24,
                icon: const Icon(Icons.redo),
                onPressed: _redo.isEmpty || _busy != null || _quad != null
                    ? null
                    : redo,
              ),
              GestureDetector(
                key: const Key('editorCompare'),
                onTapDown: (_) => setState(() => _compare = true),
                onTapUp: (_) => setState(() => _compare = false),
                onTapCancel: () => setState(() => _compare = false),
                child: Tooltip(
                  message: 'Держите: как было',
                  triggerMode: TooltipTriggerMode.manual,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Icon(
                      Icons.compare,
                      color: _compare ? context.accent : Colors.white,
                    ),
                  ),
                ),
              ),
              TextButton(
                key: const Key('editorSave'),
                onPressed: r == null || _busy != null || _quad != null
                    ? null
                    : _save,
                child: Text(
                  'СОХРАНИТЬ',
                  style: TextStyle(
                    color: _quad == null ? context.accent : Colors.white24,
                  ),
                ),
              ),
            ],
          ),
          body: _error != null
              ? const Center(
                  child: Text(
                    'Фото не открылось',
                    style: TextStyle(color: Colors.white70),
                  ),
                )
              : r == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      Expanded(child: _canvas(r)),
                      if (_busy == null)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * 0.42,
                          ),
                          child: SingleChildScrollView(child: _panel()),
                        ),
                      const Divider(height: 1, color: Colors.white12),
                      ToolRow(
                        children: [
                          for (final t in _Tool.values)
                            ToolButton(
                              key: Key('tool_${t.name}'),
                              icon: t.icon,
                              label: t.label,
                              on: t == _tool,
                              onTap: () => _pickTool(t),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  void _pickTool(_Tool t) {
    if (_busy != null) return;
    _cancelStroke();
    _quadOff();
    _levels = false;
    setState(() {
      // The crop tool shows more than the others: the view starts anew.
      if ((t == _Tool.crop) != (_tool == _Tool.crop)) {
        _zoom = 1;
        _pan = Offset.zero;
        _fit.stop();
      }
      _tool = t;
      _picked = null;
      _pipette = null;
      _near = true;
      _refit(smooth: false);
    });
  }

  Widget _canvas(PhotoRenderer r) => LayoutBuilder(
    builder: (context, box) {
      if (_view != box.biggest) {
        _view = box.biggest;
        // The panel below became higher or lower.
        _refit(smooth: false);
      }
      return MediaQuery(
        // A line starts where the finger came down, not some way after.
        data: MediaQuery.of(
          context,
        ).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 4)),
        child: Listener(
          onPointerDown: (e) {
            _down = e.localPosition;
            if (++_touching == 1) _pinched = false;
            if (_touching > 1) _pinched = true;
          },
          onPointerUp: (_) => _touching = math.max(0, _touching - 1),
          onPointerCancel: (_) => _touching = math.max(0, _touching - 1),
          child: GestureDetector(
            key: const Key('editorCanvas'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _tap(d.localPosition),
            onScaleStart: _start,
            onScaleUpdate: _update,
            onScaleEnd: _end,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(child: CustomPaint(painter: _Canvas(this, r))),
                if (_busy != null)
                  Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 3),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              _busy!,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_zoom > 1.01 && (_tool != _Tool.crop || _quad != null))
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: IconButton.filledTonal(
                      tooltip: 'Целиком',
                      icon: const Icon(Icons.fit_screen),
                      onPressed: _resetView,
                    ),
                  ),
                if (_hint case final h?)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 6,
                    child: IgnorePointer(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            child: Text(
                              h,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  String? get _hint {
    if (_busy != null || _compare) return _compare ? 'Как было' : null;
    if (_pipette != null) return 'Коснитесь нужного цвета на фото';
    return switch (_tool) {
      _Tool.crop when _quad != null =>
        _corner == null ? 'Поставьте точки на углы страницы или экрана' : null,
      _Tool.crop when _levels => 'Проведите вдоль горизонта, стены или строки',
      _Tool.cut when _edit.mask == null && _lasso.isEmpty => switch (_cut) {
        _Cut.smart => 'Обведите персонажа примерно, край найдётся сам',
        _Cut.hand => 'Обведите: вырежется точно по линии',
        _Cut.add => null,
        _Cut.erase => 'Стирайте лишнее',
      },
      _Tool.cut
          when _cut == _Cut.smart &&
              _edit.mask != null &&
              _lasso.isEmpty &&
              !_knowsTap =>
        'Коснитесь: лишнее уберётся, пропавшее вернётся',
      _Tool.heal when _edit.heals.isEmpty && _healNow.isEmpty =>
        'Коснитесь пятна или проведите по царапине',
      _Tool.spot when _edit.spots.isEmpty =>
        'Коснитесь места, которое нужно изменить отдельно',
      _ => null,
    };
  }

  // -------------------------------------------------------------- panels

  Widget _panel() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: switch (_tool) {
      _Tool.crop => _cropPanel(),
      _Tool.cut => _cutPanel(),
      _Tool.filter => _filterPanel(),
      _Tool.tone => _tonePanel(),
      _Tool.draw || _Tool.hide => _drawPanel(),
      _Tool.text || _Tool.sticker => _layerPanel(),
      _Tool.heal => _healPanel(),
      _Tool.spot => _spotPanel(),
      _Tool.frame => _framePanel(),
    },
  );

  Widget _chip(String label, bool on, VoidCallback onTap, {Key? key}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ChoiceChip(
          key: key,
          label: Text(label),
          selected: on,
          showCheckmark: false,
          onSelected: (_) => onTap(),
        ),
      );

  Widget _chips(List<Widget> children) => SizedBox(
    height: 46,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: children),
    ),
  );

  Widget _cropPanel() {
    final src = _r!.size, f = _edit.frameSize(src);
    final own = f.width / f.height;
    bool on(double? r) =>
        !_edit.round &&
        (r == null
            ? _edit.ratio == null
            : _edit.ratio != null && (_edit.ratio! - r).abs() < 0.001);
    final s = _edit.outSize(src);
    final whole = _edit.crop == const Rect.fromLTWH(0, 0, 1, 1);
    if (_quad != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: 24,
          children: [
            TextButton(
              key: const Key('quadOff'),
              onPressed: _quadOff,
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              key: const Key('quadAll'),
              onPressed: () => setState(
                () => _quad = const [
                  Offset.zero,
                  Offset(1, 0),
                  Offset(1, 1),
                  Offset(0, 1),
                ],
              ),
              child: const Text('ВСЁ ФОТО'),
            ),
            FilledButton(
              key: const Key('quadDone'),
              onPressed: _quadDone,
              child: const Text('Выпрямить'),
            ),
          ],
        ),
      );
    }
    Widget tab(String id, IconData icon, String label) => ToolButton(
      key: Key('crop_$id'),
      icon: icon,
      label: label,
      width: 68,
      on: _cropTab == id,
      onTap: () => setState(() => _cropTab = id),
    );
    Widget act(IconData icon, String label, VoidCallback? onTap, {Key? key}) =>
        ToolButton(
          key: key,
          icon: icon,
          label: label,
          width: label.length > 10 ? 92 : 68,
          onTap: onTap,
        );
    final (name, value, put) = switch (_cropTab) {
      'tall' => (
        'Перспектива по высоте',
        _edit.tall,
        (double v) => _edit.copyWith(tall: v),
      ),
      'wide' => (
        'Перспектива по ширине',
        _edit.wide,
        (double v) => _edit.copyWith(wide: v),
      ),
      _ => ('Наклон', _edit.tilt, (double v) => _edit.copyWith(tilt: v)),
    };
    final ratio = _cropTab == 'ratio', tilt = _cropTab == 'tilt';
    return Column(
      children: [
        Text(
          '${ratio ? '' : '$name · '}'
          '${s.width.round()} × ${s.height.round()}',
          key: const Key('cropSize'),
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        if (ratio)
          _chips([
            _chip('Свободно', on(null), () => _ratio(null)),
            _chip('Исходное', on(own), () => _ratio(own)),
            _chip(
              'Квадрат',
              on(1),
              () => _ratio(1),
              key: const Key('ratio_square'),
            ),
            _chip('Круг', _edit.round, () => _ratio(1, round: true)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ActionChip(
                key: const Key('ownSize'),
                avatar: const Icon(Icons.edit, size: 18),
                label: Text(
                  _edit.exact == null
                      ? 'Свой размер'
                      : '${_edit.exact!.width.round()} × '
                            '${_edit.exact!.height.round()}',
                ),
                onPressed: _ownSize,
              ),
            ),
            _chip('Постер 2:3', on(2 / 3), () => _ratio(2 / 3)),
            for (final (n, r) in const [
              ('3:4', 3 / 4),
              ('4:3', 4 / 3),
              ('9:16', 9 / 16),
              ('16:9', 16 / 9),
            ])
              _chip(n, on(r), () => _ratio(r)),
          ])
        else
          SizedBox(
            height: 46,
            child: ValueSlider(
              label: name,
              steps: true,
              value: value,
              min: tilt ? -45 : -1,
              max: tilt ? 45 : 1,
              show: tilt ? (v) => '${v.toStringAsFixed(1)}°' : null,
              onChanged: (v) => _live(put(v)),
              onEnd: _done,
            ),
          ),
        ToolRow(
          children: [
            tab('ratio', Icons.aspect_ratio, 'Формат'),
            tab('tilt', Icons.straighten, 'Наклон'),
            act(
              Icons.rotate_90_degrees_cw,
              'Повернуть',
              () => _set(_edit.turnedRight()),
              key: const Key('turnRight'),
            ),
            act(Icons.flip, 'Зеркало', () => _set(_edit.mirrored())),
            act(
              Icons.document_scanner_outlined,
              'По углам',
              _quadOn,
              key: const Key('cropQuad'),
            ),
            ToolButton(
              key: const Key('cropLevel'),
              icon: Icons.horizontal_rule,
              label: 'По линии',
              width: 68,
              on: _levels,
              onTap: () => setState(() => _levels = !_levels),
            ),
            tab('tall', Icons.swap_vert, 'По высоте'),
            tab('wide', Icons.swap_horiz, 'По ширине'),
            act(
              _near ? Icons.zoom_out_map : Icons.zoom_in_map,
              _near ? 'Целиком' : 'Ближе',
              whole
                  ? null
                  : () {
                      setState(() => _near = !_near);
                      _refit();
                    },
              key: const Key('cropNear'),
            ),
            act(
              Icons.flip_camera_android,
              'Вверх ногами',
              () => _set(_edit.turnedRight().turnedRight()),
            ),
            act(
              Icons.restart_alt,
              'Сбросить',
              () => _set(
                _edit.copyWith(
                  turns: 0,
                  flip: false,
                  tilt: 0,
                  tall: 0,
                  wide: 0,
                  crop: const Rect.fromLTWH(0, 0, 1, 1),
                  ratio: () => null,
                  round: false,
                  quad: () => null,
                  exact: () => null,
                  field: () => null,
                ),
              ),
              key: const Key('cropReset'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _cutPanel() {
    final has = _edit.mask != null;
    final brush = _cut == _Cut.add || _cut == _Cut.erase;
    return Column(
      children: [
        ToolRow(
          children: [
            for (final (c, icon, label) in const [
              (_Cut.smart, Icons.auto_fix_high, 'Умно'),
              (_Cut.hand, Icons.gesture, 'Ручкой'),
              (_Cut.add, Icons.add_circle_outline, 'Добавить'),
              (_Cut.erase, Icons.remove_circle_outline, 'Стереть'),
            ])
              ToolButton(
                key: Key('cut_${c.name}'),
                icon: icon,
                label: label,
                on: _cut == c,
                onTap: () => setState(() => _cut = c),
              ),
          ],
        ),
        if (brush)
          ValueSlider(
            label: 'Кисть',
            value: _brush,
            min: 0.005,
            max: 0.2,
            reset: 0.04,
            show: (v) => '${(v * 200).round()}',
            onChanged: (v) => setState(() => _brush = v),
          ),
        if (has) ...[
          _chips([
            for (final (b, label) in const [
              (Backdrop.none, 'Без фона'),
              (Backdrop.blur, 'Размыть фон'),
              (Backdrop.gray, 'Фон ч/б'),
              (Backdrop.color, 'Цвет'),
              (Backdrop.photo, 'Другое фото'),
            ])
              _chip(label, _edit.backdrop == b, () async {
                if (b != Backdrop.photo) {
                  return _set(_edit.copyWith(backdrop: b));
                }
                final p = await _pickPicture();
                if (p != null) {
                  _set(_edit.copyWith(backdrop: b, backPhoto: p));
                }
              }, key: Key('back_${b.name}')),
          ]),
          if (_edit.backdrop == Backdrop.color)
            ColorRow(
              value: _edit.backColor,
              onChanged: (c) => _set(_edit.copyWith(backColor: c)),
              onPipette: () => setState(
                () => _pipette = (c) => _set(_edit.copyWith(backColor: c)),
              ),
            ),
          ToolRow(
            children: [
              ToolButton(
                key: const Key('cutFit'),
                icon: Icons.crop_free,
                label: 'По краям',
                onTap: _cropToMask,
              ),
              ToolButton(
                icon: Icons.invert_colors,
                label: 'Наоборот',
                onTap: _invertMask,
              ),
              ToolButton(
                key: const Key('cutReset'),
                icon: Icons.restart_alt,
                label: 'Сбросить',
                onTap: () => _set(
                  _edit.copyWith(mask: () => null, backdrop: Backdrop.none),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _filterPanel() {
    final look = _edit.look;
    final own = _vault.media.looks;
    return Column(
      children: [
        SizedBox(
          height: 104,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final f in ['', ...filters.keys])
                GestureDetector(
                  key: Key('filter_$f'),
                  onTap: () => _set(
                    _edit.copyWith(look: look.copyWith(filter: f, strength: 1)),
                  ),
                  child: Container(
                    width: 78,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      children: [
                        Container(
                          height: 74,
                          width: 74,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              width: 2,
                              color: look.filter == f
                                  ? context.accent
                                  : Colors.transparent,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: _filterTiles[f] == null
                                ? const ColoredBox(color: Colors.white10)
                                : RawImage(
                                    image: _filterTiles[f],
                                    fit: BoxFit.cover,
                                  ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          f.isEmpty ? 'Без фильтра' : f,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (look.filter.isNotEmpty)
          ValueSlider(
            label: 'Сила',
            value: look.strength,
            min: 0,
            max: 1.5,
            reset: 1,
            onChanged: (v) =>
                _live(_edit.copyWith(look: look.copyWith(strength: v))),
            onEnd: _done,
          ),
        _chips([
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ActionChip(
              key: const Key('lookSave'),
              avatar: const Icon(Icons.bookmark_add, size: 18),
              label: const Text('Запомнить свой'),
              onPressed: look.isPlain
                  ? () => Toasts.instance.show('Сначала поменяйте цвета')
                  : _saveLook,
            ),
          ),
          for (final e in own.entries)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: InputChip(
                label: Text(e.key),
                onPressed: () =>
                    _set(_edit.copyWith(look: Look.fromJson(e.value))),
                onDeleted: () async {
                  own.remove(e.key);
                  await _vault.saveMedia();
                  if (mounted) setState(() {});
                },
              ),
            ),
        ]),
      ],
    );
  }

  Future<void> _saveLook() async {
    final name = await askLayerText(
      context,
      'Мой ${_vault.media.looks.length + 1}',
    );
    if (name == null || name.trim().isEmpty) return;
    _vault.media.looks[name.trim()] = _edit.look.toJson();
    await _vault.saveMedia();
    if (mounted) setState(() {});
  }

  Widget _tonePanel() {
    final look = _edit.look;
    return Column(
      children: [
        _chips([
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ActionChip(
              key: const Key('improve'),
              avatar: const Icon(Icons.auto_fix_high, size: 18),
              label: const Text('Улучшить'),
              onPressed: () async {
                final px = await _r!.pixels();
                if (!mounted) return;
                _set(_edit.copyWith(look: improved(px, _edit.look)));
              },
            ),
          ),
          for (final (id, label) in const [
            ('tone', 'Настройки'),
            ('hues', 'По цветам'),
            ('only', 'Один цвет'),
            ('curves', 'Кривые'),
          ])
            _chip(
              label,
              _toneTab == id,
              () => setState(() => _toneTab = id),
              key: Key('toneTab_$id'),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ActionChip(
              label: const Text('Сбросить'),
              onPressed: () => _set(_edit.copyWith(look: const Look())),
            ),
          ),
        ]),
        ...switch (_toneTab) {
          'hues' => _huesPanel(look),
          'only' => _onlyPanel(look),
          'curves' => _curvesPanel(look),
          _ => [
            _chips([
              for (final t in Tone.values)
                _chip(
                  look[t] == 0
                      ? t.label
                      : '${t.label} ${(look[t] * 100).round()}',
                  _tone == t,
                  () => setState(() => _tone = t),
                  key: Key('tone_${t.name}'),
                ),
            ]),
            ValueSlider(
              key: const Key('toneSlider'),
              label: _tone.label,
              value: look[_tone],
              min: _tone.oneSided ? 0 : -1,
              onChanged: (v) =>
                  _live(_edit.copyWith(look: look.withTone(_tone, v))),
              onEnd: _done,
            ),
          ],
        },
      ],
    );
  }

  List<Widget> _huesPanel(Look look) {
    final h = look.hues[_hueOf];
    Widget slider(String label, int k) => ValueSlider(
      label: label,
      value: h[k],
      onChanged: (v) => _live(
        _edit.copyWith(
          look: look.copyWith(
            hues: [...look.hues]..[_hueOf] = ([...h]..[k] = v),
          ),
        ),
      ),
      onEnd: _done,
    );
    return [
      SizedBox(
        height: 46,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final (i, (name, c)) in hueNames.indexed)
              Tooltip(
                message: name,
                child: GestureDetector(
                  key: Key('hue_$i'),
                  onTap: () => setState(() => _hueOf = i),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: i == _hueOf ? 3 : 1,
                        color: i == _hueOf ? Colors.white : Colors.white24,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      slider('Перекрасить', 0),
      slider('Насыщенность', 1),
      slider('Светлее', 2),
    ];
  }

  List<Widget> _onlyPanel(Look look) {
    void take(Color c) => _set(
      _edit.copyWith(
        look: _edit.look.copyWith(
          onlyHue: () => HSVColor.fromColor(c).hue / 360,
        ),
      ),
    );
    return [
      const Text(
        'Всё станет чёрно-белым, кроме выбранного цвета',
        style: TextStyle(color: Colors.white70, fontSize: 13),
      ),
      Row(
        children: [
          Expanded(
            child: ColorRow(
              value: look.onlyHue == null
                  ? Colors.white
                  : HSVColor.fromAHSV(1, look.onlyHue! * 360, 1, 1).toColor(),
              onChanged: take,
              onPipette: () => setState(() => _pipette = take),
            ),
          ),
          if (look.onlyHue != null)
            IconButton(
              tooltip: 'Убрать',
              color: Colors.white,
              icon: const Icon(Icons.close),
              onPressed: () => _set(
                _edit.copyWith(look: look.copyWith(onlyHue: () => null)),
              ),
            ),
        ],
      ),
      if (look.onlyHue != null)
        ValueSlider(
          label: 'Близкие цвета',
          value: look.onlyWidth,
          min: 0.02,
          max: 0.3,
          reset: 0.08,
          show: (v) => '${(v * 333).round()}',
          onChanged: (v) =>
              _live(_edit.copyWith(look: look.copyWith(onlyWidth: v))),
          onEnd: _done,
        ),
    ];
  }

  List<Widget> _curvesPanel(Look look) => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 12),
        Expanded(
          child: CurveBox(
            key: ValueKey('curve_$_curveOf'),
            points: look.curves[_curveOf],
            color: const [
              Colors.white,
              Color(0xFFFF5252),
              Color(0xFF69F0AE),
              Color(0xFF64B5F6),
            ][_curveOf],
            onChanged: (p) => _live(
              _edit.copyWith(
                look: _edit.look.copyWith(
                  curves: [..._edit.look.curves]..[_curveOf] = p,
                ),
              ),
            ),
            onEnd: _done,
          ),
        ),
        Column(
          children: [
            for (final (i, n) in const [
              'Все',
              'Красный',
              'Зелёный',
              'Синий',
            ].indexed)
              SizedBox(
                height: 38,
                width: 104,
                child: TextButton(
                  onPressed: () => setState(() => _curveOf = i),
                  child: Text(
                    n,
                    style: TextStyle(
                      color: i == _curveOf ? context.accent : Colors.white70,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
    const Text(
      'Тяните линию. Двойное касание точки убирает её',
      style: TextStyle(color: Colors.white54, fontSize: 12),
    ),
  ];

  Widget _drawPanel() => Column(
    children: [
      ToolRow(
        children: [
          for (final (k, icon, label) in [
            if (_tool == _Tool.draw) ...const [
              (LayerKind.pen, Icons.edit, 'Ручка'),
              (LayerKind.marker, Icons.border_color, 'Маркер'),
              (LayerKind.arrow, Icons.north_east, 'Стрелка'),
              (LayerKind.line, Icons.horizontal_rule, 'Линия'),
              (LayerKind.rect, Icons.crop_square, 'Рамка'),
              (LayerKind.oval, Icons.circle_outlined, 'Круг'),
            ] else ...const [
              (LayerKind.mosaic, Icons.grid_on, 'Мозаика'),
              (LayerKind.blur, Icons.blur_on, 'Размыть'),
            ],
          ])
            ToolButton(
              key: Key('pen_${k.name}'),
              icon: icon,
              label: label,
              width: 66,
              on: !_rubber && _pen == k,
              onTap: () => setState(() {
                _tool == _Tool.hide ? _coverKind = k : _penKind = k;
                _rubber = false;
              }),
            ),
          ToolButton(
            key: const Key('pen_rubber'),
            icon: Icons.auto_fix_normal,
            label: 'Ластик',
            width: 66,
            on: _rubber,
            onTap: () => setState(() => _rubber = true),
          ),
        ],
      ),
      if (!_rubber) ...[
        ValueSlider(
          label: 'Толщина',
          value: _penSize,
          min: 0.002,
          max: 0.06,
          reset: 0.012,
          show: (v) => '${(v * 1000).round()}',
          onChanged: (v) => setState(() => _penSize = v),
        ),
        if (_pen != LayerKind.blur && _pen != LayerKind.mosaic)
          ColorRow(
            value: _penColor,
            onChanged: (c) => setState(() => _penColor = c),
            onPipette: () =>
                setState(() => _pipette = (c) => setState(() => _penColor = c)),
          ),
      ] else
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text(
            'Коснитесь линии, чтобы убрать её',
            style: TextStyle(color: Colors.white70),
          ),
        ),
    ],
  );

  Widget _layerPanel() {
    final i = _picked;
    final l = i == null || i >= _edit.layers.length ? null : _edit.layers[i];
    if (l == null) {
      if (_tool == _Tool.text) {
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              FilledButton.icon(
                key: const Key('addText'),
                icon: const Icon(Icons.add),
                label: const Text('Добавить текст'),
                onPressed: _addText,
              ),
              const SizedBox(height: 8),
              const Text(
                'Текст двигается пальцем, двумя меняет размер и наклон',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        );
      }
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(6),
            child: FilledButton.icon(
              key: const Key('addPicture'),
              icon: const Icon(Icons.add_photo_alternate),
              label: const Text('Картинка или вырезанный персонаж'),
              onPressed: () async {
                final p = await _pickPicture();
                if (p == null) return;
                final (at, wide) = _middle();
                _addLayer(
                  Layer(
                    LayerKind.photo,
                    photo: p,
                    at: at,
                    size: wide * 0.45,
                    angle: _upright,
                    mirrored: _mirrored,
                  ),
                );
              },
            ),
          ),
          SizedBox(
            height: 108,
            child: GridView.count(
              crossAxisCount: 2,
              scrollDirection: Axis.horizontal,
              children: [
                for (final e in layerEmoji)
                  InkWell(
                    key: Key('emoji_$e'),
                    onTap: () {
                      final (at, wide) = _middle();
                      _addLayer(
                        Layer(
                          LayerKind.text,
                          text: e,
                          at: at,
                          size: wide * 0.18,
                          angle: _upright,
                          mirrored: _mirrored,
                          outline: false,
                        ),
                      );
                    },
                    child: Center(
                      child: Text(e, style: const TextStyle(fontSize: 30)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    final text = l.kind == LayerKind.text;
    void put(Layer x) {
      _changeLayer(x);
      _done();
    }

    return Column(
      children: [
        ToolRow(
          children: [
            if (text)
              ToolButton(
                icon: Icons.edit,
                label: 'Изменить',
                onTap: () async {
                  final t = await askLayerText(context, l.text);
                  if (t != null && t.trim().isNotEmpty) {
                    put(l.copyWith(text: t.trim()));
                  }
                },
              ),
            if (text)
              ToolButton(
                icon: Icons.format_color_text,
                label: 'Обводка',
                on: l.outline && l.back == null,
                onTap: () =>
                    put(l.copyWith(outline: !l.outline, back: () => null)),
              ),
            if (text)
              ToolButton(
                icon: Icons.font_download,
                label: 'Плашка',
                on: l.back != null,
                onTap: () => put(
                  l.copyWith(
                    back: () => l.back != null
                        ? null
                        : l.color.computeLuminance() > 0.4
                        ? Colors.black87
                        : Colors.white,
                  ),
                ),
              ),
            ToolButton(
              icon: Icons.flip,
              label: 'Зеркало',
              onTap: () => put(l.copyWith(mirrored: !l.mirrored)),
            ),
            ToolButton(
              icon: Icons.copy,
              label: 'Копия',
              onTap: () =>
                  _addLayer(l.copyWith(at: l.at + const Offset(0.04, 0.04))),
            ),
            ToolButton(
              icon: Icons.flip_to_front,
              label: 'Наверх',
              onTap: () {
                final all = [..._edit.layers]
                  ..removeAt(i!)
                  ..add(l);
                _set(_edit.copyWith(layers: all));
                setState(() => _picked = all.length - 1);
              },
            ),
            ToolButton(
              key: const Key('layerDelete'),
              icon: Icons.delete,
              label: 'Удалить',
              onTap: () {
                final all = [..._edit.layers]..removeAt(i!);
                setState(() => _picked = null);
                _set(_edit.copyWith(layers: all));
              },
            ),
          ],
        ),
        ValueSlider(
          label: 'Размер',
          value: l.size,
          min: 0.01,
          max: text ? 0.5 : 1.5,
          reset: text ? 0.09 : 0.45,
          onChanged: (v) => _changeLayer(l.copyWith(size: v)),
          onEnd: _done,
        ),
        if (!text)
          ValueSlider(
            label: 'Видимость',
            value: l.opacity,
            min: 0.05,
            max: 1,
            reset: 1,
            onChanged: (v) => _changeLayer(l.copyWith(opacity: v)),
            onEnd: _done,
          ),
        if (text)
          ColorRow(
            value: l.color,
            onChanged: (c) => put(l.copyWith(color: c)),
            onPipette: () =>
                setState(() => _pipette = (c) => put(l.copyWith(color: c))),
          ),
      ],
    );
  }

  Widget _healPanel() => Column(
    children: [
      ValueSlider(
        label: 'Размер',
        value: _healSize,
        min: 0.004,
        max: 0.08,
        reset: 0.02,
        show: (v) => '${(v * 1000).round()}',
        onChanged: (v) => setState(() => _healSize = v),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          'Для пятен, царапин и мелких надписей. Целый предмет так не убрать',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ),
    ],
  );

  Widget _spotPanel() {
    final i = _spot;
    if (i == null || i >= _edit.spots.length) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Осветлить лицо, приглушить угол, сделать место ярче',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    final s = _edit.spots[i];
    final values = [
      ('Яркость', s.bright, (Spot s, double v) => s.copyWith(bright: v)),
      ('Контраст', s.contrast, (Spot s, double v) => s.copyWith(contrast: v)),
      (
        'Насыщенность',
        s.saturation,
        (Spot s, double v) => s.copyWith(saturation: v),
      ),
      ('Теплота', s.warm, (Spot s, double v) => s.copyWith(warm: v)),
    ];
    final (label, v, set) = values[_spotValue];
    return Column(
      children: [
        _chips([
          for (final (k, (n, x, _)) in values.indexed)
            _chip(
              x == 0 ? n : '$n ${(x * 100).round()}',
              k == _spotValue,
              () => setState(() => _spotValue = k),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ActionChip(
              label: const Text('Удалить место'),
              onPressed: () {
                final all = [..._edit.spots]..removeAt(i);
                setState(() => _spot = null);
                _set(_edit.copyWith(spots: all));
              },
            ),
          ),
        ]),
        ValueSlider(
          key: const Key('spotSlider'),
          label: label,
          value: v,
          onChanged: (x) => _changeSpot((s) => set(s, x)),
          onEnd: _done,
        ),
        ValueSlider(
          label: 'Размер места',
          value: s.r,
          min: 0.05,
          max: 1,
          reset: 0.2,
          onChanged: (x) => _changeSpot((s) => s.copyWith(r: x)),
          onEnd: _done,
        ),
      ],
    );
  }

  void _field(double? r) =>
      _set(_edit.copyWith(field: () => r, exact: () => null));

  Widget _framePanel() => Column(
    children: [
      _chips([
        _chip(
          'Без полей',
          _edit.field == null,
          () => _field(null),
          key: const Key('field_none'),
        ),
        for (final (n, r) in [
          ('Мой экран', View.of(context).display.size.aspectRatio),
          ('1:1', 1.0),
          ('9:16', 9 / 16),
          ('16:9', 16 / 9),
          ('4:5', 4 / 5),
          ('2:3', 2 / 3),
        ])
          _chip(
            n,
            _edit.field != null && (_edit.field! - r).abs() < 0.001,
            () => _field(r),
            key: Key('field_$n'),
          ),
      ]),
      if (_edit.field != null)
        _chips([
          _chip(
            'Поля размыты',
            _edit.fieldBlur,
            () => _set(_edit.copyWith(fieldBlur: true)),
          ),
          _chip(
            'Поля цветом',
            !_edit.fieldBlur,
            () => _set(_edit.copyWith(fieldBlur: false)),
            key: const Key('fieldPlain'),
          ),
        ]),
      ValueSlider(
        label: 'Толщина',
        value: _edit.frame,
        min: 0,
        max: 0.15,
        show: (v) => '${(v * 667).round()}',
        onChanged: (v) => _live(_edit.copyWith(frame: v)),
        onEnd: _done,
      ),
      ValueSlider(
        label: 'Скругление',
        value: _edit.corners,
        min: 0,
        onChanged: (v) => _live(_edit.copyWith(corners: v)),
        onEnd: _done,
      ),
      ColorRow(
        value: _edit.frameColor,
        onChanged: (c) => _set(
          _edit.copyWith(
            frameColor: c,
            // With fields the colour is for them.
            frame: _edit.frame == 0 && _edit.field == null ? 0.03 : null,
            fieldBlur: _edit.field == null || _edit.frame > 0 ? null : false,
          ),
        ),
        onPipette: () => setState(
          () => _pipette = (c) => _set(_edit.copyWith(frameColor: c)),
        ),
      ),
    ],
  );
}

/// Width and height of the picture in pixels, by hand or the phone's.
class _SizeDialog extends StatefulWidget {
  final Size now, phone;
  const _SizeDialog({required this.now, required this.phone});
  @override
  State<_SizeDialog> createState() => _SizeDialogState();
}

class _SizeDialogState extends State<_SizeDialog> {
  late final _w = TextEditingController(text: '${widget.now.width.round()}');
  late final _h = TextEditingController(text: '${widget.now.height.round()}');
  static const _most = 6000;

  @override
  void dispose() {
    _w.dispose();
    _h.dispose();
    super.dispose();
  }

  Size? get _size {
    final w = int.tryParse(_w.text.trim()), h = int.tryParse(_h.text.trim());
    if (w == null || h == null || w < 16 || h < 16) return null;
    if (w > _most || h > _most) return null;
    return Size(w.toDouble(), h.toDouble());
  }

  Widget _side(String key, String label, TextEditingController c) => Expanded(
    child: TextField(
      key: Key(key),
      controller: c,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => setState(() {}),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = _size, p = widget.phone;
    return AlertDialog(
      title: const Text('Свой размер'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _side('sizeWide', 'Ширина', _w),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Text('×'),
                ),
                _side('sizeTall', 'Высота', _h),
              ],
            ),
            const SizedBox(height: 10),
            ActionChip(
              key: const Key('sizePhone'),
              avatar: const Icon(Icons.smartphone, size: 18),
              label: Text(
                'Мой экран: ${p.width.round()} × ${p.height.round()}',
              ),
              onPressed: () => setState(() {
                _w.text = '${p.width.round()}';
                _h.text = '${p.height.round()}';
              }),
            ),
            const SizedBox(height: 10),
            Text(
              s == null
                  ? 'В точках, от 16 до $_most'
                  : '«Обрезать» уберёт лишнее по краям. «С полями» оставит '
                        'фото целиком',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('sizeFields'),
          onPressed: s == null ? null : () => Navigator.pop(context, (s, true)),
          child: const Text('С ПОЛЯМИ'),
        ),
        TextButton(
          key: const Key('sizeCrop'),
          onPressed: s == null
              ? null
              : () => Navigator.pop(context, (s, false)),
          child: const Text('ОБРЕЗАТЬ'),
        ),
      ],
    );
  }
}

/// The picture on the screen with what the tool in hand shows over it.
class _Canvas extends CustomPainter {
  final PhotoEditorScreenState s;
  final PhotoRenderer r;
  _Canvas(this.s, this.r) : super(repaint: r);

  @override
  bool shouldRepaint(_Canvas old) => true;

  void _picture(Canvas c, Rect at) {
    final e = s._drawing == null
        ? s._edit
        : s._edit.copyWith(layers: [...s._edit.layers, s._drawing!]);
    if (s._compare) {
      c.drawImageRect(
        r.source,
        Offset.zero & r.size,
        at,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }
    if (e.clear || s._maskWork != null) paintChecker(c, at);
    c.save();
    c.translate(at.left, at.top);
    final picked = e.clear || s._maskWork != null;
    // What was cut off stays faintly seen while it is being corrected.
    if (s._tool == _Tool.cut && picked && e.backdrop == Backdrop.none) {
      c.saveLayer(
        Offset.zero & at.size,
        Paint()..color = const Color(0x55000000),
      );
      r.paint(c, at.size, e, cut: false);
      c.restore();
    }
    r.paint(
      c,
      at.size,
      s._maskWork == null ? e : e.copyWith(mask: () => s._maskWork),
      cropped: !s._wholeShown,
    );
    c.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (s._view != size) return;
    final at = s._rect();
    _picture(canvas, at);
    if (s._compare) return;
    switch (s._tool) {
      case _Tool.crop when s._quad != null:
        _corners(canvas, at);
      case _Tool.crop:
        _crop(canvas, at);
        if (s._line case (final a, final b)?) {
          canvas.drawLine(
            a,
            b,
            Paint()
              ..color = Colors.black54
              ..strokeWidth = 5,
          );
          canvas.drawLine(
            a,
            b,
            Paint()
              ..color = Colors.white
              ..strokeWidth = 2.4,
          );
        }
      case _Tool.cut:
        _line(canvas);
      case _Tool.text || _Tool.sticker:
        _box(canvas);
      case _Tool.heal:
        _heals(canvas);
      case _Tool.spot:
        _spots(canvas);
      default:
        break;
    }
    final f = s._finger;
    if (f != null &&
        (s._tool == _Tool.cut ||
            s._tool == _Tool.heal ||
            s._quad != null ||
            s._pipette != null)) {
      _loupe(canvas, size, at, f);
    }
  }

  void _corners(Canvas c, Rect at, {double scale = 1}) {
    final p = [for (final q in s._quad!) s._cornerAt(q)];
    final hole = Path()..addPolygon(p, true);
    c.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(at), hole),
      Paint()..color = const Color(0x90000000),
    );
    c.drawPath(
      hole,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 / scale,
    );
    if (scale > 1) return;
    for (final o in p) {
      c.drawCircle(o, 11, Paint()..color = Colors.black45);
      c.drawCircle(o, 9, Paint()..color = Colors.white);
    }
  }

  void _crop(Canvas c, Rect at) {
    final k = s._edit.crop;
    final box = Rect.fromLTRB(
      at.left + k.left * at.width,
      at.top + k.top * at.height,
      at.left + k.right * at.width,
      at.top + k.bottom * at.height,
    );
    final hole = Path();
    s._edit.round ? hole.addOval(box) : hole.addRect(box);
    c.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(at), hole),
      Paint()..color = const Color(0xB0000000),
    );
    final thin = Paint()
      ..color = Colors.white54
      ..strokeWidth = 0.8;
    for (var i = 1; i < 3; i++) {
      final x = box.left + box.width * i / 3, y = box.top + box.height * i / 3;
      c.drawLine(Offset(x, box.top), Offset(x, box.bottom), thin);
      c.drawLine(Offset(box.left, y), Offset(box.right, y), thin);
    }
    c.drawRect(
      box,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final thick = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const a = 20.0;
    for (final (p, dx, dy) in [
      (box.topLeft, 1, 1),
      (box.topRight, -1, 1),
      (box.bottomLeft, 1, -1),
      (box.bottomRight, -1, -1),
    ]) {
      c.drawLine(p, p + Offset(a * dx, 0), thick);
      c.drawLine(p, p + Offset(0, a * dy), thick);
    }
    for (final p in [box.topCenter, box.bottomCenter]) {
      c.drawLine(p - const Offset(a / 2, 0), p + const Offset(a / 2, 0), thick);
    }
    for (final p in [box.centerLeft, box.centerRight]) {
      c.drawLine(p - const Offset(0, a / 2), p + const Offset(0, a / 2), thick);
    }
  }

  void _dashed(Canvas c, Path p, {double scale = 1}) {
    c.drawPath(
      p,
      Paint()
        ..color = Colors.black87
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 4 / scale,
    );
    c.drawPath(
      p,
      Paint()
        ..color = NColors.yellow
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2 / scale,
    );
  }

  Path get _lassoPath =>
      Path()..addPolygon([for (final p in s._lasso) s._toScreen(p)], false);

  void _line(Canvas c, {double scale = 1}) {
    if (s._lasso.length > 1) _dashed(c, _lassoPath, scale: scale);
    final f = s._finger;
    if (f != null && s._maskWork != null) {
      c.drawCircle(
        f,
        s._brush / s._zoom / 2 / s._photoPerPixel(f),
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale,
      );
    }
  }

  void _heals(Canvas c) {
    for (final (x, y, rr) in s._healNow) {
      final p = s._toScreen(Offset(x, y));
      c.drawCircle(
        p,
        rr / s._photoPerPixel(p),
        Paint()..color = const Color(0x66F6D23E),
      );
    }
  }

  void _box(Canvas c) {
    final i = s._picked;
    if (i == null || i >= s._edit.layers.length) return;
    final l = s._edit.layers[i];
    if (!l.movable) return;
    final b = r.layerSize(l, r.size) / r.size.width;
    final cs = math.cos(l.angle), sn = math.sin(l.angle);
    final p = Path()
      ..addPolygon([
        for (final (x, y) in [
          (-b.width / 2, -b.height / 2),
          (b.width / 2, -b.height / 2),
          (b.width / 2, b.height / 2),
          (-b.width / 2, b.height / 2),
        ])
          s._toScreen(l.at + Offset(x * cs - y * sn, x * sn + y * cs)),
      ], true);
    _dashed(c, p);
  }

  void _spots(Canvas c) {
    for (final (i, x) in s._edit.spots.indexed) {
      final p = s._toScreen(Offset(x.x, x.y));
      final on = i == s._spot;
      if (on) {
        final side = math.min(r.size.width, r.size.height) / r.size.width;
        c.drawCircle(
          p,
          x.r * side / s._photoPerPixel(p),
          Paint()
            ..color = Colors.white70
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      c.drawCircle(p, 13, Paint()..color = Colors.black54);
      c.drawCircle(p, 10, Paint()..color = on ? NColors.yellow : Colors.white);
    }
  }

  /// What is under the finger, larger, in the corner away from it.
  void _loupe(Canvas c, Size size, Rect at, Offset f) {
    const rad = 62.0, k = 2.2;
    final left = f.dx > size.width / 2;
    final mid = Offset(
      left ? rad + 10 : size.width - rad - 10,
      f.dy < rad * 2 + 60 && (f.dx - (left ? 0 : size.width)).abs() < rad * 3
          ? size.height - rad - 10
          : rad + 10,
    );
    final hole = Path()..addOval(Rect.fromCircle(center: mid, radius: rad));
    c.save();
    c.clipPath(hole);
    c.drawColor(const Color(0xFF141414), BlendMode.src);
    c.translate(mid.dx, mid.dy);
    c.scale(k);
    c.translate(-f.dx, -f.dy);
    _picture(c, at);
    if (s._tool == _Tool.cut) _line(c, scale: k);
    if (s._tool == _Tool.heal) _heals(c);
    if (s._quad != null) _corners(c, at, scale: k);
    c.restore();
    c.drawCircle(
      mid,
      rad,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final cross = Paint()
      ..color = Colors.white
      ..strokeWidth = 1;
    c.drawLine(mid - const Offset(7, 0), mid + const Offset(7, 0), cross);
    c.drawLine(mid - const Offset(0, 7), mid + const Offset(0, 7), cross);
  }
}

/// The square with a curve that is pulled by its points.
class CurveBox extends StatefulWidget {
  final List<Offset> points;
  final Color color;
  final ValueChanged<List<Offset>> onChanged;
  final VoidCallback onEnd;
  const CurveBox({
    super.key,
    required this.points,
    required this.color,
    required this.onChanged,
    required this.onEnd,
  });

  @override
  State<CurveBox> createState() => _CurveBoxState();
}

class _CurveBoxState extends State<CurveBox> {
  static const _h = 156.0;
  int? _held;

  List<Offset> get _all => widget.points.isEmpty
      ? const [Offset(0, 0), Offset(1, 1)]
      : widget.points;

  int? _near(Offset u, Size s) {
    int? best;
    var d = 26.0;
    for (final (i, p) in _all.indexed) {
      final x = Offset(
        (p.dx - u.dx) * s.width,
        (p.dy - u.dy) * s.height,
      ).distance;
      if (x < d) {
        d = x;
        best = i;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final s = Size(box.maxWidth, _h);
      Offset u(Offset p) => Offset(
        (p.dx / s.width).clamp(0.0, 1.0),
        (1 - p.dy / s.height).clamp(0.0, 1.0),
      );
      return GestureDetector(
        key: const Key('curveBox'),
        onDoubleTapDown: (d) {
          final i = _near(u(d.localPosition), s);
          if (i == null) return;
          final all = [..._all];
          if (i > 0 && i < all.length - 1) {
            all.removeAt(i);
          } else {
            all[i] = i == 0 ? Offset.zero : const Offset(1, 1);
          }
          final plain =
              all.length == 2 &&
              all[0] == Offset.zero &&
              all[1] == const Offset(1, 1);
          widget.onChanged(plain ? const [] : all);
          widget.onEnd();
        },
        onDoubleTap: () {},
        onPanDown: (d) {
          final p = u(d.localPosition);
          _held = _near(p, s);
        },
        onPanUpdate: (d) {
          final p = u(d.localPosition);
          final all = [..._all];
          if (_held == null) {
            if (all.length >= 8) return;
            var i = all.indexWhere((x) => x.dx > p.dx);
            if (i < 0) i = all.length;
            if (i == 0) i = 1;
            all.insert(i.clamp(1, all.length - 1), p);
            _held = i.clamp(1, all.length - 2);
          }
          final i = _held!;
          final lo = i == 0 ? 0.0 : all[i - 1].dx + 0.03;
          final hi = i == all.length - 1 ? 1.0 : all[i + 1].dx - 0.03;
          all[i] = Offset(p.dx.clamp(lo, math.max(lo, hi)), p.dy);
          widget.onChanged(all);
        },
        onPanEnd: (_) {
          _held = null;
          widget.onEnd();
        },
        child: SizedBox(
          height: _h,
          child: CustomPaint(
            size: s,
            painter: _CurvePainter(_all, widget.color),
          ),
        ),
      );
    },
  );
}

class _CurvePainter extends CustomPainter {
  final List<Offset> points;
  final Color color;
  _CurvePainter(this.points, this.color);

  @override
  bool shouldRepaint(_CurvePainter o) => o.points != points || o.color != color;

  @override
  void paint(Canvas c, Size s) {
    c.drawRect(Offset.zero & s, Paint()..color = Colors.white10);
    final grid = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      c.drawLine(
        Offset(s.width * i / 4, 0),
        Offset(s.width * i / 4, s.height),
        grid,
      );
      c.drawLine(
        Offset(0, s.height * i / 4),
        Offset(s.width, s.height * i / 4),
        grid,
      );
    }
    final t = curveTable(points);
    final p = Path();
    for (var i = 0; i < 256; i++) {
      final x = i / 255 * s.width, y = (1 - t[i] / 255) * s.height;
      i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
    }
    c.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final q in points) {
      c.drawCircle(
        Offset(q.dx * s.width, (1 - q.dy) * s.height),
        6,
        Paint()..color = color,
      );
    }
  }
}

/// Puts the untouched photo back in place of the edited one.
Future<Attachment?> revertPhoto(Vault vault, Attachment a) async {
  final was = await vault.revertEdited(a);
  if (was != null) Toasts.instance.show('Оригинал вернулся');
  return was;
}
