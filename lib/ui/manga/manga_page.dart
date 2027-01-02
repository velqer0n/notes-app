/// Pages of a chapter as pictures: read out of the encrypted archive when
/// they are about to be seen, very tall ones in pieces.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../core/shown_size.dart';
import '../../data/manga.dart';
import '../../data/page_stamp.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/photo_look.dart' show Box;
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import 'words_paint.dart';

/// Rows of a tall page in one piece: what every phone draws unshrunk.
const pieceRows = 2400;

/// A chapter opened for reading.
class OpenChapter {
  final Chapter chapter;
  final PageZip zip;
  final List<ZipEntry> pages;

  /// Of each page; what could not be measured is taken for a usual one.
  final List<(int, int)> sizes;
  final PlatformServices services;
  OpenChapter(this.chapter, this.zip, this.pages, this.sizes, this.services);

  static Future<OpenChapter> open(
    Vault v,
    PlatformServices services,
    Chapter c,
  ) async {
    final zip = await PageZip.open(sealed(v, c.att));
    final pages = zip.pages();
    final sizes = <(int, int)>[];
    final held = Stopwatch()..start();
    for (final e in pages) {
      sizes.add(await zip.sizeOf(e) ?? await _opened(zip, e) ?? (800, 1200));
      // Pieces read already come at once: the screen gets its turn too.
      if (held.elapsedMilliseconds > 8) {
        await Future<void>.delayed(Duration.zero);
        held.reset();
      }
    }
    return OpenChapter(c, zip, pages, sizes, services);
  }

  static Future<(int, int)?> _opened(PageZip zip, ZipEntry e) async {
    try {
      return await shownSize(await zip.read(e));
    } catch (_) {
      return null;
    }
  }

  int piecesOf(int page) {
    final h = sizes[page].$2;
    return h <= pieceRows * 1.5 ? 1 : (h / pieceRows).ceil();
  }

  final _whole = <int, Future<ui.Image>>{};

