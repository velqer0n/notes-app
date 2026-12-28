import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart' show Attachment;
import '../../data/parts.dart';
import '../../data/story.dart' show manyWord;
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show decryptToTemp, formatSize;
import 'made_file.dart';
import 'pick_inside.dart';
import 'split_source.dart';

/// «Разделить большой файл»: one picked on the phone.
Future<void> splitPicked(BuildContext context) async {
  final f = await context.services.pickPack();
  if (f == null) return;
  if (!context.mounted) return f.release();
  await splitFile(context, f);
}

/// Splits [f]; let go of once neither the screen nor its work needs it.
Future<void> splitFile(BuildContext context, PickedFile f) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => SplitScreen(f)),
    );

/// A file of a note: unlocked for as long as it is being split.
Future<void> splitAttachment(BuildContext context, Attachment a) async {
  if (!await roomFor(context, a.size) || !context.mounted) return;
  showSnack(context, 'Готовлю «${a.name}»…');
  final f = await decryptToTemp(context, a);
  Future<void> gone() async {
    if (await f.exists()) await f.delete();
  }

  if (!context.mounted) return gone();
  await splitFile(context, PickedFile(f, gone, name: a.name));
}

class SplitScreen extends StatefulWidget {
  final PickedFile file;
  const SplitScreen(this.file, {super.key});

  @override
  State<SplitScreen> createState() => _SplitScreenState();
}

class _SplitScreenState extends State<SplitScreen> {
  late final PlatformServices _services = context.services;
  bool _started = false;
  SplitSource? _src;
  String? _error;

  /// What was chosen: a preset or a size of one's own.
  int _limit = twoGb;
  SplitWay? _way;
  Set<int> _ticked = {};

  SplitPlan? _plan;
  String? _why;
  int _turn = 0;

  final _made = <int, File>{};
  File? _note;
  Directory? _dir;
  int? _busy;
  bool _all = false;

