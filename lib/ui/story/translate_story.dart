import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/story.dart';
import '../../services/background_work.dart';
import '../../services/text_translate.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/page_words_screen.dart' show LangLine;
import '../names_sheet.dart';
import '../smart_choice.dart';
import 'reader_screen.dart';

/// Translating the story [node] into a note beside it. [part]: the one being
/// read, with the place in it.
Future<void> showTranslateStory(
  BuildContext context,
  Node node, {
  Place? here,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _Sheet(node.id, here),
);

/// Opens the other language of [n] at the place [here].
Future<void> openOther(
  BuildContext context,
  Node n,
  Node other, [
  Place? here,
]) async {
  final to = here == null
      ? null
      : samePlace(context.vault, n, other, here.part, here.index);
  if (here != null && to == null) {
    return showSnack(context, 'Этой части в другой заметке нет');
  }
  await openReader(context, other, at: to);
}

class _Sheet extends StatefulWidget {
  final String id;
  final Place? here;
  const _Sheet(this.id, this.here);

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  String? _from, _to;

  Future<void> _start(Node n, Set<String> parts) async {
    final v = context.vault, s = context.services;
    final from = _from, to = _to!;
    if (s.lightTranslator == null) {
      return showSnack(
        context,
        'Переводчик работает только на телефоне с Android',
      );
    }
    if (from == null || from == to) {
      return showSnack(context, 'Выберите разные языки');
    }
    if (!await translatorReady(context, from: from, to: to) || !mounted) {
      return;
    }
    final smart = smartOn(context, from: from, to: to);
    Navigator.pop(context);
    unawaited(
      TextTranslator.of(v).story(s, n, parts, from: from, to: to, smart: smart),
    );
    Toasts.instance.show(
      'Перевожу. Готовые части появятся в заметке рядом, можно читать сразу',
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final job = TextTranslator.of(v);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        final n = v.get(widget.id);
        if (n == null) return const SizedBox();
        _from ??= storyLang(n);
        final to = _to ??= _from == 'ru' ? 'en' : 'ru';
        final made = translatedStory(v, n, to);
        final left = untranslated(v, n, to);
        final parts = [
          for (final s in storyParts(n))
            if (!s.isBlank) s,
        ];
        final now = parts.where((s) => s.id == widget.here?.part).firstOrNull;
        final had = now != null && !left.contains(now);
        final work = job.taskOf(n.id);
        final words = left.fold(0, (a, s) => a + s.words);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('Перевод рассказа'),
                  subtitle: Text(
                    'На телефоне, без интернета. Перевод ляжет отдельной '
                    'заметкой рядом, эта не изменится',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LangLine(
                        'С какого',
                        _from ?? 'en',
                        (x) => setState(() => _from = x),
                      ),
                      LangLine('На какой', to, (x) => setState(() => _to = x)),
                      SmartChoice(
                        onChanged: () => mounted ? setState(() {}) : null,
                      ),
                    ],
                  ),
                ),
                if (made != null)
                  ListTile(
                    key: const Key('trOpen'),
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('Открыть перевод'),
                    subtitle: Text(
                      left.isEmpty
                          ? made.displayTitle
                          : 'Готово частей: ${parts.length - left.length} '
                                'из ${parts.length}',
                    ),
                    onTap: () {
                      final nav = Navigator.of(context);
                      final at = widget.here;
                      nav.pop();
                      unawaited(
                        openOther(nav.context, n, made, had ? at : null),
                      );
                    },
                  ),
                if (work != null)
                  ListTile(
                    key: const Key('trWorking'),
                    leading: const Icon(Icons.hourglass_top),
                    title: Text('Уже перевожу: ${work.line}'),
                    trailing: TextButton(
                      onPressed: () => BackgroundWork.instance.stop(work),
                      child: const Text('СТОП'),
                    ),
                  )
                else ...[
                  if (now != null && parts.length > 1)
                    ListTile(
                      key: const Key('trPart'),
                      leading: const Icon(Icons.translate),
                      title: Text(
                        had
                            ? 'Перевести эту часть заново'
                            : 'Перевести эту часть',
                      ),
                      subtitle: Text(
                        [
                          partName(parts.indexOf(now), now),
                          if (had) 'прежний перевод части заменится',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _start(n, {now.id}),
                    ),
                  if (left.isNotEmpty)
                    ListTile(
                      key: const Key('trAll'),
                      leading: const Icon(Icons.auto_stories_outlined),
                      title: Text(
                        made == null ? 'Перевести всё' : 'Перевести остальное',
                      ),
                      subtitle: Text(
                        '${partsLabel(left.length)}, ${wordsLabel(words)}. '
                        'Можно остановить и продолжить',
                      ),
                      onTap: () => _start(n, {for (final s in left) s.id}),
                    ),
                  if (left.isEmpty)
                    const ListTile(
                      leading: Icon(Icons.check),
                      title: Text('Переведено всё'),
                    ),
                ],
                ListTile(
                  key: const Key('trNames'),
                  leading: const Icon(Icons.find_replace),
                  title: const Text('Имена и слова'),
                  subtitle: const Text('Чтобы везде звучали одинаково'),
                  onTap: () => showNames(context, n),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
