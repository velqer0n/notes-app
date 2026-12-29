/// «Обычное», «16+», «18+»: what the networks say of a picture is turned
/// into a mark here, and the marks into what is shown. Nothing here knows of
/// networks or screens.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'manga.dart';
import 'media_library.dart';
import 'models.dart';

enum Age {
  ordinary('Обычное'),
  teen('16+'),
  adult('18+');

  final String label;
  const Age(this.label);
}

/// Who said it: the user, the app surely, the app not surely.
enum AgeBy { own, sure, unsure }

class AgeMark {
  final Age age;
  final AgeBy by;

  /// Looked at by parts too, not only as a whole.
  final bool full;

  /// Fingerprint of the content: the same picture added again takes the mark
  /// along and is not looked at twice.
  final String sum;
  const AgeMark(this.age, this.by, {this.full = false, this.sum = ''});

  bool get known => by != AgeBy.unsure;

  /// What it counts as until the user has sorted it out.
  Age get counted => known ? age : Age.adult;

  AgeMark withSum(String s) => AgeMark(age, by, full: full, sum: s);

  List<Object> toJson() => [age.index, by.index, full ? 1 : 0, sum];

  static AgeMark? fromJson(Object? j) {
    if (j is! List || j.length < 4) return null;
    final a = j[0], b = j[1];
    if (a is! int || b is! int) return null;
    if (a < 0 || a > 2 || b < 0 || b > 2) return null;
    return AgeMark(
      Age.values[a],
      AgeBy.values[b],
      full: j[2] == 1,
      sum: '${j[3]}',
    );
  }
}

// ---------------------------------------------------------------- signs

/// Places of the signs among the numbers of `signs.onnx` (its own list of
/// tags, see models/README.md).
const _bare = [160, 48, 124, 113, 688, 1322, 168, 248, 94];
const _bound = [545, 626, 1736, 2355];
const _light = [
  63, 91, 289, 50, 60, 207, 600, 519, 544, 792, 962, 763, //
  415, 379, 509, 94, 248, 773, 400, 390, 74, 245, 394, 1047,
];
const _covered = [100, 216, 283, 3187, 1487, 5749, 4036];
const _condom = [963, 2851, 1799];
const _net = [644, 1732, 1228];
const _open = [692, 744, 384];
const _cut = [744, 848, 692, 1362, 1783, 384, 83];
const _tied = [495, 626, 545, 1450];
const _face = [344, 1191, 1334, 1450];
const _breast = [48, 124];

/// What `signs.onnx` said of a picture, only what the rules ask for.
class AgeSigns {
  final double suggestive, questionable, explicit;
  final double bare, bound, light, covered, condom, net, open, cut;
  final double cleavage, tied, gloss, face, breast;

  const AgeSigns({
    this.suggestive = 0,
    this.questionable = 0,
    this.explicit = 0,
    this.bare = 0,
    this.bound = 0,
    this.light = 0,
    this.covered = 0,
    this.condom = 0,
    this.net = 0,
    this.open = 0,
    this.cut = 0,
    this.cleavage = 0,
    this.tied = 0,
    this.gloss = 0,
    this.face = 0,
    this.breast = 0,
  });

  factory AgeSigns.of(Float32List r) {
    double top(List<int> at) => at.fold(0, (m, i) => math.max(m, r[i]));
    return AgeSigns(
      suggestive: r[1],
      questionable: r[2],
      explicit: r[3],
      bare: top(_bare),
      bound: top(_bound),
      light: top(_light),
      covered: top(_covered),
      condom: top(_condom),
      net: top(_net),
      open: top(_open),
      cut: top(_cut),
      cleavage: r[39],
      tied: top(_tied),
      gloss: r[2208],
      face: top(_face),
      breast: top(_breast),
    );
  }

  /// Something is covered over: mosaic, a bar, a smiley.
  bool get isCovered => covered > 0.3;

  /// Nothing around hints at more: then it is a face, a child, the number of
  /// a car that is covered.
  bool get calm => questionable + explicit < 0.25 && light < 0.45;

  Age get plain {
    final some = questionable + explicit > 0.25;
    if (explicit > 0.45 || bound > 0.4 && some || bare > 0.5 && some) {
      return Age.adult;
    }
    return questionable > 0.35 || light > 0.45 ? Age.teen : Age.ordinary;
  }
}

/// What the two networks for photographs said.
class PhotoSigns {
  final double nsfw;

