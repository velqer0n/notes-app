import 'models.dart';
import 'settings.dart';
import 'templates.dart';
import 'vault.dart';

/// A ready-made list of what to rate ("Лицо", "Фигура"…). [optional] ones
/// are offered as quick "+ Сила" chips instead of being shown right away.
class CriteriaSet {
  final String id;
  final String name;

  /// Who gets it, shown in settings.
  final String who;
  final List<String> items;
  final List<String> optional;
  const CriteriaSet(
    this.id,
    this.name,
    this.who,
    this.items, {
    this.optional = const [],
  });
}

/// The mark that makes a character a waifu (in "Метки").
const waifuMark = 'Вайфу';

/// Waifu types and the criteria each adds on top of the common ones.
const archetypes = {
  'Уютная': ['Уют', 'Забота'],
  'Боевая подруга': ['Надёжность', 'Боевой дух'],
  'Цундэрэ': ['Милота за грубостью'],
  'Кудэрэ': ['Тихое тепло'],
  'Яндэрэ': ['Преданность'],
  'Генки': ['Энергия'],
  'Онээсан': ['Зрелость'],
  'Загадочная': ['Загадка'],
};

final criteriaSets = <CriteriaSet>[
  CriteriaSet('waifu', 'Вайфу', 'персонажи с меткой «Вайфу»', [
    'Лицо',
    'Фигура',
    'Стиль',
    'Характер',
    'Голос',
    'Обаяние',
    'Отношения',
  ]),
  CriteriaSet(
    'villain',
    'Злодеи',
    'роль «Злодей»',
    ['Мотивация', 'Угроза', 'Харизма', 'Дизайн', 'Развязка'],
    optional: ['Сила'],
  ),
  CriteriaSet(
    'main',
    'Главные герои',
    'роль «Главный герой» или «Антигерой»',
    ['Характер', 'Развитие', 'Мотивация', 'Харизма', 'Дизайн'],
    optional: ['Сила'],
  ),
  CriteriaSet(
    'side',
    'Второстепенные',
    'роль «Второстепенный» или «Наставник»',
    ['Характер', 'Роль в сюжете', 'Запоминаемость', 'Дизайн', 'Харизма'],
    optional: ['Сила'],
  ),
  CriteriaSet(
    'character',
    'Персонажи',
    'персонажи без роли',
    ['Внешность', 'Характер', 'История', 'Харизма'],
    optional: ['Сила'],
  ),
  CriteriaSet('anime', 'Аниме', 'тайтлы: аниме', [
    'Сюжет',
    'Персонажи',
    'Рисовка',
    'Музыка',
    'Озвучка',
    'Концовка',
  ]),
  CriteriaSet('manga', 'Манга', 'тайтлы: манга', [
    'Сюжет',
    'Персонажи',
    'Рисовка',
    'Темп',
    'Концовка',
  ]),
  CriteriaSet('manhwa', 'Манхва', 'тайтлы: манхва', [
    'Сюжет',
    'Персонажи',
    'Рисовка',
    'Темп',
  ]),
  CriteriaSet('book', 'Ранобэ и книги', 'тайтлы: ранобэ, книга', [
    'Сюжет',
    'Персонажи',
    'Мир',
    'Стиль',
    'Темп',
    'Концовка',
  ]),
  CriteriaSet('game', 'Игры', 'тайтлы: игра', [
    'Геймплей',
    'Сюжет',
    'Графика',
    'Музыка',
    'Реиграбельность',
  ]),
  CriteriaSet('film', 'Фильмы и сериалы', 'тайтлы: фильм, сериал', [
    'Сюжет',
    'Актёры',
    'Визуал',
    'Музыка',
    'Концовка',
  ]),
  CriteriaSet('title', 'Другие тайтлы', 'тайтлы другого типа', [
    'Сюжет',
    'Персонажи',
    'Концовка',
  ]),
  CriteriaSet('group', 'Группы', 'группы, кланы', ['Участники', 'История']),
  CriteriaSet('technique', 'Техники', 'техники', ['Сила', 'Зрелищность']),
  CriteriaSet('location', 'Локации', 'локации', ['Атмосфера', 'История']),
  CriteriaSet('recipe', 'Рецепты', 'рецепты', ['Вкус', 'Простота']),
  CriteriaSet('place', 'Места', 'кафе, места', [
    'Еда',
    'Атмосфера',
    'Сервис',
    'Цены',
  ]),
  for (final MapEntry(:key, :value) in archetypes.entries)
    CriteriaSet('arch:$key', 'Типаж «$key»', 'вайфу с этим типажом', value),
];

CriteriaSet? criteriaSet(String? id) {
  for (final s in criteriaSets) {
    if (s.id == id) return s;
  }
  return null;
}

