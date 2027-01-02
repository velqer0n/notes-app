import 'marks.dart';

import 'package:uuid/uuid.dart';

import 'templates.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

enum NodeType { folder, note, checklist, account, person }

NodeType _typeFromName(String s) =>
    NodeType.values.firstWhere((t) => t.name == s, orElse: () => NodeType.note);

// video is last: older app versions read an unknown kind as a file.
enum AttachmentKind { image, audio, file, link, noteLink, video }

/// A photo, clip, sound, file or link of a note. The same attachment (same
/// [id]) may stand in several notes: its file is kept once and goes only
/// with the last of them.
class Attachment {
  final String id;
  final AttachmentKind kind;
  String name;
  final int size;
  final String? url;
  final String? targetId;
  final DateTime createdAt;

  /// When the photo was taken or the file made, long before it came here;
  /// null: not known.
  DateTime? madeAt;

  /// Fingerprint of the content, for files that came with a pack: a newer
  /// pack finds the ones already here by it.
  final String? sha;

  /// The file as it was before the editor changed it, kept next to it (its
  /// blob id), and what [name], [size] it had.
  final String? orig;
  final String? origName;
  final int? origSize;

  /// The [sha] the file had before it was edited: a newer pack knows by it
  /// not to bring the old one back.
  final String? was;

  /// Which frame of a video stands for it, in milliseconds.
  int? still;

  /// The user's own words about it, '' when there are none.
  String caption;

  /// Its own tags, one list with those of notes.
  List<String> tags;

  bool get edited => orig != null || was != null;

  Attachment({
    required this.id,
    required this.kind,
    required this.name,
    this.size = 0,
    this.url,
    this.targetId,
    this.sha,
    this.orig,
    this.origName,
    this.origSize,
    this.was,
    this.still,
    this.caption = '',
    this.madeAt,
    List<String>? tags,
    DateTime? createdAt,
  }) : tags = tags ?? [],
       createdAt = createdAt ?? DateTime.now();

  /// True when the attachment owns an encrypted blob on disk.
  bool get hasBlob =>
      kind == AttachmentKind.image ||
      kind == AttachmentKind.audio ||
      kind == AttachmentKind.video ||
      kind == AttachmentKind.file;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'size': size,
    if (url != null) 'url': url,
    if (targetId != null) 'targetId': targetId,
    if (sha != null) 'sha': sha,
    if (orig != null) 'orig': orig,
    if (origName != null) 'origName': origName,
    if (origSize != null) 'origSize': origSize,
    if (was != null) 'was': was,
    if (still != null) 'still': still,
    if (caption.isNotEmpty) 'caption': caption,
    if (tags.isNotEmpty) 'tags': tags,
    'createdAt': createdAt.millisecondsSinceEpoch,
    if (madeAt != null) 'madeAt': madeAt!.millisecondsSinceEpoch,
  };

  factory Attachment.fromJson(Map<String, dynamic> j) => Attachment(
    id: j['id'] as String,
    kind: AttachmentKind.values.firstWhere(
      (k) => k.name == j['kind'],
      orElse: () => AttachmentKind.file,
    ),
    name: (j['name'] as String?) ?? '',
    size: (j['size'] as int?) ?? 0,
    url: j['url'] as String?,
    targetId: j['targetId'] as String?,
    sha: j['sha'] as String?,
    orig: j['orig'] as String?,
    origName: j['origName'] as String?,
    origSize: (j['origSize'] as num?)?.toInt(),
    was: j['was'] as String?,
    still: (j['still'] as num?)?.toInt(),
    caption: (j['caption'] as String?) ?? '',
    tags: [...((j['tags'] as List?) ?? const []).whereType<String>()],
    madeAt: switch (j['madeAt']) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      _ => null,
    },
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (j['createdAt'] as int?) ?? 0,
    ),
  );
}

/// One item of the tree: a folder or any kind of note.
class Node {
  final String id;
  final NodeType type;
  String? parentId;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  bool starred;
  bool pinned;
  DateTime? deletedAt;
  List<String> tags;
  Map<String, dynamic> data;
  List<Attachment> attachments;

