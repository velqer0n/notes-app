import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';

/// Pieces shared by the photo, sound and video editors.

/// A button of a tool: icon over a short name.
class ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;
  final double width;
  const ToolButton({
    super.key,
    required this.icon,
    required this.label,
    this.on = false,
    this.onTap,
    this.width = 74,
  });

  @override
  Widget build(BuildContext context) {
    final c = onTap == null
        ? Colors.white30
        : on
        ? context.accent
        : Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: width,
        height: 58,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: c, size: 24),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c, fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row of buttons that scrolls when it does not fit.
class ToolRow extends StatelessWidget {
  final List<Widget> children;
  const ToolRow({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, box) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: box.maxWidth),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: children,
        ),
      ),
    ),
  );
}

/// The number in a text like «-2.9°» or «1,5 с».
double? _numberIn(String s) {
  final m = RegExp(r'[-−+]?\d+(?:[.,]\d+)?').firstMatch(s)?.group(0);
  return m == null
      ? null
      : double.tryParse(m.replaceAll('−', '-').replaceAll(',', '.'));
}

/// A slider with its name and value. A double tap on the name puts it back; a
/// tap on the value lets it be typed. [steps]: buttons for one step less and
/// more in place of the name.
class ValueSlider extends StatelessWidget {
  final String label;
  final double value, min, max, reset;
  final String Function(double v)? show;
  final ValueChanged<double> onChanged;
  final VoidCallback? onEnd;
  final bool steps;
  const ValueSlider({
    super.key,
    required this.label,
    required this.value,
    this.min = -1,
    this.max = 1,
    this.reset = 0,
    this.show,
    required this.onChanged,
    this.onEnd,
    this.steps = false,
  });

  String text(double v) => show?.call(v) ?? '${(v * 100).round()}';

  double? shown(double v) => _numberIn(text(v));

  /// The smallest change that is seen.
  double get step =>
      [
        value,
        min + (max - min) / 3,
        min + (max - min) / 7,
      ].any((v) => text(v).contains(RegExp(r'\d[.,]\d')))
      ? 0.1
      : 1;

  /// The value shown as [n]; what is shown grows with the value.
  double valueOf(double n) {
    if (n <= (shown(min) ?? double.negativeInfinity)) return min;
    if (n >= (shown(max) ?? double.infinity)) return max;
    if ((shown(reset) ?? double.nan) == n) return reset;
    // The middle of all the values that are shown so.
    double edge(bool Function(double) below) {
      var lo = min, hi = max;
      for (var i = 0; i < 40; i++) {
        final m = (lo + hi) / 2;
        below(shown(m) ?? n) ? lo = m : hi = m;
      }
      return (lo + hi) / 2;
    }

    return (edge((x) => x < n - 1e-9) + edge((x) => x <= n + 1e-9)) / 2;
  }

  void _step(int by) {
    onChanged(valueOf((shown(value) ?? 0) + by * step));
    onEnd?.call();
  }

  Future<void> _type(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // The picture stays seen: it changes while one types.
      barrierColor: Colors.transparent,
      builder: (_) => _TypeValue(this),
    );
    onEnd?.call();
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (steps)
        _StepButton(
          key: const Key('stepLess'),
          icon: Icons.remove,
          tooltip: 'Чуть меньше',
          onTap: () => _step(-1),
        )
      else
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () {
            onChanged(reset);
            onEnd?.call();
          },
          child: SizedBox(
            width: 116,
            height: 40,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                // A long word gets smaller with big letters, not broken.
                child: label.contains(' ')
                    ? Text(
                        label,
                        maxLines: 2,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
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
      Expanded(
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: (v) {
            // Easy to hit where it does nothing.
            final near = (v - reset).abs() < (max - min) * 0.012;
            onChanged(near ? reset : v);
          },
          onChangeEnd: (_) => onEnd?.call(),
        ),
      ),
      if (steps)
        _StepButton(
          key: const Key('stepMore'),
          icon: Icons.add,
          tooltip: 'Чуть больше',
          onTap: () => _step(1),
        ),
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: InkWell(
          key: Key('type_$label'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _type(context),
          child: Container(
            constraints: const BoxConstraints(minWidth: 54),
            height: 34,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              text(value),
              maxLines: 1,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ),
      ),
    ],
  );
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _StepButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    color: Colors.white,
    iconSize: 22,
    constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
    padding: EdgeInsets.zero,
    icon: Icon(icon),
    onPressed: onTap,
  );
}

/// A value typed by hand, over the keyboard.
class _TypeValue extends StatefulWidget {
  final ValueSlider of;
  const _TypeValue(this.of);
  @override
  State<_TypeValue> createState() => _TypeValueState();
}

class _TypeValueState extends State<_TypeValue> {
  ValueSlider get _s => widget.of;
  late final _text = TextEditingController(text: _plain(_s.shown(_s.value)));