  /// The screen and each work that reads the file.
  int _users = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_open());
  }

  @override
  void dispose() {
    _free();
    super.dispose();
  }

  void _free() {
    if (--_users == 0) unawaited(widget.file.release());
  }

  Future<void> _open() async {
    _users++;
    try {
      final s = await SplitSource.open(
        _services,
        widget.file.file,
        widget.file.name,
        (check) => promptText(
          context,
          'Пароль от «${widget.file.name}»',
          hint: 'без него не видно, что внутри',
          obscure: true,
          required: true,
          ok: 'ОТКРЫТЬ',
          check: check,
        ),
      );
      if (!mounted) return;
      _src = s;
      _way = s.ways.first;
      // A file under the usual limit: half of it, to have something to show.
      if (s.size <= twoGb) _limit = _half(s.size);
      setState(() {});
      unawaited(_count());
    } catch (_) {
      if (mounted) setState(() => _error = 'Файл не читается');
    } finally {
      _free();
    }
  }

  static int _half(int size) {
    final n = (size / 2 / (1 << 20)).ceil() + 1;
    return (n < 1 ? 1 : n) << 20;
  }

  /// Deals the file out anew: something was chosen.
  Future<void> _count() async {
    final turn = ++_turn;
    setState(() {
      _plan = null;
      _why = null;
      _made.clear();
      _note = null;
      _dir = null;
    });
    if (_way == SplitWay.ticks && _ticked.isEmpty) {
      setState(() => _why = 'Отметьте, что положить отдельно');
      return;
    }
    _users++;
    try {
      final p = await _src!.plan(_way!, _limit, ticked: _ticked);
      if (mounted && turn == _turn) setState(() => _plan = p);
    } on PartsException catch (e) {
      if (mounted && turn == _turn) setState(() => _why = e.message);
    } catch (_) {
      if (mounted && turn == _turn) {
        setState(() => _why = 'Не получилось разделить так');
      }
    } finally {
      _free();
    }
  }

  Future<void> _tick() async {
    final r = await pickInside(context, _src!, _ticked);
    if (r == null || !mounted) return;
    setState(() => _ticked = r);
    await _count();
  }

  Future<void> _ownSize() async {
    final s = await promptText(
      context,
      'Размер части, МБ',
      hint: 'например, 500',
      initial: '${_limit >> 20}',
      keyboard: TextInputType.number,
      required: true,
      ok: 'ГОТОВО',
      check: (s) {
        final n = int.tryParse(s.trim());
        return n == null || n < 1 || n > 1 << 20 ? 'Число от 1' : null;
      },
    );
    if (s == null || !mounted) return;
    setState(() => _limit = int.parse(s.trim()) << 20);
    await _count();
  }

  Future<File> _make(
    int i,
    void Function(int) onBytes,
    bool Function() stopped,
  ) async {
    if (_made[i] case final f? when await f.exists()) return f;
    final dir = _dir ??= await madeFolder(_services);
    final turn = _turn;
    final f = await _plan!.make(i, dir, onBytes, stopped);
    if (turn == _turn) _made[i] = f;
    return f;
  }

  /// Part [i] made (if it was not) and given to [then].
  Future<void> _one(int i, Future<void> Function(File) then) async {
    final part = _plan!.parts[i];
    if (_made[i] case final f? when f.existsSync()) return then(f);
    if (!await roomFor(context, part.bytes) || !mounted) return;
    setState(() => _busy = i);
    _users++;
    try {
      final f = await partsWork(
        _services,
        'Делаю «${part.name}»',
        part.bytes * 2,
        (tell, stopped) =>
            _make(i, (n) => tell('Копирую и сверяю', n), stopped),
        said: (_) => 'Готово: «${part.name}»',
        after: (task, f) {
          if (mounted) return;
          task.actionLabel = 'ОТПРАВИТЬ';
          task.action = (c) => unawaited(c.services.shareFile(f));
        },
      );
      if (f != null && mounted) await then(f);
    } finally {
      _free();
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<File> _noteFile(
    void Function(int) onBytes,
    bool Function() stopped,
  ) async => _note ??= await _plan!.note!(
    _dir ??= await madeFolder(_services),
    onBytes,
    stopped,
  );

  /// All parts: [send] — together to another app, otherwise one by one
  /// into the phone's folder, each let go of once it is there.
  Future<void> _every({required bool send}) async {
    final plan = _plan!;
    final biggest = plan.parts.fold(0, (a, x) => x.bytes > a ? x.bytes : a);
    final sum = plan.parts.fold(0, (a, x) => a + x.bytes);
    if (!await roomFor(context, send ? sum : sum + biggest) || !mounted) {
      return;
    }
    setState(() => _all = true);
    _users++;
    try {
      final files = await partsWork<List<File>>(
        _services,
        'Делю «${widget.file.name}»',
        sum * 2,
        (tell, stopped) async {
          final out = <File>[];
          var before = 0;
          for (var i = 0; i < plan.parts.length; i++) {
            final f = await _make(
              i,
              (n) => tell('Часть ${i + 1} из ${plan.parts.length}', before + n),
              stopped,
            );
            if (send) {
              out.add(f);
            } else {
              await _services.saveToDevice(f, plan.parts[i].name, image: false);
              await f.delete();
              _made.remove(i);
            }
            before += plan.parts[i].bytes * 2;
            if (stopped()) throw const PartsStopped();
          }
          if (plan.note != null) {
            final f = await _noteFile(
              (_) => tell('Подсказка, как собрать', before),
              stopped,
            );
            if (send) {
              out.add(f);
            } else {
              await _services.saveToDevice(
                f,
                f.uri.pathSegments.last,
                image: false,
              );
            }
          }
          return out;
        },
        said: (_) => send
            ? 'Готово, частей: ${plan.parts.length}'
            : 'Сохранено в загрузки телефона, частей: ${plan.parts.length}',
        after: (task, files) {
          if (!send || mounted) return;
          task.actionLabel = 'ОТПРАВИТЬ';
          task.action = (c) => unawaited(c.services.shareFiles(files));
        },
      );
      if (send && files != null && mounted) await _services.shareFiles(files);
    } finally {
      _free();
      if (mounted) setState(() => _all = false);
    }
  }

  Future<void> _save(File f) async {
    final e = await saveMade(_services, f);
    if (e != null && mounted) showSnack(context, e);
  }

  bool get _working => _busy != null || _all;

  @override
  Widget build(BuildContext context) {
    final s = _src;
    return Scaffold(
      appBar: AppBar(title: const Text('Разделить файл')),
      body: _error != null
          ? Center(child: Text(_error!))
          : s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                _about(s),
                _title('Как делить'),
                for (final w in s.ways) _wayTile(s, w),
                _title('Не больше, чем'),
                _sizes(),
                ..._parts(),
              ],
            ),
      bottomNavigationBar: _plan == null || _plan!.parts.length < 2
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('splitSendAll'),
                        onPressed: _working ? null : () => _every(send: true),
                        child: const Text('Отправить все'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        key: const Key('splitSaveAll'),
                        onPressed: _working ? null : () => _every(send: false),
                        child: const Text('Сохранить все'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
    child: Text(
      t,
      style: TextStyle(color: context.accent, fontWeight: FontWeight.w600),
    ),
  );

  Widget _about(SplitSource s) {
    final l = s.inside.entries.toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(s.name, style: const TextStyle(fontSize: 17)),
          const SizedBox(height: 2),
          Text(
            [
              formatSize(s.size),
              if (s.isApp) 'установить можно после сборки',
            ].join(' · '),
            style: TextStyle(color: NColors.textDim),
          ),
          if (l.isEmpty && s.name.toLowerCase().endsWith('.notty'))
            const Text('Без пароля можно разделить только на куски'),
          if (l.isNotEmpty) const SizedBox(height: 8),
          for (final MapEntry(key: k, value: (n, bytes)) in l)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(partIcon(k), size: 18, color: NColors.textDim),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${k.label}: $n')),
                  Text(formatSize(bytes)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _wayTile(SplitSource s, SplitWay w) {
    final on = _way == w;
    return ListTile(
      key: Key('splitWay_${w.name}'),
      dense: true,
      enabled: !_working,
      selected: on,
      leading: Icon(
        on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
      ),
      title: Text(w.label, style: const TextStyle(fontSize: 15)),
      subtitle: Text(
        w == SplitWay.ticks && _ticked.isNotEmpty
            ? 'отмечено ${_ticked.length} из ${s.items.length}'
            : w == SplitWay.time
            ? '${w.about}; субтитры внутри файла не попадут'
            : w.about,
      ),
      trailing: w == SplitWay.ticks && on
          ? TextButton(
              key: const Key('splitTick'),
              onPressed: _working ? null : _tick,
              child: Text(_ticked.isEmpty ? 'ОТМЕТИТЬ' : 'ИЗМЕНИТЬ'),
            )
          : null,
      onTap: () {
        if (on) return;
        setState(() => _way = w);
        if (w == SplitWay.ticks && _ticked.isEmpty) {
          unawaited(_count().then((_) => mounted ? _tick() : null));
        } else {
          unawaited(_count());
        }
      },
    );
  }

  Widget _sizes() {
    void take(int n) {
      setState(() => _limit = n);
      unawaited(_count());
    }

    final own = _limit != twoGb && _limit != fourGb;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                key: const Key('split2'),
                label: const Text('2 ГБ'),
                selected: _limit == twoGb,
                onSelected: _working ? null : (_) => take(twoGb),
              ),
              ChoiceChip(
                key: const Key('split4'),
                label: const Text('4 ГБ'),
                selected: _limit == fourGb,
                onSelected: _working ? null : (_) => take(fourGb),
              ),
              ChoiceChip(
                key: const Key('splitOwn'),
                label: Text(own ? '${_limit >> 20} МБ' : 'Своё…'),
                selected: own,
                onSelected: _working ? null : (_) => unawaited(_ownSize()),
              ),
            ],
          ),
          Text(
            'Telegram берёт до 2 ГБ, с Premium до 4 ГБ. Части чуть меньше, '
            'чтобы точно прошли.',
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
        ],
      ),
    );
  }

  List<Widget> _parts() {
    final plan = _plan;
    if (_why != null) {
      return [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_why!, key: const Key('splitWhy')),
        ),
      ];
    }
    if (plan == null) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const CircularProgressIndicator(),
              if (_way == SplitWay.time) ...[
                const SizedBox(height: 12),
                const Text('Ищу, где можно разрезать…'),
              ],
            ],
          ),
        ),
      ];
    }
    final n = plan.parts.length;
    return [
      _title('$n ${manyWord(n, 'часть', 'части', 'частей')}'),
      if (n == 1)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Файл и так меньше. Чтобы разделить, возьмите размер поменьше.',
          ),
        )
      else ...[
        for (final (i, x) in plan.parts.indexed)
          ListTile(
            key: Key('splitPart_$i'),
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: context.accent.withValues(alpha: 0.2),
              child: Text('${i + 1}', style: const TextStyle(fontSize: 13)),
            ),
            title: Text(x.label.isEmpty ? x.name : x.label),
            subtitle: Text(
              [
                formatSize(x.bytes),
                for (final MapEntry(key: k, value: c) in x.counts.entries)
                  '${k.label.toLowerCase()}: $c',
                if (x.bytes > _limit) 'больше: короче не режется',
              ].join(' · '),
            ),
            trailing: _busy == i
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_made[i]?.existsSync() ?? false)
                        IconButton(
                          key: Key('splitDrop_$i'),
                          tooltip: 'Удалить готовую часть',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline),
                          onPressed: _working
                              ? null
                              : () async {
                                  await _made.remove(i)?.delete();
                                  if (mounted) setState(() {});
                                },
                        ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        key: Key('splitShare_$i'),
                        tooltip: 'Отправить',
                        icon: const Icon(Icons.share),
                        onPressed: _working
                            ? null
                            : () => _one(i, _services.shareFile),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        key: Key('splitSave_$i'),
                        tooltip: 'Сохранить на телефон',
                        icon: const Icon(Icons.download),
                        onPressed: _working ? null : () => _one(i, _save),
                      ),
                    ],
                  ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(switch (_way!) {
            SplitWay.pieces =>
              'Вместе с частями пойдёт подсказка, как собрать их без Notty.',
            SplitWay.time => 'Обратно: Настройки → Собрать из частей.',
            _ when _src!.pack != null =>
              'Пароль у всех частей тот же, записи есть в каждой. '
                  'Загружать можно по одной и в любом порядке.',
            _ => 'Каждая часть открывается сама.',
          }, style: TextStyle(color: NColors.textDim, fontSize: 13)),
        ),
      ],
    ];
  }
}

IconData partIcon(PartKind k) => switch (k) {
  PartKind.notes => Icons.notes,
  PartKind.photos => Icons.image_outlined,
  PartKind.videos => Icons.movie_outlined,
  PartKind.sounds => Icons.audiotrack,
  PartKind.files => Icons.insert_drive_file_outlined,
};
