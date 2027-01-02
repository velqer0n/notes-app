import 'episodes.dart';
import 'models.dart';
import 'profile.dart';
import 'shikimori.dart';
import 'title_parts.dart';

enum FieldKind {
  text,
  number,
  choice,
  tags,
  rating,
  longText,
  checklist,
  steps,
  ranking,
  link,
  progress,
  tiers,

  /// Recipe ingredients: name, amount, unit.
  ingredients,

  /// Recipe steps with time, temperature and mode.
  cookSteps,

  /// A day ("yyyy-MM-dd"); may warn [TemplateField.remindDays] before.
  date,

  /// Times of day ("08:30"), e.g. when to take a medicine.
  times,

  /// Workout: exercise, sets × reps × weight.
  exercises,

  /// Dated records with mileage and cost (car service…).
  log,
}

class TemplateField {
  final String key;
  final String label;
  final FieldKind kind;
  final List<String> options;
  final String hint;

  /// Shown only for these values of the note's "kind" (e.g. game fields).
  final List<String> onlyKinds;

  /// Hidden for these values of the note's "kind".
  final List<String> hideKinds;

  /// Never searchable, hidden until revealed (CVV, PIN…).
  final bool secret;

  /// A copy button next to the field (secrets always have one).
  final bool copyable;

  /// Date fields: warn this many days before (0 = no reminder).
  final int remindDays;

  /// Link fields: which template the linked note has.
  final String linkTemplate;

  /// Own suggestions for some kinds (game genres for "Игра").
  final Map<String, List<String>> kindOptions;
  const TemplateField(
    this.key,
    this.label,
    this.kind, {
    this.options = const [],
    this.hint = '',
    this.onlyKinds = const [],
    this.hideKinds = const [],
    this.secret = false,
    this.copyable = false,
    this.remindDays = 0,
    this.linkTemplate = 'title',
    this.kindOptions = const {},
  });

  /// Suggestions for a note of this [kind].
  List<String> optionsFor(String kind) => kindOptions[kind] ?? options;

  /// Notes of these two kinds share suggestions (games apart from anime).
  bool sameOptions(String a, String b) =>
      kindOptions.containsKey(a) == kindOptions.containsKey(b) &&
      (!kindOptions.containsKey(a) || a == b);

  /// Every suggestion, whatever the kind (mass edit, smart folders).
  List<String> get allOptions =>
      {...options, for (final o in kindOptions.values) ...o}.toList();

  /// Whether the field applies to a note of this [kind] ('' = not chosen).
  bool appliesTo(String kind) {
    if (onlyKinds.isNotEmpty && !onlyKinds.contains(kind)) return false;
    if (hideKinds.contains(kind)) return false;
    return true;
  }

  /// Fields that make sense as filters ("Жанр: драма", "Статус: смотрю").
  bool get filterable =>
      kind == FieldKind.choice ||
      kind == FieldKind.tags ||
      kind == FieldKind.link;
}

class NoteTemplate {
  final String id;
  final String name;
  final String titleHint;
  final String contentHint;
  final List<TemplateField> fields;

  /// Sections a new note of this kind starts with.
  final List<String> defaultSections;

  /// Own templates (made in Settings): picture (an emblem id) and colour.
  final String? emblem;
  final int? color;
  const NoteTemplate({
    this.defaultSections = const [],
    this.emblem,
    this.color,
    required this.id,
    required this.name,
    required this.titleHint,
    required this.contentHint,
    required this.fields,
  });
}

/// A story kept to be read, and one written here (`kind` «Свой»).
const storyToRead = 'Хочу прочитать';
const storyReading = 'Читаю';
const storyRead = 'Прочитано';
const storyStatuses = [
  storyToRead,
  storyReading,
  storyRead,
  'Любимое',
  'Брошено',
];

/// Watched on a screen with actors: films, series, dramas.
const screenKinds = ['Фильм', 'Сериал', 'Дорама', 'Мультфильм'];

const titleStatuses = [
  'Может быть',
  'Хочу',
  'В процессе',
  'Жду',
  'Завершено',
  'Отложено',
  'Брошено',
];

const titleKinds = [
  'Аниме',
  'Фильм',
  'Сериал',
  'Дорама',
  'Мультфильм',
  'Манга',
  'Манхва',
  'Ранобэ',
  'Книга',
  'Фанфик',
  'Игра',
  'Другое',
];

const genreSuggestions = [
  'Экшен',
  'Приключения',
  'Комедия',
  'Драма',
  'Романтика',
  'Фэнтези',
  'Фантастика',
  'Исекай',
  'Повседневность',
  'Психология',
  'Детектив',
  'Триллер',
  'Ужасы',
  'Мистика',
  'Спорт',
  'Школа',
  'Сёнэн',
  'Сэйнэн',
  'Сёдзё',
  'Меха',
  'Исторический',
  'Музыка',
];

const gameGenreSuggestions = [
  'Экшен',
  'Приключения',
  'RPG',
  'JRPG',
  'Экшен-RPG',
  'Souls-like',
  'Шутер',
  'Стратегия',
  'Платформер',
  'Метроидвания',
  'Рогалик',
  'Хоррор',
  'Выживание',
  'Песочница',
  'Открытый мир',
  'Визуальная новелла',
  'Симулятор',
  'Головоломка',
  'Файтинг',
  'Гонки',
  'Спорт',
  'MMO',
  'Гача',
  'Ритм',
  'Стелс',
  'Кооператив',
  'Инди',
];

const topCategories = [
  'Разное',
  'Персонажи',
  'Способности',
  'Аниме',
  'Игры',
  'Фильмы',
  'Сериалы',
  'Книги',
  'Манга',
  'Музыка',
  'Блюда',
  'Другое',
];

const groupKinds = [
  'Организация',
  'Клан',
  'Семья',
  'Команда',
  'Деревня / страна',
  'Школа / академия',
  'Другое',
];

