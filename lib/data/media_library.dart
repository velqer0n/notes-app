import 'ages.dart';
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

  /// Stands before the others.
  bool pinned;

  /// Gathers itself: the photos these are marked on ([MediaLibrary.who]) —
  /// any of them, or all at once with [whoAll].
  List<String> who;
  bool whoAll;

  /// Taken out of such an album by hand, and put into it by hand.
  final Set<String> out, own;

  MediaAlbum({
    required this.id,
    required this.name,
    this.kind = 'album',
    List<MediaRef>? items,
    this.cover,
    this.lock,
    this.pinned = false,
    DateTime? createdAt,
    List<String>? who,
    this.whoAll = false,
    Set<String>? out,
    Set<String>? own,
  }) : items = items ?? [],
       who = who ?? [],
       out = out ?? {},
       own = own ?? {},
       createdAt = createdAt ?? DateTime.now();

  bool get isPlaylist => kind == 'playlist';
  bool get isLocked => lock != null;
  bool get gathers => who.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'items': [for (final r in items) r.toJson()],
    if (cover != null) 'cover': cover,
    if (lock != null) 'lock': lock,
    if (pinned) 'pinned': true,
    if (who.isNotEmpty) 'who': who,
    if (whoAll) 'whoAll': true,
    if (out.isNotEmpty) 'out': out.toList(),
    if (own.isNotEmpty) 'own': own.toList(),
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
    pinned: j['pinned'] == true,
    who: [...((j['who'] as List?) ?? const []).whereType<String>()],
    whoAll: j['whoAll'] == true,
    out: {...((j['out'] as List?) ?? const []).whereType<String>()},
    own: {...((j['own'] as List?) ?? const []).whereType<String>()},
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

/// One drawing in its variants, first the one that stands for all; of a
/// picture without variants — only itself, when it is in a scene.
class PictureFrame {
  final String id;
  List<String> files;

  /// Frames of one story go together ([MediaLibrary.scenes]).
  String? scene;
  PictureFrame(this.id, this.files, {this.scene});

  Map<String, dynamic> toJson() => {
    'id': id,
    'f': files,
    if (scene != null) 's': scene,
  };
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

  /// A small fingerprint of each picture, for «Похожие» (made once).
  final Map<String, int> hashes;

  /// Variants of drawings, by files: the same in every album and note.
  final List<PictureFrame> frames;

  /// Names of the scenes, in their order.
  final Map<String, String> scenes;

  /// Said to be variants of nothing: not offered again.
  final Set<String> alone;

  PictureFrame? frameOf(String file) =>
      frames.where((f) => f.files.contains(file)).firstOrNull;

  /// These are variants of one drawing from now on.
  PictureFrame joinFrame(List<String> files) {
    final at = frames.indexWhere((f) => f.files.any(files.contains));
    final old = at < 0 ? null : frames[at];
    final f = PictureFrame(
      newId(),
      {...files}.toList(),
      scene: [for (final x in files) ?frameOf(x)?.scene].firstOrNull,
    );
    alone.removeAll(files);
    for (final o in frames) {
      o.files.removeWhere(files.contains);
    }
    // Where it stood; the emptied one goes with [_tidyFrames].
    old == null ? frames.add(f) : frames.insert(frames.indexOf(old), f);
    _tidyFrames();
    return f;
  }

  /// Each of these is a drawing of its own.
  void partFrame(Iterable<String> files) {
    for (final x in files.toList()) {
      final f = frameOf(x);
      alone.add(x);
      if (f == null || f.files.length == 1) continue;
      f.files.remove(x);
      // Still of the same story.
      if (f.scene != null) {
        frames.insert(
          frames.indexOf(f) + 1,
          PictureFrame(newId(), [x], scene: f.scene),
        );
      }
    }
    _tidyFrames();
  }

