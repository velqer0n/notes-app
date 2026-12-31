/// A page of a comic outside the reader: its small picture, the page whole,
/// and what is known of it («Сведения»).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../data/page_fix.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize, infoRow;

/// «1600 × 2400»; '' when not known.
String sizeWords(PageFacts f) => f.measured ? '${f.width} × ${f.height}' : '';

String factsLine(PageFacts f) => [
  if (f.measured) sizeWords(f),
  if (f.bytes > 0) formatSize(f.bytes),
  if (f.format.isNotEmpty) f.format,
].join(' · ');

/// [poor]: why it is worse than the others. [usual]: what the others are.
Future<void> showPageInfo(
  BuildContext context, {
  required String title,
  required String name,
  required Future<PageFacts> facts,
  String Function(PageFacts f)? poor,
  List<(IconData, String, String)> more = const [],
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      key: const Key('pageInfo'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: FutureBuilder(
        future: facts,
        builder: (c, s) {
          final f = s.data;
          final worse = f == null ? '' : poor?.call(f) ?? '';
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 8),
              infoRow(Icons.insert_drive_file_outlined, 'Файл', name),
              if (f == null)
                infoRow(Icons.hourglass_empty, 'Картинка', 'смотрю…')
              else ...[
                infoRow(
                  Icons.sd_storage,
                  'Весит',
                  f.bytes == 0 ? 'неизвестно' : formatSize(f.bytes),
                ),
                if (f.measured)
                  infoRow(
                    Icons.photo_size_select_large,
                    'Размер',
                    [
                      sizeWords(f),
                      if (f.width * f.height >= 100000)
                        megapixels(f.width, f.height),
                    ].join(' · '),
                  ),
                if (f.format.isNotEmpty)
                  infoRow(Icons.image_outlined, 'Формат', f.format),
                infoRow(
                  f.broken
                      ? Icons.broken_image_outlined
                      : worse.isNotEmpty
                      ? Icons.blur_on
                      : Icons.check_circle_outline,
                  'Состояние',
                  f.broken
                      ? f.fault
                      : worse.isNotEmpty
                      ? worse
                      : 'в порядке',
                ),
              ],
              for (final (i, l, v) in more) infoRow(i, l, v),
            ],
          );
        },
      ),
    ),
  ),
);

/// «3,8 Мп».
String megapixels(int w, int h) {
  final m = w * h / 1e6;
  return '${m.toStringAsFixed(m < 10 ? 1 : 0).replaceAll('.', ',')} Мп';
}

/// A page made small, one after another and only while it is on the screen.
class SourceThumb extends StatefulWidget {
  final PageSource source;
  final BoxFit fit;
  const SourceThumb(this.source, {super.key, this.fit = BoxFit.cover});

  @override
  State<SourceThumb> createState() => _SourceThumbState();
}

class _SourceThumbState extends State<SourceThumb> {
  static Completer<void>? _turn;
  ui.Image? _image;
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(SourceThumb old) {
    super.didUpdateWidget(old);
    if (old.source == widget.source) return;
    _image?.dispose();
    _image = null;
    _bad = false;
    unawaited(_load());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.source;
    while (_turn != null) {
      await _turn!.future;
    }
    if (!mounted || widget.source != s) return;
    final mine = _turn = Completer<void>();
    ui.Image? got;
    try {
      got = await smallPicture(await s.read(), 200);
    } catch (_) {
      // Said by the picture's face.
    } finally {
      _turn = null;
      mine.complete();
    }
    if (!mounted || widget.source != s) {
      got?.dispose();
      return;
    }
    setState(() {
      _image = got;
      _bad = got == null;
    });
  }

  @override
  Widget build(BuildContext context) => _bad
      ? Center(child: Icon(Icons.broken_image_outlined, color: NColors.danger))
      : _image == null
      ? ColoredBox(color: NColors.panel)
      : RawImage(
          image: _image,
          fit: widget.fit,
          alignment: Alignment.topCenter,
        );
}

/// [bytes] drawn at most [wide] across.
Future<ui.Image> smallPicture(Uint8List bytes, int wide) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(await drawable(bytes));
  final about = await ui.ImageDescriptor.encoded(buffer);
  final codec = await about.instantiateCodec(
    targetWidth: math.min(wide, about.width),
  );
  final f = await codec.getNextFrame();
  codec.dispose();
  about.dispose();
  buffer.dispose();
  return f.image;
}

/// One page whole, to be looked at closely.
class SourceView extends StatefulWidget {
  final PageSource source;
  const SourceView(this.source, {super.key});

  @override
  State<SourceView> createState() => _SourceViewState();
}

class _SourceViewState extends State<SourceView> {
  ui.Image? _image;
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(SourceView old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) unawaited(_load());
  }

  Future<void> _load() async {
    final s = widget.source;
    ui.Image? got;
    try {
      got = await smallPicture(await s.read(), 2000);
    } catch (_) {}
    if (!mounted || widget.source != s) {
      got?.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = got;
      _bad = got == null;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_bad) {
      return const Center(
        child: Text(
          'Эта страница не открывается',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    final i = _image;
    if (i == null) return const Center(child: CircularProgressIndicator());
    // A long strip is read down, not looked at as a thread.
    if (i.height > i.width * 3) {
      return SingleChildScrollView(
        child: SizedBox(
          width: double.infinity,
          child: RawImage(image: i, fit: BoxFit.fitWidth),
        ),
      );
    }
    return InteractiveViewer(
      maxScale: 6,
      child: SizedBox.expand(
        child: RawImage(image: i, fit: BoxFit.contain),
      ),
    );
  }
}
