import 'package:material_ui/material_ui.dart';

import 'keep_typed.dart';
import '../../data/events.dart';
import '../../data/fights.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage, openImageViewer;
import 'event_view.dart' show winColor, lossColor;
import 'video_view.dart';

/// Under a battle: its marks (всухую, групповой, слив…) with why, and the
/// stages of the fight.
class FightExtras extends StatelessWidget {
  final Node event;
  final bool viewMode;
  const FightExtras({super.key, required this.event, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final tags = event.fightTags;
    final why = event.fightWhy;
    final phases = event.phases;
    final (n1, n2) = sideNames(event);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final options = [
      ...fightTagOptions,
      for (final t in tags)
        if (!fightTagOptions.contains(t)) t,
    ];
    Future<void> save() => vault.save(event);
    return Column(
      key: const Key('fightExtras'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!viewMode || tags.isNotEmpty) ...[
          const Divider(height: 16),
          Text('Метки боя', style: dim),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final t in viewMode ? tags : options)
                FilterChip(
                  key: Key('fightTag_$t'),
                  label: Text(t),
                  selected: tags.contains(t),
                  visualDensity: VisualDensity.compact,
                  onSelected: viewMode
                      ? null
                      : (on) async {
                          event.fightTags = on
                              ? [...tags, t]
                              : [...tags.where((x) => x != t)];
                          await save();
                        },
                ),
              if (!viewMode)
                ActionChip(
                  key: const Key('fightTagAdd'),
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('Своя'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final t = await promptText(
                      context,
                      'Своя метка боя',
                      hint: 'например: нечестный приём',
                    );
                    if (t == null || t.trim().isEmpty) return;
                    if (tags.contains(t.trim())) return;
                    event.fightTags = [...tags, t.trim()];
                    await save();
                  },
                ),
            ],
          ),
        ],
        if (why.isNotEmpty || (!viewMode && tags.isNotEmpty))
          InkWell(
            key: const Key('fightWhy'),
            onTap: viewMode
                ? null
                : () async {
                    final t = await promptText(
                      context,
                      'Почему такие метки',
                      initial: why,
                      hint: 'например: Ичиго уже был ранен, напали вчетвером',
                    );
                    if (t == null) return;
                    event.fightWhy = t;
                    await save();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                why.isEmpty
                    ? 'Почему такие метки? Нажмите, чтобы написать'
                    : why,
                style: why.isEmpty ? dim : null,
              ),
            ),
          ),
        if (!viewMode || phases.isNotEmpty) ...[
          const Divider(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  phases.isEmpty ? 'Этапы боя' : 'Этапы боя · ${phases.length}',
                  style: dim,
                ),
              ),
              if (!viewMode)
                TextButton.icon(
                  key: const Key('phaseAdd'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Этап'),
                  onPressed: () async {
                    final p = await _editPhase(context, event, FightPhase());
                    if (p == null) return;
                    event.phases = [...phases, p];
                    await save();
                  },
                ),
            ],
          ),
          for (var i = 0; i < phases.length; i++)
            _PhaseRow(
              event: event,
              index: i,
              phase: phases[i],
              names: (n1, n2),
              viewMode: viewMode,
            ),
        ],
      ],
    );
  }
}

class _PhaseRow extends StatelessWidget {
  final Node event;
  final int index;
  final FightPhase phase;
  final (String, String) names;
  final bool viewMode;
  const _PhaseRow({
    required this.event,
    required this.index,
    required this.phase,
    required this.names,
    required this.viewMode,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final byId = {for (final a in event.attachments) a.id: a};
    final media = [for (final id in phase.media) ?byId[id]];
    final lead = switch (phase.lead) {
      1 => 'ведёт: ${names.$1}',
      2 => 'ведёт: ${names.$2}',
      _ => '',
    };
    final color = switch (phase.lead) {
      1 => winColor,
      2 => lossColor,
      _ => NColors.textDim,
    };
    final images = [
      for (final a in media)
        if (a.kind == AttachmentKind.image) a.id,
    ];
    final videos = [
      for (final a in media)
        if (a.kind == AttachmentKind.video) a,
    ];
    return InkWell(
      key: Key('phase_$index'),
      onTap: viewMode
          ? null
          : () async {
              final list = event.phases;
              final p = await _editPhase(
                context,
                event,
                list[index],
                canDelete: true,
              );
              if (p == null) return;
              if (p.title == _deleted) {
                list.removeAt(index);
              } else {
                list[index] = p;
              }
              event.phases = list;
              await vault.save(event);
            },
      child: Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${index + 1}. ${phase.title.isEmpty ? 'Этап' : phase.title}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (phase.when.isNotEmpty || lead.isNotEmpty)
              Text(
                [phase.when, lead].where((s) => s.isNotEmpty).join(' · '),
                style: TextStyle(color: color, fontSize: 12),
              ),
            if (phase.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(phase.text),
              ),
            if (media.isNotEmpty)
              SizedBox(
                height: 112,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(top: 6),
                  children: [
                    for (var i = 0; i < images.length; i++)
                      GestureDetector(
                        onTap: () => openImageViewer(context, event, images, i),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 188,
                              child: EncryptedImage(
                                attachmentId: images[i],
                                fit: BoxFit.cover,
                                cacheWidth: 480,
                              ),
                            ),
                          ),
                        ),
                      ),
                    for (var i = 0; i < videos.length; i++)
                      GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VideoViewer(
                              node: event,
                              videos: videos,
                              initial: i,
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 188,
                              child: Stack(
                                key: Key('phaseVideo_${videos[i].id}'),
                                fit: StackFit.expand,
                                children: [
                                  VideoStill(attachment: videos[i]),
                                  const Icon(
                                    Icons.play_circle,
                                    color: Colors.white70,
                                    size: 40,
                                  ),
                                ],
                              ),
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
    );
  }
}

const _deleted = '\u0000deleted';

Future<FightPhase?> _editPhase(
  BuildContext context,
  Node event,
  FightPhase p, {
  bool canDelete = false,
}) => showDialog<FightPhase>(
  context: context,
  builder: (_) => _PhaseDialog(event: event, phase: p, canDelete: canDelete),
);

class _PhaseDialog extends StatefulWidget {
  final Node event;
  final FightPhase phase;
  final bool canDelete;
  const _PhaseDialog({
    required this.event,
    required this.phase,
    required this.canDelete,
  });