const templates = <NoteTemplate>[
  NoteTemplate(
    id: 'title',
    name: 'Тайтл',
    titleHint: 'Название (аниме, фильм, книга…)',
    contentHint: 'Впечатления, отзыв, любимые моменты…',
    fields: [
      TemplateField('kind', 'Тип', FieldKind.choice, options: titleKinds),
      TemplateField(
        'aliases',
        'Другие названия',
        FieldKind.tags,
        hint: 'по ним тоже ищется',
      ),
      // Own values (Наруто, Mushoku Tensei…) are remembered like own roles.
      TemplateField('franchise', 'Группа / франшиза', FieldKind.choice),
      TemplateField(
        'status',
        'Статус',
        FieldKind.choice,
        options: titleStatuses,
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField(
        'genres',
        'Жанры',
        FieldKind.tags,
        options: genreSuggestions,
        kindOptions: {'Игра': gameGenreSuggestions},
      ),
      TemplateField(
        'progress',
        'Прогресс',
        FieldKind.progress,
        hideKinds: ['Игра', 'Фильм', 'Мультфильм'],
      ),
      TemplateField('year', 'Год', FieldKind.number),
      TemplateField('author', 'Студия / автор', FieldKind.text),
      TemplateField(
        'artists',
        'Художник',
        FieldKind.tags,
        onlyKinds: ['Манга', 'Манхва', 'Ранобэ'],
      ),
      TemplateField(
        'publisher',
        'Издатель',
        FieldKind.text,
        onlyKinds: ['Манга', 'Манхва', 'Ранобэ', 'Книга'],
      ),
      TemplateField(
        'translators',
        'Переводчик',
        FieldKind.tags,
        onlyKinds: ['Манга', 'Манхва', 'Ранобэ', 'Книга', 'Фанфик'],
      ),
      TemplateField(
        'langs',
        'Язык',
        FieldKind.tags,
        options: [
          'Русский',
          'Английский',
          'Китайский',
          'Японский',
          'Корейский',
          'Без слов',
        ],
        onlyKinds: ['Манга', 'Манхва', 'Ранобэ', 'Книга', 'Фанфик'],
      ),
      // Films, series, dramas.
      TemplateField(
        'director',
        'Режиссёр',
        FieldKind.text,
        onlyKinds: screenKinds,
      ),
      TemplateField('cast', 'В ролях', FieldKind.tags, onlyKinds: screenKinds),
      TemplateField(
        'country',
        'Страна',
        FieldKind.choice,
        options: [
          'Корея',
          'Китай',
          'Япония',
          'Тайвань',
          'Таиланд',
          'США',
          'Великобритания',
          'Россия',
          'Франция',
        ],
        onlyKinds: screenKinds,
      ),
      TemplateField(
        'minutes',
        'Длительность, мин',
        FieldKind.number,
        onlyKinds: ['Фильм', 'Мультфильм'],
      ),
      // Books, ranobe, fanfics.
      TemplateField(
        'cycle',
        'Цикл / серия книг',
        FieldKind.text,
        onlyKinds: ['Книга', 'Ранобэ'],
      ),
      TemplateField(
        'cycleNo',
        'Номер в цикле',
        FieldKind.number,
        onlyKinds: ['Книга', 'Ранобэ'],
      ),
      TemplateField(
        'pages',
        'Страниц',
        FieldKind.number,
        onlyKinds: ['Книга', 'Ранобэ', 'Фанфик'],
      ),
      TemplateField(
        'format',
        'Формат',
        FieldKind.choice,
        options: ['Бумажная', 'Электронная', 'Аудиокнига'],
        onlyKinds: ['Книга', 'Ранобэ'],
      ),
      // Fanfics.
      TemplateField(
        'fandom',
        'Фандом (тайтл)',
        FieldKind.link,
        linkTemplate: 'title',
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'pairing',
        'Пейринг / персонажи',
        FieldKind.tags,
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'ficRating',
        'Рейтинг',
        FieldKind.choice,
        options: ['G', 'PG-13', 'R', 'NC-17', 'NC-21'],
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'focus',
        'Направленность',
        FieldKind.choice,
        options: ['Джен', 'Гет', 'Слэш', 'Фемслэш', 'Смешанная'],
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'ficSize',
        'Размер',
        FieldKind.choice,
        options: ['Драббл', 'Мини', 'Миди', 'Макси'],
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'ficState',
        'Работа автора',
        FieldKind.choice,
        options: ['В процессе', 'Завершён', 'Заморожен'],
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'tropes',
        'Метки и тропы',
        FieldKind.tags,
        options: [
          'AU',
          'Hurt/Comfort',
          'Флафф',
          'Ангст',
          'Слоуберн',
          'От врагов к возлюбленным',
          'Попаданцы',
          'Повседневность',
          'Юмор',
          'Драма',
        ],
        onlyKinds: ['Фанфик'],
      ),
      TemplateField(
        'platform',
        'Платформа',
        FieldKind.tags,
        options: ['ПК', 'PlayStation', 'Xbox', 'Switch', 'Телефон'],
        onlyKinds: ['Игра'],
      ),
      TemplateField(
        'hours',
        'Наиграно часов',
        FieldKind.number,
        onlyKinds: ['Игра'],
      ),
      TemplateField(
        'completion',
        'Прохождение',
        FieldKind.choice,
        options: ['Сюжет пройден', 'Пройдено на 100%', 'Платина / все ачивки'],
        onlyKinds: ['Игра'],
      ),
      TemplateField(
        'stoppedAt',
        'Где остановился',
        FieldKind.text,
        hint: 'глава 5, перед боссом…',
        onlyKinds: ['Игра'],
      ),
      TemplateField('where', 'Где смотреть / читать / играть', FieldKind.text),
      TemplateField('url', 'Ссылка', FieldKind.text, onlyKinds: ['Фанфик']),
    ],
  ),
  NoteTemplate(
    id: 'top',
    name: 'Топ',
    titleHint: 'Название топа (например: Топ-10 аниме)',
    contentHint: 'Пояснения к топу…',
    fields: [
      TemplateField(
        'category',
        'Что ранжируем',
        FieldKind.choice,
        options: topCategories,
      ),
      TemplateField('ranking', 'Места', FieldKind.ranking),
    ],
  ),
  NoteTemplate(
    id: 'tier',
    name: 'Тир-лист',
    titleHint: 'Название (например: Сила персонажей Наруто)',
    contentHint: 'Пояснения…',
    fields: [
      TemplateField(
        'category',
        'Что ранжируем',
        FieldKind.choice,
        options: topCategories,
      ),
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField('tiers', 'Уровни', FieldKind.tiers),
    ],
  ),
  NoteTemplate(
    id: 'character',
    name: 'Персонаж',
    titleHint: 'Имя персонажа',
    contentHint: 'Коротко о персонаже…',
    fields: [
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'firstEp',
        'Появляется с серии',
        FieldKind.number,
        hint: 'номер через все части — чтобы скрывать спойлеры',
      ),
      TemplateField(
        'role',
        'Роль',
        FieldKind.choice,
        options: [
          'Главный герой',
          'Второстепенный',
          'Злодей',
          'Антигерой',
          'Наставник',
        ],
      ),
      TemplateField(
        'gender',
        'Пол',
        FieldKind.choice,
        options: ['Мужской', 'Женский'],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField(
        'traits',
        'Метки',
        FieldKind.tags,
        options: [
          'Сильный',
          'Умный',
          'Смешной',
          'Харизма',
          'Вайфу',
          'Хасбандо',
          'Любимый',
        ],
      ),
      TemplateField(
        'aliases',
        'Прозвища и другие имена',
        FieldKind.tags,
        hint: 'по ним тоже ищется',
      ),
    ],
    defaultSections: ['История', 'Характер', 'Способности', 'Внешность'],
  ),
  NoteTemplate(
    id: 'group',
    name: 'Организация',
    titleHint: 'Название (клан, организация, команда…)',
    contentHint: 'Коротко об организации…',
    fields: [
      TemplateField('kind', 'Тип', FieldKind.choice, options: groupKinds),
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'firstEp',
        'Появляется с серии',
        FieldKind.number,
        hint: 'номер через все части — чтобы скрывать спойлеры',
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Описание', 'История', 'Цели'],
  ),
  NoteTemplate(
    id: 'card',
    name: 'Банковская карта',
    titleHint: 'Название (например: Зарплатная)',
    contentHint: 'Заметки: лимиты, для чего карта, кодовое слово…',
    fields: [
      TemplateField('bank', 'Банк', FieldKind.text),
      TemplateField('number', 'Номер карты', FieldKind.text, secret: true),
      TemplateField('expiry', 'Срок действия', FieldKind.text),
      TemplateField('holder', 'Имя на карте', FieldKind.text),
      TemplateField('cvv', 'CVV / CVC', FieldKind.text, secret: true),
      TemplateField('pin', 'PIN-код', FieldKind.text, secret: true),
      TemplateField('phone', 'Привязанный телефон', FieldKind.text),
    ],
  ),
  NoteTemplate(
    id: 'story',
    name: 'Рассказ',
    titleHint: 'Название рассказа',
    contentHint: 'О чём он — коротко…',
    fields: [
      TemplateField(
        'status',
        'Статус',
        FieldKind.choice,
        options: storyStatuses,
        kindOptions: {
          'Свой': ['Идея', 'Пишу', 'Закончен', 'Заброшен'],
        },
      ),
      TemplateField('author', 'Автор', FieldKind.text),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField(
        'form',
        'Что это',
        FieldKind.choice,
        options: ['Рассказ', 'Фанфик', 'Роман', 'Ранобэ', 'Сказка', 'Стихи'],
      ),
      TemplateField(
        'genres',
        'Жанры',
        FieldKind.tags,
        options: genreSuggestions,
      ),
    ],
  ),
  NoteTemplate(
    id: 'recipe',
    name: 'Рецепт',
    titleHint: 'Название блюда',
    contentHint: 'Советы, вариации, с чем подавать…',
    fields: [
      TemplateField(
        'category',
        'Категория',
        FieldKind.choice,
        options: [
          'Завтрак',
          'Суп',
          'Второе',
          'Салат',
          'Выпечка',
          'Десерт',
          'Напиток',
          'Соус',
          'Закуска',
          'Заготовка',
          'Гарнир',
        ],
      ),
      TemplateField(
        'difficulty',
        'Сложность',
        FieldKind.choice,
        options: ['Легко', 'Средне', 'Сложно'],
      ),
      TemplateField(
        'cuisine',
        'Кухня',
        FieldKind.choice,
        options: [
          'Домашняя',
          'Казахская',
          'Узбекская',
          'Русская',
          'Кавказская',
          'Итальянская',
          'Японская',
          'Корейская',
          'Китайская',
          'Турецкая',
          'Мексиканская',
          'Французская',
        ],
      ),
      TemplateField(
        'methods',
        'Как готовится',
        FieldKind.tags,
        options: [
          'Варка',
          'Жарка',
          'Духовка',
          'Тушение',
          'Гриль',
          'Мультиварка',
          'Аэрогриль',
          'Микроволновка',
          'На пару',
          'Без готовки',
        ],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField('prep', 'Подготовка, мин', FieldKind.number),
      TemplateField('time', 'Готовка, мин', FieldKind.number),
      TemplateField('servings', 'Порций', FieldKind.number),
      TemplateField('kcal', 'Ккал на порцию', FieldKind.number),
      TemplateField('ingredients', 'Ингредиенты', FieldKind.ingredients),
      TemplateField('steps', 'Как готовить', FieldKind.cookSteps),
    ],
  ),
  NoteTemplate(
    id: 'wifi',
    name: 'Wi-Fi',
    titleHint: 'Где (Дом, Работа, У бабушки…)',
    contentHint: 'Заметки: роутер, админка, где стоит…',
    fields: [
      TemplateField('ssid', 'Имя сети', FieldKind.text, copyable: true),
      TemplateField('password', 'Пароль', FieldKind.text, secret: true),
      TemplateField(
        'security',
        'Защита',
        FieldKind.choice,
        options: ['WPA/WPA2', 'WPA3', 'WEP', 'Открытая'],
      ),
    ],
  ),
  NoteTemplate(
    id: 'doc',
    name: 'Документ',
    titleHint: 'Например: Паспорт — Иван',
    contentHint: 'Заметки: где лежит оригинал, кому выдан…',
    fields: [
      TemplateField(
        'kind',
        'Документ',
        FieldKind.choice,
        options: [
          'Удостоверение',
          'Паспорт',
          'Загранпаспорт',
          'Водительские права',
          'ИИН / ИНН',
          'СНИЛС',
          'Полис',
          'Свидетельство',
          'Диплом',
          'Виза',
          'Техпаспорт',
        ],
      ),
      TemplateField('owner', 'Чей', FieldKind.text),
      TemplateField('number', 'Номер', FieldKind.text, secret: true),
      TemplateField('extra', 'ИИН / доп. номер', FieldKind.text, secret: true),
      TemplateField('issuer', 'Кем выдан', FieldKind.text),
      TemplateField('issued', 'Дата выдачи', FieldKind.date),
      TemplateField('expiry', 'Действует до', FieldKind.date, remindDays: 60),
    ],
  ),
  NoteTemplate(
    id: 'ecp',
    name: 'ЭЦП',
    titleHint: 'Например: ЭЦП физлица, ключ для ИП',
    contentHint: 'Заметки: где получал, для каких сайтов…',
    fields: [
      TemplateField('password', 'Пароль ключа', FieldKind.text, secret: true),
      TemplateField('expiry', 'Действует до', FieldKind.date, remindDays: 30),
      TemplateField('issued', 'Действует с', FieldKind.date),
      TemplateField('owner', 'Чей', FieldKind.text),
      TemplateField('issuer', 'Кем выдан', FieldKind.text),
    ],
  ),
  NoteTemplate(
    id: 'med',
    name: 'Лекарство',
    titleHint: 'Название лекарства',
    contentHint: 'Заметки: от чего, побочки, что сказал врач…',
    fields: [
      TemplateField('whom', 'Для кого', FieldKind.text),
      TemplateField(
        'form',
        'Форма',
        FieldKind.choice,
        options: [
          'Таблетки',
          'Капсулы',
          'Сироп',
          'Капли',
          'Спрей',
          'Мазь',
          'Укол',
          'Порошок',
        ],
      ),
      TemplateField('dose', 'Доза', FieldKind.text, hint: '1 таб., 5 мл…'),
      TemplateField(
        'when',
        'Как принимать',
        FieldKind.choice,
        options: ['До еды', 'Во время еды', 'После еды', 'Натощак', 'На ночь'],
      ),
      TemplateField('times', 'Время приёма (напомню)', FieldKind.times),
      TemplateField('start', 'Курс с', FieldKind.date),
      TemplateField('end', 'Курс до', FieldKind.date),
      TemplateField('left', 'Осталось, шт', FieldKind.number),
      TemplateField('expiry', 'Годен до', FieldKind.date, remindDays: 30),
    ],
  ),
  NoteTemplate(
    id: 'workout',
    name: 'Тренировка',
    titleHint: 'Например: Грудь и трицепс',
    contentHint: 'Самочувствие, что поменять в следующий раз…',
    fields: [
      TemplateField(
        'kind',
        'Тип',
        FieldKind.choice,
        options: [
          'Силовая',
          'Кардио',
          'Бег',
          'Плавание',
          'Растяжка',
          'Йога',
          'Единоборства',
          'Дома',
        ],
      ),
      TemplateField('date', 'Дата', FieldKind.date),
      TemplateField('duration', 'Длительность, мин', FieldKind.number),
      TemplateField('exercises', 'Упражнения', FieldKind.exercises),
    ],
  ),
  NoteTemplate(
    id: 'place',
    name: 'Место',
    titleHint: 'Название места',
    contentHint: 'Впечатления, с кем ходили, что не понравилось…',
    fields: [
      TemplateField(
        'kind',
        'Что это',
        FieldKind.choice,
        options: [
          'Ресторан',
          'Кафе',
          'Кофейня',
          'Фастфуд',
          'Бар',
          'Парк',
          'Музей',
          'Магазин',
          'Отель',
          'Развлечения',
        ],
      ),
      TemplateField(
        'status',
        'Статус',
        FieldKind.choice,
        options: ['Хочу сходить', 'Был(а)', 'Любимое', 'Не понравилось'],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField('address', 'Адрес', FieldKind.text, copyable: true),
      TemplateField(
        'price',
        'Цены',
        FieldKind.choice,
        options: ['Дёшево', 'Средне', 'Дорого'],
      ),
      TemplateField('hours', 'Часы работы', FieldKind.text),
      TemplateField('phone', 'Телефон', FieldKind.text, copyable: true),
      TemplateField('order', 'Что брать', FieldKind.checklist),
    ],
  ),
  NoteTemplate(
    id: 'car',
    name: 'Авто',
    titleHint: 'Марка и модель',
    contentHint: 'Заметки: шины, размеры, что барахлит…',
    fields: [
      TemplateField('year', 'Год', FieldKind.number),
      TemplateField('plate', 'Госномер', FieldKind.text, copyable: true),
      TemplateField('vin', 'VIN', FieldKind.text, copyable: true),
      TemplateField('mileage', 'Пробег сейчас, км', FieldKind.number),
      TemplateField('oilAt', 'Масло меняли на, км', FieldKind.number),
      TemplateField('oilEvery', 'Менять масло каждые, км', FieldKind.number),
      TemplateField(
        'insurance',
        'Страховка до',
        FieldKind.date,
        remindDays: 14,
      ),
      TemplateField(
        'inspection',
        'Техосмотр до',
        FieldKind.date,
        remindDays: 14,
      ),
      TemplateField('service', 'Журнал: ремонт и ТО', FieldKind.log),
    ],
  ),
  NoteTemplate(
    id: 'technique',
    name: 'Техника',
    titleHint: 'Название (Сусаноо, Расенган…)',
    contentHint: 'Коротко о технике…',
    fields: [
      // Under the name, not in it: the name stays short. Not one of the
      // «aliases»: «Страх» and «Ветер» would be found in every text.
      TemplateField(
        'meaning',
        'Перевод',
        FieldKind.text,
        hint: 'что значит название',
      ),
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'firstEp',
        'Появляется с серии',
        FieldKind.number,
        hint: 'номер через все части — чтобы скрывать спойлеры',
      ),
      TemplateField(
        'kind',
        'Тип',
        FieldKind.choice,
        options: [
          'Ниндзюцу',
          'Гендзюцу',
          'Тайдзюцу',
          'Додзюцу',
          'Кеккей генкай',
          'Магия',
          'Навык',
          'Оружие',
          'Форма / трансформация',
        ],
      ),
      TemplateField(
        'rank',
        'Ранг',
        FieldKind.choice,
        options: ['S', 'A', 'B', 'C', 'D', 'Запретная'],
      ),
      TemplateField(
        'element',
        'Стихия',
        FieldKind.choice,
        options: ['Огонь', 'Вода', 'Ветер', 'Земля', 'Молния', 'Свет', 'Тьма'],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Описание', 'Как работает', 'Слабости'],
  ),
  NoteTemplate(
    id: 'location',
    name: 'Локация',
    titleHint: 'Название (Деревня Листа, Хогвартс…)',
    contentHint: 'Коротко о месте…',
    fields: [
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'kind',
        'Что это',
        FieldKind.choice,
        options: [
          'Мир',
          'Страна',
          'Город / деревня',
          'Место',
          'Здание',
          'Измерение',
        ],
      ),
      TemplateField(
        'partOf',
        'Находится в',
        FieldKind.link,
        linkTemplate: 'location',
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Описание', 'История'],
  ),
  NoteTemplate(
    id: 'event',
    name: 'Событие',
    titleHint: 'Название (Наруто против Пейна, Экзамен на чунина…)',
    contentHint: 'Коротко о том, что случилось…',
    fields: [
      TemplateField('kind', 'Что это', FieldKind.choice, options: eventKinds),
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'arcId',
        'Арка',
        FieldKind.link,
        linkTemplate: 'event',
        hideKinds: ['Арка'],
      ),
      TemplateField(
        'when',
        'Когда',
        FieldKind.text,
        hint: 'серия 167, глава 420, 12 лет после войны…',
      ),
      TemplateField(
        'order',
        'Место на хронологии',
        FieldKind.number,
        hint: 'год, номер серии — по нему события идут по порядку',
      ),
      TemplateField(
        'episodes',
        'Серии / главы',
        FieldKind.text,
        onlyKinds: ['Арка'],
        hint: '152–175',
      ),
      TemplateField(
        'mvp',
        'MVP арки',
        FieldKind.link,
        linkTemplate: 'character',
        onlyKinds: ['Арка'],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Ход событий', 'Итог'],
  ),
  NoteTemplate(
    id: 'creature',
    name: 'Существо',
    titleHint: 'Название (гоблин, хвостатый зверь, дракон…)',
    contentHint: 'Коротко о существе…',
    fields: [
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'firstEp',
        'Появляется с серии',
        FieldKind.number,
        hint: 'номер через все части — чтобы скрывать спойлеры',
      ),
      TemplateField(
        'kind',
        'Вид',
        FieldKind.choice,
        options: [
          'Зверь',
          'Монстр',
          'Демон',
          'Дух',
          'Нежить',
          'Дракон',
          'Раса',
          'Призыв',
          'Другое',
        ],
      ),
      TemplateField(
        'danger',
        'Опасность',
        FieldKind.choice,
        options: ['Безобидный', 'Низкая', 'Средняя', 'Высокая', 'Бедствие'],
      ),
      TemplateField(
        'habitat',
        'Где водится',
        FieldKind.link,
        linkTemplate: 'location',
      ),
      TemplateField('weak', 'Слабости', FieldKind.tags),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Описание', 'Способности', 'Как победить'],
  ),
  NoteTemplate(
    id: 'item',
    name: 'Предмет',
    titleHint: 'Название (меч, артефакт, свиток…)',
    contentHint: 'Коротко о предмете…',
    fields: [
      TemplateField('sourceId', 'Откуда (тайтл)', FieldKind.link),
      TemplateField(
        'firstEp',
        'Появляется с серии',
        FieldKind.number,
        hint: 'номер через все части — чтобы скрывать спойлеры',
      ),
      TemplateField(
        'kind',
        'Что это',
        FieldKind.choice,
        options: [
          'Оружие',
          'Броня',
          'Артефакт',
          'Свиток / книга',
          'Зелье',
          'Транспорт',
          'Ключ / предмет сюжета',
          'Другое',
        ],
      ),
      TemplateField(
        'rarity',
        'Редкость',
        FieldKind.choice,
        options: [
          'Обычный',
          'Редкий',
          'Эпический',
          'Легендарный',
          'Единственный',
        ],
      ),
      TemplateField(
        'whereNow',
        'Где сейчас',
        FieldKind.link,
        linkTemplate: 'location',
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
    ],
    defaultSections: ['Описание', 'Свойства', 'История'],
  ),
  NoteTemplate(
    id: 'smart',
    name: 'Умная папка',
    titleHint: 'Название (Драмы от 8, Вайфу, Недосмотренное…)',
    contentHint: '',
    fields: [],
  ),
  NoteTemplate(
    id: 'board',
    name: 'Доска',
    titleHint: 'Название доски (теория, сюжет, план…)',
    contentHint: 'Заметки к доске',
    fields: [],
  ),
  NoteTemplate(
    id: 'phrases',
    name: 'Набор слов',
    titleHint: 'Название набора (для поездки, глаголы…)',
    contentHint: 'Заметки к набору',
    fields: [],
  ),
  NoteTemplate(
    id: 'map',
    name: 'Карта',
    titleHint: 'Карта (мир, город, школа…)',
    contentHint: 'Заметки о карте',
    fields: [],
  ),
];

/// Kinds of events in a story.
const eventKinds = [
  'Битва',
  'Смерть',
  'Экзамен / турнир',
  'Война',
  'Миссия',
  'Арка',
  'Важный момент',
  'Другое',
];

/// Templates the user made (Settings → Свои шаблоны); kept in sync by the
/// open vault.
final customTemplates = <NoteTemplate>[];

NoteTemplate? templateById(String? id) {
  for (final t in templates) {
    if (t.id == id) return t;
  }
  for (final t in customTemplates) {
    if (t.id == id) return t;
  }
  return null;
}

extension TemplateNode on Node {
  NoteTemplate? get template => templateById(data['template'] as String?);

  /// Values of a filterable field as a list (choice → one value).
  List<String> fieldValues(TemplateField f) {
    final v = data[f.key];
    if (v is String && v.isNotEmpty) return [v];
    if (v is List) return v.whereType<String>().toList();
    return const [];
  }

  /// Text of template fields for search.
  /// Without the names of the notes that places of a top or a tier list stand
  /// for: those only [Vault.searchTextOf] can tell, or not.
  String get templateSearchText {
    final t = template;
    if (t == null) return '';
    final b = StringBuffer();
    for (final f in t.fields) {
      if (f.kind == FieldKind.link || f.secret) continue;
      if (f.kind == FieldKind.tiers) {
        for (final row in tierRows(this)) {
          for (final e in row.items) {
            if (e.targetId == null) b.writeln(e.text);
          }
        }
        for (final e in tierPool(this)) {
          if (e.targetId == null) b.writeln(e.text);
        }
        continue;
      }
      final v = data[f.key];
      if (v is String) b.writeln(v);
      if (v is num) b.writeln(v);
      if (v is List) {
        for (final e in v) {
          if (e is String) b.writeln(e);
          if (e is Map && e['text'] is String && e['targetId'] == null) {
            b.writeln(e['text']);
          }
          if (e is Map && e['comment'] is String) b.writeln(e['comment']);
          if (e is Map && e['note'] is String) b.writeln(e['note']);
          if (e is Map && e['name'] is String) b.writeln(e['name']);
        }
      }
    }
    return b.toString();
  }
}

/// The places of tops and tier lists of [n] that stand for other notes.
List<RankEntry> linkedEntries(Node n) => [
  for (final f in n.template?.fields ?? const <TemplateField>[])
    ...switch (f.kind) {
      FieldKind.ranking => rankEntries(n, f.key),
      FieldKind.tiers => [
        for (final row in tierRows(n)) ...row.items,
        ...tierPool(n),
      ],
      _ => const <RankEntry>[],
    }.where((e) => e.targetId != null),
];

/// Filter options among [nodes]: field label → value → how many items have it.
Map<TemplateField, Map<String, int>> facets(Iterable<Node> nodes) {
  final out = <TemplateField, Map<String, int>>{};
  for (final n in nodes) {
    final t = n.template;
    if (t == null) continue;
    for (final f in t.fields.where((f) => f.filterable)) {
      // Fields with the same key and label across templates are merged.
      final existing = out.keys.where(
        (k) => k.key == f.key && k.label == f.label,
      );
      final field = existing.isEmpty ? f : existing.first;
      for (final v in n.fieldValues(f)) {
        final m = out.putIfAbsent(field, () => {});
        m[v] = (m[v] ?? 0) + 1;
      }
    }
    if (t.id == 'character') {
      for (final v in n.fieldValues(archetypeField)) {
        final m = out.putIfAbsent(archetypeField, () => {});
        m[v] = (m[v] ?? 0) + 1;
      }
    }
  }
  return out;
}

/// Waifu type: not shown as a field (it lives in the criteria block), but
/// filterable.
const archetypeField = TemplateField('archetype', 'Типаж', FieldKind.tags);

/// Several filters: different fields must all match, values of one field
/// are alternatives (Аниме или Манга).
bool matchesAll(Node n, Iterable<FieldFilter> filters) {
  final byKey = <String, List<FieldFilter>>{};
  for (final f in filters) {
    byKey.putIfAbsent(f.key, () => []).add(f);
  }
  return byKey.values.every((l) => l.any((f) => f.matches(n)));
}

class FieldFilter {
  final String key;
  final String label;
  final String value;
  const FieldFilter(this.key, this.label, this.value);

  bool matches(Node n) {
    final v = n.data[key];
    if (v is String) return v == value;
    if (v is List) return v.contains(value);
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is FieldFilter && other.key == key && other.value == value;
  @override
  int get hashCode => Object.hash(key, value);
}

/// One place in a "Топ". [targetId] links it to an existing note.
class RankEntry {
  final String id;
  String text;
  String comment;
  String? targetId;

  /// Placed by hand in a tier list: automatic placement leaves it alone.
  bool pinned;
  RankEntry({
    String? id,
    this.text = '',
    this.comment = '',
    this.targetId,
    this.pinned = false,
  }) : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    if (comment.isNotEmpty) 'comment': comment,
    'targetId': ?targetId,
    if (pinned) 'pin': true,
  };

  factory RankEntry.fromJson(Map<String, dynamic> j) => RankEntry(
    id: j['id'] as String?,
    text: (j['text'] as String?) ?? '',
    comment: (j['comment'] as String?) ?? '',
    targetId: j['targetId'] as String?,
    pinned: j['pin'] == true,
  );
}

List<RankEntry> rankEntries(Node n, String key) =>
    ((n.data[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) => RankEntry.fromJson(e.cast<String, dynamic>()))
        .toList();

/// Suggested section titles, shown when adding a section.
const sectionSuggestions = [
  'История',
  'Характер',
  'Способности',
  'Внешность',
  'Отношения',
  'Сила / ранг',
  'Цели',
  'Описание',
  'Цитаты',
  'Сюжет',
  'Мир',
  'Интересные факты',
];

/// Adds [text] to the words of [n], in the field its screen shows.
void addWords(Node n, String text) {
  String join(String was) =>
      was.trimRight().isEmpty ? text : '${was.trimRight()}\n\n$text';
  switch (n.type) {
    case NodeType.account:
      n.data['notes'] = join(n.str('notes'));
    case NodeType.person:
      n.data['about'] = join(n.str('about'));
    case NodeType.checklist:
      n.items = [
        ...n.items,
        for (final l in text.split('\n'))
          if (l.trim().isNotEmpty) ChecklistItem(text: l.trim()),
      ];
    case NodeType.note || NodeType.folder:
      n.text = join(n.text);
  }
}

/// Old character notes kept abilities/personality/appearance as plain fields
/// and the title as text; turn them into sections.
bool migrateLegacy(Node n) {
  var changed = false;
  // Words of a photo or a voice went where these kinds do not show them.
  if (n.type != NodeType.note && !n.isFolder && n.text.trim().isNotEmpty) {
    final t = n.text.trim();
    n.text = '';
    addWords(n, t);
    changed = true;
  }
  const legacy = {
    'personality': 'Характер',
    'abilities': 'Способности',
    'appearance': 'Внешность',
  };
  final sections = n.sections;
  for (final e in legacy.entries) {
    final v = n.data.remove(e.key);
    if (v is String && v.trim().isNotEmpty) {
      sections.add(Section(title: e.value, text: v));
    }
    if (v != null) changed = true;
  }
  final src = n.data['source'];
  if (src is String && n.data['sourceId'] == null) {
    // keep visible as a section until linked to a real title
    if (src.trim().isNotEmpty) {
      sections.insert(0, Section(title: 'Откуда', text: src));
    }
    n.data.remove('source');
    changed = true;
  }
  if (changed) n.sections = sections;
  if (n.data['template'] == 'title' && fixDiaryOverlaps(n)) changed = true;
  if (n.data['template'] == 'title' && watchRatedEpisodes(n)) changed = true;
  if (n.data['template'] == 'title' && unwatchOldSkips(n)) changed = true;
  if (n.data['template'] == 'title' && settleExtras(n)) changed = true;
  if (fixWaitStatus(n)) changed = true;
  // Shikimori links the old cleaning left in a description.
  if (n.text.contains('[')) {
    final t = fixShikiLeftovers(n.text);
    if (t != n.text) {
      n.text = t;
      changed = true;
    }
  }
  if (n.data['template'] == 'title' && n.hasParts) {
    final parts = n.titleParts;
    final together = seasonsTogether(parts);
    if (!List.generate(
      parts.length,
      (i) => parts[i].id == together[i].id,
    ).every((x) => x)) {
      applyParts(n, together);
      changed = true;
    }
  }
  // «Возраст» was a field and a line of «Анкета» both: now only the line.
  if (n.data['template'] == 'character' && n.data['age'] != null) {
    final age = n.str('age').trim();
    n.data.remove('age');
    final profile = n.profile;
    if (age.isNotEmpty && !profile.any((p) => p.key == 'Возраст')) {
      n.profile = [ProfileItem('Возраст', age), ...profile];
    }
    changed = true;
  }
  // Voices of every dub came in from Shikimori: keep the Japanese ones.
  if (n.data['template'] == 'character') {
    final profile = n.profile;
    for (final p in profile) {
      if (p.key != seyuProfileKey) continue;
      final v = japaneseVoicesLine(p.value);
      if (v != p.value) {
        p.value = v;
        n.profile = profile;
        changed = true;
      }
      break;
    }
  }
  return changed;
}

// ------------------------------------------------------------- tier list

/// One row of a tier list ("S", "A"…) with its items.
class TierRow {
  final String id;
  String name;
  int color;
  List<RankEntry> items;

  /// Lowest score that lands here automatically (S ≥ 9.0); null = none.
  double? min;
  TierRow({
    String? id,
    required this.name,
    required this.color,
    List<RankEntry>? items,
    this.min,
  }) : id = id ?? newId(),
       items = items ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'items': items.map((e) => e.toJson()).toList(),
    'min': ?min,
  };

  factory TierRow.fromJson(Map<String, dynamic> j) => TierRow(
    id: j['id'] as String?,
    name: (j['name'] as String?) ?? '?',
    color: (j['color'] as int?) ?? 0xFFBDBDBD,
    min: (j['min'] as num?)?.toDouble(),
    items: ((j['items'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => RankEntry.fromJson(e.cast<String, dynamic>()))
        .toList(),
  );
}

/// Classic tier colours, S at the top.
const tierColors = [
  0xFFFF7F7F,
  0xFFFFBF7F,
  0xFFFFDF7F,
  0xFFFFFF7F,
  0xFFBFFF7F,
  0xFF7FFF7F,
  0xFF7FBFFF,
  0xFFBF7FBF,
];

/// Colour of the S+ tier (above the classic ones).
const sPlusColor = 0xFFFF5C8A;

List<TierRow> defaultTiers() => [
  TierRow(name: 'S+', color: sPlusColor),
  for (final (i, n) in const ['S', 'A', 'B', 'C', 'D', 'E', 'F'].indexed)
    TierRow(name: n, color: tierColors[i]),
];

/// Rows of a tier list; a new list gets S+, S…F.
List<TierRow> tierRows(Node n) {
  final v = n.data['tiers'];
  if (v is! List) return defaultTiers();
  return v
      .whereType<Map>()
      .map((e) => TierRow.fromJson(e.cast<String, dynamic>()))
      .toList();
}

/// Items not placed in any tier yet.
List<RankEntry> tierPool(Node n) => ((n.data['tierPool'] as List?) ?? [])
    .whereType<Map>()
    .map((e) => RankEntry.fromJson(e.cast<String, dynamic>()))
    .toList();

void setTiers(Node n, List<TierRow> rows, List<RankEntry> pool) {
  n.data['tiers'] = rows.map((r) => r.toJson()).toList();
  if (pool.isEmpty) {
    n.data.remove('tierPool');
  } else {
    n.data['tierPool'] = pool.map((e) => e.toJson()).toList();
  }
}

// -------------------------------------------------------------- progress

/// What is counted for a kind of title: seasons and episodes, or volumes
/// and chapters.
({String parts, String items, String partsShort, String itemsShort})
progressUnits(String kind) => switch (kind) {
  'Книга' || 'Ранобэ' || 'Манга' || 'Манхва' => (
    parts: 'Тома',
    items: 'Главы',
    partsShort: 'т.',
    itemsShort: 'гл.',
  ),
  'Другое' => (
    parts: 'Части',
    items: 'Эпизоды',
    partsShort: 'ч.',
    itemsShort: 'эп.',
  ),
  _ => (parts: 'Сезоны', items: 'Серии', partsShort: 'сез.', itemsShort: 'эп.'),
};

/// Seasons / volumes: how many done and how many are out (0 = unknown).
/// A title split into parts counts them instead.
({int done, int total}) partsOf(Node n) => n.hasParts
    ? partsWatched(n)
    : (
        done: int.tryParse('${n.data['partsDone'] ?? ''}') ?? 0,
        total: int.tryParse('${n.data['parts'] ?? ''}') ?? 0,
      );

void _setInt(Node n, String key, int v) {
  if (v <= 0) {
    n.data.remove(key);
  } else {
    n.data[key] = v;
  }
}

void setPartsDone(Node n, int v) {
  final t = partsOf(n).total;
  _setInt(n, 'partsDone', t > 0 && v > t ? t : v);
}

void setPartsTotal(Node n, int v) {
  _setInt(n, 'parts', v);
  final d = partsOf(n).done;
  if (v > 0 && d > v) _setInt(n, 'partsDone', v);
}

/// Episodes / chapters out so far.
void setProgressTotal(Node n, int v) {
  _setInt(n, 'count', v);
  final d = progressOf(n).done;
  if (v > 0 && d > v) setProgress(n, v);
}

/// Watched/read so far and the total ("Серий / глав"), 0 = unknown.
({int done, int total}) progressOf(Node n) {
  final done = int.tryParse('${n.data['progress'] ?? ''}') ?? 0;
  final total = int.tryParse('${n.data['count'] ?? ''}') ?? 0;
  return (done: done, total: total);
}

/// Sets progress and moves the status along: started → "В процессе",
/// reached the total → "Завершено".
void setProgress(Node n, int value) {
  final total = progressOf(n).total;
  var v = value < 0 ? 0 : value;
  if (total > 0 && v > total) v = total;
  if (v == 0) {
    n.data.remove('progress');
  } else {
    n.data['progress'] = v;
  }
  final status = n.data['status'] as String?;
  if (total > 0 && v >= total && !n.data.containsKey('airs')) {
    // Everything out is seen; a part still to come: waiting for it.
    n.data['status'] = hasPartAhead(n) ? 'Жду' : 'Завершено';
  } else if (v > 0 &&
      (status == null ||
          status == 'Хочу' ||
          status == 'Может быть' ||
          // A new part came out.
          status == 'Жду' ||
          // Finished and the total is unknown: it stays finished.
          (status == 'Завершено' && total > 0))) {
    n.data['status'] = 'В процессе';
  }
}

/// A part of the title announced and not out yet (see TitlePart.ahead).
bool hasPartAhead(Node n, [DateTime? now]) {
  final year = (now ?? DateTime.now()).year;
  for (final p in (n.data['tparts'] as List?) ?? const []) {
    if (p is! Map) continue;
    // An announced OVA is nothing to wait for.
    if (p['x'] is bool ? p['x'] == true : extraKinds.contains(p['k'])) {
      continue;
    }
    if (p['a'] == true) return true;
    final c = (p['c'] as num?)?.toInt() ?? 0;
    if (c == 0 && (int.tryParse('${p['y'] ?? ''}') ?? 0) > year) return true;
  }
  return false;
}

/// "Смотрю" with everything out already seen and a part announced →
/// "Жду"; "Жду" with new episodes out → "Смотрю". True when changed.
bool fixWaitStatus(Node n) {
  if (n.data['template'] != 'title' || n.data.containsKey('airs')) {
    return false;
  }
  final p = progressOf(n);
  final status = n.data['status'];
  final all = p.total > 0 && (p.done >= p.total || allDone(n));
  if (status == 'В процессе' && all && hasPartAhead(n)) {
    n.data['status'] = 'Жду';
    return true;
  }
  if (status == 'Жду' && (!all || !hasPartAhead(n))) {
    n.data['status'] = all ? 'Завершено' : 'В процессе';
    return true;
  }
  return false;
}

/// «Kaguya-sama / Госпожа Кагуя» → both names, or null for one name.
List<String>? splitTitleNames(String title) {
  final names = [
    for (final p in title.split(RegExp(r'\s+/\s+|\s*;\s*|\n')))
      if (p.trim().isNotEmpty) p.trim(),
  ];
  return names.length > 1 ? names : null;
}
