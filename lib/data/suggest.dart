import 'models.dart';
import 'templates.dart';
import 'vault.dart';

/// Which notes make sense on the other end of a relation [type] added on
/// [owner]: a sister is a character, a clan is a group, and so on.
bool fitsRelation(Node owner, String type, Node n) {
  if (n.isFolder) return false;
  final t = n.template?.id;
  final ownerPerson = owner.type == NodeType.person;
  bool person() => ownerPerson
      ? n.type == NodeType.person
      : t == 'character' || n.type == NodeType.person;
  return switch (type) {
    'parent' ||
    'child' ||
    'sibling' ||
    'spouse' ||
    'relative' ||
    'mentor' ||
    'student' ||
    'friend' ||
    'partner' ||
    'hasMember' ||
    'leader' ||
    'usedBy' ||
    'ownedBy' ||
    'resident' ||
    'teammate' ||
    'summon' ||
    'summoner' => person(),
    'member' || 'leads' || 'partOf' || 'subOrg' => t == 'group',
    // Characters and organisations can both be allies or enemies.
    'ally' || 'rival' || 'enemy' => person() || t == 'group',
    // A technique can counter another one (Котэндзайсин против лучей).
    'counters' || 'counteredBy' => person() || t == 'technique',
    'technique' => t == 'technique',
    'participant' =>
      t == 'character' || t == 'group' || n.type == NodeType.person,
    'tookPart' => t == 'event',
    'owns' => t == 'item',
    'livesIn' => t == 'location',
    _ => true,
  };
}

/// The title / franchise a note belongs to, for "same story" hints.
({String? source, String franchise}) storyOf(Vault v, Node n) {
  String fr(Node? t) => t == null
      ? ''
      : (t.str('franchise').isNotEmpty ? t.str('franchise') : t.displayTitle)
            .toLowerCase();
  if (n.template?.id == 'title') return (source: n.id, franchise: fr(n));
  final src = n.data['sourceId'] as String?;
  return (source: src, franchise: fr(v.get(src)));
}

Set<String> _words(String s) => {
  for (final w
      in s.toLowerCase().replaceAll('ё', 'е').split(RegExp(r'[\s\-]+')))
    if (w.length >= 3) w,
};

/// How likely [n] is the one meant for [owner]: the same surname, the same
/// title or franchise, the same folder. Higher first; 0 = nothing in common.
int suggestScore(Vault v, Node owner, Node n) {
  var s = 0;
  if (_words(owner.displayTitle)
      .intersection(_words(n.displayTitle))
      .isNotEmpty) {
    s += 4;
  }
  final a = storyOf(v, owner), b = storyOf(v, n);
  if (a.source != null && a.source == b.source) {
    s += 3;
  } else if (a.franchise.isNotEmpty && a.franchise == b.franchise) {
    s += 2;
  }
  if (owner.parentId == n.parentId) s += 2;
  if (owner.template?.id == n.template?.id) s += 1;
  return s;
}
