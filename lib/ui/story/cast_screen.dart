import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/speech.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../../services/directed.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'score_screen.dart';
import 'voiced_tile.dart';
import 'voices_screen.dart';

String voiceName(String id) => VoiceStore.info(id)?.name ?? 'не выбран';

/// «Голос «Вера», быстрее, выше».
String roleLabel(VoiceRole r) {
  final gone =
      VoiceStore.instance.ready && !VoiceStore.instance.have.contains(r.voice);
  final other = gone ? VoiceStore.instance.orOther(r.voice) : null;
  return [
    voiceName(r.voice),
    if (other != null) 'убран, читает ${voiceName(other)}',
    if (r.speed != 1) r.speed > 1 ? 'быстрее' : 'медленнее',
    if (r.pitch != 1) r.pitch > 1 ? 'выше' : 'ниже',
  ].join(', ');
}

String linesLabel(int n) => '$n ${manyWord(n, 'реплика', 'реплики', 'реплик')}';

Future<void> _keepCast(Vault vault, Node node, Cast cast) async {
  await saveCast(vault, node, cast);
  final r = ReadAloud.instance;
  final said = r.nodeId == null ? null : vault.get(r.nodeId!);
  if (said != null &&
      (said == node || castHome(vault, said) == (cast.home ?? node))) {
    await r.refresh();
  }
}

/// Who speaks in the story and with what voice. They are found in the text
/// and kept in the story itself: no notes are made of them.
class CastScreen extends StatefulWidget {
  final String nodeId;

  /// The part open now: another voice may be given just for it.
  final String? part;
  const CastScreen({super.key, required this.nodeId, this.part});

  @override
  State<CastScreen> createState() => _CastScreenState();
}

