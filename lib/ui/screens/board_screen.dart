import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../data/board.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../editor/video_pick.dart' show pickOwnMedia;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../ink/ink_screen.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage, openImageViewer;
import '../widgets/item_icon.dart' show templateColor, templateIcon;
import '../widgets/note_multi_picker.dart' show pickNotes;
import '../widgets/gone_page.dart';

const _sticker = 0xFFF6D23E;
const _textPad = 12.0, _textSize = 17.0;

TextPainter _words(BoardItem x) => TextPainter(
  text: TextSpan(
    text: x.text,
    style: const TextStyle(
      fontSize: _textSize,
      height: 1.3,
      fontFamily: 'Roboto',
    ),
  ),
  textDirection: TextDirection.ltr,
)..layout(maxWidth: x.w - _textPad * 2);

/// Where [x] lies, in points of the board.
Rect boardRect(BoardItem x) => Rect.fromLTWH(x.x, x.y, x.w, switch (x.kind) {
  BoardKind.photo => x.w * x.ratio,
  BoardKind.note => 72 * x.w / 220,
  BoardKind.text => _words(x).height + _textPad * 2,
});

/// Where the line from the middle of [r] to [to] leaves [r].
Offset _edge(Rect r, Offset to) {
  final c = r.center, d = to - c;
  if (d == Offset.zero) return c;
  final k = math.min(
    d.dx == 0 ? double.infinity : (r.width / 2 + 6) / d.dx.abs(),
    d.dy == 0 ? double.infinity : (r.height / 2 + 6) / d.dy.abs(),
  );
  return k >= 1 ? c : c + d * k;
}

/// «Доска»: photos, notes and words moved about freely and joined with
/// arrows.
class BoardScreen extends StatefulWidget {
  final String nodeId;
  const BoardScreen({super.key, required this.nodeId});

  @override
  State<BoardScreen> createState() => BoardScreenState();
}

class BoardScreenState extends State<BoardScreen> {
  Vault? _vault;
  Board board = const Board();
  final _undo = <Board>[], _redo = <Board>[];

  /// The item or the arrow being worked with.
  String? selected;

  /// An arrow is being drawn from this item: the next tap says where to.
  String? _arrow;

  double zoom = 1;
  Offset shift = Offset.zero;
  Size _view = Size.zero;
  bool _placed = false;

  // What the fingers on the board are doing.
  Board? _before;
  bool _moves = false, _sizes = false;
  double _zoom0 = 1;
  Offset _last = Offset.zero;

