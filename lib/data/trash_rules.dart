/// What of the trash goes for good and when: the user's own rules, and the
/// same conditions as a filter of what is shown.
library;

import '../data/media_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../data/vault.dart';
import 'ages.dart';

/// Kinds of what can lie in the trash, as they are named.
const trashKinds = {
  'image': 'Фото',
  'video': 'Видео',
  'audio': 'Звук',
  'file': 'Файлы',
  'note': 'Заметки',
  'folder': 'Папки',
};

/// One thing in the trash: a note, a folder, or a file out of a note.
class Trashed {
  final Node? node;
  final TrashedMedia? media;
  final String kind;
  final String name;
  final int bytes;
  final DateTime at;
  const Trashed({
    this.node,
    this.media,
    required this.kind,
    required this.name,
    required this.bytes,
    required this.at,
  });

  factory Trashed.file(Vault v, TrashedMedia t) => Trashed(
    media: t,
    kind: switch (t.attachment.kind) {
      AttachmentKind.image => 'image',
      AttachmentKind.video => 'video',
      AttachmentKind.audio => 'audio',
      _ => 'file',
    },
    name: '${t.attachment.name} ${v.nameOf(t.nodeId)}',
    bytes: t.attachment.size,
    at: t.deletedAt,
  );
}

/// Deleted files that may be seen now: one of 18+ or not looked at is not
/// among them while such are left out, and one of a folder with a password
/// waits, like the notes of it, until the folder is opened.
List<TrashedMedia> trashShown(Vault v) {
  final shown = v.ages.shown;
  final all = shown.length == Age.values.length;
  return [
    for (final t in v.media.trash)
      if (v.get(t.nodeId) case final n when n == null || !v.isBehindLock(n))
        if (all ||
            shown.contains(
              v.media.ages[t.attachment.id]?.counted ??
                  (t.attachment.kind == AttachmentKind.image ||
                          t.attachment.kind == AttachmentKind.video
                      ? Age.adult
                      : Age.ordinary),
            ))
          t,
  ];
}

/// Everything in the trash. A folder weighs with all that is in it.
/// [all]: what is not shown now too, for the term that holds for it as well.
List<Trashed> trashOf(Vault v, {bool all = false}) {
  final inside = <String?, List<Node>>{};
  for (final n in v.all) {
    (inside[n.parentId] ??= []).add(n);
  }
  int weigh(Node n, Set<String> seen) {
    if (!seen.add(n.id)) return 0;
    var sum = 0;
    for (final a in n.attachments) {
      if (a.hasBlob && seen.add(a.id)) sum += a.size;
    }
    for (final c in inside[n.id] ?? const <Node>[]) {
      sum += weigh(c, seen);
    }
    return sum;
  }

  return [
    // What is left out for its age is neither shown nor purged by hand.
    for (final n in v.trashed())
      if (all || !v.isAgeOut(n))
        Trashed(
          node: n,
          kind: n.isFolder ? 'folder' : 'note',
          name: n.displayTitle,
          bytes: weigh(n, {}),
          at: n.deletedAt!,
        ),
    for (final t in all ? v.media.trash : trashShown(v)) Trashed.file(v, t),
  ];
}

/// Conditions; an empty one lets everything through.
class TrashFilter {
  Set<String> kinds;

  /// Bytes; 0 = any.
  int over, under;

  /// Lies in the trash for so many days already.
  int older;

  /// Words of the name or of the note it was in.
  String words;
  TrashFilter({
    Set<String>? kinds,
    this.over = 0,
    this.under = 0,
    this.older = 0,
    this.words = '',
  }) : kinds = kinds ?? {};

  bool get isEmpty =>
      kinds.isEmpty &&
      over == 0 &&
      under == 0 &&
      older == 0 &&
      words.trim().isEmpty;

  bool fits(Trashed t, DateTime now) {
    if (kinds.isNotEmpty && !kinds.contains(t.kind)) return false;
    if (over > 0 && t.bytes <= over) return false;
    if (under > 0 && t.bytes >= under) return false;
    if (older > 0 && now.difference(t.at) < Duration(days: older)) return false;
    final w = words.trim().toLowerCase();
    return w.isEmpty || t.name.toLowerCase().contains(w);
  }

  TrashFilter copy() => TrashFilter(
    kinds: {...kinds},
    over: over,
    under: under,
    older: older,
    words: words,
  );

  Map<String, dynamic> toJson() => {
    if (kinds.isNotEmpty) 'k': [...kinds],
    if (over > 0) 'over': over,
    if (under > 0) 'under': under,
    if (older > 0) 'older': older,
    if (words.trim().isNotEmpty) 'w': words.trim(),
  };

  factory TrashFilter.fromJson(Map j) => TrashFilter(
    kinds: {
      for (final k in (j['k'] as List?) ?? const [])
        if (trashKinds.containsKey(k)) k as String,
    },
    over: (j['over'] as num?)?.toInt() ?? 0,
    under: (j['under'] as num?)?.toInt() ?? 0,
    older: (j['older'] as num?)?.toInt() ?? 0,
    words: j['w'] as String? ?? '',
  );

  /// «Видео, Фото больше 10 МБ со словом «бой»».
  String label(String Function(int) size) => [
    kinds.isEmpty
        ? 'Всё'
        : [
            for (final MapEntry(:key, :value) in trashKinds.entries)
              if (kinds.contains(key)) value,
          ].join(', '),
    if (over > 0) 'больше ${size(over)}',
    if (under > 0) 'меньше ${size(under)}',
    if (older > 0) 'лежит дольше $older дн.',
    if (words.trim().isNotEmpty) 'со словом «${words.trim()}»',
  ].join(' ');
}

/// What fits [what] goes for good after [days]; 0 — never by itself.
class TrashRule {
  TrashFilter what;
  int days;
  bool on;
  TrashRule(this.what, this.days, {this.on = true});

  Map<String, dynamic> toJson() => {
    'f': what.toJson(),
    'd': days,
    if (!on) 'off': true,
  };
  static TrashRule? fromJson(Object? j) => j is Map && j['f'] is Map
      ? TrashRule(
          TrashFilter.fromJson(j['f'] as Map),
          (j['d'] as num?)?.toInt() ?? 0,
          on: j['off'] != true,
        )
      : null;
}

List<TrashRule> trashRules(AppSettings s) => [
  for (final r in s.trashRules) ?TrashRule.fromJson(r),
];

/// How many days [t] is kept: by the first rule it fits, else by the common
/// term. 0 — until the trash is emptied by hand.
int keepDays(Trashed t, AppSettings s, List<TrashRule> rules, DateTime now) {
  for (final r in rules) {
    if (r.on && r.what.fits(t, now)) return r.days;
  }
  return s.trashDays;
}

/// What is to go now.
List<Trashed> expired(Vault v, [AppSettings? settings]) {
  final s = settings ?? v.settings;
  final now = v.clock();
  final rules = trashRules(s);
  return [
    for (final t in trashOf(v, all: true))
      if (keepDays(t, s, rules, now) case final d when d > 0)
        if (t.at.isBefore(now.subtract(Duration(days: d)))) t,
  ];
}
