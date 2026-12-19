import 'models.dart';

/// A photo, video or sound of a note, pointed at from an album: no copy of
/// the file is made, so an album costs no space.
class MediaRef {
  final String node;
  final String att;
  const MediaRef(this.node, this.att);

  @override
  bool operator ==(Object other) =>
      other is MediaRef && other.node == node && other.att == att;
  @override
  int get hashCode => Object.hash(node, att);

  List<String> toJson() => [node, att];
  factory MediaRef.fromJson(List<dynamic> j) =>
      MediaRef(j[0] as String, j[1] as String);
}

/// An own album (photos and videos) or playlist (sounds and videos). Its
/// order is its own: moving or shuffling here leaves the notes as they are.
class MediaAlbum {
  final String id;
  String name;

  /// 'album' or 'playlist'.
  String kind;
  List<MediaRef> items;

  /// Attachment id of the cover; the first item when null.
  String? cover;

  /// Password hash ([PasswordHash]): a hidden album, out of the common
  /// gallery until it is opened with it.
  Map<String, dynamic>? lock;
  final DateTime createdAt;

  MediaAlbum({
    required this.id,
    required this.name,
    this.kind = 'album',
    List<MediaRef>? items,
    this.cover,
    this.lock,
    DateTime? createdAt,
  }) : items = items ?? [],
       createdAt = createdAt ?? DateTime.now();

  bool get isPlaylist => kind == 'playlist';
  bool get isLocked => lock != null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'items': [for (final r in items) r.toJson()],
    if (cover != null) 'cover': cover,
    if (lock != null) 'lock': lock,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };

  factory MediaAlbum.fromJson(Map<String, dynamic> j) => MediaAlbum(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    kind: (j['kind'] as String?) ?? 'album',
    items: [
      for (final r in (j['items'] as List?) ?? const [])
        if (r is List && r.length == 2) MediaRef.fromJson(r),
    ],
    cover: j['cover'] as String?,
    lock: (j['lock'] as Map?)?.cast<String, dynamic>(),
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (j['createdAt'] as num?)?.toInt() ?? 0,
    ),
  );
}

/// A deleted photo, video or sound: its file is kept until the trash is
/// emptied or its days run out, and it goes back to its note and place.
class TrashedMedia {
  final Attachment attachment;
  final String nodeId;
  final DateTime deletedAt;

  /// Place in the note's gallery, -1 when it was not in it.
  final int galleryIndex;

  TrashedMedia({
    required this.attachment,
    required this.nodeId,
    required this.deletedAt,
    this.galleryIndex = -1,
  });

  Map<String, dynamic> toJson() => {
    'a': attachment.toJson(),
    'node': nodeId,
    'at': deletedAt.millisecondsSinceEpoch,
    'g': galleryIndex,
  };

  factory TrashedMedia.fromJson(Map<String, dynamic> j) => TrashedMedia(
    attachment: Attachment.fromJson((j['a'] as Map).cast<String, dynamic>()),
    nodeId: j['node'] as String,
    deletedAt: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
    galleryIndex: (j['g'] as num?)?.toInt() ?? -1,
  );
}

/// Albums, playlists, favourites and the media trash of a vault; kept
/// encrypted next to the notes (media.bin).
class MediaLibrary {
  final List<MediaAlbum> albums;
  final Set<String> favorites;
  final List<TrashedMedia> trash;

  /// Where a long video or sound was left, in ms: it goes on from there.
  final Map<String, int> resume;

  /// Own marks of moments in a video or sound, in ms, in order.
  final Map<String, List<int>> marks;

  /// Kept in their notes but not shown in the gallery (posters, maps).
  final Set<String> hidden;

  MediaLibrary({
    List<MediaAlbum>? albums,
    Set<String>? favorites,
    List<TrashedMedia>? trash,
    Map<String, int>? resume,
    Map<String, List<int>>? marks,
    Set<String>? hidden,
  }) : hidden = hidden ?? {},
       albums = albums ?? [],
       favorites = favorites ?? {},
       trash = trash ?? [],
       resume = resume ?? {},
       marks = marks ?? {};

  Map<String, dynamic> toJson() => {
    'albums': [for (final a in albums) a.toJson()],
    'fav': favorites.toList(),
    'trash': [for (final t in trash) t.toJson()],
    if (resume.isNotEmpty) 'resume': resume,
    if (marks.isNotEmpty) 'marks': marks,
    if (hidden.isNotEmpty) 'hide': hidden.toList(),
  };

  factory MediaLibrary.fromJson(Map<String, dynamic> j) => MediaLibrary(
    albums: [
      for (final a in (j['albums'] as List?) ?? const [])
        if (a is Map) MediaAlbum.fromJson(a.cast<String, dynamic>()),
    ],
    favorites: {...((j['fav'] as List?) ?? const []).whereType<String>()},
    trash: [
      for (final t in (j['trash'] as List?) ?? const [])
        if (t is Map) TrashedMedia.fromJson(t.cast<String, dynamic>()),
    ],
    resume: {
      for (final e in ((j['resume'] as Map?) ?? const {}).entries)
        if (e.value is int) e.key as String: e.value as int,
    },
    hidden: {...((j['hide'] as List?) ?? const []).whereType<String>()},
    marks: {
      for (final e in ((j['marks'] as Map?) ?? const {}).entries)
        if (e.value is List)
          e.key as String: [...(e.value as List).whereType<int>()],
    },
  );

  MediaAlbum? album(String id) {
    for (final a in albums) {
      if (a.id == id) return a;
    }
    return null;
  }
}
