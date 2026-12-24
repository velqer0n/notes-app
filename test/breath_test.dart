import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/breath.dart';
import 'package:notty/data/speech.dart';

void main() {
  String cut(String s) =>
      breathsOf(s).map((b) => '${b.say}(${(b.gap * 100).round()})').join(' ');

  test('a breath where the sense has one', () {
    expect(cut('Мне... мало.'), 'Мне.(45) мало.(0)');
    expect(
      cut('Запомни эту рожу, шваль, я-то запомню.'),
      'Запомни эту рожу,(17) шваль,(17) я-то запомню.(0)',
    );
    expect(
      cut('Будешь прятать глаза, а я буду знать, какая ты на самом деле.'),
      'Будешь прятать глаза,(17) а я буду знать, какая ты на самом деле.(0)',
    );
    expect(cut('Да, да.'), 'Да, да.(0)');
    expect(cut('Ах!.. За что?!'), 'Ах!(35) За что?!(0)');
    expect(cut('...Думала.'), 'Думала.(0)');
    expect(cut('Да, — но не я.'), 'Да, — но не я.(0)');
    expect(cut('Глаза — в пол.'), 'Глаза,(22) в пол.(0)');
    expect(cut('Я-то...'), 'Я-то.(0)');
    expect(cut('А сбор - это место.'), 'А сбор,(22) это место.(0)');
    expect(cut('Сиди, - тихо, но зло.'), 'Сиди, - тихо,(17) но зло.(0)');
    expect(cut('?!'), '');
  });

  test('the stress by the dictionary', () {
    final all = Ordinary(
      Uint8List.fromList(
        gzip.decode(File('assets/say/words.txt.gz').readAsBytesSync()),
      ),
    );
    expect(all.thing('сначала'), isFalse);
    expect(all.thing('зад'), isTrue);
    expect(all.thing('гульнур'), isNull);
    expect(all.thing('яяяя'), isNull);
    expect(
      stressed('Будешь вежливая, сначала замок, ёлка и Гульнур.', all),
      'Бу́дешь ве́жливая, снача́ла замок, ёлка и Гульнур.',
    );
    expect(stressed('за́мок ве́жливая', all), 'за́мок ве́жливая');
  });
}
