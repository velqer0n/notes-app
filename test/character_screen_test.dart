import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/character.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';
import 'helpers.dart';

Node _char(String title, Map<String, dynamic> data) =>
    Node(id: newId(), type: NodeType.note, title: title)
      ..data.addAll({'template': 'character', ...data});

void main() {
  test('techniques and forms only where the title is about fights', () {
    Node title(List<String> g) =>
        Node(id: newId(), type: NodeType.note, title: 't')
          ..data.addAll({'template': 'title', 'genres': g});
    final ch = _char('Кагуя', {});
    final kaguya = title(['Комедия', 'Романтика', 'Школа']);
    final bleach = title(['Экшен', 'Сёнэн']);
    expect(showsPowers(ch, source: kaguya, hasTechniques: false), isFalse);
    expect(showsPowers(ch, source: bleach, hasTechniques: false), isTrue);
    expect(showsPowers(ch, source: null, hasTechniques: false), isTrue);
    expect(showsPowers(ch, source: kaguya, hasTechniques: true), isTrue);
    ch.data['powers'] = true;
    expect(showsPowers(ch, source: kaguya, hasTechniques: false), isTrue);
    ch.data['powers'] = false;
    expect(showsPowers(ch, source: bleach, hasTechniques: false), isFalse);
  });

  test('favourites: equal scores share a place, a tier list decides', () {
    final a = _char('Кагуя', {'rating': 10});
    final b = _char('Ай', {'rating': 10});
    final c = _char('Ито', {'rating': 10});
    final d = _char('Чика', {'rating': 8});
    for (final n in [a, b, c, d]) {
      setFavourite(n, true);
    }
    final all = <Node>[a, b, c, d];
    expect(favouriteRank(all, a), (1, 4));
    expect(favouriteRank(all, b), (1, 4));
    expect(favouriteRank(all, d), (4, 4));

    final tier = Node(id: newId(), type: NodeType.note, title: 'Мои вайфу')
      ..data.addAll({'template': 'tier', 'tierTag': 'Вайфу'});
    final rows = defaultTiers();
    rows[0].items = [RankEntry(targetId: a.id)];
    rows[1].items = [RankEntry(targetId: b.id), RankEntry(targetId: d.id)];
    setTiers(tier, rows, [RankEntry(targetId: c.id)]);
    all.add(tier);
    expect(favouriteRank(all, a), (1, 4));
    expect(favouriteRank(all, b), (2, 4));
    expect(favouriteRank(all, d), (3, 4));
    expect(favouriteRank(all, c), (4, 4));
  });

  test('favourites: mark by gender, place by score', () {
    final a = _char('Кагуя', {'rating': 9});
    final b = _char('Ай', {'rating': 10});
    final c = _char('Миюки', {'gender': 'Мужской', 'rating': 8});
    expect(favMarkFor(a), 'Вайфу');
    expect(favMarkFor(c), 'Хасбандо');
    for (final n in [a, b, c]) {
      setFavourite(n, true);
    }
    expect(a.traits, ['Вайфу']);
    expect(c.traits, ['Хасбандо']);
    final all = [a, b, c];
    expect(favouriteRank(all, b), (1, 2));
    expect(favouriteRank(all, a), (2, 2));
    expect(favouriteRank(all, c), (1, 1));
    setFavourite(a, false);
    expect(a.data['traits'], isNull);
    expect(favouriteRank(all, a), isNull);
  });

  test('facts: age, height, birthday with sign; quotes round trip', () {
    final n = _char('Кагуя', {'age': '17'});
    n.profile = [
      ProfileItem('Рост', '160 см'),
      ProfileItem(birthdayKey, '1 января'),
      ProfileItem('Группа крови', 'A'),
    ];
    expect(characterFacts(n), [
      ('17', 'лет'),
      ('160', 'см'),
      ('1 янв', '♑ Козерог'),
      ('A', 'кровь'),
    ]);
    expect(zodiacSign(3, 21), '♈ Овен');
    expect(zodiacSign(3, 20), '♓ Рыбы');
    expect(zodiacSign(12, 25), '♑ Козерог');
    n.quotes = [Quote(text: 'Как мило', when: '1 серия'), Quote(text: ' ')];
    expect(n.quotes.single.text, 'Как мило');
    expect(n.quotes.single.when, '1 серия');
  });

  test('appearances: from episodes, changed by hand', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'title',
    );
    applyParts(t, [TitlePart(count: 12), TitlePart(count: 12)]);
    final ch = await v.createNode(
      NodeType.note,
      null,
      title: 'Тика',
      template: 'character',
    );
    t.setEpisode(14, EpisodeMark(people: [ch.id]));
    var apps = appearancesOf(ch, [t]);
    expect(apps.map((a) => a.on), [false, true]);
    toggleAppearance(ch, apps[0]);
    toggleAppearance(ch, apps[1]);
    apps = appearancesOf(ch, [t]);
    expect(apps.map((a) => a.on), [true, false]);
  });

  test('shikimori character: names, voice, description', () {
    final d = ShikiCharDetails.fromJson({
      'id': 5,
      'name': 'Kaguya Shinomiya',
      'russian': 'Кагуя Синомия',
      'japanese': '四宮 かぐや',
      'altname': 'Ice Kaguya, Kaguya Shinomiya',
      'description': '[b]Вице-президент[/b] студсовета.',
      'image': {'original': '/system/characters/original/5.jpg'},
      'seyu': [
        {'name': 'Aoi Koga', 'russian': 'Аой Кога'},
      ],
    })!;
    expect(d.character.title, 'Кагуя Синомия');
    expect(d.names, [
      'Кагуя Синомия',
      'Kaguya Shinomiya',
      '四宮 かぐや',
      'Ice Kaguya',
    ]);
    expect(d.seyu, ['Аой Кога']);
    expect(d.description, 'Вице-президент студсовета.');
    expect(d.character.image, '$shikiBase/system/characters/original/5.jpg');
    expect(
      parseShikiCharList([
        {'id': 5, 'name': 'Kaguya', 'russian': 'Кагуя'},
      ]).single.id,
      5,
    );
  });

  testWidgets('character screen: header, tabs, quote, favourite, path', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (t, ch, friend) = (await tester.runAsync(() async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 12), TitlePart(count: 12)]);
      final ch = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя Синомия',
        template: 'character',
      );
      ch.data.addAll({
        'sourceId': t.id,
        'role': 'Главный герой',
        'gender': 'Женский',
        'age': '17',
        'rating': 9,
      });
      await v.save(ch);
      t.setEpisode(3, EpisodeMark(people: [ch.id], best: 'Фейерверк'));
      await v.save(t);
      final friend = await v.createNode(
        NodeType.note,
        null,
        title: 'Ай Хаясака',
        template: 'character',
      );
      await v.addRelation(ch, 'friend', friend);
      return (t, ch, friend);
    }))!;
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), ch));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    // Header: role, facts, score in words; details folded.
    expect(find.byKey(const Key('charHeader')), findsOneWidget);
    expect(find.text('Главный герой'), findsOneWidget);
    expect(find.byKey(const Key('fact_0')), findsOneWidget);
    expect(find.text('Великолепно'), findsOneWidget);
    expect(find.byKey(const Key('charTab_rels')), findsOneWidget);
    expect(find.text('Связи 1'), findsOneWidget);

    // Favourite: one tap marks, the chip shows the place.
    await tester.tap(find.byKey(const Key('charFav')));
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.isFavourite, isTrue);
    expect(find.text('Вайфу #1'), findsOneWidget);

    // A quote on the overview.
    await tester.scrollUntilVisible(
      find.byKey(const Key('addQuote')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addQuote')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quoteText')), 'Как мило');
    await tester.tap(find.byKey(const Key('quoteSave')));
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.quotes.single.text, 'Как мило');
    expect(find.text('«Как мило»'), findsOneWidget);

    // Relations as cards.
    await charTab(tester, 'rels');
    expect(find.byKey(Key('rel_${friend.title}')), findsOneWidget);

    // Path: appearances from the episode, the moment, toggling a season.
    await charTab(tester, 'path');
    expect(find.byKey(Key('mention_${t.id}_3')), findsOneWidget);
    expect(find.text('Фейерверк'), findsOneWidget);
    final second = t.titleParts[1].id;
    await tester.tap(find.byKey(Key('appear_$second')));
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.appears, contains('${t.id}:$second'));
    expect(find.textContaining('в 2 из 2'), findsOneWidget);
  });

  testWidgets('a character is filled from Shikimori', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    services.web[shikiCharSearchUrl('Тика')] = [
      {'id': 7, 'name': 'Chika Fujiwara', 'russian': 'Тика Фудзивара'},
    ];
    services.web[shikiCharUrl(7)] = {
      'id': 7,
      'name': 'Chika Fujiwara',
      'russian': 'Тика Фудзивара',
      'japanese': '藤原 千花',
      'description': 'Секретарь студсовета.',
      'image': {'original': '/system/characters/original/7.jpg'},
      'seyu': [
        {'name': 'Konomi Kohara', 'russian': 'Кономи Кохара'},
      ],
    };
    final ch = await io(
      tester,
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Тика',
        template: 'character',
      ),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), ch));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(const Key('shikiChar_7')));
    await tester.tap(find.byKey(const Key('shikiChar_7')));
    await pumpUntil(tester, find.byKey(const Key('shikiCharApply')));
    await tester.tap(find.byKey(const Key('shikiCharApply')));
    for (var i = 0; i < 100; i++) {
      await pumpIo(tester, rounds: 10);
      if (find.byKey(const Key('shikiBusy')).evaluate().isEmpty) break;
    }
    for (var i = 0; i < 20; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle();
    final n = app.vault.get(ch.id)!;
    expect(n.data['shikiChar'], 7);
    expect(n.text, 'Секретарь студсовета.');
    expect(n.data['aliases'], ['Тика Фудзивара', 'Chika Fujiwara', '藤原 千花']);
    expect(n.profileValue('Озвучка (сэйю)'), 'Кономи Кохара');
    expect(n.profileValue('Имя в оригинале'), '藤原 千花');
    expect(n.gallery, hasLength(1));
    expect(find.byKey(const Key('shikiButton')), findsNothing);
  });
}
