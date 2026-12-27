import '../core/natural_sort.dart';
import 'fights.dart';
import 'models.dart';
import 'relations.dart';
import 'templates.dart';
import 'vault.dart';

/// How a battle ended.
enum Outcome { side1, side2, draw, unfinished }

const outcomeLabels = {
  Outcome.side1: 'Победа 1',
  Outcome.side2: 'Победа 2',
  Outcome.draw: 'Ничья',
  Outcome.unfinished: 'Прерван',
};

/// "Кайто", "Рэн, Мия и ещё 2", or the side's name when nobody is listed.
String winnersOf(Vault v, Node event) {
  final o = event.outcome;
  if (o != Outcome.side1 && o != Outcome.side2) return '';
  final (s1, s2, _) = participantsOf(v, event);
  final all = o == Outcome.side1 ? s1 : s2;
  // Named by those who carried it, not by who helped.
  final main = [
    for (final r in all)
      if (!r.helped) r,
  ];
  final side = main.isEmpty ? all : main;
  if (side.isEmpty) {
    final (n1, n2) = sideNames(event);
    return o == Outcome.side1 ? n1 : n2;
  }
  final names = [for (final r in side.take(2)) r.other.displayTitle];
  final rest = side.length - names.length;
  return names.join(', ') + (rest > 0 ? ' и ещё $rest' : '');
}

extension EventNode on Node {
  bool get isEvent => template?.id == 'event';
  String get eventKind => str('kind');
  bool get isBattle =>
      isEvent && (eventKind == 'Битва' || eventKind == 'Война');

  Outcome? get outcome {
    final o = data['outcome'];
    for (final x in Outcome.values) {
      if (x.name == o) return x;
    }
    return null;
  }

  set outcome(Outcome? o) {
    if (o == null) {
      data.remove('outcome');
    } else {
      data['outcome'] = o.name;
    }
  }

  /// Place on the timeline (year, episode…); null = not given.
  num? get order =>
      num.tryParse(str('order').replaceAll(',', '.')) ?? eventEpisode;

  /// Episode of its title where it happens (counted through all parts).
  int? get eventEpisode => data['ep'] is int ? data['ep'] as int : null;
  set eventEpisode(int? v) {
    if (v == null || v <= 0) {
      data.remove('ep');
    } else {
      data['ep'] = v;
    }
  }
}

/// What the two sides are called for this kind of event.
(String, String) sideNames(Node event) => switch (event.eventKind) {
  'Смерть' => ('Погибший', 'Кто убил'),
  'Экзамен / турнир' => ('Участники', 'Экзаменаторы / судьи'),
  'Миссия' => ('Команда', 'Противники'),
  _ => ('Сторона 1', 'Сторона 2'),
};

/// Usual marks of one participant, by kind of event.
List<String> participantRoles(Node event) => switch (event.eventKind) {
  'Экзамен / турнир' => const ['победитель', 'прошёл', 'не прошёл', 'выбыл'],
  'Смерть' => const ['воскрешён'],
  _ => const ['погиб', 'ранен', 'выбыл', 'отступил', 'MVP', 'спас', 'сбежал'],
};

/// One person's part in one event.
class Participation {
  final Node event;
  final RelView rel;
  const Participation(this.event, this.rel);

  int get side => rel.side;
  String get role => rel.role;

  /// For battles: won / lost / draw / unfinished / null (no result or no
  /// side).
  Outcome? get result {
    final o = event.outcome;
    if (o == null || !event.isBattle) return null;
    if (o == Outcome.draw || o == Outcome.unfinished) return o;
    if (side == 0) return null;
    final won = (o == Outcome.side1) == (side == 1);
    return won ? Outcome.side1 : Outcome.side2;
  }

  bool get won => result == Outcome.side1;
  bool get lost => result == Outcome.side2;
}

/// Events [n] took part in, oldest first on the timeline.
List<Participation> eventsOf(Vault v, Node n) {
  final out = [
    for (final r in v.relationsOf(n))
      if (r.kind.id == 'tookPart' && r.other.isEvent) Participation(r.other, r),
  ];
  out.sort((a, b) => compareEvents(a.event, b.event));
  return out;
}

/// Who took part in [event]: (side 1, side 2, no side).
(List<RelView>, List<RelView>, List<RelView>) participantsOf(
  Vault v,
  Node event,
) {
  final a = <RelView>[], b = <RelView>[], c = <RelView>[];
  for (final r in v.relationsOf(event)) {
    if (r.kind.id != 'participant') continue;
    (r.side == 1
            ? a
            : r.side == 2
            ? b
            : c)
        .add(r);
  }
  return (a, b, c);
}

/// Wins, losses, draws and unfinished battles of [n].
class BattleRecord {
  int wins = 0, losses = 0, draws = 0, unfinished = 0, battles = 0;
  int deaths = 0, kills = 0;

  /// Battles where one only helped: not a win nor a loss of one's own.
  int helped = 0;

