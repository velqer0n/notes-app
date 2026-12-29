/// What age a file or a note is told to be, for looking things out by it.
library;

import 'ages.dart';
import 'manga.dart';
import 'models.dart';
import 'vault.dart';

enum AgeState {
  ordinary('Обычное', ''),
  teen('16+', '16+'),
  unseen('Не проверено', ''),
  unsure('Не уверен', '?'),
  adult('18+', '18+');

  final String label;

  /// What is written on a picture; nothing on ordinary ones.
  final String badge;
  const AgeState(this.label, this.badge);

  static AgeState of(Age a) => switch (a) {
    Age.ordinary => ordinary,
    Age.teen => teen,
    Age.adult => adult,
  };
}

/// The order they are offered in.
const ageStates = [
  AgeState.ordinary,
  AgeState.teen,
  AgeState.adult,
  AgeState.unsure,
  AgeState.unseen,
];

/// The mark of the note, else of the nearest folder above it.
Age? ownAgeOf(Vault v, Node n) {
  final own = v.media.ageNotes;
  if (own.isEmpty) return null;
  if (own[n.id] case final a?) return a;
  final up = v.path(n.parentId);
  for (var i = up.length - 1; i >= 0; i--) {
    if (own[up[i].id] case final a?) return a;
  }
  return null;
}

AgeState ageStateOf(Vault v, Node n, Attachment a, {Set<String>? chapters}) {
  final m = v.media.ages[a.id];
  if (m?.by == AgeBy.own) return AgeState.of(m!.age);
  if (ownAgeOf(v, n) case final x?) return AgeState.of(x);
  if (m != null) return m.known ? AgeState.of(m.age) : AgeState.unsure;
  final c = chapters ?? {for (final c in chaptersOf(n)) c.att};
  return AgeView.asks(a, c) ? AgeState.unseen : AgeState.ordinary;
}

/// Gone with the next change of the notebook.
final _said = Expando<Map<String, AgeState>>();

/// The strictest of what is seen now in [n]; of a folder, of all under it.
AgeState noteAgeState(Vault v, Node n) {
  var kept = _said[v];
  if (kept == null) {
    final k = kept = _said[v] = {};
    v.addListener(k.clear);
  }
  return kept[n.id] ??= _strictest(v, n);
}

AgeState _strictest(Vault v, Node n) {
  if (v.media.ageNotes[n.id] case final a?) return AgeState.of(a);
  var top = AgeState.ordinary;
  void add(AgeState s) {
    if (s.index > top.index) top = s;
  }

  if (n.isFolder) {
    // What is behind a password is not told of.
    if (v.needsUnlock(n)) return AgeState.unseen;
    for (final x in v.notesUnder(n.id)) {
      if (!x.isFolder) add(noteAgeState(v, x));
      if (top == AgeState.adult) break;
    }
    return top;
  }
  final chapters = {for (final c in chaptersOf(n)) c.att};
  if (n.attachments.isEmpty && ownAgeOf(v, n) != null) {
    return AgeState.of(ownAgeOf(v, n)!);
  }
  final off = v.ages.files;
  for (final a in n.attachments) {
    if (off.contains(a.id)) continue;
    add(ageStateOf(v, n, a, chapters: chapters));
    if (top == AgeState.adult) break;
  }
  return top;
}