/// Sets a note can switch to by hand (same kind of note).
List<CriteriaSet> setsFor(Node n) {
  const chars = {'waifu', 'villain', 'main', 'side', 'character'};
  const titles = {'anime', 'manga', 'manhwa', 'book', 'game', 'film', 'title'};
  final t = n.template?.id;
  final ids = t == 'character'
      ? chars
      : t == 'title'
      ? titles
      : {?autoSetId(n)};
  return [
    for (final s in criteriaSets)
      if (ids.contains(s.id)) s,
  ];
}

Set<String> _marks(Node n) => {
  for (final m in [...((n.data['traits'] as List?) ?? []), ...n.tags])
    if (m is String) m.trim().toLowerCase(),
};

/// "Вайфу", "вайфу ❤", "Waifu", "Топ вайфу"… all count.
bool _waifuMark(Set<String> marks) =>
    marks.any((m) => m.contains('вайфу') || m.contains('waifu'));

bool isWaifu(Node n) => n.template?.id == 'character' && _waifuMark(_marks(n));

/// Waifu types chosen for [n] ("Уютная", "Боевая подруга"…).
List<String> archetypesOf(Node n) => [
  for (final a in (n.data['archetype'] as List?) ?? [])
    ?(a is String ? a : null),
];

/// The set a note gets by itself: by its marks and role, or title kind.
String? autoSetId(Node n) {
  switch (n.template?.id) {
    case 'character':
      final marks = _marks(n);
      if (_waifuMark(marks)) return 'waifu';
      final role = n.str('role');
      if (role == 'Злодей' || marks.contains('злодей')) return 'villain';
      if (role == 'Главный герой' || role == 'Антигерой') return 'main';
      if (role.isNotEmpty) return 'side';
      return 'character';
    case 'title':
      return switch (n.str('kind')) {
        'Аниме' => 'anime',
        'Манга' => 'manga',
        'Манхва' => 'manhwa',
        'Книга' || 'Ранобэ' => 'book',
        'Игра' => 'game',
        'Фильм' || 'Сериал' || 'Дорама' => 'film',
        _ => 'title',
      };
    case final t?:
      return criteriaSet(t) == null ? null : t;
    default:
      return null;
  }
}

/// The set used for [n]: the one chosen by hand ("critSet") always wins,
/// whatever marks or role change later; else the automatic one.
String? setIdOf(Node n) {
  final own = n.data['critSet'];
  if (own is String && setsFor(n).any((s) => s.id == own)) return own;
  return autoSetId(n);
}

/// Chooses [id] by hand for [n]; null goes back to the automatic set.
void chooseSet(Node n, String? id) {
  if (id == null) {
    n.data.remove('critSet');
  } else {
    n.data['critSet'] = id;
  }
  n.data.remove('critSetFor');
}

/// Items of a set, as changed in settings.
List<String> setItems(String? id, AppSettings s) =>
    s.criteriaSets[id] ?? criteriaSet(id)?.items ?? const [];

/// Criteria that come from the waifu's types.
List<String> archetypeItems(Node n, AppSettings s) => [
  if (setIdOf(n) == 'waifu')
    for (final a in archetypesOf(n))
      for (final c in setItems('arch:$a', s)) c,
];

extension NodeCriteria on Node {
  /// Ratings by criterion ("Лицо" → 9). 0 = added but not rated yet.
  Map<String, int> get criteria => {
    for (final e in ((data['ratings'] as Map?) ?? {}).entries)
      if (e.key is String && e.value is int) e.key as String: e.value as int,
  };
  set criteria(Map<String, int> v) {
    if (v.isEmpty) {
      data.remove('ratings');
    } else {
      data['ratings'] = v;
    }
  }

  /// Criteria the user added to this note by hand ("Свой критерий").
  Set<String> get criteriaOwn =>
      ((data['ratingsOwn'] as List?) ?? []).whereType<String>().toSet();
  set criteriaOwn(Set<String> v) {
    if (v.isEmpty) {
      data.remove('ratingsOwn');
    } else {
      data['ratingsOwn'] = v.toList();
    }
  }

  /// Ready-made criteria the user removed from this note.
  Set<String> get criteriaOff =>
      ((data['ratingsOff'] as List?) ?? []).whereType<String>().toSet();
  set criteriaOff(Set<String> v) {
    if (v.isEmpty) {
      data.remove('ratingsOff');
    } else {
      data['ratingsOff'] = v.toList()..sort();
    }
  }
}

/// Criteria shown on [n]: its set, its types' extras, those used in other
/// notes with the same set (own criteria are remembered that way) and its
/// own ones.
/// Every criterion of every set (ready-made or edited in settings).
Set<String> knownCriteria(AppSettings s) => {
  for (final c in criteriaSets) ...[...setItems(c.id, s), ...c.optional],
  for (final l in s.criteriaSets.values) ...l,
};

