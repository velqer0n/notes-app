import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Parts one by one, scrolled; pages like in a book; everything in a row.
enum ReadMode {
  scroll('Прокрутка'),
  pages('Страницы'),
  feed('Всё подряд');

  const ReadMode(this.label);
  final String label;
}

class ReaderPaper {
  final String label;
  final Color back;
  final Color ink;
  const ReaderPaper(this.label, this.back, this.ink);
  bool get dark => back.computeLuminance() < 0.3;
  Color get dim => Color.lerp(ink, back, 0.45)!;
}

const readerPapers = [
  ReaderPaper('Белый', Color(0xFFFFFFFF), Color(0xFF1B1B1B)),
  ReaderPaper('Сепия', Color(0xFFF4ECD8), Color(0xFF4A3A28)),
  ReaderPaper('Серый', Color(0xFF2F363C), Color(0xFFD5DADF)),
  ReaderPaper('Чёрный', Color(0xFF000000), Color(0xFFB8B8B8)),
];

/// Fonts the phone has itself.
const readerFonts = [
  ('Обычный', 'sans-serif'),
  ('Книжный', 'serif'),
  ('Узкий', 'sans-serif-condensed'),
  ('Машинка', 'monospace'),
];

/// How stories look when read; the same for all of them.
class ReaderLook {
  final ReadMode mode;
  final double size;
  final double line;

  /// Between paragraphs, in lines.
  final double space;
  final double margin;
  final int font;
  final bool justify;

  /// First line of a paragraph set in.
  final bool indent;

  /// Of [readerPapers]; null = like the app.
  final int? paper;

  /// Null = the phone's own.
  final double? light;

  /// Of scrolling by itself, 1–10.
  final int speed;
  const ReaderLook({
    this.mode = ReadMode.scroll,
    this.size = 18,
    this.line = 1.5,
    this.space = 0.3,
    this.margin = 18,
    this.font = 0,
    this.justify = false,
    this.indent = true,
    this.paper,
    this.light,
    this.speed = 3,
  });

  factory ReaderLook.fromJson(Map<String, dynamic> j) {
    const d = ReaderLook();
    double n(String k, double or, double min, double max) =>
        ((j[k] as num?)?.toDouble() ?? or).clamp(min, max);
    int? i(String k, int max) => switch (j[k]) {
      final num v when v >= 0 && v <= max => v.toInt(),
      _ => null,
    };
    return ReaderLook(
      mode: ReadMode.values[i('mode', 2) ?? 0],
      size: n('size', d.size, 12, 40),
      line: n('line', d.line, 1.1, 2.4),
      space: n('space', d.space, 0, 1.5),
      margin: n('margin', d.margin, 4, 60),
      font: i('font', readerFonts.length - 1) ?? 0,
      justify: j['justify'] == true,
      indent: j['indent'] != false,
      paper: i('paper', readerPapers.length - 1),
      light: j['light'] is num ? n('light', 0.5, 0.01, 1) : null,
      speed: i('speed', 10) ?? d.speed,
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.index,
    'size': size,
    'line': line,
    'space': space,
    'margin': margin,
    'font': font,
    'justify': justify,
    'indent': indent,
    'paper': ?paper,
    'light': ?light,
    'speed': speed,
  };

  ReaderLook copyWith({
    ReadMode? mode,
    double? size,
    double? line,
    double? space,
    double? margin,
    int? font,
    bool? justify,
    bool? indent,
    int? Function()? paper,
    double? Function()? light,
    int? speed,
  }) => ReaderLook(
    mode: mode ?? this.mode,
    size: size ?? this.size,
    line: line ?? this.line,
    space: space ?? this.space,
    margin: margin ?? this.margin,
    font: font ?? this.font,
    justify: justify ?? this.justify,
    indent: indent ?? this.indent,
    paper: paper == null ? this.paper : paper(),
    light: light == null ? this.light : light(),
    speed: speed ?? this.speed,
  );

  ReaderPaper get page => paper == null
      ? ReaderPaper('Как в приложении', NColors.background, NColors.text)
      : readerPapers[paper!];

  TextStyle get style => TextStyle(
    inherit: false,
    fontFamily: readerFonts[font].$2,
    fontSize: size,
    height: line,
    color: page.ink,
    letterSpacing: 0,
    textBaseline: TextBaseline.alphabetic,
  );

  /// The same text with the same breaks?
  bool sameLayout(ReaderLook o) =>
      o.mode == mode &&
      o.size == size &&
      o.line == line &&
      o.space == space &&
      o.margin == margin &&
      o.font == font &&
      o.justify == justify &&
      o.indent == indent;
}

/// «Аа»: every change is seen at once on the page above.
class LookSheet extends StatefulWidget {
  final ReaderLook look;
  final ValueChanged<ReaderLook> onChanged;
  const LookSheet({super.key, required this.look, required this.onChanged});

