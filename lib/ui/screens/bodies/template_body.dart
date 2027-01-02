import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../manga/chapters_screen.dart';
import '../../../data/models.dart';
import '../../../data/recipe.dart';
import '../../../data/episodes.dart';
import '../../../data/templates.dart';
import '../../../data/title_faces.dart';
import '../../../data/title_parts.dart';
import '../../app_scope.dart';
import '../../dialogs/dialogs.dart';
import '../../dialogs/selection_info.dart' show selectionContents;
import '../../navigation.dart';
import '../../theme.dart';
import '../../widgets/star_rating.dart';
import '../../widgets/title_header.dart';
import '../../widgets/status_card.dart';
import '../../widgets/character_header.dart';
import '../../widgets/entity_header.dart';
import '../../widgets/event_view.dart' show eventColor, eventIcon;
import '../../widgets/criteria_ratings.dart';
import '../../widgets/title_picker.dart';
import '../../widgets/note_multi_picker.dart';
import '../../widgets/attachments_view.dart' show NotePickerDialog;
import '../../widgets/lifestyle_view.dart';
import '../../widgets/recipe_view.dart';
import 'account_body.dart' show clipboardClear, clipboardNote;
import '../../widgets/tier_list.dart';
import '../../widgets/row_focus.dart';

/// Structured fields of a template note (title / character / recipe).
class TemplateBody extends StatefulWidget {
  final Node node;
  final NoteTemplate template;
  final bool viewMode;
  final VoidCallback onChanged;
  const TemplateBody({
    super.key,
    required this.node,
    required this.template,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<TemplateBody> createState() => _TemplateBodyState();
}

class _TemplateBodyState extends State<TemplateBody> {
  final Map<String, TextEditingController> _c = {};

  Node get node => widget.node;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _rows.dispose();
    super.dispose();
  }

  final _rows = RowFocus();

  /// Bumped when a plain step is deleted: the fields below show their own
  /// text again.
  int _stepsGen = 0;

  TextEditingController _ctl(String key) => _c.putIfAbsent(
    key,
    () => TextEditingController(text: node.data[key]?.toString() ?? ''),
  );

  void _set(String key, Object? value) {
    if (value == null ||
        value == '' ||
        (value is List && value.isEmpty) ||
        value == 0) {
      node.data.remove(key);
    } else {
      node.data[key] = value;
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final fields = widget.template.fields;
    if (widget.template.id == 'title') return _titleBody(fields);
    if (widget.template.id == 'character') return _characterBody(fields);
    if (widget.template.id == 'event') return _eventBody(fields);
    if (widget.template.id == 'story') return _storyBody(fields);
    if (widget.template.id == 'recipe') return _recipeBody(fields);
    if (widget.template.id == 'group') return _groupBody(fields);
    if (widget.template.id == 'technique') return _techniqueBody(fields);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final f in fields) _field(f), const SizedBox(height: 4)],
    );
  }

  /// Who wrote it, status and score stand in the header over the parts;
  /// here they are put right, folded.
  Widget _storyBody(List<TemplateField> fields) {
    if (widget.viewMode) return const SizedBox.shrink();
    final open = _details ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fold('storyDetails', open, 'автор, статус, оценка, жанры'),
        if (open)
          for (final f in fields) _field(f),
      ],
    );
  }

  /// A recipe. Reading: a line about it, what to take, what to do. Writing:
  /// portions and time, the same two, and the rest under «Подробнее».
  Widget _recipeBody(List<TemplateField> fields) {
    TemplateField f(String key) => fields.firstWhere((x) => x.key == key);
    final main = [_field(f('ingredients')), _field(f('steps'))];
    if (widget.viewMode) {
      final total = totalMinutes(node);
      final prep = int.tryParse(node.str('prep')) ?? 0;
      final servings = int.tryParse(node.str('servings')) ?? 0;
      final what = [
        for (final k in const ['category', 'cuisine', 'difficulty'])
          if (node.str(k).isNotEmpty) node.str(k),
        ...node.fieldValues(f('methods')),
      ];
      final facts = [
        if (total > 0)
          (
            Icons.schedule,
            formatMinutes(total) +
                (prep > 0 && prep < total
                    ? ' (подготовка ${formatMinutes(prep)})'
                    : ''),
          ),
        // With amounts the portions are in the line that recounts them.
        if (servings > 0 && !ingredientsOf(node).any((i) => i.amount != null))
          (Icons.people_outline, 'на $servings'),
        if (node.str('kcal').isNotEmpty)
          (Icons.local_fire_department_outlined, '${node.str('kcal')} ккал'),
      ];
      final dim = TextStyle(color: NColors.textDim, fontSize: 13);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (what.isNotEmpty || facts.isNotEmpty || node.rating > 0)
            Padding(
              key: const Key('recipeAbout'),
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (what.isNotEmpty) Text(what.join(' · '), style: dim),
                  for (final (icon, text) in facts)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 16, color: NColors.textDim),
                        const SizedBox(width: 4),
                        Flexible(child: Text(text, style: dim)),
                      ],
                    ),
                  if (node.rating > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star, size: 16, color: NColors.yellow),
                        const SizedBox(width: 4),
                        Text('${node.shownRating}', style: dim),
                      ],
                    ),
                ],
              ),
            ),
          ...main,
        ],
      );
    }
    final rest = [
      for (final k in const [
        'category',
        'cuisine',
        'difficulty',
        'methods',
        'kcal',
      ])
        f(k),
    ];
    final open = _details ?? false;
    Widget number(String key, String label) => Expanded(
      child: TextField(
        key: Key('tf_$key'),
        controller: _ctl(key),
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: label,
          suffixText: key == 'servings' ? null : 'мин',
          contentPadding: const EdgeInsets.fromLTRB(10, 12, 8, 8),
          isDense: true,
        ),
        onChanged: (v) {
          _set(key, v.trim());
          setState(() {});
        },
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        Row(
          children: [
            number('servings', 'Порций'),
            const SizedBox(width: 6),
            number('prep', 'Подготовка'),
            const SizedBox(width: 6),
            number('time', 'Готовка'),
          ],
        ),
        const SizedBox(height: 6),
        ...main,
        _field(f('rating')),
        _fold('recipeDetails', open, 'категория, кухня, сложность, ккал'),
        if (open)
          for (final x in rest) _field(x),
        const SizedBox(height: 4),
      ],
    );
  }

  /// The line «Подробнее: …» that opens the fields under it.
  Widget _fold(String key, bool open, String names) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key(key),
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _details = !open),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  open ? 'Подробнее' : 'Подробнее: $names',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
              Icon(open ? Icons.expand_less : Icons.expand_more),
            ],
          ),
        ),
      ),
    ),
  );

  /// «Подробнее» open or folded: kept per note while the app runs.
  static final _detailsOpen = <String, bool>{};
  bool? get _details => _detailsOpen[node.id];
  set _details(bool? v) =>
      v == null ? _detailsOpen.remove(node.id) : _detailsOpen[node.id] = v;

  /// A title: header with poster, status and score, "Смотрю дальше", and
  /// the rarely changed fields folded under "Подробнее".
  Widget _titleBody(List<TemplateField> fields) {
    final fresh = node.data['kind'] == null && node.rating == 0;
    final open = _details ?? fresh;
    void changed() {
      widget.onChanged();
      // Undo from a toast can fire after this screen is gone.
      if (mounted) setState(() {});
    }

    final rest = [
      for (final f in fields)
        if (f.key != 'status' && f.appliesTo(node.str('kind'))) f,
    ];
    final names = switch (faceOf(node)) {
      TitleFace.game => ['тип', 'жанры', 'платформа', 'часы', 'прохождение'],
      TitleFace.screen when isMovie(node) => [
        'тип',
        'жанры',
        'режиссёр',
        'в ролях',
        'год',
      ],
      TitleFace.screen => ['тип', 'жанры', 'страна', 'в ролях', 'серии'],
      TitleFace.book when node.str('kind') == 'Фанфик' => [
        'фандом',
        'пейринг',
        'рейтинг',
        'размер',
        'метки',
      ],
      TitleFace.book => ['тип', 'автор', 'цикл', 'страниц', 'жанры'],
      TitleFace.manga => ['тип', 'жанры', 'автор', 'год', 'главы'],
      _ => ['тип', 'жанры', 'студия', 'год', 'серии', 'где смотреть'],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TitleHeader(node: node, viewMode: widget.viewMode, onChanged: changed),
        StatusCard(node: node, viewMode: widget.viewMode, onChanged: changed),
        if (node.data['chapters'] != null) ChaptersCard(node: node),
        // Dropped or paused: its own card says where and how to go back;
        // «Смотрю дальше · +1» next to it would say the opposite.
        if ((node.hasEpisodes || isMovie(node)) &&
            !const {
              'Может быть',
              'Брошено',
              'Отложено',
            }.contains(node.str('status')))
          ContinueCard(
            node: node,
            viewMode: widget.viewMode,
            onChanged: changed,
          ),
        // Scores by criteria (сюжет, графика…) are in sight, not folded.
        for (final f in rest)
          if (f.kind == FieldKind.rating)
            CriteriaRatings(
              node: node,
              readOnly: widget.viewMode,
              onChanged: widget.onChanged,
            ),
        const SizedBox(height: 8),
        Material(
          color: NColors.panel,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: const Key('titleDetails'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _details = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      open ? 'Подробнее' : 'Подробнее: ${names.join(', ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
        if (open)
          for (final f in rest)
            if (f.kind != FieldKind.rating) _field(f),
        const SizedBox(height: 4),
      ],
    );
  }

  /// A character: header with photo, role, favourite place, facts and
  /// score; the other fields folded under "Подробнее".
  Widget _characterBody(List<TemplateField> fields) {
    final fresh =
        node.data['sourceId'] == null &&
        node.rating == 0 &&
        node.data['role'] == null;
    final open = _details ?? fresh;
    void changed() {
      widget.onChanged();
      // Undo from a toast can fire after this screen is gone.
      if (mounted) setState(() {});
    }

    final rest = [
      for (final f in fields)
        if (f.key != 'role') f,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CharacterHeader(
          node: node,
          viewMode: widget.viewMode,
          onChanged: changed,
        ),
        // Scores by criteria in sight on «Обзор», not under «Подробнее».
        for (final f in rest)
          if (f.kind == FieldKind.rating)
            CriteriaRatings(
              node: node,
              readOnly: widget.viewMode,
              onChanged: changed,
            ),
        const SizedBox(height: 8),
        Material(
          color: NColors.panel,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: const Key('charDetails'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _details = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      open
                          ? 'Подробнее'
                          : 'Подробнее: откуда, пол, метки, возраст, имена',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
        if (open)
          for (final f in rest)
            if (f.kind != FieldKind.rating) _field(f),
        const SizedBox(height: 4),
      ],
    );
  }

  /// Header on top, the remaining fields folded under "Подробнее".
  Widget _entityBody(
    List<TemplateField> fields,
    Widget header,
    Set<String> shown,
    String names,
  ) {
    final fresh =
        node.data['sourceId'] == null &&
        node.rating == 0 &&
        node.data['kind'] == null;
    final open = _details ?? fresh;
    final rest = [
      for (final f in fields)
        if (!shown.contains(f.key) && f.appliesTo(node.str('kind'))) f,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        for (final f in rest)
          if (f.kind == FieldKind.rating)
            CriteriaRatings(
              node: node,
              readOnly: widget.viewMode,
              onChanged: _changed,
            ),
        const SizedBox(height: 8),
        Material(
          color: NColors.panel,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: const Key('entityDetails'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _details = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      open ? 'Подробнее' : 'Подробнее: $names',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
        if (open)
          for (final f in rest)
            if (f.kind != FieldKind.rating) _field(f),
        const SizedBox(height: 4),
      ],
    );
  }

  /// Chip "2 сезон · серия 5" that picks the episode from the title.
  Widget _episodeChip(Key key, String prefix) {
    final vault = context.vault;
    final title = vault.get(node.data['sourceId'] as String?);
    final ep = node.data['ep'] is int ? node.data['ep'] as int : null;
    if (widget.viewMode && ep == null) return const SizedBox.shrink();
    return factChip(
      key: key,
      icon: Icons.live_tv_outlined,
      label: ep == null
          ? '$prefix серия?'
          : '$prefix ${episodeText(title, ep)}',
      onTap: widget.viewMode
          ? null
          : () async {
              int? v;
              if (title == null) {
                final t = await promptText(
                  context,
                  'Номер серии',
                  initial: ep == null ? '' : '$ep',
                  keyboard: TextInputType.number,
                );
                if (t == null) return;
                v = int.tryParse(t.trim()) ?? 0;
              } else {
                v = await pickEpisode(context, title, ep);
              }
              if (v == null) return;
              if (v <= 0) {
                node.data.remove('ep');
              } else {
                node.data['ep'] = v;
              }
              _changed();
            },
    );
  }

  Widget _eventBody(List<TemplateField> fields) {
    final vault = context.vault;
    final arc = vault.get(node.data['arcId'] as String?);
    return _entityBody(
      fields,
      EntityHeader(
        node: node,
        viewMode: widget.viewMode,
        onChanged: _changed,
        photoLabel: 'Кадр',
        kindIcon: (_) => eventIcon(node),
        kindColor: (_) => eventColor(node),
        chips: [
          _episodeChip(const Key('eventEp'), 'где:'),
          if (arc != null)
            factChip(
              key: const Key('eventArc'),
              icon: Icons.auto_stories,
              label: vault.nameOf(arc.id),
              onTap: () => openNode(context, arc),
            ),
        ],
      ),
      const {'kind'},
      'тайтл, арка, когда, место на хронологии',
    );
  }

  Widget _groupBody(List<TemplateField> fields) {
    final members = context.vault.membersOf(node).length;
    return _entityBody(
      fields,
      EntityHeader(
        node: node,
        viewMode: widget.viewMode,
        onChanged: _changed,
        photoLabel: 'Эмблема',
        kindIcon: (_) => Icons.groups,
        chips: [
          if (members > 0)
            factChip(
              key: const Key('groupCount'),
              icon: Icons.people_outline,
              label: '$members ${_people(members)}',
            ),
        ],
      ),
      const {'kind'},
      'из какого тайтла',
    );
  }

  static String _people(int n) {
    final d = n % 10, h = n % 100;
    if (d == 1 && h != 11) return 'участник';
    if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'участника';
    return 'участников';
  }

  Widget _techniqueBody(List<TemplateField> fields) {
    final rank = node.str('rank');
    final element = node.str('element');
    final power = node.data['power'] is int ? node.data['power'] as int : 0;
    TemplateField f(String key) => fields.firstWhere((x) => x.key == key);
    Future<void> pick(String key) async {
      if (await pickChoice(context, node, f(key))) _changed();
    }

    final accent = context.accent;
    final bar = widget.viewMode && power == 0
        ? null
        : Padding(
            key: const Key('techPower'),
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Text(
                    power == 0 ? 'Сила' : 'Сила $power',
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
                for (var i = 1; i <= 10; i++)
                  Expanded(
                    child: GestureDetector(
                      key: Key('techPower_$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.viewMode
                          ? null
                          : () {
                              if (power == i) {
                                node.data.remove('power');
                              } else {
                                node.data['power'] = i;
                              }
                              _changed();
                            },
                      child: Container(
                        height: 14,
                        margin: const EdgeInsets.symmetric(
                          horizontal: 1.5,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: i <= power
                              ? Color.lerp(
                                  accent,
                                  const Color(0xFFE57373),
                                  (i - 1) / 9,
                                )
                              : NColors.panelLight,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
    return _entityBody(
      fields,
      EntityHeader(
        node: node,
        viewMode: widget.viewMode,
        onChanged: _changed,
        kindIcon: (_) => Icons.auto_fix_high,
        chips: [
          if (rank.isNotEmpty || !widget.viewMode)
            factChip(
              key: const Key('techRank'),
              icon: Icons.military_tech,
              color: rankColor(rank),
              label: rank.isEmpty ? 'Ранг' : 'Ранг $rank',
              onTap: widget.viewMode ? null : () => pick('rank'),
            ),
          if (element.isNotEmpty || !widget.viewMode)
            factChip(
              key: const Key('techElement'),
              icon: elementIcon(element),
              color: elementColor(element),
              label: element.isEmpty ? 'Стихия' : element,
              onTap: widget.viewMode ? null : () => pick('element'),
            ),
          _episodeChip(const Key('techEp'), 'впервые:'),
        ],
        below: bar,
      ),
      const {'kind', 'rank', 'element', 'meaning'},
      'из какого тайтла',
    );
  }

  bool _isEmpty(TemplateField f) {
    if (f.kind == FieldKind.rating && node.criteria.values.any((v) => v > 0)) {
      return false;
    }
    final v = node.data[f.key];
    return v == null || v == '' || (v is List && v.isEmpty) || v == 0;
  }

  Widget _field(TemplateField f) {
    if (!f.appliesTo(node.str('kind'))) return const SizedBox.shrink();
    if (widget.viewMode && _isEmpty(f) && f.kind != FieldKind.tiers) {
      return const SizedBox.shrink();
    }
    final Widget child = switch (f.kind) {
      FieldKind.text || FieldKind.number || FieldKind.longText => _textField(f),
      FieldKind.choice => _choice(f),
      FieldKind.tags => _tags(f),
      FieldKind.rating => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RatingStars(
            value: node.shownRating,
            readOnly: widget.viewMode,
            onChanged: (v) {
              _set('rating', v);
              setState(() {});
            },
          ),
          CriteriaRatings(
            node: node,
            readOnly: widget.viewMode,
            onChanged: widget.onChanged,
          ),
        ],
      ),
      FieldKind.checklist => _checklist(f),
      FieldKind.steps => _steps(f),
      FieldKind.ranking => _ranking(f),
      FieldKind.link => _link(f),
      FieldKind.progress => _progress(),
      FieldKind.tiers => TierListView(
        node: node,
        viewMode: widget.viewMode,
        onChanged: widget.onChanged,
      ),
      FieldKind.ingredients => IngredientsView(
        node: node,
        viewMode: widget.viewMode,
        onChanged: () {
          widget.onChanged();
        },
      ),
      FieldKind.cookSteps => CookStepsView(
        node: node,
        fieldKey: f.key,
        viewMode: widget.viewMode,
        onChanged: widget.onChanged,
      ),
      FieldKind.date => DateFieldView(
        node: node,
        field: f,
        viewMode: widget.viewMode,
        onChanged: _changed,
      ),
      FieldKind.times => TimesView(
        node: node,
        field: f,
        viewMode: widget.viewMode,
        onChanged: _changed,
      ),
      FieldKind.exercises => ExercisesView(
        node: node,
        field: f,
        viewMode: widget.viewMode,
        onChanged: widget.onChanged,
      ),
      FieldKind.log => LogView(
        node: node,
        field: f,
        viewMode: widget.viewMode,
        onChanged: _changed,
      ),
    };
    final inline =
        f.kind == FieldKind.text ||
        f.kind == FieldKind.number ||
        f.kind == FieldKind.longText ||
        f.kind == FieldKind.date;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: EdgeInsets.fromLTRB(10, inline ? 0 : 6, 6, inline ? 0 : 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: inline
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.label,
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
                const SizedBox(height: 4),
                child,
              ],
            ),
    );
  }

  void _changed() {
    widget.onChanged();
    setState(() {});
  }

  /// Secret fields that are shown right now.
  final Set<String> _revealed = {};

  Widget _textField(TemplateField f) {
    final number = f.kind == FieldKind.number;
    final hidden = f.secret && !_revealed.contains(f.key);
    final value = node.str(f.key);
    final field = TextField(
      key: Key('tf_${f.key}'),
      controller: _ctl(f.key),
      readOnly: widget.viewMode,
      obscureText: hidden,
      enableSuggestions: !f.secret,
      autocorrect: !f.secret,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      maxLines: f.kind == FieldKind.longText ? null : 1,
      textCapitalization: f.secret
          ? TextCapitalization.none
          : TextCapitalization.sentences,
      decoration: InputDecoration(
        labelText: f.label,
        hintText: f.hint.isEmpty ? null : f.hint,
        fillColor: Colors.transparent,
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
      ),
      onChanged: (v) {
        final hadValue = value.isNotEmpty;
        _set(f.key, v.trim());
        // Show / hide the copy button as the field fills.
        if (hadValue != v.trim().isNotEmpty) setState(() {});
      },
    );
    if (!f.secret && !f.copyable) return field;
    return Row(
      children: [
        Expanded(child: field),
        if (f.secret && value.isNotEmpty)
          IconButton(
            key: Key('reveal_${f.key}'),
            tooltip: hidden ? 'Показать' : 'Скрыть',
            icon: Icon(
              hidden ? Icons.visibility : Icons.visibility_off,
              size: 20,
            ),
            onPressed: () => setState(
              () => hidden ? _revealed.add(f.key) : _revealed.remove(f.key),
            ),
          ),
        if (value.isNotEmpty)
          IconButton(
            key: Key('copy_${f.key}'),
            tooltip: 'Скопировать',
            icon: const Icon(Icons.copy, size: 20),
            onPressed: () => copyField(
              context,
              value,
              f.label,
              secret: f.secret,
              clearAfter: clipboardClear(context),
              note: f.secret ? clipboardNote(context) : '',
            ),
          ),
      ],
    );
  }

  Widget _choice(TemplateField f) {
    final cur = node.data[f.key] as String?;
    // Own values typed in other notes of this kind come back as chips
    // (e.g. a role "Шиноби" added once is offered for every character).
    final used = <String, int>{};
    for (final n in context.vault.inSight) {
      if (n.template?.id != widget.template.id) continue;
      final v = n.data[f.key];
      if (v is String && v.isNotEmpty && !f.options.contains(v)) {
        used[v] = (used[v] ?? 0) + 1;
      }
    }
    if (cur != null && !f.options.contains(cur)) used.putIfAbsent(cur, () => 1);
    final own = used.keys.toList()..sort();
    final options = [...f.options, ...own];
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final o in options)
          if (widget.viewMode && o == cur)
            FactChip(key: Key('choice_${f.key}_$o'), label: Text(o))
          else if (!widget.viewMode)
            ChoiceChip(
              key: Key('choice_${f.key}_$o'),
              label: Text(o),
              selected: o == cur,
              onSelected: (sel) {
                _set(f.key, sel ? o : null);
                setState(() {});
              },
            ),
        if (!widget.viewMode)
          ActionChip(
            key: Key('own_${f.key}'),
            avatar: const Icon(Icons.add, size: 16),
            label: Text(f.key == 'franchise' ? 'Новая группа' : 'Своё'),
            onPressed: () async {
              final t = await promptText(context, f.label);
              if (t != null && t.trim().isNotEmpty) {
                _set(f.key, t.trim());
                setState(() {});
              }
            },
          ),
      ],
    );
  }

  Widget _tags(TemplateField f) {
    final cur = node.fieldValues(f);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final t in cur)
          InputChip(
            label: Text(t),
            onDeleted: widget.viewMode
                ? null
                : () {
                    _set(f.key, [...cur]..remove(t));
                    setState(() {});
                  },
          ),
        if (!widget.viewMode)
          ActionChip(
            key: Key('addTag_${f.key}'),
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('Добавить'),
            onPressed: () async {
              final picked = await _pickTags(f, cur);
              if (picked != null) {
                _set(f.key, picked);
                setState(() {});
              }
            },
          ),
      ],
    );
  }

  Future<List<String>?> _pickTags(TemplateField f, List<String> current) =>
      pickTags(context, node, f, current);

  Widget _checklist(TemplateField f) {
    final items = ((node.data[f.key] as List?) ?? [])
        .map((e) => ChecklistItem.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    void commit() {
      _set(f.key, items.map((e) => e.toJson()).toList());
      setState(() {});
    }

    return Column(
      children: [
        for (final it in items)
          Row(
            key: ValueKey(it.id),
            children: [
              Checkbox(
                value: it.done,
                onChanged: (v) {
                  it.done = v ?? false;
                  commit();
                },
              ),
              Expanded(
                child: TextFormField(
                  initialValue: it.text,
                  focusNode: _rows.of(it.id),
                  readOnly: widget.viewMode,
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'Например: рис — 500 г',
                  ),
                  style: TextStyle(
                    decoration: it.done ? TextDecoration.lineThrough : null,
                    color: it.done ? NColors.textDim : null,
                  ),
                  onChanged: (v) {
                    it.text = v;
                    _set(f.key, items.map((e) => e.toJson()).toList());
                  },
                ),
              ),
              if (!widget.viewMode)
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    items.remove(it);
                    commit();
                  },
                ),
            ],
          ),
        if (!widget.viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Добавить'),
              onPressed: () {
                final it = ChecklistItem();
                items.add(it);
                commit();
                _rows.ask(it.id);
              },
            ),
          ),
        if (widget.viewMode && items.any((i) => i.done))
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                for (final i in items) {
                  i.done = false;
                }
                commit();
              },
              child: const Text('Снять отметки'),
            ),
          ),
      ],
    );
  }

  Widget _steps(TemplateField f) {
    final steps = ((node.data[f.key] as List?) ?? [])
        .whereType<String>()
        .toList();
    void commit() {
      _set(f.key, steps);
      setState(() {});
    }

    return Column(
      children: [
        for (var i = 0; i < steps.length; i++)
          Row(
            key: ValueKey('${f.key}_${_stepsGen}_$i'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 8),
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: NColors.yellow,
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(fontSize: 12, color: Colors.black),
                  ),
                ),
              ),
              Expanded(
                child: TextFormField(
                  initialValue: steps[i],
                  focusNode: _rows.of((f.key, _stepsGen, i)),
                  readOnly: widget.viewMode,
                  maxLines: null,
                  decoration: const InputDecoration(
                    isDense: true,
                    fillColor: Colors.transparent,
                    hintText: 'Что сделать',
                  ),
                  onChanged: (v) {
                    steps[i] = v;
                    _set(f.key, steps);
                  },
                ),
              ),
              if (!widget.viewMode)
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    steps.removeAt(i);
                    _stepsGen++;
                    commit();
                  },
                ),
            ],
          ),
        if (!widget.viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Шаг'),
              onPressed: () {
                steps.add('');
                commit();
                _rows.ask((f.key, _stepsGen, steps.length - 1));
              },
            ),
          ),
      ],
    );
  }

  Widget _progress() {
    final u = progressUnits(node.str('kind'));
    final p = progressOf(node);
    final parts = partsOf(node);
    void done() {
      widget.onChanged();
      setState(() {});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (node.hasParts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'Частей: ${parts.done} из ${parts.total} — по таблице ниже',
              key: const Key('partsSummary'),
              style: TextStyle(color: NColors.textDim),
            ),
          )
        else
          _counter(
            id: 'parts',
            label: u.parts,
            short: u.partsShort,
            done: parts.done,
            total: parts.total,
            setDone: (v) {
              setPartsDone(node, v);
              done();
            },
            setTotal: (v) {
              setPartsTotal(node, v);
              done();
            },
          ),
        const SizedBox(height: 6),
        _counter(
          id: 'progress',
          label: u.items,
          short: u.itemsShort,
          done: p.done,
          total: p.total,
          setDone: (v) {
            advanceProgress(node, v);
            done();
          },
          setTotal: (v) {
            if (node.hasParts) {
              showSnack(context, 'Сколько всего — считается по частям ниже');
              return;
            }
            setProgressTotal(node, v);
            done();
          },
        ),
      ],
    );
  }

  /// "Серии  135 / 220 · осталось 85   − +1": the first number is how many
  /// were watched/read, the second how many are out; both are tappable.
  Widget _counter({
    required String id,
    required String label,
    required String short,
    required int done,
    required int total,
    required ValueChanged<int> setDone,
    required ValueChanged<int> setTotal,
  }) {
    final view = widget.viewMode;
    if (view && done == 0 && total == 0) return const SizedBox.shrink();
    final left = total - done;
    Future<void> ask(String title, int cur, ValueChanged<int> set) async {
      final t = await promptText(
        context,
        title,
        initial: cur == 0 ? '' : '$cur',
        keyboard: TextInputType.number,
      );
      if (t == null) return;
      set(int.tryParse(t.trim()) ?? 0);
    }

    final lower = label.toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 64,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(label, style: TextStyle(color: NColors.textDim)),
              ),
            ),
            InkWell(
              key: Key('${id}Value'),
              onTap: view
                  ? null
                  : () => ask('$label: сколько уже', done, setDone),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text('$done', style: const TextStyle(fontSize: 20)),
              ),
            ),
            Text(' / ', style: TextStyle(color: NColors.textDim)),
            InkWell(
              key: Key('${id}Total'),
              onTap: view
                  ? null
                  : () => ask('$label: сколько вышло', total, setTotal),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  total == 0 ? '?' : '$total',
                  style: TextStyle(
                    fontSize: 20,
                    color: total == 0 ? NColors.textDim : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                total == 0
                    ? (view ? '' : 'вышло?')
                    : left > 0
                    ? 'осталось $left $short'
                    : 'всё',
                key: Key('${id}Left'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: total > 0 && left <= 0 ? NColors.ok : NColors.textDim,
                ),
              ),
            ),
            if (!view) ...[
              IconButton(
                key: Key('${id}Minus'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove),
                onPressed: done > 0 ? () => setDone(done - 1) : null,
              ),
              FilledButton.tonal(
                key: Key('${id}Plus'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: total > 0 && done >= total
                    ? null
                    : () => setDone(done + 1),
                child: const Text('+1'),
              ),
            ],
          ],
        ),
        if (total > 0)
          Padding(
            padding: const EdgeInsets.only(right: 6, bottom: 2),
            child: LinearProgressIndicator(
              value: (done / total).clamp(0.0, 1.0),
              minHeight: 5,
              borderRadius: BorderRadius.circular(3),
              backgroundColor: NColors.panelLight,
            ),
          )
        else if (!view && id == 'progress')
          Text(
            'Нажмите «?», чтобы указать, сколько $lower вышло',
            style: TextStyle(fontSize: 11, color: NColors.textDim),
          ),
      ],
    );
  }

  Widget _link(TemplateField f) {
    final vault = context.vault;
    final target = vault.get(node.data[f.key] as String?);
    final ok = target != null && !vault.isHidden(target);
    return Wrap(
      spacing: 6,
      children: [
        if (ok)
          InputChip(
            key: Key('link_${f.key}'),
            avatar: const Icon(
              Icons.auto_stories,
              size: 18,
              color: Color(0xFF90CAF9),
            ),
            label: Text(vault.nameOf(target.id)),
            onPressed: () => openNode(context, target),
            onDeleted: widget.viewMode
                ? null
                : () {
                    _set(f.key, null);
                    setState(() {});
                  },
          ),
        if (!widget.viewMode)
          ActionChip(
            key: Key('pick_${f.key}'),
            avatar: const Icon(Icons.link, size: 16),
            label: Text(
              ok
                  ? 'Сменить'
                  : f.linkTemplate == 'title'
                  ? 'Выбрать тайтл'
                  : 'Выбрать',
            ),
            onPressed: () async {
              final picked = await showDialog<Node>(
                context: context,
                builder: (_) => f.linkTemplate == 'title'
                    ? TitlePickerDialog(vault: vault, near: node)
                    : NotePickerDialog(
                        vault: vault,
                        exclude: node.id,
                        hint: f.linkTemplate == 'title'
                            ? 'Новелла, аниме, игра…'
                            : 'Начните вводить название',
                        filter: f.linkTemplate.isEmpty
                            ? (n) => !n.isFolder
                            : (n) => n.data['template'] == f.linkTemplate,
                        allowCreate: f.linkTemplate.isNotEmpty,
                        createTemplate: f.linkTemplate,
                        createIn: node.parentId,
                      ),
              );
              if (picked != null) {
                _set(f.key, picked.id);
                setState(() {});
              }
            },
          ),
      ],
    );
  }

  static const _medals = [
    Color(0xFFFFD54F),
    Color(0xFFCFD8DC),
    Color(0xFFD7A26C),
  ];

  Widget _ranking(TemplateField f) {
    final entries = rankEntries(node, f.key);
    final vault = context.vault;
    void commit() {
      _set(f.key, entries.map((e) => e.toJson()).toList());
      setState(() {});
    }

    Widget place(int i) => CircleAvatar(
      radius: 15,
      backgroundColor: i < 3 ? _medals[i] : NColors.panelLight,
      child: Text(
        '${i + 1}',
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: i < 3 ? Colors.black : NColors.text,
        ),
      ),
    );

    Widget row(int i) {
      final e = entries[i];
      final target = vault.get(e.targetId);
      final linked = target != null && !vault.isHidden(target);
      final closed = linked && vault.isClosed(target);
      return Container(
        key: ValueKey(e.id),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: NColors.panelLight.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.all(6), child: place(i)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (linked)
                    InkWell(
                      onTap: () => openNode(context, target),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                vault.nameOf(target.id),
                                style: const TextStyle(
                                  fontSize: 16,
                                  color: Color(0xFF90CAF9),
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                            if (target.rating > 0 && !closed) ...[
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.star,
                                size: 16,
                                color: NColors.yellow,
                              ),
                              Text(
                                '${target.shownRating}',
                                style: const TextStyle(color: NColors.yellow),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  else
                    TextFormField(
                      key: Key('rank_${e.id}'),
                      initialValue: e.text,
                      focusNode: _rows.of(e.id),
                      readOnly: widget.viewMode,
                      style: const TextStyle(fontSize: 16),
                      decoration: const InputDecoration(
                        isDense: true,
                        fillColor: Colors.transparent,
                        hintText: 'Название',
                      ),
                      onChanged: (v) {
                        e.text = v;
                        _set(f.key, entries.map((x) => x.toJson()).toList());
                      },
                    ),
                  if (!widget.viewMode || e.comment.isNotEmpty)
                    TextFormField(
                      initialValue: e.comment,
                      readOnly: widget.viewMode,
                      maxLines: null,
                      style: TextStyle(fontSize: 13, color: NColors.textDim),
                      decoration: const InputDecoration(
                        isDense: true,
                        fillColor: Colors.transparent,
                        hintText: 'почему на этом месте',
                      ),
                      onChanged: (v) {
                        e.comment = v;
                        _set(f.key, entries.map((x) => x.toJson()).toList());
                      },
                    ),
                ],
              ),
            ),
            if (!widget.viewMode)
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  entries.removeAt(i);
                  commit();
                },
              ),
            if (!widget.viewMode)
              ReorderableDragStartListener(
                index: i,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(4, 10, 8, 10),
                  child: Icon(Icons.drag_handle, color: NColors.textDim),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReorderableListView(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (a, b) {
            entries.insert(b, entries.removeAt(a));
            commit();
          },
          children: [for (var i = 0; i < entries.length; i++) row(i)],
        ),
        if (!widget.viewMode)
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const Key('addPlace'),
                icon: const Icon(Icons.add),
                label: const Text('Место'),
                onPressed: () {
                  final e = RankEntry();
                  entries.add(e);
                  commit();
                  _rows.ask(e.id);
                },
              ),
              TextButton.icon(
                key: const Key('addPlaceFromNote'),
                icon: const Icon(Icons.link),
                label: const Text('Из заметок'),
                onPressed: () async {
                  final picked = await pickNotes(
                    context,
                    vault,
                    exclude: node.id,
                    already: {for (final e in entries) ?e.targetId},
                    kind: pickKindFor(node.str('category')),
                  );
                  if (picked == null || picked.isEmpty) return;
                  entries.addAll([
                    for (final n in picked)
                      RankEntry(text: n.displayTitle, targetId: n.id),
                  ]);
                  commit();
                },
              ),
              TextButton.icon(
                key: const Key('addPlaceFromFolder'),
                icon: const Icon(Icons.folder_copy_outlined),
                label: const Text('Из папки'),
                onPressed: () async {
                  // Everyone of the top's kind in a folder and its
                  // subfolders: a whole squad or faction at once.
                  final p = await pickFolder(
                    context,
                    vault,
                    title: 'Из какой папки (с подпапками)',
                    okLabel: 'ДОБАВИТЬ',
                  );
                  if (p == null || p.$2 == null || !mounted) return;
                  final kind = pickKindFor(node.str('category'));
                  final have = {for (final e in entries) ?e.targetId};
                  final add = [
                    for (final n in selectionContents(vault, [p.$2!]))
                      if (!n.isFolder &&
                          n.id != node.id &&
                          !have.contains(n.id) &&
                          switch (kind) {
                            PickKind.characters =>
                              n.data['template'] == 'character',
                            PickKind.titles => n.data['template'] == 'title',
                            _ => true,
                          })
                        RankEntry(text: n.displayTitle, targetId: n.id),
                  ];
                  if (add.isEmpty) {
                    if (mounted) {
                      showSnack(context, 'В этой папке подходящих нет');
                    }
                    return;
                  }
                  entries.addAll(add);
                  commit();
                },
              ),
              if (entries.isNotEmpty)
                TextButton.icon(
                  key: const Key('clearPlaces'),
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Очистить'),
                  style: TextButton.styleFrom(foregroundColor: NColors.danger),
                  onPressed: () {
                    final saved = [for (final e in entries) e.toJson()];
                    entries.clear();
                    commit();
                    Toasts.instance.show(
                      'Топ очищен',
                      action: ToastAction('ОТМЕНИТЬ', () {
                        _set(f.key, saved);
                        if (mounted) setState(() {});
                      }),
                    );
                  },
                ),
            ],
          ),
        if (entries.length > 1 && !widget.viewMode)
          Padding(
            padding: EdgeInsets.only(left: 8, bottom: 4),
            child: Text(
              'Перетаскивайте за полоски справа, чтобы менять места',
              style: TextStyle(fontSize: 11, color: NColors.textDim),
            ),
          ),
      ],
    );
  }
}

