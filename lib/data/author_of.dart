/// One author for all that lies in a folder named after them.
library;

import '../core/natural_sort.dart';
import 'comic_name.dart' show manyAuthors;
import 'day_log.dart' show isSecret;
import 'manga.dart';
import 'models.dart';
import 'story.dart' show isStory;
import 'vault.dart';

/// The author what comes into [folderId] gets: of the nearest folder that
/// was told to give one ('' = none).
String authorHere(Vault v, String? folderId) {
  for (final f in v.path(folderId).reversed) {
    final a = f.isFolder ? f.str('author').trim() : '';
    if (a.isNotEmpty) return a;
  }
  return '';
}

/// Folders of [author]: told to give that author, or called so; not those
/// behind a password.
List<Node> authorFolders(Vault v, String author, {int most = 2}) {
  final a = author.trim().toLowerCase();
  if (a.isEmpty || a == manyAuthors.toLowerCase()) return const [];
  final said = <Node>[], named = <Node>[];
  for (final f in v.all) {
    if (!f.isFolder || v.isHidden(f) || v.isAgeOut(f) || isSecret(v, f)) {
      continue;
    }
    if (f.str('author').trim().toLowerCase() == a) {
      said.add(f);
    } else if (f.displayTitle.trim().toLowerCase() == a) {
      named.add(f);
    }
  }
  return [...said, ...named].take(most).toList();
}

/// Books of many ([manyAuthors]) that have a story by the author of [folder]
/// and lie elsewhere: shown there, not copied.
List<Node> collectionsOf(Vault v, Node folder) {
  final names = {
    for (final s in [folder.str('author'), folder.title])
      if (titleKey(s) case final k when k.isNotEmpty) k,
  };
  if (!folder.isFolder || names.isEmpty) return const [];
  return [
    for (final n in v.all)
      if (n.data['author'] == manyAuthors &&
          !n.isFolder &&
          !n.isTrashed &&
          ((n.data['artists'] as List?) ?? const []).any(
            (x) => names.contains(titleKey('$x')),
          ) &&
          !v.isHidden(n) &&
          !v.isAgeOut(n) &&
          !isSecret(v, n) &&
          !v.path(n.parentId).any((f) => f.id == folder.id))
        n,
  ]..sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
}

enum AuthoredKind { comic, story, photos }

/// What may have an author here; null = not that kind of a note. An anime's
/// «author» is its studio: not touched.
AuthoredKind? authoredKind(Node n) {
  if (n.isFolder) return null;
  if (isStory(n)) return AuthoredKind.story;
  final template = n.data['template'];
  if (template == 'title') {
    return chaptersOf(n).isNotEmpty ||
            const {
              'Манга',
              'Манхва',
              'Комикс',
              'Ранобэ',
              'Книга',
              'Фанфик',
            }.contains(n.str('kind'))
        ? AuthoredKind.comic
        : null;
  }
  return template == null &&
          n.attachments.any((a) => a.kind == AttachmentKind.image)
      ? AuthoredKind.photos
      : null;
}

/// All such notes among [ids] and in the folders of them; what is behind a
/// lock is left out.
List<Node> authoredIn(Vault v, Iterable<String> ids) {
  final out = <String, Node>{};
  for (final id in ids) {
    final n = v.get(id);
    if (n == null) continue;
    for (final x in n.isFolder ? v.notesUnder(id) : [n]) {
      if (!v.isHidden(x) && !v.isClosed(x) && authoredKind(x) != null) {
        out[x.id] = x;
      }
    }
  }
  return out.values.toList();
}

/// Gives [author] to [notes]; returns what they had, for [putAuthorsBack].
Future<Map<String, Object?>> giveAuthor(
  Vault v,
  Iterable<Node> notes,
  String author,
) async {
  final was = <String, Object?>{};
  for (final n in notes) {
    if (n.str('author').trim() == author) continue;
    was[n.id] = n.data['author'];
    n.data['author'] = author;
    await v.save(n, touch: false);
  }
  return was;
}

Future<void> putAuthorsBack(Vault v, Map<String, Object?> was) async {
  for (final MapEntry(:key, :value) in was.entries) {
    final n = v.get(key);
    if (n == null) continue;
    value == null ? n.data.remove('author') : n.data['author'] = value;
    await v.save(n, touch: false);
  }
}
