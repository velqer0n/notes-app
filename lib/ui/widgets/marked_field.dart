import 'package:material_ui/material_ui.dart';

import '../../data/marks.dart';
import '../../data/models.dart';
import '../theme.dart';

/// Highlights, by [MarkPiece.high]: the same words stay readable on them in
/// a dark and in a light theme.
Color highColor(int i) => const [
  Color(0x66FFD54F),
  Color(0x6681C784),
  Color(0x6664B5F6),
  Color(0x66E57373),
][i.clamp(0, 3)];

/// The look of [p] in a text of [size].
TextStyle? markStyle(MarkPiece p, double size) => p.plain
    ? null
    : TextStyle(
        fontWeight: p.bold || p.head > 0 ? FontWeight.w700 : null,
        fontStyle: p.italic ? FontStyle.italic : null,
        backgroundColor: p.high == null ? null : highColor(p.high!),
        fontSize: switch (p.head) {
          1 => size * 1.45,
          2 => size * 1.2,
          _ => null,
        },
      );

/// Shows the styled words as they will look, their signs small and dim.
class MarksController extends TextEditingController {
  final bool Function() on;
  MarksController({super.text, required this.on});

  String? _of;
  List<MarkPiece> _pieces = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!on()) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    if (_of != text) {
      _of = text;
      _pieces = piecesOf(text);
    }
    final size = style?.fontSize ?? 16;
    final typing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final spans = <TextSpan>[];
    for (final p in _pieces) {
      var look = markStyle(p, size);
      if (p.sign) {
        look = (look ?? const TextStyle()).copyWith(
          color: NColors.textDim.withValues(alpha: 0.6),
          fontSize: size * 0.7,
          fontWeight: FontWeight.w400,
          fontStyle: FontStyle.normal,
        );
      }
      // The word being typed is underlined, as the keyboard has it.
      final cuts = [
        p.start,
        if (typing.isValid && !typing.isCollapsed) ...[
          if (typing.start > p.start && typing.start < p.end) typing.start,
          if (typing.end > p.start && typing.end < p.end) typing.end,
        ],
        p.end,
      ];
      for (var i = 0; i + 1 < cuts.length; i++) {
        final under =
            !typing.isCollapsed &&
            typing.isValid &&
            cuts[i] >= typing.start &&
            cuts[i + 1] <= typing.end;
        spans.add(
          TextSpan(
            text: text.substring(cuts[i], cuts[i + 1]),
            style: under
                ? (look ?? const TextStyle()).copyWith(
                    decoration: TextDecoration.underline,
                  )
                : look,
          ),
        );
      }
    }
    return TextSpan(style: style, children: spans);
  }
}

/// The text being written: what the row of styles works on, and where a new
/// block goes.
class WritingAt {
  final Node node;

  /// Id of the block; null = the note's own text.
  final String? block;

  /// Null in a table or a list: nothing to style there.
  final TextEditingController? text;
  final FocusNode? focus;
  final VoidCallback? onChanged;
  const WritingAt(
    this.node, {
    this.block,
    this.text,
    this.focus,
    this.onChanged,
  });

  /// The one with the keyboard now.
  static final now = ValueNotifier<WritingAt?>(null);

  /// The one written in last: stays when a button takes the keyboard away.
  static WritingAt? last;

  static void take(WritingAt at) {
    last = at;
    now.value = at;
  }

  /// The field is no more: nothing may be written through it.
  static void gone(FocusNode f) {
    if (last?.focus == f) last = null;
    // The row that listens may be going too: not while the tree comes down.
    Future.microtask(() => leave(f));
  }

  static void leave(FocusNode f) {
    if (now.value?.focus == f) now.value = null;
  }
}

/// A field whose words can be bold, highlighted, a heading…
class MarkedField extends StatefulWidget {
  final Key fieldKey;
  final TextEditingController controller;
  final Node node;
  final String? block;
  final ValueChanged<String> onChanged;
  final InputDecoration decoration;
  final UndoHistoryController? undo;
  final bool autofocus;
  final int minLines;
  final TextStyle style;
  const MarkedField({
    required this.fieldKey,
    required this.controller,
    required this.node,
    required this.onChanged,
    required this.decoration,
    this.block,
    this.undo,
    this.autofocus = false,
    this.minLines = 2,
    this.style = const TextStyle(fontSize: 16, height: 1.35),
  }) : super(key: null);

