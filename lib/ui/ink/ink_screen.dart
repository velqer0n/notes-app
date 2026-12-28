import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/ink_sheet.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'ink_paint.dart';

/// A sheet to write and draw on: a new one for [node], or the one kept in
/// the picture [file]. Gives the picture, null when nothing was written.
/// With no [node], one is made in [parentId] once there is something to keep.
Future<Attachment?> openInk(
  BuildContext context, {
  Node? node,
  String? parentId,
  Attachment? file,
  InkSheet? sheet,
}) => Navigator.push<Attachment>(
  context,
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => InkScreen(
      node: node,
      parentId: parentId,
      file: file,
      sheet: sheet ?? const InkSheet(),
    ),
  ),
);

class InkScreen extends StatefulWidget {
  final Node? node;
  final String? parentId;
  final Attachment? file;
  final InkSheet sheet;
  const InkScreen({
    super.key,
    this.node,
    this.parentId,
    this.file,
    required this.sheet,
  });

  @override
  State<InkScreen> createState() => InkScreenState();
}

const _colors = [
  0xFF1C1C1E,
  0xFF1E63D0,
  0xFFD32F2F,
  0xFF2E7D32,
  0xFFF57C00,
  0xFF7B1FA2,
  0xFFFDD835,
  0xFFFFFFFF,
];
const _papers = [0xFFFFFFFF, 0xFFFFF8E1, 0xFF22292E];

class InkScreenState extends State<InkScreen> with WidgetsBindingObserver {
  late InkSheet sheet = widget.sheet;
  final _undo = <InkSheet>[], _redo = <InkSheet>[];
  late InkSheet _saved = widget.sheet;
  Attachment? _file;
  Node? _node;
  late Vault _vault;
  late PlatformServices _services;
  Future<void>? _saving;

  // Kept while the app runs: the pen last held.
  static InkPen _pen = InkPen.pen;
  static int _color = _colors.first;
  static final _sizes = {
    InkPen.pen: 5.0,
    InkPen.marker: 34.0,
    InkPen.pencil: 4.0,
  };

  bool _erase = false;

  /// Once a stylus has touched the sheet, a finger (and the palm) only
  /// moves it.
  bool _stylus = false;

  // The view: how many points of the screen one of the sheet takes, and
  // where the sheet begins.
  Size _view = Size.zero;
  double _zoom = 1;
  Offset _shift = Offset.zero;
  double get _scale => _zoom * _view.width / 1000;

  final _touches = <int, Offset>{};
  InkLine? _line;
  int? _drawing;
  bool _rubbing = false;
  InkSheet? _before;
  final _fresh = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _file = widget.file;
    _node = widget.node;
    WidgetsBinding.instance.addObserver(this);
    Toasts.instance.raise(true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
    _services = context.services;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Toasts.instance.raise(false);
    _fresh.dispose();
    super.dispose();
  }

