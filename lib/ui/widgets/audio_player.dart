import 'package:material_ui/material_ui.dart';

import '../../data/lyrics.dart';
import '../../data/models.dart';
import '../../editor/sound_editor_screen.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../navigation.dart' show openNode;
import 'attachments_view.dart';
import 'lyrics_view.dart';
import 'media_grid.dart';
import 'now_playing.dart';
import 'quiet_builder.dart';
import 'media_notes.dart';
import 'gallery_home.dart';
import 'media_gallery.dart';
import 'sounds_tab.dart' show pickSounds;

/// Opens the big player of what plays now.
Future<void> openAudioPlayer(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const AudioPlayerScreen()),
);

String fmtTime(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

String soundTitle(String name) => name.replaceFirst(RegExp(r'\.\w+$'), '');

/// The whole player: the queue, how it goes on, speed, sleep timer, A–B
/// and own marks. Everything works on [NowPlaying], so the small bar and
/// the note's tile show the same.
class AudioPlayerScreen extends StatefulWidget {
  const AudioPlayerScreen({super.key});

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  final _np = NowPlaying.instance;

  /// Under another screen it is not in sight: the bar at the bottom shows
  /// what plays then.
  bool _seen = false;
  void _see(bool on) {
    if (on == _seen) return;
    _seen = on;
    on ? _np.show(NowPlaying.bigPlayer) : _np.hide(NowPlaying.bigPlayer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _see(TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _see(false);
    super.dispose();
  }

  /// Where the finger is while seeking: the sound jumps on release.
  double? _drag;

  /// Subtitles on: kept while the app runs.
  static bool _cc = true;

  /// The text of what plays, read again when the sound or its text file
  /// changes.
  String? _textKey;
  List<LyricLine> _lines = const [];
  Node? _note;

  void _loadText(BuildContext context) {
    final t = _np.track;
    final n = t == null ? null : noteOfTrack(context, t);
    final f = n == null ? null : lyricsFileOf(n, t!.attachment);
    final key = '${t?.attachment.id}|${f?.id}|${f?.size}|${f?.name}';
    _note = n;
    if (key == _textKey) return;
    _textKey = key;
    _lines = const [];
    if (n == null || f == null) return;
    final v = context.vault;
    v.readLyrics(n, t!.attachment).then((text) {
      if (mounted && _textKey == key) {
        setState(() => _lines = parseLyrics(text ?? ''));
      }
    });
  }

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: Listenable.merge([_np, context.vault]),
    builder: (context, _) {
      _loadText(context);
      final a = _np.current;
      if (a == null) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Text(
              'Ничего не играет',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(
            _np.from.isEmpty ? 'Звук' : _np.from,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (_lines.isNotEmpty)
              IconButton(
                key: const Key('audioCc'),
                tooltip: _cc ? 'Субтитры: выкл' : 'Субтитры: вкл',
                icon: Icon(
                  _cc ? Icons.closed_caption : Icons.closed_caption_off,
                  color: _cc ? NColors.yellow : null,
                ),
                onPressed: () => setState(() => _cc = !_cc),
              ),
            if (_note != null) FavoriteButton(attachment: a),
            IconButton(
              key: const Key('audioQueue'),
              tooltip: 'Очередь',
              icon: Badge(
                isLabelVisible: _np.isQueue,
                label: Text('${_np.queueLength}'),
                child: const Icon(Icons.queue_music),
              ),
              onPressed: () => showQueueSheet(context),
            ),
            if (_note case final n?)
              PopupMenuButton<String>(
                key: const Key('audioMore'),
                onSelected: (k) => _more(context, k, n, a),
                itemBuilder: (c) => const [
                  PopupMenuItem(
                    key: Key('audioPlaylist'),
                    value: 'playlist',
                    child: Text('В плейлист'),
                  ),
                  PopupMenuItem(
                    key: Key('audioEdit'),
                    value: 'edit',
                    child: Text('Изменить'),
                  ),
                  PopupMenuItem(
                    value: 'open',
                    child: Text('Заметки, где он есть'),
                  ),
                  PopupMenuItem(
                    key: Key('audioInfo'),
                    value: 'info',
                    child: Text('Сведения'),
                  ),
                ],
              ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - 24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _cover(box.maxHeight),
                    const SizedBox(height: 18),
                    Text(
                      soundTitle(a.name),
                      key: const Key('audioTitle'),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_note case final n?) _where(context, n, a),
                    if (_np.isQueue)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${_np.queueIndex + 1} из ${_np.queueLength}',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                    _text(context, a),
                    if (_np.resumedFrom != null) _resumed(),
                    const SizedBox(height: 12),
                    _seekBar(context),
                    _mainButtons(),
                    const SizedBox(height: 8),
                    _modeButtons(context),
                    if (_np.sleepOn || _np.a != null) _status(),
                    if (_np.marks.isNotEmpty) _marks(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Future<void> _more(
    BuildContext context,
    String what,
    Node n,
    Attachment a,
  ) async {
    switch (what) {
      case 'playlist':
        await pickAlbumFor(context, [(n, a)]);
      case 'open':
        await showMediaNotes(context, a);
      case 'info':
        final d = _np.duration;
        final open = await showFileFacts(
          context,
          n,
          a,
          () async => [
            if (d > Duration.zero) (Icons.schedule, 'Длится', fmtTime(d)),
          ],
        );
        if (open && context.mounted) await openNode(context, n);
      case 'edit':
        final r = await editSound(context, n, a);
        // Another sound now: the player starts anew with it.
        if (r != null && !r.fresh && context.mounted) {
          await Navigator.maybePop(context);
        }
    }
  }

  /// The note the sound is in: a tap shows them all, as with a photo.
  Widget _where(BuildContext context, Node n, Attachment a) {
    final more = openNotesWith(context.vault, a).length - 1;
    return TextButton.icon(
      key: const Key('audioNotes'),
      icon: const Icon(Icons.description_outlined, size: 18),
      label: Text(
        '${n.displayTitle}${more > 0 ? ' и ещё $more' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onPressed: () => showMediaNotes(context, a),
    );
  }

  Widget _cover(double height) {
    final side = (height * 0.28).clamp(90.0, 220.0);
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Icon(
        Icons.music_note,
        size: side * 0.45,
        color: _np.playing ? NColors.yellow : NColors.textDim,
      ),
    );
  }

  /// The line said now (and the next), or a way to add the text.
  Widget _text(BuildContext context, Attachment a) {
    final n = _note;
    if (n == null) return const SizedBox.shrink();
    if (_lines.isEmpty) {
      return TextButton.icon(
        key: const Key('audioAddText'),
        icon: const Icon(Icons.subtitles_outlined, size: 18),
        label: const Text('Добавить текст'),
        onPressed: () => openLyricsEditor(context, n, a),
      );
    }
    if (!_cc) return const SizedBox(height: 8);
    final i = lineAt(_lines, _np.position);
    final isTimed = timed(_lines);
    final now = isTimed ? (i >= 0 ? _lines[i].text : '♪') : _lines.first.text;
    final next = isTimed
        ? (i + 1 < _lines.length ? _lines[i + 1].text : '')
        : (_lines.length > 1 ? _lines[1].text : '');
    return InkWell(
      key: const Key('audioLyrics'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => showLyricsSheet(context, n, a, _lines),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Column(
          children: [
            Text(
              now,
              key: const Key('audioLyricNow'),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: NColors.yellow,
              ),
            ),
            if (next.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  next,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                isTimed ? 'весь текст' : 'весь текст · время не расставлено',
                style: TextStyle(color: NColors.textDim, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resumed() => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Container(
      padding: const EdgeInsets.only(left: 14),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Продолжаю с ${fmtTime(_np.resumedFrom!)}'),
          TextButton(
            key: const Key('audioFromStart'),
            onPressed: () {
              _np.resumedFrom = null;
              _np.seek(Duration.zero);
            },
            child: const Text('С НАЧАЛА'),
          ),
        ],
      ),
    ),
  );

  Widget _seekBar(BuildContext context) {
    final max = _np.duration.inMilliseconds.toDouble();
    final pos = _drag ?? _np.position.inMilliseconds.toDouble();
    final at = Duration(milliseconds: pos.round());
    return Column(
      children: [
        SizedBox(
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (max > 0)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: CustomPaint(
                      painter: _Ticks(
                        marks: _np.marks,
                        a: _np.a?.inMilliseconds,
                        b: _np.b?.inMilliseconds,
                        max: max,
                      ),
                    ),
                  ),
                ),
              Slider(
                key: const Key('audioSeek'),
                value: max > 0 ? pos.clamp(0, max) : 0,
                max: max > 0 ? max : 1,
                onChanged: max > 0 ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: (v) {
                  setState(() => _drag = null);
                  _np.seek(Duration(milliseconds: v.round()));
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              Text(fmtTime(at), style: TextStyle(color: NColors.textDim)),
              const Spacer(),
              Text(
                max > 0 ? '−${fmtTime(_np.duration - at)}' : '',
                style: TextStyle(color: NColors.textDim),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _mainButtons() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [
      IconButton(
        key: const Key('audioPrev'),
        tooltip: 'Предыдущий / в начало',
        iconSize: 34,
        icon: const Icon(Icons.skip_previous),
        onPressed: _np.previous,
      ),
      IconButton(
        key: const Key('audioBack10'),
        tooltip: '10 секунд назад',
        iconSize: 30,
        icon: const Icon(Icons.replay_10),
        onPressed: () => _np.seekBy(const Duration(seconds: -10)),
      ),
      IconButton(
        key: const Key('audioPlay'),
        tooltip: _np.playing ? 'Пауза' : 'Играть',
        iconSize: 72,
        icon: Icon(
          _np.playing ? Icons.pause_circle_filled : Icons.play_circle_filled,
          color: NColors.yellow,
        ),
        onPressed: _np.toggle,
      ),
      IconButton(
        key: const Key('audioFwd10'),
        tooltip: '10 секунд вперёд',
        iconSize: 30,
        icon: const Icon(Icons.forward_10),
        onPressed: () => _np.seekBy(const Duration(seconds: 10)),
      ),
      IconButton(
        key: const Key('audioNext'),
        tooltip: 'Следующий',
        iconSize: 34,
        icon: const Icon(Icons.skip_next),
        onPressed: _np.isQueue ? _np.next : null,
      ),
    ],
  );

  /// One line of small buttons, each with a word under it: what is on is
  /// yellow, so the state is seen without opening anything.
  Widget _modeButtons(BuildContext context) {
    final r = _np.repeat;
    return Row(
      children: [
        Expanded(
          child: _Mode(
            key: const Key('audioRepeat'),
            icon: r == NpRepeat.one ? Icons.repeat_one : Icons.repeat,
            label: switch (r) {
              NpRepeat.off => 'Дальше',
              NpRepeat.all => 'Список',
              NpRepeat.one => 'Один',
            },
            on: r != NpRepeat.off,
            onTap: () {
              final next = NpRepeat.values[(r.index + 1) % 3];
              _np.setRepeat(next);
              _say('${next.label}: ${next.hint}');
            },
          ),
        ),
        Expanded(
          child: _Mode(
            key: const Key('audioShuffle'),
            icon: Icons.shuffle,
            label: 'Вразброс',
            on: _np.shuffle,
            onTap: _np.isQueue
                ? () {
                    _np.setShuffle(!_np.shuffle);
                    _say(_np.shuffle ? 'Вперемешку' : 'По порядку');
                  }
                : null,
          ),
        ),
        Expanded(
          child: _Mode(
            key: const Key('audioRate'),
            icon: Icons.speed,
            label: rateLabel(_np.rate),
            on: _np.rate != 1,
            onTap: () => _pickRate(context),
          ),
        ),
        Expanded(
          child: _Mode(
            key: const Key('audioSleep'),
            icon: Icons.bedtime_outlined,
            label: _sleepLabel(),
            on: _np.sleepOn,
            onTap: () => _pickSleep(context),
          ),
        ),
        Expanded(
          child: _Mode(
            key: const Key('audioAB'),
            icon: Icons.compare_arrows,
            label: _np.a == null
                ? 'A–B'
                : _np.b == null
                ? 'Ставь B'
                : 'A–B вкл',
            on: _np.a != null,
            onTap: () {
              final hadB = _np.b != null;
              _np.abStep();
              _say(
                _np.b != null
                    ? 'Кусок ${fmtTime(_np.a!)}–${fmtTime(_np.b!)} по кругу'
                    : _np.a != null
                    ? 'A поставлена — нажмите ещё раз в конце куска'
                    : hadB
                    ? 'A–B выключено'
                    : 'B должна быть после A',
              );
            },
          ),
        ),
        Expanded(
          child: _Mode(
            key: const Key('audioMark'),
            icon: Icons.bookmark_add_outlined,
            label: 'Метка',
            on: false,
            onTap: () async {
              final ok = await _np.addMark();
              _say(
                ok ? 'Метка на ${fmtTime(_np.position)}' : 'Метка тут уже есть',
              );
            },
          ),
        ),
      ],
    );
  }

  String _sleepLabel() {
    if (_np.sleepEndOfTrack) return 'До конца';
    final left = _np.sleepLeft;
    if (left == null) return 'Сон';
    return fmtTime(left);
  }

  Widget _status() {
    final parts = [
      if (_np.sleepEndOfTrack)
        'Остановлю в конце этого трека'
      else if (_np.sleepLeft != null)
        'Остановлю через ${fmtTime(_np.sleepLeft!)}, под конец тише',
      if (_np.a != null && _np.b != null)
        'По кругу ${fmtTime(_np.a!)}–${fmtTime(_np.b!)}'
      else if (_np.a != null)
        'A на ${fmtTime(_np.a!)}',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        parts.join(' · '),
        key: const Key('audioStatus'),
        textAlign: TextAlign.center,
        style: TextStyle(color: NColors.textDim, fontSize: 13),
      ),
    );
  }

  Widget _marks() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      children: [
        Text(
          'Метки · нажать — перейти, удержать — убрать',
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            for (final m in _np.marks)
              GestureDetector(
                onLongPress: () {
                  _np.removeMark(m);
                  _say('Метка убрана');
                },
                child: ActionChip(
                  key: Key('audioMarkAt_$m'),
                  avatar: const Icon(Icons.bookmark, size: 16),
                  label: Text(fmtTime(Duration(milliseconds: m))),
                  onPressed: () => _np.seek(Duration(milliseconds: m)),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  void _say(String msg) => Toasts.instance.show(msg);

  Future<void> _pickRate(BuildContext context) async {
    final r = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Скорость', style: TextStyle(fontSize: 16)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final r in playbackRates)
                      ChoiceChip(
                        key: Key('audioRate_$r'),
                        label: Text(rateLabel(r)),
                        selected: _np.rate == r,
                        onSelected: (_) => Navigator.pop(c, r),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (r != null) await _np.setRate(r);
  }

  Future<void> _pickSleep(BuildContext context) async {
    final r = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Таймер сна'),
                subtitle: Text('Под конец звук плавно стихает'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in const [5, 15, 30, 45, 60, 90])
                      ActionChip(
                        key: Key('sleep_$m'),
                        avatar: const Icon(Icons.timer_outlined, size: 18),
                        label: Text('$m мин'),
                        onPressed: () => Navigator.pop(c, m),
                      ),
                  ],
                ),
              ),
              ListTile(
                key: const Key('sleep_end'),
                leading: const Icon(Icons.last_page),
                title: const Text('В конце этого трека'),
                onTap: () => Navigator.pop(c, 'end'),
              ),
              if (_np.sleepOn)
                ListTile(
                  key: const Key('sleep_off'),
                  leading: const Icon(Icons.close),
                  title: const Text('Выключить таймер'),
                  onTap: () => Navigator.pop(c, 'off'),
                ),
            ],
          ),
        ),
      ),
    );
    switch (r) {
      case int m:
        _np.sleepIn(Duration(minutes: m));
        _say('Остановлю через $m мин');
      case 'end':
        _np.sleepAtEndOfTrack();
        _say('Остановлю в конце трека');
      case 'off':
        _np.cancelSleep();
        _say('Таймер выключен');
    }
  }
}

class _Mode extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;
  const _Mode({
    super.key,
    required this.icon,
    required this.label,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = onTap == null
        ? NColors.textDim.withValues(alpha: 0.4)
        : on
        ? NColors.yellow
        : NColors.textDim;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Icon(icon, color: c),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: c),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Own marks and the A–B piece over the seek bar.
class _Ticks extends CustomPainter {
  final List<int> marks;
  final int? a, b;
  final double max;
  _Ticks({required this.marks, this.a, this.b, required this.max});

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    double x(int ms) => size.width * (ms / max).clamp(0, 1);
    if (a != null) {
      final p = Paint()..color = NColors.yellow.withValues(alpha: 0.35);
      final right = b == null ? x(a!) + 2 : x(b!);
      canvas.drawRect(Rect.fromLTRB(x(a!), y - 6, right, y + 6), p);
    }
    final m = Paint()
      ..color = NColors.yellow
      ..strokeWidth = 2;
    for (final ms in marks) {
      canvas.drawLine(Offset(x(ms), y - 9), Offset(x(ms), y - 4), m);
    }
  }

  @override
  bool shouldRepaint(_Ticks old) =>
      old.marks != marks || old.a != a || old.b != b || old.max != max;
}

/// The queue: tap to play, drag to reorder, × to take out, and keep it as
/// a playlist of the gallery.
Future<void> showQueueSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
      child: const _QueueSheet(),
    ),
  ),
);

class _QueueSheet extends StatelessWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context) {
    final np = NowPlaying.instance;
    return ListenableBuilder(
      listenable: np,
      builder: (context, _) {
        final q = np.queue;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Очередь · ${q.length}'),
              subtitle: const Text('Тяните за ≡, чтобы поменять порядок'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('queueAdd'),
                    tooltip: 'Добавить звуки',
                    icon: const Icon(Icons.add),
                    onPressed: () => _add(context),
                  ),
                  IconButton(
                    key: const Key('queueSave'),
                    tooltip: 'Очередь — в плейлист',
                    icon: const Icon(Icons.playlist_add),
                    onPressed: q.isEmpty ? null : () => _save(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: q.length,
                onReorderItem: np.move,
                itemBuilder: (c, i) {
                  final t = q[i];
                  final now = i == np.queueIndex;
                  return ListTile(
                    key: ValueKey('queueItem_${t.attachment.id}_$i'),
                    leading: ReorderableDragStartListener(
                      index: i,
                      child: const Icon(Icons.drag_handle),
                    ),
                    title: Text(
                      soundTitle(t.attachment.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: now ? NColors.yellow : null,
                        fontWeight: now ? FontWeight.w600 : null,
                      ),
                    ),
                    subtitle: t.from.isEmpty
                        ? null
                        : Text(
                            t.from,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: IconButton(
                      key: Key('queueRemove_$i'),
                      tooltip: 'Убрать из очереди',
                      icon: const Icon(Icons.close),
                      onPressed: () => np.removeAt(i),
                    ),
                    onTap: () => np.jump(i),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  /// The queue in its order, put into a playlist: references, no file is
  /// copied.
  Future<void> _save(BuildContext context) => pickAlbumFor(
    context,
    eachOnce([
      for (final t in NowPlaying.instance.queue)
        if (noteOfTrack(context, t) case final n?) (n, t.attachment),
    ]),
  );

  Future<void> _add(BuildContext context) async {
    final np = NowPlaying.instance;
    final got = await pickSounds(
      context,
      title: 'В очередь',
      have: {for (final t in np.queue) t.attachment.id},
    );
    if (got != null) np.addToQueue(tracksOf(got));
  }
}

/// Tracks of gallery sounds: files are made (decrypted) only as each comes
/// up.
List<NpTrack> tracksOf(Iterable<MediaItem> items) => [
  for (final (n, a) in items) NpTrack(a, from: n.displayTitle, noteId: n.id),
];