  @override
  State<_PhaseDialog> createState() => _PhaseDialogState();
}

class _PhaseDialogState extends State<_PhaseDialog> {
  late final _title = TextEditingController(text: widget.phase.title);
  late final _when = TextEditingController(text: widget.phase.when);
  late final _text = TextEditingController(text: widget.phase.text);
  late int _lead = widget.phase.lead;
  late final _media = {...widget.phase.media};

  List<Attachment> get _pics => [
    for (final a in widget.event.attachments)
      if (a.kind == AttachmentKind.image || a.kind == AttachmentKind.video) a,
  ];

  @override
  void dispose() {
    _title.dispose();
    _when.dispose();
    _text.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(
    context,
    FightPhase(
      title: _title.text.trim(),
      when: _when.text.trim(),
      lead: _lead,
      text: _text.text.trim(),
      media: [
        for (final a in _pics)
          if (_media.contains(a.id)) a.id,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final (n1, n2) = sideNames(widget.event);
    final pics = _pics;
    return KeepTyped(
      entered: () =>
          '${_title.text}|${_when.text}|${_text.text}|$_lead|${_media.join(',')}',
      onSave: _save,
      texts: () => [_title.text, _when.text, _text.text],
      child: AlertDialog(
        title: const Text('Этап боя'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('phaseTitle'),
                controller: _title,
                autofocus: widget.phase.title.isEmpty,
                decoration: const InputDecoration(
                  labelText: 'Что произошло',
                  hintText: 'Банкай, вторая форма, подмога…',
                ),
              ),
              TextField(
                key: const Key('phaseWhen'),
                controller: _when,
                decoration: const InputDecoration(
                  labelText: 'Когда',
                  hintText: 'серия 26, 12:20',
                ),
              ),
              const SizedBox(height: 10),
              Text('Кто ведёт', style: TextStyle(color: NColors.textDim)),
              Wrap(
                spacing: 6,
                children: [
                  for (final (v, l) in [(1, n1), (0, 'Равно'), (2, n2)])
                    ChoiceChip(
                      key: Key('phaseLead_$v'),
                      label: Text(l),
                      selected: _lead == v,
                      onSelected: (_) => setState(() => _lead = v),
                    ),
                ],
              ),
              TextField(
                key: const Key('phaseText'),
                controller: _text,
                maxLines: null,
                decoration: const InputDecoration(labelText: 'Подробнее'),
              ),
              if (pics.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Фото и видео этапа',
                  style: TextStyle(color: NColors.textDim),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final a in pics)
                      FilterChip(
                        key: Key('phaseMedia_${a.id}'),
                        showCheckmark: false,
                        avatar: Icon(
                          a.kind == AttachmentKind.video
                              ? Icons.movie_outlined
                              : Icons.photo_outlined,
                          size: 16,
                        ),
                        label: Text(a.name),
                        selected: _media.contains(a.id),
                        onSelected: (on) => setState(
                          () => on ? _media.add(a.id) : _media.remove(a.id),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (widget.canDelete)
            TextButton(
              key: const Key('phaseDelete'),
              onPressed: () =>
                  Navigator.pop(context, FightPhase(title: _deleted)),
              child: Text('УДАЛИТЬ', style: TextStyle(color: lossColor)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('phaseSave'),
            onPressed: _save,
            child: const Text('СОХРАНИТЬ'),
          ),
        ],
      ),
    );
  }
}