  /// The surest of each kind of bare part, by the order of `nude.onnx`.
  final List<double> body;
  const PhotoSigns(this.nsfw, this.body);

  static const kinds = 18;
  double get bare => [2, 3, 4, 6, 14].fold(0, (m, i) => math.max(m, body[i]));
}

typedef AgeGuess = ({Age age, bool sure});

/// One look at a picture or a part of it. [rating]: ordinary, 16+, 18+ of
/// `rating.onnx`, for drawings; [photo]: for photographs.
AgeGuess ageOf(AgeSigns s, {List<double>? rating, PhotoSigns? photo}) {
  var age = s.plain;
  var sure = true;
  // Something is covered over: what is around tells why. On a photograph
  // the network for photographs has its say too.
  if (s.isCovered) {
    if (photo != null) {
      sure = s.calm && photo.nsfw < 0.2;
    } else if (s.calm) {
      sure = false;
    } else {
      age = Age.adult;
    }
  }
  if (age == Age.ordinary &&
      (s.condom > 0.35 ||
          s.net > 0.6 ||
          s.suggestive > 0.6 && s.open > 0.4 ||
          s.suggestive > 0.5 && s.cleavage > 0.6 && s.cut > 0.5)) {
    age = Age.teen;
  }
  if (photo != null) {
    final n = photo.nsfw;
    if (n > 0.6 &&
            (s.breast > 0.35 || photo.bare > 0.6 && s.questionable > 0.6) ||
        photo.body[4] > 0.45 && n > 0.5) {
      age = Age.adult;
    } else if (age == Age.ordinary) {
      if (n > 0.6 && s.questionable > 0.2 || n > 0.85) {
        age = Age.teen;
      } else if (n > 0.6) {
        sure = false;
      }
    }
  } else if (rating != null) {
    if (age == Age.ordinary && (rating[2] > 0.25 || rating[1] > 0.97)) {
      sure = false;
    }
    if (age == Age.teen && rating[2] > 0.6) sure = false;
  }
  // Latex and tape: worn plainly or not, the user tells better.
  if (s.tied > 0.3 || s.gloss > 0.35) sure = false;
  return (age: age, sure: age == Age.adult || sure);
}

/// The stricter of two looks at one picture.
AgeGuess stricter(AgeGuess a, AgeGuess b) => (
  age: Age.values[math.max(a.age.index, b.age.index)],
  sure:
      a.age == Age.adult && a.sure ||
      b.age == Age.adult && b.sure ||
      a.sure && b.sure,
);

/// The whole with its parts: two parts of 18+ settle it, a single one is
/// asked about.
AgeGuess withParts(AgeGuess whole, Iterable<AgeGuess> parts) {
  if (whole.age == Age.adult && whole.sure) return whole;
  final bad = parts.where((p) => p.age == Age.adult);
  if (bad.where((p) => p.sure).length >= 2) return (age: Age.adult, sure: true);
  return bad.isNotEmpty ? (age: whole.age, sure: false) : whole;
}

/// A part of a picture, by [AgeSigns] alone. A covered place in it is by
/// itself no 18+: it only makes one ask, and on a photograph with nothing
/// else about it not even that.
AgeGuess ageOfPart(AgeSigns s, {required bool drawing}) {
  final plain = s.plain;
  if (!s.isCovered || plain == Age.adult) return (age: plain, sure: true);
  if (drawing) return (age: Age.adult, sure: !s.calm);
  return s.calm ? (age: plain, sure: true) : (age: Age.adult, sure: false);
}

/// Frames of a video or pages of a chapter: several of 18+ make it 18+, a
/// single one is asked about; 16+ needs two as well, or most of a short one.
AgeGuess ofMany(List<AgeGuess> all) {
  int of(Age a) => all.where((g) => g.sure && g.age == a).length;
  final bad = of(Age.adult);
  if (bad >= 2 || bad == 1 && all.length == 1) {
    return (age: Age.adult, sure: true);
  }
  final light = of(Age.teen);
  final age = light >= 2 || light * 2 >= all.length && light > 0
      ? Age.teen
      : Age.ordinary;
  final asked = all.where((g) => !g.sure).length;
  // One doubtful frame in a dozen says nothing: a blur, a turn of the camera.
  return (
    age: age,
    sure: bad == 0 && asked * 6 <= all.length && all.isNotEmpty,
  );
}

