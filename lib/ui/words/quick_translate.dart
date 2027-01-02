import 'package:material_ui/material_ui.dart';

import '../../data/translate_text.dart';
import '../../data/word_book.dart';
import '../../services/light_translator.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../smart_choice.dart';

/// [text] by the translator that is chosen; a single English word by the
/// dictionary. Null: could not be, and why was said.
Future<String?> quickTranslate(
  BuildContext context,
  String text, {
  required String from,
  required String to,
}) async {
  if (from == 'en' && to == 'ru' && !text.contains(RegExp(r'[.!?,]'))) {
    try {
      final c = (await WordBook.load()).find(text);
      if (c != null) return c.brief;
    } catch (_) {
      // Without the dictionary the translator does it.
    }
    if (!context.mounted) return null;
  }
  final s = context.services;
  final engine = s.lightTranslator;
  if (engine == null) {
    showSnack(context, 'Переводчик работает только на телефоне с Android');
    return null;
  }
  if (!await translatorReady(context, from: from, to: to) || !context.mounted) {
    return null;
  }
  try {
    if (smartOn(context, from: from, to: to)) {
      final file = smartPart(context).file;
      return (await smartText(
        s.smartTranslator!,
        file,
        text,
        from: from,
        to: to,
      )).$1;
    }
    final part = LightPart(lightWays(from, to));
    await part.look(s);
    return await translateText(
      text,
      (l) => engine.translate(part.dir!, part.ways, l),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не перевелось: $e');
    return null;
  }
}
