import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/marks.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/ui/web/web_article_ui.dart';
import 'package:notty/ui/web/web_photos_screen.dart';

import 'fakes.dart';
import 'helpers.dart' show newVault;

const _url = 'https://blog.site/kak-sazhat-klen';
final _words =
    'Клён любит свет и не любит сквозняка, поэтому место важно. ' * 4;

final _page =
    '''
<html><head><title>Клён | Сад</title><meta property="og:image" content="/big.jpg"></head><body>
<header class="header"><nav><a href="/">Главная</a></nav></header>
<div class="menu"><ul><li>О нас</li></ul></div>
<main><article>
<h1>Как посадить клён</h1>
<p>$_words</p>
<p>Вот <b>самое важное</b> и <i>остальное</i>.</p>
<figure><img src="data:image/gif;base64,R0" data-src="/p/1.jpg"><figcaption>Саженец весной</figcaption></figure>
<div class="adv-banner"><p>Купите лопату</p></div>
<p>Реклама</p>
<h2>Что нужно</h2>
<ul><li>Лопата</li><li><p>Вода</p><ul><li>тёплая</li></ul></li></ul>
<h3>Сроки</h3>
<table><tr><th>Месяц</th><th>Можно</th></tr><tr><td>Май</td><td>да</td></tr></table>
<h2>Порядок</h2>
<ol><li>Выкопать яму</li><li>Посадить <img srcset="/s.jpg 300w, /p/2.jpg 1200w" src="/s.jpg"></li></ol>
<blockquote>Не спешите</blockquote>
<img src="/icons/share.png">
<h2>Читайте также</h2><p>Десять видов ёлок</p>
</article>
<section class="comments"><p>Первый! $_words</p></section></main>
<footer>2026</footer></body></html>''';

const _recipe = '''
<html><body><h1>Плов</h1><article><p>Бабушкин рецепт, который всегда выходит.</p></article>
<script type="application/ld+json">{"@graph":[{"@type":"WebPage"},{"@type":["Recipe"],
"name":"Плов","image":[{"url":"/plov.jpg"}],"prepTime":"PT20M","totalTime":"PT1H50M",
"recipeYield":["6","6 порций"],"nutrition":{"calories":"520 ккал"},
"recipeIngredient":["Рис — 1 кг","Соль по вкусу"],
"recipeInstructions":[{"@type":"HowToSection","itemListElement":[
{"@type":"HowToStep","text":"Обжарить лук"},{"@type":"HowToStep","text":"Залить &amp; ждать"}]}]}]}</script>
</body></html>''';

