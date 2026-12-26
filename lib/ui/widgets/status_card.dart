import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'episode_grid.dart' show episodeLabel;
import 'title_header.dart' show statusLabel;
import 'entity_header.dart' show FactChip;

/// How much "may watch" pulls: 1 if nothing else, 2 some day, 3 really.
const hookLevels = ['если нечего смотреть', 'когда-нибудь', 'очень хочу'];

const dropReasons = [
  'затянуто',
  'скучно',
  'не зашла рисовка',
  'не зашли персонажи',
  'испортилось',
  'слишком мрачно',
  'не моё',
];

const holdReasons = [
  'жду новые серии',
  'жду озвучку',
  'нет времени',
  'нет настроения',
  'смотрю с кем-то',
];

int hookLevel(Node n) => (n.data['hookLevel'] as num?)?.toInt() ?? 0;

/// What goes with the status: for "may watch" — what caught the eye (a
/// line, the link where it was seen, who recommended, how much it pulls);
/// for "dropped" — where and why; for "on hold" — why and a way back.
class StatusCard extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const StatusCard({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  List<String> _list(String key) => [
    for (final e in (node.data[key] as List?) ?? const []) '$e',
  ];

  void _toggle(String key, String v) {
    final l = _list(key);
    l.contains(v) ? l.remove(v) : l.add(v);
    if (l.isEmpty) {
      node.data.remove(key);
    } else {
      node.data[key] = l;
    }
    onChanged();
  }

  Future<void> _text(
    BuildContext context,
    String key,
    String title,
    String hint,
  ) async {
    final v = await promptText(
      context,
      title,
      initial: node.str(key),
      hint: hint,
    );
    if (v == null) return;
    if (v.trim().isEmpty) {
      node.data.remove(key);
    } else {
      node.data[key] = v.trim();
    }
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final status = node.str('status');
    return switch (status) {
      'Может быть' => _maybe(context),
      'Брошено' => _dropped(context),
      'Отложено' => _hold(context),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _box(
    BuildContext context,
    String key,
    Color color,
    String title,
    List<Widget> children,
  ) => Container(
    key: Key(key),
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            color: NColors.textDim,
            fontSize: 11.5,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        ...children,
      ],
    ),
  );

  Widget _line(
    BuildContext context,
    String key,
    IconData icon,
    String text,
    String empty,
    VoidCallback? onTap, {
    VoidCallback? onOpen,
  }) => InkWell(
    key: Key(key),
    onTap: viewMode ? onOpen : onTap,
    borderRadius: BorderRadius.circular(6),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 18, color: NColors.textDim),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text.isEmpty ? empty : text,
              style: TextStyle(
                color: text.isEmpty ? NColors.textDim : null,
                fontSize: 14.5,
              ),
            ),
          ),
          if (onOpen != null && text.isNotEmpty)
            IconButton(
              key: Key('${key}Open'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.open_in_new, size: 18),
              onPressed: onOpen,
            ),
        ],
      ),
    ),
  );

  Widget _chips(
    BuildContext context,
    String prefix,
    List<String> all,
    bool Function(String) on,
    void Function(String) tap,
  ) => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final (i, r) in all.indexed)
        if (!viewMode || on(r))
          FilterChip(
            key: Key('$prefix$i'),
            label: Text(r, style: const TextStyle(fontSize: 12.5)),
            visualDensity: VisualDensity.compact,
            selected: on(r),
            onSelected: viewMode ? null : (_) => tap(r),
          ),
    ],
  );

  Widget _maybe(BuildContext context) {
    final kind = node.str('kind');
    final level = hookLevel(node);
    final url = node.str('hookUrl');
    return _box(context, 'hookCard', NColors.yellow, 'ЧЕМ ЗАЦЕПИЛО', [
      _line(
        context,
        'hookText',
        Icons.auto_awesome,
        node.str('hook'),
        'Момент, клип, кадр — что зацепило?',
        () => _text(
          context,
          'hook',
          'Чем зацепило',
          'драка на крыше, красивая рисовка…',
        ),
      ),
      _line(
        context,
        'hookUrl',
        Icons.link,
        url,
        'Ссылка, где увидел (TikTok, YouTube…)',
        () => _text(context, 'hookUrl', 'Ссылка', 'https://…'),
        onOpen: url.isEmpty ? null : () => context.services.openUrl(url),
      ),
      _line(
        context,
        'hookBy',
        Icons.person_outline,
        node.str('hookBy').isEmpty ? '' : 'Посоветовал: ${node.str('hookBy')}',
        'Кто посоветовал',
        () => _text(context, 'hookBy', 'Кто посоветовал', 'друг, блогер…'),
      ),
      const SizedBox(height: 4),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (var i = 1; i <= 3; i++)
            if (viewMode && level == i)
              FactChip(
                key: Key('hookLevel_$i'),
                label: Text(
                  hookLevels[i - 1],
                  style: const TextStyle(fontSize: 12.5),
                ),
              )
            else if (!viewMode)
              ChoiceChip(
                key: Key('hookLevel_$i'),
                label: Text(
                  hookLevels[i - 1],
                  style: const TextStyle(fontSize: 12.5),
                ),
                visualDensity: VisualDensity.compact,
                selected: level == i,
                onSelected: (_) {
                  if (level == i) {
                    node.data.remove('hookLevel');
                  } else {
                    node.data['hookLevel'] = i;
                  }
                  onChanged();
                },
              ),
        ],
      ),
      if (!viewMode)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('hookStart'),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              statusLabel('В процессе', kind) == 'Смотрю'
                  ? 'Начать смотреть'
                  : 'Начать',
            ),
            onPressed: () {
              node.data['status'] = 'В процессе';
              onChanged();
            },
          ),
        ),
    ]);
  }

  Widget _dropped(BuildContext context) {
    final at = (node.data['dropAt'] as num?)?.toInt() ?? watchedTotal(node);
    final why = _list('dropWhy');
    final total = progressOf(node).total;
    return _box(
      context,
      'dropCard',
      NColors.danger,
      at > 0
          ? 'БРОШЕНО НА: ${episodeLabel(node, at).toUpperCase()}'
                '${total > 0 ? ' ($at из $total)' : ''}'
          : 'БРОШЕНО',
      [
        _chips(
          context,
          'dropWhy_',
          dropReasons,
          why.contains,
          (r) => _toggle('dropWhy', r),
        ),
        _line(
          context,
          'dropNote',
          Icons.notes,
          node.str('dropNote'),
          'Почему — своими словами',
          () => _text(context, 'dropNote', 'Почему бросил', ''),
        ),
        if (!viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('dropReturn'),
              icon: const Icon(Icons.replay),
              label: const Text('Вернуться к нему'),
              onPressed: () {
                node.data['status'] = 'В процессе';
                onChanged();
              },
            ),
          ),
      ],
    );
  }

  Widget _hold(BuildContext context) {
    final why = _list('holdWhy');
    return _box(context, 'holdCard', NColors.textDim, 'ОТЛОЖЕНО', [
      _chips(
        context,
        'holdWhy_',
        holdReasons,
        why.contains,
        (r) => _toggle('holdWhy', r),
      ),
      _line(
        context,
        'holdNote',
        Icons.notes,
        node.str('holdNote'),
        'Заметка: до чего отложил',
        () => _text(context, 'holdNote', 'Отложено', 'до выхода 2 сезона…'),
      ),
      if (!viewMode)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('holdContinue'),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Продолжить'),
            onPressed: () {
              node.data['status'] = 'В процессе';
              onChanged();
            },
          ),
        ),
    ]);
  }
}