  Node? get _node => _vault?.get(widget.nodeId);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_vault != null) return;
    _vault = context.vault..addListener(_changed);
    if (_node case final n?) board = Board.of(n);
  }

  @override
  void dispose() {
    _vault?.removeListener(_changed);
    super.dispose();
  }

  /// Notes on it renamed, closed or gone.
  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _keep() async {
    final n = _node;
    if (n == null) return;
    board.into(n);
    await _vault!.save(n);
  }

  void _put(Board b, {Board? was}) {
    if (identical(b, was ?? board)) return;
    _undo.add(was ?? board);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    setState(() => board = b);
    unawaited(_keep());
  }

  void _back(List<Board> from, List<Board> to) {
    if (from.isEmpty) return;
    to.add(board);
    setState(() {
      board = from.removeLast();
      if (board.item(selected) == null &&
          !board.links.any((l) => l.id == selected)) {
        selected = null;
      }
      _arrow = null;
    });
    unawaited(_keep());
  }

  // -------------------------------------------------------------- places

  Offset toBoard(Offset p) => (p - shift) / zoom;
  Offset toScreen(Offset p) => p * zoom + shift;

  /// All of it on the screen, not larger than life.
  void _all() {
    if (_view.isEmpty) return;
    if (board.items.isEmpty) {
      zoom = 1;
      shift = Offset.zero;
      return;
    }
    final r = board.items
        .map(boardRect)
        .reduce((a, b) => a.expandToInclude(b))
        .inflate(24);
    zoom = math
        .min(_view.width / r.width, _view.height / r.height)
        .clamp(0.05, 1.0);
    shift = _view.center(Offset.zero) - r.center * zoom;
  }

  BoardItem? _itemAt(Offset p) {
    for (final x in board.items.reversed) {
      if (boardRect(x).contains(p)) return x;
    }
    return null;
  }

  BoardLink? _linkAt(Offset p) {
    for (final l in board.links.reversed) {
      final (a, b) = _ends(l);
      final d = b - a, n = d.distanceSquared;
      final t = n == 0
          ? 0.0
          : (((p - a).dx * d.dx + (p - a).dy * d.dy) / n).clamp(0.0, 1.0);
      if ((a + d * t - p).distance < 18 / zoom) return l;
    }
    return null;
  }

  (Offset, Offset) _ends(BoardLink l) {
    final a = boardRect(board.item(l.from)!), b = boardRect(board.item(l.to)!);
    return (_edge(a, b.center), _edge(b, a.center));
  }

  // ------------------------------------------------------------- fingers

  bool _onHandle(Offset p) {
    final x = board.item(selected);
    if (x == null) return false;
    return (toScreen(boardRect(x).bottomRight) - p).distance < 26;
  }

  void _start(ScaleStartDetails d) {
    _before = board;
    _zoom0 = zoom;
    _last = d.localFocalPoint;
    _sizes = d.pointerCount == 1 && _onHandle(d.localFocalPoint);
    final x = d.pointerCount == 1 && !_sizes
        ? _itemAt(toBoard(d.localFocalPoint))
        : null;
    _moves = x != null;
    if (x != null && _arrow == null) setState(() => selected = x.id);
  }

  void _update(ScaleUpdateDetails d) {
    final by = d.localFocalPoint - _last;
    _last = d.localFocalPoint;
    if (d.pointerCount > 1) {
      setState(() {
        if (_moves || _sizes) board = _before!;
        _moves = _sizes = false;
        final to = (_zoom0 * d.scale).clamp(0.05, 6.0);
        shift =
            d.localFocalPoint - (d.localFocalPoint - by - shift) * (to / zoom);
        zoom = to;
      });
      return;
    }
    final x = board.item(selected);
    setState(() {
      if (_sizes && x != null) {
        board = board.put(
          x.copyWith(w: (x.w + by.dx / zoom).clamp(60.0, 3000.0)),
        );
      } else if (_moves && x != null && _arrow == null) {
        board = board.put(
          x.copyWith(x: x.x + by.dx / zoom, y: x.y + by.dy / zoom),
        );
      } else {
        shift += by;
      }
    });
  }

  void _end(ScaleEndDetails _) {
    final was = _before;
    _before = null;
    _moves = _sizes = false;
    if (was != null) _put(board, was: was);
  }

  void _tap(TapUpDetails d) {
    final p = toBoard(d.localPosition);
    final x = _itemAt(p);
    if (_arrow case final from?) {
      setState(() => _arrow = null);
      if (x == null || x.id == from) return;
      final b = board.connect(from, x.id);
      if (!identical(b, board)) {
        _put(b);
        setState(() => selected = b.links.last.id);
      }
      return;
    }
    if (x != null && x.id == selected) {
      unawaited(_open(x));
      return;
    }
    setState(() => selected = x?.id ?? _linkAt(p)?.id);
  }

  // -------------------------------------------------------------- adding

  Future<void> _addMenu() async {
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (k, i, t, s) in const [
                ('text', Icons.sticky_note_2_outlined, 'Надпись', null),
                (
                  'notes',
                  Icons.description_outlined,
                  'Заметки',
                  'Персонажи, события, что угодно',
                ),
                (
                  'notty',
                  Icons.collections_bookmark,
                  'Фото из Notty',
                  'Без второй копии',
                ),
                ('phone', Icons.photo_library, 'Фото с телефона', null),
                ('ink', Icons.draw_outlined, 'Написать от руки', null),
              ])
                ListTile(
                  key: Key('boardAdd_$k'),
                  leading: Icon(i, color: c.accent),
                  title: Text(t),
                  subtitle: s == null ? null : Text(s),
                  onTap: () => Navigator.pop(c, k),
                ),
            ],
          ),
        ),
      ),
    );
    final n = _node;
    if (what == null || n == null || !mounted) return;
    final v = _vault!, services = context.services;
    switch (what) {
      case 'text':
        final t = await promptText(context, 'Надпись', multiline: true);
        if (t == null || t.trim().isEmpty) return;
        _lay([
          BoardItem(
            id: newId(),
            kind: BoardKind.text,
            x: 0,
            y: 0,
            w: 200,
            text: t.trim(),
            color: _sticker,
          ),
        ]);
      case 'notes':
        final l = await pickNotes(
          context,
          v,
          exclude: n.id,
          already: {
            for (final x in board.items)
              if (x.kind == BoardKind.note) x.ref,
          },
        );
        if (l == null) return;
        _lay([
          for (final m in l)
            BoardItem(
              id: newId(),
              kind: BoardKind.note,
              x: 0,
              y: 0,
              w: 220,
              ref: m.id,
            ),
        ]);
      case 'notty':
        // A photo of the board itself, taken off it, can be laid out again.
        final got = await pickOwnMedia(
          context,
          Node(
            id: newId(),
            type: NodeType.note,
            attachments: [
              for (final a in n.attachments)
                if (board.items.any((x) => x.ref == a.id)) a,
            ],
          ),
        );
        if (got == null) return;
        final photos = [
          for (final a in got)
            if (a.kind == AttachmentKind.image) a,
        ];
        await v.attachAll(n, [
          for (final a in photos) Attachment.fromJson(a.toJson()),
        ]);
        await _photos(photos);
      case 'phone':
        final files = await services.pickImages(
          compress: v.settings.compressImages,
        );
        final photos = <Attachment>[];
        for (final f in files) {
          photos.add(
            await v.addFileAttachment(n, f, kind: AttachmentKind.image),
          );
          await services.discardPicked(f);
        }
        await _photos(photos);
      case 'ink':
        final a = await openInk(context, node: n);
        if (a != null) await _photos([a]);
    }
  }

  Future<void> _photos(List<Attachment> l) async {
    final out = <BoardItem>[];
    for (final a in l) {
      var ratio = 1.0;
      try {
        final b = await _vault!.readAttachment(a.id);
        final buf = await ui.ImmutableBuffer.fromUint8List(await drawable(b));
        final d = await ui.ImageDescriptor.encoded(buf);
        ratio = d.height / d.width;
        d.dispose();
        buf.dispose();
      } catch (_) {
        // Shown as a square.
      }
      out.add(
        BoardItem(
          id: newId(),
          kind: BoardKind.photo,
          x: 0,
          y: 0,
          w: ratio > 1 ? 180 : 240,
          ratio: ratio.clamp(0.05, 20),
          ref: a.id,
        ),
      );
    }
    if (mounted) _lay(out);
  }

  /// New things go to the middle of what is seen, side by side.
  void _lay(List<BoardItem> l) {
    if (l.isEmpty) return;
    final cols = math.max(1, math.sqrt(l.length).ceil());
    final rows = <List<BoardItem>>[
      for (var i = 0; i < l.length; i += cols)
        l.sublist(i, math.min(l.length, i + cols)),
    ];
    const gap = 20.0;
    final placed = <BoardItem>[];
    var y = 0.0, wide = 0.0;
    for (final row in rows) {
      var x = 0.0, h = 0.0;
      for (final it in row) {
        placed.add(it.copyWith(x: x, y: y));
        x += it.w + gap;
        h = math.max(h, boardRect(it).height);
      }
      wide = math.max(wide, x - gap);
      y += h + gap;
    }
    // Each new one a little aside, not hiding the one before.
    final step = (board.items.length % 6) * 14.0;
    final from =
        toBoard(_view.center(Offset.zero)) -
        Offset(wide / 2, (y - gap) / 2) +
        Offset(step, step);
    _put(
      board.add([
        for (final it in placed)
          it.copyWith(x: it.x + from.dx, y: it.y + from.dy),
      ]),
    );
    setState(() {
      selected = l.length == 1 ? l.single.id : null;
      if (l.length > 1) _all();
    });
  }

  // ------------------------------------------------------------ one item

  bool _closed(Node n) => _vault!.isHidden(n) || _vault!.isClosed(n);

  Future<void> _open(BoardItem x) async {
    final n = _node!;
    switch (x.kind) {
      case BoardKind.photo:
        final ids = [
          for (final i in board.items)
            if (i.kind == BoardKind.photo) i.ref,
        ];
        openImageViewer(context, n, ids, ids.indexOf(x.ref));
      case BoardKind.note:
        final m = _vault!.get(x.ref);
        if (m == null || m.isTrashed) {
          Toasts.instance.show('Этой заметки больше нет');
        } else {
          await openNode(context, m);
        }
      case BoardKind.text:
        final t = await promptText(
          context,
          'Надпись',
          initial: x.text,
          multiline: true,
        );
        if (t == null || t.trim().isEmpty || !mounted) return;
        _put(board.put(x.copyWith(text: t.trim())));
    }
  }

  Future<int?> _color() => showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final x in NColors.folderColors)
              InkWell(
                key: Key('boardColor_${x.toARGB32().toRadixString(16)}'),
                onTap: () => Navigator.pop(c, x.toARGB32()),
                child: CircleAvatar(radius: 20, backgroundColor: x),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _bar() {
    Widget b(String key, IconData i, String t, VoidCallback f) => Expanded(
      child: InkWell(
        key: Key(key),
        onTap: f,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(i, size: 22),
              const SizedBox(height: 2),
              Text(
                t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
    void off() {
      final photo = board.item(selected)?.kind == BoardKind.photo;
      _put(board.remove(selected!));
      setState(() => selected = null);
      Toasts.instance.show(
        photo
            ? 'Убрано с доски. Само фото осталось во вложениях доски'
            : 'Убрано с доски',
        action: ToastAction('ОТМЕНИТЬ', () {
          if (mounted) _back(_undo, _redo);
        }),
      );
    }

    final x = board.item(selected);
    final l = board.links.where((l) => l.id == selected).firstOrNull;
    if (x == null && l == null) return const SizedBox.shrink();
    return Material(
      color: NColors.panel,
      child: SafeArea(
        top: false,
        child: Row(
          children: x != null
              ? [
                  b(
                    'boardOpen',
                    x.kind == BoardKind.text ? Icons.edit : Icons.open_in_new,
                    x.kind == BoardKind.text ? 'Изменить' : 'Открыть',
                    () => _open(x),
                  ),
                  b(
                    'boardArrow',
                    Icons.arrow_right_alt,
                    'Стрелка',
                    () => setState(() => _arrow = x.id),
                  ),
                  if (x.kind != BoardKind.photo)
                    b('boardColor', Icons.palette, 'Цвет', () async {
                      final c = await _color();
                      if (c != null && mounted) {
                        _put(board.put(x.copyWith(color: c)));
                      }
                    }),
                  board.items.last.id == x.id
                      ? b(
                          'boardDown',
                          Icons.flip_to_back,
                          'Вниз',
                          () => _put(board.toBottom(x.id)),
                        )
                      : b(
                          'boardUp',
                          Icons.flip_to_front,
                          'Наверх',
                          () => _put(board.toTop(x.id)),
                        ),
                  b('boardOff', Icons.delete_outline, 'Убрать', off),
                ]
              : [
                  b('boardWords', Icons.edit, 'Подпись', () async {
                    final t = await promptText(
                      context,
                      'Подпись стрелки',
                      initial: l!.text,
                    );
                    if (t != null && mounted) {
                      _put(board.putLink(l.copyWith(text: t.trim())));
                    }
                  }),
                  b(
                    'boardHeads',
                    switch (l!.heads) {
                      0 => Icons.horizontal_rule,
                      1 => Icons.arrow_right_alt,
                      _ => Icons.sync_alt,
                    },
                    switch (l.heads) {
                      0 => 'Линия',
                      1 => 'Стрелка',
                      _ => 'В обе',
                    },
                    () => _put(
                      board.putLink(l.copyWith(heads: (l.heads + 1) % 3)),
                    ),
                  ),
                  b('boardColor', Icons.palette, 'Цвет', () async {
                    final c = await _color();
                    if (c != null && mounted) {
                      _put(board.putLink(l.copyWith(color: c)));
                    }
                  }),
                  b('boardOff', Icons.delete_outline, 'Убрать', off),
                ],
        ),
      ),
    );
  }

  Widget _card(BoardItem x) {
    switch (x.kind) {
      case BoardKind.photo:
        final here = _node!.attachments.any((a) => a.id == x.ref);
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: here
              ? EncryptedImage(
                  attachmentId: x.ref,
                  cacheWidth: x.w * zoom > 500 ? 1200 : 500,
                )
              : ColoredBox(
                  color: NColors.panel,
                  child: Icon(Icons.hide_image, color: NColors.textDim),
                ),
        );
      case BoardKind.note:
        final n = _vault!.get(x.ref);
        final gone = n == null || n.isTrashed;
        final closed = !gone && _closed(n);
        final face = gone || closed ? null : n.gallery.firstOrNull;
        return FittedBox(
          child: Container(
            width: 220,
            height: 72,
            decoration: BoxDecoration(
              color: NColors.panel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: x.color == null ? NColors.panelLight : Color(x.color!),
                width: x.color == null ? 1 : 3,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                SizedBox(
                  width: 58,
                  height: 72,
                  child: face != null
                      ? EncryptedImage(
                          attachmentId: face,
                          cacheWidth: 200,
                          alignment: Alignment.topCenter,
                        )
                      : Icon(
                          gone
                              ? Icons.block
                              : closed
                              ? Icons.lock
                              : n.isFolder
                              ? Icons.folder
                              : templateIcon(n),
                          color: gone || closed
                              ? NColors.textDim
                              : templateColor(n),
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    gone
                        ? 'Заметки больше нет'
                        : closed
                        ? 'Закрытая заметка'
                        : n.displayTitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: gone || closed ? NColors.textDim : NColors.text,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        );
      case BoardKind.text:
        final c = Color(x.color ?? _sticker);
        final r = boardRect(x);
        return FittedBox(
          child: Container(
            width: r.width,
            height: r.height,
            padding: const EdgeInsets.all(_textPad),
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              x.text,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: _textSize,
                height: 1.3,
                fontFamily: 'Roboto',
                color: c.computeLuminance() > 0.4 ? Colors.black : Colors.white,
              ),
            ),
          ),
        );
    }
  }

  Future<void> _menu(String what) async {
    final n = _node!;
    switch (what) {
      case 'name':
        final t = await promptText(context, 'Название', initial: n.title);
        if (t == null) return;
        n.title = t.trim();
        await _vault!.save(n);
      case 'card':
        await openNode(context, n, card: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _node;
    if (n == null) return const GonePage(leave: false);
    return PopScope(
      canPop: selected == null && _arrow == null,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        setState(() => _arrow != null ? _arrow = null : selected = null);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(n.displayTitle),
          actions: [
            IconButton(
              key: const Key('boardUndo'),
              tooltip: 'Отменить',
              icon: const Icon(Icons.undo),
              onPressed: _undo.isEmpty ? null : () => _back(_undo, _redo),
            ),
            IconButton(
              key: const Key('boardRedo'),
              tooltip: 'Вернуть',
              icon: const Icon(Icons.redo),
              onPressed: _redo.isEmpty ? null : () => _back(_redo, _undo),
            ),
            IconButton(
              key: const Key('boardAll'),
              tooltip: 'Показать всё',
              icon: const Icon(Icons.fit_screen),
              onPressed: () => setState(_all),
            ),
            PopupMenuButton<String>(
              key: const Key('boardMenu'),
              onSelected: _menu,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'name', child: Text('Название')),
                PopupMenuItem(
                  value: 'card',
                  child: Text('Открыть как заметку'),
                ),
              ],
            ),
          ],
        ),
        floatingActionButton: selected != null || _arrow != null
            ? null
            : FloatingActionButton(
                key: const Key('boardAdd'),
                onPressed: _addMenu,
                child: const Icon(Icons.add),
              ),
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) {
                  _view = c.biggest;
                  if (!_placed) {
                    _placed = true;
                    _all();
                  }
                  final seen = Offset.zero & _view;
                  return GestureDetector(
                    key: const Key('boardArea'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: _tap,
                    onScaleStart: _start,
                    onScaleUpdate: _update,
                    onScaleEnd: _end,
                    child: ClipRect(
                      child: Stack(
                        children: [
                          if (board.items.isEmpty)
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Text(
                                  'Пустая доска. «+» — положить фото, заметки '
                                  'и надписи; двигать пальцем, связывать '
                                  'стрелками',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: NColors.textDim),
                                ),
                              ),
                            ),
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _Links(
                                [for (final l in board.links) (l, _ends(l))],
                                zoom,
                                shift,
                                selected,
                                NColors.textDim,
                                NColors.panel,
                                NColors.text,
                                context.accent,
                              ),
                            ),
                          ),
                          for (final x in board.items)
                            if (boardRect(x) case final r)
                              if (Rect.fromPoints(
                                    toScreen(r.topLeft),
                                    toScreen(r.bottomRight),
                                  )
                                  case final at when at.overlaps(seen))
                                Positioned.fromRect(
                                  key: ValueKey(x.id),
                                  rect: at,
                                  child: DecoratedBox(
                                    key: Key('board_${x.id}'),
                                    position: DecorationPosition.foreground,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      border: x.id == selected || x.id == _arrow
                                          ? Border.all(
                                              color: context.accent,
                                              width: 2.5,
                                            )
                                          : null,
                                    ),
                                    child: _card(x),
                                  ),
                                ),
                          if (_arrow != null)
                            Align(
                              alignment: Alignment.topCenter,
                              child: Container(
                                width: double.infinity,
                                color: context.accent,
                                padding: const EdgeInsets.all(10),
                                child: const Text(
                                  'Нажмите, куда вести стрелку',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.black),
                                ),
                              ),
                            ),
                          if (board.item(selected) case final x?)
                            if (toScreen(boardRect(x).bottomRight) case final p)
                              Positioned(
                                left: p.dx - 13,
                                top: p.dy - 13,
                                child: Container(
                                  key: const Key('boardHandle'),
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: context.accent,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.open_in_full,
                                    size: 14,
                                    color: Colors.black,
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_arrow == null) _bar(),
          ],
        ),
      ),
    );
  }
}