class _CastScreenState extends State<CastScreen> {
  late final Vault _vault = context.vault;
  late final Node node = _vault.get(widget.nodeId)!;
  Cast? _cast;
  bool _asked = false;
  final _chosen = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final services = context.services;
    unawaited(() async {
      if (VoiceStore.instance.dir == null) {
        await VoiceStore.instance.look(services);
      }
      await _gather();
    }());
  }

  Future<void> _gather() async {
    final c = await gatherCast(_vault, node);
    if (mounted) setState(() => _cast = c);
  }

  /// One set of voices for every story of the folder.
  Future<void> _share(Node folder) async {
    if (folder.data['cast'] is Map) {
      node.data.remove('castOwn');
    } else {
      shareCast(_vault, folder, from: node);
      await _vault.save(folder, touch: false);
    }
    await _vault.save(node, touch: false);
    await _again(
      'Теперь у всех рассказов папки «${folder.displayTitle}» одни голоса',
    );
  }

  /// This story leaves the common voices, beginning with a copy of them.
  Future<void> _ownVoices() async {
    node.data['castOwn'] = true;
    node.data['cast'] = _cast!.toJson();
    await _vault.save(node, touch: false);
    await _again('У этого рассказа теперь свои голоса');
  }

  Future<void> _again(String said) async {
    await _gather();
    final r = ReadAloud.instance;
    if (r.active) await r.refresh();
    if (mounted) showSnack(context, said);
  }

  /// Whose voices these are, and how to change that.
  Widget? _whose() {
    if (node.isFolder) {
      final n = storiesOfVoices(_vault, node).length;
      return ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: Text(
          'Для всей папки: $n ${manyWord(n, 'рассказ', 'рассказа', 'рассказов')}',
        ),
        subtitle: const Text(
          'И для тех, что добавите потом. Свои голоса у отдельного рассказа '
          'можно поставить в нём самом',
        ),
      );
    }
    final home = _cast!.home;
    if (home != null && home != node) {
      return ListTile(
        key: const Key('castOwn'),
        leading: const Icon(Icons.folder_outlined),
        title: Text('Голоса папки «${home.displayTitle}»'),
        subtitle: const Text(
          'Изменения здесь действуют на все её рассказы. Нажмите, чтобы '
          'сделать этому рассказу свои',
        ),
        onTap: _ownVoices,
      );
    }
    final folder =
        [
          for (final f in _vault.path(node.parentId).reversed)
            if (f.data['cast'] is Map) f,
        ].firstOrNull ??
        _vault.get(node.parentId);
    if (folder == null) return null;
    return ListTile(
      key: const Key('castShare'),
      leading: const Icon(Icons.folder_copy_outlined),
      title: Text(
        folder.data['cast'] is Map
            ? 'Вернуть голоса папки «${folder.displayTitle}»'
            : 'Эти голоса — для всей папки «${folder.displayTitle}»',
      ),
      subtitle: const Text('Одни настройки на все её рассказы'),
      onTap: () => _share(folder),
    );
  }

  Future<void> _keep() async {
    setState(() {});
    await _keepCast(_vault, node, _cast!);
  }

  Future<void> _voice(List<String> who, String name) async {
    final done = await pickRole(
      context,
      _cast!,
      who,
      name,
      node: node,
      part: widget.part,
    );
    if (!mounted) return;
    if (done) _chosen.clear();
    await _keep();
  }

  /// «Глава 5: Роман» after the usual voice.
  String _elsewhere(String who) => [
    for (final MapEntry(:key, :value) in _cast!.places.entries)
      if (value[who] case final r?)
        '\n${placeLabel(node, key)}: '
            '${r.voice.isEmpty ? 'как у остальных' : voiceName(r.voice)}',
  ].join();

  Future<void> _voiceForChosen() async {
    final all = [for (final id in _chosen) ?_cast!.byId(id)];
    if (all.isEmpty) return;
    await _voice([
      for (final p in all) p.id,
    ], all.map((p) => p.name).join(', '));
  }

  Future<void> _join() async {
    final c = _cast!;
    // The one who speaks most keeps the name.
    final ids = [
      for (final p in c.people)
        if (_chosen.contains(p.id)) p.id,
    ];
    final before = c.toJson();
    c.join(ids);
    _chosen.clear();
    await _keep();
    await _gather();
    if (!mounted) return;
    Toasts.instance.show(
      'Теперь это один персонаж: ${c.byId(ids.first)?.name}',
      action: ToastAction('ОТМЕНИТЬ', () async {
        if (_vault.isDisposed) return;
        final home = c.home ?? node;
        home.data['cast'] = before;
        await _vault.save(home, touch: false);
        await ReadAloud.instance.refresh();
        if (mounted) await _gather();
      }),
    );
  }

  Future<void> _add() async {
    final name = await promptText(
      context,
      'Имя персонажа',
      hint: 'Аки, Акико, сестра',
      required: true,
    );
    if (name == null || !mounted) return;
    final names = [for (final n in name.split(',')) n.trim()]
        .where((n) => n.isNotEmpty)
        .toList();
    if (names.isEmpty) return;
    addPerson(_cast!, names);
    await _keep();
    await _gather();
  }

  Future<void> _person(Person p) async {
    final names = TextEditingController(text: [p.name, ...p.also].join(', '));
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            12 + MediaQuery.viewInsetsOf(c).bottom,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('personNames'),
                    controller: names,
                    decoration: const InputDecoration(
                      labelText: 'Имя и как ещё зовут в тексте',
                      helperText: 'Через запятую: Маша, Мария, сестра',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (v, label) in const [
                        (true, 'Она'),
                        (false, 'Он'),
                        (null, 'Неизвестно'),
                      ])
                        ChoiceChip(
                          key: Key('person_$v'),
                          label: Text(label),
                          selected: p.her == v,
                          onSelected: (_) => set(() => p.her = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    key: const Key('personVoice'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.record_voice_over_outlined),
                    title: const Text('Голос'),
                    subtitle: Text(_label(p)),
                    onTap: () => Navigator.pop(c, 'voice'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_remove_outlined),
                    title: const Text('Это не персонаж'),
                    subtitle: const Text('Убрать из списка'),
                    onTap: () => Navigator.pop(c, 'remove'),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      key: const Key('personKeep'),
                      onPressed: () => Navigator.pop(c, 'keep'),
                      child: const Text('Готово'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final l = [for (final n in names.text.split(',')) n.trim()]
        .where((n) => n.isNotEmpty)
        .toList();
    WidgetsBinding.instance.addPostFrameCallback((_) => names.dispose());
    if (!mounted) return;
    if (what == 'remove') {
      _cast!
        ..people.remove(p)
        ..not.add(p.id)
        ..fixes.removeWhere((_, v) => v == p.id);
    } else if (l.isNotEmpty) {
      p
        ..name = l.first
        ..also = l.skip(1).toList();
      // One of the names was another in the list: they are one now.
      final same = [
        for (final x in _cast!.people)
          if (x != p && l.any((n) => n.toLowerCase() == x.id)) x.id,
      ];
      if (same.isNotEmpty) _cast!.join([p.id, ...same]);
    }
    if (what == 'voice') {
      await _voice([p.id], p.name);
      if (!mounted) return;
    }
    await _keep();
    await _gather();
  }

  String _label(Person p) =>
      (p.role.voice.isEmpty
          ? 'как у всех остальных (${voiceName(_cast!.roleOf(p.id).voice)})'
          : roleLabel(p.role)) +
      _elsewhere(p.id);

  @override
  Widget build(BuildContext context) {
    final c = _cast;
    // In a story with the folder's voices: those of this story.
    final shared = c?.home != null && c!.home != node;
    int says(Person p) => shared ? c.here[p.id] ?? 0 : p.lines;
    final shown = [
      for (final p in c?.people ?? const <Person>[])
        if (!shared || p.own || says(p) > 0) p,
    ];
    final many = _chosen.isNotEmpty;
    return PopScope(
      canPop: !many,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(_chosen.clear);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            many
                ? 'Выбрано: ${_chosen.length}'
                : node.isFolder
                ? 'Голоса папки'
                : 'Голоса рассказа',
          ),
          actions: [
            if (!many)
              IconButton(
                key: const Key('castVoices'),
                tooltip: 'Скачать и убрать голоса',
                icon: const Icon(Icons.tune),
                onPressed: () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const VoicesScreen()),
                  );
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
        bottomNavigationBar: !many
            ? null
            : SafeArea(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Flexible(
                      child: TextButton.icon(
                        key: const Key('chosenVoice'),
                        icon: const Icon(Icons.record_voice_over_outlined),
                        label: const Text('Один голос'),
                        onPressed: _voiceForChosen,
                      ),
                    ),
                    Flexible(
                      child: TextButton.icon(
                        key: const Key('chosenJoin'),
                        icon: const Icon(Icons.merge),
                        label: const Text('Это один человек'),
                        onPressed: _chosen.length < 2 ? null : _join,
                      ),
                    ),
                  ],
                ),
              ),
        body: c == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  ?_whose(),
                  ListTile(
                    key: const Key('castAuthor'),
                    leading: const Icon(Icons.auto_stories_outlined),
                    title: const Text('Автор'),
                    subtitle: Text(roleLabel(c.author) + _elsewhere(byAuthor)),
                    onTap: () => _voice([byAuthor], 'Автор'),
                  ),
                  ListTile(
                    key: const Key('castThoughts'),
                    leading: const Icon(Icons.psychology_outlined),
                    title: const Text('Мысли'),
                    subtitle: Text(
                      (c.thoughts.voice.isEmpty
                              ? 'как автор, только тише'
                              : roleLabel(c.thoughts)) +
                          _elsewhere(byThoughts),
                    ),
                    onTap: () => _voice([byThoughts], 'Мысли'),
                  ),
                  if (!node.isFolder)
                    ListTile(
                      key: const Key('castLines'),
                      leading: const Icon(Icons.forum_outlined),
                      title: const Text('Кто что говорит'),
                      subtitle: const Text(
                        'Проверить реплики и поправить, где ошиблось',
                      ),
                      onTap: () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => LinesScreen(nodeId: node.id),
                          ),
                        );
                        if (mounted) await _gather();
                      },
                    ),
                  if (!node.isFolder)
                    ListTile(
                      key: const Key('castScore'),
                      leading: const Icon(Icons.theater_comedy_outlined),
                      title: const Text('Разметка'),
                      subtitle: Text(
                        scoreOf(node).isEmpty
                            ? 'Каким голосом, как и с какой паузой сказать '
                                  'отдельные фразы'
                            : 'Есть: ${scoreCount(node)}',
                      ),
                      onTap: () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ScoreScreen(nodeId: node.id),
                          ),
                        );
                        if (mounted) await _gather();
                      },
                    ),
                  VoicedTile(node: node),
                  _title('Персонажи'),
                  if (c.people.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'В тексте имён у реплик не нашлось. Добавьте '
                        'персонажа и отметьте его слова в «Кто что говорит».',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                  for (final p in shown)
                    ListTile(
                      key: Key('cast_${p.id}'),
                      selected: _chosen.contains(p.id),
                      leading: Icon(
                        _chosen.contains(p.id)
                            ? Icons.check_circle
                            : switch (p.her) {
                                true => Icons.face_3_outlined,
                                false => Icons.face_6_outlined,
                                null => Icons.person_outline,
                              },
                      ),
                      title: Text([p.name, ...p.also].join(', ')),
                      subtitle: Text(
                        '${says(p) == 0 ? 'пока молчит' : linesLabel(says(p))}'
                        ' · ${_label(p)}',
                      ),
                      onTap: () => many ? _tick(p) : _person(p),
                      onLongPress: () => _tick(p),
                    ),
                  if (shown.length < c.people.length)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      child: Text(
                        'Ещё ${c.people.length - shown.length} — в других '
                        'рассказах папки',
                        style: TextStyle(fontSize: 13, color: NColors.textDim),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('castAdd'),
                        icon: const Icon(Icons.person_add_outlined),
                        label: const Text('Добавить персонажа'),
                        onPressed: _add,
                      ),
                    ),
                  ),
                  _title('Все остальные'),
                  ListTile(
                    key: const Key('castWomen'),
                    leading: const Icon(Icons.groups_outlined),
                    title: const Text('Женщины и неизвестные'),
                    subtitle: Text(roleLabel(c.women) + _elsewhere(byWomen)),
                    onTap: () => _voice([byWomen], 'Остальные женщины'),
                  ),
                  ListTile(
                    key: const Key('castMen'),
                    leading: const Icon(Icons.groups_outlined),
                    title: const Text('Мужчины'),
                    subtitle: Text(roleLabel(c.men) + _elsewhere(byMen)),
                    onTap: () => _voice([byMen], 'Остальные мужчины'),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      'Персонажи найдены в тексте, отдельных заметок не '
                      'создаётся. Удержите нескольких, чтобы дать им один '
                      'голос или объединить.',
                      style: TextStyle(fontSize: 13, color: NColors.textDim),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  void _tick(Person p) => setState(
    () => _chosen.contains(p.id) ? _chosen.remove(p.id) : _chosen.add(p.id),
  );

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      t,
      style: TextStyle(color: context.accent, fontWeight: FontWeight.bold),
    ),
  );
}

