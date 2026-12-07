import 'models.dart';

/// How a relation is drawn and grouped.
enum RelGroup { family, org, social, hostile, other }

/// A kind of relation between two notes.
///
/// A relation is stored once, on the note where it was added ("owner"),
/// and reads "[target] is the owner's [single]". The other note shows the
/// inverse kind automatically, so nothing has to be entered twice.
class RelType {
  final String id;

  /// What the target is to the owner, e.g. "родитель".
  final String single;

  /// Group header on the owner's page, e.g. "Родители".
  final String plural;
  final String inverseId;
  final RelGroup group;
  const RelType(this.id, this.single, this.plural, this.inverseId, this.group);

  bool get symmetric => inverseId == id;
}

const relTypes = <RelType>[
  RelType('parent', 'родитель', 'Родители', 'child', RelGroup.family),
  RelType('child', 'ребёнок', 'Дети', 'parent', RelGroup.family),
  RelType(
    'sibling',
    'брат / сестра',
    'Братья и сёстры',
    'sibling',
    RelGroup.family,
  ),
  RelType('spouse', 'супруг(а)', 'Супруги', 'spouse', RelGroup.family),
  RelType(
    'relative',
    'родственник',
    'Родственники',
    'relative',
    RelGroup.family,
  ),
  RelType('member', 'состоит в', 'Состоит в', 'hasMember', RelGroup.org),
  RelType('hasMember', 'участник', 'Участники', 'member', RelGroup.org),
  RelType('leader', 'лидер', 'Лидер', 'leads', RelGroup.org),
  RelType('leads', 'возглавляет', 'Возглавляет', 'leader', RelGroup.org),
  RelType('mentor', 'учитель', 'Учителя', 'student', RelGroup.social),
  RelType('student', 'ученик', 'Ученики', 'mentor', RelGroup.social),
  RelType('friend', 'друг', 'Друзья', 'friend', RelGroup.social),
  RelType(
    'partner',
    'возлюбленные',
    'Возлюбленные',
    'partner',
    RelGroup.social,
  ),
  RelType('ally', 'союзник', 'Союзники', 'ally', RelGroup.social),
  RelType('rival', 'соперник', 'Соперники', 'rival', RelGroup.hostile),
  RelType('enemy', 'враг', 'Враги', 'enemy', RelGroup.hostile),
  RelType('technique', 'техника', 'Техники', 'usedBy', RelGroup.other),
  RelType('usedBy', 'владелец', 'Владельцы', 'technique', RelGroup.other),
  RelType('livesIn', 'живёт в', 'Живёт в', 'resident', RelGroup.other),
  RelType('resident', 'житель', 'Жители', 'livesIn', RelGroup.other),
  RelType('custom', 'связь', 'Другое', 'custom', RelGroup.other),
];

/// Kinds offered when adding a relation (the inverse ones are reachable by
/// adding from the other side, but are offered too for convenience).
RelType relType(String id) =>
    relTypes.firstWhere((t) => t.id == id, orElse: () => relTypes.last);

const familyTypes = {'parent', 'child', 'sibling', 'spouse'};

class Relation {
  final String id;
  final String type;
  final String targetId;

  /// Free note: "старший брат", "бывший", "приёмный"…
  String note;

  /// Only for `custom`: the label on the owner, and on the target.
  String label;
  String inverseLabel;

  Relation({
    String? id,
    required this.type,
    required this.targetId,
    this.note = '',
    this.label = '',
    this.inverseLabel = '',
  }) : id = id ?? newId();

  RelType get kind => relType(type);

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'targetId': targetId,
    if (note.isNotEmpty) 'note': note,
    if (label.isNotEmpty) 'label': label,
    if (inverseLabel.isNotEmpty) 'inverseLabel': inverseLabel,
  };

  factory Relation.fromJson(Map<String, dynamic> j) => Relation(
    id: j['id'] as String?,
    type: (j['type'] as String?) ?? 'custom',
    targetId: (j['targetId'] as String?) ?? '',
    note: (j['note'] as String?) ?? '',
    label: (j['label'] as String?) ?? '',
    inverseLabel: (j['inverseLabel'] as String?) ?? '',
  );
}

extension NodeRelations on Node {
  List<Relation> get relations => ((data['relations'] as List?) ?? [])
      .whereType<Map>()
      .map((e) => Relation.fromJson(e.cast<String, dynamic>()))
      .where((r) => r.targetId.isNotEmpty)
      .toList();

  set relations(List<Relation> v) {
    if (v.isEmpty) {
      data.remove('relations');
    } else {
      data['relations'] = v.map((e) => e.toJson()).toList();
    }
  }
}

/// One line of the "Связи" panel, seen from a particular note.
class RelView {
  final Node other;

  /// Kind as seen from the viewing note (already inverted if needed).
  final RelType kind;
  final String note;

  /// Custom label as seen from the viewing note.
  final String customLabel;
  final String ownerId;
  final String relationId;

  /// True when the relation is stored on the viewing note.
  final bool own;

  const RelView({
    required this.other,
    required this.kind,
    required this.note,
    required this.customLabel,
    required this.ownerId,
    required this.relationId,
    required this.own,
  });

  /// Header the line is grouped under.
  String get header => kind.id == 'custom'
      ? (customLabel.isEmpty ? 'Другое' : customLabel)
      : kind.plural;

  /// Short label of the edge ("родитель", "друг", custom text).
  String get label => kind.id == 'custom'
      ? (customLabel.isEmpty ? 'связь' : customLabel)
      : kind.single;
}

// ------------------------------------------------------------ wiki links

/// `[[Название]]` inside any text links to the note with that title.
final wikiLinkRe = RegExp(r'\[\[([^\[\]\n]{1,120})\]\]');

/// Normalised form used to match titles ("Ё" = "е", case and spaces ignored).
String normTitle(String s) =>
    s.toLowerCase().replaceAll('ё', 'е').replaceAll(RegExp(r'\s+'), ' ').trim();

Iterable<String> wikiTitlesIn(String text) sync* {
  for (final m in wikiLinkRe.allMatches(text)) {
    final t = m.group(1)!.trim();
    if (t.isNotEmpty) yield t;
  }
}

extension NodeWiki on Node {
  /// Titles mentioned as `[[…]]` in the text and in sections.
  Set<String> get wikiTitles {
    final out = <String>{};
    out.addAll(wikiTitlesIn(text));
    for (final s in sections) {
      out.addAll(wikiTitlesIn(s.text));
    }
    return out;
  }
}

/// Position of an unfinished `[[query` right before [cursor], if any.
({int start, String query})? openWikiQuery(String text, int cursor) {
  if (cursor < 2 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final open = before.lastIndexOf('[[');
  if (open < 0) return null;
  final q = before.substring(open + 2);
  if (q.contains(']]') ||
      q.contains('\n') ||
      q.contains('[') ||
      q.length > 60) {
    return null;
  }
  return (start: open, query: q);
}