  /// Won without a scratch, lost so, lost as a «слив», group battles.
  int dryWins = 0, dryLosses = 0, slivs = 0, group = 0;

  double get winRate => wins + losses == 0 ? 0 : wins / (wins + losses);
}

BattleRecord battleRecord(Vault v, Node n) {
  final r = BattleRecord();
  var fell = 0;
  for (final p in eventsOf(v, n)) {
    if (p.event.isBattle && p.rel.helped) {
      r.helped++;
    } else if (p.event.isBattle) {
      r.battles++;
      final tags = p.event.fightTags;
      if (tags.contains('Групповой')) r.group++;
      if (tags.contains('Всухую')) {
        if (p.won) r.dryWins++;
        if (p.lost) r.dryLosses++;
      }
      if (tags.contains('Слив') && p.lost) r.slivs++;
      switch (p.result) {
        case Outcome.side1:
          r.wins++;
        case Outcome.side2:
          r.losses++;
        case Outcome.draw:
          r.draws++;
        case Outcome.unfinished:
          r.unfinished++;
        case null:
          break;
      }
    }
    if (p.event.eventKind == 'Смерть') {
      if (p.side == 1 && p.role != 'воскрешён') r.deaths++;
      if (p.side == 2) r.kills++;
    } else if (isDeadRole(p.role)) {
      fell++;
    }
  }
  // One death is often written twice: the battle and «Смерть» itself.
  if (fell > r.deaths) r.deaths = fell;
  return r;
}

/// By place on the timeline, then by "Когда", then by title.
int compareEvents(Node a, Node b) {
  final oa = a.order, ob = b.order;
  if (oa != null && ob != null && oa != ob) return oa.compareTo(ob);
  if ((oa == null) != (ob == null)) return oa == null ? 1 : -1;
  final w = a.str('when').compareTo(b.str('when'));
  return w != 0 ? w : naturalCompare(a.displayTitle, b.displayTitle);
}

// ------------------------------------------------------------- milestones

/// "В 12 лет стал чунином": a moment in one character's life.
class Milestone {
  /// "12 лет", "после войны", "серия 30".
  String when;
  String text;
  Milestone({this.when = '', this.text = ''});

  Map<String, dynamic> toJson() => {
    if (when.isNotEmpty) 'when': when,
    'text': text,
  };

  factory Milestone.fromJson(Map<String, dynamic> j) => Milestone(
    when: (j['when'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
  );

  /// The first number in [when] ("12 лет" → 12), for ordering.
  num? get number {
    final m = RegExp(r'\d+([.,]\d+)?').firstMatch(when);
    return m == null ? null : num.tryParse(m.group(0)!.replaceAll(',', '.'));
  }
}

extension NodeMilestones on Node {
  List<Milestone> get milestones => ((data['milestones'] as List?) ?? [])
      .whereType<Map>()
      .map((e) => Milestone.fromJson(e.cast<String, dynamic>()))
      .toList();

  set milestones(List<Milestone> v) {
    if (v.isEmpty) {
      data.remove('milestones');
    } else {
      data['milestones'] = [for (final m in v) m.toJson()];
    }
  }
}

/// Usual milestones, offered as chips.
const milestoneSuggestions = [
  'родился',
  'начал обучение',
  'повысил ранг',
  'пробудил силу',
  'новая форма',
  'впервые победил',
  'покинул дом',
  'вернулся',
  'стал лидером',
  'вступил в брак',
  'погиб',
  'воскрес',
];

// --------------------------------------------------------------- timeline

/// One line of the timeline.
class EventEntry {
  final Node event;
  final List<Node> people;
  const EventEntry(this.event, this.people);
}

/// Events under [folderId] (everywhere when null), in order, with the
/// people in each.
List<EventEntry> timeline(Vault v, String? folderId, {String? kind}) {
  final events = [
    for (final n in v.notesUnder(folderId))
      if (n.isEvent && (kind == null || n.eventKind == kind)) n,
  ]..sort(compareEvents);
  return [
    for (final e in events)
      EventEntry(e, [
        for (final r in v.relationsOf(e))
          if (r.kind.id == 'participant') r.other,
      ]),
  ];
}

/// Who wins most battles under [folderId]: (character, record), best first.
List<(Node, BattleRecord)> topFighters(Vault v, String? folderId) {
  final out = <(Node, BattleRecord)>[];
  for (final n in v.notesUnder(folderId)) {
    if (n.template?.id != 'character') continue;
    final r = battleRecord(v, n);
    if (r.battles > 0) out.add((n, r));
  }
  out.sort((a, b) {
    final w = b.$2.wins.compareTo(a.$2.wins);
    return w != 0 ? w : a.$2.losses.compareTo(b.$2.losses);
  });
  return out;
}

/// Templates that can take part in events.
bool canTakePart(Node n) =>
    n.template?.id == 'character' ||
    n.template?.id == 'group' ||
    n.type == NodeType.person;

/// «погиб», «погибла»: written either way, it is the same.
bool isDeadRole(String role) => role.trim().toLowerCase().startsWith('погиб');
