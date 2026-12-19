import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/lyrics.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('LRC, subtitles and plain text are all read', () {
    final lrc = parseLyrics('[00:05.50]Банкай\n[00:03]Сэндзюмару\n[ar:x]');
    expect([for (final l in lrc) l.text], ['Сэндзюмару', 'Банкай']);
    expect(lrc[1].at, const Duration(seconds: 5, milliseconds: 500));

    final srt = parseLyrics(
      '1\r\n00:01:02,345 --> 00:01:04,000\r\n<i>Кинсёку</i>\r\nСайгё\r\n\r\n'
      '2\r\n00:00:10,000 --> 00:00:12,000\r\nСначала это\r\n',
    );
    expect([for (final l in srt) l.text], ['Сначала это', 'Кинсёку Сайгё']);
    expect(
      srt[1].at,
      const Duration(minutes: 1, seconds: 2, milliseconds: 345),
    );

    final plain = parseLyrics('Строка один\n\n  Строка два ');
    expect([for (final l in plain) l.text], ['Строка один', 'Строка два']);
    expect(timed(plain), isFalse);
  });

  test('the line said now; kept as LRC and read back the same', () {
    final l = parseLyrics('[00:01]а\n[00:04]б\n[01:10.25]в');
    expect(lineAt(l, Duration.zero), -1);
    expect(lineAt(l, const Duration(seconds: 5)), 1);
    expect(lineAt(l, const Duration(minutes: 3)), 2);
    final back = parseLyrics(toLrc(l));
    expect([for (final x in back) x.at], [for (final x in l) x.at]);
  });

  test('the text lives next to its sound in the note', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'OST');
    final dir = await tempDir();
    final f = File('${dir.path}/s.mp3')..writeAsBytesSync([1, 2, 3]);
    final a = await v.addFileAttachment(
      n,
      f,
      kind: AttachmentKind.audio,
      name: 'Number One.mp3',
    );
    expect(await v.readLyrics(n, a), isNull);
    await v.saveLyrics(n, a, '[00:01]Банкай');
    expect(lyricsFileOf(n, a)!.name, 'Number One.lrc');
    expect(lyricsFiles(n), {lyricsFileOf(n, a)!.id});
    expect(await v.readLyrics(n, a), '[00:01]Банкай');
    // Changed in place, not a second file.
    await v.saveLyrics(n, a, 'Другой');
    expect(n.attachments, hasLength(2));
    expect(await v.readLyrics(n, a), 'Другой');
    await v.saveLyrics(n, a, '  ');
    expect(lyricsFileOf(n, a), isNull);
    expect(n.attachments, hasLength(1));
  });
}
