import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/speech_text.dart' show spokenLrc;
import '../speech.dart' show hearWords;
import '../../data/lyrics.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'audio_player.dart';
import 'now_playing.dart';

/// The note a playing sound is in.
Node? noteOfTrack(BuildContext context, NpTrack t) {
  final v = context.vault;
  final byId = t.noteId == null ? null : v.get(t.noteId!);
  if (byId != null) return byId;
  for (final n in v.all) {
    if (n.attachments.any((a) => a.id == t.attachment.id)) return n;
  }
  return null;
}

/// The whole text: the line said now is bright and kept in sight; a tap on
/// a line with a time goes there.
Future<void> showLyricsSheet(
  BuildContext context,
  Node note,
  Attachment audio,
  List<LyricLine> lines,
) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.75,
    maxChildSize: 0.95,
    builder: (c, scroll) =>
        _LyricsSheet(note: note, audio: audio, lines: lines, scroll: scroll),
  ),
);

class _LyricsSheet extends StatefulWidget {
  final Node note;
  final Attachment audio;
  final List<LyricLine> lines;
  final ScrollController scroll;
  const _LyricsSheet({
    required this.note,
    required this.audio,
    required this.lines,
    required this.scroll,
  });

  @override
  State<_LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<_LyricsSheet> {
  final _np = NowPlaying.instance;
  final _keys = <int, GlobalKey>{};
  int _shown = -2;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _np,
    builder: (context, _) {
      final lines = widget.lines;
      final mine = _np.current?.id == widget.audio.id;
      final now = mine ? lineAt(lines, _np.position) : -1;
      if (now != _shown && now >= 0) {
        _shown = now;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final c = _keys[now]?.currentContext;
          if (c != null && c.mounted) {
            Scrollable.ensureVisible(
              c,
              alignment: 0.35,
              duration: const Duration(milliseconds: 250),
            );
          }
        });
      }
      return Column(
        children: [
          ListTile(
            title: Text(
              soundTitle(widget.audio.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              timed(lines)
                  ? 'Нажмите строку — перейти к ней'
                  : 'Времени у строк нет: «Расставить время»',
            ),
            trailing: TextButton.icon(
              key: const Key('lyricsEdit'),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Изменить'),
              onPressed: () {
                Navigator.pop(context);
                openLyricsEditor(context, widget.note, widget.audio);
              },
            ),
          ),
          Expanded(
            child: ListView(
              controller: widget.scroll,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
              children: [
                for (var i = 0; i < lines.length; i++)
                  InkWell(
                    key: _keys[i] ??= GlobalKey(),
                    onTap: lines[i].at == null
                        ? null
                        : () => _np.seek(lines[i].at!),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        lines[i].text,
                        key: Key('lyricsLine_$i'),
                        style: TextStyle(
                          fontSize: i == now ? 20 : 17,
                          fontWeight: i == now ? FontWeight.w600 : null,
                          color: i == now
                              ? NColors.yellow
                              : now >= 0 && i < now
                              ? NColors.textDim
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

Future<void> openLyricsEditor(
  BuildContext context,
  Node note,
  Attachment audio,
) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => LyricsEditScreen(note: note, audio: audio),
  ),
);

/// Paste or load the text of a sound; with times or without.
class LyricsEditScreen extends StatefulWidget {
  final Node note;
  final Attachment audio;
  const LyricsEditScreen({super.key, required this.note, required this.audio});

  @override
  State<LyricsEditScreen> createState() => _LyricsEditScreenState();
}

class _LyricsEditScreenState extends State<LyricsEditScreen> {
  final _text = TextEditingController();
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    context.vault.readLyrics(widget.note, widget.audio).then((t) {
      if (mounted && t != null) setState(() => _text.text = t);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _fromFile() async {
    final files = await context.services.pickFiles();
    if (files.isEmpty) return;
    final t = utf8.decode(
      await files.first.readAsBytes(),
      allowMalformed: true,
    );
    if (!mounted) return;
    setState(() => _text.text = t);
  }

  /// The words are heard behind; what is typed here stays as it is.
  Future<void> _hear() async {
    if (_text.text.trim().isNotEmpty &&
        !await confirm(
          context,
          'Расслышать заново?',
          message: 'Текст, который есть сейчас, заменится услышанным.',
          ok: 'ЗАМЕНИТЬ',
        )) {
      return;
    }
    if (!mounted) return;
    final r = await hearWords(context, widget.audio);
    if (r != null && mounted) setState(() => _text.text = spokenLrc(r));
  }

  Future<void> _save({bool sync = false}) async {
    final v = context.vault;
    final lines = parseLyrics(_text.text);
    // Kept as written when it had times; tidy lines otherwise.
    final text = timed(lines) && !_text.text.contains('-->')
        ? _text.text.trim()
        : timed(lines)
        ? toLrc(lines)
        : lines.map((l) => l.text).join('\n');
    await v.saveLyrics(widget.note, widget.audio, text);
    if (!mounted) return;
    if (sync && lines.isNotEmpty) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => LyricsSyncScreen(
            note: widget.note,
            audio: widget.audio,
            lines: lines,
          ),
        ),
      );
      return;
    }
    Navigator.pop(context);
    showSnack(
      context,
      text.isEmpty
          ? 'Текст убран'
          : timed(lines)
          ? 'Текст сохранён, идёт в такт'
          : 'Текст сохранён. Чтобы шёл в такт — «Расставить время»',
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = parseLyrics(_text.text);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Текст'),
        actions: [
          TextButton(
            key: const Key('lyricsSave'),
            onPressed: _save,
            child: const Text('СОХРАНИТЬ'),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                soundTitle(widget.audio.name),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Вставьте текст: строка — фраза. Подойдёт и с временем '
                '(.lrc «[01:02] слова» или субтитры .srt) — тогда сразу в такт.',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: TextField(
                  key: const Key('lyricsField'),
                  controller: _text,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'Банкай…',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  key: const Key('lyricsSyncStart'),
                  icon: const Icon(Icons.timer_outlined),
                  label: Text(
                    timed(lines)
                        ? 'Поправить время строк'
                        : 'Расставить время строк',
                  ),
                  onPressed: lines.isEmpty ? null : () => _save(sync: true),
                ),
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                key: const Key('lyricsHear'),
                icon: const Icon(Icons.hearing),
                label: const Text('Расслышать слова (русская речь)'),
                onPressed: _hear,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                key: const Key('lyricsFile'),
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Взять из файла (.lrc, .srt, .txt)'),
                onPressed: _fromFile,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Times by ear: the sound plays from the start, and a tap on the big
/// button says «this line starts now».
class LyricsSyncScreen extends StatefulWidget {
  final Node note;
  final Attachment audio;
  final List<LyricLine> lines;
  const LyricsSyncScreen({
    super.key,
    required this.note,
    required this.audio,
    required this.lines,
  });

  @override
  State<LyricsSyncScreen> createState() => _LyricsSyncScreenState();
}

class _LyricsSyncScreenState extends State<LyricsSyncScreen> {
  final _np = NowPlaying.instance;
  late final List<Duration?> _at = [for (final _ in widget.lines) null];
  int _i = 0;

  @override
  void initState() {
    super.initState();
    if (_np.current?.id == widget.audio.id) {
      _np.seek(Duration.zero);
      if (!_np.playing) _np.toggle();
    } else {
      _np.playTracks([
        NpTrack(widget.audio, from: widget.note.displayTitle),
      ], 0);
    }
  }

  void _mark() {
    if (_i >= _at.length) return;
    setState(() => _at[_i++] = _np.position);
    if (_i == _at.length) _done();
  }

  void _undo() {
    if (_i == 0) return;
    setState(() => _at[--_i] = null);
    final back = _i > 0 ? _at[_i - 1]! : Duration.zero;
    _np.seek(back);
  }

  Future<void> _done() async {
    final lines = [
      for (var k = 0; k < widget.lines.length; k++)
        LyricLine(widget.lines[k].text, _at[k] ?? _at[k - 1]),
    ];
    await context.vault.saveLyrics(widget.note, widget.audio, toLrc(lines));
    if (!mounted) return;
    Navigator.pop(context);
    showSnack(context, 'Время расставлено — текст идёт в такт');
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines;
    return ListenableBuilder(
      listenable: _np,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Расставить время'),
          actions: [
            if (_i > 0)
              TextButton(
                key: const Key('lyricsSyncDone'),
                onPressed: _done,
                child: const Text('ГОТОВО'),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Слушайте и жмите большую кнопку, когда начинается '
                  'жёлтая строка. Ошиблись — ↶ (шаг назад).',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (var k = 0; k < lines.length; k++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 52,
                              child: Text(
                                _at[k] == null ? '' : fmtTime(_at[k]!),
                                style: TextStyle(
                                  color: NColors.textDim,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                lines[k].text,
                                style: TextStyle(
                                  fontSize: k == _i ? 19 : 16,
                                  fontWeight: k == _i ? FontWeight.w600 : null,
                                  color: k == _i
                                      ? NColors.yellow
                                      : k < _i
                                      ? NColors.textDim
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('lyricsSyncPlay'),
                      iconSize: 40,
                      icon: Icon(
                        _np.playing ? Icons.pause_circle : Icons.play_circle,
                        color: NColors.yellow,
                      ),
                      onPressed: _np.toggle,
                    ),
                    IconButton(
                      key: const Key('lyricsSyncUndo'),
                      tooltip: 'Шаг назад',
                      iconSize: 30,
                      icon: const Icon(Icons.undo),
                      onPressed: _i == 0 ? null : _undo,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 64,
                        child: FilledButton(
                          key: const Key('lyricsSyncTap'),
                          onPressed: _i < lines.length ? _mark : null,
                          child: Text(
                            _i < lines.length
                                ? 'Строка ${_i + 1} — сейчас'
                                : 'Готово',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