  /// The page undivided, for phones that cannot take pieces of it.
  Future<ui.Image> _all(int page, Uint8List bytes) {
    _whole.removeWhere((k, _) => (k - page).abs() > 1);
    return _whole[page] ??= () async {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        await drawable(bytes),
      );
      final codec = await ui.instantiateImageCodecFromBuffer(buffer);
      final f = await codec.getNextFrame();
      codec.dispose();
      return f.image;
    }();
  }

  /// Pages that move (GIF, some WebP).
  final _moving = <int>{};
  bool moves(int page) => _moving.contains(page);

  /// The page undivided, with all its frames; a strip-long one is made as
  /// small as every phone draws.
  Future<ui.Codec> codecOf(int page) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await drawable(await zip.read(pages[page])),
    );
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final k = math.min(
          1.0,
          math.min(8000 / math.max(w, h), math.sqrt(20e6 / (w * h))),
        );
        return k == 1 || piecesOf(page) == 1
            ? const ui.TargetImageSize()
            : ui.TargetImageSize(
                width: math.max(1, (w * k).round()),
                height: math.max(1, (h * k).round()),
              );
      },
    );
    if (codec.frameCount > 1) _moving.add(page);
    return codec;
  }

  /// A piece of a tall page.
  Future<ui.Image> decode(int page, int piece) async {
    final bytes = await zip.read(pages[page]);
    final top = piece * pieceRows;
    final got = await services.imagePart(bytes, top, pieceRows);
    if (got != null) {
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        got.rgba,
        got.width,
        got.height,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      return done.future;
    }
    final all = await _all(page, bytes);
    final (_, h) = sizes[page];
    final k = all.height / h;
    final rows = math.min(pieceRows, h - top);
    final rec = ui.PictureRecorder();
    final size = Size(all.width.toDouble(), math.max(1, rows * k));
    Canvas(rec).drawImageRect(
      all,
      Rect.fromLTWH(0, top * k, size.width, size.height),
      Offset.zero & size,
      Paint(),
    );
    return rec.endRecording().toImage(size.width.ceil(), size.height.ceil());
  }

  static const _thumbWide = 180;
  final _thumbs = <int, ui.Image>{};
  Future<void> _thumbTurn = Future.value();

  /// A small picture of the page, the top of a tall one. Made one by one,
  /// and only while [wanted] still says so.
  Future<ui.Image?> thumb(int page, bool Function() wanted) {
    if (_thumbs[page] case final i?) return Future.value(i);
    final done = _thumbTurn.then((_) async {
      if (_thumbs[page] case final i?) return i;
      if (!wanted()) return null;
      final bytes = await zip.read(pages[page]);
      final (w, h) = sizes[page];
      if (h > w * 3) {
        final got = await services.imagePart(bytes, 0, (w * 1.6).round());
        if (got != null) {
          final part = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            got.rgba,
            got.width,
            got.height,
            ui.PixelFormat.rgba8888,
            part.complete,
            targetWidth: math.min(_thumbWide, got.width),
          );
          return _thumbs[page] = await part.future;
        }
      }
      final codec = await ui.instantiateImageCodec(
        await drawable(bytes),
        targetWidth: math.min(_thumbWide, w),
      );
      final f = await codec.getNextFrame();
      codec.dispose();
      return _thumbs[page] = f.image;
    });
    _thumbTurn = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// The page without its empty margins, as shares of it; found once.
  final _crops = <(int, bool), Rect>{};
  Rect? cropOf(int page, [PageCover? cover]) => _crops[(page, cover != null)];
  Future<Rect> findCrop(int page, ui.Image image, [PageCover? cover]) async =>
      _crops[(page, cover != null)] ??= await contentOf(image, cover: cover);

  /// The name of a site in the corner of the pages, once it was looked for.
  final stamp = ValueNotifier<PageStamp?>(null);
  bool _sought = false;

  /// Looks at pages all over the chapter, one by one.
  Future<void> seekStamp() async {
    if (_sought) return;
    _sought = true;
    const most = 30;
    final step = math.max(1, pages.length / most);
    final left = <Uint8List>[], right = <Uint8List>[];
    for (var k = 0.0; k < pages.length; k += step) {
      try {
        final c = await _cornersOfPage(k.floor());
        if (c == null) continue;
        left.add(c.$1);
        right.add(c.$2);
      } catch (_) {
        // One that does not open tells nothing.
      }
    }
    stamp.value = await compute(findStamp, (left: left, right: right));
  }

  Future<(Uint8List, Uint8List)?> _cornersOfPage(int page) async {
    final (w, h) = sizes[page];
    if (w < cornerW || h < cornerH) return null;
    final bytes = await zip.read(pages[page]);
    ui.Image image;
    if (h > w * 3) {
      final got = await services.imagePart(bytes, h - cornerH, cornerH);
      if (got == null) return null;
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        got.rgba,
        got.width,
        got.height,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      image = await done.future;
    } else {
      final codec = await ui.instantiateImageCodec(await drawable(bytes));
      final moves = codec.frameCount > 1;
      image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (moves) {
        image.dispose();
        return null;
      }
    }
    try {
      final a = await cornerOf(image, right: false);
      final b = await cornerOf(image, right: true);
      return a == null || b == null ? null : (a, b);
    } finally {
      image.dispose();
    }
  }

  /// What lies over the stamp of each page.
  final _covers = <int, PageCover?>{};
  @visibleForTesting
  bool covered(int page) => _covers[page] != null;

  /// [image] is the page, or the last piece of it.
  Future<PageCover?> findCover(int page, ui.Image image) async {
    final s = stamp.value;
    // Made smaller, its dots are others.
    if (s == null || image.width != sizes[page].$1) return null;
    if (_covers.containsKey(page)) return _covers[page];
    final corner = await cornerOf(image, right: s.right);
    final c = corner == null ? null : coverOf(corner, s);
    if (c == null) return _covers[page] = null;
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      c.rgba,
      c.r - c.l,
      c.b - c.t,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    final patch = await done.future;
    return _covers[page] = PageCover(
      patch,
      (s.right ? image.width - cornerW : 0) + c.l,
      cornerH - c.t,
      image.width,
    );
  }
}

/// A patch over a page [wide] dots wide: its left side, and how high over the
/// lower edge of the page it begins.
class PageCover {
  final ui.Image patch;
  final int left, up, wide;
  const PageCover(this.patch, this.left, this.up, this.wide);

