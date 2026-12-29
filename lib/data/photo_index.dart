import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../services/background_work.dart';
import '../services/drawn_net.dart';
import '../services/platform_services.dart';
import 'models.dart';
import 'photo_look.dart';
import 'vault.dart';
import 'vault_store.dart' show writeAtomic;

/// What is known of one photo.
class SeenPhoto {
  /// Which contents it was: an edited photo is looked at again.
  final String mark;
  final Grey grey;

  /// A drawing or not; null when it was not asked yet.
  final bool? drawn;
  final List<(Box, Int8List)> faces;

  /// Looked at by the «exact» network: what the two say of a face cannot be
  /// compared.
  final bool fine;
  const SeenPhoto(
    this.mark,
    this.grey,
    this.drawn,
    this.faces, {
    this.fine = false,
  });

  List<Object?> toJson() => [
    mark,
    grey.w,
    grey.h,
    base64Encode(grey.px),
    drawn == true && fine ? 2 : drawn,
    for (final (b, l) in faces)
      [b.l, b.t, b.r, b.b, base64Encode(Uint8List.sublistView(l))],
  ];

  static SeenPhoto fromJson(List<dynamic> j) => SeenPhoto(
    j[0] as String,
    Grey(base64Decode(j[3] as String), j[1] as int, j[2] as int),
    j[4] == 2 ? true : j[4] as bool?,
    [
      for (final f in j.skip(5).cast<List<dynamic>>())
        (
          Box(
            (f[0] as num).toDouble(),
            (f[1] as num).toDouble(),
            (f[2] as num).toDouble(),
            (f[3] as num).toDouble(),
          ),
          Int8List.fromList(base64Decode(f[4] as String)),
        ),
    ],
    fine: j[4] == 2,
  );
}

/// Who may be on which photo, and faces that go together with no name.
typedef Guesses = (List<(Face, String, double)>, List<List<Face>>);

/// What the photos of a notebook look like: made once a photo, kept
/// encrypted beside the notes (photos.bin). It is not in the copies — it can
/// be made again; the marks of the user are kept with the albums.
class PhotoIndex extends ChangeNotifier {
  PhotoIndex._(this.vault);
  static final _of = Expando<PhotoIndex>();
  static PhotoIndex of(Vault v) => _of[v] ??= PhotoIndex._(v);

  final Vault vault;
  Map<String, SeenPhoto> seen = {};
  Future<void>? _loaded;
  WorkTask? task;
  bool get working => task?.running ?? false;

  File get _file => File('${vault.store.root.path}/photos.bin');

  Future<void> load() => _loaded ??= () async {
    try {
      if (await _file.exists()) {
        final s = await vault.cipher.decryptString(await _file.readAsBytes());
        seen = await _readApart(s);
      }
    } catch (_) {
      // Damaged: made anew.
    }
    notifyListeners();
  }();

  /// As after a restart.
  @visibleForTesting
  void forget() {
    seen = {};
    _loaded = null;
  }

  static Map<String, SeenPhoto> _read(String s) => {
    for (final e in (jsonDecode(s) as Map).entries)
      e.key as String: SeenPhoto.fromJson(e.value as List),
  };
  // Apart from the object: a closure made in it would drag the whole
  // notebook along, which cannot go to another thread.
  static Future<Map<String, SeenPhoto>> _readApart(String s) =>
      Isolate.run(() => _read(s));
  static Future<String> _writeApart(Map<String, SeenPhoto> m) =>
      Isolate.run(() => _write(m));
  static String _write(Map<String, SeenPhoto> m) =>
      jsonEncode({for (final e in m.entries) e.key: e.value.toJson()});

  Future<void> _save() async {
    final m = {...seen};
    final s = await _writeApart(m);
    await writeAtomic(_file, await vault.cipher.encryptString(s));
  }

  static String markOf(Attachment a) => '${a.sha ?? ''}:${a.size}';

