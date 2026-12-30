import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/card_utils.dart';
import 'package:notty/core/image_size.dart';
import 'package:notty/core/natural_sort.dart';
import 'package:notty/data/anilist.dart';
import 'package:notty/data/book_cut.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/char_facts.dart';
import 'package:notty/data/comic_info.dart';
import 'package:notty/data/comic_name.dart';
import 'package:notty/data/episodes.dart' as ep;
import 'package:notty/data/file_date.dart';
import 'package:notty/data/lifestyle.dart';
import 'package:notty/data/lyrics.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/parts.dart' as parts;
import 'package:notty/data/plain_pixels.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/data/sayable.dart';
import 'package:notty/data/score.dart';
import 'package:notty/data/search_query.dart';
import 'package:notty/data/sections_text.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/speech_text.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/subtitles.dart';
import 'package:notty/data/table_file.dart';
import 'package:notty/data/text_diff.dart';
import 'package:notty/data/title_sources.dart';
import 'package:notty/data/translate_text.dart';
import 'package:notty/data/updates.dart';
import 'package:notty/data/web_photos.dart';

/// What reads text: whatever is written there, it neither breaks nor hangs.
final Map<String, Object? Function(String)> readers = {
  'bookCuts': bookCuts,
  'tidyText': tidyText,
  'readPage': readPage,
  'facts': factsFromText,
  'colorRu': colorRu,
  'gender': guessGender,
  'comicLanguage': comicLanguage,
  'gallery': isGalleryName,
  'comicName': comicName,
  'ranges': ep.parseRanges,
  'madeIn': madeInName,
  'time': parseTime,
  'lyrics': parseLyrics,
  'chapterNumber': chapterNumber,
  'chapterName': parseChapterName,
  'titleKey': titleKey,
  'splitSeries': splitSeries,
  'dayMonth': parseDayMonth,
  'ingredient': parseIngredient,
  'steps': parseSteps,
  'amount': parseAmount,
  'sayable': sayable,
  'pieces': sayPieces,
  'score': readScore,
  'scoreQuotes': scoreQuotes,
  'search': parseSearch,
  'headings': splitByHeadings,
  'shikiLinks': shikiLinks,
  'shikiClean': cleanShikiText,
  'shikiFix': fixShikiLeftovers,
  'shikiMentions': shikiMentions,
  'japanese': looksJapanese,
  'letters': speechLetters,
  'countWords': countWords,
  'runs': parseRuns,
  'plain': plainText,
  'partHeading': isPartHeading,
  'liftName': liftName,
  'contents': dropContents,
  'findParts': findParts,
  'squeeze': squeeze,
  'subtitles': parseSubtitles,
  'twoLines': inTwoLines,
  'html': plainHtml,
  'fic': (s) => parseFicPage(s, 'https://example.com/$s'),
  'lang': guessLang,
  'capitals': calmCapitals,
  'answer': (s) => smartAnswer(s, 5),
  'sentences': sentencesOf,
  'release': parseReleaseFeed,
  'web': isWebAddress,
  'addressIn': addressIn,
  'pageTitle': tidyPageTitle,
  'phoneAddress': phoneAddress,
  'bigger': biggerOf,
  'smaller': smallerOf,
  'photoOnPage': (s) => photoOnPage(s, 'https://example.com/a'),
  'safeName': parts.safeName,
  'pieceOf': parts.pieceOf,
  'nameKey': nameKey,
  'card': formatCardNumber,
  'mask': maskCardNumber,
  'luhn': luhnValid,
  'system': cardSystem,
  'expiry': formatExpiry,
  'expiryState': (s) => expiryState(s, DateTime(2026, 5, 5)),
  'natural': (s) => naturalCompare(s, 'a10 ${s}1'),
  'words': (s) => diffWords(s, '$s а'),
  'lines': (s) => diffLines(s, 'а\n$s'),
};

const _bits = [
  ' ', ' ', '\n', '\n\n', '\t', '\r\n', '0', '1', '12', '99', //
  '99999999999999999999999', '-', '—', '–', '.', ',', ':', ';', '/', r'\',
  '(', ')', '[', ']', '{', '}', '<', '>', '«', '»', '"', "'", '|', '#', '*',
  '**', '_', '~', '=', '+', '%', '&', '&amp;', '&#99999999;', '&#x;', '?', '!',
  '…', '@', '№', 'а', 'Глава', 'глава 5', 'Chapter 12.5', 'том 3', 'Часть',
  'сезон', 'серия', '10-20', '20-10', '1/2', '1/0', '½', '00:00:01,000',
  ' --> ', '00:99:99.999', '[99:99.99]', '32.13.2020', '2026-13-45',
  '29 февраля', '31 апреля', 'Рост: 180 см', 'Возраст', '16+', '18+', 'http://',
  'https://ex.com/a?b=%',
  '%zz',
  '<b>',
  '</b>',
  '<a href="',
  '<img src=x',
  '[b]',
  '[/b]', '[character=1 a]', '[spoiler=', 'Kano', 'Кит', 'ТОРИ', 'ё', 'é', 'İ',
  '日本',
  'かな',
  '한국',
  '🐳',
  '👨‍👩‍👧',
  '\u0000',
  '\u200b',
  '\ufeff',
  '\ud83d',
  'г',
  'кг',
  'ст. л.',
  'по вкусу',
  'tag:',
  'тег:',
  'год:',
  '>8',
  '<3',
  'x',
  'II',
  'IV',
  '1-й',
  '20 000',
  '1,5',
  '1.5.5',
  'и',
  'http',
  'www.',
  '.zip',
  '.001',
  '{"a":',
  'null',
];

