import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models.dart';
import '../../app_scope.dart';
import '../../theme.dart';

class NoteBody extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final bool autofocus;
  final UndoHistoryController undo;
  final VoidCallback onChanged;
  final String hint;

  const NoteBody({
    this.hint = 'Содержимое',
    super.key,
    required this.node,
    required this.viewMode,
    required this.undo,
    required this.onChanged,
    this.autofocus = false,
  });

  @override
  State<NoteBody> createState() => _NoteBodyState();
}

class _NoteBodyState extends State<NoteBody> {
  late final _c = TextEditingController(text: widget.node.text);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        minHeight: widget.hint == 'Содержимое' ? 220 : 0,
      ),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: widget.viewMode
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: LinkifiedText(
                text: widget.node.text.isEmpty
                    ? (widget.hint == 'Содержимое' ? 'Пусто' : '')
                    : widget.node.text,
                style: const TextStyle(fontSize: 16, height: 1.35),
              ),
            )
          : TextField(
              key: const Key('contentField'),
              controller: _c,
              undoController: widget.undo,
              autofocus: widget.autofocus,
              maxLines: null,
              minLines: widget.hint == 'Содержимое' ? 10 : 4,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 16, height: 1.35),
              decoration: InputDecoration(hintText: widget.hint),
              onChanged: (v) {
                widget.node.text = v;
                widget.onChanged();
              },
            ),
    );
  }
}

final _urlRe = RegExp(r'(https?://[^\s]+|www\.[^\s]+|\+?\d[\d\- ]{8,}\d)');

/// Selectable text with tappable web links and phone numbers.
class LinkifiedText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  const LinkifiedText({super.key, required this.text, this.style});

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _urlRe.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      final raw = m.group(0)!;
      final isPhone = !raw.contains('.') && !raw.contains('/');
      final url = isPhone
          ? 'tel:${raw.replaceAll(RegExp(r'[\s-]'), '')}'
          : (raw.startsWith('http') ? raw : 'https://$raw');
      spans.add(
        TextSpan(
          text: raw,
          style: const TextStyle(
            color: Color(0xFF64B5F6),
            decoration: TextDecoration.underline,
          ),
          recognizer: TapGestureRecognizer()
            ..onTap = () => context.services.openUrl(url),
        ),
      );
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return SelectableText.rich(TextSpan(style: style, children: spans));
  }
}
