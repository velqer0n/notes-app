/// What the signing screens share: zooming a picture under fingers, ink as
/// a picture, the kept signatures.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart' hide Ink;

import '../../data/ink.dart';
import '../../data/models.dart' show newId;
import '../../data/vault.dart';
import '../theme.dart';

const inkColors = [0x1A3FA0, 0x111111, 0x5B2A86];

Future<ui.Image> inkImage(Ink k, int color) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    k.rgba(color),
    k.width,
    k.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

/// Ink out of what was painted in black on nothing.
Future<Ink> inkOf(ui.Image im) async {
  final b = (await im.toByteData())!.buffer.asUint8List();
  final a = Uint8List(im.width * im.height);
  for (var i = 0; i < a.length; i++) {
    a[i] = b[i * 4 + 3];
  }
  return Ink(im.width, im.height, a);
}

Future<List<Sign>> loadSigns(Vault v) async => [
  for (final j in await v.store.readSigns(v.cipher)) ?Sign.read(j),
];

/// [s] in place of the one it was, or as a new one.
Future<Sign> keepSign(Vault v, Sign s) async {
  final all = await loadSigns(v);
  final now = s.id.isEmpty ? Sign(newId(), s.name, s.ink, s.color) : s;
  final i = all.indexWhere((x) => x.id == now.id);
  if (i < 0) {
    all.add(now);
  } else {
    all[i] = now;
  }
  await v.store.writeSigns(v.cipher, [for (final x in all) x.toJson()]);
  return now;
}

Future<void> dropSign(Vault v, String id) async {
  final all = await loadSigns(v)
    ..removeWhere((s) => s.id == id);
  await v.store.writeSigns(v.cipher, [for (final x in all) x.toJson()]);
}

/// Where a picture of a given shape lies on the screen: fitted, then moved
/// and zoomed by fingers.
class PaperView {
  double zoom = 1;
  Offset pan = Offset.zero;

  Rect rect(Size screen, double w, double h, {double pad = 12}) {
    final k = math.min(
      (screen.width - pad * 2) / w,
      (screen.height - pad * 2) / h,
    );
    return Rect.fromCenter(
      center: screen.center(Offset.zero) + pan,
      width: w * k * zoom,
      height: h * k * zoom,
    );
  }

  void reset() {
    zoom = 1;
    pan = Offset.zero;
  }

  /// [by] times closer, the point under the fingers staying under them.
  void pinch(Size screen, Offset focal, Offset delta, double by) {
    final was = zoom;
    zoom = (zoom * by).clamp(1.0, 12.0);
    final c = screen.center(Offset.zero);
    pan = focal - c - (focal - c - pan) * (zoom / was) + delta;
    if (zoom == 1) pan = Offset.zero;
  }
}

/// Where one finger came down and how far it went since. A gesture begins
/// only after some way, and that way must not be lost: corners are small.
class FingerWay {
  Offset? _down;
  Offset _last = Offset.zero;

  void down(PointerDownEvent e) => _down = e.localPosition;

  /// The place a gesture began at.
  Offset start(ScaleStartDetails d) {
    // Two fingers, or one left of two: where they are now.
    _last = d.pointerCount == 1
        ? _down ?? d.localFocalPoint
        : d.localFocalPoint;
    _down = null;
    return _last;
  }

  Offset step(ScaleUpdateDetails d) {
    final by = d.localFocalPoint - _last;
    _last = d.localFocalPoint;
    return by;
  }
}

/// A round place to pull at.
void paintKnob(Canvas c, Offset at, Color color, {IconData? icon}) {
  c.drawCircle(at, 13, Paint()..color = Colors.white);
  c.drawCircle(at, 11, Paint()..color = color);
  if (icon == null) return;
  final t = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        fontSize: 15,
        color: Colors.black,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  t.paint(c, at - Offset(t.width / 2, t.height / 2));
}

/// Blue, black, violet.
class InkColors extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const InkColors({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, c) in inkColors.indexed)
        Semantics(
          button: true,
          selected: c == value,
          label: const ['Синие чернила', 'Чёрные', 'Фиолетовые'][i],
          child: InkWell(
            key: Key('ink_$i'),
            customBorder: const CircleBorder(),
            onTap: () => onChanged(c),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: c == value ? context.accent : NColors.textDim,
                      width: c == value ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// A tool of the bottom bar: a sign over a word.
class SignTool extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;
  const SignTool(
    this.icon,
    this.label, {
    super.key,
    this.on = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? NColors.textDim.withValues(alpha: .4)
        : on
        ? context.accent
        : NColors.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