  /// Laid over a page that is as wide as [page] and ends with it.
  void paint(Canvas canvas, Rect page) {
    final k = page.width / wide;
    final size = Size(patch.width.toDouble(), patch.height.toDouble());
    canvas.drawImageRect(
      patch,
      Offset.zero & size,
      Offset(page.left + left * k, page.bottom - up * k) & size * k,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
}

/// A lower corner of [image], dot for dot; null when it is not as big.
Future<Uint8List?> cornerOf(ui.Image image, {required bool right}) async {
  if (image.width < cornerW || image.height < cornerH) return null;
  final rec = ui.PictureRecorder();
  Canvas(rec).drawImage(
    image,
    Offset(
      right ? cornerW - image.width.toDouble() : 0,
      cornerH - image.height.toDouble(),
    ),
    Paint(),
  );
  final pic = rec.endRecording();
  final small = await pic.toImage(cornerW, cornerH);
  pic.dispose();
  final data = await small.toByteData();
  small.dispose();
  return data?.buffer.asUint8List();
}

/// Where the drawing is in [image]: margins of one colour are left out, with
/// a little air. Only bare paper or black is a margin, and never more than
/// an eighth from a side: a pale sky or a dark wall is a part of the page.
Future<Rect> contentOf(ui.Image image, {PageCover? cover}) async {
  const whole = Rect.fromLTWH(0, 0, 1, 1);
  const w = 160;
  final h = (w * image.height / image.width).round().clamp(16, 800);
  final rec = ui.PictureRecorder();
  final all = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  final canvas = Canvas(rec)
    ..drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      all,
      Paint()..filterQuality = FilterQuality.medium,
    );
  cover?.paint(canvas, all);
  final small = await rec.endRecording().toImage(w, h);
  final data = await small.toByteData();
  small.dispose();
  if (data == null) return whole;
  (int, int, int) at(int x, int y) {
    final o = (y * w + x) * 4;
    return (data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2));
  }

  final (r0, g0, b0) = at(1, 1);
  final low = math.min(r0, math.min(g0, b0));
  final high = math.max(r0, math.max(g0, b0));
  // Old paper is yellowish; of any other tint, it is painted.
  final old = r0 >= g0 && g0 >= b0 && high - low <= 40;
  final paper = low >= 205 && (old || high - low <= 8);
  final black = high <= 24;
  if (!paper && !black) return whole;
  final most = paper ? 18 : 8;
  bool bare(int x, int y) {
    final (r, g, b) = at(x, y);
    return (r - r0).abs() <= most &&
        (g - g0).abs() <= most &&
        (b - b0).abs() <= most;
  }

  bool row(int y) {
    var n = 0;
    for (var x = 0; x < w; x++) {
      if (!bare(x, y)) n++;
    }
    return n <= 1;
  }

  bool col(int x) {
    var n = 0;
    for (var y = 0; y < h; y++) {
      if (!bare(x, y)) n++;
    }
    return n <= 1;
  }

  var top = 0, bottom = h, left = 0, right = w;
  while (top < h ~/ 8 && row(top)) {
    top++;
  }
  while (bottom > h - h ~/ 8 && row(bottom - 1)) {
    bottom--;
  }
  while (left < w ~/ 8 && col(left)) {
    left++;
  }
  while (right > w - w ~/ 8 && col(right - 1)) {
    right--;
  }
  return Rect.fromLTRB(
    math.max(0, left - 2) / w,
    math.max(0, top - 2) / h,
    math.min(w, right + 2) / w,
    math.min(h, bottom + 2) / h,
  );
}

class PageImage extends ImageProvider<PageImage> {
  final OpenChapter chapter;
  final int page;

  /// −1 = the whole page, though a strip would take it in pieces.
  final int piece;
  const PageImage(this.chapter, this.page, [this.piece = 0]);

  /// For a screen that shows a page at once.
  PageImage.whole(this.chapter, this.page)
    : piece = chapter.piecesOf(page) == 1 ? 0 : -1;

  @override
  Future<PageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(PageImage key, ImageDecoderCallback decode) {
    Never again(Object e, StackTrace s) {
      // Asked for again it may work (memory was short).
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      Error.throwWithStackTrace(e, s);
    }

    return piece < 0 || chapter.piecesOf(page) == 1
        ? MultiFrameImageStreamCompleter(
            codec: chapter.codecOf(page).then((c) => c, onError: again),
            scale: 1,
          )
        : OneFrameImageStreamCompleter(
            chapter
                .decode(page, piece)
                .then((i) => ImageInfo(image: i), onError: again),
          );
  }

  @override
  bool operator ==(Object other) =>
      other is PageImage &&
      // Opened anew after its pages were changed, it is another one.
      identical(other.chapter, chapter) &&
      other.page == page &&
      other.piece == piece;
  @override
  int get hashCode => Object.hash(identityHashCode(chapter), page, piece);
}

