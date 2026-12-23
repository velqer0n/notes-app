import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/story.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../export_text.dart';
import '../theme.dart';

/// Shows where a long text will be cut; null = given up.
Future<List<FoundPart>?> askParts(BuildContext context, String text) =>
    Navigator.push<List<FoundPart>>(
      context,
      MaterialPageRoute(builder: (_) => _PartsPreview(findParts(text))),
    );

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
                '${wordsLabel(countWords(p.text))} · ${p.text.trim().split('\n').first}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              value: _keep.contains(i),
              onChanged: i == 0
                  ? null
                  : (v) => setState(() => v! ? _keep.add(i) : _keep.remove(i)),
            ),
          ],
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

/// Parts from a .txt file added to the story [node]; true when some were.
Future<bool> addPartsFromFile(BuildContext context, Node node) async {
  final vault = context.vault;
  final files = await context.services.pickFiles();
  if (files.isEmpty || !context.mounted) return false;
  final texts = <String>[];
  for (final f in files) {
    final b = await f.readAsBytes();
    // Zero bytes right at the start: a Word file or a picture, not text.
    final utf16 = b.length > 1 && (b[0] == 0xFF || b[0] == 0xFE);
    if (!utf16 && b.take(4000).contains(0)) {
      if (context.mounted) {
        showSnack(context, 'Это не текстовый файл — нужен .txt');
      }
      return false;
    }
    texts.add(decodeTextFile(b));
  }
  if (!context.mounted) return false;
  final found = await askParts(context, texts.join('\n\n'));
  if (found == null || found.isEmpty) return false;
  addParts(node, found, DateTime.now());
  await vault.save(node);
  return true;
}

/// Makes a story of the long plain note [node]: a new note, the old one
/// stays as it is.
Future<Node?> noteToStory(BuildContext context, Node node) async {
  final vault = context.vault;
  final found = node.text.trim().isEmpty
      ? const <FoundPart>[]
      : await askParts(context, node.text);
  if (found == null) return null;
  final copy = await vault.duplicate(node.id, rename: false);
  final old = copy.sections;
  copy.data['template'] = 'story';
  copy.text = '';
  copy.sections = [];
  copy.data
    ..remove('viewMode')
    ..remove('reminder');
  final now = DateTime.now();
  addParts(copy, found, now);
  // The note's own sections, photos and all, are parts too.
  copy.sections = [
    ...storyParts(copy),
    for (final s in old)
      if (!s.isBlank) s..write(s.blocks, now),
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
  final vault = context.vault;
  final out = storyForExport(node, only: part);
  final title = part == null
      ? node.displayTitle
      : '${node.displayTitle} — ${out.sections.first.title}';
  final text = part == null
      ? exportText(node, vault: vault)
      : '$title\n\n${out.sections.first.text}';
  final dir = await services.tempDir();
  final name = title.replaceAll(RegExp(r'[\\/:*?"<>|\n]+'), ' ').trim();
  final short = name.length > 80 ? name.substring(0, 80) : name;
  final f = File('${dir.path}/$short.txt');
  await f.writeAsString(text);
  await services.shareFile(f, text: title);
}
