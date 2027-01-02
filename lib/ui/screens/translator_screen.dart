import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart' show addWords;
import '../../data/translate_text.dart';
import '../../data/speech_text.dart' show spokenText;
import '../../services/comic_voice.dart' show spokenLangs;
import '../../services/light_translator.dart';
import '../../services/say_text.dart';
import '../../services/voice_store.dart' show VoiceStore;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../photo_translate.dart';
import '../smart_choice.dart';
import '../speech.dart' show listenTo, speechReady;
import '../story/voices_screen.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show recordToTranslate;

/// An ordinary translator: a text in, a text out, all of it on the phone.
class TranslatorScreen extends StatefulWidget {
  final String text;
  const TranslatorScreen({super.key, this.text = ''});

  @override
  State<TranslatorScreen> createState() => _TranslatorScreenState();
}

class _TranslatorScreenState extends State<TranslatorScreen> {
  late final _in = TextEditingController(text: widget.text);
  final _out = TextEditingController();

  /// Null = by the letters of the text.
  String? _from;
  String _to = 'ru';
  List<Translated> _past = [];
  bool _asked = false, _busy = false;

  /// What the text was taken for last.
  String? _had;

  final _warmed = <String>{};

  /// The networks are got ready while the text is typed.
  void _warm() {
    if (_in.text.trim().length < 2 || smartOn(context)) return;
    final from = _source;
    if (from != _to && _warmed.add('$from-$_to')) {
      unawaited(warmLight(context.services, from, _to));
    }
  }

