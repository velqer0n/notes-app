/// «Сохранить статью»: a page as an ordinary note, or a recipe as a recipe.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/book_reader.dart';
import '../../data/marks.dart';
import '../../data/models.dart';
import '../../data/recipe.dart';
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// What the user wants of an article.
class ArticleWish {
  final String title;
  final bool pictures, recipe;

  /// Into this note, else a new one in [parentId].
  final Node? into;
  final String? parentId;
  const ArticleWish({
    required this.title,
    required this.pictures,
    required this.recipe,
    this.into,
    this.parentId,
  });
}

Future<ArticleWish?> askArticle(
  BuildContext context,
  WebArticle a, {
  Node? node,
  String? parentId,
}) => showModalBottomSheet<ArticleWish>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _Ask(a, node, parentId ?? node?.parentId),
);

class _Ask extends StatefulWidget {
  final WebArticle a;
  final Node? node;
  final String? parentId;
  const _Ask(this.a, this.node, this.parentId);
  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  late final _title = TextEditingController(text: widget.a.title);
  late var _parent = widget.parentId;
  late var _recipe = widget.a.recipe != null;
  late var _in = widget.node != null;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, v = context.vault;
    final dim = TextStyle(color: NColors.textDim, fontSize: 13);
    final pics = v.settings.views['textPics'] as bool? ?? true;
    final r = _recipe ? a.recipe : null;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Сохранить статью',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Text(
              r != null
                  ? 'Ингредиентов: ${r.ingredients.length} · шагов: '
                        '${r.steps.length}'
                  : [
                      'Слов: ${a.words}',
                      if (a.pics.isNotEmpty) 'картинок: ${a.pics.length}',
                      if (a.parts.length > 1) 'разделов: ${a.parts.length}',
                    ].join(' · '),
              style: dim,
            ),
            const SizedBox(height: 12),
            if (a.recipe != null)
              SegmentedButton<bool>(
                key: const Key('articleRecipe'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, label: Text('Рецептом')),
                  ButtonSegment(value: false, label: Text('Вся страница')),
                ],
                selected: {_recipe},
                onSelectionChanged: (x) => setState(() => _recipe = x.single),
              ),
            if (widget.node case final n? when !_recipe)
              SwitchListTile(
                key: const Key('articleIn'),
                contentPadding: EdgeInsets.zero,
                title: Text('Добавить в «${n.displayTitle}»'),
                value: _in,
                onChanged: (x) => setState(() => _in = x),
              ),
            if (_recipe || !_in) ...[
              const SizedBox(height: 8),
              TextField(
                key: const Key('articleTitle'),
                controller: _title,
                decoration: const InputDecoration(labelText: 'Название'),
              ),
              ListTile(
                key: const Key('articleWhere'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_open),
                title: Text(
                  _parent == null
                      ? 'Главная'
                      : v.get(_parent!)?.displayTitle ?? 'Главная',
                ),
                trailing: const Text('ДРУГАЯ'),
                onTap: () async {
                  final r = await pickFolder(
                    context,
                    v,
                    title: 'Куда сохранить?',
                    start: _parent,
                  );
                  if (r != null && mounted) setState(() => _parent = r.$2);
                },
              ),
            ],
            if (a.pics.isNotEmpty || (a.recipe?.picture ?? '').isNotEmpty)
              SwitchListTile(
                key: const Key('articlePics'),
                contentPadding: EdgeInsets.zero,
                title: Text(_recipe ? 'С фото блюда' : 'С картинками'),
                subtitle: _recipe
                    ? null
                    : const Text('Каждая на своём месте в тексте'),
                value: pics,
                onChanged: (x) {
                  context.app.keepView('textPics', x);
                  setState(() {});
                },
              ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('articleSave'),
              onPressed: () => Navigator.pop(
                context,
                ArticleWish(
                  title: _title.text.trim(),
                  pictures: pics,
                  recipe: _recipe,
                  into: _recipe || !_in ? null : widget.node,
                  parentId: _parent,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Writes [a] down; pictures that did not come leave no hole.
Future<Node> keepArticle(
  Vault v,
  PlatformServices services,
  WebArticle a,
  ArticleWish w,
  String url,
  Map<String, Uint8List> pictures,
) => services.whileBusy(() async {
  final dir = await services.tempDir();
  final old = w.into;
  final n =
      old ??
      await v.createNode(
        NodeType.note,
        w.parentId != null && v.get(w.parentId!) == null ? null : w.parentId,
        title: w.title,
        template: w.recipe ? 'recipe' : null,
      );
  Future<String?> image(String? from, String name) async {
    final b = pictures[from];
    if (b == null) return null;
    final f = File('${dir.path}/article_${newId()}.jpg');
    try {
      await f.writeAsBytes(b);
      return (await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: name,
      )).id;
    } finally {
      if (await f.exists()) await f.delete();
    }
  }

  if (a.recipe case final r? when w.recipe) {
    n.data.addAll({
      'ingredients': [
        for (final l in r.ingredients)
          if (parseIngredient(l) case final i?) i.toJson(),
      ],
      'steps': [for (final s in r.steps) CookStep(text: s).toJson()],
      if (r.prep > 0) 'prep': '${r.prep}',
      if (r.cook > 0) 'time': '${r.cook}',
      if (r.servings > 0) 'servings': '${r.servings}',
      if (r.kcal > 0) 'kcal': '${r.kcal}',
    });
    if (await image(r.picture, 'Фото') case final id?) {
      n
        ..data['photoId'] = id
        ..gallery = [id, ...n.gallery];
    }
  } else {
    // Signs of an old note stay as they were written.
    final marks = old == null || n.marked;
    final parts = <Section>[];
    var k = 0;
    for (final (i, (name, bits)) in a.parts.indexed) {
      final l = <Block>[];
      for (final b in bits) {
        if (b.kind == BlockKind.image) {
          final id = await image(a.pics[b.id], 'Картинка ${++k}');
          if (id != null) {
            l.add(Block(kind: BlockKind.image, ref: id, text: b.text));
          }
        } else {
          l.add(
            Block(
              kind: b.kind,
              ref: b.ref,
              text: marks || !markedIn(b) ? b.text : cleanMarks(b.text),
            ),
          );
        }
      }
      // The words before the first picture are the note itself.
      if (i == 0 && name.isEmpty && old == null) {
        final to = l.indexWhere((b) => b.kind != BlockKind.text);
        final own = to < 0 ? l : l.sublist(0, to);
        n.text = own.map((b) => b.text).join('\n\n');
        l.removeRange(0, own.length);
      }
      if (l.isEmpty) continue;
      parts.add(
        Section(title: name.isEmpty && old != null ? w.title : name)
          ..blocks = l,
      );
    }
    if (marks) n.data['marks'] = true;
    // Written once, read many times.
    if (old == null) n.data['viewMode'] = true;
    n.sections = [...n.sections, ...parts];
  }
  if (!n.attachments.any((x) => x.url == url)) {
    await v.addLink(n, url, name: 'Источник');
  }
  await v.save(n);
  return n;
});
