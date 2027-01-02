import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/phrases.dart';
import '../../data/models.dart' show newId;
import '../../data/translate_text.dart';
import '../../data/word_book.dart';
import '../../services/light_translator.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'phrase_sets_screen.dart' show keepPhrase;
import 'say.dart';

/// A text whose every word can be tapped.
class WordText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final void Function(String word) onWord;
  const WordText(this.text, {super.key, this.style, required this.onWord});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: c.maxWidth);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final at = p.getPositionForOffset(d.localPosition);
          final w = wordAt(text, at.offset, p.getWordBoundary(at));
          if (w.isNotEmpty) onWord(w);
        },
        child: CustomPaint(
          size: Size(c.maxWidth, p.height),
          painter: _Words(p),
          child: Semantics(
            label: text,
            child: SizedBox(width: c.maxWidth, height: p.height),
          ),
        ),
      );
    },
  );
}

class _Words extends CustomPainter {
  final TextPainter p;
  _Words(this.p);
  @override
  void paint(Canvas canvas, Size size) => p.paint(canvas, Offset.zero);
  @override
  bool shouldRepaint(_Words old) => old.p.text != p.text;
}

final _letter = RegExp(r"[\p{L}\p{M}\p{N}'’-]", unicode: true);
final _noSpaces = RegExp('[\u3040-\u30ff\u3400-\u9fff]');

/// The word of [text] at [at]; by [range] where words have no spaces.
String wordAt(String text, int at, TextRange range) {
  if (text.isEmpty) return '';
  var i = at.clamp(0, text.length - 1);
  if (!_letter.hasMatch(text[i])) {
    if (i == 0 || !_letter.hasMatch(text[i - 1])) return '';
    i--;
  }
  if (_noSpaces.hasMatch(text[i])) {
    return range.isValid ? range.textInside(text).trim() : text[i];
  }
  var a = i, b = i + 1;
  while (a > 0 && _letter.hasMatch(text[a - 1])) {
    a--;
  }
  while (b < text.length && _letter.hasMatch(text[b])) {
    b++;
  }
  return text.substring(a, b).replaceAll(RegExp(r"^['’-]+|['’-]+$"), '');
}

/// What [word] means. English has a dictionary in the app; a word of another
/// language, or one that is not in it, is translated.
Future<void> showWord(
  BuildContext context,
  String word, {
  required String lang,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .75),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
        child: WordView(word, lang),
      ),
    ),
  ),
);

/// The word, how it is read, its meanings and examples.
class WordView extends StatefulWidget {
  final String word, lang;
  const WordView(this.word, this.lang, {super.key});
  @override
  State<WordView> createState() => _WordViewState();
}

class _WordViewState extends State<WordView> {
  bool _busy = true, _asked = false;
  WordCard? _card;
  List<(String, String)> _english = const [];
  String _said = '';
  final _wide = <int>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_look());
  }

  Future<void> _look() async {
    final s = context.services;
    WordCard? card;
    var english = const <(String, String)>[];
    var said = '';
    try {
      if (widget.lang == 'en' || widget.lang == 'ru') {
        final b = await WordBook.load();
        if (widget.lang == 'en') {
          card = b.find(widget.word);
        } else {
          english = await b.english(widget.word);
        }
      }
      if (card == null && english.isEmpty) {
        // By the light one even where the smart is chosen: a word is wanted
        // at once.
        final to = widget.lang == 'ru' ? 'en' : 'ru';
        final engine = s.lightTranslator;
        final part = LightPart(lightWays(widget.lang, to));
        await part.look(s);
        if (engine != null && part.ready) {
          said = await translateText(
            widget.word,
            (l) => engine.translate(part.dir!, part.ways, l),
          );
        }
      }
    } catch (_) {
      // Nothing is found: said so below.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _card = card;
      _english = english;
      _said = said;
    });
  }

  Widget _sense(int kind, int i, WordSense s) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          child: Text('${i + 1}', style: TextStyle(color: NColors.textDim)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.text, style: const TextStyle(fontSize: 16)),
              for (final (a, b) in s.examples.take(2))
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: a),
                        TextSpan(
                          text: ' — $b',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _kind(int k, WordKind x) {
    final all = _wide.contains(k);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (x.kind.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                x.kind,
                style: TextStyle(
                  color: context.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          for (final (i, s) in x.senses.indexed)
            if (all || i < 4) _sense(k, i, s),
          if (!all && x.senses.length > 4)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key('wordMore_$k'),
                onPressed: () => setState(() => _wide.add(k)),
                child: Text('Ещё ${x.senses.length - 4}'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _keep() async {
    final c = _card;
    final ru = widget.lang == 'ru';
    final said = ru
        ? (_english.firstOrNull?.$1 ?? _said)
        : (c?.word ?? widget.word);
    final ex = c?.example;
    await keepPhrase(
      context,
      Phrase(
        newId(),
        said,
        ru ? widget.word : (c?.brief ?? _said),
        note: [
          if (c != null && c.sound.isNotEmpty) '[${c.sound}]',
          if (ex != null) '${ex.$1} — ${ex.$2}',
        ].join(' '),
      ),
      lang: ru ? 'en' : widget.lang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    final none = c == null && _english.isEmpty && _said.isEmpty;
    final title = c?.word ?? widget.word;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    key: const Key('wordTitle'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (c != null && (c.sound.isNotEmpty || c.form.isNotEmpty))
                    Text(
                      [
                        if (c.sound.isNotEmpty) '[${c.sound}]',
                        if (c.form.isNotEmpty) 'здесь: ${c.form}',
                      ].join('  ·  '),
                      style: TextStyle(color: NColors.textDim),
                    ),
                ],
              ),
            ),
            SayButton(title, widget.lang),
            if (!_busy && !none)
              IconButton(
                key: const Key('wordKeep'),
                tooltip: 'В набор',
                icon: const Icon(Icons.library_add_outlined),
                onPressed: () => unawaited(_keep()),
              ),
          ],
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (none)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Этого слова в словаре нет. Переведите его как текст',
              key: const Key('wordNone'),
              style: TextStyle(color: NColors.textDim),
            ),
          )
        else if (_said.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_said, style: const TextStyle(fontSize: 18)),
          ),
        if (c != null)
          for (final (i, k) in c.kinds.indexed) _kind(i, k),
        if (c != null && c.near.isNotEmpty)
          ListTile(
            key: const Key('wordNear'),
            contentPadding: EdgeInsets.zero,
            title: Text('Это и форма слова «${c.near}»'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => unawaited(showWord(context, c.near, lang: 'en')),
          ),
        for (final (w, means) in _english)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(w),
            subtitle: Text(means, maxLines: 2),
            trailing: SayButton(w, 'en'),
            onTap: () => unawaited(showWord(context, w, lang: 'en')),
          ),
        if (c != null || _english.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Русский Викисловарь, CC BY-SA 4.0',
              style: TextStyle(color: NColors.textDim, fontSize: 11),
            ),
          ),
      ],
    );
  }
}
