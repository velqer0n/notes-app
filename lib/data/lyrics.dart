import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'vault.dart';

/// One line of a sound's text: words, and when they are said (null for
/// plain text that has no times yet).
class LyricLine {
  final Duration? at;
  final String text;
  const LyricLine(this.text, [this.at]);
}

final _lrcTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _srtTime = RegExp(
  r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*\d{1,2}:\d{2}:\d{2}',
);

Duration _ms(String m, String s, String? frac) {
  var f = 0;
  if (frac != null && frac.isNotEmpty) {
    f = int.parse(frac.padRight(3, '0').substring(0, 3));
  }
  return Duration(minutes: int.parse(m), seconds: int.parse(s)) +
      Duration(milliseconds: f);
}

/// Reads a text as pasted or loaded: «[01:02.50] words» (LRC), subtitle
/// blocks with «00:01:02,500 --> …» (SRT), or plain lines.
List<LyricLine> parseLyrics(String raw) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (text.isEmpty) return const [];
  if (_srtTime.hasMatch(text)) {
    final out = <LyricLine>[];
    for (final block in text.split(RegExp(r'\n\s*\n'))) {
      final lines = block.trim().split('\n');
      final i = lines.indexWhere(_srtTime.hasMatch);
      if (i < 0) continue;
      final m = _srtTime.firstMatch(lines[i])!;
      final at = Duration(hours: int.parse(m[1]!)) + _ms(m[2]!, m[3]!, m[4]);
      final words = lines
          .skip(i + 1)
          .map((l) => l.replaceAll(RegExp(r'<[^>]+>|\{[^}]+\}'), '').trim())
          .where((l) => l.isNotEmpty)
          .join(' ');
      if (words.isNotEmpty) out.add(LyricLine(words, at));
    }
    out.sort((a, b) => a.at!.compareTo(b.at!));
    return out;
  }
  final lines = text.split('\n');
  if (lines.any(_lrcTag.hasMatch)) {
    final out = <LyricLine>[];
    for (final l in lines) {
      final tags = _lrcTag.allMatches(l).toList();
      if (tags.isEmpty) continue;
      final words = l.replaceAll(_lrcTag, '').trim();
      for (final t in tags) {
        out.add(LyricLine(words, _ms(t[1]!, t[2]!, t[3])));
      }
    }
    out.sort((a, b) => a.at!.compareTo(b.at!));
    return out;
  }
  return [
    for (final l in lines)
      if (l.trim().isNotEmpty) LyricLine(l.trim()),
  ];
}

bool timed(List<LyricLine> lines) =>
    lines.isNotEmpty && lines.every((l) => l.at != null);

/// The line said at [pos]; -1 before the first one.
int lineAt(List<LyricLine> lines, Duration pos) {
  var i = -1;
  for (var k = 0; k < lines.length; k++) {
    final at = lines[k].at;
    if (at == null || at > pos) break;
    i = k;
  }
  return i;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Kept as LRC: «[mm:ss.cc] words», one line each; plain lines as they are.
String toLrc(List<LyricLine> lines) => [
  for (final l in lines)
    l.at == null
        ? l.text
        : '[${_two(l.at!.inMinutes)}:${_two(l.at!.inSeconds % 60)}'
              '.${_two(l.at!.inMilliseconds % 1000 ~/ 10)}] ${l.text}',
].join('\n');

String _base(String name) => name.replaceFirst(RegExp(r'\.[^.]+$'), '');
const _textExt = ['.lrc', '.srt', '.txt'];

/// The text file that goes with [audio] in its note: the same name with
/// .lrc, .srt or .txt.
Attachment? lyricsFileOf(Node n, Attachment audio) {
  final base = _base(audio.name).toLowerCase();
  for (final ext in _textExt) {
    for (final a in n.attachments) {
      if (a.kind == AttachmentKind.file &&
          a.name.toLowerCase() == '$base$ext') {
        return a;
      }
    }
  }
  return null;
}

/// Text files of a note that belong to one of its sounds: shown with the
/// sound, not as files of their own.
Set<String> lyricsFiles(Node n) => {
  for (final a in n.attachments)
    if (a.kind == AttachmentKind.audio) ?lyricsFileOf(n, a)?.id,
};

extension LyricsVault on Vault {
  Future<String?> readLyrics(Node n, Attachment audio) async {
    final f = lyricsFileOf(n, audio);
    if (f == null) return null;
    try {
      return utf8.decode(await readAttachment(f.id), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// Keeps [text] next to the sound (empty: takes it away).
  Future<void> saveLyrics(Node n, Attachment audio, String text) async {
    final old = lyricsFileOf(n, audio);
    if (text.trim().isEmpty) {
      if (old != null) await removeAttachment(n, old.id);
      return;
    }
    final dir = await Directory.systemTemp.createTemp('notty_text');
    try {
      final f = File('${dir.path}/t.lrc')..writeAsStringSync(text);
      final name = '${_base(audio.name)}.lrc';
      if (old != null) {
        await replaceAttachmentFile(n, old.id, f, name: name);
      } else {
        await addFileAttachment(n, f, kind: AttachmentKind.file, name: name);
      }
    } finally {
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  }
}