  String _plain(double? v) => v == null
      ? ''
      : v == v.roundToDouble()
      ? '${v.round()}'
      : '${double.parse(v.toStringAsFixed(2))}';

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _put() {
    final n = _numberIn(_text.text);
    if (n != null) _s.onChanged(_s.valueOf(n));
  }

  void _write(double v) {
    final lo = _s.shown(_s.min), hi = _s.shown(_s.max);
    if (lo != null && v < lo) v = lo;
    if (hi != null && v > hi) v = hi;
    final t = _plain(v);
    _text.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
    _put();
  }

  double get _now => _numberIn(_text.text) ?? _s.shown(_s.reset) ?? 0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      8,
      10,
      8,
      10 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${_s.label}: от ${_s.text(_s.min)} до ${_s.text(_s.max)}',
          textAlign: TextAlign.center,
          style: TextStyle(color: NColors.textDim),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            // Some keyboards for numbers have no minus.
            if ((_s.shown(_s.min) ?? 0) < 0)
              IconButton(
                key: const Key('typeSign'),
                tooltip: 'Плюс или минус',
                icon: const Text('±', style: TextStyle(fontSize: 22)),
                onPressed: () => _write(-_now),
              ),
            IconButton(
              tooltip: 'Чуть меньше',
              icon: const Icon(Icons.remove),
              onPressed: () => _write(_now - _s.step),
            ),
            Expanded(
              child: TextField(
                key: const Key('typeValue'),
                controller: _text,
                autofocus: true,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                onChanged: (_) => _put(),
                onSubmitted: (_) => Navigator.pop(context),
              ),
            ),
            IconButton(
              tooltip: 'Чуть больше',
              icon: const Icon(Icons.add),
              onPressed: () => _write(_now + _s.step),
            ),
            IconButton(
              key: const Key('typeReset'),
              tooltip: 'Как было сначала',
              icon: const Icon(Icons.restart_alt),
              onPressed: () => _write(_s.shown(_s.reset) ?? 0),
            ),
            TextButton(
              key: const Key('typeDone'),
              onPressed: () => Navigator.pop(context),
              child: const Text('ГОТОВО'),
            ),
          ],
        ),
      ],
    ),
  );
}

const swatches = [
  Color(0xFFFFFFFF),
  Color(0xFF000000),
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFD600),
  Color(0xFF34C759),
  Color(0xFF00C7BE),
  Color(0xFF1E88FF),
  Color(0xFF8A3FFC),
  Color(0xFFFF2EC4),
  Color(0xFF8D6E63),
  Color(0xFF9E9E9E),
];

/// Colours in a row, with one's own and the pipette.
class ColorRow extends StatelessWidget {
  final Color value;
  final ValueChanged<Color> onChanged;

  /// Takes the colour from the picture.
  final VoidCallback? onPipette;
  const ColorRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.onPipette,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      children: [
        if (onPipette != null)
          IconButton(
            key: const Key('pipette'),
            tooltip: 'Взять цвет с фото',
            color: Colors.white,
            icon: const Icon(Icons.colorize),
            onPressed: onPipette,
          ),
        IconButton(
          tooltip: 'Свой цвет',
          color: Colors.white,
          icon: const Icon(Icons.palette),
          onPressed: () async {
            final c = await showDialog<Color>(
              context: context,
              builder: (_) => _OwnColor(value),
            );
            if (c != null) onChanged(c);
          },
        ),
        for (final c in [if (!swatches.contains(value)) value, ...swatches])
          GestureDetector(
            onTap: () => onChanged(c),
            child: Container(
              width: 34,
              height: 34,
              margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
                border: Border.all(
                  color: c == value ? context.accent : Colors.white38,
                  width: c == value ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _OwnColor extends StatefulWidget {
  final Color from;
  const _OwnColor(this.from);
  @override
  State<_OwnColor> createState() => _OwnColorState();
}

class _OwnColorState extends State<_OwnColor> {
  late HSVColor _c = HSVColor.fromColor(widget.from);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Свой цвет'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 56,
          decoration: BoxDecoration(
            color: _c.toColor(),
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        for (final (label, v, max, set) in [
          ('Цвет', _c.hue, 360.0, _c.withHue),
          ('Насыщенность', _c.saturation, 1.0, _c.withSaturation),
          ('Яркость', _c.value, 1.0, _c.withValue),
        ])
          Row(
            children: [
              SizedBox(width: 100, child: Text(label)),
              Expanded(
                child: Slider(
                  value: v,
                  max: max,
                  onChanged: (x) => setState(() => _c = set(x)),
                ),
              ),
            ],
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('ОТМЕНА'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _c.toColor()),
        child: const Text('ГОТОВО'),
      ),
    ],
  );
}

/// How an edited file is kept.
enum SaveAs { fresh, replace, replaceAndTrash }

/// «Сохранить»: a new file, in place of the old one, or in place of it with
/// the old one gone. [notes]: how many notes show the file; with more than
/// one it is asked whether to change it in all.
Future<({SaveAs how, bool everywhere})?> askSave(
  BuildContext context, {
  required int notes,
  required String here,
}) async {
  final how = await showModalBottomSheet<SaveAs>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('saveFresh'),
              leading: Icon(Icons.add_to_photos, color: c.accent),
              title: const Text('Новый файл'),
              subtitle: const Text('Старый останется как есть'),
              onTap: () => Navigator.pop(c, SaveAs.fresh),
            ),
            ListTile(
              key: const Key('saveReplace'),
              leading: Icon(Icons.swap_horiz, color: c.accent),
              title: const Text('Заменить'),
              subtitle: const Text('Оригинал можно будет вернуть'),
              onTap: () => Navigator.pop(c, SaveAs.replace),
            ),
            ListTile(
              key: const Key('saveTrash'),
              leading: const Icon(Icons.delete_sweep, color: NColors.danger),
              title: const Text('Заменить и удалить оригинал'),
              subtitle: const Text(
                'Освободит место: оригинал полежит в корзине и удалится',
              ),
              onTap: () => Navigator.pop(c, SaveAs.replaceAndTrash),
            ),
          ],
        ),
      ),
    ),
  );
  if (how == null || !context.mounted) return null;
  if (how == SaveAs.fresh || notes < 2) return (how: how, everywhere: true);
  final all = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text('Файл стоит в заметках: $notes'),
      content: const Text('Где поменять?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('saveHere'),
          onPressed: () => Navigator.pop(c, false),
          child: Text('ТОЛЬКО В «$here»'),
        ),
        TextButton(
          key: const Key('saveEverywhere'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('ВЕЗДЕ'),
        ),
      ],
    ),
  );
  return all == null ? null : (how: how, everywhere: all);
}