String odd(Random r, int n) =>
    [for (var i = 0; i < n; i++) _bits[r.nextInt(_bits.length)]].join();

void main() {
  final bad = <String>{};
  void one(String name, Object? Function() go, String input) {
    final w = Stopwatch()..start();
    try {
      final x = go();
      if (x is Iterable) x.length;
    } catch (e, s) {
      final at = '$s'.split('\n').where((l) => l.contains('notty')).firstOrNull;
      bad.add(
        '$name: ${'$e'.split('\n').first} | $at | '
        '${jsonEncode(input.length > 80 ? input.substring(0, 80) : input)}',
      );
    }
    if (w.elapsedMilliseconds > 2500) {
      bad.add('$name: ${w.elapsedMilliseconds} ms for ${input.length}');
    }
  }

  tearDown(() {
    final l = bad.toList();
    bad.clear();
    expect(l, isEmpty, reason: l.take(40).join('\n'));
  });

  test('whatever is written, reading it does not break', () {
    final r = Random(7);
    for (final MapEntry(key: name, value: f) in readers.entries) {
      for (final s in ['', ' ', '\n', ..._bits]) {
        one(name, () => f(s), s);
      }
      final seen = bad.length;
      for (var i = 0; i < 400 && bad.length < seen + 2; i++) {
        final s = odd(r, 1 + r.nextInt(i < 300 ? 6 : 40));
        one(name, () => f(s), s);
      }
    }
  });

  test('a long text does not hang it', () {
    final r = Random(3);
    final long = {
      'odd': odd(r, 3000),
      'spaces': ' ' * 9000,
      'letters': 'а' * 9000,
      'digits': '1' * 9000,
      'lines': '\n' * 9000,
      'open': '<[(«*' * 1500,
      'dots': '. ' * 4500,
    };
    const short = {
      'comicName', 'splitSeries', 'chapterName', 'gallery', 'natural', //
      'madeIn', 'card', 'mask', 'luhn', 'system', 'expiry', 'expiryState',
      // Said by phrases of 180 signs, scored by lines.
      'sayable',
      'search',
      'web',
      'bigger',
      'smaller',
      'pageTitle',
      'letters',
      'time',
      'dayMonth', 'ingredient', 'amount', 'chapterNumber', 'ranges', 'pieceOf',
      'safeName', 'nameKey', 'phoneAddress', 'comicLanguage',
    };
    for (final MapEntry(key: name, value: f) in readers.entries) {
      for (final MapEntry(key: what, value: s) in long.entries) {
        final t = short.contains(name) ? s.substring(0, 3000) : s;
        one('$name of $what', () => f(t), t);
      }
    }
  });

  test('spoiled files are told of, not hung on', () {
    final r = Random(5);
    final heads = <List<int>>[
      [],
      [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10],
      [0xff, 0xd8, 0xff, 0xe0],
      ascii.encode('GIF89a'),
      ascii.encode('RIFF....WEBPVP8 '),
      ascii.encode('II*\u0000'),
      ascii.encode('8BPS'),
      utf8.encode('<?xml version="1.0"?><FictionBook><body><section>'),
      utf8.encode('{"title":'),
      [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1],
      [0x50, 0x4b, 3, 4],
    ];
    for (final h in heads) {
      for (var i = 0; i < 60; i++) {
        final b = Uint8List.fromList([
          ...h,
          for (var k = r.nextInt(300); k > 0; k--)
            r.nextBool() ? 0 : r.nextInt(256),
        ]);
        final s = base64.encode(b);
        one('imageSize', () => imageSize(b), s);
        one('ending', () => pictureEnding(b), s);
        one('decode', () => decodeTextFile(b), s);
        one('subtitles', () => parseSubtitles(decodeSubtitles(b)), s);
        one('comicInfo', () => readComicInfo('a.json', b), s);
        one('comicInfoXml', () => readComicInfo('ComicInfo.xml', b), s);
        for (final (name, f) in <(String, Object? Function())>[
          ('tiff', () => readTiff(b)),
          ('psd', () => readPsd(b)),
          for (final x in ['fb2', 'epub', 'mobi', 'docx', 'html', 'txt'])
            (x, () => readBook(b, name: 'a.$x')),
          ('csv', () => readTable(b, 'a.csv')),
          ('xlsx', () => readTable(b, 'a.xlsx')),
        ]) {
          one(name, () {
            try {
              return f();
            } catch (_) {
              // «Не открылось»: who asks for a file catches it all.
              return null;
            }
          }, s);
        }
      }
    }
  });
}
