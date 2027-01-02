import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../../services/light_translator.dart';
import '../../services/smart_translator.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/name_book.dart';
import '../../data/page_words.dart';
import '../../data/story.dart' show manyWord;
import '../../data/translate_text.dart';
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../../services/comic_auto.dart';
import '../../services/comic_words.dart';
import '../../services/extra_part.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../names_sheet.dart';
import '../parts.dart';
import '../smart_choice.dart';
import 'page_words_screen.dart';

/// Into which language [n] is shown translated; null: as it is.
String? wordsShown(Node n) =>
    n.data['wordsLang'] is String ? n.data['wordsLang'] as String : null;

Future<void> showWords(Vault v, Node n, String? lang) async {
  lang == null ? n.data.remove('wordsLang') : n.data['wordsLang'] = lang;
  await v.save(n, touch: false);
}

/// Languages [n] has translations into.
Set<String> wordsOf(Node n) =>
    {for (final c in chaptersOf(n)) ...c.words.keys}..remove(readOnly);

/// «китайский автоперевод лёгкий».
String wordsLabel(Chapter c, String lang) =>
    '${(translateLangs[lang] ?? lang).toLowerCase()} автоперевод '
    '${switch (c.by[lang]) {
      'smart' => 'умный',
      'both' => 'лёгкий и умный',
      _ => 'лёгкий',
    }}';

/// «Глава 1 китайский автоперевод лёгкий».
String wordsTitle(Chapter c, String lang) =>
    '${c.label} ${wordsLabel(c, lang)}';