/// 10-point rating: stars to tap or slide along, the score with its word.
class RatingStars extends StatelessWidget {
  final int value;
  final bool readOnly;
  final ValueChanged<int> onChanged;
  const RatingStars({
    super.key,
    required this.value,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      StarBar(value: value, top: true, onChanged: readOnly ? null : onChanged),
      Padding(
        padding: const EdgeInsets.only(left: 4, top: 2),
        child: RatingLabel(
          key: const Key('ratingLabel'),
          value: value,
          size: 22,
          empty: readOnly ? '' : 'Нажми или проведи по звёздам',
        ),
      ),
    ],
  );
}

/// Suggestions = template defaults + everything used in other notes.
Future<List<String>?> pickTags(
  BuildContext context,
  Node node,
  TemplateField f,
  List<String> current,
) {
  final used = <String>{};
  final kind = node.str('kind');
  for (final n in context.vault.inSight) {
    if (n.template?.id == node.template?.id &&
        f.sameOptions(kind, n.str('kind'))) {
      used.addAll(n.fieldValues(f));
    }
  }
  // Other names are this title's own: no one else's to suggest.
  final own = f.key == 'aliases';
  return tagDialog(
    context,
    title: f.label,
    options: own ? const [] : {...f.optionsFor(kind), ...used},
    current: current,
    split: own,
  );
}

