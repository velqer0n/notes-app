import '../../data/book_cut.dart';
import '../dialogs/dialogs.dart' show showSnack;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/marks.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Shows where a long text will be cut; null = given up.
Future<List<FoundPart>?> askParts(BuildContext context, String text) =>
    Navigator.push<List<FoundPart>>(
      context,
      MaterialPageRoute(builder: (_) => _PartsPreview(findParts(text))),
    );

/// «Разбить на главы»: the ways that suit [text], then its parts to look
/// through. Null: thought better of it, or it is too short.
Future<List<FoundPart>?> askCut(BuildContext context, String text) async {
  final ways = bookCuts(text);
  if (ways.isEmpty) {
    showSnack(context, 'Текст короткий, разбивать нечего');
    return null;
  }
  final way = await showModalBottomSheet<BookCut>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Разбить на главы'),
              subtitle: Text(
                'Сначала покажу, что получится. Текст не изменится',
              ),
            ),
            for (final (i, w) in ways.indexed)
              ListTile(
                key: Key('cut_$i'),
                leading: Icon(i == 0 ? Icons.auto_awesome : Icons.content_cut),
                title: Text('${w.name} · ${partsLabel(w.parts.length)}'),
                subtitle: Text(w.about),
                onTap: () => Navigator.pop(c, w),
              ),
          ],
        ),
      ),
    ),
  );
  if (way == null || !context.mounted) return null;
  return Navigator.push<List<FoundPart>>(
    context,
    MaterialPageRoute(builder: (_) => _PartsPreview(way.parts)),
  );
}

class _PartsPreview extends StatefulWidget {
  final List<FoundPart> found;
  const _PartsPreview(this.found);

  @override
  State<_PartsPreview> createState() => _PartsPreviewState();
}

class _PartsPreviewState extends State<_PartsPreview> {
  late final _keep = {for (var i = 0; i < widget.found.length; i++) i};

  @override
  Widget build(BuildContext context) {
    final found = widget.found;
    return Scaffold(
      appBar: AppBar(title: Text('Нашлось: ${partsLabel(found.length)}')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              found.length < 2
                  ? 'Заголовков вроде «Глава 1», «Часть 2» или «Пролог» в '
                        'тексте нет — всё станет одной частью. Разделить '
                        'её можно потом, при письме.'
                  : 'Если строка — не заголовок, снимите галочку: этот '
                        'кусок останется в предыдущей части.',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
          FoundTiles(
            found: found,
            keep: _keep,
            onChanged: () => setState(() {}),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton(
            key: const Key('foundOk'),
            onPressed: found.isEmpty
                ? null
                : () => Navigator.pop(context, joinUnticked(found, _keep)),
            child: Text('Готово: ${partsLabel(_keep.length)}'),
          ),
        ),
      ),
    );
  }
}

/// The parts found in a text, each to be ticked off as no part.
class FoundTiles extends StatelessWidget {
  final List<FoundPart> found;
  final Set<int> keep;
  final VoidCallback onChanged;
  const FoundTiles({
    super.key,
    required this.found,
    required this.keep,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (i, p) in found.indexed) ...[
        if (p.volume.isNotEmpty)
          ListTile(
            dense: true,
            title: Text(
              p.volume,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        CheckboxListTile(
          key: Key('found_$i'),
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(p.title.isEmpty ? 'Начало' : p.title),
          subtitle: Text(
            [
              wordsLabel(countWords(p.text)),
              plainText(p.text).trim().split('\n').first,
            ].where((s) => s.isNotEmpty).join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          value: keep.contains(i),
          onChanged: i == 0
              ? null
              : (v) {
                  v! ? keep.add(i) : keep.remove(i);
                  onChanged();
                },
        ),
      ],
    ],
  );
}

/// Makes a story of the long plain note [node]: a new note, the old one
/// stays as it is.
Future<Node?> noteToStory(BuildContext context, Node node) async {
  final vault = context.vault;
  final found = node.text.trim().isEmpty
      ? const <FoundPart>[]
      : await askParts(
          context,
          node.marked ? marksForStory(node.text) : node.text,
        );
  if (found == null) return null;
  final copy = await vault.duplicate(node.id, rename: false);
  final old = copy.sections;
  copy.data['template'] = 'story';
  copy.text = '';
  copy.sections = [];
  copy.data
    ..remove('viewMode')
    ..remove('marks')
    ..remove('reminder');
  final now = DateTime.now();
  addParts(copy, found, now);
  // The note's own sections, photos and all, are parts too.
  copy.sections = [
    ...storyParts(copy),
    for (final s in old)
      if (!s.isBlank)
        s
          ..more.remove('flow')
          ..write([
            for (final b in s.blocks)
              if (node.marked && b.kind == BlockKind.text)
                b..text = marksForStory(b.text)
              else
                b,
          ], now),
  ];
  await vault.save(copy);
  return copy;
}

/// The whole story, or one part, as a .txt file to send or keep.
Future<void> shareStoryText(
  BuildContext context,
  Node node, {
  String? part,
}) async {
  final services = context.services;
  final out = storyForExport(node, only: part);
  final title = part == null
      ? node.displayTitle
      : '${node.displayTitle} — ${out.sections.first.title}';
  final text = storyText(node, only: part);
  final dir = await services.tempDir();
  final name = title.replaceAll(RegExp(r'[\\/:*?"<>|\n]+'), ' ').trim();
  final short = name.length > 80 ? name.substring(0, 80) : name;
  final f = File('${dir.path}/$short.txt');
  await f.writeAsString(text);
  await services.shareFile(f, text: title);
}