  Node({
    required this.id,
    required this.type,
    this.parentId,
    this.title = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    this.starred = false,
    this.pinned = false,
    this.deletedAt,
    List<String>? tags,
    Map<String, dynamic>? data,
    List<Attachment>? attachments,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now(),
       tags = tags ?? [],
       data = data ?? {},
       attachments = attachments ?? [];

  bool get isFolder => type == NodeType.folder;
  bool get isTrashed => deletedAt != null;

  // ---- folder ----
  int? get color => data['color'] as int?;
  String? get emblem => data['emblem'] as String?;
  Map<String, dynamic>? get lock =>
      (data['lock'] as Map?)?.cast<String, dynamic>();
  bool get isLocked => lock != null;
  SortSpec get sort =>
      SortSpec.fromJson((data['sort'] as Map?)?.cast<String, dynamic>());
  set sort(SortSpec s) => data['sort'] = s.toJson();

  // ---- note ----
  String get text => (data['text'] as String?) ?? '';
  set text(String v) => data['text'] = v;

  /// 0 = no rating, otherwise 1..10.
  int get rating => shownRating.clamp(0, 10);

  /// The same, where 11 may stand: better than any 10. Shown, sorted and
  /// searched by it; every average takes it for 10.
  int get shownRating => ((data['rating'] as num?) ?? 0).toInt().clamp(0, 11);

  // ---- checklist ----
  List<ChecklistItem> get items => ((data['items'] as List?) ?? [])
      .map((e) => ChecklistItem.fromJson((e as Map).cast<String, dynamic>()))
      .toList();
  set items(List<ChecklistItem> v) =>
      data['items'] = v.map((e) => e.toJson()).toList();

  // ---- person ----
  List<TimelineEntry> get entries => ((data['entries'] as List?) ?? [])
      .map((e) => TimelineEntry.fromJson((e as Map).cast<String, dynamic>()))
      .toList();
  set entries(List<TimelineEntry> v) =>
      data['entries'] = v.map((e) => e.toJson()).toList();

  // ---- account ----
  List<ExtraField> get extraFields => ((data['extra'] as List?) ?? [])
      .map((e) => ExtraField.fromJson((e as Map).cast<String, dynamic>()))
      .toList();
  set extraFields(List<ExtraField> v) =>
      data['extra'] = v.map((e) => e.toJson()).toList();

  /// Further logins in the same account note.
  List<SubAccount> get subAccounts => ((data['accounts'] as List?) ?? [])
      .whereType<Map>()
      .map((e) => SubAccount.fromJson(e.cast<String, dynamic>()))
      .toList();
  set subAccounts(List<SubAccount> v) {
    if (v.isEmpty) {
      data.remove('accounts');
    } else {
      data['accounts'] = v.map((e) => e.toJson()).toList();
    }
  }

  /// Photos shown at the top of the note (ids of image attachments). The
  /// first one is the main photo, also used as the note's icon
  /// (`photoId`). Older notes only had `photoId`.
  List<String> get gallery {
    final images = {
      for (final a in attachments)
        if (a.kind == AttachmentKind.image) a.id,
    };
    final raw = data['gallery'] as List?;
    final ids = raw == null
        ? [if (data['photoId'] is String) data['photoId'] as String]
        : raw.whereType<String>().toList();
    return ids.where(images.contains).toList();
  }

  set gallery(List<String> ids) {
    if (ids.isEmpty) {
      data.remove('gallery');
      data.remove('photoId');
    } else {
      data['gallery'] = List.of(ids);
      data['photoId'] = ids.first;
    }
  }

  /// A field as text; numbers written by older or imported notes too.
  String str(String key) => switch (data[key]) {
    null => '',
    final String s => s,
    final List _ || final Map _ => '',
    final x => '$x',
  };

  // ---- sections (any note: "Характер", "История", "Способности"…) ----
  List<Section> get sections => ((data['sections'] as List?) ?? [])
      .whereType<Map>()
      .map((e) => Section.fromJson(e.cast<String, dynamic>()))
      .toList();
  set sections(List<Section> v) {
    if (v.isEmpty) {
      data.remove('sections');
    } else {
      data['sections'] = v.map((e) => e.toJson()).toList();
    }
  }

  /// Blocks standing right under the text of the note, with no heading.
  Section? get flow => sections.where((s) => s.isFlow).firstOrNull;
  set flow(Section? s) =>
      sections = [if (s != null && s.blocks.isNotEmpty) s, ...namedSections];

  /// The sections with names; [flow] is kept when they are put back.
  List<Section> get namedSections => [
    for (final s in sections)
      if (!s.isFlow) s,
  ];
  set namedSections(List<Section> v) => sections = [?flow, ...v];

  /// Ids of other notes this one points to (links, "Откуда", places in a top).
  Set<String> get referencedIds {
    final out = <String>{};
    for (final a in attachments) {
      if (a.targetId != null) out.add(a.targetId!);
    }
    final src = data['sourceId'];
    if (src is String) out.add(src);
    final part = data['partOf'];
    if (part is String) out.add(part);
    void scan(Object? list) {
      if (list is! List) return;
      for (final e in list) {
        if (e is Map && e['targetId'] is String) {
          out.add(e['targetId'] as String);
        }
      }
    }

    scan(data['ranking']);
    scan(data['tierPool']);
    final tiers = data['tiers'];
    if (tiers is List) {
      for (final row in tiers) {
        if (row is Map) scan(row['items']);
      }
    }
    return out;
  }

  /// Ids of notes this one has explicit relations with ("родитель", "друг"…).
  Set<String> get relationTargetIds => {
    for (final r in (data['relations'] as List?) ?? const [])
      if (r is Map && r['targetId'] is String) r['targetId'] as String,
  };

  // ---- reminder ----
  Reminder? get reminder {
    final r = data['reminder'];
    return r is Map ? Reminder.fromJson(r.cast<String, dynamic>()) : null;
  }

  set reminder(Reminder? r) {
    if (r == null) {
      data.remove('reminder');
    } else {
      data['reminder'] = r.toJson();
    }
  }

  /// Title shown on the grid; mirrors E-notty's "без заголовка".
  String get displayTitle {
    final t = title.trim();
    if (t.isNotEmpty) return t;
    if (type == NodeType.note) {
      final firstLine = readText.trim().split('\n').first.trim();
      if (firstLine.isNotEmpty) return firstLine;
    }
    if (type == NodeType.account) {
      // An untitled account is named after its site, else its login.
      final url = str('url')
          .trim()
          .replaceFirst(RegExp(r'^[a-z]+://', caseSensitive: false), '')
          .replaceFirst(RegExp(r'^www\.'), '')
          .split('/')
          .first;
      for (final v in [url, str('login').trim(), str('email').trim()]) {
        if (v.isNotEmpty) return v;
      }
      // What it holds is not told: only that it is no lost note.
      return 'Учётка без названия';
    }
    return 'без заголовка';
  }

  /// All text that a search should look at. Secrets (passwords, hidden
  /// extra fields) are deliberately left out.
  String get searchText {
    final b = StringBuffer()
      ..writeln(title)
      ..writeln(tags.join(' '));
    for (final a in attachments) {
      if (a.caption.isNotEmpty) b.writeln(a.caption);
      if (a.tags.isNotEmpty) b.writeln(a.tags.join(' '));
    }
    switch (type) {
      case NodeType.folder:
        b.writeln(text);
      case NodeType.note:
        b.writeln(readText);
        b.writeln(templateSearchText);
        // A note of photos may have an author too.
        if (data['template'] == null) b.writeln(str('author'));
        if (data['board'] case {'items': final List l}) {
          for (final x in l) {
            if (x is Map && x['t'] is String) b.writeln(x['t']);
          }
        }
        if (data['phrases'] case {'items': final List l}) {
          for (final x in l) {
            if (x is Map) b.writeln('${x['a'] ?? ''} ${x['b'] ?? ''}');
          }
        }
        for (final e in (data['profile'] as List?) ?? const []) {
          if (e is Map) b.writeln('${e['v'] ?? ''}');
        }
      case NodeType.checklist:
        for (final i in items) {
          b.writeln(i.text);
        }
      case NodeType.account:
        for (final k in const [
          'site',
          'url',
          'login',
          'email',
          'phone',
          'notes',
        ]) {
          b.writeln(str(k));
        }
        for (final f in extraFields) {
          b.writeln(f.label);
          if (!f.secret) b.writeln(f.value);
        }
        for (final a in subAccounts) {
          b
            ..writeln(a.label)
            ..writeln(a.login)
            ..writeln(a.email)
            ..writeln(a.note);
        }
      case NodeType.person:
        for (final k in const ['relation', 'phone', 'about', 'birthday']) {
          b.writeln(str(k));
        }
        for (final e in entries) {
          b.writeln(e.text);
        }
    }
    for (final s in sections) {
      b
        ..writeln(s.title)
        ..writeln(wordsOf(s));
    }
    for (final a in attachments) {
      b.writeln(a.name);
      if (a.url != null) b.writeln(a.url);
    }
    return b.toString();
  }

  Map<String, dynamic> toJson() => {
    'v': 1,
    'id': id,
    'type': type.name,
    'parentId': parentId,
    'title': title,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'starred': starred,
    'pinned': pinned,
    'deletedAt': deletedAt?.millisecondsSinceEpoch,
    'tags': tags,
    'data': data,
    'attachments': attachments.map((a) => a.toJson()).toList(),
  };

  factory Node.fromJson(Map<String, dynamic> j) => Node(
    id: j['id'] as String,
    type: _typeFromName(j['type'] as String),
    parentId: j['parentId'] as String?,
    title: (j['title'] as String?) ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(j['createdAt'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(j['updatedAt'] as int),
    starred: (j['starred'] as bool?) ?? false,
    pinned: (j['pinned'] as bool?) ?? false,
    deletedAt: j['deletedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['deletedAt'] as int),
    tags: ((j['tags'] as List?) ?? []).cast<String>().toList(),
    data: ((j['data'] as Map?) ?? {}).cast<String, dynamic>(),
    attachments: ((j['attachments'] as List?) ?? [])
        .map((e) => Attachment.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
  );

  /// Deep copy (used by "copy" and to snapshot state).
  Node clone({String? id, String? parentId}) {
    final j = toJson();
    if (id != null) j['id'] = id;
    j['parentId'] = parentId ?? this.parentId;
    return Node.fromJson(_deepCopy(j) as Map<String, dynamic>);
  }
}

Object? _deepCopy(Object? o) {
  if (o is Map) return o.map((k, v) => MapEntry(k as String, _deepCopy(v)));
  if (o is List) return o.map(_deepCopy).toList();
  return o;
}

class ChecklistItem {
  final String id;
  String text;
  bool done;
  ChecklistItem({String? id, this.text = '', this.done = false})
    : id = id ?? newId();
  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'done': done};
  factory ChecklistItem.fromJson(Map<String, dynamic> j) => ChecklistItem(
    id: j['id'] as String?,
    text: (j['text'] as String?) ?? '',
    done: (j['done'] as bool?) ?? false,
  );
}

class TimelineEntry {
  final String id;
  DateTime date;
  String text;
  TimelineEntry({String? id, required this.date, this.text = ''})
    : id = id ?? newId();
  Map<String, dynamic> toJson() => {
    'id': id,
    'date': date.millisecondsSinceEpoch,
    'text': text,
  };
  factory TimelineEntry.fromJson(Map<String, dynamic> j) => TimelineEntry(
    id: j['id'] as String?,
    date: DateTime.fromMillisecondsSinceEpoch((j['date'] as int?) ?? 0),
    text: (j['text'] as String?) ?? '',
  );
}

class ExtraField {
  String label;
  String value;
  bool secret;
  ExtraField({this.label = '', this.value = '', this.secret = false});
  Map<String, dynamic> toJson() => {
    'label': label,
    'value': value,
    'secret': secret,
  };
  factory ExtraField.fromJson(Map<String, dynamic> j) => ExtraField(
    label: (j['label'] as String?) ?? '',
    value: (j['value'] as String?) ?? '',
    secret: (j['secret'] as bool?) ?? false,
  );
}

/// One more login stored in the same account note (e.g. two Google
/// accounts, a work and a personal one).
class SubAccount {
  final String id;
  String label;
  String login;
  String email;
  String password;
  String note;
  SubAccount({
    String? id,
    this.label = '',
    this.login = '',
    this.email = '',
    this.password = '',
    this.note = '',
  }) : id = id ?? newId();

  bool get isEmpty =>
      label.isEmpty &&
      login.isEmpty &&
      email.isEmpty &&
      password.isEmpty &&
      note.isEmpty;

  /// What to call it: the label, else the login or e-mail.
  String get name => [
    label,
    login,
    email,
  ].firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');

  Map<String, dynamic> toJson() => {
    'id': id,
    if (label.isNotEmpty) 'label': label,
    if (login.isNotEmpty) 'login': login,
    if (email.isNotEmpty) 'email': email,
    if (password.isNotEmpty) 'password': password,
    if (note.isNotEmpty) 'note': note,
  };
  factory SubAccount.fromJson(Map<String, dynamic> j) => SubAccount(
    id: j['id'] as String?,
    label: (j['label'] as String?) ?? '',
    login: (j['login'] as String?) ?? '',
    email: (j['email'] as String?) ?? '',
    password: (j['password'] as String?) ?? '',
    note: (j['note'] as String?) ?? '',
  );
}

enum SortMode { name, created, updated, type, rating }

/// Which rating counts: your own stars or the criteria average.
enum ScoreKind { personal, criteria }

class SortSpec {
  final SortMode mode;
  final bool descending;

  /// Rating shown and sorted by in this folder.
  final ScoreKind score;
  const SortSpec(
    this.mode, {
    this.descending = false,
    this.score = ScoreKind.personal,
  });
  static const defaultSpec = SortSpec(SortMode.name);

  SortSpec copyWith({SortMode? mode, bool? descending, ScoreKind? score}) =>
      SortSpec(
        mode ?? this.mode,
        descending: descending ?? this.descending,
        score: score ?? this.score,
      );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'desc': descending,
    if (score != ScoreKind.personal) 'score': score.name,
  };
  factory SortSpec.fromJson(Map<String, dynamic>? j) {
    if (j == null) return defaultSpec;
    return SortSpec(
      SortMode.values.firstWhere(
        (m) => m.name == j['mode'],
        orElse: () => SortMode.name,
      ),
      descending: (j['desc'] as bool?) ?? false,
      score: ScoreKind.values.firstWhere(
        (k) => k.name == j['score'],
        orElse: () => ScoreKind.personal,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SortSpec &&
      other.mode == mode &&
      other.descending == descending &&
      other.score == score;
  @override
  int get hashCode => Object.hash(mode, descending, score);
}

/// [checks]: lines «☐ …» and «☑ …»; [table]: rows are lines, cells stand
/// between tabs; [media]: a video, a sound or a file of the note.
enum BlockKind { text, image, toggle, checks, table, quote, line, media }

/// One piece of a section: a paragraph, a photo (with its width as a part
/// of the line and a caption), or a folded part with a title.
class Block {
  final String id;
  BlockKind kind;
  String text;

  /// image, media: attachment id; toggle: its title; quote: whose words;
  /// table: [plainTop] when its first row is a row like the others.
  String ref;
  static const plainTop = 'plain';

  /// image: share of the line, 0.25–1.
  double width;

  /// image: 'left' | 'center' | 'right'.
  String align;
  Block({
    String? id,
    this.kind = BlockKind.text,
    this.text = '',
    this.ref = '',
    this.width = 1,
    this.align = 'center',
  }) : id = id ?? newId();

  /// Nothing is in it yet.
  bool get isBlank => switch (kind) {
    BlockKind.image || BlockKind.media || BlockKind.line => false,
    BlockKind.checks => checkLines(text).every((c) => c.$2.trim().isEmpty),
    BlockKind.toggle => text.trim().isEmpty && ref.trim().isEmpty,
    _ => text.trim().isEmpty,
  };

  /// What it says, as plain words: for the search, a story, a file.
  String get words => switch (kind) {
    BlockKind.image || BlockKind.line => '',
    BlockKind.toggle || BlockKind.quote => [
      if (kind == BlockKind.toggle) ref,
      text,
      if (kind == BlockKind.quote && ref.trim().isNotEmpty) '— $ref',
    ].where((x) => x.trim().isNotEmpty).join('\n'),
    BlockKind.table => [
      for (final r in tableRows(text))
        if (r.any((c) => c.isNotEmpty)) r.join(' | '),
    ].join('\n'),
    BlockKind.checks => isBlank ? '' : text,
    _ => text.trim().isEmpty ? '' : text,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'k': kind.name,
    if (text.isNotEmpty) 't': text,
    if (ref.isNotEmpty) 'r': ref,
    if (kind == BlockKind.image && width != 1) 'w': width,
    if (kind == BlockKind.image && align != 'center') 'a': align,
  };

  factory Block.fromJson(Map j) => Block(
    id: j['id'] as String?,
    kind: BlockKind.values.firstWhere(
      (k) => k.name == j['k'],
      orElse: () => BlockKind.text,
    ),
    text: (j['t'] as String?) ?? '',
    ref: (j['r'] as String?) ?? '',
    width: ((j['w'] as num?) ?? 1).toDouble().clamp(0.25, 1.0),
    align: (j['a'] as String?) ?? 'center',
  );
}

/// The lines of a [BlockKind.checks] block: done, and what.
List<(bool, String)> checkLines(String text) => [
  for (final l in text.split('\n'))
    if (l.startsWith('☑'))
      (true, l.substring(1).trimLeft())
    else if (l.startsWith('☐'))
      (false, l.substring(1).trimLeft())
    else if (l.trim().isNotEmpty)
      (false, l),
];
String checkText(Iterable<(bool, String)> lines) =>
    [for (final (on, t) in lines) '${on ? '☑' : '☐'} $t'].join('\n');

/// The cells of a [BlockKind.table] block, every row as long as the longest.
List<List<String>> tableRows(String text) {
  final rows = [for (final l in text.split('\n')) l.split('\t')];
  final wide = rows.fold(0, (a, r) => r.length > a ? r.length : a);
  return [
    for (final r in rows) [...r, for (var i = r.length; i < wide; i++) ''],
  ];
}

String tableText(List<List<String>> rows) =>
    [for (final r in rows) r.join('\t')].join('\n');

/// A titled block inside a note, with its own text and photos.
///
/// Old sections have just [text] and [images]; a section edited with
/// blocks keeps [blocks] too, and [text] / [images] stay in step with
/// them (search, export and photo clean-up read those).
class Section {
  final String id;
  String title;
  String text;
  List<String> images;
  List<Block>? _blocks;

  /// What else is stored with it, kept as it is (a story's parts: volume,
  /// words, own notes… see story.dart).
  final Map<String, dynamic> more;
  Section({
    String? id,
    this.title = '',
    this.text = '',
    List<String>? images,
    List<Block>? blocks,
    Map<String, dynamic>? more,
  }) : id = id ?? newId(),
       images = images ?? [],
       more = more ?? {},
       // ignore: prefer_initializing_formals
       _blocks = blocks;

  bool get hasBlocks => _blocks != null;

  /// The blocks to show: photos that are gone are skipped, photos not
  /// placed yet go to the end. An old section becomes one text block (with
  /// the section's id, so it keeps its place) and its photos.
  List<Block> get blocks {
    final out = <Block>[];
    if (_blocks == null) {
      out.add(Block(id: id, text: text));
      for (final i in images) {
        out.add(Block(kind: BlockKind.image, ref: i, width: 0.5));
      }
      return out;
    }
    final placed = <String>{};
    for (final b in _blocks!) {
      if (b.kind == BlockKind.image) {
        if (!images.contains(b.ref) || !placed.add(b.ref)) continue;
      }
      out.add(b);
    }
    for (final i in images) {
      if (!placed.contains(i)) {
        out.add(Block(kind: BlockKind.image, ref: i, width: 0.5));
      }
    }
    return out;
  }

  /// Takes [list] as the section's content; [text] and [images] follow.
  set blocks(List<Block> list) {
    _blocks = list;
    text = [for (final b in list) b.words]
        .where((x) => x.isNotEmpty)
        .join('\n\n');
    images = [
      for (final b in list)
        if (b.kind == BlockKind.image) b.ref,
    ];
  }

  /// A photo was copied under a new id (note copies).
  void remapImage(String from, String to) {
    images = [for (final i in images) i == from ? to : i];
    for (final b in _blocks ?? const <Block>[]) {
      if (b.kind == BlockKind.image && b.ref == from) b.ref = to;
    }
  }

  /// Videos, sounds and files standing among its text.
  Set<String> get mediaIds => {
    for (final b in _blocks ?? const <Block>[])
      if (b.kind == BlockKind.media) b.ref,
  };

  /// Takes out the media blocks whose files are gone.
  void dropMedia(bool Function(String id) gone) =>
      _blocks?.removeWhere((b) => b.kind == BlockKind.media && gone(b.ref));

  bool get isEmpty => _blocks == null
      ? text.trim().isEmpty && images.isEmpty
      : blocks.every((b) => b.isBlank || b.kind == BlockKind.line);

  /// The nameless one right under the text of a plain note: its blocks go on
  /// with the text (see [Node.flow]).
  bool get isFlow => more['flow'] == true;

  static const _known = {'id', 'title', 'text', 'images', 'blocks'};

  Map<String, dynamic> toJson() => {
    ...more,
    'id': id,
    'title': title,
    'text': text,
    if (images.isNotEmpty) 'images': images,
    if (_blocks != null) 'blocks': [for (final b in blocks) b.toJson()],
  };

  factory Section.fromJson(Map<String, dynamic> j) => Section(
    id: j['id'] as String?,
    title: (j['title'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
    images: ((j['images'] as List?) ?? []).whereType<String>().toList(),
    blocks: j['blocks'] is List
        ? [
            for (final b in j['blocks'] as List)
              if (b is Map) Block.fromJson(b),
          ]
        : null,
    more: {
      for (final e in j.entries)
        if (!_known.contains(e.key)) e.key: e.value,
    },
  );
}

enum Repeat { none, day, week, month, year }

/// "Remind me about this note": a moment, optionally repeating.
class Reminder {
  final DateTime at;
  final Repeat repeat;

  /// Optional text; the note's title is used when empty.
  final String text;
  const Reminder({required this.at, this.repeat = Repeat.none, this.text = ''});

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'repeat': repeat.name,
    if (text.isNotEmpty) 'text': text,
  };

  factory Reminder.fromJson(Map<String, dynamic> j) => Reminder(
    at: DateTime.fromMillisecondsSinceEpoch((j['at'] as int?) ?? 0),
    repeat: Repeat.values.firstWhere(
      (r) => r.name == j['repeat'],
      orElse: () => Repeat.none,
    ),
    text: (j['text'] as String?) ?? '',
  );

  /// The first time it fires after [now], or null when it is over.
  DateTime? nextAfter(DateTime now) {
    if (at.isAfter(now)) return at;
    switch (repeat) {
      case Repeat.none:
        return null;
      case Repeat.day:
        var d = DateTime(now.year, now.month, now.day, at.hour, at.minute);
        if (!d.isAfter(now)) {
          d = DateTime(now.year, now.month, now.day + 1, at.hour, at.minute);
        }
        return d;
      case Repeat.week:
        var d = DateTime(now.year, now.month, now.day, at.hour, at.minute);
        d = DateTime(
          d.year,
          d.month,
          d.day + ((at.weekday - d.weekday) % 7),
          at.hour,
          at.minute,
        );
        if (!d.isAfter(now)) {
          d = DateTime(d.year, d.month, d.day + 7, at.hour, at.minute);
        }
        return d;
      case Repeat.month:
        for (var i = 0; i < 14; i++) {
          final m = DateTime(now.year, now.month + i);
          final last = DateTime(m.year, m.month + 1, 0).day;
          final d = DateTime(
            m.year,
            m.month,
            at.day > last ? last : at.day,
            at.hour,
            at.minute,
          );
          if (d.isAfter(now)) return d;
        }
        return null;
      case Repeat.year:
        for (var y = now.year; y <= now.year + 1; y++) {
          final last = DateTime(y, at.month + 1, 0).day;
          final d = DateTime(
            y,
            at.month,
            at.day > last ? last : at.day,
            at.hour,
            at.minute,
          );
          if (d.isAfter(now)) return d;
        }
        return null;
    }
  }

  /// Every time it fires in [from, to).
  Iterable<DateTime> occurrences(DateTime from, DateTime to) sync* {
    var cur = nextAfter(from.subtract(const Duration(milliseconds: 1)));
    var guard = 0;
    while (cur != null && cur.isBefore(to) && guard++ < 400) {
      yield cur;
      cur = nextAfter(cur);
    }
  }
}

const repeatLabels = {
  Repeat.none: 'Один раз',
  Repeat.day: 'Каждый день',
  Repeat.week: 'Каждую неделю',
  Repeat.month: 'Каждый месяц',
  Repeat.year: 'Каждый год',
};