class _Links extends CustomPainter {
  final List<(BoardLink, (Offset, Offset))> links;
  final double zoom;
  final Offset shift;
  final String? selected;
  final Color plain, panel, text, accent;
  _Links(
    this.links,
    this.zoom,
    this.shift,
    this.selected,
    this.plain,
    this.panel,
    this.text,
    this.accent,
  );

  void _head(Canvas c, Offset at, Offset from, Paint p) {
    final d = at - from;
    if (d.distance < 1) return;
    final a = math.atan2(d.dy, d.dx), s = (14 * zoom).clamp(7.0, 22.0);
    c.drawPath(
      Path()
        ..moveTo(at.dx, at.dy)
        ..lineTo(at.dx - s * math.cos(a - 0.45), at.dy - s * math.sin(a - 0.45))
        ..lineTo(at.dx - s * math.cos(a + 0.45), at.dy - s * math.sin(a + 0.45))
        ..close(),
      Paint()..color = p.color,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final (l, (a0, b0)) in links) {
      final a = a0 * zoom + shift, b = b0 * zoom + shift;
      final on = l.id == selected;
      final p = Paint()
        ..color = on
            ? accent
            : l.color == null
            ? plain
            : Color(l.color!)
        ..strokeWidth = (3 * zoom).clamp(1.5, 6.0) + (on ? 1.5 : 0)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(a, b, p);
      if (l.heads > 0) _head(canvas, b, a, p);
      if (l.heads > 1) _head(canvas, a, b, p);
      if (l.text.isEmpty) continue;
      final t = TextPainter(
        text: TextSpan(
          text: l.text,
          style: TextStyle(
            color: text,
            fontSize: (14 * zoom).clamp(6.0, 28.0),
            fontFamily: 'Roboto',
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 3,
        ellipsis: '…',
      )..layout(maxWidth: 180 * zoom);
      final r = Rect.fromCenter(
        center: (a + b) / 2,
        width: t.width + 12 * zoom,
        height: t.height + 6 * zoom,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(6 * zoom)),
        Paint()..color = panel,
      );
      t.paint(canvas, r.center - Offset(t.width / 2, t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_Links o) => true;
}