  /// The drawings with these files go into [scene], null = into none.
  void putInScene(Iterable<String> files, String? scene) {
    for (final x in files.toList()) {
      final f = frameOf(x);
      if (f != null) {
        f.scene = scene;
      } else if (scene != null) {
        frames.add(PictureFrame(newId(), [x], scene: scene));
      }
    }
    _tidyFrames();
  }

  /// [to] is [from] saved anew: a variant next to it.
  void copyFrame(String from, String to) {
    final f = frameOf(from);
    if (f == null || frameOf(to) != null) return;
    f.files.insert(f.files.indexOf(from) + 1, to);
  }

  /// The variant that stands for the drawing.
  void firstOfFrame(String file) {
    final f = frameOf(file);
    f?.files = [file, ...f.files.where((x) => x != file)];
  }

  /// The drawings in their order within a scene.
  List<PictureFrame> ofScene(String scene) => [
    for (final f in frames)
      if (f.scene == scene) f,
  ];

  /// [order]: drawings of one scene, as they are to go.
  void orderScene(List<PictureFrame> order) {
    if (order.isEmpty) return;
    final at = [
      for (final (i, f) in frames.indexed)
        if (order.contains(f)) i,
    ];
    for (final (n, i) in at.indexed) {
      frames[i] = order[n];
    }
  }

  /// What of the frames concerns [files], to go along with a note.
  List<Map<String, dynamic>> framesToSend(Set<String> files) => [
    for (final f in frames)
      if ([
            for (final x in f.files)
              if (files.contains(x)) x,
          ]
          case final l when l.length > 1 || l.isNotEmpty && f.scene != null)
        {'f': l, 's': ?f.scene, 'name': ?scenes[f.scene]},
  ];

  /// Frames that came with a note; [ids]: what its files are called here.
  /// What is parted here already stays as it is.
  bool takeFrames(Object? sent, String? Function(String id) ids) {
    final news = <String, String>{};
    var any = false;
    for (final j in sent is List ? sent : const []) {
      if (j is! Map || j['f'] is! List) continue;
      final l = {for (final x in j['f'] as List) ?ids('$x')}
          .where((x) => frameOf(x) == null)
          .toList();
      final was = j['s'], name = j['name'];
      String? scene;
      if (was is String && name is String && l.isNotEmpty) {
        scene = news[was] ??= newId();
        scenes[scene] = name;
      }
      if (l.length < 2 && scene == null || l.isEmpty) continue;
      frames.add(PictureFrame(newId(), l, scene: scene));
      any = true;
    }
    return any;
  }

  void forgetFrames(Iterable<String> files) {
    if (frames.isEmpty && alone.isEmpty) return;
    final gone = files.toSet();
    alone.removeAll(gone);
    for (final f in frames) {
      f.files.removeWhere(gone.contains);
    }
    _tidyFrames();
  }

  void _tidyFrames() {
    frames.removeWhere(
      (f) => f.files.isEmpty || f.files.length == 1 && f.scene == null,
    );
    final live = {for (final f in frames) f.scene};
    scenes.removeWhere((k, _) => !live.contains(k));
  }

  /// Own looks of the photo editor: name and what it sets.
  final Map<String, Map<String, dynamic>> looks;

  /// Who is on a photo, by the marks of the user: file id → ids of notes
  /// (a character, a person) or of names kept in [whoNames] only.
  final Map<String, Set<String>> who;

  /// «Не он»: guesses the user said no to.
  final Map<String, Set<String>> whoNot;

  /// Names of all those marked: a note may be deleted, the marks stay.
  final Map<String, String> whoNames;

  /// Files marked with any of [ids], or with all of them.
  Set<String> marked(List<String> ids, {bool all = false}) => {
    if (ids.isNotEmpty)
      for (final e in who.entries)
        if (all ? ids.every(e.value.contains) : ids.any(e.value.contains))
          e.key,
  };