/// A new one, with other names; its id is the name in small letters, as
/// the text would find it.
Person addPerson(Cast cast, List<String> names) {
  final id = names.first.toLowerCase().replaceAll('ё', 'е');
  cast.not.remove(id);
  final had = cast.byId(id);
  if (had != null) return had;
  final p = Person(id: id, name: names.first, also: names.skip(1).toList())
    ..own = true;
  cast.people.add(p);
  return p;
}

/// A voice, its speed and height, with a button to hear it.
/// A voice for [who] (one or several), and where it sounds so: written into
/// [cast]. True when chosen.
Future<bool> pickRole(
  BuildContext context,
  Cast cast,
  List<String> who,
  String name, {
  required Node node,
  String? part,
}) async {
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        _RoleSheet(cast: cast, who: who, name: name, node: node, part: part),
  );
  return done ?? false;
}

/// «Только Глава 5», «С Глава 5 и дальше», «Весь рассказ».
String placeLabel(Node node, String place) {
  if (place.isEmpty) return 'Везде';
  if (place == '*') return 'Весь этот рассказ';
  final from = place.startsWith('>');
  final id = from ? place.substring(1) : place;
  final parts = storyParts(node);
  final i = parts.indexWhere((s) => s.id == id);
  if (i < 0) return 'Удалённая часть';
  final name = partName(i, parts[i]);
  return from ? '«$name» и дальше' : 'Только «$name»';
}

