import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/marks.dart';
import '../../../data/models.dart';
import '../../../data/relations.dart';
import '../../app_scope.dart';
import '../../navigation.dart';
import '../../theme.dart';
import '../../widgets/item_icon.dart';
import '../../widgets/long_text.dart';
import '../../widgets/marked_field.dart';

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
  late final _c = MarksController(
    text: widget.node.text,
    on: () => widget.node.marked,
  );

  /// Decided when it is opened: a field must not change under the fingers.
  late bool _long = widget.node.text.length >= longTextFrom;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Text added from outside (e.g. "Текст с фото"): show it.
    if (!_long && _c.text != widget.node.text) {
      _c.value = TextEditingValue(
        text: widget.node.text,
        selection: TextSelection.collapsed(offset: widget.node.text.length),
      );
      _long = widget.node.text.length >= longTextFrom;
    }
    final plain = widget.hint == 'Содержимое';
    // Blocks go on right under the words: no empty space between.
    final short = plain && widget.node.flow != null;
    return Container(
      constraints: BoxConstraints(minHeight: plain && !short ? 220 : 0),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: _long
          ? LongText(
              node: widget.node,
              viewMode: widget.viewMode,
              onChanged: widget.onChanged,
            )
          : widget.viewMode && short && widget.node.text.trim().isEmpty
          ? const SizedBox.shrink()
          : widget.viewMode
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: LinkifiedText(
                text: widget.node.text.isEmpty
                    ? (plain ? 'Пусто' : '')
                    : widget.node.text,
                near: widget.node,
                style: const TextStyle(fontSize: 16, height: 1.35),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MarkedField(
                  fieldKey: const Key('contentField'),
                  controller: _c,
                  node: widget.node,
                  undo: widget.undo,
                  autofocus: widget.autofocus,
                  minLines: !plain
                      ? 4
                      : short
                      ? 2
                      : 10,
                  decoration: InputDecoration(hintText: widget.hint),
                  onChanged: (v) {
                    widget.node.text = v;
                    widget.onChanged();
                  },
                ),
                WikiSuggestions(
                  controller: _c,
                  near: widget.node,
                  onInserted: () {
                    widget.node.text = _c.text;
                    widget.onChanged();
                  },
                ),
              ],
            ),
    );
  }
}

final _linkRe = RegExp(
  r'(\[\[[^\[\]\n]{1,120}\]\]|https?://[^\s]+|www\.[^\s]+|\+?\d[\d\- ]{8,}\d)',
);

/// Selectable text with tappable web links, phone numbers and `[[notes]]`.
class LinkifiedText extends StatelessWidget {
  final String text;
  final TextStyle? style;

  /// The note the text belongs to: `[[links]]` prefer its folder.
  final Node? near;

  /// Whether bold, headings… are shown; null = as [near] says.
  final bool? marks;
  const LinkifiedText({
    super.key,
    required this.text,
    this.style,
    this.near,
    this.marks,
  });

  @override
  Widget build(BuildContext context) => SelectableText.rich(
    TextSpan(
      style: style,
      children: marks ?? near?.marked ?? false
          ? [
              for (final p in piecesOf(text))
                if (!p.sign)
                  TextSpan(
                    style: markStyle(p, style?.fontSize ?? 16),
                    children: _spans(context, text.substring(p.start, p.end)),
                  ),
            ]
          : _spans(context, text),
    ),
  );

  List<InlineSpan> _spans(BuildContext context, String text) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _linkRe.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      final raw = m.group(0)!;
      if (raw.startsWith('[[')) {
        final title = raw.substring(2, raw.length - 2).trim();
        final target = context.vault.resolveTitle(title, near: near);
        spans.add(
          TextSpan(
            text: title,
            style: TextStyle(
              color: target == null ? NColors.textDim : linkColor,
              decoration: TextDecoration.underline,
              decorationStyle: target == null
                  ? TextDecorationStyle.dashed
                  : TextDecorationStyle.solid,
            ),
            recognizer: TapGestureRecognizer()
              ..onTap = () => openWikiLink(context, title, near: near),
          ),
        );
      } else {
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
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return spans;
  }
}

/// Opens the note called [title]; offers to create it when there is none.
Future<void> openWikiLink(
  BuildContext context,
  String title, {
  Node? near,
}) async {
  final vault = context.vault;
  final target = vault.resolveTitle(title, near: near);
  if (target != null) {
    await openNode(context, target);
    return;
  }
  final choice = await showModalBottomSheet<CreateOption>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Заметки «$title» пока нет'),
              subtitle: const Text('Создать её рядом с этой?'),
            ),
            for (final o in createOptions.where(
              (o) =>
                  o.type != NodeType.folder &&
                  const {
                    null,
                    'title',
                    'character',
                    'group',
                  }.contains(o.template) &&
                  o.preset == null &&
                  o.type != NodeType.checklist,
            ))
              ListTile(
                key: Key('wikiCreate_${o.key}'),
                leading: Icon(o.icon, color: o.color),
                title: Text(o.label),
                onTap: () => Navigator.pop(c, o),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  final n = await vault.createNode(
    choice.type,
    near?.parentId,
    title: title,
    template: choice.template,
  );
  if (context.mounted) await openNode(context, n);
}

/// While typing `[[na…`, shows matching notes; tapping one completes the
/// link as `[[Naruto]]`.
class WikiSuggestions extends StatefulWidget {
  final TextEditingController controller;
  final Node? near;
  final VoidCallback onInserted;
  const WikiSuggestions({
    super.key,
    required this.controller,
    required this.onInserted,
    this.near,
  });

  @override
  State<WikiSuggestions> createState() => _WikiSuggestionsState();
}

class _WikiSuggestionsState extends State<WikiSuggestions> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    super.dispose();
  }

  void _update() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final open = openWikiQuery(c.text, c.selection.baseOffset);
    if (open == null) return const SizedBox.shrink();
    final vault = context.vault;
    final q = open.query.trim();
    final hits = (q.isEmpty ? vault.allNotes() : vault.search(q))
        .where((n) => n.id != widget.near?.id && n.title.trim().isNotEmpty)
        .take(8)
        .toList();
    void insert(String title) {
      final end = c.selection.baseOffset;
      final text = c.text.replaceRange(open.start, end, '[[$title]]');
      final pos = open.start + title.length + 4;
      c.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: pos),
      );
      widget.onInserted();
    }

    return Container(
      height: 44,
      color: NColors.panelLight,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        children: [
          for (final n in hits)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                key: Key('wiki_${n.id}'),
                avatar: SizedBox(width: 20, child: ItemIcon(node: n, size: 18)),
                label: Text(n.title.trim()),
                onPressed: () => insert(n.title.trim()),
              ),
            ),
          if (q.isNotEmpty)
            ActionChip(
              avatar: const Icon(Icons.add, size: 16),
              label: Text('Новая: $q'),
              onPressed: () => insert(q),
            ),
        ],
      ),
    );
  }
}