void main() {
  test('words, lists, tables and pictures in their places', () {
    final a = readArticle(_page, _url);
    expect(a.title, 'Как посадить клён');
    expect([for (final p in a.parts) p.$1], ['', 'Что нужно', 'Порядок']);
    final intro = a.parts[0].$2;
    expect([for (final b in intro) b.kind], [BlockKind.text, BlockKind.image]);
    expect(intro[0].text, endsWith('Вот **самое важное** и *остальное*.'));
    expect(intro[1].text, 'Саженец весной');
    final need = a.parts[1].$2;
    expect(need[0].text, '• Лопата\n• Вода\n  • тёплая\n\n# Сроки');
    expect(need[1].kind, BlockKind.table);
    expect(need[1].text, 'Месяц\tМожно\nМай\tда');
    final order = a.parts[2].$2;
    expect(order[0].text, '1. Выкопать яму\n2. Посадить');
    expect(order.last.kind, BlockKind.quote);
    expect(a.pics.values, [
      'https://blog.site/p/1.jpg',
      'https://blog.site/p/2.jpg',
    ]);
    final all = [for (final p in a.parts) ...p.$2].map((b) => b.text).join();
    for (final no in ['лопату', 'Реклама', 'ёлок', 'Первый', 'О нас']) {
      expect(all, isNot(contains(no)));
    }
  });

  test('blocks that stand side by side are one article', () {
    final a = readArticle(
      '<body><div class="c"><div class="t"><p>$_words</p></div>'
      '<div class="i"><img src="/1.jpg"></div>'
      '<div class="t"><p>Дальше. $_words</p></div></div>'
      '<div><a href="/a">Одна ссылка</a> <a href="/b">другая</a></div></body>',
      _url,
    );
    expect(
      [for (final b in a.parts.single.$2) b.kind],
      [BlockKind.text, BlockKind.image, BlockKind.text],
    );
  });

  test('kept as a note; a picture that did not come leaves no hole', () async {
    final (dir, v) = await newVault();
    final s = FakeServices(dir.root);
    final pic = img.encodeJpg(img.Image(width: 60, height: 40));
    final a = readArticle(_page, _url);
    final n = await keepArticle(
      v,
      s,
      a,
      ArticleWish(title: a.title, pictures: true, recipe: false),
      _url,
      {'https://blog.site/p/1.jpg': Uint8List.fromList(pic)},
    );
    expect(n.title, 'Как посадить клён');
    expect(n.marked, isTrue);
    expect(n.readText, endsWith('Вот самое важное и остальное.'));
    expect([for (final x in n.sections) x.title], ['', 'Что нужно', 'Порядок']);
    final first = n.sections.first.blocks.single;
    expect(first.text, 'Саженец весной');
    expect(n.attachments.where((x) => x.id == first.ref), hasLength(1));
    expect(
      n.sections.last.blocks.any((b) => b.kind == BlockKind.image),
      isFalse,
    );
    expect(n.attachments.where((x) => x.url == _url), hasLength(1));
  });

  test('a recipe is kept as a recipe', () async {
    final a = articleSaid(jsonEncode({'html': _recipe}), _url)!;
    final r = a.recipe!;
    expect(r.steps, ['Обжарить лук', 'Залить & ждать']);
    expect((r.prep, r.cook, r.servings, r.kcal), (20, 90, 6, 520));
    expect(r.picture, 'https://blog.site/plov.jpg');
    final (dir, v) = await newVault();
    final n = await keepArticle(
      v,
      FakeServices(dir.root),
      a,
      const ArticleWish(title: 'Плов', pictures: false, recipe: true),
      _url,
      {},
    );
    expect(recipeFilled(n), isTrue);
    final l = ingredientsOf(n);
    expect((l[0].name, l[0].amount, l[0].unit), ('Рис', 1, 'кг'));
    expect(l[1].unit, 'по вкусу');
    expect(totalMinutes(n), 110);
  });

  testWidgets('from the page open in the browser to the note', (t) async {
    final (app, x) = await startApp(t, make: _Services.new);
    await setupVault(t);
    final s = x as _Services;
    final pic = Uint8List.fromList([
      ...img.encodePng(img.Image(width: 300, height: 200)),
      ...List.filled(3000, 0),
    ]);
    s.page.files.addAll({
      'https://blog.site/p/1.jpg': pic,
      'https://blog.site/p/2.jpg': Uint8List.fromList([...pic, 1]),
    });
    s.page.html = _page;
    unawaited(
      openWebPhotos(
        t.element(find.byType(Scaffold).first),
        look: _url,
        article: true,
      ),
    );
    await pumpUntil(t, find.byKey(const Key('articleSave')));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('картинок: 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('articleSave')));
    await pumpUntil(t, find.text('ОТКРЫТЬ'));
    expect(find.text('Статья сохранена'), findsOneWidget);
    await t.tap(find.text('ОТКРЫТЬ'));
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    final n = app.vault.everyNote.single;
    expect(
      n.attachments.where((a) => a.kind == AttachmentKind.image).length,
      2,
    );
    await t.dragFrom(const Offset(200, 600), const Offset(0, -500));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Что нужно'), findsWidgets);
    await t.pump(const Duration(seconds: 30));
  });
}

class _Page extends WebPage {
  final _Page? of;
  _Page([this.of]);
  late String html = of?.html ?? '';
  late final Map<String, Uint8List> files = of?.files ?? {};
  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> open(String url) async {
    address.value = url;
    loaded.value = 10;
    loaded.value = 100;
  }

  @override
  Future<void> reload() async {}
  @override
  Future<bool> back() async => false;
  @override
  Future<String> agent() async => 'Browser';
  @override
  Future<void> forget() async {}
  @override
  Future<bool> take(
    String url,
    FutureOr<void> Function(Uint8List part, int all) put, {
    bool Function()? stopped,
  }) async {
    final b = files[url];
    if (b == null) return false;
    await put(b, b.length);
    return true;
  }

  @override
  Future<Object?> run(String script) async => script.contains('/*page text*/')
      ? jsonEncode({'size': html.length, 'html': html})
      : 'null';
}

class _Services extends FakeServices {
  _Services(super.root);
  final page = _Page();
  @override
  WebPage? openWeb() => _Page(page);
  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => WebAnswer(403, Uint8List(0));
}
