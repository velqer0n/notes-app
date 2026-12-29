/// Where a book lying in a note as a file was left. It is read as a story
/// made for the time being, whose parts get new names every time: so the
/// place is kept in the note by their order.
library;

import 'dart:async';

import 'models.dart';
import 'story.dart';
import 'vault.dart';

class FilePlace {
  final int part, of;
  final Place at;
  final List<int> done;
  const FilePlace(this.part, this.of, this.at, this.done);

  static FilePlace? read(Node n, String id) {
    final m = (n.data['bookAt'] as Map?)?[id];
    if (m is! Map) return null;
    final at = Place.fromJson({'c': '', ...m});
    return at == null
        ? null
        : FilePlace(
            (m['n'] as num?)?.toInt() ?? 0,
            (m['of'] as num?)?.toInt() ?? 1,
            at,
            [
              for (final x in (m['done'] as List?) ?? const [])
                if (x is int) x,
            ],
          );
  }

  /// All of it was read.
  bool get over => done.length >= of;

  String get said => over
      ? 'прочитано'
      : of > 1
      ? 'часть ${part + 1} из $of'
      : 'читаю';
}

/// Books open now: the story made of one → the note and the file.
final _open = <String, (String, String)>{};

/// The story [guest] was made of the file [id] of [n]: it opens where the
/// file was left.
void readingFile(Node guest, Node n, String id) {
  _open[guest.id] = (n.id, id);
  final was = FilePlace.read(n, id), parts = storyParts(guest);
  if (was == null || was.part >= parts.length) return;
  for (final i in was.done) {
    if (i < parts.length) setRead(guest, parts[i].id, true);
  }
  // Read to the end: from the beginning again.
  if (was.over) return;
  setPlace(
    guest,
    Place(
      parts[was.part].id,
      was.at.index,
      into: was.at.into,
      quote: was.at.quote,
    ),
  );
}

void doneReadingFile(Node guest) => _open.remove(guest.id);

/// The reader kept its place in [guest]: the file is given it too.
void keepFilePlace(Vault v, Node guest) {
  final (note, id) = _open[guest.id] ?? ('', '');
  final n = v.get(note), at = placeOf(guest);
  if (n == null || at == null || !n.attachments.any((a) => a.id == id)) return;
  final parts = storyParts(guest), read = readParts(guest);
  final i = parts.indexWhere((s) => s.id == at.part);
  if (i < 0) return;
  n.data['bookAt'] = {
    for (final e in ((n.data['bookAt'] as Map?) ?? const {}).entries)
      // Files that are gone take their places along.
      if (n.attachments.any((a) => a.id == e.key)) e.key as String: e.value,
    id: {
      ...at.toJson()..remove('c'),
      'n': i,
      'of': parts.length,
      'done': [
        for (final (k, s) in parts.indexed)
          if (read.contains(s.id)) k,
      ],
    },
  };
  unawaited(v.save(n, touch: false));
}
