/// «Студии и авторы»: the average score of what each has made.
library;

import '../../data/day_log.dart' show isSecret;
import '../../data/vault.dart' show normTitle;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/story.dart' show manyWord;
import '../../data/makers.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';

String _ofRated(Maker m) => m.rated == m.works.length
    ? 'оценено ${m.rated}'
    : 'оценено ${m.rated} из ${m.works.length}';

class MakersScreen extends StatefulWidget {
  const MakersScreen({super.key});

  @override
  State<MakersScreen> createState() => _MakersScreenState();
}

class _MakersScreenState extends State<MakersScreen> {
  MakerRole? _role;
  MakerOrder _by = MakerOrder.score;
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Студии и авторы'),
        actions: [
          PopupMenuButton<MakerOrder>(
            key: const Key('makersOrder'),
            icon: const Icon(Icons.sort),
            tooltip: 'Порядок',
            initialValue: _by,
            onSelected: (o) => setState(() => _by = o),
            itemBuilder: (_) => [
              for (final o in MakerOrder.values)
                PopupMenuItem(value: o, child: Text(o.label)),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: v,
        builder: (context, _) {
          final all = makersIn(v);
          final roles = [
            for (final r in MakerRole.values)
              if (all.any((m) => m.role == r)) r,
          ];
          if (roles.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Впишите студию или автора в тайтл и поставьте оценку — '
                  'здесь будет их средний балл.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            );
          }
          final role = roles.contains(_role) ? _role! : roles.first;
          final q = _find.trim().toLowerCase();
          final list = sortMakers([
            for (final m in all)
              if (m.role == role && m.name.toLowerCase().contains(q)) m,
          ], _by);
          return Column(
            children: [
              if (roles.length > 1)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      for (final r in roles)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key('makers_${r.name}'),
                            label: Text(r.many),
                            selected: r == role,
                            onSelected: (_) => setState(() => _role = r),
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                child: TextField(
                  key: const Key('makersFind'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Найти по имени',
                  ),
                  onChanged: (s) => setState(() => _find = s),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  key: const Key('makersList'),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final m = list[i];
                    return ListTile(
                      key: Key('maker_${m.key}'),
                      title: Text(m.name),
                      subtitle: Text(
                        m.rated == 0
                            ? '${m.works.length} ${manyWord(m.works.length, 'работа', 'работы', 'работ')}'
                                  ' · без оценок'
                            : _ofRated(m),
                      ),
                      trailing: m.rated == 0
                          ? null
                          : Text(
                              '★ ${scoreWords(m.score)}',
                              style: const TextStyle(
                                color: NColors.yellow,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                      onTap: () => unawaited(openMaker(context, m)),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> openMaker(BuildContext context, Maker m) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => MakerScreen(role: m.role, makerKey: m.key),
  ),
);

/// Of one: the score and the works it is made of.
class MakerScreen extends StatelessWidget {
  final MakerRole role;
  final String makerKey;
  const MakerScreen({super.key, required this.role, required this.makerKey});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return ListenableBuilder(
      listenable: v,
      builder: (context, _) {
        final m = makersIn(v)
            .where((m) => m.role == role && m.key == makerKey)
            .firstOrNull;
        return Scaffold(
          appBar: AppBar(title: Text(m?.name ?? role.one)),
          body: m == null
              ? const Center(child: Text('Работ больше нет'))
              : ListView(
                  key: const Key('makerWorks'),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.rated == 0
                                ? 'Без оценок'
                                : '★ ${scoreWords(m.score)}',
                            key: const Key('makerScore'),
                            style: TextStyle(
                              color: m.rated == 0
                                  ? NColors.textDim
                                  : NColors.yellow,
                              fontSize: 34,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            m.rated == 0
                                ? role.one
                                : '${role.one} · средний балл · ${_ofRated(m)}',
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ],
                      ),
                    ),
                    for (final n in m.works)
                      ListTile(
                        key: Key('work_${n.id}'),
                        title: Text(n.displayTitle),
                        subtitle: Text(
                          [
                            if (n.str('kind').isNotEmpty) n.str('kind'),
                            if (n.str('year').isNotEmpty) n.str('year'),
                          ].join(' · '),
                        ),
                        trailing: Text(
                          n.rating > 0 ? '★ ${n.shownRating}' : 'без оценки',
                          style: TextStyle(
                            color: n.rating > 0
                                ? NColors.yellow
                                : NColors.textDim,
                            fontSize: n.rating > 0 ? 16 : 13,
                          ),
                        ),
                        onTap: () => unawaited(openNode(context, n)),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

/// In a title: who made it, with the average of all their works.
class MakerLine extends StatelessWidget {
  final Node node;
  const MakerLine(this.node, {super.key});

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final m in makersIn(context.vault, of: node))
        if (m.rated > 0) m,
    ];
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        spacing: 10,
        children: [for (final m in list.take(3)) _MakerMark(m)],
      ),
    );
  }
}

class _MakerMark extends StatelessWidget {
  final Maker m;
  const _MakerMark(this.m);

  @override
  Widget build(BuildContext context) => InkWell(
    key: Key('makerLine_${m.key}'),
    onTap: () => unawaited(openMaker(context, m)),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: m.name.toLowerCase().startsWith(m.role.one.toLowerCase())
                  ? '${m.name} '
                  : '${m.role.one} ${m.name} ',
            ),
            TextSpan(
              text: '★ ${scoreWords(m.score)}',
              style: const TextStyle(
                color: NColors.yellow,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: ' · работ ${m.works.length} ›'),
          ],
        ),
        style: TextStyle(color: NColors.textDim, fontSize: 13),
      ),
    ),
  );
}

/// The same over what lies in the folder of an author.
class MakerOfFolder extends StatelessWidget {
  final Node folder;
  const MakerOfFolder(this.folder, {super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final said = folder.str('author').trim();
    final key = normTitle(said.isEmpty ? folder.title : said);
    // Asked of what lies here first: all notes are gone over only then.
    if (key.isEmpty ||
        isSecret(v, folder) ||
        !v
            .children(folder.id)
            .any((n) => makersOf(n).any((m) => normTitle(m.$2) == key))) {
      return const SizedBox.shrink();
    }
    final list = [
      for (final m in makersIn(v))
        if (m.key == key && m.rated > 0) m,
    ];
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('makerOfFolder'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 10,
          children: [for (final m in list.take(3)) _MakerMark(m)],
        ),
      ),
    );
  }
}