class _RoleSheet extends StatefulWidget {
  final Cast cast;
  final List<String> who;
  final String name;
  final Node node;
  final String? part;
  const _RoleSheet({
    required this.cast,
    required this.who,
    required this.name,
    required this.node,
    this.part,
  });

  @override
  State<_RoleSheet> createState() => _RoleSheetState();
}

class _RoleSheetState extends State<_RoleSheet> {
  Cast get _cast => widget.cast;
  String get _first => widget.who.first;
  bool get _others => !_first.startsWith('*');
  late final _parts = widget.node.isFolder
      ? const <Section>[]
      : storyParts(widget.node);
  late String _part =
      _parts.where((s) => s.id == widget.part).firstOrNull?.id ??
      _parts.firstOrNull?.id ??
      '';

  /// Opened from a part that has its own voice: that one is changed.
  late String _place = widget.part == null
      ? ''
      : _cast.placeFor(_first, _part) ?? '';
  late VoiceRole _role = _of(_place);

  VoiceRole _of(String place) {
    final r =
        _cast.places[place]?[_first] ??
        switch (_first) {
          byAuthor => _cast.author,
          byThoughts => _cast.thoughts,
          byWomen => _cast.women,
          byMen => _cast.men,
          _ => _cast.byId(_first)?.role ?? VoiceRole(),
        };
    return VoiceRole(r.voice, r.speed, r.pitch);
  }

