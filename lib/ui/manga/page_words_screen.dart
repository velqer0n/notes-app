import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../data/page_text.dart';
import '../../data/page_words.dart';
import '../../data/photo_look.dart' show Box, Pixels;
import '../../data/translate_text.dart';
import '../../editor/video_stage.dart' show CropFrame;
import '../../services/comic_words.dart';
import '../../services/extra_part.dart';
import '../../services/text_eyes.dart' show readPage;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../parts.dart';
import '../screens/search_screen.dart';
import '../smart_choice.dart';
import '../theme.dart';
import 'words_paint.dart';

/// Words on one picture: read, translated, put right and laid over it.
class PageWordsScreen extends StatefulWidget {
  final String title;
  final Future<Uint8List> Function() bytes;

  /// Known already; null: read when the screen opens.
  final List<PageBubble>? words;

  /// Languages; [from] '' = by the letters.
  final String from, to;
  final Fixes fixes;

  /// Keeps the words with their page; null: a picture of its own. [smart]:
  /// who translated the page now, null = nobody anew.
  final Future<void> Function(List<PageBubble> words, String from, bool? smart)?
  onSave;

  /// A word is to be said another way in the whole comic.
  final Future<void> Function(String was, String now)? onFix;

  /// Keeps the picture with the words drawn in.
  final Future<void> Function(Uint8List png)? onPicture;

  /// Only reads: to look for something by what is written.
  final bool look;

  const PageWordsScreen({
    super.key,
    required this.title,
    required this.bytes,
    this.words,
    this.from = '',
    this.to = 'ru',
    this.fixes = const [],
    this.onSave,
    this.onFix,
    this.onPicture,
    this.look = false,
  });

  @override
  State<PageWordsScreen> createState() => _PageWordsScreenState();
}

class _PageWordsScreenState extends State<PageWordsScreen> {
  /// The picture in tiles: a long strip is too tall for one.
  final _tiles = <ui.Image>[];
  Pixels? _page;
  List<PageBubble> _words = [];
  WordsPaint _paint = WordsPaint(const []);
  late String _from = widget.from;
  late String _to = widget.to;
  final _view = TransformationController();
  String? _busy;
  bool _bad = false, _began = false, _plain = false, _changed = false;

