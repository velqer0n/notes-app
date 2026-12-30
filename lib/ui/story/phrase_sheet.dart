import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/speech.dart';
import '../../data/story.dart';
import '../../services/directed.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// «Как сказать…»: the voice, the manner and the pause of the reply at
/// [offset] of a paragraph, or of any other of it; written into the story's
/// «Разметка».
Future<void> tellHow(
  BuildContext context,
  Node node,
  int part,
  int item,
  int offset,
) async {
  final vault = context.vault;
  final names = partNamesOf(node);
  final id = storyParts(node)[part].id;
  final got = await whileWaiting(
    context,
    'Читаю рассказ…',
    knownCast(vault, node).then((_) => phrasesOfNode(vault, node, only: id)),
  );
  if (got == null) return;
  final (phrases, cast) = got;
  final was = scoreOf(node);
  PhraseTold? at(int offset) => toldAt(phrases, was, names, part, item, offset);
  final told = at(offset);
  if (!context.mounted) return;
  if (told == null) {
    showSnack(context, 'Здесь нечего читать вслух');
    return;
  }
  final all = <int, PhraseTold>{};
  for (final p in phrases) {
    if (p.part != part || p.item != item) continue;
    if (at(p.from) case final t?) all[t.at] = t;
  }
  final how = await showModalBottomSheet<Map<int, _How>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PhraseSheet(all: all, at: told.at, cast: cast),
  );
  if (how == null || vault.isDisposed) return;
  var now = was;
  for (final MapEntry(key: at, value: h) in how.entries) {
    now = tellPhrase(
      now,
      all[at]!,
      names,
      voice: h.voice,
      manner: h.manner,
      pause: h.pause,
    );
  }
  if (now == was) return;
  node.data['score'] = now;
  await vault.save(node, touch: false);
  final r = ReadAloud.instance;
  if (r.nodeId == node.id) await r.refresh();
  if (context.mounted) showSnack(context, 'Запомнил');
}

class _How {
  final String? voice, manner;
  final double? pause;
  const _How(this.voice, this.manner, this.pause);
}

class _PhraseSheet extends StatefulWidget {
  /// The pieces of the paragraph; [at] — the one under the finger.
  final Map<int, PhraseTold> all;
  final int at;
  final Cast cast;
  const _PhraseSheet({required this.all, required this.at, required this.cast});

  @override
  State<_PhraseSheet> createState() => _PhraseSheetState();
}

class _PhraseSheetState extends State<_PhraseSheet> {
  late int _at = widget.at;
  PhraseTold get _told => widget.all[_at]!;
  late String? _voice = _told.voice;
  late String? _manner = _told.manner;
  late double? _pause = _told.pause;

  /// What was changed, by pieces.
  final _hows = <int, _How>{};

  void _put() {
    if ((_voice, _manner, _pause) != (_told.voice, _told.manner, _told.pause)) {
      _hows[_at] = _How(_voice, _manner, _pause);
    } else {
      _hows.remove(_at);
    }
  }

  void _go(int at) => setState(() {
    _put();
    _at = at;
    final h = _hows[at] ?? _How(_told.voice, _told.manner, _told.pause);
    _voice = h.voice;
    _manner = h.manner;
    _pause = h.pause;
  });
  bool _busy = false;

  Phrase get _first => _told.phrases[_told.at];

  Future<void> _hear() async {
    final own = Phrase(
      part: _first.part,
      partId: _first.partId,
      item: _first.item,
      from: _first.from,
      to: _first.to,
      size: _first.size,
      quote: _first.quote,
      say: _first.say,
      who: _first.who,
      her: _first.her,
      mood: _first.mood,
      gap: 0,
      role: _voice == null ? null : voiceBy(_voice!, widget.cast),
    );
    final (role, voice) = voiceOf(own, widget.cast);
    final store = VoiceStore.instance;
    if (!store.ready || voice == null) {
      showSnack(
        context,
        'Сначала скачайте голоса в «Настройки → Переводчик и голоса»',
      );
      return;
    }
    setState(() => _busy = true);
    await ReadAloud.instance.tryOut(
      context.services,
      _told.text,
      VoiceRole(voice, role.speed, role.pitch),
      mood: _manner == null ? _plainMood : mannerOf(_manner!) ?? Mood.plain,
      words: wordsOf(context.vault.settings.speech),
    );
    if (mounted) setState(() => _busy = false);
  }

  /// How it is said when nothing is told of it.
  Mood get _plainMood => _told.manner != null
      ? (_first.who == byThoughts ? Mood.thought : Mood.plain)
      : _first.mood;

  Widget _title(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
    child: Text(s, style: TextStyle(fontSize: 13, color: NColors.textDim)),
  );

  Widget _chips<T>(
    String key,
    List<(T, String)> of,
    T now,
    ValueChanged<T> set,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Wrap(
      spacing: 8,
      children: [
        for (final (v, label) in of)
          ChoiceChip(
            key: Key('$key$v'),
            label: Text(label),
            selected: v == now,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => set(v)),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final names = [
      'мужской',
      'женский',
      for (final v in VoiceStore.voices)
        if (VoiceStore.instance.have.contains(v.id)) v.name,
    ];
    String low(String s) => s.toLowerCase().replaceAll('ё', 'е');
    String? inList(String? v, List<String> all) =>
        v == null ? null : all.where((x) => low(x) == low(v)).firstOrNull ?? v;
    final voice = inList(_voice, names);
    final mood = _manner == null ? null : mannerOf(_manner!);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('Как сказать'),
              subtitle: widget.all.length > 1
                  ? null
                  : Text(
                      '«${_told.text}»',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.all.length > 1)
                      for (final t in widget.all.values)
                        ListTile(
                          key: Key('howAt_${t.at}'),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          selected: t.at == _at,
                          leading: Icon(
                            t.at == _at
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                          ),
                          title: Text(
                            t.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15),
                          ),
                          onTap: () => _go(t.at),
                        ),
                    _title('Голос'),
                    _chips<String?>(
                      'howVoice_',
                      [
                        (null, 'как всегда'),
                        for (final n in names) (n, n),
                        if (voice != null && !names.contains(voice))
                          (voice, voice),
                      ],
                      voice,
                      (v) => _voice = v,
                    ),
                    _title('Манера'),
                    _chips<Mood?>(
                      'howMood_',
                      [
                        (null, 'сама по себе'),
                        for (final m in Mood.values)
                          (m, m == Mood.plain ? 'обычно' : m.label),
                      ],
                      mood,
                      (m) {
                        _manner = m == null
                            ? null
                            : m == Mood.plain
                            ? 'обычно'
                            : m.label;
                      },
                    ),
                    _title('Тишина после неё'),
                    _chips<double?>(
                      'howPause_',
                      [
                        (null, 'как всегда'),
                        for (final x in {0.0, 0.5, 1.0, 2.0, 3.0, 5.0, ?_pause})
                          (
                            x,
                            x == 0
                                ? 'без паузы'
                                : '${'$x'.replaceFirst('.0', '').replaceFirst('.', ',')} с',
                          ),
                      ],
                      _pause,
                      (x) => _pause = x,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton.icon(
                    key: const Key('howHear'),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(_busy ? 'Готовлю…' : 'Послушать'),
                    onPressed: _busy ? null : _hear,
                  ),
                  FilledButton(
                    key: const Key('howKeep'),
                    onPressed: () {
                      _put();
                      Navigator.pop(context, _hows);
                    },
                    child: const Text('Готово'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