  @override
  State<LookSheet> createState() => _LookSheetState();
}

class _LookSheetState extends State<LookSheet> {
  late ReaderLook _l = widget.look;

  void _set(ReaderLook l) {
    setState(() => _l = l);
    widget.onChanged(l);
  }

  Widget _step(
    String key,
    String label,
    String value,
    VoidCallback? less,
    VoidCallback? more,
  ) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        key: Key('${key}Less'),
        icon: const Icon(Icons.remove),
        onPressed: less,
      ),
      SizedBox(width: 48, child: Text(value, textAlign: TextAlign.center)),
      IconButton(
        key: Key('${key}More'),
        icon: const Icon(Icons.add),
        onPressed: more,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    String n(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
    VoidCallback? to(bool can, ReaderLook Function() l) =>
        can ? () => _set(l()) : null;
    double r(double v) => (v * 10).round() / 10;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final m in ReadMode.values)
                    ChoiceChip(
                      key: Key('mode_${m.name}'),
                      label: Text(m.label),
                      selected: _l.mode == m,
                      onSelected: (_) => _set(_l.copyWith(mode: m)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final p in [null, 0, 1, 2, 3])
                    _Swatch(
                      key: Key('paper_${p ?? 'app'}'),
                      paper: ReaderLook(paper: p).page,
                      selected: _l.paper == p,
                      onTap: () => _set(_l.copyWith(paper: () => p)),
                    ),
                ],
              ),
              Row(
                children: [
                  const Icon(Icons.brightness_6, size: 20),
                  Expanded(
                    child: Slider(
                      key: const Key('readerLight'),
                      min: 0.01,
                      value: _l.light ?? 0.5,
                      onChanged: (v) => _set(_l.copyWith(light: () => v)),
                    ),
                  ),
                  TextButton(
                    onPressed: _l.light == null
                        ? null
                        : () => _set(_l.copyWith(light: () => null)),
                    child: const Text('Как в телефоне'),
                  ),
                ],
              ),
              _step(
                'size',
                'Размер',
                '${_l.size.round()}',
                to(_l.size > 12, () => _l.copyWith(size: _l.size - 1)),
                to(_l.size < 40, () => _l.copyWith(size: _l.size + 1)),
              ),
              _step(
                'line',
                'Между строк',
                n(_l.line),
                to(_l.line > 1.1, () => _l.copyWith(line: r(_l.line - 0.1))),
                to(_l.line < 2.4, () => _l.copyWith(line: r(_l.line + 0.1))),
              ),
              _step(
                'space',
                'Между абзацами',
                n(_l.space),
                to(_l.space > 0, () => _l.copyWith(space: r(_l.space - 0.1))),
                to(_l.space < 1.5, () => _l.copyWith(space: r(_l.space + 0.1))),
              ),
              _step(
                'margin',
                'Поля по бокам',
                '${_l.margin.round()}',
                to(_l.margin > 4, () => _l.copyWith(margin: _l.margin - 2)),
                to(_l.margin < 60, () => _l.copyWith(margin: _l.margin + 2)),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final (i, f) in readerFonts.indexed)
                    ChoiceChip(
                      key: Key('font_$i'),
                      label: Text(f.$1, style: TextStyle(fontFamily: f.$2)),
                      selected: _l.font == i,
                      onSelected: (_) => _set(_l.copyWith(font: i)),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Красная строка'),
                value: _l.indent,
                onChanged: (v) => _set(_l.copyWith(indent: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('По ширине страницы'),
                value: _l.justify,
                onChanged: (v) => _set(_l.copyWith(justify: v)),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('lookReset'),
                  onPressed: () => _set(ReaderLook(mode: _l.mode)),
                  child: const Text('Вернуть как было'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final ReaderPaper paper;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    super.key,
    required this.paper,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    label: paper.label,
    button: true,
    selected: selected,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: paper.back,
          border: Border.all(
            color: selected ? context.accent : NColors.border,
            width: selected ? 3 : 1,
          ),
        ),
        child: Text('Аа', style: TextStyle(color: paper.ink)),
      ),
    ),
  );
}
