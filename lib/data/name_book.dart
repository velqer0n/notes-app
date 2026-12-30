import 'comic_name.dart' show manyAuthors;
import 'day_log.dart';
import 'models.dart';
import 'page_words.dart';
import 'vault.dart';

/// Names and words said one way in translations: of one note, of all in a
/// folder (a series), of all by one author.

Fixes _open(Object? l) => [
  if (l is List)
    for (final x in l)
      if (x is List && x.length == 2) ('${x[0]}', '${x[1]}'),
];

/// Kept with the note or the folder [n] itself.
Fixes fixesOf(Node n) => _open(n.data['wordFixes']);

void setFixes(Node n, Fixes l) => l.isEmpty
    ? n.data.remove('wordFixes')
    : n.data['wordFixes'] = [
        for (final (a, b) in l) [a, b],
      ];

/// Who made [n], as one key each; the case does not matter.
List<String> authorsOf(Node n) => [
  for (final k in const ['author', 'artists'])
    for (final x in switch (n.data[k]) {
      final List l => l,
      null => const [],
      final o => [o],
    })
      if ('$x'.trim() case final a when a.isNotEmpty && a != manyAuthors) a,
];

Fixes authorFixes(Vault v, String author) =>
    _open(v.log.names[author.toLowerCase()]);

/// A place names are kept at: the note, a folder over it, or an author.
sealed class NamePlace {
  const NamePlace();
}

class NodeNames extends NamePlace {
  final Node node;
  const NodeNames(this.node);
}

class AuthorNames extends NamePlace {
  final String author;
  const AuthorNames(this.author);
}

/// Where names for [n] can stand, the nearest first. The author of a note
/// behind a password is not written down for others to see.
List<NamePlace> namePlaces(Vault v, Node n) => [
  NodeNames(n),
  for (final f in v.path(n.parentId).reversed) NodeNames(f),
  if (!isSecret(v, n))
    for (final a in {for (final a in authorsOf(n)) a.toLowerCase(): a}.values)
      AuthorNames(a),
];

Fixes namesAt(Vault v, NamePlace p) => switch (p) {
  NodeNames(:final node) => fixesOf(node),
  AuthorNames(:final author) => authorFixes(v, author),
};

Future<void> setNamesAt(Vault v, NamePlace p, Fixes l) async {
  switch (p) {
    case NodeNames(:final node):
      setFixes(node, l);
      await v.save(node, touch: false);
    case AuthorNames(:final author):
      v.log.names = {
        for (final e in v.log.names.entries)
          if (e.key != author.toLowerCase()) e.key: e.value,
        if (l.isNotEmpty)
          author.toLowerCase(): [
            for (final (a, b) in l) [a, b],
          ],
      };
      await v.saveLog();
  }
}

/// Everything that holds for [n]; the nearest place wins.
Fixes fixesFor(Vault v, Node n) {
  final seen = <String>{};
  return [
    for (final p in namePlaces(v, n))
      for (final (a, b) in namesAt(v, p))
        if (seen.add(a.toLowerCase())) (a, b),
  ];
}
