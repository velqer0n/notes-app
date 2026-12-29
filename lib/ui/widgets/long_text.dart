/// A text of hundreds of pages lying right in a note. Laid out whole it held
/// the screen for seconds, at opening and at every letter; here it stands in
/// pieces, and further ones come as they are scrolled to.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/marks.dart';
import '../../data/models.dart';
import '../screens/bodies/note_body.dart';
import 'marked_field.dart';

/// From this many letters a text is shown in pieces.
const longTextFrom = 40000;
const _pieceLetters = 6000;

/// [text] in pieces with what stood between them: put together they are the
/// same text. Cut at ends of lines, a line without an end at a space.
List<(String, String)> piecesOfLong(String text) {
  final out = <(String, String)>[];
  var from = 0;
  while (text.length - from > _pieceLetters * 1.5) {
    final near = from + _pieceLetters, far = from + _pieceLetters * 2;
    var at = text.indexOf('\n', near);
    if (at < 0 || at > far) at = text.indexOf(' ', near);
    if (at < 0) break;
    out.add((text.substring(from, at), text[at]));
    from = at + 1;
  }
  out.add((text.substring(from), ''));
  return out;
}

class LongText extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const LongText({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<LongText> createState() => _LongTextState();
}

class _LongTextState extends State<LongText>
    with AutomaticKeepAliveClientMixin {
  /// How far each note was scrolled to: built anew (an undo, another mode),
  /// it must not become shorter under the reader.
  static final _shownOf = Expando<int>();

  late List<(String, String)> _pieces;
  late List<MarksController> _fields;
  late String _whole;
  final _tail = GlobalKey();
  ScrollPosition? _scroll;

  @override
  bool get wantKeepAlive => true;

  int get _shown => (_shownOf[widget.node] ?? 1).clamp(1, _pieces.length);

  @override
  void initState() {
    super.initState();
    _cut();
  }

  void _cut() {
    _whole = widget.node.text;
    _pieces = piecesOfLong(_whole);
    _fields = [
      for (final (t, _) in _pieces)
        MarksController(text: t, on: () => widget.node.marked),
    ];
  }

  void _drop(List<MarksController> l) {
    for (final c in l) {
      c.dispose();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = Scrollable.maybeOf(context)?.position;
    if (s == _scroll) return;
    _scroll?.removeListener(_look);
    _scroll = s?..addListener(_look);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_look);
    _drop(_fields);
    super.dispose();
  }

  bool _asked = false;

  /// The end of what is shown comes near: one more piece.
  void _look() {
    if (_asked || !mounted || _shown >= _pieces.length) return;
    final box = _tail.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final tall = MediaQuery.sizeOf(context).height;
    if (box.localToGlobal(Offset.zero).dy > tall * 2.5) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      if (mounted) {
        setState(() => _shownOf[widget.node] = _shown + 1);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _written() {
    final b = StringBuffer();
    for (final (i, c) in _fields.indexed) {
      b
        ..write(c.text)
        ..write(_pieces[i].$2);
    }
    widget.node.text = _whole = b.toString();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Text added from outside (e.g. "Текст с фото"): show it.
    if (!identical(_whole, widget.node.text) && _whole != widget.node.text) {
      final old = _fields;
      _cut();
      WidgetsBinding.instance.addPostFrameCallback((_) => _drop(old));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    final n = _shown;
    EdgeInsets pad(int i) => EdgeInsets.fromLTRB(
      12,
      i == 0 ? 12 : 0,
      12,
      i == _pieces.length - 1 ? 12 : 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < n; i++)
          if (widget.viewMode)
            Padding(
              padding: pad(i),
              child: LinkifiedText(
                key: Key('longText_$i'),
                text: _fields[i].text,
                near: widget.node,
                style: const TextStyle(fontSize: 16, height: 1.35),
              ),
            )
          else ...[
            MarkedField(
              fieldKey: Key(i == 0 ? 'contentField' : 'contentField_$i'),
              controller: _fields[i],
              node: widget.node,
              minLines: 1,
              decoration: InputDecoration(
                isDense: true,
                contentPadding: pad(i),
              ),
              onChanged: (_) => _written(),
            ),
            WikiSuggestions(
              key: ObjectKey(_fields[i]),
              controller: _fields[i],
              near: widget.node,
              onInserted: _written,
            ),
          ],
        SizedBox(key: _tail),
        if (n < _pieces.length)
          Padding(
            key: const Key('longTextMore'),
            padding: const EdgeInsets.all(12),
            child: Text(
              'Листайте дальше · показано ${n * 100 ~/ _pieces.length}%',
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).hintColor),
            ),
          ),
      ],
    );
  }
}
