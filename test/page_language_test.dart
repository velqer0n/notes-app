import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/page_text.dart';
import 'package:notty/services/text_eyes.dart';

/// What the two networks really say of such lines (the first is surer of
/// itself even where it is wrong).
void main() {
  const box = LineBox([0, 0, 100, 0, 100, 20, 0, 20]);
  List<TextLine> ru(Map<String, double> l) => [
    for (final e in l.entries) TextLine(box, e.key, e.value),
  ];

  test('Russian in a drawn hand is not read as Latin', () {
    expect(
      inRussian([
        'ATA,PA36E-',
        'KANACb.',
        'HA CTON!',
      ], ru({'АГА РАЗБЕ-': 0.92, 'ЖАЛАСЬ': 0.76, 'НА СТОЛ!': 0.73})),
      isTrue,
    );
    expect(inRussian(['ΦUrYPbI'], ru({'ФИГУРЫ': 0.81})), isTrue);
  });

  test('English, Japanese and Chinese stay what they are', () {
    expect(
      inRussian([
        'WHAT ARE YOU DOING HERE?',
      ], ru({'WHAT ARE YOU DOING HERE?': 1})),
      isFalse,
    );
    // A stroke or two taken for a letter.
    expect(
      inRussian([
        'RUN AWAY FROM THERE, BRO',
      ], ru({'RUN AWAУ FЯOM THEЯE, BRO': 0.8})),
      isFalse,
    );
    expect(inRussian(['何をしているんだ'], ru({'': 0})), isFalse);
    expect(inRussian(['何をしているんだ'], ru({'ЙЛ': 0.55})), isFalse);
  });

  test('words of letters that look the same are Russian there', () {
    expect(russianLetters('BOT TAK'), 'ВОТ ТАК');
    expect(russianLetters('OH TAM, ДА'), 'ОН ТАМ, ДА');
    expect(russianLetters('HELLO, BOT'), 'HELLO, BOT');
  });
}