/// «Выйти без сохранения?» — true: leave and forget the edit, false: leave
/// and keep it for the next time, null: stay.
/// [later] false: it cannot be kept.
Future<bool?> askLeave(BuildContext context, {bool later = true}) =>
    showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('Правки не сохранены'),
        actions: [
          TextButton(
            key: const Key('leaveDrop'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text(
              'НЕ СОХРАНЯТЬ',
              style: TextStyle(color: NColors.danger),
            ),
          ),
          if (later)
            TextButton(
              key: const Key('leaveKeep'),
              onPressed: () => Navigator.pop(c, false),
              child: const Text('ДОДЕЛАЮ ПОТОМ'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ОСТАТЬСЯ'),
          ),
        ],
      ),
    );

/// Grey squares: what is see-through.
void paintChecker(Canvas c, Rect r) {
  c.save();
  c.clipRect(r);
  c.drawRect(r, Paint()..color = const Color(0xFF9A9A9A));
  final dark = Paint()..color = const Color(0xFF6E6E6E);
  const s = 12.0;
  final from = math.max(0, -(r.top / s).floor());
  for (var j = from; j * s < r.height && r.top + j * s < 3000; j++) {
    for (var i = j.isEven ? 0 : 1; i * s < r.width; i += 2) {
      final x = r.left + i * s;
      if (x < -s || x > 3000) continue;
      c.drawRect(Rect.fromLTWH(x, r.top + j * s, s, s), dark);
    }
  }
  c.restore();
}

/// The name an edited copy gets: «Фото 3 (2)».
String editedName(String name, Iterable<String> taken, {String? ext}) {
  final dot = name.lastIndexOf('.');
  final has = dot > 0 && name.length - dot <= 5;
  final base = has ? name.substring(0, dot) : name;
  final end = ext ?? (has ? name.substring(dot) : '');
  final clean = base.replaceFirst(RegExp(r' \(\d+\)$'), '');
  final all = taken.toSet();
  for (var i = 2; ; i++) {
    final n = '$clean ($i)$end';
    if (!all.contains(n)) return n;
  }
}

/// Asks for the words of a text laid over a photo or video.
Future<String?> askLayerText(BuildContext context, String was) {
  final c = TextEditingController(text: was);
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Текст'),
      content: TextField(
        key: const Key('layerText'),
        controller: c,
        autofocus: true,
        maxLines: null,
        textCapitalization: TextCapitalization.sentences,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('layerTextOk'),
          onPressed: () => Navigator.pop(d, c.text),
          child: const Text('ГОТОВО'),
        ),
      ],
    ),
  );
}

const layerEmoji = [
  '❤️', '🔥', '⭐', '✨', '💥', '⚡', '💢', '💦', '💤', '💯', //
  '😂', '😍', '😭', '😱', '😡', '😎', '🥰', '🤔', '😴', '🤯',
  '👍', '👎', '👏', '🙏', '💪', '👑', '⚔️', '🗡️', '🛡️', '🎌',
  '🌸', '🌙', '☀️', '❄️', '🌊', '🍜', '🎵', '❓', '❗', '✅',
];
