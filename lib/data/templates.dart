import 'models.dart';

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
  const TemplateField(
    this.key,
    this.label,
    this.kind, {
    this.options = const [],
    this.hint = '',
    this.onlyKinds = const [],
    this.hideKinds = const [],
    this.secret = false,
  });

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
  const NoteTemplate({
    this.defaultSections = const [],
    required this.id,
    required this.name,
    required this.titleHint,
    required this.contentHint,
    required this.fields,
  });
}

const titleKinds = [
  'Аниме',
  'Фильм',
  'Сериал',
  'Мультфильм',
  'Манга',
  'Манхва',
  'Книга',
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

const topCategories = [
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
        'status',
        'Статус',
        FieldKind.choice,
        options: ['Хочу', 'В процессе', 'Завершено', 'Отложено', 'Брошено'],
      ),
      TemplateField('rating', 'Оценка', FieldKind.rating),
      TemplateField(
        'genres',
        'Жанры',
        FieldKind.tags,
        options: genreSuggestions,
      ),
      TemplateField(
        'progress',
        'Прогресс',
        FieldKind.progress,
        hideKinds: ['Игра', 'Фильм', 'Мультфильм'],
      ),
      TemplateField('year', 'Год', FieldKind.number),
      TemplateField(
        'count',
        'Серий / глав',
        FieldKind.number,
        hideKinds: ['Игра', 'Фильм', 'Мультфильм'],
      ),
      TemplateField('author', 'Студия / автор', FieldKind.text),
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
      TemplateField('where', 'Где смотреть / читать / играть', FieldKind.text),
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
      TemplateField('age', 'Возраст', FieldKind.text),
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
];

NoteTemplate? templateById(String? id) {
  for (final t in templates) {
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
  String get templateSearchText {
    final t = template;
    if (t == null) return '';
    final b = StringBuffer();
    for (final f in t.fields) {
      if (f.kind == FieldKind.link || f.secret) continue;
      if (f.kind == FieldKind.tiers) {
        for (final row in tierRows(this)) {
          for (final e in row.items) {
            b.writeln(e.text);
          }
        }
        for (final e in tierPool(this)) {
          b.writeln(e.text);
        }
        continue;
      }
      final v = data[f.key];
      if (v is String) b.writeln(v);
      if (v is num) b.writeln(v);
      if (v is List) {
        for (final e in v) {
          if (e is String) b.writeln(e);
          if (e is Map && e['text'] is String) b.writeln(e['text']);
          if (e is Map && e['comment'] is String) b.writeln(e['comment']);
          if (e is Map && e['note'] is String) b.writeln(e['note']);
        }
      }
    }
    return b.toString();
  }
}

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
  }
  return out;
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
  RankEntry({String? id, this.text = '', this.comment = '', this.targetId})
    : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    if (comment.isNotEmpty) 'comment': comment,
    'targetId': ?targetId,
  };

  factory RankEntry.fromJson(Map<String, dynamic> j) => RankEntry(
    id: j['id'] as String?,
    text: (j['text'] as String?) ?? '',
    comment: (j['comment'] as String?) ?? '',
    targetId: j['targetId'] as String?,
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

/// Old character notes kept abilities/personality/appearance as plain fields
/// and the title as text; turn them into sections.
bool migrateLegacy(Node n) {
  var changed = false;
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
  return changed;
}

// ------------------------------------------------------------- tier list

/// One row of a tier list ("S", "A"…) with its items.
class TierRow {
  final String id;
  String name;
  int color;
  List<RankEntry> items;
  TierRow({
    String? id,
    required this.name,
    required this.color,
    List<RankEntry>? items,
  }) : id = id ?? newId(),
       items = items ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'items': items.map((e) => e.toJson()).toList(),
  };

  factory TierRow.fromJson(Map<String, dynamic> j) => TierRow(
    id: j['id'] as String?,
    name: (j['name'] as String?) ?? '?',
    color: (j['color'] as int?) ?? 0xFFBDBDBD,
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

List<TierRow> defaultTiers() => [
  for (final (i, n) in const ['S', 'A', 'B', 'C', 'D'].indexed)
    TierRow(name: n, color: tierColors[i]),
];

/// Rows of a tier list; a new list gets S…D.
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
  if (total > 0 && v >= total) {
    n.data['status'] = 'Завершено';
  } else if (v > 0 &&
      (status == null || status == 'Хочу' || status == 'Завершено')) {
    n.data['status'] = 'В процессе';
  }
}