/// One page or a piece of it on the screen.
class PagePicture extends StatefulWidget {
  final PageImage image;

  /// Margins cut off; the page stands whole in its place.
  final bool crop;

  /// The name of the site in a corner is covered where nothing is under it.
  final bool clean;

  /// Only the left (−1) or the right (1) half of a wide page.
  final int half;
  final Alignment alignment;

  /// A piece of a strip fills its place exactly.
  final bool fill;

  /// A translation laid over the page.
  final WordsPaint? words;

  /// The phrase that sounds now.
  final Box? mark;

  /// Offered on a page that does not open.
  final VoidCallback? onReplace;
  const PagePicture(
    this.image, {
    super.key,
    this.crop = false,
    this.clean = false,
    this.half = 0,
    this.fill = false,
    this.onReplace,
    this.words,
    this.mark,
    this.alignment = Alignment.center,
  });

  @override
  State<PagePicture> createState() => _PagePictureState();
}

/// The page shown as it was drawn while a finger is held on its translation;
/// a strip is made of pieces, and all of them turn at once.
final _bare = ValueNotifier<(OpenChapter, int)?>(null);

class _PagePictureState extends State<PagePicture> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_got, onError: _lost);
  ImageInfo? _info;
  bool _bad = false;
  Rect _part = const Rect.fromLTWH(0, 0, 1, 1);
  PageCover? _cover;
  ValueNotifier<PageStamp?>? _stamp;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream == null) _ask();
  }

  @override
  void didUpdateWidget(PagePicture old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image ||
        old.crop != widget.crop ||
        old.clean != widget.clean) {
      _ask();
    }
  }

  void _ask() {
    _bad = false;
    final stamp = widget.clean ? widget.image.chapter.stamp : null;
    if (!identical(stamp, _stamp)) {
      _stamp?.removeListener(_ask);
      (_stamp = stamp)?.addListener(_ask);
    }
    if (stamp != null) unawaited(widget.image.chapter.seekStamp());
    _stream?.removeListener(_listener);
    _stream = widget.image.resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  /// The lower edge of the page is in this piece.
  bool get _last =>
      widget.image.piece < 0 ||
      widget.image.piece ==
          widget.image.chapter.piecesOf(widget.image.page) - 1;

  Future<void> _got(ImageInfo i, bool _) async {
    var part = const Rect.fromLTWH(0, 0, 1, 1);
    final c = widget.image.chapter;
    PageCover? cover;
    if (widget.clean && !c.moves(widget.image.page) && _last) {
      cover = await c.findCover(widget.image.page, i.image);
    }
    // Of a moving page the first frame does not tell what is empty.
    if (widget.crop && !c.moves(widget.image.page)) {
      part =
          c.cropOf(widget.image.page, cover) ??
          await c.findCrop(widget.image.page, i.image, cover);
    }
    if (!mounted) {
      i.dispose();
      return;
    }
    setState(() {
      _info?.dispose();
      _info = i;
      _part = part;
      _cover = cover;
    });
  }

  void _lost(Object e, StackTrace? s) {
    if (mounted) setState(() => _bad = true);
  }

  @override
  void dispose() {
    if (_holds) _bare.value = null;
    _stamp?.removeListener(_ask);
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_bad) {
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image_outlined,
                color: Colors.white54,
                size: 40,
              ),
              const SizedBox(height: 6),
              Text(
                'Страница ${widget.image.page + 1} не открывается',
                style: const TextStyle(color: Colors.white70),
              ),
              TextButton(
                key: Key('pageBad_${widget.image.page}'),
                onPressed: () => setState(_ask),
                child: const Text('ЕЩЁ РАЗ'),
              ),
              if (widget.onReplace != null)
                FilledButton(
                  key: Key('pageSwap_${widget.image.page}'),
                  onPressed: widget.onReplace,
                  child: const Text('Заменить'),
                ),
            ],
          ),
        ),
      );
    }
    final i = _info?.image;
    if (i == null) {
      return const Center(
        child: SizedBox.square(
          dimension: 28,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    _Paint paint(WordsPaint? words) => _Paint(
      i,
      switch (widget.half) {
        < 0 => Rect.fromLTRB(_part.left, _part.top, 0.5, _part.bottom),
        > 0 => Rect.fromLTRB(0.5, _part.top, _part.right, _part.bottom),
        _ => _part,
      },
      widget.fill,
      widget.alignment,
      words,
      widget.image.piece <= 0
          ? 0
          : widget.image.piece *
                pieceRows /
                math.max(1, widget.image.chapter.sizes[widget.image.page].$1),
      widget.mark,
      _cover,
    );
    final words = widget.words;
    if (words == null) {
      return CustomPaint(size: Size.infinite, painter: paint(null));
    }
    final me = (widget.image.chapter, widget.image.page);
    return RawGestureDetector(
      gestures: {
        _HoldWords: GestureRecognizerFactoryWithHandlers<_HoldWords>(
          _HoldWords.new,
          (g) => g
            ..on = (at) {
              final size = context.size;
              return size != null && paint(words).hits(at, size);
            }
            ..onLongPressStart = (_) {
              _holds = true;
              _bare.value = me;
            }
            ..onLongPressEnd = ((_) => _back())
            ..onLongPressCancel = _back,
        ),
      },
      child: ValueListenableBuilder(
        valueListenable: _bare,
        builder: (_, held, _) => CustomPaint(
          size: Size.infinite,
          painter: paint(held == me ? null : words),
        ),
      ),
    );
  }

  bool _holds = false;
  void _back() {
    if (!_holds) return;
    _holds = false;
    _bare.value = null;
  }
}

/// A hold on translated words, a little sooner than that for the menu of
/// the page: anywhere else the menu comes as before.
class _HoldWords extends LongPressGestureRecognizer {
  _HoldWords() : super(duration: const Duration(milliseconds: 350));
  bool Function(Offset at)? on;

  @override
  bool isPointerAllowed(PointerDownEvent e) =>
      (on?.call(e.localPosition) ?? false) && super.isPointerAllowed(e);
}

class _Paint extends CustomPainter {
  final ui.Image image;
  final Rect part;
  final bool fill;
  final Alignment alignment;
  final WordsPaint? words;

  /// Where the piece begins on the page, in shares of its width.
  final double from;
  final Box? mark;
  final PageCover? cover;
  const _Paint(
    this.image,
    this.part,
    this.fill,
    this.alignment,
    this.words,
    this.from,
    this.mark,
    this.cover,
  );

  /// What of the picture is shown, and where in [size] it goes.
  (Rect, Rect) _places(Size size) {
    final src = Rect.fromLTRB(
      part.left * image.width,
      part.top * image.height,
      part.right * image.width,
      part.bottom * image.height,
    );
    // Measured wrong, it would be squeezed: then it is shown whole instead.
    final own =
        (size.width * src.height / src.width - size.height).abs() <=
        math.max(4, size.height * 0.03);
    return (
      src,
      fill && own
          ? Offset.zero & size
          : alignment.inscribe(
              applyBoxFit(BoxFit.contain, src.size, size).destination,
              Offset.zero & size,
            ),
    );
  }

  /// Where the whole page would lie.
  Rect _whole(Rect src, Rect to) {
    final k = to.width / src.width, wide = image.width * k;
    return Rect.fromLTWH(
      to.left - src.left * k,
      to.top - src.top * k - from * wide,
      wide,
      wide,
    );
  }

  /// Whether translated words lie at [at].
  bool hits(Offset at, Size size) {
    final (src, to) = _places(size);
    return words != null &&
        src.width > 0 &&
        to.contains(at) &&
        words!.at(at, _whole(src, to));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final (src, to) = _places(size);
    canvas.drawImageRect(
      image,
      src,
      to,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = !fill,
    );
    final words = this.words;
    if (words == null && mark == null && cover == null || src.width <= 0) {
      return;
    }
    canvas
      ..save()
      ..clipRect(to);
    final page = _whole(src, to);
    final k = page.width / image.width;
    cover?.paint(
      canvas,
      Rect.fromLTWH(
        page.left,
        to.top - src.top * k,
        page.width,
        image.height * k,
      ),
    );
    words?.paint(canvas, page);
    if (mark case final m?) {
      final w = page.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            page.left + m.l * w,
            page.top + m.t * w,
            page.left + m.r * w,
            page.top + m.b * w,
          ).inflate(w * 0.012),
          Radius.circular(w * 0.02),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, w * 0.006)
          ..color = const Color(0xFFFFB300),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Paint o) =>
      o.image != image ||
      o.part != part ||
      o.fill != fill ||
      !identical(o.words, words) ||
      !identical(o.mark, mark) ||
      !identical(o.cover, cover) ||
      o.from != from ||
      o.alignment != alignment;
}
