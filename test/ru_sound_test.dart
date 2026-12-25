import 'package:flutter_test/flutter_test.dart';
import 'package:notty/services/voice_engine.dart';

void main() {
  test('«г» becomes «в» in the set words, others untouched', () {
    expect(ruSound('Я ждал того дня'), 'Я ждал тово дня');
    expect(ruSound('его дом'), 'ево дом');
    expect(ruSound('ничего нет'), 'ничево нет');
    // Sentence start keeps the capital.
    expect(ruSound('Сегодня тепло'), 'Севодня тепло');
    // Ordinary «г» words stay as they are.
    expect(
      ruSound('у него много сил, строго и дорого'),
      'у нево много сил, строго и дорого',
    );
    // Punctuation around a word is not eaten.
    expect(ruSound('(всего),'), '(всево),');
  });
}