/// Picks values out of [options] (those in use first to hand): a field
/// typed in filters them, and a new one that only differs in letter case
/// from one there is that one — no "Гений" and "гений" side by side.
Future<List<String>?> tagDialog(
  BuildContext context, {
  required String title,
  required Iterable<String> options,
  required List<String> current,
  bool split = false,
}) {
  final all = {...options, ...current}.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final selected = current.toSet();
  final q = TextEditingController();
  String? same(String v) {
    final l = v.toLowerCase();
    for (final o in all) {
      if (o.toLowerCase() == l) return o;
    }
    return null;
  }

  void add(String raw, void Function(void Function()) set) {
    final parts = split ? (splitTitleNames(raw) ?? [raw]) : [raw];
    set(() {
      for (final p in parts) {
        final v = p.trim().replaceAll('#', '');
        if (v.isEmpty) continue;
        final have = same(v);
        if (have == null) all.add(v);
        selected.add(have ?? v);
      }
      q.clear();
    });
  }

  return showDialog<List<String>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final text = q.text.trim().toLowerCase();
        final shown = [
          for (final o in all)
            if (text.isEmpty || o.toLowerCase().contains(text)) o,
        ];
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const Key('tagSearch'),
                  controller: q,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Найти или добавить',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: text.isEmpty || same(q.text.trim()) != null
                        ? null
                        : IconButton(
                            key: const Key('tagAdd'),
                            tooltip: 'Добавить «${q.text.trim()}»',
                            icon: const Icon(Icons.add),
                            onPressed: () => add(q.text, set),
                          ),
                  ),
                  onChanged: (_) => set(() {}),
                  // Enter adds the chip and the keyboard stays for the next.
                  onEditingComplete: () {},
                  onSubmitted: (v) => add(
                    shown.length == 1 && text.isNotEmpty ? shown.first : v,
                    set,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final o in shown)
                          FilterChip(
                            key: Key('tagOpt_$o'),
                            label: Text(o),
                            selected: selected.contains(o),
                            onSelected: (s) => set(
                              () => s ? selected.add(o) : selected.remove(o),
                            ),
                          ),
                        if (text.isNotEmpty && same(q.text.trim()) == null)
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 16),
                            label: Text('«${q.text.trim()}»'),
                            onPressed: () => add(q.text, set),
                          ),
                        if (text.isEmpty)
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 16),
                            label: const Text('Новый'),
                            onPressed: () async {
                              final t = await promptText(c, 'Новое значение');
                              if (t != null) add(t, set);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              key: const Key('tagsDone'),
              onPressed: () => Navigator.pop(c, [
                for (final o in all)
                  if (selected.contains(o)) o,
              ]),
              child: const Text('ГОТОВО'),
            ),
          ],
        );
      },
    ),
  );
}