  /// Photos that can be looked at now: not those in the trash or behind a
  /// password.
  /// [where]: only of these notes.
  Map<String, Attachment> photos({bool Function(Node)? where}) {
    final off = vault.hiddenMedia;
    return {
      for (final n in vault.all)
        if (!n.isFolder &&
            !vault.isHidden(n) &&
            !vault.isBehindLock(n) &&
            (where == null || where(n)))
          for (final a in n.attachments)
            if (a.kind == AttachmentKind.image &&
                a.hasBlob &&
                !off.contains(a.id))
              a.id: a,
    };
  }

  bool _fresh(Attachment a, {required bool faces}) {
    final s = seen[a.id];
    return s != null &&
        s.mark == markOf(a) &&
        (!faces ||
            s.drawn == false ||
            (s.drawn == true && s.fine == DrawnStore.instance.fine));
  }

  /// How many photos wait to be looked at ([faces]: for characters too).
  int left({required bool faces}) =>
      photos().values.where((a) => !_fresh(a, faces: faces)).length;

  /// Faces on the photos that can be seen now.
  List<Face> faces() {
    final now = photos();
    return [
      for (final e in seen.entries)
        if (now.containsKey(e.key) && e.value.fine == DrawnStore.instance.fine)
          for (final (b, l) in e.value.faces) Face(e.key, b, l),
    ];
  }

  List<(Box, Int8List)>? _facesOf(String id) => switch (seen[id]) {
    final s? when s.fine == DrawnStore.instance.fine => s.faces,
    _ => null,
  };

  Map<String, Grey> greys() {
    final now = photos();
    return {
      for (final e in seen.entries)
        if (now.containsKey(e.key)) e.key: e.value.grey,
    };
  }

  /// The looks each marked one (and each character with a cover) is known
  /// by. A photo of several is of use once it is clear whose face is whose.
  Map<String, List<Int8List>> known() {
    final out = <String, List<Int8List>>{};
    final now = photos();
    void add(String who, Int8List l) => (out[who] ??= []).add(l);
    for (final n in vault.all) {
      if (n.data['template'] != 'character' ||
          vault.isHidden(n) ||
          vault.isBehindLock(n)) {
        continue;
      }
      // Alone on the first photos of its own note.
      for (final id in n.gallery.take(3)) {
        final f = _facesOf(id);
        if (f != null && f.length == 1 && now.containsKey(id)) {
          if (vault.media.whoNot[id]?.contains(n.id) ?? false) continue;
          final w = vault.media.who[id];
          if (w == null || w.contains(n.id)) {
            add(n.id, f.single.$2);
          }
        }
      }
    }
    final many = <(List<(Box, Int8List)>, Set<String>)>[];
    for (final e in vault.media.who.entries) {
      final f = _facesOf(e.key);
      if (f == null || f.isEmpty || !now.containsKey(e.key)) continue;
      final w = {
        for (final x in e.value)
          if (vault.whoName(x) != null) x,
      };
      if (w.length == 1 && f.length == 1) {
        add(w.single, f.single.$2);
      } else if (w.isNotEmpty) {
        many.add((f, w));
      }
    }
    final alone = {
      for (final e in out.entries) e.key: [...e.value],
    };
    for (final (f, w) in many) {
      final mine = {for (final x in w) x: ?alone[x]};
      final g = guessWho(
        [for (final (b, l) in f) Face('', b, l)],
        mine,
        gap: 0,
      );
      for (final (face, who, _) in g) {
        add(who, face.look);
      }
      // One face and one name left over: they belong together.
      final faces = [
        for (final (_, l) in f)
          if (!g.any((x) => identical(x.$1.look, l))) l,
      ];
      final names = w.difference({for (final x in g) x.$2});
      if (faces.length == 1 && names.length == 1) {
        add(names.single, faces.single);
      }
    }
    // Enough to know anyone by, from all over; more only takes time.
    return {
      for (final e in out.entries)
        e.key: e.value.length <= 12
            ? e.value
            : [for (var i = 0; i < 12; i++) e.value[i * e.value.length ~/ 12]],
    };
  }

  (Object, Future<Guesses>)? _last;

