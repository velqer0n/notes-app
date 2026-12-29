import 'models.dart';
import 'vault.dart';

/// Tags of single photos, videos and other files: one list with the tags of
/// notes, kept with the file wherever it stands.

/// All tags in sight, of notes and of files.
Set<String> knownTags(Vault v) => {
  for (final n in v.all)
    if (!v.isHidden(n)) ...[
      ...n.tags,
      for (final a in n.attachments) ...a.tags,
    ],
};

/// The tags all of [files] have.
List<String> commonTags(Iterable<Attachment> files) {
  if (files.isEmpty) return const [];
  return [
    for (final t in files.first.tags)
      if (files.every((a) => a.tags.contains(t))) t,
  ];
}

/// Whether [a] has [q] (small letters) among its tags.
bool tagFits(Attachment a, String q) =>
    a.tags.any((t) => t.toLowerCase().contains(q));

/// Puts [add] on the files [ids] and takes [drop] off, in every note they
/// stand in.
Future<void> tagFiles(
  Vault v,
  Set<String> ids, {
  Iterable<String> add = const [],
  Iterable<String> drop = const [],
}) async {
  final off = {...drop};
  for (final n in [...v.all]) {
    var hit = false;
    for (final a in n.attachments) {
      if (!ids.contains(a.id)) continue;
      final now = {...a.tags.where((t) => !off.contains(t)), ...add}.toList();
      if (now.length == a.tags.length && a.tags.toSet().containsAll(now)) {
        continue;
      }
      a.tags = now;
      hit = true;
    }
    if (hit) await v.save(n);
  }
}