  /// Every file of [a]: those in it, and those it gathers itself.
  Set<String> filesOf(MediaAlbum a) {
    if (!a.gathers) return {for (final r in a.items) r.att};
    final m = marked(a.who, all: a.whoAll);
    return {
      for (final r in a.items)
        if (m.contains(r.att) || a.own.contains(r.att)) r.att,
      ...m,
    }.difference(a.out);
  }

  /// The same marks on [to] as on [from] (a copy of a photo).
  void copyWho(String from, String to) {
    if (who[from] case final w?) who[to] = {...w};
    if (whoNot[from] case final w?) whoNot[to] = {...w};
  }

  /// «Обычное», «16+», «18+» of files (see ages.dart), and what the user
  /// said of whole notes and folders.
  final Map<String, AgeMark> ages;
  final Map<String, Age> ageNotes;

  /// The mark a picture with this content has already: the user's before
  /// the app's.
  AgeMark? ageBySum(String sum) {
    if (sum.isEmpty) return null;
    AgeMark? found;
    for (final m in ages.values) {
      if (m.sum != sum) continue;
      if (m.by == AgeBy.own) return m;
      if (found == null || m.full && !found.full) found = m;
    }
    return found;
  }

  /// [to] is [from] saved anew. The user's word goes along; the app looks
  /// at the changed picture itself.
  void copyAge(String from, String to) {
    if (ages[from] case final m? when m.by == AgeBy.own) {
      ages[to] = m.withSum('');
    }
  }

  /// «note title · file name» of every file referred to above: when a pack
  /// is put in again its files are new, and these names find them.
  final Map<String, String> names;

  /// Every file id something here refers to.
  Set<String> get referred => {
    for (final a in albums) ...[for (final r in a.items) r.att, ?a.cover],
    ...favorites,
    ...resume.keys,
    ...marks.keys,
    ...hidden,
    ...who.keys,
    for (final e in ages.entries)
      if (e.value.by == AgeBy.own) e.key,
  };

  /// Moves everything from old file ids to new ones ([to]: old → (note,
  /// file)).
  void moveTo(Map<String, (String, String)> to) {
    if (to.isEmpty) return;
    for (final a in albums) {
      a.items = [
        for (final r in a.items)
          if (to[r.att] case (final n, final f)) MediaRef(n, f) else r,
      ];
      if (to[a.cover] case (_, final f)) a.cover = f;
      for (final s in [a.out, a.own]) {
        final l = [for (final x in s) to[x]?.$2 ?? x];
        s
          ..clear()
          ..addAll(l);
      }
    }
    String id(String x) => to[x]?.$2 ?? x;
    for (final m in [who, whoNot]) {
      final l = [for (final e in m.entries) (id(e.key), e.value)];
      m.clear();
      for (final (k, v) in l) {
        (m[k] ??= {}).addAll(v);
      }
    }
    final old = [for (final e in ages.entries) (id(e.key), e.value)];
    ages.clear();
    for (final (k, m) in old) {
      if (ages[k]?.by != AgeBy.own) ages[k] = m;
    }
    final taken = <String>{};
    for (final f in frames) {
      f.files = [
        for (final x in f.files)
          if (taken.add(id(x))) id(x),
      ];
    }
    _tidyFrames();
    final single = {for (final x in alone) id(x)};
    alone
      ..clear()
      ..addAll(single);
    final fav = {for (final x in favorites) id(x)};
    favorites
      ..clear()
      ..addAll(fav);
    final hid = {for (final x in hidden) id(x)};
    hidden
      ..clear()
      ..addAll(hid);
    final res = {for (final e in resume.entries) id(e.key): e.value};
    resume
      ..clear()
      ..addAll(res);
    final mk = {for (final e in marks.entries) id(e.key): e.value};
    marks
      ..clear()
      ..addAll(mk);
    for (final e in to.entries) {
      final n = names.remove(e.key);
      if (n != null) names[e.value.$2] = n;
    }
  }