  /// Guesses for all photos, and groups of faces nobody is known by.
  Future<Guesses> guesses() async {
    await load();
    int n(Map<String, Set<String>> m) =>
        m.values.fold(0, (a, s) => a + s.length);
    final key = (
      seen.length,
      _version,
      DrawnStore.instance.fine,
      n(vault.media.who),
      n(vault.media.whoNot),
      photos().length,
      vault.media.whoNames.length,
    );
    if (_last case (final k, final f) when k == key) return f;
    final f = _guesses();
    _last = (key, f);
    return f;
  }

  int _version = 0;

  Future<Guesses> _guesses() async {
    final f = faces(), k = known();
    // A photo in a character's note is known to be of them only when marked.
    final taken = {
      for (final e in vault.media.who.entries) e.key: {...e.value},
    };
    final not = {
      for (final e in vault.media.whoNot.entries) e.key: {...e.value},
    };
    return _apart(f, k, taken, not);
  }

  static Future<Guesses> _apart(
    List<Face> f,
    Map<String, List<Int8List>> k,
    Map<String, Set<String>> taken,
    Map<String, Set<String>> not,
  ) {
    return Isolate.run(() {
      final on = <String, int>{};
      for (final x in f) {
        on[x.file] = (on[x.file] ?? 0) + 1;
      }
      final all = guessWho(f, k, not: not);
      final named = {for (final (x, _, _) in all) x};
      return (
        [
          for (final g in all)
            if (!(taken[g.$1.file]?.contains(g.$2) ?? false)) g,
        ],
        groupFaces([
          for (final x in f)
            // Everyone on the photo is marked already: nobody to ask about.
            if (!named.contains(x) &&
                (taken[x.file]?.length ?? 0) < on[x.file]!)
              x,
        ]),
      );
    });
  }

  /// Looks at the photos not seen yet, as a work that goes on while the
  /// app is used and can be stopped and gone on with.
  Future<void> run(PlatformServices s) async {
    if (working) return;
    await load();
    final store = DrawnStore.instance;
    if (store.dir == null) await store.look(s);
    final faces = store.ready;
    final want = [
      for (final a in photos().values)
        if (!_fresh(a, faces: faces)) a,
    ];
    if (want.isEmpty) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = task = work.start(s, 'Смотрю фото', onStop: () => stop = true);
    notifyListeners();
    final net = faces ? store.open() : null;
    var done = 0, bad = 0, inRow = 0;
    try {
      for (final a in want) {
        await work.turn(t);
        if (stop) break;
        work.update(
          t,
          line: '$done из ${want.length}',
          progress: done / want.length,
        );
        try {
          final p = await pixelsOf(await vault.readAttachment(a.id));
          if (p == null) throw const FormatException();
          final grey = await Isolate.run(() => Grey.of(p));
          final f = net == null ? null : await drawnFaces(net, p);
          seen[a.id] = SeenPhoto(
            markOf(a),
            grey,
            net == null ? null : f != null,
            f ?? const [],
            fine: f != null && store.fine,
          );
          inRow = 0;
        } on FormatException {
          bad++;
          // Not a picture that opens: not tried each time.
          seen[a.id] = SeenPhoto(
            markOf(a),
            Grey(Uint8List(16), 4, 4),
            false,
            const [],
          );
        } catch (_) {
          bad++;
          // The notebook was locked or the network does not start.
          if (++inRow >= 5) break;
        }
        done++;
        _version++;
        if (done % 200 == 0) await _save();
        if (done % 10 == 0) notifyListeners();
      }
      final files = {
        for (final n in vault.all)
          for (final a in n.attachments) a.id,
      };
      seen.removeWhere((id, _) => !files.contains(id));
      await _save();
      work.finish(
        t,
        failed: inRow >= 5,
        result: inRow >= 5
            ? 'Прервалось на $done из ${want.length}. Нажмите ещё раз — '
                  'продолжится с этого места'
            : stop
            ? 'Остановлено: $done из ${want.length}. Продолжится с этого места'
            : bad > 0
            ? 'Просмотрено: ${done - bad}, не открылись: $bad'
            : 'Просмотрено: $done',
      );
    } catch (_) {
      work.finish(t, failed: true, result: 'Не вышло посмотреть фото');
    } finally {
      await net?.close();
      notifyListeners();
    }
  }
}