/// Whether a rating stored in [n] belongs to its current set. Ratings left
/// from another set (the note was a plain character, now it's a waifu)
/// stay stored — switching back brings them back — but are neither shown
/// nor counted.
bool criterionShown(Node n, String c, AppSettings s, [Set<String>? known]) {
  final set = setIdOf(n);
  if (setItems(set, s).contains(c) || archetypeItems(n, s).contains(c)) {
    return true;
  }
  if (criteriaSet(set)?.optional.contains(c) ?? false) return true;
  if (n.criteriaOwn.contains(c)) return true;
  return !(known ?? knownCriteria(s)).contains(c);
}

List<String> criteriaFor(Node n, Iterable<Node> all, AppSettings s) {
  final known = knownCriteria(s);
  final own = n.criteria.keys.where((c) => criterionShown(n, c, s, known));
  final set = setIdOf(n);
  final defaults = [...setItems(set, s), ...archetypeItems(n, s)];
  final used = <String>{};
  if (set != null) {
    for (final o in all) {
      if (o.id == n.id || o.isTrashed || o.template?.id != n.template?.id) {
        continue;
      }
      if (setIdOf(o) == set) {
        final theirs = o.criteriaOwn;
        used.addAll(
          o.criteria.keys.where(
            (c) => !known.contains(c) || theirs.contains(c),
          ),
        );
      }
    }
  }
  final off = n.criteriaOff;
  final extra = {...used, ...own}.difference(defaults.toSet()).toList()..sort();
  final ownSet = own.toSet();
  return [
    for (final c in {...defaults})
      if (!off.contains(c) || ownSet.contains(c)) c,
    for (final c in extra)
      if (!off.contains(c) || ownSet.contains(c)) c,
  ];
}

/// Average of rated criteria; [withTypes] false leaves out the waifu-type
/// extras, so waifus of different types compare fairly. 0 = none rated.
double criteriaAvg(Node n, AppSettings s, {bool withTypes = false}) {
  final skip = withTypes ? const <String>{} : archetypeItems(n, s).toSet();
  final known = knownCriteria(s);
  final r = [
    for (final e in n.criteria.entries)
      if (e.value > 0 &&
          !skip.contains(e.key) &&
          criterionShown(n, e.key, s, known))
        e.value,
  ];
  return r.isEmpty ? 0 : r.reduce((a, b) => a + b) / r.length;
}

/// How many of [n]'s criteria are rated, out of those it has (its set's,
/// less the ones taken out, plus its own and any rated). Waifu-type extras
/// are not counted.
({int rated, int total}) criteriaCount(Node n, AppSettings s) {
  final skip = archetypeItems(n, s).toSet();
  final known = knownCriteria(s);
  final off = n.criteriaOff;
  final rated = {
    for (final e in n.criteria.entries)
      if (e.value > 0 &&
          !skip.contains(e.key) &&
          criterionShown(n, e.key, s, known))
        e.key,
  };
  final all = {
    for (final c in setItems(setIdOf(n), s))
      if (!off.contains(c)) c,
    ...n.criteriaOwn.difference(skip),
    ...rated,
  };
  return (rated: rated.length, total: all.length);
}

/// The criteria average for sorting and tiers: only once at least half of
/// the criteria are rated (one 10 out of five criteria says little).
double criteriaScore(Node n, AppSettings s, {bool withTypes = false}) {
  final c = criteriaCount(n, s);
  if (c.rated == 0 || c.rated * 2 < c.total) return 0;
  return criteriaAvg(n, s, withTypes: withTypes);
}

/// The score used for sorting and tiers: personal stars or criteria
/// average, each falling back to the other when missing.
double scoreOf(Node n, ScoreKind k, AppSettings s, {bool withTypes = false}) {
  final personal = n.rating.toDouble();
  final crit = criteriaScore(n, s, withTypes: withTypes);
  return switch (k) {
    ScoreKind.personal => personal > 0 ? personal : crit,
    ScoreKind.criteria => crit > 0 ? crit : personal,
  };
}

/// "9,2" / "10".
String scoreText(double v) => v == v.roundToDouble()
    ? v.toInt().toString()
    : v.toStringAsFixed(1).replaceAll('.', ',');

// ------------------------------------------------------- tier auto layout

/// Whether [n] carries [mark] in "Метки" or its tags (any case).
bool hasMark(Node n, String mark) => _marks(n).contains(mark.toLowerCase());

/// A tier list's automatic settings: who joins it (a mark, a folder with
/// its subfolders, a kind of note — all that are set must fit) and by
/// which score it is laid out.
({String mark, String type, ScoreKind score, String folder, String kind})
tierAuto(Node tier) => (
  mark: tier.str('tierTag'),
  type: tier.str('tierType'),
  score: tier.str('tierScore') == 'criteria'
      ? ScoreKind.criteria
      : ScoreKind.personal,
  folder: tier.str('tierFolder'),
  kind: tier.str('tierKind'),
);

