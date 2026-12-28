/// Two pictures one over the other: switched by a tap, parted by a curtain,
/// the differences marked in red. Both are zoomed together.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/page_fix.dart';
import '../../data/picture_diff.dart';
import '../manga/page_info.dart' show factsLine, smallPicture;
import '../theme.dart';
import 'compare_words.dart';

enum _Look { first, second, curtain, marks }

class ComparePicturesScreen extends StatefulWidget {
  final String title;
  final (String, String) names;

  /// Turned over one after another: the pages of two comics.
  final List<(PageSource, PageSource)> pairs;
  final List<String>? titles;
  final int at;
  final List<Widget> actions;
  const ComparePicturesScreen({
    super.key,
    this.title = 'Сравнение',
    this.names = const ('Первый', 'Второй'),
    required this.pairs,
    this.titles,
    this.at = 0,
    this.actions = const [],
  });

  @override
  State<ComparePicturesScreen> createState() => _ComparePicturesScreenState();
}

class _ComparePicturesScreenState extends State<ComparePicturesScreen> {
  late int _at = widget.at;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.titles?[_at] ?? widget.title),
      actions: [
        if (widget.pairs.length > 1) ...[
          IconButton(
            key: const Key('comparePrev'),
            tooltip: 'Предыдущая',
            icon: const Icon(Icons.chevron_left),
            onPressed: _at == 0 ? null : () => setState(() => _at--),
          ),
          IconButton(
            key: const Key('compareNext'),
            tooltip: 'Следующая',
            icon: const Icon(Icons.chevron_right),
            onPressed: _at + 1 == widget.pairs.length
                ? null
                : () => setState(() => _at++),
          ),
        ],
        ...widget.actions,
      ],
    ),
    body: PictureCompare(pair: widget.pairs[_at], names: widget.names),
  );
}

class PictureCompare extends StatefulWidget {
  final (PageSource, PageSource) pair;
  final (String, String) names;

  /// Said instead of what the pictures themselves weigh (frames of a video).
  final Widget Function(BuildContext, PictureDiff?)? about;
  const PictureCompare({
    super.key,
    required this.pair,
    this.names = const ('Первый', 'Второй'),
    this.about,
  });

  @override
  State<PictureCompare> createState() => _PictureCompareState();
}

class _PictureCompareState extends State<PictureCompare> {
  final _zoom = TransformationController();
  ui.Image? _a, _b;
  PageFacts? _fa, _fb;
  PictureDiff? _diff;
  bool _ready = false;
  int _turn = 0;

