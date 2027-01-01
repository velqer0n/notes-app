/// «Что изменилось»: two variants of a drawing, the places where they
/// differ framed and numbered, each shown before and after.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/variants.dart';
import '../app_scope.dart';
import '../manga/page_info.dart' show smallPicture;
import '../theme.dart';
import '../widgets/media_grid.dart' show MediaItem;

/// [items]: the variants; [at] is compared with the first of them, or with
/// the one before it.
Future<void> openChanges(BuildContext context, List<MediaItem> items, int at) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ChangesScreen(items: items, at: math.max(1, at)),
      ),
    );

class ChangesScreen extends StatefulWidget {
  final List<MediaItem> items;
  final int at;
  const ChangesScreen({super.key, required this.items, required this.at});

  @override
  State<ChangesScreen> createState() => _ChangesScreenState();
}

class _ChangesScreenState extends State<ChangesScreen> {
  /// The two compared: any of them on either side.
  late int _at = widget.at, _with = 0;
  bool _second = true;
  bool _marks = true;
  ui.Image? _a, _b;
  Changes? _found;
  bool _ready = false;
  int _turn = 0;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _turn++;
    _a?.dispose();
    _b?.dispose();
    super.dispose();
  }

  /// The side on the screen becomes [to]; the one the other side has is
  /// changed with it.
  void _put(int to) {
    setState(() {
      if (_second) {
        if (to == _with) _with = _at;
        _at = to;
      } else {
        if (to == _at) _at = _with;
        _with = to;
      }
    });
    unawaited(_load());
  }

  /// The next one this way that is not on the other side.
  int? _next(int step) {
    final other = _second ? _with : _at;
    var i = (_second ? _at : _with) + step;
    if (i == other) i += step;
    return i < 0 || i >= widget.items.length ? null : i;
  }

  Future<void> _load() async {
    final mine = ++_turn;
    final v = context.vault;
    setState(() => _ready = false);
    ui.Image? a, b;
    Changes? found;
    try {
      final x = await v.readAttachment(widget.items[_with].$2.id);
      final y = await v.readAttachment(widget.items[_at].$2.id);
      a = await smallPicture(x, 2000);
      b = await smallPicture(y, 2000);
      if (mine == _turn) found = await changesOf(x, y);
    } catch (_) {
      // Said below: does not open.
    }
    if (mine != _turn) {
      a?.dispose();
      b?.dispose();
      return;
    }
    setState(() {
      _a?.dispose();
      _b?.dispose();
      _a = a;
      _b = b;
      _found = found;
      _ready = true;
    });
  }

  String get _words {
    final f = _found;
    if (f == null) return 'Одна из картинок не открывается';
    if (f.other) return 'Это разные рисунки, а не вариации одного';
    if (f.places.isEmpty) return 'Отличий не видно';
    final n = f.places.length;
    return [
      'Мест с отличиями: $n',
      if (f.share > 0.3) 'изменилось многое: фон, свет или цвет',
      if (f.moved) 'кадр немного сдвинут или крупнее',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final f = _found;
    final places = f?.places ?? const <Change>[];
    final many = widget.items.length > 2;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Что изменилось'),
        actions: [
          if (many) ...[
            IconButton(
              key: const Key('changesBack'),
              tooltip: 'Предыдущая вариация',
              icon: const Icon(Icons.chevron_left),
              onPressed: switch (_next(-1)) {
                final i? => () => _put(i),
                _ => null,
              },
            ),
            IconButton(
              key: const Key('changesNext'),
              tooltip: 'Следующая вариация',
              icon: const Icon(Icons.chevron_right),
              onPressed: switch (_next(1)) {
                final i? => () => _put(i),
                _ => null,
              },
            ),
          ],
        ],
      ),
      body: ListView(
        key: const Key('changesList'),
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.48,
            child: ColoredBox(
              color: Colors.black,
              child: !_ready
                  ? const Center(child: CircularProgressIndicator())
                  : GestureDetector(
                      key: const Key('changesStage'),
                      onTap: () => setState(() => _second = !_second),
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _Whole(_second ? _b : _a, [
                          if (_marks)
                            for (final p in places) _second ? p.b : p.a,
                        ], context.accent),
                      ),
                    ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              children: [
                for (final (on, t) in [
                  (false, 'Вариация ${_with + 1}'),
                  (true, 'Вариация ${_at + 1}'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: Key('changesSide_$on'),
                      label: Text(t),
                      showCheckmark: false,
                      selected: _second == on,
                      onSelected: (_) => setState(() => _second = on),
                    ),
                  ),
                FilterChip(
                  key: const Key('changesMarks'),
                  label: const Text('Рамки'),
                  selected: _marks,
                  onSelected: (x) => setState(() => _marks = x),
                ),
              ],
            ),
          ),
          if (many)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Вместо вариации ${(_second ? _at : _with) + 1} показать:',
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (var i = 0; i < widget.items.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              key: Key('changesPick_$i'),
                              label: Text('${i + 1}'),
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              selected: i == (_second ? _at : _with),
                              onSelected: (_) => _put(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Text(
              _ready ? _words : 'Сравниваю…',
              key: const Key('changesWords'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (_ready && places.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                'Нажмите на картинку, чтобы переключить. Ниже каждое место '
                'крупно: слева вариация ${_with + 1}, справа ${_at + 1}',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
          if (_ready)
            for (final (i, p) in places.take(24).indexed)
              Padding(
                key: Key('change_$i'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${i + 1}. ${_cap(placeWords(p.a))}'),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 150,
                      child: Row(
                        children: [
                          for (final (img, r) in [(_a, p.a), (_b, p.b)]) ...[
                            if (img == _b) const SizedBox(width: 8),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: CustomPaint(
                                  size: Size.infinite,
                                  painter: _Piece(img, r, NColors.panel),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

class _Whole extends CustomPainter {
  final ui.Image? image;
  final List<Rect> places;
  final Color line;
  _Whole(this.image, this.places, this.line);

  @override
  void paint(Canvas canvas, Size size) {
    final i = image;
    if (i == null) return;
    final whole = Size(i.width.toDouble(), i.height.toDouble());
    final to = Alignment.center.inscribe(
      applyBoxFit(BoxFit.contain, whole, size).destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      i,
      Offset.zero & whole,
      to,
      Paint()..filterQuality = FilterQuality.medium,
    );
    for (final (n, p) in places.indexed) {
      final r = Rect.fromLTRB(
        to.left + p.left * to.width,
        to.top + p.top * to.height,
        to.left + p.right * to.width,
        to.top + p.bottom * to.height,
      ).inflate(2);
      final box = RRect.fromRectAndRadius(r, const Radius.circular(4));
      canvas
        // Seen on light and on dark alike.
        ..drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = Colors.black54,
        )
        ..drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = line,
        );
      final t = TextPainter(
        text: TextSpan(
          text: '${n + 1}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = math.max(18.0, t.width + 8);
      final x = r.left.clamp(0.0, size.width - w);
      final y = (r.top - 18).clamp(0.0, size.height - 18);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, 18),
          const Radius.circular(4),
        ),
        Paint()..color = Colors.black87,
      );
      t.paint(canvas, Offset(x + (w - t.width) / 2, y + (18 - t.height) / 2));
    }
  }

  @override
  bool shouldRepaint(_Whole o) =>
      o.image != image || o.places.length != places.length || o.line != line;
}

/// A place of the picture, large, with a little of what is around it.
class _Piece extends CustomPainter {
  final ui.Image? image;
  final Rect place;
  final Color back;
  _Piece(this.image, this.place, this.back);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = back);
    final i = image;
    if (i == null) return;
    var r = Rect.fromLTRB(
      place.left * i.width,
      place.top * i.height,
      place.right * i.width,
      place.bottom * i.height,
    );
    r = r.inflate(math.max(r.longestSide * 0.25, i.width * 0.02));
    // As wide for its height as the window for it.
    final want = size.width / size.height;
    r = r.width / r.height < want
        ? Rect.fromCenter(
            center: r.center,
            width: r.height * want,
            height: r.height,
          )
        : Rect.fromCenter(
            center: r.center,
            width: r.width,
            height: r.width / want,
          );
    final k = size.width / r.width;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(k)
      ..translate(-r.left, -r.top)
      ..drawImage(i, Offset.zero, Paint()..filterQuality = FilterQuality.medium)
      ..restore();
  }

  @override
  bool shouldRepaint(_Piece o) => o.image != image || o.place != place;
}