/// Whether a tier list gathers its members by itself.
bool tierGathers(Node tier) {
  final a = tierAuto(tier);
  return a.mark.isNotEmpty || a.folder.isNotEmpty || a.kind.isNotEmpty;
}

/// The kinds a tier list can gather, by template, as the user calls them.
const tierKinds = <String, String>{
  'character': 'Персонажи',
  'technique': 'Техники',
  'event': 'Бои и события',
  'group': 'Организации',
  'title': 'Тайтлы',
  'creature': 'Существа',
  'item': 'Предметы',
};

/// Whether [n] fits a tier list's gathering rules (which are not empty).
bool tierFits(Node tier, Node n, Vault v) {
  final a = tierAuto(tier);
  if (a.mark.isNotEmpty && !hasMark(n, a.mark)) return false;
  if (a.type.isNotEmpty && !archetypesOf(n).contains(a.type)) return false;
  if (a.kind.isNotEmpty && n.data['template'] != a.kind) return false;
  if (a.folder.isNotEmpty &&
      (n.id == a.folder || !v.isDescendantOrSelf(n.id, a.folder))) {
    return false;
  }
  return true;
}

/// Brings a tier list up to date: notes with its mark join "не
/// распределены", and every item not placed by hand goes to the highest
/// tier whose threshold its score reaches (below all → "не распределены").
/// [relayout] unpins everything first. Returns whether anything changed;
/// changes are written into [tier].
bool syncTier(Node tier, Vault v, {bool relayout = false}) {
  final rows = tierRows(tier);
  final pool = tierPool(tier);
  final auto = tierAuto(tier);
  final s = v.settings;
  var changed = false;
  final all = [pool, for (final r in rows) r.items];

  if (tierGathers(tier)) {
    final present = {
      for (final l in all)
        for (final e in l) ?e.targetId,
    };
    final out = {
      ...((tier.data['tierOut'] as List?) ?? const []).whereType<String>(),
    };
    for (final n in v.all) {
      if (n.isFolder || v.isHidden(n) || v.isBehindLock(n)) continue;
      if (present.contains(n.id) || out.contains(n.id)) continue;
      if (n.id == tier.id || n.data['template'] == 'tier') continue;
      if (n.data['template'] == 'top' || !tierFits(tier, n, v)) continue;
      pool.add(RankEntry(text: n.displayTitle, targetId: n.id));
      changed = true;
    }
  }
  if (relayout) {
    for (final l in all) {
      for (final e in l) {
        if (e.pinned) {
          e.pinned = false;
          changed = true;
        }
      }
    }
  }
  final steps = rows.where((r) => r.min != null).toList()
    ..sort((a, b) => b.min!.compareTo(a.min!));
  if (steps.isNotEmpty) {
    final moves = <(RankEntry, List<RankEntry>, List<RankEntry>)>[];
    for (final l in all) {
      for (final e in l) {
        final t = v.get(e.targetId);
        if (e.pinned || t == null || v.isHidden(t)) continue;
        final score = scoreOf(
          t,
          auto.score,
          s,
          withTypes: auto.type.isNotEmpty,
        );
        // No score yet: stays where it is.
        if (score <= 0) continue;
        TierRow? dest;
        {
          for (final r in steps) {
            if (score >= r.min! - 1e-9) {
              dest = r;
              break;
            }
          }
        }
        final to = dest?.items ?? pool;
        if (!identical(to, l)) moves.add((e, l, to));
      }
    }
    for (final (e, from, to) in moves) {
      from.remove(e);
      to.add(e);
      changed = true;
    }
  }
  if (changed) setTiers(tier, rows, pool);
  return changed;
}

/// «Сбросить»: everything goes back to «не распределены», unpinned, to be
/// placed again.
void resetTier(Node tier) {
  final rows = tierRows(tier);
  final pool = tierPool(tier);
  for (final r in rows) {
    pool.addAll(r.items);
    r.items = [];
  }
  for (final e in pool) {
    e.pinned = false;
  }
  setTiers(tier, rows, pool);
}

/// «Очистить»: nobody is left. Gathered members would come straight back,
/// so they are kept out until the list is gathered anew.
void clearTier(Node tier, Vault v) {
  final rows = tierRows(tier);
  for (final r in rows) {
    r.items = [];
  }
  setTiers(tier, rows, []);
  if (tierGathers(tier)) {
    tier.data['tierOut'] = [
      for (final n in v.all)
        if (!n.isFolder && n.id != tier.id && tierFits(tier, n, v)) n.id,
    ];
  }
}