  MediaLibrary({
    List<MediaAlbum>? albums,
    Set<String>? favorites,
    List<TrashedMedia>? trash,
    Map<String, int>? resume,
    Map<String, List<int>>? marks,
    Set<String>? hidden,
    Map<String, String>? names,
    Map<String, int>? hashes,
    Map<String, Map<String, dynamic>>? looks,
    Map<String, Set<String>>? who,
    Map<String, Set<String>>? whoNot,
    Map<String, String>? whoNames,
    List<PictureFrame>? frames,
    Map<String, String>? scenes,
    Set<String>? alone,
    Map<String, AgeMark>? ages,
    Map<String, Age>? ageNotes,
  }) : looks = looks ?? {},
       ages = ages ?? {},
       ageNotes = ageNotes ?? {},
       frames = frames ?? [],
       scenes = scenes ?? {},
       alone = alone ?? {},
       who = who ?? {},
       whoNot = whoNot ?? {},
       whoNames = whoNames ?? {},
       hidden = hidden ?? {},
       hashes = hashes ?? {},
       names = names ?? {},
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
    if (names.isNotEmpty) 'names': names,
    if (hashes.isNotEmpty) 'hash': hashes,
    if (looks.isNotEmpty) 'looks': looks,
    if (who.isNotEmpty) 'who': _sets(who),
    if (whoNot.isNotEmpty) 'whoNot': _sets(whoNot),
    if (whoNames.isNotEmpty) 'whoNames': whoNames,
    if (frames.isNotEmpty) 'frames': [for (final f in frames) f.toJson()],
    if (scenes.isNotEmpty) 'scenes': scenes,
    if (alone.isNotEmpty) 'alone': alone.toList(),
    if (ages.isNotEmpty)
      'ages': {for (final e in ages.entries) e.key: e.value.toJson()},
    if (ageNotes.isNotEmpty)
      'ageNotes': {for (final e in ageNotes.entries) e.key: e.value.index},
  };

  static Map<String, List<String>> _sets(Map<String, Set<String>> m) => {
    for (final e in m.entries)
      if (e.value.isNotEmpty) e.key: e.value.toList(),
  };

  static Map<String, Set<String>> _fromSets(Object? j) => {
    if (j is Map)
      for (final e in j.entries)
        if (e.value is List)
          e.key as String: {...(e.value as List).whereType<String>()},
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
    hashes: {
      for (final e in ((j['hash'] as Map?) ?? const {}).entries)
        if (e.value is int) e.key as String: e.value as int,
    },
    looks: {
      for (final e in ((j['looks'] as Map?) ?? const {}).entries)
        if (e.value is Map)
          e.key as String: (e.value as Map).cast<String, dynamic>(),
    },
    who: _fromSets(j['who']),
    whoNot: _fromSets(j['whoNot']),
    frames: [
      for (final f in (j['frames'] as List?) ?? const [])
        if (f is Map && f['id'] is String && f['f'] is List)
          PictureFrame(f['id'] as String, [
            ...(f['f'] as List).whereType<String>(),
          ], scene: f['s'] as String?),
    ],
    scenes: {
      for (final e in ((j['scenes'] as Map?) ?? const {}).entries)
        if (e.value is String) e.key as String: e.value as String,
    },
    alone: {...((j['alone'] as List?) ?? const []).whereType<String>()},
    ages: {
      for (final e in ((j['ages'] as Map?) ?? const {}).entries)
        '${e.key}': ?AgeMark.fromJson(e.value),
    },
    ageNotes: {
      for (final e in ((j['ageNotes'] as Map?) ?? const {}).entries)
        if (e.value case final int i when i >= 0 && i < Age.values.length)
          '${e.key}': Age.values[i],
    },
    whoNames: {
      for (final e in ((j['whoNames'] as Map?) ?? const {}).entries)
        if (e.value is String) e.key as String: e.value as String,
    },
    names: {
      for (final e in ((j['names'] as Map?) ?? const {}).entries)
        if (e.value is String) e.key as String: e.value as String,
    },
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