/// Everything about the translation of [n]: what to translate, whether it
/// is shown, names, deleting. [now]: the chapter that is open, [chosen]:
/// those marked in the list.
Future<void> comicWordsSheet(
  BuildContext context,
  Node n, {
  Chapter? now,
  List<Chapter>? chosen,
  Future<void> Function()? onPage,
  Future<void> Function()? onSay,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _WordsSheet(
    n.id,
    outer: context,
    now: now,
    chosen: chosen,
    page: onPage,
    say: onSay,
  ),
);

class _WordsSheet extends StatefulWidget {
  final String node;
  final BuildContext outer;
  final Chapter? now;
  final List<Chapter>? chosen;
  final Future<void> Function()? page, say;
  const _WordsSheet(
    this.node, {
    required this.outer,
    this.now,
    this.chosen,
    this.page,
    this.say,
  });

  @override
  State<_WordsSheet> createState() => _WordsSheetState();
}

class _WordsSheetState extends State<_WordsSheet> {
  /// Chapters ticked here; null: not choosing.
  Set<String>? _picked;

  static String _from = '';
  String? _to;

  Vault get _v => context.vault;

  Future<void> _start(Node n, List<Chapter> l) async {
    final s = context.services;
    final v = _v;
    final to = _to!;
    if (s.lightTranslator == null) {
      showSnack(context, 'Переводчик работает только на телефоне с Android');
      return;
    }
    final chosen = _from;
    var smart = smartOn(context, from: chosen, to: to);
    // Closed the window of the download: the rest goes by itself.
    void later() => unawaited(_onceHere(v, s, n, l, chosen, to, smart));
    if (!await partReady(context, ExtraPart.pages, later: later) || !mounted) {
      return;
    }
    var from = chosen;
    if (from.isEmpty) {
      // Asked for the files before the long work, not in the middle of it.
      from = await _guess(n, l) ?? '';
      if (!mounted) return;
    }
    if (from == to) {
      showSnack(context, 'Здесь и так ${translateLangs[to]!.toLowerCase()}');
      return;
    }
    smart = smartOn(context, from: from, to: to);
    if ((from.isNotEmpty || smart) &&
        (!await translatorReady(context, from: from, to: to, later: later) ||
            !mounted)) {
      return;
    }
    Navigator.pop(context);
    if (wordsShown(n) != to) await showWords(v, n, to);
    unawaited(
      ComicTranslator.of(v).run(s, n, l, from: chosen, to: to, smart: smart),
    );
    Toasts.instance.show(
      'Перевожу. Можно читать дальше: готовые страницы появятся сами',
    );
  }

  /// What was asked for goes on once its files are here, whatever screen is
  /// open by then. The language files may still be missing: said so.
  static Future<void> _onceHere(
    Vault v,
    PlatformServices s,
    Node n,
    List<Chapter> l,
    String from,
    String to,
    bool smart,
  ) async {
    if (v.isDisposed || v.get(n.id) == null) return;
    final job = ComicTranslator.of(v);
    if (job.taskOf(n) != null) return;
    final lang = from.isNotEmpty ? from : await guessComicLang(v, s, l) ?? '';
    if (v.isDisposed || lang == to) return;
    final ExtraPart part = smart
        ? SmartPart.by(v.settings.views['translator'])
        : LightPart.of(lang.isEmpty ? 'en' : lang, to);
    await part.look(s);
    if (!part.ready) {
      Toasts.instance.show(
        'Чтение страниц скачано. Остался переводчик «${part.name}»: '
        'нажмите «Перевести» ещё раз',
      );
      return;
    }
    final now = v.isDisposed ? null : v.get(n.id);
    if (now == null) return;
    if (wordsShown(now) != to) await showWords(v, now, to);
    unawaited(job.run(s, now, l, from: from, to: to, smart: smart));
    Toasts.instance.show('Всё скачано, перевожу');
  }

  /// The next few from where it is read, not translated yet.
  List<Chapter> _ahead(Node n, List<Chapter> all, String to) {
    final now = widget.now?.id ?? nextChapter(n)?.id;
    final at = all.indexWhere((c) => c.id == now);
    return [
      for (final c in all.skip(math.max(0, at)))
        if (!c.words.containsKey(to)) c,
    ].take(5).toList();
  }

  bool _looking = false;
  Future<String?> _guess(Node n, List<Chapter> l) async {
    setState(() => _looking = true);
    try {
      return await guessComicLang(_v, context.services, l);
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  Future<void> _readAll(Node n, List<Chapter> l) async {
    final s = context.services, v = _v;
    if (!await partReady(context, ExtraPart.pages) || !mounted) return;
    Navigator.pop(context);
    unawaited(
      ComicTranslator.of(v).run(
        s,
        n,
        [
          // What was translated was read too.
          for (final c in l)
            if (c.words.isEmpty || c.words.containsKey(readOnly)) c,
        ],
        from: _from,
        to: readOnly,
      ),
    );
    Toasts.instance.show('Читаю надписи, приложением можно пользоваться');
  }

  Future<void> _auto(Node n, bool on) async {
    final to = _to!;
    if (on) {
      if (context.services.lightTranslator == null) {
        showSnack(context, 'Переводчик работает только на телефоне с Android');
        return;
      }
      // What it needs is downloaded now: later there is no one to ask.
      if (!await partReady(context, ExtraPart.pages) || !mounted) return;
      final from = _from.isNotEmpty
          ? _from
          : await _guess(n, chaptersOf(n)) ?? '';
      if (!mounted) return;
      if (from == to) {
        showSnack(context, 'Здесь и так ${translateLangs[to]!.toLowerCase()}');
        return;
      }
      if (from.isNotEmpty &&
          (!await translatorReady(context, from: from, to: to) || !mounted)) {
        return;
      }
    }
    await setAutoWords(
      _v,
      n,
      on
          ? AutoWords(_from, to, smartOn(context), {
              for (final c in chaptersOf(n)) c.id,
            })
          : null,
    );
    if (mounted) setState(() {});
  }

  Future<void> _drop(Node n, List<Chapter> l) async {
    final v = _v, s = context.services;
    final to = _to!;
    final some = [
      for (final c in l)
        if (c.words.containsKey(to)) c,
    ];
    if (!await confirm(
          context,
          'Удалить перевод?',
          message:
              '${translateLangs[to]}, ${some.length == 1 ? some.first.label : 'глав: ${some.length}'}. '
              'Вместе с исправленным вами. Оригинал останется',
          ok: 'УДАЛИТЬ',
        ) ||
        !mounted) {
      return;
    }
    for (final c in some) {
      await saveWords(v, s, n, c.id, to, null);
    }
    if (wordsShown(n) == to && !wordsOf(n).contains(to)) {
      await showWords(v, n, null);
    }
    ComicTranslator.of(v).changed();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final n = _v.get(widget.node);
    if (n == null) return const SizedBox();
    final have = wordsOf(n);
    _to ??= wordsShown(n) ?? have.firstOrNull ?? 'ru';
    final to = _to!;
    final all = [
      for (final c in chaptersOf(n))
        if (!c.away && (c.of.isEmpty || c.id == widget.now?.id)) c,
    ];
    final now = widget.now == null
        ? null
        : all.where((c) => c.id == widget.now!.id).firstOrNull;
    final chosen = widget.chosen;
    final job = ComicTranslator.of(_v);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Перевод комикса'),
                subtitle: Text(
                  'Переводит сам, прямо на телефоне: ничего никуда не '
                  'отправляется. Бывает неточным, фразы можно исправить. '
                  'Страницы оригинала не меняются',
                ),
              ),
              if (have.contains(to))
                SwitchListTile(
                  key: const Key('wordsShow'),
                  title: const Text('Показывать перевод'),
                  value: wordsShown(n) == to,
                  onChanged: (on) async {
                    await showWords(_v, n, on ? to : null);
                    if (mounted) setState(() {});
                  },
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    LangLine(
                      'С какого',
                      _from,
                      (v) => setState(() => _from = v),
                      any: true,
                    ),
                    LangLine('На какой', to, (v) => setState(() => _to = v)),
                    SmartChoice(
                      onChanged: () => mounted ? setState(() {}) : null,
                    ),
                  ],
                ),
              ),
              if (_looking) const LinearProgressIndicator(),
              if (job.taskOf(n) != null)
                ListTile(
                  key: const Key('wordsWorking'),
                  leading: const Icon(Icons.hourglass_top),
                  title: Text('Уже перевожу: ${job.taskOf(n)!.line}'),
                  trailing: TextButton(
                    onPressed: () =>
                        BackgroundWork.instance.stop(job.taskOf(n)!),
                    child: const Text('СТОП'),
                  ),
                )
              else ...[
                if (chosen != null)
                  ListTile(
                    key: const Key('wordsChosen'),
                    enabled: !_looking,
                    leading: const Icon(Icons.translate),
                    title: Locked(
                      const {Needs.pages, Needs.translate},
                      child: Text(
                        'Перевести выбранные главы: ${chosen.length}',
                      ),
                    ),
                    onTap: () => _start(n, chosen),
                  )
                else ...[
                  if (now != null && all.length > 1)
                    ListTile(
                      key: const Key('wordsChapter'),
                      enabled: !_looking,
                      leading: const Icon(Icons.translate),
                      title: const Locked({
                        Needs.pages,
                        Needs.translate,
                      }, child: Text('Перевести эту главу')),
                      subtitle: Text('${now.label}, ${now.pages} стр.'),
                      onTap: () => _start(n, [now]),
                    ),
                  ListTile(
                    key: const Key('wordsAll'),
                    enabled: !_looking,
                    leading: const Icon(Icons.auto_stories_outlined),
                    title: const Locked({
                      Needs.pages,
                      Needs.translate,
                    }, child: Text('Перевести весь комикс')),
                    subtitle: Text(
                      '${all.length > 1 ? 'Глав: ${all.length}, ' : ''}'
                      'страниц: ${all.fold(0, (a, c) => a + c.pages)}. '
                      'Можно остановить и продолжить',
                    ),
                    onTap: () => _start(n, all),
                  ),
                  if (all.length > 2) ...[
                    if (_ahead(n, all, to) case final l
                        when l.isNotEmpty && l.length < all.length)
                      ListTile(
                        key: const Key('wordsAhead'),
                        enabled: !_looking,
                        leading: const Icon(Icons.fast_forward_outlined),
                        title: Text(
                          'Следующие ${l.length} '
                          '${manyWord(l.length, 'глава', 'главы', 'глав')}',
                        ),
                        subtitle: Text(
                          l.length == 1
                              ? l.single.label
                              : '${l.first.label} … ${l.last.label}',
                        ),
                        onTap: () => _start(n, l),
                      ),
                    ListTile(
                      key: const Key('wordsPick'),
                      enabled: !_looking,
                      leading: const Icon(Icons.checklist),
                      title: const Text('Выбрать главы'),
                      trailing: Icon(
                        _picked == null ? Icons.expand_more : Icons.expand_less,
                      ),
                      onTap: () =>
                          setState(() => _picked = _picked == null ? {} : null),
                    ),
                    if (_picked case final p?) ...[
                      for (final c in all)
                        CheckboxListTile(
                          key: Key('wordsPick_${c.id}'),
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: p.contains(c.id),
                          title: Text(c.label),
                          subtitle: c.words.containsKey(to)
                              ? const Text('уже переведена')
                              : null,
                          onChanged: (on) => setState(
                            () => on! ? p.add(c.id) : p.remove(c.id),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: FilledButton(
                          key: const Key('wordsPickGo'),
                          onPressed: p.isEmpty || _looking
                              ? null
                              : () => _start(n, [
                                  for (final c in all)
                                    if (p.contains(c.id)) c,
                                ]),
                          child: Text(
                            p.isEmpty
                                ? 'ОТМЕТЬТЕ ГЛАВЫ'
                                : 'ПЕРЕВЕСТИ ГЛАВЫ: ${p.length}',
                          ),
                        ),
                      ),
                    ],
                  ],
                ],
              ],
              if (widget.say != null)
                ListTile(
                  key: const Key('wordsSay'),
                  leading: const Icon(Icons.record_voice_over_outlined),
                  title: const Locked({
                    Needs.voice,
                  }, child: Text('Читать вслух с этой страницы')),
                  subtitle: Text(
                    wordsShown(n) == null
                        ? 'На языке комикса: русский, английский, японский'
                        : 'То, что в переводе. Страницы листаются сами',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(widget.say!());
                  },
                ),
              if (widget.page != null)
                ListTile(
                  key: const Key('wordsEdit'),
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Исправить на этой странице'),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(widget.page!());
                  },
                ),
              if (job.taskOf(n) == null && all.any((c) => c.words.isEmpty))
                ListTile(
                  key: const Key('wordsRead'),
                  enabled: !_looking,
                  leading: const Icon(Icons.manage_search),
                  title: const Text('Только прочитать надписи'),
                  subtitle: const Text(
                    'Чтобы находить страницы по словам в поиске. Без перевода',
                  ),
                  onTap: () => _readAll(n, chosen ?? all),
                ),
              ListTile(
                key: const Key('wordsNames'),
                leading: const Icon(Icons.find_replace),
                title: const Text('Имена и слова'),
                subtitle: const Text(
                  'Одинаково в комиксе, во всей папке или у автора',
                ),
                onTap: () => showNames(context, n),
              ),
              SwitchListTile(
                key: const Key('wordsAuto'),
                secondary: const Icon(Icons.new_releases_outlined),
                title: const Text('Новые главы переводить сразу'),
                subtitle: const Text(
                  'Главы, которые добавите потом. Те, что уже есть, — '
                  'кнопками выше',
                ),
                value: autoWordsOf(n) != null,
                onChanged: (on) => _auto(n, on),
              ),
              if (have.contains(to) && job.taskOf(n) == null)
                ListTile(
                  key: const Key('wordsDrop'),
                  leading: const Icon(Icons.delete_outline),
                  title: Text(
                    'Удалить перевод: ${translateLangs[to]!.toLowerCase()}',
                  ),
                  onTap: () => _drop(n, chosen ?? all),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the words of the page [page] of [c]: [bytes] is the page, [key] of
/// it as in [wordsKey].
Future<void> editPageWords(
  BuildContext context,
  Node n,
  Chapter c,
  int page,
  String key,
  Future<Uint8List> Function() bytes, {
  required Future<void> Function(Uint8List png) onPicture,
}) async {
  final v = context.vault, s = context.services;
  final to = wordsShown(n) ?? wordsOf(n).firstOrNull ?? 'ru';
  Chapter? live() =>
      chaptersOf(v.get(n.id) ?? n).where((x) => x.id == c.id).firstOrNull;
  final w = await readWords(v, live() ?? c, to);
  if (!context.mounted) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => PageWordsScreen(
        title: 'Страница ${page + 1}',
        bytes: bytes,
        words: w?.pages[key],
        from: w?.from ?? '',
        to: to,
        fixes: fixesFor(v, n),
        onPicture: onPicture,
        onSave: (l, from, smart) async {
          final at = live();
          if (at == null) return;
          final all = await readWords(v, at, to) ?? ChapterWords(to);
          // Put right by hand it stays in its order; with other phrases the
          // order is looked for anew.
          if (all.pages[key]?.length != l.length) all.dropOrder(key);
          if (all.from.isEmpty) all.from = from;
          all.pages[key] = l;
          if (smart != null) {
            smart ? all.smart.add(key) : all.smart.remove(key);
          }
          await saveWords(v, s, n, c.id, to, all);
          final now = v.get(n.id);
          if (now != null && wordsShown(now) != to) await showWords(v, now, to);
          ComicTranslator.of(v).changed();
        },
        onFix: (was, to2) async {
          final now = v.get(n.id);
          if (now == null) return;
          setFixes(now, [
            for (final (a, b) in fixesOf(now))
              if (a.toLowerCase() != was.toLowerCase()) (a, b),
            (was, to2),
          ]);
          await v.save(now, touch: false);
          var many = 0;
          for (final x in chaptersOf(now)) {
            final all = await readWords(v, x, to);
            if (all == null) continue;
            var some = 0;
            for (final b in all.pages.values.expand((l) => l)) {
              final r = withFixes(b.out, [(was, to2)]);
              if (r == b.out) continue;
              b.out = r;
              some++;
            }
            if (some > 0) await saveWords(v, s, now, x.id, to, all);
            many += some;
          }
          ComicTranslator.of(v).changed();
          Toasts.instance.show(
            many == 0
                ? 'Запомнено для новых переводов'
                : 'Заменено, фраз ещё: $many. В новых переводах будет так же',
          );
        },
      ),
    ),
  );
}

/// Puts a picture just made among the photos of [n].
Future<void> keepMadePicture(
  Vault v,
  PlatformServices s,
  Node n,
  Uint8List png,
  String name,
) async {
  final dir = await s.tempDir();
  final f = File('${dir.path}/made_${newId()}.png');
  try {
    await f.writeAsBytes(png);
    await v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
  } finally {
    if (await f.exists()) await f.delete();
  }
}

/// Reads what is written on a photo and translates it; the result can be
/// kept as a picture beside it. [look]: only to search by the words.
Future<void> photoWords(
  BuildContext context,
  Future<Uint8List> Function() bytes, {
  bool look = false,
  String from = '',
  String to = 'ru',
  Future<void> Function(Uint8List png)? onPicture,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => PageWordsScreen(
      title: look ? 'Слова на картинке' : 'Перевод с картинки',
      bytes: bytes,
      look: look,
      from: from,
      to: to,
      onPicture: onPicture,
    ),
  ),
);
