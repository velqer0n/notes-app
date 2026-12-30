import 'note_filter.dart' show NoteFilter;
import 'day_log.dart' show isSecret;
import 'models.dart';
import 'vault.dart';

/// Where to search: folders one after another and then, if [rest], all else.
/// No folders: everywhere at once.
class SearchPlaces {
  final List<String> folders;
  final bool rest;
  const SearchPlaces([this.folders = const [], this.rest = true]);

  bool get everywhere => folders.isEmpty;

  Map<String, dynamic> toJson() => {'f': folders, if (!rest) 'only': true};
  factory SearchPlaces.fromJson(Object? j) => j is Map
      ? SearchPlaces([
          for (final x in j['f'] as List? ?? const []) '$x',
        ], j['only'] != true)
      : const SearchPlaces();

  /// Folders still there; those with a password are never searched.
  SearchPlaces shown(Vault v) => SearchPlaces([
    for (final id in folders)
      if (v.get(id) case final f?
          when f.isFolder &&
              !v.isHidden(f) &&
              !isSecret(v, f) &&
              !v.isAgeOut(f))
        id,
  ], rest);

  /// [id] before the others.
  SearchPlaces first(String? id) => id == null || folders.firstOrNull == id
      ? this
      : SearchPlaces([id, ...folders.where((x) => x != id)], rest);

  /// «Автор А → Манга → всё остальное».
  String said(Vault v) => folders.isEmpty
      ? 'Везде'
      : [
          for (final id in folders)
            if (v.get(id) case final f? when !v.isAgeOut(f)) f.displayTitle,
          if (rest) 'всё остальное',
        ].join(' → ');

  /// The steps of the search, a folder each; null: all else.
  List<Node?> steps(Vault v) => [
    for (final id in folders) ?v.get(id),
    if (rest || folders.isEmpty) null,
  ];

  /// The number of the step [n] belongs to; -1: it is not searched.
  int stepOf(Vault v, Node n) {
    final up = {n.id, for (final a in v.path(n.parentId)) a.id};
    final i = folders.indexWhere(up.contains);
    return i >= 0
        ? i
        : rest || folders.isEmpty
        ? folders.length
        : -1;
  }
}

/// A search kept to be made with one tap.
class SavedSearch {
  final String name, query;
  final List<String> marks;
  final SearchPlaces places;
  final NoteFilter? filter;
  const SavedSearch(
    this.name,
    this.query, {
    this.marks = const [],
    this.places = const SearchPlaces(),
    this.filter,
  });

  Map<String, dynamic> toJson() => {
    'n': name,
    'q': query,
    if (marks.isNotEmpty) 'm': marks,
    if (!places.everywhere) 'p': places.toJson(),
    'f': ?filter?.toJson(),
  };
  factory SavedSearch.fromJson(Map<String, dynamic> j) => SavedSearch(
    '${j['n'] ?? ''}',
    '${j['q'] ?? ''}',
    marks: [for (final m in j['m'] as List? ?? const []) '$m'],
    places: SearchPlaces.fromJson(j['p']),
    filter: j['f'] is Map ? NoteFilter.fromJson(j['f'] as Map) : null,
  );
}