// ---------------------------------------------------------------- shown

/// What is left out while not all three ages are shown.
class AgeView {
  final Set<Age> shown;

  /// Files, and notes and folders, not to be seen now.
  final Set<String> files, nodes;
  const AgeView(this.shown, this.files, this.nodes);

  static const all = AgeView({...Age.values}, {}, {});

  /// Whether the app is to look at [a]: pictures, videos and chapters.
  static bool asks(Attachment a, Set<String> chapters) =>
      a.hasBlob &&
      (a.kind == AttachmentKind.image ||
          a.kind == AttachmentKind.video ||
          chapters.contains(a.id));

  factory AgeView.of(Set<Age> shown, Iterable<Node> nodes, MediaLibrary media) {
    if (shown.length == Age.values.length) return all;
    final by = {for (final n in nodes) n.id: n};
    final own = <String, Age?>{};
    // The mark of the note, else of the nearest folder above it.
    Age? ownOf(String? id) {
      final way = <String>[];
      Age? age;
      for (var cur = id; cur != null && by[cur] != null;) {
        if (own.containsKey(cur)) {
          age = own[cur];
          break;
        }
        way.add(cur);
        age = media.ageNotes[cur];
        if (age != null || way.length > by.length) break;
        cur = by[cur]!.parentId;
      }
      for (final x in way) {
        own[x] = age;
      }
      return age;
    }

    final ages = <String, Age>{};
    final open = <String>{};
    final asked = <String, List<String>>{};
    final comics = <String, Age>{};
    for (final n in by.values) {
      if (n.isFolder) continue;
      final said = ownOf(n.id);
      final chapters = {
        for (final c in chaptersOf(n))
          if (!c.away) c.att,
      };
      Age? comic;
      if (chapters.isNotEmpty) {
        comic = Age.ordinary;
        for (final c in chapters) {
          final x = (media.ages[c]?.counted ?? Age.adult);
          if (x.index > comic!.index) comic = x;
        }
        comics[n.id] = said ?? comic!;
      }
      for (final a in n.attachments) {
        final m = media.ages[a.id];
        final checked = asks(a, chapters);
        final Age age;
        if (m != null && m.by == AgeBy.own) {
          age = m.age;
        } else if (said != null) {
          age = said;
        } else if (comic == Age.adult) {
          age = Age.adult;
        } else if (!checked) {
          age = Age.ordinary;
        } else {
          age = m?.counted ?? Age.adult;
          if (m == null || !m.known) open.add(a.id);
        }
        if (checked || m != null) (asked[n.id] ??= []).add(a.id);
        // In several notes: the strictest.
        for (final id in [a.id, ?a.orig]) {
          final was = ages[id];
          if (was == null || age.index > was.index) ages[id] = age;
        }
      }
    }
    final files = {
      for (final e in ages.entries)
        if (!shown.contains(e.value)) e.key,
    };
    final out = <String>{};
    for (final n in by.values) {
      if (n.isFolder) continue;
      final said = ownOf(n.id) ?? comics[n.id];
      final l = asked[n.id] ?? const <String>[];
      final bool seen;
      if (said != null) {
        seen = shown.contains(said);
      } else if (l.isEmpty) {
        seen = shown.contains(Age.ordinary);
      } else {
        seen =
            l.any((x) => !files.contains(x)) ||
            shown.contains(Age.ordinary) && l.any(open.contains);
      }
      if (!seen) out.add(n.id);
    }
    // A folder goes when all that is in it, however deep, goes.
    final kids = <String, List<Node>>{};
    for (final n in by.values) {
      if (n.parentId case final p? when !n.isTrashed) {
        (kids[p] ??= []).add(n);
      }
    }
    final done = <String, bool>{};
    bool gone(Node f) {
      if (done[f.id] case final d?) return d;
      done[f.id] = false; // A ring of folders ends here.
      final said = ownOf(f.id), inside = kids[f.id] ?? const <Node>[];
      final bool g;
      if (inside.isEmpty) {
        g = !shown.contains(said ?? Age.ordinary);
      } else {
        g = inside
            .map((x) => x.isFolder ? gone(x) : out.contains(x.id))
            .toList()
            .every((x) => x);
      }
      return done[f.id] = g;
    }

    for (final n in by.values) {
      if (n.isFolder && gone(n)) out.add(n.id);
    }
    return AgeView(shown, files, out);
  }
}