  @override
  State<MarkedField> createState() => _MarkedFieldState();
}

class _MarkedFieldState extends State<MarkedField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) return WritingAt.leave(_focus);
      WritingAt.take(
        WritingAt(
          widget.node,
          block: widget.block,
          text: widget.controller,
          focus: _focus,
          onChanged: () => widget.onChanged(widget.controller.text),
        ),
      );
    });
  }

  @override
  void dispose() {
    WritingAt.gone(_focus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: widget.fieldKey,
    controller: widget.controller,
    focusNode: _focus,
    undoController: widget.undo,
    autofocus: widget.autofocus,
    maxLines: null,
    minLines: widget.minLines,
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    style: widget.style,
    // A heading is taller than its neighbours.
    strutStyle: widget.node.marked ? StrutStyle.disabled : null,
    decoration: widget.decoration,
    onChanged: widget.onChanged,
  );
}

/// The row over the keyboard: bold, italics, highlight, heading, and a new
/// block at the cursor.
class StyleBar extends StatefulWidget {
  final Node node;

  /// Null where blocks are added in the sections only.
  final VoidCallback? onBlock;

  /// Further buttons at the end.
  final List<Widget> more;
  const StyleBar({
    super.key,
    required this.node,
    this.onBlock,
    this.more = const [],
  });

  @override
  State<StyleBar> createState() => _StyleBarState();
}

class _StyleBarState extends State<StyleBar> {
  bool _colors = false;

  void _apply(Marked Function(String t, int a, int b) f) {
    final at = WritingAt.now.value;
    final c = at?.text;
    if (at == null || c == null) return;
    final s = c.selection;
    final r = f(
      c.text,
      s.isValid ? s.start : c.text.length,
      s.isValid ? s.end : c.text.length,
    );
    // From now on the signs mean something in this note.
    at.node.data['marks'] = true;
    c.value = TextEditingValue(
      text: r.text,
      selection: TextSelection(baseOffset: r.start, extentOffset: r.end),
    );
    at.onChanged?.call();
    setState(() => _colors = false);
  }

  void _mark(MarkKind k, [int color = 0]) =>
      _apply((t, a, b) => toggleMark(t, a, b, k, color: color));

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: WritingAt.now,
    builder: (context, at, _) {
      if (at == null || at.node.id != widget.node.id) {
        return const SizedBox.shrink();
      }
      final styles = at.text != null;
      Widget btn(String key, IconData icon, String tip, VoidCallback f) =>
          IconButton(
            key: Key(key),
            tooltip: tip,
            icon: Icon(icon),
            onPressed: f,
          );
      return Material(
        key: const Key('styleBar'),
        color: NColors.bar,
        child: SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [
              if (styles && _colors) ...[
                btn(
                  'styleBack',
                  Icons.arrow_back,
                  'Назад',
                  () => setState(() => _colors = false),
                ),
                for (var i = 0; i < highSigns.length; i++)
                  IconButton(
                    key: Key('styleHigh_$i'),
                    tooltip: const ['Жёлтым', 'Зелёным', 'Синим', 'Красным'][i],
                    icon: CircleAvatar(
                      radius: 12,
                      backgroundColor: highColor(i).withValues(alpha: 1),
                    ),
                    onPressed: () => _mark(MarkKind.high, i),
                  ),
              ] else ...[
                if (styles) ...[
                  btn(
                    'styleBold',
                    Icons.format_bold,
                    'Жирный',
                    () => _mark(MarkKind.bold),
                  ),
                  btn(
                    'styleItalic',
                    Icons.format_italic,
                    'Курсив',
                    () => _mark(MarkKind.italic),
                  ),
                  btn(
                    'styleColors',
                    Icons.border_color,
                    'Выделить цветом',
                    () => setState(() => _colors = true),
                  ),
                  btn(
                    'styleHead',
                    Icons.title,
                    'Заголовок: большой, поменьше, обычный текст',
                    () => _apply(toggleHead),
                  ),
                ],
                if (widget.onBlock != null)
                  TextButton.icon(
                    key: const Key('styleBlock'),
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text('Блок'),
                    onPressed: widget.onBlock,
                  ),
                ...widget.more,
              ],
            ],
          ),
        ),
      );
    },
  );
}