  /// A new place being framed, in shares of the screen's middle.
  Rect? _frame;
  static const _tile = 2048;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_began) return;
    _began = true;
    unawaited(_open());
  }

  @override
  void dispose() {
    for (final t in _tiles) {
      t.dispose();
    }
    _view.dispose();
    super.dispose();
  }

  void _set(List<PageBubble> l) {
    _words = l;
    _paint = WordsPaint(l);
  }

  Future<void> _open() async {
    Pixels? p;
    try {
      final b = await widget.bytes();
      final d = await ui.ImageDescriptor.encoded(
        await ui.ImmutableBuffer.fromUint8List(await drawable(b)),
      );
      p = await readable(b, (d.width, d.height));
      d.dispose();
    } catch (_) {}
    if (p != null) {
      for (var y = 0; y < p.h; y += _tile) {
        final rows = math.min(_tile, p.h - y);
        final done = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          Uint8List.sublistView(p.rgba, y * p.w * 4, (y + rows) * p.w * 4),
          p.w,
          rows,
          ui.PixelFormat.rgba8888,
          done.complete,
        );
        final im = await done.future;
        if (!mounted) return im.dispose();
        _tiles.add(im);
      }
    }
    if (!mounted) return;
    setState(() {
      _page = p;
      _bad = p == null;
      _set([...?widget.words]);
    });
    if (p != null && widget.words == null) await _all();
  }

  /// The eyes and, unless only reading, the translator for [lang]; null when
  /// something was not got.
  Future<WordsMaker?> _maker() async {
    final s = context.services;
    if (!await partReady(context, ExtraPart.pages) || !mounted) return null;
    final m = WordsMaker.open(s);
    if (m == null) {
      showSnack(context, 'Работает только на телефоне с Android');
      return null;
    }
    return m.on(s, context.vault.settings.views['translator']);
  }

  /// Who translated the page here; null: it was not translated anew.
  bool? _smart;

  Future<bool> _translate(WordsMaker m, List<PageBubble> l) async {
    final lang = _from.isEmpty ? WordsMaker.langOf(l) : _from;
    if (l.isEmpty || lang == null || lang == _to) {
      if (lang == _to && l.isNotEmpty && mounted) {
        showSnack(context, 'Здесь и так ${translateLangs[_to]!.toLowerCase()}');
      }
      return false;
    }
    if (!await translatorReady(context, from: lang, to: _to) || !mounted) {
      return false;
    }
    final smart = smartOn(context, from: lang, to: _to);
    setState(() => _busy = 'Перевожу…');
    await m.translate(
      l,
      from: lang,
      to: _to,
      fixes: widget.fixes,
      smart: smart,
    );
    // One phrase says nothing of the page.
    if (l.length > 1 || _words.length < 2) _smart = smart;
    return true;
  }

  /// [what] with the eyes open; says what went wrong.
  Future<void> _with(
    String line,
    Future<void> Function(WordsMaker m) what,
  ) async {
    if (_busy != null) return;
    final m = await _maker();
    if (m == null || !mounted) return;
    setState(() => _busy = line);
    try {
      await what(m);
    } on PlatformException {
      if (mounted) {
        showSnack(
          context,
          'Не хватило памяти телефона. Закройте другие приложения и '
          'попробуйте ещё раз',
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Не вышло: $e');
    } finally {
      unawaited(m.close());
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _all() => _with('Читаю надписи…', (m) async {
    final got = await m.read(_page!, from: _from.isEmpty ? null : _from);
    if (!mounted) return;
    // What was written by hand stays, and no second words over it.
    final own = _words.where((b) => b.own).toList();
    final l = [
      ...own,
      for (final b in got)
        if (!own.any((o) => _meet(o.box, b.box))) b,
    ];
    setState(() => _set(l));
    if (l.isEmpty) {
      showSnack(context, 'Надписей не нашлось. Можно обвести место рамкой');
      return;
    }
    if (!widget.look) await _translate(m, l);
    if (mounted) await _keep();
  });

  static bool _meet(Box a, Box b) =>
      math.min(a.r, b.r) > math.max(a.l, b.l) &&
      math.min(a.b, b.b) > math.max(a.t, b.t);

  Future<void> _keep() async {
    setState(() {
      _changed = true;
      _set(_words);
    });
    await widget.onSave?.call(
      _words,
      _from.isEmpty ? WordsMaker.langOf(_words) ?? '' : _from,
      _smart,
    );
  }

  // ------------------------------------------------------------ one place

  /// Where the page lies in the area moved about.
  Rect _pageAt(Size room) {
    final p = _page!;
    // A page is seen whole, a strip across the screen.
    final k = p.h > p.w * 2.2
        ? room.width / p.w
        : math.min(room.width / p.w, room.height / p.h);
    final (w, h) = (p.w * k, p.h * k);
    return Rect.fromLTWH(
      math.max(0, (room.width - w) / 2),
      math.max(0, (room.height - h) / 2),
      w,
      h,
    );
  }

  Future<void> _framed(Size room) async {
    final f = _frame!;
    setState(() => _frame = null);
    final at = _pageAt(room);
    Offset to(double x, double y) {
      final s = _view.toScene(Offset(x * room.width, y * room.height));
      return (s - at.topLeft) / at.width;
    }

    final p = _page!;
    final a = to(f.left, f.top), b = to(f.right, f.bottom);
    final l = (a.dx * p.w).floor().clamp(0, p.w - 1);
    final t = (a.dy * p.w).floor().clamp(0, p.h - 1);
    final r = (b.dx * p.w).ceil().clamp(0, p.w);
    final d = (b.dy * p.w).ceil().clamp(0, p.h);
    if (r - l < 12 || d - t < 12) {
      showSnack(context, 'Рамка мимо картинки');
      return;
    }
    final bit = Uint8List((r - l) * (d - t) * 4);
    for (var y = t; y < d; y++) {
      bit.setRange(
        (y - t) * (r - l) * 4,
        (y - t + 1) * (r - l) * 4,
        p.rgba,
        (y * p.w + l) * 4,
      );
    }
    PageBubble? got;
    await _with('Читаю…', (m) async {
      final lines = [
        for (final x in await readPage(
          m.eyes,
          Pixels(bit, r - l, d - t),
          lang: _from.isEmpty ? null : _from,
        ))
          TextLine(
            LineBox([
              for (final (i, v) in x.box.at.indexed) v + (i.isEven ? l : t),
            ]),
            x.text,
            x.sure,
          ),
      ];
      // One frame is one place, however its lines stand.
      final parts = blocksOf(lines);
      final whole = TextBlock(
        parts.isEmpty
            ? [
                TextLine(
                  LineBox([
                    for (final (x, y) in [(l, t), (r, t), (r, d), (l, d)]) ...[
                      x.toDouble(),
                      y.toDouble(),
                    ],
                  ]),
                  '',
                  1,
                ),
              ]
            : [for (final b in parts) ...b.lines],
        parts.map((b) => b.text).fold('', joinLines),
      );
      var b = placeOf(whole, p);
      if (parts.isEmpty) {
        // Nothing read: the frame is the place, written in by hand.
        final box = Box(l / p.w, t / p.w, r / p.w, d / p.w);
        b = PageBubble(
          lines: [box],
          room: box,
          size: math.min(box.h, 0.03),
          paper: b.paper,
          text: '',
        );
      }
      b.on = true;
      if (!widget.look && b.text.isNotEmpty) await _translate(m, [b]);
      got = b;
    });
    final x = got;
    if (x == null || !mounted) return;
    await _edit(x, fresh: true);
  }

  Future<void> _edit(PageBubble b, {bool fresh = false}) async {
    final r = await showModalBottomSheet<(String, String, String)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _BubbleSheet(
        b,
        fresh: fresh,
        look: widget.look,
        fix: widget.onFix != null,
      ),
    );
    if (r == null || !mounted) return;
    final (what, text, out) = r;
    PageBubble like({required bool on, required bool own}) => PageBubble(
      lines: b.lines,
      room: b.room,
      size: b.size,
      upright: b.upright,
      paper: b.paper,
      text: text,
      out: out,
      on: on,
      own: own,
    );
    void put(PageBubble? x) {
      final l = [..._words];
      final i = l.indexOf(b);
      if (i >= 0) l.removeAt(i);
      if (x != null) l.insert(i < 0 ? l.length : i, x);
      _set(l);
    }

    switch (what) {
      case 'drop':
        put(null);
        await _keep();
      case 'hide':
        put(like(on: false, own: b.own));
        await _keep();
      case 'ok':
        put(like(on: true, own: b.own || fresh || out != b.out));
        await _keep();
      case 'again':
        final x = like(on: true, own: false);
        await _with('Перевожу…', (m) => _translate(m, [x]));
        if (!mounted) return;
        final there = _swap(b, x);
        if (there) await _keep();
        if (mounted) await _edit(x, fresh: !there);
      case 'find':
        await _find(text);
      case 'fix':
        await _fix(out);
    }
  }

  /// [x] in the place of [b]; false: [b] is not among the words yet.
  bool _swap(PageBubble b, PageBubble x) {
    final i = _words.indexOf(b);
    if (i < 0) return false;
    _set([..._words]..[i] = x);
    return true;
  }

  Future<void> _fix(String out) async {
    final was = await promptText(
      context,
      'Какое слово заменить',
      initial: out.split(RegExp(r'[\s,.!?…]+')).firstOrNull ?? '',
      ok: 'ДАЛЬШЕ',
      required: true,
    );
    if (was == null || !mounted) return;
    final now = await promptText(
      context,
      'На что заменить «${was.trim()}»',
      ok: 'ЗАМЕНИТЬ ВЕЗДЕ',
      required: true,
    );
    if (now == null || !mounted) return;
    setState(() => _busy = 'Заменяю…');
    try {
      for (final b in _words) {
        b.out = withFixes(b.out, [(was, now.trim())]);
      }
      await _keep();
      await widget.onFix!(was.trim(), now.trim());
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Only the words go, and only when asked to.
  Future<void> _find(String text) async {
    final q = await promptText(
      context,
      'Что искать',
      initial: text.replaceAll('\n', ' '),
      ok: 'ДАЛЬШЕ',
      required: true,
      multiline: true,
    );
    if (q == null || !mounted) return;
    final where = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(q, maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
            ListTile(
              key: const Key('findNotes'),
              leading: const Icon(Icons.search),
              title: const Text('В моих заметках'),
              onTap: () => Navigator.pop(c, 'notes'),
            ),
            ListTile(
              key: const Key('findNet'),
              leading: const Icon(Icons.public),
              title: const Text('В интернете'),
              subtitle: const Text(
                'Откроется браузер телефона. В поиск уйдут только эти слова, '
                'картинка останется здесь',
              ),
              onTap: () => Navigator.pop(c, 'net'),
            ),
          ],
        ),
      ),
    );
    if (where == null || !mounted) return;
    if (where == 'notes') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => SearchScreen(query: q)),
      );
    } else {
      await context.services.openUrl(
        Uri.https('www.google.com', '/search', {'q': q}).toString(),
      );
    }
  }

  // -------------------------------------------------------------- picture

  Future<void> _picture() async {
    if (_busy != null) return;
    setState(() => _busy = 'Сохраняю…');
    try {
      final b = await widget.bytes();
      final codec = await ui.instantiateImageCodec(await drawable(b));
      final im = (await codec.getNextFrame()).image;
      codec.dispose();
      final rec = ui.PictureRecorder();
      final c = Canvas(rec)..drawImage(im, Offset.zero, Paint());
      WordsPaint(
        _words,
      ).paint(c, Offset.zero & Size(im.width.toDouble(), im.height.toDouble()));
      final out = await rec.endRecording().toImage(im.width, im.height);
      im.dispose();
      final d = await out.toByteData(format: ui.ImageByteFormat.png);
      out.dispose();
      await widget.onPicture!(d!.buffer.asUint8List());
    } catch (_) {
      if (mounted) showSnack(context, 'Картинка не сохранилась');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _langs() async {
    var (from, to) = (_from, _to);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Языки'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LangLine('С какого', from, (v) => set(() => from = v), any: true),
              LangLine('На какой', to, (v) => set(() => to = v)),
              const SizedBox(height: 8),
              SmartChoice(onChanged: () => c.mounted ? set(() {}) : null),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              key: const Key('langsOk'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ПЕРЕВЕСТИ'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _from = from;
      _to = to;
    });
    await _all();
  }

  @override
  Widget build(BuildContext context) {
    final p = _page;
    return PopScope<Object?>(
      canPop: _frame == null,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => _frame = null);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          leading: BackButton(
            onPressed: () => _frame != null
                ? setState(() => _frame = null)
                : Navigator.pop(context, _changed),
          ),
          title: Text(
            _frame == null ? widget.title : 'Обведите надпись',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (p != null && _frame == null)
              PopupMenuButton<String>(
                key: const Key('wordsMore'),
                onSelected: (v) => switch (v) {
                  'again' => _all(),
                  'langs' => _langs(),
                  _ => _picture(),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'again',
                    child: Text(
                      widget.look ? 'Прочитать заново' : 'Перевести заново',
                    ),
                  ),
                  if (!widget.look && widget.onSave == null)
                    const PopupMenuItem(
                      key: Key('wordsLangs'),
                      value: 'langs',
                      child: Text('Языки'),
                    ),
                  if (widget.onPicture != null)
                    const PopupMenuItem(
                      key: Key('wordsPicture'),
                      value: 'picture',
                      child: Text('Сохранить картинкой'),
                    ),
                ],
              ),
          ],
        ),
        body: _bad
            ? const Center(child: Text('Эта картинка не открывается'))
            : p == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_busy != null) ...[
                    const LinearProgressIndicator(),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(_busy!, key: const Key('wordsBusy')),
                    ),
                  ],
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => _stage(box.biggest),
                    ),
                  ),
                  SafeArea(top: false, child: _buttons()),
                ],
              ),
      ),
    );
  }

  late Size _room;
  Widget _stage(Size room) {
    _room = room;
    final at = _pageAt(room);
    final all = Size(
      math.max(room.width, at.right),
      math.max(room.height, at.bottom),
    );
    final f = _frame;
    return Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            transformationController: _view,
            constrained: false,
            minScale: 1,
            maxScale: 6,
            child: SizedBox.fromSize(
              size: all,
              child: GestureDetector(
                key: const Key('wordsPage'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  if (_busy != null || _plain) return;
                  final o = (d.localPosition - at.topLeft) / at.width;
                  PageBubble? hit;
                  for (final b in _words) {
                    final x = b.box, y = b.room;
                    if (o.dx > math.min(x.l, y.l) - 0.01 &&
                        o.dx < math.max(x.r, y.r) + 0.01 &&
                        o.dy > math.min(x.t, y.t) - 0.01 &&
                        o.dy < math.max(x.b, y.b) + 0.01) {
                      hit = b;
                    }
                  }
                  if (hit != null) unawaited(_edit(hit));
                },
                child: CustomPaint(
                  painter: _Stage(
                    _tiles,
                    _page!.w,
                    at,
                    _plain || widget.look ? null : _paint,
                    _plain ? const [] : _words,
                    all: widget.look,
                    accent: context.accent,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (f != null)
          Positioned.fill(
            child: CropFrame(
              crop: f,
              at: Offset.zero & room,
              onChanged: (r) => setState(() => _frame = r),
              onEnd: () {},
            ),
          ),
      ],
    );
  }

  Widget _buttons() {
    if (_frame != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('frameOk'),
            onPressed: () => unawaited(_framed(_room)),
            child: Text(widget.look ? 'ПРОЧИТАТЬ' : 'ПРОЧИТАТЬ И ПЕРЕВЕСТИ'),
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_words.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              widget.look
                  ? 'Нажмите на надпись, чтобы искать по её словам'
                  : 'Нажмите на надпись, чтобы исправить. В рамке — то, что '
                        'оставлено как на рисунке',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            if (!widget.look)
              TextButton.icon(
                key: const Key('wordsPlain'),
                onPressed: () => setState(() => _plain = !_plain),
                icon: Icon(_plain ? Icons.translate : Icons.image_outlined),
                label: Text(_plain ? 'ПЕРЕВОД' : 'ОРИГИНАЛ'),
              ),
            TextButton.icon(
              key: const Key('wordsAdd'),
              onPressed: _busy != null
                  ? null
                  : () => setState(() {
                      _plain = false;
                      _frame = const Rect.fromLTRB(0.2, 0.35, 0.8, 0.6);
                    }),
              icon: const Icon(Icons.crop_free),
              label: const Text('ОБВЕСТИ МЕСТО'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Stage extends CustomPainter {
  final List<ui.Image> tiles;
  final int wide;
  final Rect at;
  final WordsPaint? words;
  final List<PageBubble> places;
  final bool all;
  final Color accent;
  const _Stage(
    this.tiles,
    this.wide,
    this.at,
    this.words,
    this.places, {
    required this.all,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final k = at.width / wide;
    var y = at.top;
    final p = Paint()..filterQuality = FilterQuality.medium;
    for (final t in tiles) {
      final to = Rect.fromLTWH(at.left, y, at.width, t.height * k);
      canvas.drawImageRect(
        t,
        Offset.zero & Size(t.width.toDouble(), t.height.toDouble()),
        to,
        p,
      );
      y = to.bottom;
    }
    words?.paint(canvas, at);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = accent;
    for (final b in places) {
      if (!all && b.on && b.out.isNotEmpty) continue;
      final x = b.box;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            at.left + x.l * at.width,
            at.top + x.t * at.width,
            at.left + x.r * at.width,
            at.top + x.b * at.width,
          ),
          const Radius.circular(4),
        ),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_Stage o) => true;
}

/// A line with a choice of a language.
class LangLine extends StatelessWidget {
  final String label, value;
  final ValueChanged<String> onChanged;
  final bool any;
  const LangLine(
    this.label,
    this.value,
    this.onChanged, {
    super.key,
    this.any = false,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: DropdownButton<String>(
      key: Key('lang_$label'),
      value: value,
      underline: const SizedBox(),
      items: [
        if (any) const DropdownMenuItem(value: '', child: Text('Сам узнает')),
        for (final e in translateLangs.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: (v) => onChanged(v!),
    ),
  );
}

class _BubbleSheet extends StatefulWidget {
  final PageBubble b;
  final bool fresh, look, fix;
  const _BubbleSheet(
    this.b, {
    required this.fresh,
    required this.look,
    required this.fix,
  });

  @override
  State<_BubbleSheet> createState() => _BubbleSheetState();
}

class _BubbleSheetState extends State<_BubbleSheet> {
  late final _text = TextEditingController(text: widget.b.text);
  late final _out = TextEditingController(text: widget.b.out);

  @override
  void dispose() {
    _text.dispose();
    _out.dispose();
    super.dispose();
  }

  void _go(String what) =>
      Navigator.pop(context, (what, _text.text.trim(), _out.text.trim()));

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    Widget act(String key, IconData icon, String label, VoidCallback on) =>
        TextButton.icon(
          key: Key(key),
          onPressed: on,
          icon: Icon(icon, size: 20),
          label: Text(label),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('bubbleText'),
              controller: _text,
              minLines: 1,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'На картинке',
                helperText: 'Если прочитано с ошибкой, исправьте',
              ),
            ),
            if (!widget.look) ...[
              Align(
                alignment: Alignment.centerRight,
                child: act(
                  'bubbleAgain',
                  Icons.translate,
                  'ПЕРЕВЕСТИ',
                  () => _go('again'),
                ),
              ),
              TextField(
                key: const Key('bubbleOut'),
                controller: _out,
                minLines: 1,
                maxLines: 6,
                decoration: const InputDecoration(labelText: 'Перевод'),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              children: [
                act('bubbleFind', Icons.search, 'ИСКАТЬ', () => _go('find')),
                act('bubbleCopy', Icons.copy, 'КОПИРОВАТЬ', () {
                  Clipboard.setData(
                    ClipboardData(
                      text: widget.look || _out.text.isEmpty
                          ? _text.text
                          : _out.text,
                    ),
                  );
                  Navigator.pop(context);
                }),
                if (widget.fix && !widget.fresh && b.out.isNotEmpty)
                  act(
                    'bubbleFix',
                    Icons.find_replace,
                    'СЛОВО ВЕЗДЕ',
                    () => _go('fix'),
                  ),
                if (!widget.look && !widget.fresh) ...[
                  if (b.on && b.out.isNotEmpty)
                    act(
                      'bubbleHide',
                      Icons.visibility_off_outlined,
                      'ОСТАВИТЬ КАК БЫЛО',
                      () => _go('hide'),
                    ),
                  act(
                    'bubbleDrop',
                    Icons.delete_outline,
                    'УБРАТЬ МЕСТО',
                    () => _go('drop'),
                  ),
                ],
              ],
            ),
            if (!widget.look) ...[
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('bubbleOk'),
                onPressed: () => _go('ok'),
                child: const Text('ВСТАВИТЬ СЮДА'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
