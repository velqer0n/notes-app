/// Words of a video: .srt, .vtt, .ass and .ssa files.
library;

import 'dart:typed_data';

import 'models.dart';
import 'story.dart' show decodeTextFile;

String decodeSubtitles(Uint8List b) => decodeTextFile(b);

/// What is said from one moment to another.
class Cue {
  final Duration from, to;
  final String text;
  const Cue(this.from, this.to, this.text);
}

const subtitleTypes = {'srt', 'vtt', 'ass', 'ssa'};
bool looksLikeSubtitles(String name) =>
    subtitleTypes.contains(name.toLowerCase().split('.').last);

final _times = RegExp(
  r'(?:(\d{1,2}):)?(\d{1,2}):(\d{2})[,.](\d{1,3})\s*-->\s*'
  r'(?:(\d{1,2}):)?(\d{1,2}):(\d{2})[,.](\d{1,3})',
);
final _assTime = RegExp(r'(\d+):(\d{1,2}):(\d{1,2})[.:](\d{1,3})');

Duration _at(String? h, String m, String s, String f) => Duration(
  hours: int.parse(h ?? '0'),
  minutes: int.parse(m),
  seconds: int.parse(s),
  milliseconds: int.parse(f.padRight(3, '0')),
);

/// Phrases in the order of time; empty when there are none.
List<Cue> parseSubtitles(String raw) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final out = text.contains(RegExp(r'^Dialogue:', multiLine: true))
      ? _ass(text)
      : _srt(text);
  // One phrase drawn several times over (a shadow under the letters).
  final seen = <String>{};
  out.removeWhere(
    (c) =>
        !seen.add('${c.from.inMilliseconds} ${c.to.inMilliseconds} ${c.text}'),
  );
  return out..sort((a, b) => a.from.compareTo(b.from));
}

String _plain(String s) => s
    .replaceAll(RegExp(r'<[^>]*>|\{[^}]*\}'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .split('\n')
    .map((l) => l.trim())
    .where((l) => l.isNotEmpty)
    .join('\n');

List<Cue> _srt(String text) {
  final out = <Cue>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final m = _times.firstMatch(lines[i]);
    if (m == null) continue;
    final said = <String>[];
    // Up to an empty line; some files forget it before the next times.
    while (i + 1 < lines.length &&
        lines[i + 1].trim().isNotEmpty &&
        !_times.hasMatch(lines[i + 1])) {
      said.add(lines[++i]);
    }
    if (i + 1 < lines.length &&
        _times.hasMatch(lines[i + 1]) &&
        said.isNotEmpty &&
        int.tryParse(said.last.trim()) != null) {
      said.removeLast();
    }
    final words = _plain(said.join('\n'));
    if (words.isEmpty) continue;
    out.add(
      Cue(
        _at(m[1], m[2]!, m[3]!, m[4]!),
        _at(m[5], m[6]!, m[7]!, m[8]!),
        words,
      ),
    );
  }
  return out;
}

List<Cue> _ass(String text) {
  final out = <Cue>[];
  var fields = const [
    'layer', 'start', 'end', 'style', 'name', //
    'marginl', 'marginr', 'marginv', 'effect', 'text',
  ];
  var events = false;
  for (final l in text.split('\n')) {
    if (l.startsWith('[')) events = l.toLowerCase().startsWith('[events]');
    if (events && l.startsWith('Format:')) {
      fields = [
        for (final f in l.substring(7).split(',')) f.trim().toLowerCase(),
      ];
    }
    if (!l.startsWith('Dialogue:')) continue;
    final all = l.substring(9).split(',');
    if (all.length < fields.length) continue;
    String of(String name) {
      final i = fields.indexOf(name);
      return i < 0 ? '' : all[i];
    }

    final from = _assTime.firstMatch(of('start'));
    final to = _assTime.firstMatch(of('end'));
    if (from == null || to == null) continue;
    // The words are last and may hold commas themselves.
    final words = all.sublist(fields.length - 1).join(',');
    // A drawing, not words.
    if (RegExp(r'\\p[1-9]').hasMatch(words)) continue;
    final said = _plain(
      words.replaceAll(RegExp(r'\\[Nn]'), '\n').replaceAll(r'\h', ' '),
    );
    if (said.isEmpty) continue;
    out.add(
      Cue(
        _at(from[1], from[2]!, from[3]!, from[4]!),
        _at(to[1], to[2]!, to[3]!, to[4]!),
        said,
      ),
    );
  }
  return out;
}

/// What is said at [pos], [shift] later than the file says; '' = nothing.
String saidAt(List<Cue> cues, Duration pos, [Duration shift = Duration.zero]) {
  final at = pos - shift;
  return [
    for (final c in cues.takeWhile((c) => c.from <= at))
      if (at < c.to) c.text,
  ].join('\n');
}

String _base(String name) =>
    name.replaceFirst(RegExp(r'\.[^.]+$'), '').toLowerCase();

/// Subtitles lying in [n], the ones named as [video] first
/// («Серия 1.ru.srt» goes with «Серия 1.mp4»).
List<Attachment> subtitlesFor(Node n, Attachment video) {
  final base = _base(video.name);
  bool same(Attachment a) {
    final b = _base(a.name);
    return b == base || b.startsWith('$base.');
  }

  final all = [
    for (final a in n.attachments)
      if (a.kind == AttachmentKind.file && looksLikeSubtitles(a.name)) a,
  ];
  return [...all.where(same), ...all.where((a) => !same(a))];
}

/// The ones shown with [video]: chosen before, else named as it is.
Attachment? subtitlesOf(Node n, Attachment video) {
  final said = n.data['subs'];
  final id = said is Map ? said[video.id] : null;
  if (id == '') return null;
  final all = subtitlesFor(n, video);
  final chosen = all.where((a) => a.id == id).firstOrNull;
  if (chosen != null) return chosen;
  final base = _base(video.name);
  final b = all.isEmpty ? null : _base(all.first.name);
  return b == base || (b?.startsWith('$base.') ?? false) ? all.first : null;
}

/// Remembers the choice; '' = none are to be shown.
void chooseSubtitles(Node n, Attachment video, String id) {
  final said = n.data['subs'];
  n.data['subs'] = {if (said is Map) ...said, video.id: id};
}

/// «Серия 1.mp4» in Russian → «Серия 1.ru.srt».
String subtitlesName(String video, String lang) =>
    '${video.replaceFirst(RegExp(r'\.[^.]+$'), '')}.$lang.srt';

/// A long phrase in two lines, broken near the middle.
String inTwoLines(String s, {int most = 42}) {
  if (s.length <= most) return s;
  var best = -1;
  for (var i = 0; i < s.length; i++) {
    if (s[i] == ' ' &&
        (best < 0 || (i - s.length / 2).abs() < (best - s.length / 2).abs())) {
      best = i;
    }
  }
  return best < 0 ? s : '${s.substring(0, best)}\n${s.substring(best + 1)}';
}

/// [cues] as an .srt file.
String writeSrt(List<Cue> cues) {
  String at(Duration d) {
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:'
        '${two(d.inSeconds % 60)},${'${d.inMilliseconds % 1000}'.padLeft(3, '0')}';
  }

  return [
    for (final (i, c) in cues.indexed)
      '${i + 1}\n${at(c.from)} --> ${at(c.to)}\n${c.text}\n',
  ].join('\n');
}