  /// The app may be closed or locked while it is away: kept at once.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(save());
  }

  bool get _dirty => !identical(sheet, _saved);

  Future<void> save() async {
    // One after another: two would make two pictures.
    while (_saving != null) {
      await _saving;
    }
    if (!_dirty || (sheet.lines.isEmpty && _file == null)) return;
    final done = _save();
    _saving = done.catchError((_) {});
    try {
      await done;
    } finally {
      _saving = null;
    }
  }

  Future<void> _save() async {
    final now = sheet;
    // Not a yard of empty paper under three words.
    final png = await inkPng(
      now.copyWith(
        height: math.max(700, math.min(now.height, now.bottom + 90)),
      ),
    );
    final dir = Directory('${(await _services.tempDir()).path}/ink_${newId()}');
    await dir.create(recursive: true);
    try {
      final f = File('${dir.path}/sheet.png');
      await f.writeAsBytes(png);
      final had = _file;
      if (had != null) {
        final n = _vault.notesWith(had.id).firstOrNull;
        if (n == null) throw StateError('no note');
        if (!await _vault.replaceAttachmentFile(n, had.id, f)) {
          throw StateError('not written');
        }
        _file = n.attachments.firstWhere((a) => a.id == had.id);
      } else {
        final when = DateFormat('d MMM, HH:mm', 'ru').format(DateTime.now());
        final n = _node ??= await _vault.createNode(
          NodeType.note,
          widget.parentId,
          title: 'От руки · $when',
        );
        _file = await _vault.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: 'От руки $when.png',
        );
      }
      _saved = now;
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _done() async {
    try {
      await save();
    } catch (_) {
      if (!mounted) return;
      final out = await confirm(
        context,
        'Не вышло сохранить',
        message: 'Возможно, на телефоне нет места. Выйти без сохранения?',
        ok: 'ВЫЙТИ',
        danger: true,
      );
      if (!out) return;
    }
    if (mounted) Navigator.pop(context, _file);
  }

  // ------------------------------------------------------------- changes

  void _put(InkSheet s) {
    _undo.add(sheet);
    if (_undo.length > 200) _undo.removeAt(0);
    _redo.clear();
    setState(() => sheet = s);
  }

  void _back(List<InkSheet> from, List<InkSheet> to) {
    if (from.isEmpty) return;
    to.add(sheet);
    setState(() => sheet = from.removeLast());
  }

  Offset _onSheet(Offset p) => (p - _shift) / _scale;

  void _down(PointerDownEvent e) {
    final pen =
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    if (pen && !_stylus) setState(() => _stylus = true);
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2 && !pen) {
      // The first of two fingers began a line: it was no line.
      _drop();
      return;
    }
    if (_drawing != null || (_stylus && !pen)) return;
    _drawing = e.pointer;
    _before = sheet;
    _rubbing =
        _erase ||
        e.kind == PointerDeviceKind.invertedStylus ||
        e.buttons & kSecondaryStylusButton != 0;
    if (_rubbing) {
      _rub(e.localPosition);
    } else {
      _line = InkLine(_pen, _color, _sizes[_pen]!);
      _point(e);
    }
  }

  void _drop() {
    _line = null;
    _drawing = null;
    if (_rubbing && _before != null) setState(() => sheet = _before!);
    _rubbing = false;
    _fresh.value++;
  }

  void _point(PointerEvent e) {
    final p = _onSheet(e.localPosition);
    final x = p.dx.round().clamp(0, 1000);
    final y = p.dy.round().clamp(0, sheet.height);
    final l = _line!;
    if (l.length > 0 &&
        (l.xs.last - x).abs() + (l.ys.last - y).abs() < 2 / _zoom) {
      return;
    }
    final range = e.pressureMax - e.pressureMin;
    final press = e.kind == PointerDeviceKind.stylus && range > 0
        ? ((e.pressure - e.pressureMin) / range * 255).round().clamp(0, 255)
        : 128;
    l.add(x, y, press);
    _fresh.value++;
  }

  void _rub(Offset at) {
    final p = _onSheet(at);
    final left = [
      for (final l in sheet.lines)
        if (!l.near(p.dx, p.dy, 14 / _zoom)) l,
    ];
    if (left.length != sheet.lines.length) {
      setState(() => sheet = sheet.copyWith(lines: left));
    }
  }

  void _move(PointerMoveEvent e) {
    final was = _touches[e.pointer];
    if (was == null) return;
    if (e.pointer == _drawing) {
      _touches[e.pointer] = e.localPosition;
      _rubbing ? _rub(e.localPosition) : _point(e);
      return;
    }
    if (_drawing != null) return;
    final others = [
      for (final t in _touches.entries)
        if (t.key != e.pointer) t.value,
    ];
    _touches[e.pointer] = e.localPosition;
    if (others.isEmpty) {
      if (_stylus) _look(_zoom, _shift + e.localPosition - was);
      return;
    }
    final o = others.first;
    final a = (was - o).distance, b = (e.localPosition - o).distance;
    final to = (_zoom * (a < 1 ? 1 : b / a)).clamp(1.0, 8.0);
    final from = (was + o) / 2, mid = (e.localPosition + o) / 2;
    _look(to, mid - (from - _shift) * (to / _zoom));
  }

  void _look(double zoom, Offset shift) => setState(() {
    _zoom = zoom;
    final w = _view.width * zoom, h = sheet.height * _scale;
    _shift = Offset(
      shift.dx.clamp(math.min(0, _view.width - w), 0),
      shift.dy.clamp(math.min(0, _view.height - h), 0),
    );
  });

  void _up(PointerEvent e) {
    _touches.remove(e.pointer);
    if (e.pointer != _drawing) return;
    _drawing = null;
    final was = _before!;
    if (_rubbing) {
      _rubbing = false;
      if (!identical(was, sheet)) {
        final now = sheet;
        sheet = was;
        _put(now);
      }
      return;
    }
    final l = _line;
    _line = null;
    if (l == null || l.length == 0) return;
    final low = l.ys.reduce(math.max);
    _put(
      sheet.copyWith(
        lines: [...sheet.lines, l],
        // Written to the end: more paper.
        height: low > sheet.height - 250 && sheet.height < 14000
            ? sheet.height + 700
            : null,
      ),
    );
  }

  void _cancel(PointerCancelEvent e) {
    _touches.remove(e.pointer);
    if (e.pointer == _drawing) _drop();
  }

  // --------------------------------------------------------------- looks

  Widget _toolButton(
    String key,
    IconData icon,
    String tip,
    bool on,
    VoidCallback f,
  ) => IconButton(
    key: Key(key),
    tooltip: tip,
    icon: Icon(icon),
    color: on ? context.accent : NColors.text,
    onPressed: () => setState(f),
  );

  void _take(InkPen p) {
    _pen = p;
    _erase = false;
  }

  Future<void> _paper() async {
    final r = await showModalBottomSheet<InkSheet>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Бумага')),
              for (final p in InkPaper.values)
                ListTile(
                  key: Key('inkPaper_${p.name}'),
                  title: Text(p.label),
                  trailing: sheet.paper == p ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(c, sheet.copyWith(paper: p)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Row(
                  children: [
                    for (final b in _papers)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: _dot(
                          b,
                          sheet.back == b,
                          () => Navigator.pop(c, sheet.copyWith(back: b)),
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
    if (r == null || !mounted) return;
    _put(r);
    // Black on dark paper, or white on white, would not be seen.
    final dark = Color(r.back).computeLuminance() < 0.4;
    setState(() {
      if (dark && _color == _colors.first) _color = _colors.last;
      if (!dark && _color == _colors.last) _color = _colors.first;
    });
  }

  Widget _dot(int c, bool on, VoidCallback f) => GestureDetector(
    key: Key('inkColor_${c.toRadixString(16)}'),
    onTap: f,
    child: Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: Color(c),
        shape: BoxShape.circle,
        border: Border.all(
          color: on ? context.accent : NColors.textDim,
          width: on ? 3 : 1,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final range = _pen == InkPen.marker ? (15.0, 90.0) : (2.0, 30.0);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) unawaited(_done());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('От руки'),
          actions: [
            IconButton(
              key: const Key('inkUndo'),
              tooltip: 'Отменить',
              icon: const Icon(Icons.undo),
              onPressed: _undo.isEmpty ? null : () => _back(_undo, _redo),
            ),
            IconButton(
              key: const Key('inkRedo'),
              tooltip: 'Вернуть',
              icon: const Icon(Icons.redo),
              onPressed: _redo.isEmpty ? null : () => _back(_redo, _undo),
            ),
            IconButton(
              key: const Key('inkPaper'),
              tooltip: 'Бумага',
              icon: const Icon(Icons.grid_4x4),
              onPressed: _paper,
            ),
            IconButton(
              key: const Key('inkDone'),
              tooltip: 'Готово',
              icon: const Icon(Icons.check),
              onPressed: _done,
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) {
                  _view = c.biggest;
                  return Listener(
                    key: const Key('inkSheet'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: _down,
                    onPointerMove: _move,
                    onPointerUp: _up,
                    onPointerCancel: _cancel,
                    // Holds the drags, so nothing around takes them.
                    child: GestureDetector(
                      onScaleStart: (_) {},
                      child: ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              child: CustomPaint(
                                painter: _SheetPainter(sheet, _scale, _shift),
                              ),
                            ),
                            CustomPaint(
                              painter: _LinePainter(
                                () => _line,
                                _scale,
                                _shift,
                                _fresh,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Material(
              color: NColors.panel,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _toolButton(
                          'inkPen',
                          Icons.edit,
                          'Ручка',
                          !_erase && _pen == InkPen.pen,
                          () => _take(InkPen.pen),
                        ),
                        _toolButton(
                          'inkPencil',
                          Icons.draw_outlined,
                          'Карандаш',
                          !_erase && _pen == InkPen.pencil,
                          () => _take(InkPen.pencil),
                        ),
                        _toolButton(
                          'inkMarker',
                          Icons.border_color,
                          'Маркер',
                          !_erase && _pen == InkPen.marker,
                          () => _take(InkPen.marker),
                        ),
                        _toolButton(
                          'inkErase',
                          Icons.auto_fix_normal,
                          'Ластик: стирает линию целиком',
                          _erase,
                          () => _erase = true,
                        ),
                        Expanded(
                          child: Slider(
                            key: const Key('inkSize'),
                            min: range.$1,
                            max: range.$2,
                            value: _sizes[_pen]!.clamp(range.$1, range.$2),
                            onChanged: _erase
                                ? null
                                : (v) => setState(() => _sizes[_pen] = v),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (final c in _colors)
                            _dot(
                              c,
                              !_erase && c == _color,
                              () => setState(() {
                                _color = c;
                                _erase = false;
                              }),
                            ),
                        ],
                      ),
                    ),
                    if (_stylus)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GestureDetector(
                          key: const Key('inkFinger'),
                          onTap: () => setState(() => _stylus = false),
                          child: Text(
                            'Пишет стилус, палец двигает лист · ПИСАТЬ ПАЛЬЦЕМ',
                            style: TextStyle(
                              color: NColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetPainter extends CustomPainter {
  final InkSheet sheet;
  final double scale;
  final Offset shift;
  _SheetPainter(this.sheet, this.scale, this.shift);

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(shift.dx, shift.dy)
      ..scale(scale);
    paintPaper(canvas, sheet.paper, sheet.back, sheet.height.toDouble());
    for (final l in sheet.lines) {
      paintInk(canvas, l);
    }
  }

  @override
  bool shouldRepaint(_SheetPainter o) =>
      !identical(o.sheet, sheet) || o.scale != scale || o.shift != shift;
}

/// The line being drawn, apart from the sheet: a long one stays quick.
class _LinePainter extends CustomPainter {
  final InkLine? Function() line;
  final double scale;
  final Offset shift;
  _LinePainter(this.line, this.scale, this.shift, Listenable fresh)
    : super(repaint: fresh);

  @override
  void paint(Canvas canvas, Size size) {
    final l = line();
    if (l == null) return;
    canvas
      ..translate(shift.dx, shift.dy)
      ..scale(scale);
    paintInk(canvas, l);
  }

  @override
  bool shouldRepaint(_LinePainter o) => true;
}