  // Kept from page to page.
  static _Look _look = _Look.curtain;
  double _split = 0.5;
  Size? _laid;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PictureCompare old) {
    super.didUpdateWidget(old);
    if (old.pair != widget.pair) unawaited(_load());
  }

  @override
  void dispose() {
    _turn++;
    _a?.dispose();
    _b?.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mine = ++_turn;
    if (_ready) setState(() => _ready = false);
    final (sa, sb) = widget.pair;
    final fa = await lookAtPage(sa), fb = await lookAtPage(sb);
    if (mine != _turn) return;
    ui.Image? a, b;
    PictureDiff? d;
    Future<ui.Image?> open(PageSource s, PageFacts f) async {
      if (f.hash == null) return null;
      try {
        return await smallPicture(await s.read(), 2400);
      } catch (_) {
        return null;
      }
    }

    try {
      a = await open(sa, fa);
      b = await open(sb, fb);
      if (mine == _turn) {
        d = await comparePictures(await sa.read(), fa, await sb.read(), fb);
      }
    } catch (_) {
      // Said in the words below.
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
      _fa = fa;
      _fb = fb;
      _diff = d;
      _ready = true;
      _laid = null;
    });
  }

  /// A long strip opens as wide as the screen, not as a thread.
  void _lay(Size s) {
    if (_laid == s) return;
    _laid = s;
    final i = _a ?? _b;
    var by = 1.0;
    if (i != null && i.height > i.width * 3) {
      by = math.max(1, s.width / (s.height * i.width / i.height));
    }
    _zoom.value = Matrix4.identity()
      ..translateByDouble(-(by - 1) * s.width / 2, 0, 0, 1)
      ..scaleByDouble(by, by, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final (na, nb) = widget.names;
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: Colors.black,
            child: !_ready
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(
                    builder: (context, c) {
                      _lay(c.biggest);
                      return _stage(context, c.biggest);
                    },
                  ),
          ),
        ),
        Material(
          color: NColors.panel,
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.42,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final (l, t) in [
                            (_Look.first, na),
                            (_Look.second, nb),
                            (_Look.curtain, 'Шторка'),
                            (_Look.marks, 'Отличия'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: Key('compareLook_${l.name}'),
                                label: Text(t),
                                showCheckmark: false,
                                selected: _look == l,
                                onSelected: (_) => setState(() => _look = l),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (!_ready)
                      const Text('Сравниваю…')
                    else if (widget.about case final f?)
                      f(context, _diff)
                    else
                      _words(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _words(BuildContext context) {
    final (na, nb) = widget.names;
    final dim = TextStyle(color: NColors.textDim, fontSize: 13);
    return Column(
      key: const Key('compareWords'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, t) in pictureVerdict(
          _fa!,
          _fb!,
          _diff,
          widget.names,
        ).indexed)
          Text(
            t,
            style: i == 0 ? const TextStyle(fontWeight: FontWeight.w600) : null,
          ),
        const SizedBox(height: 6),
        Text('$na: ${factsLine(_fa!)}', style: dim),
        Text('$nb: ${factsLine(_fb!)}', style: dim),
        Text(switch (_look) {
          _Look.marks =>
            (_diff?.partly ?? false) || (_diff?.other ?? false)
                ? 'Красным — где рисунок разный'
                : 'Отмечать нечего: рисунок совпадает',
          _Look.curtain => 'Тяните черту. Приближать — двумя пальцами',
          _ => 'Нажмите на картинку, чтобы переключить',
        }, style: dim),
      ],
    );
  }

  Widget _stage(BuildContext context, Size s) => Stack(
    fit: StackFit.expand,
    children: [
      ClipRect(
        child: CustomPaint(
          painter: _Painter(
            _a,
            _b,
            _diff,
            _look,
            _split,
            _zoom,
            Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
      GestureDetector(
        key: const Key('compareStage'),
        onTap: () => setState(
          () => _look = _look == _Look.first ? _Look.second : _Look.first,
        ),
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: 40,
          child: SizedBox.fromSize(
            size: s,
            child: const ColoredBox(color: Colors.transparent),
          ),
        ),
      ),
      if (_look == _Look.curtain)
        Positioned(
          left: _split * s.width - 24,
          top: 0,
          bottom: 0,
          width: 48,
          child: GestureDetector(
            key: const Key('compareSplit'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (d) => setState(
              () => _split = (_split + d.delta.dx / s.width).clamp(0.03, 0.97),
            ),
            child: const Center(
              child: CircleAvatar(
                radius: 16,
                backgroundColor: Colors.white,
                child: Icon(Icons.compare_arrows, color: Colors.black),
              ),
            ),
          ),
        ),
      if (_look != _Look.marks)
        Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: IgnorePointer(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _look == _Look.second
                    ? const SizedBox()
                    : _tag(widget.names.$1, _a == null),
                _look == _Look.first
                    ? const SizedBox()
                    : _tag(widget.names.$2, _b == null),
              ],
            ),
          ),
        ),
    ],
  );

  Widget _tag(String name, bool bad) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(
        bad ? '$name: не открывается' : name,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
    ),
  );
}

class _Painter extends CustomPainter {
  final ui.Image? a, b;
  final PictureDiff? diff;
  final _Look look;
  final double split;
  final TransformationController zoom;
  final Color line;
  _Painter(
    this.a,
    this.b,
    this.diff,
    this.look,
    this.split,
    this.zoom,
    this.line,
  ) : super(repaint: zoom);

  Rect _put(ui.Image i, Size s) => Alignment.center.inscribe(
    applyBoxFit(
      BoxFit.contain,
      Size(i.width.toDouble(), i.height.toDouble()),
      s,
    ).destination,
    Offset.zero & s,
  );

  void _draw(Canvas c, Size s, ui.Image? i, Rect clip) {
    if (i == null) return;
    c
      ..save()
      ..clipRect(clip)
      ..transform(zoom.value.storage)
      ..drawImageRect(
        i,
        Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()),
        _put(i, s),
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    switch (look) {
      case _Look.first:
        _draw(canvas, size, a, all);
      case _Look.second:
        _draw(canvas, size, b, all);
      case _Look.curtain:
        final x = size.width * split;
        _draw(canvas, size, a, Rect.fromLTRB(0, 0, x, size.height));
        _draw(canvas, size, b, Rect.fromLTRB(x, 0, size.width, size.height));
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          Paint()
            ..color = line
            ..strokeWidth = 2,
        );
      case _Look.marks:
        _draw(canvas, size, a, all);
        final d = diff, on = a;
        canvas.drawRect(all, Paint()..color = Colors.black45);
        if (d == null || on == null || d.fields.isEmpty) return;
        final r = _put(on, size);
        canvas
          ..save()
          ..transform(zoom.value.storage);
        final w = r.width / d.across, h = r.height / d.down;
        for (var i = 0; i < d.fields.length; i++) {
          final f = d.fields[i];
          if (f <= PictureDiff.far) continue;
          canvas.drawRect(
            Rect.fromLTWH(
              r.left + i % d.across * w,
              r.top + i ~/ d.across * h,
              w + 0.3,
              h + 0.3,
            ),
            Paint()
              ..color = Color.fromRGBO(
                255,
                40,
                40,
                0.35 + math.min(f, 128) / 256,
              ),
          );
        }
        canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Painter o) =>
      o.a != a ||
      o.b != b ||
      o.diff != diff ||
      o.look != look ||
      o.split != split;
}