  /// Where the voice chosen sounds.
  Widget _where() {
    final shared = _cast.home != null && _cast.home != widget.node;
    final many = _parts.length > 1;
    if (!shared && !many) return const SizedBox();
    final own = [
      for (final MapEntry(:key, :value) in _cast.places.entries)
        if (value.containsKey(_first)) key,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Где так звучит',
            style: TextStyle(fontSize: 13, color: NColors.textDim),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final (key, place, label) in [
                ('all', '', shared ? 'Вся папка' : 'Везде'),
                if (shared) ('story', '*', 'Этот рассказ'),
                if (many) ('part', _part, 'Только эта часть'),
                if (many) ('from', '>$_part', 'С неё и дальше'),
              ])
                ChoiceChip(
                  key: Key('place_$key'),
                  label: Text(label),
                  selected: _place == place,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _place = place),
                ),
            ],
          ),
          if (many && _place.isNotEmpty && _place != '*')
            DropdownButton<String>(
              key: const Key('placePart'),
              isExpanded: true,
              value: _part,
              items: [
                for (final (i, s) in _parts.indexed)
                  DropdownMenuItem(
                    value: s.id,
                    child: Text(
                      partName(i, s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() {
                _place = _place.startsWith('>') ? '>$v' : v!;
                _part = v!;
              }),
            ),
          if (own.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final k in own)
                  InputChip(
                    key: Key('placeOwn_$k'),
                    label: Text(
                      '${placeLabel(widget.node, k)}: '
                      '${_of(k).voice.isEmpty ? 'как у остальных' : voiceName(_of(k).voice)}',
                    ),
                    visualDensity: VisualDensity.compact,
                    deleteButtonTooltipMessage: 'Убрать',
                    onPressed: () => setState(() {
                      _place = k;
                      final id = k.startsWith('>') ? k.substring(1) : k;
                      if (_parts.any((s) => s.id == id)) _part = id;
                      _role = _of(k);
                    }),
                    onDeleted: () => setState(() {
                      for (final w in widget.who) {
                        _cast.places[k]?.remove(w);
                      }
                      if (_place == k) {
                        _place = '';
                        _role = _of('');
                      }
                    }),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  bool _busy = false;

  Future<void> _hear() async {
    final store = VoiceStore.instance;
    if (!store.ready || !store.have.contains(_role.voice)) {
      return playSample(context, _role.voice);
    }
    final services = context.services;
    setState(() => _busy = true);
    await ReadAloud.instance.tryOut(
      services,
      'Привет! Вот так я буду читать.',
      _role,
    );
    if (mounted) setState(() => _busy = false);
  }

  Widget _slider(
    String key,
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> set,
  ) => Row(
    children: [
      SizedBox(width: 84, child: Text(label)),
      Expanded(
        child: Slider(
          key: Key(key),
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: ((max - min) / 0.05).round(),
          onChanged: (v) =>
              setState(() => set(double.parse(v.toStringAsFixed(2)))),
        ),
      ),
      SizedBox(
        width: 48,
        child: Text('${(value * 100).round()}%', textAlign: TextAlign.right),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final store = VoiceStore.instance;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Голос: ${widget.name}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17),
              ),
            ),
            Flexible(
              child: RadioGroup<String>(
                groupValue: _role.voice,
                onChanged: (v) => setState(() => _role.voice = v!),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (_others)
                      const RadioListTile(
                        key: Key('role_'),
                        value: '',
                        title: Text('Как у всех остальных'),
                      ),
                    // Those on the phone; the one chosen before stays in
                    // sight though it was taken away.
                    for (final v in VoiceStore.voices)
                      if (store.have.contains(v.id) || v.id == _role.voice)
                        RadioListTile(
                          key: Key('role_${v.id}'),
                          value: v.id,
                          title: Text(v.name),
                          subtitle: Text(
                            store.have.contains(v.id)
                                ? v.about
                                : store.orOther(v.id) == null
                                ? '${v.about} · не скачан'
                                : 'Не скачан, пока читает '
                                      '${voiceName(store.orOther(v.id)!)}',
                          ),
                          secondary: IconButton(
                            key: Key('roleHear_${v.id}'),
                            tooltip: 'Послушать',
                            icon: const Icon(Icons.play_circle_outline),
                            onPressed: () => playSample(context, v.id),
                          ),
                        ),
                    if (store.have.length < VoiceStore.voices.length)
                      ListTile(
                        key: const Key('roleMore'),
                        leading: const Icon(Icons.download_outlined),
                        title: Text(
                          store.have.isEmpty
                              ? 'Скачать голоса'
                              : 'Скачать ещё голоса',
                        ),
                        subtitle: Text(
                          store.have.isEmpty
                              ? 'На телефоне пока нет ни одного'
                              : [
                                  for (final v in VoiceStore.voices)
                                    if (!store.have.contains(v.id)) v.name,
                                ].join(', '),
                        ),
                        onTap: () async {
                          await Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const VoicesScreen(),
                            ),
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                  ],
                ),
              ),
            ),
            if (_role.voice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    _slider(
                      'roleSpeed',
                      'Скорость',
                      _role.speed,
                      0.7,
                      1.5,
                      (v) => _role.speed = v,
                    ),
                    _slider(
                      'rolePitch',
                      'Высота',
                      _role.pitch,
                      0.8,
                      1.25,
                      (v) => _role.pitch = v,
                    ),
                  ],
                ),
              ),
            _where(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  if (_role.voice.isNotEmpty && store.ready)
                    TextButton.icon(
                      key: const Key('roleTry'),
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow),
                      label: const Text('Как звучит'),
                      onPressed: _busy ? null : _hear,
                    ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('roleKeep'),
                    onPressed: () {
                      for (final w in widget.who) {
                        _cast.give(w, _role, _place);
                      }
                      Navigator.pop(context, true);
                    },
                    child: const Text('Выбрать'),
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

/// «Это говорит…»: a person's id, [byAuthor], [byOthers]; '' = as the app
/// thinks.
Future<String?> pickSpeaker(
  BuildContext context,
  Cast cast, {
  String? current,
  bool fixed = false,
}) async {
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Это говорит…')),
            for (final (id, name, icon) in [
              for (final p in cast.people) (p.id, p.name, Icons.person_outline),
              (
                byAuthor,
                'Никто: это слова автора',
                Icons.auto_stories_outlined,
              ),
              (byThoughts, 'Никто: это мысли', Icons.psychology_outlined),
              (byOthers, 'Кто-то другой', Icons.groups_outlined),
              ('+', 'Новый персонаж…', Icons.person_add_outlined),
              if (fixed) ('', 'Пусть решает приложение', Icons.undo),
            ])
              ListTile(
                key: Key('say_$id'),
                leading: Icon(icon),
                title: Text(name),
                selected: id == current,
                trailing: id == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, id),
              ),
          ],
        ),
      ),
    ),
  );
  if (r != '+' || !context.mounted) return r;
  final name = await promptText(context, 'Имя персонажа', required: true);
  if (name == null || name.trim().isEmpty) return null;
  return addPerson(cast, [name.trim()]).id;
}

