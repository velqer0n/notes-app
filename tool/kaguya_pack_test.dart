// Builds the "Госпожа Кагуя" universe as a .notty folder file to load in
// the app ("Загрузить папку из файла"). Run:
//   flutter test tool/kaguya_pack_test.dart
// Output: build/Госпожа_Кагуя.notty (password below).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

const packPassword = 'kaguya';

Future<Node> buildKaguya(Vault v) async {
  final dir = await v.createFolder(
    null,
    'Госпожа Кагуя: в любви как на войне',
    emblem: 'heart',
    color: 0xFFF48FB1,
  );
  dir.data['universe'] = true;
  await v.save(dir);

  Future<Node> note(
    String title,
    String template,
    Map<String, Object> data, {
    Map<String, String> sections = const {},
    Map<String, String> spoilers = const {},
    String text = '',
  }) async {
    final n = await v.createNode(
      NodeType.note,
      dir.id,
      title: title,
      template: template,
    );
    n.data.addAll(data);
    n.text = text;
    // Sections: the template's own first, filled where given.
    final secs = [
      for (final s in n.sections)
        if (sections.containsKey(s.title))
          Section(title: s.title, text: sections[s.title]!),
      for (final e in sections.entries)
        if (!n.sections.any((s) => s.title == e.key))
          Section(title: e.key, text: e.value),
    ];
    if (spoilers.isNotEmpty) {
      final s = Section(title: 'Спойлеры');
      s.blocks = [
        for (final e in spoilers.entries)
          Block(kind: BlockKind.toggle, ref: e.key, text: e.value),
      ];
      secs.add(s);
    }
    n.sections = secs;
    await v.save(n);
    return n;
  }

  // ------------------------------------------------------------ titles
  const franchise = 'Госпожа Кагуя';
  const genres = ['Романтика', 'Комедия', 'Школа', 'Сэйнэн'];
  final anime = await note(
    'Госпожа Кагуя: в любви как на войне',
    'title',
    {
      'kind': 'Аниме',
      'franchise': franchise,
      'genres': genres,
      'year': '2019',
      'author': 'A-1 Pictures',
      'count': '37',
    },
    text:
        'Три сезона: 1 сезон (2019) — 12 серий, 2 сезон (2020) — 12 серий, '
        '3 сезон «Ultra Romantic» (2022) — 13 серий.\n\n'
        'Академия Сютиин. Президент студсовета Миюки Сирогане и '
        'вице-президент Кагуя Синомия давно влюблены друг в друга, но оба '
        'слишком горды, чтобы признаться первыми: кто признается — тот '
        'проиграл. Каждая серия — новый «бой» хитростей и уловок.',
  );
  final movie = await note('Первый поцелуй, который не кончается', 'title', {
    'kind': 'Фильм',
    'franchise': franchise,
    'genres': genres,
    'year': '2022',
    'author': 'A-1 Pictures',
    'sourceId': anime.id,
  }, text: 'Полнометражный фильм (декабрь 2022), продолжение 3 сезона.');
  await note(
    'Госпожа Кагуя — манга',
    'title',
    {
      'kind': 'Манга',
      'franchise': franchise,
      'genres': genres,
      'year': '2015',
      'author': 'Ака Акасака',
      'count': '281',
    },
    text:
        'Выходила в Weekly Young Jump с 2015 по 2022 год, 28 томов. '
        'Аниме и фильм экранизируют её первую половину и середину.',
  );

  const about = {
    'Кагуя Синомия':
        'Вице-президент студсовета, наследница семьи Синомия. Влюблена в '
        'Миюки, но ни за что не признается первой.',
    'Миюки Сирогане':
        'Президент студсовета и лучший ученик года. Влюблён в Кагую и так '
        'же упрямо ждёт её признания.',
    'Тика Фудзивара':
        'Секретарь студсовета и главный источник хаоса. Подруга Кагуи.',
    'Ю Исигами':
        'Казначей студсовета, геймер с плохой репутацией и '
        'добрым сердцем.',
    'Мико Ино':
        'Аудитор студсовета из дисциплинарного комитета. '
        'Борется за порядок.',
    'Ай Хаясака': 'Служанка Кагуи и её самый близкий человек.',
    'Кэй Сирогане': 'Младшая сестра Миюки.',
    'Цубамэ Коясу': 'Старшеклассница, в которую влюблён Исигами.',
    'Маки Синомия':
        'Родственница Кагуи, безнадёжно влюблённая в чужого '
        'парня.',
    'Нагиса Касиваги': 'Одноклассница Кагуи, лучшая подруга Маки.',
  };

  Future<Node> person(
    String name,
    Map<String, Object> data, {
    Map<String, String> sections = const {},
    Map<String, String> spoilers = const {},
  }) => note(
    name,
    'character',
    {'sourceId': anime.id, ...data},
    sections: sections,
    spoilers: spoilers,
    text: about[name] ?? '',
  );

  // ------------------------------------------------------------ people
  final kaguya = await person(
    'Кагуя Синомия',
    {
      'role': 'Главный герой',
      'gender': 'Женский',
      'age': '16–17',
      'aliases': ['Кагуя-сама', 'Ледяная Кагуя'],
      'traits': ['Гений', 'Наследница', 'Гордая', 'Хитрая'],
      'profile': [
        {'k': 'День рождения', 'v': '1 января'},
        {'k': 'Имя в оригинале', 'v': '四宮 かぐや'},
      ],
      'quotes': [
        {'t': 'О-кавайи кото (Как мило)', 'w': 'любимая фраза'},
      ],
    },
    sections: {
      'История':
          'Дочь главы корпорации Синомия, одной из богатейших семей Японии. '
          'Росла в строгости и одиночестве, в средней школе её звали '
          '«Ледяная Кагуя». В Академии Сютиин стала вице-президентом '
          'студсовета при [[Миюки Сирогане]].',
      'Характер':
          'Блестящая, расчётливая и гордая — снаружи. Внутри — неопытная в '
          'чувствах девушка, которая ревнует, смущается и строит сложнейшие '
          'планы, лишь бы Миюки признался первым. Рядом с близкими '
          'становится мягче и смешнее.',
      'Способности':
          'Лучшая или почти лучшая во всём: учёба, искусство, спорт, '
          'стрельба из лука. Слабость — любовь и всё, что с ней связано.',
      'Внешность': 'Длинные чёрные волосы, красная лента, красные глаза.',
    },
    spoilers: {
      'Чем кончается 3 сезон':
          'На культурном фестивале Кагуя сама целует Миюки — и с этого '
          'момента «война» превращается в отношения.',
    },
  );
  final miyuki = await person(
    'Миюки Сирогане',
    {
      'role': 'Главный герой',
      'gender': 'Мужской',
      'age': '17',
      'aliases': ['Президент'],
      'traits': ['Трудяга', 'Отличник', 'Недосып', 'Гордый'],
    },
    sections: {
      'История':
          'Из бедной семьи, поступил в Сютиин по стипендии и держится '
          'первым в рейтинге года только упорной учёбой по ночам. Подрабатывает, '
          'живёт с отцом и младшей сестрой [[Кэй Сирогане]]. Президент '
          'студсовета.',
      'Характер':
          'Ответственный, добрый к младшим, но страшно боится показаться '
          'слабым или смешным. Скрывает, что не умеет петь, плавать и играть '
          'в волейбол, — и тайно тренируется, часто с [[Тика Фудзивара]].',
      'Способности':
          'Ум и трудолюбие. Всё, что даётся без таланта, он берёт '
          'количеством попыток.',
      'Внешность':
          'Светлые волосы, вечные синяки под глазами от недосыпа, '
          'суровый взгляд.',
    },
    spoilers: {
      'Будущее':
          'Поступает в Стэнфорд — и это меняет всё в их с Кагуей планах.',
    },
  );
  final chika = await person(
    'Тика Фудзивара',
    {
      'role': 'Главный герой',
      'gender': 'Женский',
      'aliases': ['Любовный детектив Тика'],
      'traits': ['Хаос', 'Весёлая', 'Пианистка'],
    },
    sections: {
      'История':
          'Секретарь студсовета, подруга [[Кагуя Синомия]] со средней школы. '
          'Из семьи политиков, у неё две сестры.',
      'Характер':
          'Непредсказуемая, шумная, обожает настольные игры и загадки. '
          'Почти всегда случайно рушит хитрые планы Кагуи и Миюки.',
      'Способности':
          'Играет на пианино, отлично поёт и танцует, учит Миюки всему, что '
          'у него не получается («Тика-сенсей»).',
      'Внешность': 'Розовые волосы с чёрным бантом, голубые глаза.',
    },
  );
  final yu = await person(
    'Ю Исигами',
    {
      'role': 'Главный герой',
      'gender': 'Мужской',
      'traits': ['Геймер', 'Мрачный', 'Добрый'],
    },
    sections: {
      'История':
          'Казначей студсовета, на год младше. В средней школе попал в '
          'историю, после которой его считали хулиганом и сталкером, — '
          'Миюки взял его в совет и вытащил из затворничества.',
      'Характер':
          'Говорит лишнее, вечно получает за это от Кагуи и Мико, но '
          'по-настоящему благороден.',
      'Способности':
          'Видеоигры, быстрый счёт. В 3 сезоне — группа поддержки на '
          'спортфестивале.',
    },
    spoilers: {
      'Правда о средней школе':
          'Он вступился за одноклассницу и избил её парня, который ей '
          'изменял, но промолчал, чтобы не ранить её, — и сам остался виноватым.',
    },
  );
  final miko = await person(
    'Мико Ино',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'traits': ['Правильная', 'Справедливая'],
    },
    sections: {
      'История':
          'На год младше. Член дисциплинарного комитета, проиграла Миюки '
          'выборы президента, после чего он позвал её в студсовет.',
      'Характер':
          'Принципиальная и прямая, из-за этого одинока. Вечно спорит с '
          '[[Ю Исигами]].',
    },
  );
  final hayasaka = await person(
    'Ай Хаясака',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'aliases': ['Харусаки'],
      'traits': ['Служанка', 'Мастер маскировки'],
    },
    sections: {
      'История':
          'Личная служанка Кагуи с детства, учится с ней в одном классе. '
          'В школе изображает обычную ученицу-гяру.',
      'Характер':
          'Устала от бесконечных поручений, но любит Кагую как сестру. '
          'Её «Кагуя-сама, вы дура» — коронная фраза.',
      'Способности':
          'Маскировка, разведка, умеет быть кем угодно — вплоть до '
          'выдуманной «Харусаки».',
    },
  );
  final kei = await person(
    'Кэй Сирогане',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'traits': ['Младшая сестра'],
    },
    sections: {
      'История':
          'Младшая сестра Миюки, учится в средней школе Сютиин и тоже входит '
          'в студсовет — средней школы. Обожает Кагую, с братом держится '
          'холодно (на людях).',
    },
  );
  final tsubame = await person(
    'Цубамэ Коясу',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'traits': ['Старшеклассница', 'Добрая'],
    },
    sections: {
      'История':
          'На год старше, капитан группы поддержки. Именно ради неё '
          '[[Ю Исигами]] вступает в группу поддержки и решается на признание.',
    },
  );
  final maki = await person(
    'Маки Синомия',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'traits': ['Цундэрэ', 'Несчастная в любви'],
    },
    sections: {
      'История':
          'Старшеклассница из семьи Синомия, родственница Кагуи. Влюблена в '
          'Цубасу — парня своей лучшей подруги [[Нагиса Касиваги]].',
    },
  );
  final nagisa = await person(
    'Нагиса Касиваги',
    {
      'role': 'Второстепенный',
      'gender': 'Женский',
      'traits': ['Романтичная'],
    },
    sections: {
      'История':
          'Одноклассница Кагуи. Студсовет «помогал» её парню Цубасе '
          'признаться ей — и они стали парой.',
    },
  );

  // ------------------------------------------------------------ groups
  await note(
    'Академия Сютиин',
    'location',
    {'kind': 'Здание', 'sourceId': anime.id},
    sections: {
      'Описание':
          'Элитная частная академия для детей богатых и влиятельных семей, '
          'с началкой, средней и старшей школой.',
    },
  );
  final council = await note(
    'Студенческий совет Сютиин',
    'group',
    {'kind': 'Школа / академия', 'sourceId': anime.id},
    sections: {
      'Описание':
          'Здесь проходит почти вся «любовная война». Комната совета — '
          'главное поле боя.',
    },
  );
  final shinomiya = await note(
    'Семья Синомия',
    'group',
    {'kind': 'Семья', 'sourceId': anime.id},
    sections: {
      'Описание':
          'Одна из богатейших семей Японии, глава — отец Кагуи, Ганъан '
          'Синомия. Холодные отношения внутри семьи.',
    },
  );
  final discipline = await note('Дисциплинарный комитет', 'group', {
    'kind': 'Организация',
    'sourceId': anime.id,
  });
  final cheer = await note('Группа поддержки', 'group', {
    'kind': 'Команда',
    'sourceId': anime.id,
  });

  Future<void> rel(
    Node a,
    String type,
    Node b, {
    String note = '',
    String role = '',
    String spoiler = '',
    String source = '',
    bool former = false,
    String label = '',
    String inverseLabel = '',
  }) async {
    final r = await v.addRelation(
      a,
      type,
      b,
      note: note,
      label: label,
      inverseLabel: inverseLabel,
    );
    if (r == null) return;
    if (role.isEmpty && spoiler.isEmpty && source.isEmpty && !former) return;
    await v.updateRelation(a.id, r.id, (x) {
      x.role = role;
      x.spoiler = spoiler;
      x.source = source;
      x.former = former;
    });
  }

  await rel(miyuki, 'leads', council, role: 'президент');
  await rel(kaguya, 'member', council, role: 'вице-президент');
  await rel(chika, 'member', council, role: 'секретарь');
  await rel(yu, 'member', council, role: 'казначей');
  await rel(miko, 'member', council, note: 'со 2 сезона');
  await rel(miko, 'member', discipline);
  await rel(yu, 'member', cheer, note: '3 сезон');
  await rel(tsubame, 'member', cheer, role: 'капитан');
  await rel(kaguya, 'member', shinomiya, role: 'дочь главы');
  await rel(maki, 'member', shinomiya);
  await rel(kaguya, 'relative', maki);
  await rel(miyuki, 'sibling', kei, note: 'младшая сестра');
  await rel(
    kaguya,
    'rival',
    miyuki,
    note: 'любовная война: кто признается первым',
  );
  await rel(
    kaguya,
    'partner',
    miyuki,
    note: 'пара после культурного фестиваля',
    spoiler: 'конец 3 сезона',
  );
  await rel(
    kaguya,
    'friend',
    hayasaka,
    note: 'личная служанка и лучшая подруга',
  );
  await rel(kaguya, 'friend', chika, note: 'со средней школы');
  await rel(
    miyuki,
    'mentor',
    chika,
    role: 'наставник',
    note: 'учила петь, плавать, играть в волейбол',
  );
  await rel(miyuki, 'friend', yu, note: 'вытащил его в студсовет');
  await rel(yu, 'rival', miko, note: 'вечно спорят');
  await rel(
    yu,
    'custom',
    tsubame,
    label: 'влюблён в',
    inverseLabel: 'поклонник',
  );
  await rel(maki, 'friend', nagisa, note: 'лучшие подруги');
  await rel(kei, 'friend', kaguya, note: 'обожает её');

  // ------------------------------------------------------------ events
  Future<Node> event(
    String title,
    String kind,
    int order,
    String when,
    String text,
    List<Node> who, {
    Node? source,
    Node? mvp,
    String result = '',
  }) async {
    final e = await note(
      title,
      'event',
      {
        'kind': kind,
        'sourceId': (source ?? anime).id,
        'order': '$order',
        'when': when,
        if (kind == 'Арка' && mvp != null) 'mvp': mvp.id,
      },
      sections: {'Ход событий': text, if (result.isNotEmpty) 'Итог': result},
    );
    for (final p in who) {
      await v.addRelation(e, 'participant', p);
    }
    return e;
  }

  await event(
    'Фейерверк',
    'Важный момент',
    1,
    '1 сезон, 11 серия',
    'Семья не отпускает Кагую на фестиваль фейерверков. Студсовет '
        'срывается её искать, а Миюки везёт её на такси туда, где салют '
        'ещё видно.',
    [kaguya, miyuki, chika, yu, hayasaka],
    result: 'Кагуя впервые честно признаётся себе, что влюблена.',
  );
  await event(
    'Выборы президента студсовета',
    'Арка',
    2,
    '2 сезон',
    'Миюки идёт на второй срок. Его соперница — [[Мико Ино]], которой '
        'никто не верит из-за её прямолинейности. На дебатах у неё '
        'перехватывает голос, и Миюки помогает ей договорить.',
    [miyuki, miko, kaguya],
    mvp: miyuki,
    result: 'Миюки побеждает и зовёт Мико в студсовет.',
  );
  await event(
    'Спортивный фестиваль',
    'Арка',
    3,
    '2 сезон',
    'Исигами вступает в группу поддержки ради Цубамэ, и всплывает '
        'правда о его прошлом в средней школе.',
    [yu, tsubame, miko],
    mvp: yu,
  );
  await event(
    'Культурный фестиваль',
    'Арка',
    4,
    '3 сезон',
    'Оба решают признаться именно на фестивале. Миюки готовит '
        'признание без слов — с шарами-сердечками в небе.',
    [kaguya, miyuki, chika, yu, miko],
    mvp: kaguya,
    result: 'На крыше Кагуя сама целует Миюки.',
  );
  await event(
    'Рождество',
    'Важный момент',
    5,
    'фильм',
    'Первое Рождество уже вместе — и новая война: кто ведёт в '
        'отношениях.',
    [kaguya, miyuki, hayasaka],
    source: movie,
  );
  return dir;
}

void main() {
  test('build the Kaguya pack', () async {
    final tmp = await Directory.systemTemp.createTemp('kaguya_');
    final store = VaultStore(Directory('${tmp.path}/vault'));
    final key = await store.create('master', iterations: 1000);
    final v = await Vault.open(store, key);
    final dir = await buildKaguya(v);
    final out = File('build/Госпожа_Кагуя.notty');
    await out.parent.create(recursive: true);
    await exportFolder(v, dir, packPassword, out, tmp);
    final info = await readPackInfo(out, tmp);
    // ignore: avoid_print
    print('notes ${info.notes}, files ${info.files}, ${await out.length()} B');
    expect(info.notes, greaterThan(20));
    // Round trip into a fresh vault.
    final store2 = VaultStore(Directory('${tmp.path}/vault2'));
    final v2 = await Vault.open(
      store2,
      await store2.create('other', iterations: 1000),
    );
    final back = await importFolder(v2, out, packPassword, null, tmp);
    expect(back.data['universe'], true);
    final kaguya = v2
        .children(back.id)
        .firstWhere((n) => n.title == 'Кагуя Синомия');
    expect(v2.relationsOf(kaguya).length, greaterThan(5));
  });
}