  /// The languages follow what is written.
  void _follow() {
    final l = langsFor(_in.text, _from, _to, had: _had);
    _from = l.from;
    _to = l.to;
    _had = guessLang(_in.text);
    _warm();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_recall());
  }

  Future<void> _recall() async {
    final l = await context.vault.readTranslated();
    if (!mounted) return;
    setState(() {
      _past = l;
      if (l.isNotEmpty) _to = l.first.to;
      _follow();
    });
  }

  @override
  void dispose() {
    unawaited(SayText.instance.stop());
    _in.dispose();
    _out.dispose();
    super.dispose();
  }

  String get _source => _from ?? guessLang(_in.text) ?? 'en';

  /// The smart one made what is shown: it can try by another way.
  bool _smart = false;

  /// [around]: by way of English.
  Future<bool> _translate({bool around = false}) async {
    final text = _in.text.trim();
    final engine = context.services.lightTranslator;
    if (text.isEmpty || _busy) return false;
    if (engine == null) {
      showSnack(context, 'Переводчик работает только на телефоне с Android');
      return false;
    }
    FocusScope.of(context).unfocus();
    final from = _source;
    var to = _to;
    // «On what language» was meant for another text.
    if (from == to) to = from == 'ru' ? 'en' : 'ru';
    final vault = context.vault;
    if (!await translatorReady(context, from: from, to: to) || !mounted) {
      return false;
    }
    final brain = smartOn(context) ? context.services.smartTranslator : null;
    final part = LightPart(lightWays(from, to));
    if (brain == null) await part.look(context.services);
    if (!mounted) return false;
    setState(() {
      _busy = true;
      _to = to;
    });
    try {
      final (r, whole) = brain != null
          ? await smartText(
              brain,
              smartPart(context).file,
              text,
              from: from,
              to: to,
              around: around,
            )
          : (
              await translateText(
                text,
                (l) => engine.translate(part.dir!, part.ways, l),
              ),
              true,
            );
      final past = withTranslated(
        await vault.readTranslated(),
        Translated(from, to, text, r, DateTime.now().millisecondsSinceEpoch),
      );
      await vault.saveTranslated(past);
      if (!mounted) return false;
      setState(() {
        _out.text = r;
        _past = past;
        _smart = brain != null;
      });
      if (!whole) {
        showSnack(
          context,
          'Часть строк умный не перевёл, они оставлены как были. '
          'Попробуйте лёгким',
        );
      }
      return true;
    } on PlatformException {
      if (mounted) {
        showSnack(
          context,
          'Не хватило памяти телефона. Закройте другие приложения и '
          'попробуйте ещё раз',
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, 'Не перевелось: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return false;
  }

  /// The other language beside Russian, or the one it is translated from.
  String get _other => _source != 'ru' ? _source : (_to != 'ru' ? _to : 'en');

  /// Said in [lang]: heard, translated and, if so chosen, said back.
  Future<void> _speakIn(String lang) async {
    if (_busy) return;
    await SayText.instance.stop();
    if (!mounted || !await speechReady(context, lang) || !mounted) return;
    final to = lang == 'ru' ? _other : 'ru';
    final f = await recordToTranslate(context, translateLangs[lang]!);
    if (f == null) return;
    try {
      if (!mounted) return;
      final said = await listenTo(context, f, lang: lang);
      if (said == null || !mounted) return;
      final text = spokenText(said);
      if (text.isEmpty) {
        showSnack(context, 'Слов не слышно. Говорите ближе к телефону');
        return;
      }
      setState(() {
        _in.text = text;
        _out.clear();
        _from = lang;
        _to = to;
        _had = guessLang(text);
      });
    } finally {
      if (await f.exists()) await f.delete();
    }
    if (!await _translate() || !mounted) return;
    if (_aloud && spokenLangs.contains(_to) && VoiceStore.instance.ready) {
      await _say(_out.text, _to);
    }
  }

  /// What was said by voice is answered by voice.
  bool get _aloud => context.vault.settings.views['trAloud'] != false;

  Future<void> _say(String text, String lang) async {
    final services = context.services, views = context.vault.settings.views;
    if (SayText.instance.now == text) return SayText.instance.stop();
    final store = VoiceStore.instance;
    await store.look(services);
    if (!mounted) return;
    if (!store.ready) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => const VoicesScreen()),
      );
      if (!store.ready || !mounted) return;
    }
    final why = await SayText.instance.say(
      services,
      text,
      lang: lang,
      voice: '${views['comicVoice'] ?? 'F1'}',
    );
    if (why != null && mounted) showSnack(context, why);
  }

  Widget _sayButton(String key, TextEditingController c, String lang) =>
      ListenableBuilder(
        listenable: SayText.instance,
        builder: (context, _) {
          final on = c.text.isNotEmpty && SayText.instance.now == c.text;
          return TextButton.icon(
            key: Key(key),
            icon: Icon(on ? Icons.stop : Icons.volume_up, size: 18),
            label: Text(on ? 'Стоп' : 'Вслух'),
            onPressed: () => unawaited(_say(c.text, lang)),
          );
        },
      );

  /// To be shown to who stands beside: the whole screen, large.
  void _large() => unawaited(
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(translateLangs[_to]!)),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: SelectableText(
                  _out.text,
                  key: const Key('trLargeText'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: _out.text.length > 120 ? 28 : 42,
                    height: 1.3,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _pair(String lang, String name) {
    final on = {_source, _to}.containsAll({lang, 'ru'}) && _source != _to;
    return ChoiceChip(
      key: Key('trPair_$lang'),
      label: Text('$name – русский'),
      labelStyle: const TextStyle(fontSize: 13),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      selected: on,
      onSelected: (_) => setState(() {
        final ru = guessLang(_in.text) == 'ru';
        _from = ru ? 'ru' : lang;
        _to = ru ? lang : 'ru';
        _had = guessLang(_in.text);
        _out.clear();
      }),
    );
  }

  Widget _mic(String lang) => Expanded(
    child: FilledButton.tonalIcon(
      key: Key('trMic_$lang'),
      onPressed: _busy ? null : () => unawaited(_speakIn(lang)),
      icon: const Icon(Icons.mic, size: 20),
      label: Text(
        translateLangs[lang]!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );

  void _swap() => setState(() {
    final from = _source;
    if (_out.text.isNotEmpty) {
      final t = _in.text;
      _in.text = _out.text;
      _out.text = t;
    }
    _from = _from == null ? null : _to;
    _to = from;
    _had = guessLang(_in.text);
  });

  void _show(Translated x) => setState(() {
    _in.text = x.text;
    _out.text = x.result;
    _from = null;
    _to = x.to;
    _had = guessLang(x.text);
  });

  Future<void> _toNote() async {
    final vault = context.vault;
    final n = await vault.createNode(NodeType.note, null, title: 'Перевод');
    addWords(n, _out.text.trim());
    await vault.save(n);
    if (mounted) unawaited(openNode(context, n));
  }

  Future<void> _history() async {
    final x = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * .8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Что переводили'),
                subtitle: const Text('Хранится зашифрованным, как заметки'),
                trailing: TextButton(
                  key: const Key('trClear'),
                  onPressed: () => Navigator.pop(c, 'clear'),
                  child: const Text('ОЧИСТИТЬ'),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (i, t) in _past.indexed)
                      ListTile(
                        key: Key('trPast_$i'),
                        title: Text(
                          t.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          t.result,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(c, t),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (x is Translated) _show(x);
    if (x == 'clear') {
      await context.vault.saveTranslated(const []);
      if (mounted) setState(() => _past = []);
    }
  }

  Widget _lang(String key, String? v, void Function(String?) set, bool any) =>
      Expanded(
        child: DropdownButton<String?>(
          key: Key(key),
          value: v,
          isExpanded: true,
          underline: const SizedBox(),
          items: [
            if (any)
              DropdownMenuItem(
                value: null,
                child: Text(
                  switch (guessLang(_in.text)) {
                    final g? => 'Сам: ${translateLangs[g]!.toLowerCase()}',
                    _ => 'Сам определит',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final e in translateLangs.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(
                  e.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (x) => setState(() {
            set(x);
            _out.clear();
            _had = guessLang(_in.text);
          }),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const box = OutlineInputBorder();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Переводчик'),
        actions: [
          if (_past.isNotEmpty)
            IconButton(
              key: const Key('trHistory'),
              tooltip: 'Что переводили',
              icon: const Icon(Icons.history),
              onPressed: _history,
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Row(
              children: [
                _lang('trFrom', _from, (x) => _from = x, true),
                IconButton(
                  key: const Key('trSwap'),
                  tooltip: 'Поменять местами',
                  icon: const Icon(Icons.swap_horiz),
                  onPressed: _swap,
                ),
                _lang('trTo', _to, (x) => _to = x!, false),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [_pair('zh', 'Китайский'), _pair('en', 'Английский')],
            ),
            const SizedBox(height: 4),
            SmartChoice(onChanged: () => mounted ? setState(() {}) : null),
            const SizedBox(height: 8),
            TextField(
              key: const Key('trIn'),
              controller: _in,
              // The old translation is not of this text.
              onChanged: (_) => setState(() {
                _out.clear();
                _follow();
              }),
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                border: box,
                hintText: 'Что перевести',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton.icon(
                  key: const Key('trPaste'),
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: const Text('Вставить'),
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    final t = d?.text ?? '';
                    if (t.isNotEmpty && mounted) {
                      setState(() {
                        _in.text = t;
                        _out.clear();
                        _follow();
                      });
                    }
                  },
                ),
                TextButton.icon(
                  key: const Key('trPhoto'),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('С фото'),
                  onPressed: () => unawaited(
                    translateFromPhone(context, from: _from ?? '', to: _to),
                  ),
                ),
                FilledButton.icon(
                  key: const Key('trGo'),
                  onPressed: _busy ? null : () => _translate(),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.translate, size: 18),
                  label: Text(_busy ? 'Перевожу…' : 'Перевести'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _mic(_other),
                const SizedBox(width: 8),
                _mic('ru'),
                IconButton(
                  key: const Key('trAloud'),
                  tooltip: _aloud
                      ? 'Сказанное переводится вслух'
                      : 'Сказанное переводится только текстом',
                  icon: Icon(_aloud ? Icons.volume_up : Icons.volume_off),
                  onPressed: () {
                    context.app.keepView('trAloud', !_aloud);
                    setState(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: _out,
              builder: (context, _) => _out.text.isEmpty
                  ? Text(
                      'Переводит сам телефон, текст никуда не отправляется. '
                      'Интернет нужен один раз, чтобы скачать язык.',
                      style: TextStyle(color: NColors.textDim),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('trOut'),
                          controller: _out,
                          minLines: 4,
                          maxLines: null,
                          decoration: InputDecoration(
                            border: box,
                            labelText: translateLangs[_to],
                          ),
                        ),
                        Wrap(
                          children: [
                            if (spokenLangs.contains(_to))
                              _sayButton('trSay', _out, _to),
                            TextButton.icon(
                              key: const Key('trLarge'),
                              icon: const Icon(Icons.zoom_out_map, size: 18),
                              label: const Text('Крупно'),
                              onPressed: _large,
                            ),
                            TextButton.icon(
                              key: const Key('trCopy'),
                              icon: const Icon(Icons.copy, size: 18),
                              label: const Text('Копировать'),
                              onPressed: () async {
                                await context.services.copy(_out.text);
                                if (context.mounted) {
                                  showSnack(context, 'Скопировано');
                                }
                              },
                            ),
                            // Straight it goes from a language to a
                            // language: by way of English it may come out
                            // better, or worse.
                            if (_smart && _source != 'en' && _to != 'en')
                              TextButton.icon(
                                key: const Key('trOther'),
                                icon: const Icon(Icons.alt_route, size: 18),
                                label: const Text('Перевести иначе'),
                                onPressed: _busy
                                    ? null
                                    : () => _translate(around: true),
                              ),
                            TextButton.icon(
                              key: const Key('trNote'),
                              icon: const Icon(Icons.note_add, size: 18),
                              label: const Text('В новую заметку'),
                              onPressed: _toNote,
                            ),
                          ],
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