/// Puts right who says the line with [key]; the ones after it follow.
Future<void> fixSpeaker(
  Vault vault,
  Node node,
  Cast cast,
  String key,
  String who,
) async {
  who.isEmpty ? cast.fixes.remove(key) : cast.fixes[key] = who;
  await _keepCast(vault, node, cast);
}

/// Every line someone says, with who it is taken to be.
class LinesScreen extends StatefulWidget {
  final String nodeId;
  const LinesScreen({super.key, required this.nodeId});

  @override
  State<LinesScreen> createState() => _LinesScreenState();
}

class _LinesScreenState extends State<LinesScreen> {
  late final Vault _vault = context.vault;
  late final Node node = _vault.get(widget.nodeId)!;
  late Cast _cast = castOf(_vault, node);
  List<Spoken>? _lines;
  bool _doubt = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_read());
  }

  Future<void> _read() async {
    final l = await linesOf(node, _cast);
    if (mounted) setState(() => _lines = l);
  }

  Future<void> _fix(Spoken s) async {
    final who = await pickSpeaker(
      context,
      _cast,
      current: s.talks ? s.who : byAuthor,
      fixed: _cast.fixes.containsKey(s.key),
    );
    if (who == null || !mounted) return;
    await fixSpeaker(_vault, node, _cast, s.key, who);
    _cast = castOf(_vault, node);
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final all = _lines;
    final talk = [
      for (final s in all ?? const <Spoken>[])
        if (s.talks || _cast.fixes.containsKey(s.key)) s,
    ];
    final doubt = talk.where((s) => !s.sure).length;
    final show = _doubt ? talk.where((s) => !s.sure).toList() : talk;
    final parts = storyParts(node);
    return Scaffold(
      appBar: AppBar(title: const Text('Кто что говорит')),
      body: all == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('linesAll'),
                        label: Text('Все · ${talk.length}'),
                        selected: !_doubt,
                        onSelected: (_) => setState(() => _doubt = false),
                      ),
                      ChoiceChip(
                        key: const Key('linesDoubt'),
                        label: Text('По догадке · $doubt'),
                        selected: _doubt,
                        onSelected: (_) => setState(() => _doubt = true),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Нажмите на реплику, если говорит не тот: соседние '
                    'пересчитаются.',
                    style: TextStyle(fontSize: 13, color: NColors.textDim),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: show.length,
                    itemBuilder: (_, i) {
                      final s = show[i];
                      final head = i == 0 || show[i - 1].part != s.part;
                      final who = !s.talks
                          ? 'Автор'
                          : _cast.byId(s.who)?.name ?? 'Кто-то другой';
                      final tile = ListTile(
                        key: Key('line_${s.part}_${s.item}'),
                        title: Text(
                          '$who${s.sure ? '' : ' ?'}',
                          style: TextStyle(
                            fontSize: 13,
                            color: s.sure ? context.accent : NColors.yellow,
                          ),
                        ),
                        subtitle: Text.rich(
                          TextSpan(
                            children: [
                              for (final b in s.bits)
                                TextSpan(
                                  text: '${b.text} ',
                                  style: TextStyle(
                                    color: b.speech
                                        ? Theme.of(context)
                                              .textTheme
                                              .bodyLarge
                                              ?.color
                                        : NColors.textDim,
                                    fontSize: 15,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        onTap: () => _fix(s),
                      );
                      if (!head || parts.length < 2) return tile;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                            child: Text(
                              partName(s.part, parts[s.part]),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          tile,
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
