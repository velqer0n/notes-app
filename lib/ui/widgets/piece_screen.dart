import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../editor/video_stage.dart' show CropFrame;
import 'picture_file.dart';

/// Lets a piece of the picture [bytes] be framed: its place in shares of
/// the picture, null when nothing was chosen.
Future<Rect?> pickPiece(
  BuildContext context,
  Uint8List bytes, {
  required String title,
  required String ok,
  Rect? from,
}) => Navigator.push<Rect>(
  context,
  MaterialPageRoute(
    builder: (_) => PieceScreen(bytes, title: title, ok: ok, from: from),
  ),
);

/// The piece [r] (in shares) of the picture as a PNG; null when it does not
/// open.
Future<Uint8List?> cutPiece(Uint8List bytes, Rect r) async {
  try {
    final codec = await ui.instantiateImageCodec(await drawable(bytes));
    final im = (await codec.getNextFrame()).image;
    codec.dispose();
    final from = Rect.fromLTRB(
      (r.left * im.width).floorToDouble(),
      (r.top * im.height).floorToDouble(),
      (r.right * im.width).ceilToDouble(),
      (r.bottom * im.height).ceilToDouble(),
    );
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImageRect(im, from, Offset.zero & from.size, Paint());
    final out = await rec.endRecording().toImage(
      math.max(1, from.width.round()),
      math.max(1, from.height.round()),
    );
    im.dispose();
    final d = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    return d?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

class PieceScreen extends StatefulWidget {
  final Uint8List bytes;
  final String title, ok;
  final Rect? from;
  const PieceScreen(
    this.bytes, {
    super.key,
    required this.title,
    required this.ok,
    this.from,
  });

  @override
  State<PieceScreen> createState() => _PieceScreenState();
}

class _PieceScreenState extends State<PieceScreen> {
  late Rect _crop = widget.from ?? const Rect.fromLTRB(0.2, 0.3, 0.8, 0.7);
  late final ImageProvider _image = PictureBytes(widget.bytes);
  Size? _size;
  bool _bad = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_size != null) return;
    _image
        .resolve(createLocalImageConfiguration(context))
        .addListener(
          ImageStreamListener(
            (i, _) {
              final s = Size(i.image.width * 1.0, i.image.height * 1.0);
              i.dispose();
              if (mounted) setState(() => _size = s);
            },
            onError: (_, _) {
              if (mounted) setState(() => _bad = true);
            },
          ),
        );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: _bad
          ? const Center(child: Text('Эта картинка не открывается'))
          : _size == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      const air = 14.0;
                      final room = Size(
                        box.maxWidth - air * 2,
                        box.maxHeight - air * 2,
                      );
                      final s = applyBoxFit(
                        BoxFit.contain,
                        _size!,
                        room,
                      ).destination;
                      final at = Rect.fromCenter(
                        center: box.biggest.center(Offset.zero),
                        width: s.width,
                        height: s.height,
                      );
                      return Stack(
                        children: [
                          Positioned.fromRect(
                            rect: at,
                            child: Image(image: _image, fit: BoxFit.fill),
                          ),
                          Positioned.fill(
                            child: CropFrame(
                              crop: _crop,
                              at: at,
                              onChanged: (r) => setState(() => _crop = r),
                              onEnd: () {},
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('pieceOk'),
                      onPressed: () => Navigator.pop(context, _crop),
                      child: Text(widget.ok),
                    ),
                  ),
                ),
              ],
            ),
    ),
  );
}
