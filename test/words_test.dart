import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/phrases.dart';
import 'package:notty/data/word_book.dart';
import 'package:notty/ui/words/word_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the dictionary', () {
    late WordBook b;
    setUpAll(
      () => b = WordBook(
        Uint8List.fromList(
          gzip.decode(File('assets/dict/en.txt.gz').readAsBytesSync()),
        ),
      ),
    );

    test('a word, its forms, and what is not there', () {
      final c = b.find('House')!;
      expect(c.word, 'house');
      expect(c.brief, contains('дом'));
      expect(c.kinds.first.senses, isNotEmpty);
      for (final (form, word) in const [
        ('houses', 'house'),
        ('went', 'go'),
        ('going', 'go'),
        ('tried', 'try'),
        ('stopped', 'stop'),
        ('called', 'call'),
        ('bigger', 'big'),
        ('children', 'child'),
        ("dog's", 'dog'),
      ]) {
        final f = b.find(form);
        expect(f?.word, word, reason: form);
        expect(f?.form, form);
      }
      // It has meanings of its own, and leads to the word it is made of.
      expect(
        (b.find('running')!.word, b.find('running')!.near),
        ('running', 'run'),
      );
      for (final w in const ['these', 'whose', 'hey', 'perhaps', "can't"]) {
        expect(b.find(w)?.kinds, isNotEmpty, reason: w);
      }
      expect(b.find('qwzzk'), isNull);
      expect(b.find(''), isNull);
    });

    test('the first and the last lines are found too', () {
      final l = const LineSplitter().convert(
        utf8.decode(
          gzip.decode(File('assets/dict/en.txt.gz').readAsBytesSync()),
        ),
      );
      for (final x in [
        l.first,
        l.last,
        for (var i = 0; i < l.length; i += 997) l[i],
      ]) {
        final w = x.split('\t').first;
        expect(b.find(w), isNotNull, reason: w);
      }
    });

    test('by the Russian word the usual English one is first', () async {
      expect((await b.english('собака')).first.$1, 'dog');
      expect((await b.english('вода')).first.$1, 'water');
      expect(
        (await b.english('бежать')).map((x) => x.$1).take(4),
        contains('run'),
      );
      expect(await b.english('ъъъ'), isEmpty);
    });
  });

  test('a word under the finger', () {
    const t = "I don't know, really.";
    String at(int i) => wordAt(t, i, TextRange.empty);
    expect(at(0), 'I');
    expect(at(4), "don't");
    expect(at(12), 'know');
    expect(at(13), '');
    expect(at(16), 'really');
    expect(wordAt('', 0, TextRange.empty), '');
    expect(wordAt('我喜欢你', 1, const TextRange(start: 1, end: 3)), '喜欢');
  });

  group('phrases', () {
    const x = Phrase('1', 'dog', 'собака');

    test('remembered: asked later and later; forgotten: today again', () {
      var p = x.answered(true, 100);
      expect((p.step, p.day), (1, 101));
      p = p.answered(true, 101);
      expect((p.step, p.day), (2, 104));
      p = p.answered(true, 104);
      expect(p.known, isFalse);
      p = p.answered(true, 111);
      expect(p.known, isTrue);
      expect(p.answered(false, 120).day, 120);
      expect(p.answered(false, 120).step, 1);
      expect(Phrase.fromJson(p.toJson())!.toJson(), p.toJson());
    });

    test('a round: what is due, then some new', () {
      final s = PhraseSet([
        for (var i = 0; i < 30; i++) Phrase('n$i', 'w$i', 'с$i'),
        const Phrase('a', 'a', 'а', step: 2, day: 50),
        const Phrase('b', 'b', 'б', step: 2, day: 200),
      ]);
      final r = s.round(100);
      expect(r.first.id, 'a');
      expect(r, hasLength(11));
      expect(r.any((p) => p.id == 'b'), isFalse);
      expect(s.round(100, all: true), hasLength(32));
      expect(s.fresh([const Phrase('q', 'W1!', 'x')]), isEmpty);
    });

    test('lists as they are written', () {
      PhraseTable t(String x) => readPhrases(x);
      for (final x in const [
        'dog — собака\nto run — бежать',
        '1. dog - собака\n2. to run - бежать',
        'dog\tсобака\nto run\tбежать',
        'dog;собака\nto run;бежать',
        '"dog","собака"\n"to run","бежать"',
        '\ufeffdog = собака\r\n\r\nto run = бежать\r\n',
      ]) {
        final r = t(x);
        expect(r.rows, [
          ['dog', 'собака'],
          ['to run', 'бежать'],
        ], reason: x);
        expect(r.guess, (0, 1, -1));
      }
      // The Russian first: it is still the meaning.
      expect(t('собака — dog\nбежать — run').guess, (1, 0, -1));
      expect(t('just a text\nwith nothing in it').rows, isEmpty);
      // A dash in the phrase itself does not break it.
      expect(t('well-known — известный').rows.single.first, 'well-known');
      final three = t('#separator:tab\n#name:Дорога\ncat\t[kæt]\tкошка');
      expect(three.name, 'Дорога');
      expect(three.guess, (0, 2, 1));
    });

    test('what is shared is read back', () {
      const s = PhraseSet([x, Phrase('2', 'a\tb', 'два\nряда', note: 'как')]);
      final t = readPhrases(phrasesText(s, 'Мой'));
      expect(t.name, 'Мой');
      expect(t.rows, [
        ['dog', 'собака'],
        ['a b', 'два ряда', 'как'],
      ]);
    });

    test('a deck of Anki, long rows too', () {
      final t = readAnki(File('test/files/deck.apkg').readAsBytesSync())!;
      expect(t.rows, hasLength(60));
      expect(t.rows[3], ['word 3', 'слово 3', 'An example & so']);
      expect(t.rows[7][2].length, greaterThan(3400));
      expect(t.guess, (0, 1, 2));
      expect(
        readAnki(File('test/files/deck_new.apkg').readAsBytesSync()),
        isNull,
      );
    });

    test('the sets of the app are whole', () {
      final l = jsonDecode(File('sets/index.json').readAsStringSync()) as List;
      expect(l, isNotEmpty);
      for (final x in l.cast<Map>()) {
        final t = readPhrases(File('sets/${x['id']}.txt').readAsStringSync());
        final s = t.take(0, 1, 2, () => 'i');
        expect(s, hasLength(x['count'] as int), reason: '${x['id']}');
        expect(const PhraseSet([]).fresh(s), hasLength(s.length));
      }
    });
  });
}
