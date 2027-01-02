import '../web/web_photos_screen.dart' show aboutFromSite, checkSite, sitesOf;

import 'dart:async';

import '../widgets/similar_media.dart' show openSimilar;
import '../changes_view.dart';
import '../../data/story.dart' show findParts, isStory;
import '../story/story_import.dart';
import '../story/story_header.dart';
import '../story/story_view.dart';
import '../widgets/spoiler_veil.dart';
import '../widgets/key_view.dart';
import '../widgets/lifestyle_view.dart';

import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/character.dart' show showsPowers;
import '../../data/media_tags.dart';
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/recipe.dart';
import '../../data/relations.dart';
import '../../data/templates.dart';
import '../widgets/world_map.dart';
import '../../data/vault.dart';
import '../../data/vault_store.dart';
import '../app_scope.dart';
import '../../services/slow_log.dart';
import '../dialogs/dialogs.dart';
import '../export_text.dart';
import '../pdf_export.dart';
import '../menus.dart';
import '../navigation.dart';
import '../folder_pack_ui.dart' show exportFolderFlow;
import '../folder_shrink.dart' show openFolderShrink;
import 'compare_screen.dart' show compareWith;
import '../../data/shrink_plan.dart' show canShrink;
import '../../data/smart.dart' show SmartNode;
import '../widgets/note_multi_picker.dart';
import '../widgets/profile_view.dart';
import '../widgets/title_parts_view.dart';
import '../theme.dart';
import '../media_add.dart' show showAddSheet;
import '../widgets/attachments_view.dart';
import '../web/web_where.dart' show isComicNote;
import '../../data/page_who.dart' show pagesWith;
import '../who/who_pages.dart';
import '../widgets/note_media.dart' show pagesInNote, photosOfNoteToChapter;
import '../widgets/photo_gallery.dart';
import '../dialogs/note_info.dart';
import '../widgets/icon_picker.dart';
import '../widgets/item_icon.dart';
import '../widgets/item_tile.dart';
import '../widgets/relations_view.dart';
import '../widgets/reminder_dialog.dart';
import '../widgets/sections_view.dart';
import 'bodies/account_body.dart';
import 'bodies/card_body.dart';
import 'bodies/checklist_body.dart';
import 'history_screen.dart';
import '../widgets/event_view.dart';
import '../widgets/episode_grid.dart';
import '../widgets/forms_view.dart';
import '../widgets/character_views.dart';
import '../../data/episodes.dart';
import 'share_card_screen.dart';
import 'org_sort_screen.dart';
import '../widgets/org_tree.dart';
import 'bodies/note_body.dart';
import 'bodies/person_body.dart';
import '../../data/note_filter.dart';
import 'search_screen.dart' show openFound;
import 'bodies/template_body.dart';
import 'replace_screen.dart';
import '../shikimori_import.dart';
import '../shikimori_character.dart';
import '../title_fill.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/blocks_view.dart' show SectionBlocksState;
import '../widgets/gone_page.dart';
import '../ages/age_mark.dart';

/// Shared editor shell: top bar, title, autosave, attachments, bottom bar.
/// The middle part depends on the note type.
class EditorScreen extends StatefulWidget {
  final String nodeId;
  final bool isNew;

  /// The notes of the list it was opened from, in its order (a folder):
  /// a swipe stays among them.
  final List<String>? around;
  const EditorScreen({
    super.key,
    required this.nodeId,
    this.isNew = false,
    this.around,
  });

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  /// Left once its note was gone: never pop a second screen.

  late final Vault _vault = context.vault;
  late final Node node = _vault.get(widget.nodeId)!;
  late final _title = TextEditingController(text: node.title);
  final _undo = UndoHistoryController();

  /// Each note remembers how it was left: viewing or editing.
  late bool _viewMode = !widget.isNew && _opensInView();

  /// A recipe being written when the app locked: written on after.
  static String? _writingOn;

  bool _opensInView() {
    // Written once, read many times: every field with its choices would
    // only be in the way at the stove.
    if (recipeFilled(node)) {
      final on = _writingOn == node.id;
      _writingOn = null;
      return !on;
    }
    return (node.data['viewMode'] as bool?) ?? _vault.settings.openInViewMode;
  }

  late bool _showRating = node.rating > 0;

  /// The note's fields as created; must be taken when the editor opens
  /// (a lazy value would only be read on close and always match).
  String? _initialData;

  /// Tags it was made with (the folder's own).
  late final String _initialTags;

  /// The note as it was when opened: kept as a version on the first edit.
  /// The note as it was when opened (the version saved on the first edit).
  Node? _beforeCopy;
  Node get _before => _beforeCopy!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_beforeCopy == null) {
      _initialTags = widget.isNew ? node.tags.join('\n') : '';
      _app.enterPlace(node.id);
      addRecent(_vault, node);
    }
    _beforeCopy ??= node.clone();
    _initialData ??= widget.isNew ? jsonEncode(node.data) : '';
    _last ??= _state();
  }

  // ---- "Отменить" for the whole note: text, fields, stars, marks.
  // Edits close together (typing a word) make one step.
  final _history = <String>[];
  String? _last;
  bool _histPending = false;
  Timer? _histTimer;

  /// Rebuilds the body after an undo, so fields re-read the note.
  int _rev = 0;

  /// The parts of a long book, as they were at the steps: a step names
  /// them by number instead of holding the whole text.
  final _books = <Object?>[];
  int _bookNow() {
    final parts = node.data['sections'];
    if (!VaultStore.hasLongParts(node)) return -1;
    final i = _books.indexWhere((b) => identical(b, parts));
    if (i >= 0) return i;
    _books.add(parts);
    return _books.length - 1;
  }

  String _state() {
    final book = _bookNow();
    return jsonEncode({
      if (book >= 0) 'b': book,
      't': node.title,
      'd': {
        for (final e in node.data.entries)
          if (e.key != 'viewMode' && (book < 0 || e.key != 'sections'))
            e.key: e.value,
      },
      'g': node.tags,
    });
  }

  void _commitHistory() {
    _histTimer?.cancel();
    _histPending = false;
    final now = _state();
    if (now == _last) return;
    _history.add(_last!);
    // A long text is held whole by every step: fewer of them then.
    var held = _history.fold(0, (n, s) => n + s.length);
    while (_history.length > 1 && (_history.length > 100 || held > 10000000)) {
      held -= _history.removeAt(0).length;
    }
    _last = now;
  }

  /// A story's parts were written on their own screen, with an undo of
  /// their own: the steps kept here would bring back the old text.
  void _returned() {
    _histTimer?.cancel();
    _histPending = false;
    _history.clear();
    _books.clear();
    _last = _state();
    if (mounted) setState(() {});
  }

  bool get _canUndo => _history.isNotEmpty || _histPending;

  void _undoStep() {
    _commitHistory();
    if (_history.isEmpty) return;
    final prev = jsonDecode(_history.removeLast()) as Map<String, dynamic>;
    final viewMode = node.data['viewMode'];
    node.title = prev['t'] as String;
    node.data = Map<String, dynamic>.from(prev['d'] as Map);
    if (prev['b'] case final int b) node.data['sections'] = _books[b];
    if (viewMode != null) node.data['viewMode'] = viewMode;
    node.tags = List<String>.from(prev['g'] as List);
    _last = _state();
    if (_title.text != node.title) _title.text = node.title;
    _reread();
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _saveNow);
    setState(() {});
  }

  bool _versioned = false;

  /// "Скрыть лишнее": everything as one plain text.
  bool _plain = false;
  Timer? _debounce;
  bool _dirty = false;

  /// Reopened as another screen (after autofill): nothing to finish here.
  bool _handedOver = false;
  late final _app = context.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.beforeLock.add(_flushNow);
      if (mounted && migrateLegacy(node)) changed();
    });
  }

  /// For «Где притормаживает»: how big this note is, without a word of it.
  String _size() {
    if (_vault.isBehindLock(node) ||
        _vault.path(node.parentId).any((f) => f.isLocked)) {
      return '';
    }
    final seen = node.attachments
        .where(
          (a) =>
              a.kind == AttachmentKind.image || a.kind == AttachmentKind.video,
        )
        .length;
    final files = node.attachments.length - seen;
    final parts = node.sections;
    final letters = parts.fold(node.text.length, (n, s) => n + s.text.length);
    return [
      node.template?.name ?? 'обычная',
      if (seen > 0) 'фото и видео $seen',
      if (files > 0) 'файлов $files',
      if (parts.isNotEmpty) 'частей ${parts.length}',
      'знаков $letters',
    ].join(', ');
  }

  /// Writes pending edits immediately (used right before the app locks).
  void _flushNow() {
    _debounce?.cancel();
    if (_dirty) {
      _dirty = false;
      _vault.save(node);
    }
  }

  @override
  void dispose() {
    _app.beforeLock.remove(_flushNow);
    final about = SlowLog.instance.about;
    if (about['Запись'] == _size) about.remove('Запись');
    if (_app.closing && !_viewMode && recipeFilled(node)) _writingOn = node.id;
    _app.leavePlace(node.id);
    _debounce?.cancel();
    _histTimer?.cancel();
    // Notifying listeners while the tree is being torn down is not allowed.
    Future.microtask(_finish);
    _title.dispose();
    _undo.dispose();
    super.dispose();
  }

  void changed() {
    // «ОТМЕНИТЬ» of a message still shown after the note was left.
    if (!mounted) {
      if (_vault.isDisposed || _vault.get(node.id) == null) return;
      _vault.save(node);
      return;
    }
    if (!_versioned && !widget.isNew && _vault.settings.history) {
      _versioned = true;
      _vault.snapshot(_before);
    }
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _saveNow);
    _histPending = true;
    _histTimer?.cancel();
    _histTimer = Timer(const Duration(milliseconds: 800), () {
      final could = _canUndo;
      _commitHistory();
      // Only when the button changes: a rebuild here would reset widgets
      // that keep their own copy of the note (a tier list's open menu).
      if (mounted && could != _canUndo) setState(() {});
    });
    setState(() {});
  }

  /// Stored with the note, but it is not an edit: no new date or version.
  void _rememberViewMode() {
    if (recipeFilled(node)) return;
    if (_viewMode == _vault.settings.openInViewMode) {
      node.data.remove('viewMode');
    } else {
      node.data['viewMode'] = _viewMode;
    }
    if (_dirty) return; // goes to disk with the pending edit
    _vault.save(node, touch: false);
  }

  Future<void> _saveNow() async {
    if (!_dirty) return;
    _dirty = false;
    await _vault.save(node);
  }

  void _finish() {
    if (_handedOver) return;
    if (_vault.isDisposed || _vault.get(node.id) == null) {
      return; // locked / deleted
    }
    if (widget.isNew && _isEmpty()) {
      _vault.purge(node.id);
      return;
    }
    if (_dirty) {
      _dirty = false;
      _vault.save(node);
    }
    final was = _before.title;
    if (!widget.isNew && was.trim().isNotEmpty && was != node.title) {
      final j = _vault.remember([node.id]);
      j[node.id]!['title'] = was;
      logChange(_vault, 'Название: «$was» → «${node.displayTitle}»', j);
    }
  }

  /// Autofill from Shikimori, then reopen so the fields show it.
  Future<void> _webFill() async {
    _dirty = true;
    await _saveNow();
    if (!mounted) return;
    if (await fillTitleOnline(context, node) && mounted) {
      _handedOver = true;
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => EditorScreen(nodeId: node.id)),
      );
    }
  }

  Future<void> _shikimori() async {
    _dirty = true;
    await _saveNow();
    if (!mounted) return;
    if (_isChar) {
      if (await fillCharacterFromShikimori(context, node) && mounted) {
        _handedOver = true;
        await Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => EditorScreen(nodeId: node.id)),
        );
      }
      return;
    }
    final filled = await fillFromShikimori(context, node);
    if (filled == null || !mounted) return;
    _handedOver = true;
    // Another title was filled instead: this one goes if it is still empty.
    if (filled.id != node.id && widget.isNew && _isEmpty()) {
      await _vault.purge(node.id);
    }
    if (!mounted) return;
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => EditorScreen(nodeId: filled.id)),
    );
  }

  bool _isEmpty() {
    if (node.title.trim().isNotEmpty ||
        node.attachments.isNotEmpty ||
        node.tags.join('\n') != _initialTags) {
      return false;
    }
    // A just-created note that still holds only what it was created with
    // (template, preset type) is considered empty.
    // …or had a block added and left without a word.
    final data = {...node.data}
      ..remove('viewMode')
      ..remove('marks');
    if (node.namedSections.isEmpty && (node.flow?.isEmpty ?? false)) {
      data.remove('sections');
    }
    if (node.text.isEmpty) data.remove('text');
    return jsonEncode(data) == _initialData;
  }

  /// «Kaguya-sama / Госпожа Кагуя»: the first stays the name, the rest
  /// go to the other names.
  void _splitTitle() {
    final names = splitTitleNames(_title.text);
    if (names == null) return;
    final aliases = [
      for (final a in (node.data['aliases'] as List?) ?? const []) '$a',
    ];
    for (final a in names.skip(1)) {
      if (!aliases.any((x) => x.toLowerCase() == a.toLowerCase())) {
        aliases.add(a);
      }
    }
    node.data['aliases'] = aliases;
    _title.text = names.first;
    node.title = names.first;
    changed();
    setState(() {});
    Toasts.instance.show('Остальные названия — под названием, в шапке');
  }

  String get _titleHint =>
      node.template?.titleHint ??
      switch (node.type) {
        NodeType.account => 'Сервис (например, Mail.ru)',
        NodeType.person => 'Имя',
        NodeType.checklist => 'Название списка',
        _ => 'Заголовок',
      };

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: _vault,
      builder: (context, _) {
        if (_vault.get(node.id) == null || _vault.isHidden(node)) {
          return const GonePage();
        }
        SlowLog.instance.about['Запись'] = _size;
        final parent = _vault.get(node.parentId);
        final secret =
            node.type == NodeType.account ||
            node.template?.id == 'card' ||
            (node.template?.fields.any((f) => f.secret) ?? false) ||
            _vault.path(node.parentId).any((f) => f.isLocked);
        return SecureZone(
          active: secret,
          child: Scaffold(
            appBar: AppBar(
              centerTitle: false,
              titleSpacing: 0,
              title: _FolderChip(
                label: parent?.displayTitle ?? 'Главная',
                onTap: () => moveItems(context, [node.id]),
              ),
              actions: [
                if (_plain)
                  IconButton(
                    key: const Key('plainToggle'),
                    tooltip: _plain
                        ? 'Обычный вид'
                        : 'Скрыть лишнее (всё одним текстом)',
                    icon: Icon(
                      _plain ? Icons.view_agenda : Icons.subject,
                      color: _plain ? context.accent : null,
                    ),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() => _plain = !_plain);
                    },
                  ),
                if (!_plain)
                  IconButton(
                    key: const Key('viewToggle'),
                    tooltip: _viewMode ? 'Редактировать' : 'Режим просмотра',
                    icon: Icon(_viewMode ? Icons.edit : Icons.visibility),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() => _viewMode = !_viewMode);
                      _rememberViewMode();
                    },
                  ),
                if (!_viewMode &&
                    !_plain &&
                    (shikiInBar(node) ||
                        (canUseShikimoriChar(node) &&
                            node.text.trim().isEmpty)))
                  IconButton(
                    key: const Key('shikiButton'),
                    tooltip: 'Заполнить из Shikimori',
                    icon: const Icon(Icons.travel_explore),
                    onPressed: _shikimori,
                  ),
                if (!_viewMode &&
                    !_plain &&
                    canFillOnline(node) &&
                    notFilledOnline(node) &&
                    node.data['shiki'] == null)
                  IconButton(
                    key: const Key('webFillButton'),
                    tooltip: 'Заполнить ${onlineSourceName(node)}',
                    icon: const Icon(Icons.travel_explore),
                    onPressed: _webFill,
                  ),
                if (!_viewMode && !_plain)
                  IconButton(
                    key: const Key('noteUndo'),
                    tooltip: 'Отменить',
                    icon: const Icon(Icons.undo),
                    onPressed: _canUndo ? _undoStep : null,
                  ),
                IconButton(
                  tooltip: node.starred
                      ? 'Убрать из избранного'
                      : 'В избранное',
                  icon: Icon(
                    node.starred ? Icons.star : Icons.star_border,
                    color: node.starred ? NColors.yellow : null,
                  ),
                  onPressed: () => _vault.toggleStar(node.id),
                ),
                _menu(),
              ],
              bottom: _quickBar(),
            ),
            body: _plain
                ? _PlainView(node: node)
                : _withStyles(
                    ListView(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                      children: [
                        if (_siblings() case final list? when list.length > 1)
                          _SiblingBar(
                            index: list.indexWhere((n) => n.id == node.id),
                            count: list.length,
                            onGo: (step) => _goSibling(step),
                          ),
                        if (!widget.isNew)
                          ChangesStrip(key: const Key('changes'), node: node),
                        _Panel(
                          child: TextField(
                            key: const Key('titleField'),
                            controller: _title,
                            readOnly: _viewMode,
                            // A plain note starts in its text, everything else (templates
                            // too: аниме, персонаж…) in the title.
                            autofocus:
                                widget.isNew &&
                                (node.type != NodeType.note ||
                                    node.template != null),
                            style: const TextStyle(fontSize: 18),
                            textCapitalization: TextCapitalization.sentences,
                            // A long name wraps; Enter still just closes.
                            minLines: 1,
                            maxLines: 4,
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              hintText: _titleHint,
                              suffixIcon:
                                  !_viewMode &&
                                      splitTitleNames(_title.text) != null
                                  ? IconButton(
                                      key: const Key('titleSplit'),
                                      tooltip:
                                          'Разделить: первое — название, '
                                          'остальные — в «Другие названия»',
                                      icon: const Icon(Icons.call_split),
                                      onPressed: _splitTitle,
                                    )
                                  : null,
                            ),
                            onChanged: (v) {
                              node.title = v;
                              changed();
                              setState(() {});
                            },
                          ),
                        ),
                        if (node.template?.id == 'technique' &&
                            (!_viewMode || node.str('meaning').isNotEmpty))
                          _Meaning(
                            node: node,
                            readOnly: _viewMode,
                            onChanged: changed,
                          ),
                        if (!_rich &&
                            !(_viewMode && node.template?.id == 'recipe'))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                            child: Text(
                              'Изменено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(node.updatedAt)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: NColors.textDim,
                              ),
                            ),
                          ),
                        if (_rich && node.tags.isEmpty)
                          const SizedBox(height: 6),
                        if (node.reminder != null)
                          _ReminderChip(
                            node: node,
                            onEdit: _viewMode ? null : _editReminder,
                          ),
                        if (_showRating && node.template == null)
                          _RatingRow(
                            node: node,
                            readOnly: _viewMode,
                            onChanged: changed,
                          ),
                        if (node.tags.isNotEmpty)
                          _TagsRow(
                            node: node,
                            readOnly: _viewMode,
                            onChanged: changed,
                          ),
                        if (!widget.isNew) _LinksButton(node: node),
                        KeyedSubtree(key: ValueKey(_rev), child: _body()),
                        if (node.template?.id == 'title' &&
                            node.str('kind') != 'Игра' &&
                            !node.hasEpisodes)
                          TitlePartsView(title: node, viewMode: _viewMode),
                        if (node.hasEpisodes)
                          EpisodeGrid(title: node, viewMode: _viewMode),
                        if (node.template?.id == 'title')
                          _TitleHub(title: node, onShikimori: _shikimori),
                        if (node.template?.id == 'location')
                          LocationHub(node: node, viewMode: _viewMode),
                        if (_isChar) ..._characterTabs(),
                        if (!_isChar &&
                            node.type != NodeType.account &&
                            !_noRelations.contains(node.template?.id) &&
                            (!_bare && node.template?.id != 'recipe' ||
                                _vault.relationsOf(node).isNotEmpty))
                          RelationsView(
                            node: node,
                            viewMode: _viewMode,
                            cards: const {
                              'group',
                              'event',
                              'technique',
                            }.contains(node.template?.id),
                            hideKinds: switch (node.template?.id) {
                              'group' => const {
                                'hasMember',
                                'leader',
                                'partOf',
                                'subOrg',
                              },
                              'technique' => const {'usedBy'},
                              'location' => const {'resident'},
                              'event' => const {'participant'},
                              'character' => const {'tookPart'},
                              _ => const {},
                            },
                          ),
                        if (!_isChar) ...[
                          // A story's sections are its parts, shown above.
                          if (!isStory(node))
                            SectionsView(
                              key: _sectionsKey,
                              node: node,
                              viewMode: _viewMode,
                              onChanged: changed,
                              showAdd: !_bare,
                            ),
                          AttachmentsView(
                            node: node,
                            readOnly: _viewMode,
                            barShown: !_viewMode && !_rich,
                          ),
                          _Backlinks(node: node),
                        ],
                      ],
                    ),
                  ),
            bottomNavigationBar: _viewMode || _plain || _rich
                ? null
                : AttachmentBar(node: node),
          ),
        );
      },
    );
  }

  /// The characters of this character's title, in the title's order:
  /// a swipe goes to the next one.
  List<Node>? _siblings() {
    if (!_isChar) return null;
    // Opened from a folder: the characters of that folder, as it shows
    // them (not all 92 of the title).
    if (widget.around case final ids?) {
      final list = [
        for (final id in ids)
          if (_vault.get(id) case final n?
              when n.data['template'] == 'character')
            n,
      ];
      if (list.any((n) => n.id == node.id)) return list;
    }
    final title = _vault.get(node.str('sourceId'));
    if (title == null) return null;
    final list = _vault.workCharacters(title);
    return list.any((n) => n.id == node.id) ? list : null;
  }

  Future<void> _goSibling(int step) async {
    final list = _siblings();
    if (list == null || list.length < 2) return;
    final at = list.indexWhere((n) => n.id == node.id);
    final next = list[(at + step) % list.length];
    FocusScope.of(context).unfocus();
    await _saveNow();
    if (!mounted) return;
    await Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, _, _) =>
            EditorScreen(nodeId: next.id, around: widget.around),
        transitionDuration: const Duration(milliseconds: 220),
        transitionsBuilder: (_, a, _, child) => SlideTransition(
          position: Tween(
            begin: Offset(step > 0 ? 1 : -1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
          child: child,
        ),
      ),
    );
  }

  /// The text, and the row of styles over the keyboard while it is written.
  Widget _withStyles(Widget child) => Column(
    children: [
      Expanded(child: _swipeable(child)),
      if (!_viewMode)
        WritingBars(
          node: node,
          files: !_plain && !_rich,
          onBlock: _bare ? _addBlock : null,
        ),
    ],
  );

  /// A quick sideways swipe on a character: the next / previous one.
  Widget _swipeable(Widget child) {
    if (!_isChar) return child;
    return GestureDetector(
      key: const Key('charSwipe'),
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() < 500) return;
        _goSibling(v < 0 ? 1 : -1);
      },
      child: child,
    );
  }

  /// A plain note: just text, no anime-card buttons under it.
  bool get _bare => node.type == NodeType.note && node.template == null;

  /// A card of a story (title, character, organisation…): its photos live
  /// in its header, so no attach bar and no "edited" line.
  bool get _rich => _richCards.contains(node.template?.id);

  /// New ones after an undo: the sections keep a copy of what they show.
  var _sectionsKey = GlobalKey<SectionsViewState>();
  var _flowKey = GlobalKey<SectionBlocksState>();

  /// Everything on the screen is read from the note again.
  void _reread() {
    _rev++;
    _sectionsKey = GlobalKey();
    _flowKey = GlobalKey();
  }

  void _addBlock() => _flowKey.currentState?.addAny();

  bool get _isChar =>
      node.type == NodeType.note && node.template?.id == 'character';

  /// Tab of a character: Обзор, Связи, Путь, Фото.
  /// A character's tab (Обзор, Связи…) stays as it was left while the
  /// app runs.
  static final _charTabs = <String, int>{};
  int get _charTab => _charTabs[node.id] ?? 0;
  set _charTab(int v) => _charTabs[node.id] = v;

  List<Widget> _characterTabs() {
    final allRels = withoutRepeats(_vault.relationsOf(node));
    final rels = allRels
        .where((r) => r.kind.id != 'tookPart' && r.kind.id != 'technique')
        .length;
    final hasTechniques = allRels.any((r) => r.kind.id == 'technique');
    final powers = showsPowers(
      node,
      source: _vault.get(node.str('sourceId')),
      hasTechniques: hasTechniques,
    );
    final path = pathCount(context, node);
    final photos = allPhotoIds(node).length + pagesWith(_vault, node.id).length;
    final tabs = [
      ('Обзор', 0),
      ('Связи', rels),
      ('Путь', path),
      ('Фото', photos),
    ];
    const ids = ['about', 'rels', 'path', 'photos'];
    final accent = context.accent;
    final bar = Container(
      key: const Key('charTabs'),
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: NColors.panelLight)),
      ),
      child: Row(
        children: [
          for (final (i, (label, count)) in tabs.indexed)
            Expanded(
              child: InkWell(
                key: Key('charTab_${ids[i]}'),
                onTap: () => setState(() => _charTab = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _charTab == i ? accent : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text(
                    count > 0 ? '$label $count' : label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      color: _charTab == i ? accent : NColors.textDim,
                      fontWeight: _charTab == i ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final content = switch (_charTab) {
      1 => [
        RelationsView(
          node: node,
          viewMode: _viewMode,
          cards: true,
          hideKinds: const {'tookPart', 'technique'},
        ),
        const SizedBox(height: 8),
        RelationsMap(node: node),
      ],
      2 => [CharacterPath(node: node, viewMode: _viewMode, onChanged: changed)],
      3 => [
        PhotoGrid(
          node: node,
          readOnly: _viewMode,
          onChanged: () => setState(() {}),
        ),
        WhoPages(node.id),
        AttachmentsView(
          node: node,
          readOnly: _viewMode,
          noImages: true,
          barShown: true,
        ),
      ],
      _ => [
        const SizedBox(height: 8),
        NoteBody(
          node: node,
          viewMode: _viewMode,
          undo: _undo,
          hint: node.template?.contentHint ?? 'Содержимое',
          onChanged: changed,
        ),
        QuotesView(node: node, viewMode: _viewMode, onChanged: changed),
        if (powers)
          RelationsView(
            node: node,
            viewMode: _viewMode,
            cards: true,
            onlyKinds: const {'technique'},
            title: 'Техники',
            addType: 'technique',
            addLabel: 'Техника',
            addKey: const Key('addTechnique'),
          ),
        ProfileView(node: node, viewMode: _viewMode),
        if (powers) FormsView(node: node, viewMode: _viewMode),
        if (!_viewMode && (!powers || (!hasTechniques && node.forms.isEmpty)))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: Key(powers ? 'hidePowers' : 'showPowers'),
              icon: Icon(
                powers ? Icons.visibility_off_outlined : Icons.bolt,
                size: 18,
              ),
              label: Text(
                powers ? 'Скрыть техники и формы' : 'Техники и формы',
              ),
              onPressed: () {
                node.data['powers'] = !powers;
                changed();
              },
            ),
          ),
        SectionsView(
          key: ValueKey('sections$_rev'),
          node: node,
          viewMode: _viewMode,
          onChanged: changed,
        ),
        _Backlinks(node: node),
      ],
    };
    return [bar, ...content];
  }

  Future<void> _editReminder() async {
    final services = context.services;
    final r = await editReminder(context, node);
    if (r == null || !mounted) return;
    node.reminder = r.reminder;
    changed();
    if (r.reminder != null) {
      final ok = await services.requestNotificationPermission();
      if (!ok && mounted) {
        showSnack(
          context,
          'Уведомления запрещены: разрешите их для Notty в настройках телефона',
        );
      }
    }
  }

  Widget _body() {
    switch (node.type) {
      case NodeType.note:
        final t = node.template;
        final content = NoteBody(
          node: node,
          viewMode: _viewMode,
          undo: _undo,
          autofocus: widget.isNew && t == null,
          hint: t?.contentHint ?? 'Содержимое',
          onChanged: changed,
        );
        if (t == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              content,
              FlowBlocks(
                node: node,
                viewMode: _viewMode,
                blocksKey: _flowKey,
                onChanged: changed,
              ),
            ],
          );
        }
        if (t.id == 'map') {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MapBody(node: node, viewMode: _viewMode, onChanged: changed),
              const SizedBox(height: 8),
              content,
            ],
          );
        }
        if (t.id == 'card') {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardBody(node: node, viewMode: _viewMode, onChanged: changed),
              const SizedBox(height: 8),
              content,
            ],
          );
        }
        // A character: header and details here, the rest in tabs.
        if (t.id == 'character') {
          return TemplateBody(
            node: node,
            template: t,
            viewMode: _viewMode,
            onChanged: changed,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A title shows its poster in the header; more photos below.
            if (hasGallery(node) && !_headerPhoto.contains(t.id))
              PhotoGallery(
                node: node,
                readOnly: _viewMode,
                onChanged: () => setState(() {}),
              ),
            if (t.id == 'story')
              StoryHeader(
                node: node,
                viewMode: _viewMode,
                onChanged: () {
                  changed();
                  // The fields under «Подробнее» show the same.
                  setState(() => _filled++);
                },
              ),
            if (t.id == 'story' && _aboutFirst) _foldable(content, t),
            if (t.id == 'story')
              StoryView(
                node: node,
                viewMode: _viewMode,
                onChanged: changed,
                onReturned: _returned,
              ),
            if (t.id == 'story' && !_aboutFirst) ...[
              const SizedBox(height: 8),
              _foldable(content, t),
              const SizedBox(height: 8),
            ],
            OnMapsChips(node: node),
            if (t.id == 'car') CarSummary(node: node),
            TemplateBody(
              key: ValueKey(('fields', _filled)),
              node: node,
              template: t,
              viewMode: _viewMode,
              onChanged: changed,
            ),
            // Who is in it comes right under the header.
            if (t.id == 'group') GroupHub(group: node, viewMode: _viewMode),
            if (t.id == 'technique')
              TechniqueHub(node: node, viewMode: _viewMode),
            if (t.id == 'event') EventHub(event: node, viewMode: _viewMode),
            if (const {'group', 'technique', 'event'}.contains(t.id))
              const SizedBox(height: 8),
            if (_headerPhoto.contains(t.id) && node.gallery.length > 1)
              PhotoGallery(
                node: node,
                compact: true,
                readOnly: _viewMode,
                onChanged: () => setState(() {}),
              ),
            if (isComicNote(node) && pagesInNote(node).length >= 4)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('photosToChapter'),
                  icon: const Icon(Icons.auto_stories_outlined, size: 20),
                  label: Text(
                    'Сделать главой эти фото: ${pagesInNote(node).length}',
                  ),
                  onPressed: () async {
                    if (await photosOfNoteToChapter(context, node) && mounted) {
                      changed();
                    }
                  },
                ),
              ),
            if (t.id == 'wifi') WifiActions(node: node),
            if (t.id == 'ecp')
              KeyActions(
                node: node,
                onChanged: () => setState(() => _filled++),
              ),
            if (t.id == 'place') PlaceActions(node: node),
            if (t.id != 'story' &&
                !(t.id == 'recipe' && _viewMode && node.text.trim().isEmpty))
              _foldable(content, t),
          ],
        );
      case NodeType.checklist:
        return ChecklistBody(
          node: node,
          viewMode: _viewMode,
          onChanged: changed,
        );
      case NodeType.account:
        return AccountBody(node: node, viewMode: _viewMode, onChanged: changed);
      case NodeType.person:
        return PersonBody(node: node, viewMode: _viewMode, onChanged: changed);
      case NodeType.folder:
        return const SizedBox.shrink();
    }
  }

  /// What a story is about stands over its parts, once it is told.
  late final _aboutFirst = node.text.trim().isNotEmpty;

  /// Fields filled from a file: they are made anew to show it.
  int _filled = 0;

  /// The text of a template note (описание, впечатления) folds away and
  /// stays folded for this note. A long one from Shikimori starts folded.
  Widget _foldable(Widget content, NoteTemplate t) {
    // Titles have a long page; elsewhere the text is the page.
    if (t.id != 'title' && t.id != 'story') return content;
    final text = node.text.trim();
    final folded =
        node.data['textFolded'] as bool? ??
        text.length > (t.id == 'story' ? 240 : 600);
    final label = t.id == 'story' ? 'О чём' : 'Описание и впечатления';
    Future<void> toggle() async {
      setState(() => node.data['textFolded'] = !folded);
      // Not an edit: «Изменено» stays as it was.
      if (!_dirty) await _vault.save(node, touch: false);
    }

    final preview = text
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'[#*_>`\[\]]'), '').trim())
        .where((l) => l.isNotEmpty)
        .take(2)
        .join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('textFold'),
          borderRadius: BorderRadius.circular(8),
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: Row(
              children: [
                Icon(
                  folded ? Icons.chevron_right : Icons.expand_more,
                  size: 20,
                  color: NColors.textDim,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    folded && text.isEmpty ? '$label · пусто' : label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
                Text(
                  folded ? 'развернуть' : 'свернуть',
                  style: TextStyle(color: context.accent, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
        if (!folded)
          content
        else if (preview.isNotEmpty)
          InkWell(
            key: const Key('textFoldPreview'),
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 0, 4, 8),
              child: Text(
                preview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 13.5),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _act(String v) async {
    switch (v) {
      case 'keepWatched':
        await _saveNow();
        if (!mounted) return;
        await keepWatched(context, node);
        if (mounted) setState(() {});
      case 'pin':
        await _vault.togglePin(node.id);
      case 'tags':
        // Tags already used elsewhere are offered: no near-duplicates.
        final used = knownTags(_vault);
        final picked = await tagDialog(
          context,
          title: 'Теги',
          options: used,
          current: node.tags,
        );
        if (picked != null) {
          node.tags
            ..clear()
            ..addAll(picked);
          changed();
        }
      case 'rating':
        setState(() => _showRating = !_showRating);
        if (!_showRating && node.rating != 0) {
          node.data.remove('rating');
          changed();
        }
      case 'copyText':
        await context.services.copy(exportText(node, vault: _vault));
        if (mounted) showSnack(context, 'Текст скопирован');
      case 'share':
        await context.services.shareText(exportText(node, vault: _vault));
      case 'shiki':
        await _shikimori();
      case 'web':
        await _webFill();
      case 'pdf':
        await _saveNow();
        if (mounted) await sharePdf(context, node);
      case 'reminder':
        await _editReminder();
      case 'relation':
        await addRelationFlow(context, node);
      case 'story':
        _dirty = true;
        await _saveNow();
        if (!mounted) return;
        final story = await noteToStory(context, node);
        if (story == null || !mounted) return;
        showSnack(context, 'Рассказ создан рядом, заметка осталась');
        await openNode(context, story);
      case 'storyTxt':
        await _saveNow();
        if (mounted) await shareStoryText(context, node);
      case 'section':
        await _sectionsKey.currentState?.add();
      case 'replace':
        FocusScope.of(context).unfocus();
        await _saveNow();
        if (!mounted) return;
        await openReplace(
          context,
          node,
          reread: () {
            if (!mounted) return;
            _reread();
            changed();
          },
        );
      case 'plain':
        FocusScope.of(context).unfocus();
        setState(() => _plain = true);
      case 'attach':
        await showAddSheet(context, node);
      case 'graph':
        await openGraph(context, node);
      case 'icon':
        if (await pickNoteIcon(context, node)) changed();
      case 'history':
        await _saveNow();
        if (!mounted) return;
        final restored = await Navigator.push<bool>(
          context,
          MaterialPageRoute(builder: (_) => HistoryScreen(nodeId: node.id)),
        );
        // Fields on this screen still hold the old text: reopen it.
        if (restored == true && mounted) {
          _dirty = false;
          await Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => EditorScreen(nodeId: node.id)),
          );
        }
      case 'image':
        await _saveNow();
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ShareCardScreen(nodeId: node.id)),
        );
      case 'shrink':
        await _saveNow();
        if (mounted) await openFolderShrink(context, [node.id]);
      case 'packOut':
        await _saveNow();
        if (mounted) await exportFolderFlow(context, node);
      case 'compare':
        await _saveNow();
        if (mounted) await compareWith(context, node);
      case 'siteAbout':
        await _saveNow();
        if (mounted) await aboutFromSite(context, node);
      case 'siteNew':
        await _saveNow();
        if (mounted) await checkSite(context, node);
      case 'same':
        await _saveNow();
        if (mounted) await openSimilar(context, [node.id]);
      case 'age':
        await markAgeOfNotes(context, [node]);
      case 'info':
        await _saveNow();
        if (mounted) await showNoteInfo(context, node);
      case 'move':
        await moveItems(context, [node.id]);
      case 'duplicate':
        await _saveNow();
        final copy = await _vault.duplicate(node.id);
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => EditorScreen(nodeId: copy.id)),
          );
        }
      case 'delete':
        await _saveNow();
        if (!mounted) return;
        final nav = Navigator.of(context);
        final route = ModalRoute.of(context);
        await deleteItems(context, [node.id]);
        // Deleted (not cancelled): this screen goes, once.
        final gone = _vault.get(node.id) == null || _vault.isHidden(node);
        if (gone && route != null && route.isCurrent) {
          nav.pop();
        }
    }
  }

  /// The lines of the menu that suit this note, as they read now.
  Map<String, String> _lines() => {
    if (canUseShikimori(node) || canUseShikimoriChar(node))
      'shiki': canUseShikimori(node) && node.data['shiki'] != null
          ? 'Проверить новое на Shikimori'
          : 'Заполнить из Shikimori',
    if (canFillOnline(node)) 'web': 'Заполнить ${onlineSourceName(node)}',
    if (const {'Манга', 'Манхва', 'Ранобэ'}.contains(node.data['kind']))
      'siteAbout': 'Описание с сайта',
    if (node.template?.id == 'title' && canKeepWatched(node))
      'keepWatched': 'Оставить только просмотренное',
    'pin': node.pinned ? 'Открепить' : 'Закрепить сверху',
    'tags': 'Теги',
    if (node.type == NodeType.note && node.template == null)
      'rating': _showRating ? 'Убрать оценку' : 'Поставить оценку',
    'reminder': node.reminder == null ? 'Напоминание' : 'Изменить напоминание',
    if (_rich && !_viewMode) 'attach': 'Прикрепить (фото, файл, голос…)',
    // Only where there is something to cut: the menu is long as it is.
    if (_bare &&
        (node.text.length > 3000 ||
            node.namedSections.length > 1 ||
            findParts(node.text).length > 1))
      'story': 'Сделать рассказом',
    if (isStory(node)) 'storyTxt': 'Сохранить в .txt',
    if (_bare && !_viewMode) 'section': 'Добавить раздел',
    if (!_plain) 'plain': 'Всё одним текстом',
    if (node.type == NodeType.note || node.type == NodeType.checklist)
      'replace': 'Найти и заменить',
    if (node.type != NodeType.account && node.template?.id != 'card') ...{
      'relation': 'Добавить связь',
      'graph': 'Граф связей',
    },
    if (const {'top', 'tier'}.contains(node.template?.id))
      'image': 'Поделиться картинкой',
    'icon': 'Значок и цвет',
    'history': 'История версий',
    if (sitesOf(node).isNotEmpty) 'siteNew': 'Проверить новое на сайте',
    'age': switch (_vault.media.ageNotes[node.id]) {
      null => 'Возраст',
      final a => 'Возраст · ${a.label}',
    },
    'info': 'Сведения',
    if (node.attachments.any((a) => a.hasBlob))
      'same': 'Найти одинаковые файлы',
    if (node.attachments.any(canShrink)) 'shrink': 'Сжать фото и видео',
    if (!node.isSmart) 'packOut': 'Выгрузить в файл (с паролем)',
    if (!node.isSmart && node.template != null) 'compare': 'Сравнить с…',
    'copyText': 'Скопировать как текст',
    'share': 'Поделиться текстом',
    'pdf': 'Сохранить в PDF',
    'move': 'Переместить',
    'duplicate': 'Создать копию',
    'delete': 'Удалить',
  };

  Future<void> _moreMenu(Map<String, String> lines, List<String> ids) async {
    final icons = {for (final l in OwnMenu.note.lines) l.id: l.icon};
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final id in ids)
                ListTile(
                  key: Key('menu_$id'),
                  leading: Icon(icons[id]),
                  title: Text(lines[id]!),
                  onTap: () => Navigator.pop(c, id),
                ),
              const Divider(height: 1),
              ListTile(
                key: const Key('menuOrder'),
                leading: Icon(Icons.tune, color: NColors.textDim),
                title: const Text('Настроить это меню'),
                subtitle: const Text('что видно сразу, а что здесь'),
                onTap: () => Navigator.pop(c, '#order'),
              ),
              ListTile(
                key: const Key('menuQuick'),
                leading: Icon(Icons.apps, color: NColors.textDim),
                title: const Text('Кнопки в заметке'),
                subtitle: const Text('свои 4–5 частых, всегда под рукой'),
                onTap: () => Navigator.pop(c, '#quick'),
              ),
            ],
          ),
        ),
      ),
    );
    if (v == null || !mounted) return;
    if (v == '#order') return openMenuOrder(context, OwnMenu.note);
    if (v == '#quick') return openQuickButtons(context);
    await _act(v);
  }

  /// The buttons the user chose for every note; no line without them.
  PreferredSizeWidget? _quickBar() {
    if (_plain) return null;
    final names = _lines();
    final list = [
      for (final l in quickLines(_vault.settings))
        if (names.containsKey(l.id)) l,
    ];
    if (list.isEmpty) return null;
    return PreferredSize(
      preferredSize: const Size.fromHeight(44),
      child: SizedBox(
        height: 44,
        child: LayoutBuilder(
          builder: (c, box) => ListView(
            key: const Key('noteQuick'),
            scrollDirection: Axis.horizontal,
            children: [
              for (final l in list)
                SizedBox(
                  // They share the width; many are scrolled.
                  width: (box.maxWidth / list.length).clamp(52, 1000),
                  child: IconButton(
                    key: Key('quick_${l.id}'),
                    tooltip: names[l.id],
                    icon: Icon(
                      l.icon,
                      size: 22,
                      color: l.id == 'delete' ? NColors.danger : null,
                    ),
                    onPressed: () => _act(l.id),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menu() {
    return PopupMenuButton<String>(
      key: const Key('editorMenu'),
      onSelected: (v) async {
        if (v != '#more') return _act(v);
        final lines = _lines();
        await _moreMenu(
          lines,
          splitMenu(OwnMenu.note, _vault.settings, {...lines.keys}).$2,
        );
      },
      itemBuilder: (c) {
        final lines = _lines();
        final (now, _) = splitMenu(OwnMenu.note, _vault.settings, {
          ...lines.keys,
        });
        return [
          for (final id in now)
            PopupMenuItem(
              key: Key('menu_$id'),
              value: id,
              child: Text(
                lines[id]!,
                style: id == 'delete' ? TextStyle(color: NColors.danger) : null,
              ),
            ),
          const PopupMenuItem(
            key: Key('menuMore'),
            value: '#more',
            child: Row(
              children: [
                Expanded(child: Text('Ещё')),
                Icon(Icons.chevron_right, size: 20),
              ],
            ),
          ),
        ];
      },
    );
  }
}

/// "‹ 3 из 10 ›" over a character of a title: the others are a swipe
/// (or a tap) away.
class _SiblingBar extends StatelessWidget {
  final int index;
  final int count;
  final void Function(int step) onGo;
  const _SiblingBar({
    required this.index,
    required this.count,
    required this.onGo,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: Row(
      children: [
        IconButton(
          key: const Key('charPrev'),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          iconSize: 20,
          tooltip: 'Предыдущий персонаж',
          icon: const Icon(Icons.chevron_left),
          onPressed: () => onGo(-1),
        ),
        Expanded(
          child: Text(
            'персонаж ${index + 1} из $count · листайте ← →',
            key: const Key('charSiblings'),
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
        ),
        IconButton(
          key: const Key('charNext'),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          iconSize: 20,
          tooltip: 'Следующий персонаж',
          icon: const Icon(Icons.chevron_right),
          onPressed: () => onGo(1),
        ),
      ],
    ),
  );
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(4),
    ),
    child: child,
  );
}

class _FolderChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _FolderChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        // Among many buttons on a small screen only the folder is left.
        child: LayoutBuilder(
          builder: (_, room) =>
              room.maxWidth < 50 ? FittedBox(child: _icon) : _row,
        ),
      ),
    );
  }

  static const _icon = Icon(Icons.folder, color: NColors.yellow);

  Widget get _row => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _icon,
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, color: NColors.textDim),
        ),
      ),
    ],
  );
}

class _RatingRow extends StatelessWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const _RatingRow({
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: RatingStars(
        value: node.shownRating,
        readOnly: readOnly,
        onChanged: (v) {
          if (v == 0) {
            node.data.remove('rating');
          } else {
            node.data['rating'] = v;
          }
          onChanged();
        },
      ),
    );
  }
}

class _TagsRow extends StatefulWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const _TagsRow({
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  State<_TagsRow> createState() => _TagsRowState();
}

class _TagsRowState extends State<_TagsRow> {
  /// A comic may come with thirty of them.
  static const _few = 8;
  bool _all = false;

  Widget _word(String s, VoidCallback go, {Key? key, Color? color}) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(6),
    onTap: go,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      child: Text(
        s,
        style: TextStyle(fontSize: 13, color: color ?? context.accent),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tags = widget.node.tags;
    final shut = !_all && tags.length > _few + 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final t in shut ? tags.take(_few) : tags)
            _word(
              '#$t',
              () => openFound(context, NoteFilter.of(Facet.marks, [t])),
              key: Key('tag_$t'),
            ),
          if (shut)
            _word(
              'ещё ${tags.length - _few}',
              () => setState(() => _all = true),
              key: const Key('tagsMore'),
              color: NColors.textDim,
            ),
          if (!widget.readOnly)
            InkWell(
              key: const Key('tagsEdit'),
              borderRadius: BorderRadius.circular(6),
              onTap: () async {
                await editTags(context, widget.node);
                if (mounted) widget.onChanged();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Icon(
                  Icons.edit_outlined,
                  size: 17,
                  color: NColors.textDim,
                  semanticLabel: 'Изменить метки',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// On a title (novel, anime…): its characters and quick actions.
class _TitleHub extends StatefulWidget {
  final Node title;

  /// Autofill from Shikimori (characters are loaded there).
  final Future<void> Function() onShikimori;
  const _TitleHub({required this.title, required this.onShikimori});

  /// «Списком» or «По организациям», per title, while the app runs.
  static final Map<String, bool> byOrgs = {};

  @override
  State<_TitleHub> createState() => _TitleHubState();
}

class _TitleHubState extends State<_TitleHub> {
  Node get title => widget.title;

  Future<void> _newCharacter(BuildContext context) async {
    final vault = context.vault;
    final n = await vault.createNode(
      NodeType.note,
      title.parentId,
      template: 'character',
    );
    n.data['sourceId'] = title.id;
    await vault.save(n);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorScreen(nodeId: n.id, isNew: true),
      ),
    );
  }

  /// A new character, or ones already in the notebook linked to this title.
  Future<void> _addCharacter(BuildContext context) async {
    final r = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('hubNewCharacter'),
                leading: const Icon(Icons.person_add),
                title: const Text('Создать нового'),
                onTap: () => Navigator.pop(c, true),
              ),
              ListTile(
                key: const Key('hubExistingCharacters'),
                leading: const Icon(Icons.group_add),
                title: const Text('Добавить из существующих…'),
                subtitle: const Text('Можно выбрать сразу несколько'),
                onTap: () => Navigator.pop(c, false),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r) return _newCharacter(context);
    final vault = context.vault;
    var picked = await pickNotes(
      context,
      vault,
      exclude: title.id,
      already: {for (final c in vault.workCharacters(title)) c.id},
      kind: PickKind.characters,
      near: title,
    );
    final ok = [
      for (final n in picked ?? const <Node>[])
        if (n.template?.fields.any((f) => f.key == 'sourceId') ?? false) n,
    ];
    if (ok.isEmpty || !context.mounted) return;
    picked = ok;
    final saved = vault.remember([for (final n in picked) n.id]);
    for (final n in picked) {
      n.data['sourceId'] = title.id;
      await vault.save(n);
    }
    if (context.mounted) {
      undoToast(
        context,
        '«${title.displayTitle}»: добавлено ${picked.length}',
        saved,
      );
    }
  }

  Future<void> _newTop(BuildContext context) async {
    final vault = context.vault;
    final chars = vault.charactersOf(title.id);
    final top = await vault.createNode(
      NodeType.note,
      title.parentId,
      title: 'Топ по силе — ${title.displayTitle}',
      template: 'top',
    );
    top.data.addAll({
      'category': 'Персонажи',
      'sourceId': title.id,
      'ranking': [
        for (final c in chars)
          RankEntry(text: c.displayTitle, targetId: c.id).toJson(),
      ],
    });
    await vault.save(top);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditorScreen(nodeId: top.id)),
    );
  }

  Future<void> _newTier(BuildContext context) async {
    final vault = context.vault;
    final chars = vault.charactersOf(title.id);
    final tier = await vault.createNode(
      NodeType.note,
      title.parentId,
      title: 'Тир-лист по силе — ${title.displayTitle}',
      template: 'tier',
    );
    tier.data['category'] = 'Персонажи';
    tier.data['sourceId'] = title.id;
    setTiers(tier, defaultTiers(), [
      for (final c in chars) RankEntry(text: c.displayTitle, targetId: c.id),
    ]);
    await vault.save(tier);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditorScreen(nodeId: tier.id)),
    );
  }

  Future<void> _newGroup(BuildContext context) async {
    final vault = context.vault;
    final n = await vault.createNode(
      NodeType.note,
      title.parentId,
      template: 'group',
    );
    n.data['sourceId'] = title.id;
    await vault.save(n);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorScreen(nodeId: n.id, isNew: true),
      ),
    );
  }

  Widget _strip(BuildContext context, List<Node> nodes) {
    final vault = context.vault;
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final c in nodes)
            SizedBox(
              width: 84,
              child: SpoilerVeil(
                node: c,
                child: ItemTile(
                  node: c,
                  vault: vault,
                  onTap: () => openNode(context, c),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final chars = vault.workCharacters(title);
    final groups = vault.groupsOf(title.id);
    final index = vault.orgIndex();
    final workGroups = index.groupsOfWork(groups, chars);
    final anyMembers = workGroups.any((g) => index.membersOf(g).isNotEmpty);
    final byOrgs =
        workGroups.isNotEmpty && (_TitleHub.byOrgs[title.id] ?? anyMembers);
    Widget mode(String key, String label, bool on) => Padding(
      padding: const EdgeInsets.only(left: 4),
      child: ChoiceChip(
        key: Key(key),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        selected: byOrgs == on,
        onSelected: (_) => setState(() => _TitleHub.byOrgs[title.id] = on),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Персонажи (${chars.length})',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              if (workGroups.isNotEmpty) ...[
                mode('hubViewList', 'Списком', false),
                mode('hubViewOrgs', 'По организациям', true),
              ],
            ],
          ),
          if (byOrgs)
            OrgTree(
              key: ValueKey('orgTree_${title.id}'),
              groups: workGroups,
              characters: chars,
              index: index,
              memoryKey: title.id,
            ),
          if (!byOrgs && chars.isNotEmpty) _strip(context, chars),
          if (chars.isEmpty && canUseShikimori(title))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('hubShikiChars'),
                icon: const Icon(Icons.travel_explore),
                label: const Text('Загрузить персонажей с Shikimori'),
                onPressed: widget.onShikimori,
              ),
            ),
          if (!byOrgs && groups.isNotEmpty) ...[
            Text(
              'Организации и кланы (${groups.length})',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            _strip(context, groups),
          ],
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('hubAddCharacter'),
                icon: const Icon(Icons.person_add),
                label: const Text('Персонаж'),
                onPressed: () => _addCharacter(context),
              ),
              TextButton.icon(
                key: const Key('hubTop'),
                icon: const Icon(Icons.emoji_events),
                label: const Text('Топ персонажей'),
                onPressed: () => _newTop(context),
              ),
              TextButton.icon(
                key: const Key('hubTier'),
                icon: const Icon(Icons.leaderboard),
                label: const Text('Тир-лист'),
                onPressed: () => _newTier(context),
              ),
              if (chars.isNotEmpty)
                TextButton.icon(
                  key: const Key('hubSort'),
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: const Text('Разложить'),
                  onPressed: () => openOrgSort(context, title),
                ),
              if (title.data['shiki'] != null &&
                  chars.any((c) => c.data['shikiChar'] is int))
                TextButton.icon(
                  key: const Key('hubEnrich'),
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Дополнить'),
                  onPressed: () => enrichTitleCharacters(context, title),
                ),
              TextButton.icon(
                key: const Key('hubGroup'),
                icon: const Icon(Icons.groups),
                label: const Text('Организация'),
                onPressed: () => _newGroup(context),
              ),
              if (chars.isNotEmpty || groups.isNotEmpty)
                TextButton.icon(
                  key: const Key('hubGraph'),
                  icon: const Icon(Icons.hub),
                  label: const Text('Граф'),
                  onPressed: () => openGraph(context, title),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Связано": everything that links to this note, by kind. A long list
/// (a title with a whole universe around it) starts folded to a few, each
/// kind folds on its own, and a search box finds one among many.
class _Backlinks extends StatefulWidget {
  final Node node;

  /// Opened on its own: everything shown, nothing folded away.
  final bool open;
  const _Backlinks({required this.node, this.open = false});

  static List<Node> of(Vault vault, Node node) {
    final isTitle = node.template?.id == 'title';
    return vault
        .backlinks(node.id)
        // characters are already shown in the title hub
        .where(
          (n) =>
              !(isTitle &&
                  const {'character', 'group'}.contains(n.data['template']) &&
                  n.data['sourceId'] == node.id),
        )
        .toList();
  }

  @override
  State<_Backlinks> createState() => _BacklinksState();
}

/// The kinds "Связано" is split into, in this order.
const backlinkKinds = <(String, Set<String>)>[
  ('Персонажи', {'character'}),
  ('Бои и события', {'event'}),
  ('Техники', {'technique'}),
  ('Организации', {'group'}),
  ('Тайтлы', {'title'}),
  ('Места', {'location', 'map', 'place'}),
];

/// Which kind of [n] "Связано" puts it under.
String backlinkKind(Node n) {
  final t = n.data['template'];
  for (final (name, ids) in backlinkKinds) {
    if (ids.contains(t)) return name;
  }
  return 'Другое';
}

class _BacklinksState extends State<_Backlinks> {
  /// Kept while the app is open: what was folded or unfolded, per note
  /// and kind.
  static final _folded = <String>{};
  final _search = TextEditingController();

  /// Lists longer than this start folded.
  static const _few = 5;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final vault = context.vault;
    final links = _Backlinks.of(vault, node);
    if (links.isEmpty) return const SizedBox.shrink();
    final key = node.id;
    // A short list is just shown; a long one starts closed.
    final shut = widget.open
        ? false
        : links.length > _few
        ? !_folded.contains('$key:open')
        : _folded.contains(key);
    final q = _search.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? links
        : links.where((n) => n.displayTitle.toLowerCase().contains(q)).toList();
    final groups = <String, List<Node>>{};
    for (final n in shown) {
      (groups[backlinkKind(n)] ??= []).add(n);
    }
    final order = [
      for (final (name, _) in backlinkKinds)
        if (groups.containsKey(name)) name,
      if (groups.containsKey('Другое')) 'Другое',
    ];
    Widget tile(Node n) => ListTile(
      dense: true,
      leading: SizedBox(width: 32, child: ItemIcon(node: n, size: 28)),
      title: Text(n.displayTitle),
      subtitle: Text(pathLabel(vault, n)),
      onTap: () => openNode(context, n),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const Key('backlinksHead'),
              onTap: widget.open
                  ? null
                  : () => setState(() {
                      if (links.length > _few) {
                        shut
                            ? _folded.add('$key:open')
                            : _folded.remove('$key:open');
                      } else {
                        shut ? _folded.remove(key) : _folded.add(key);
                      }
                    }),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Связано · ${links.length}',
                        style: TextStyle(color: NColors.textDim, fontSize: 12),
                      ),
                    ),
                    if (!widget.open)
                      Icon(
                        shut ? Icons.expand_more : Icons.expand_less,
                        size: 20,
                        color: NColors.textDim,
                      ),
                  ],
                ),
              ),
            ),
            if (shut) ...[
              for (final n in links.take(links.length > _few ? 3 : 0)) tile(n),
              if (links.length > _few)
                TextButton(
                  key: const Key('backlinksAll'),
                  onPressed: () => setState(() => _folded.add('$key:open')),
                  child: Text('Показать все (${links.length})'),
                ),
            ] else ...[
              if (links.length > 20)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: TextField(
                    key: const Key('backlinksSearch'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 20),
                      hintText: 'Найти среди связанных',
                    ),
                  ),
                ),
              for (final g in order) ...[
                if (order.length > 1 || g != 'Другое')
                  InkWell(
                    key: Key('backlinksKind_$g'),
                    onTap: () => setState(() {
                      final k = '$key:$g';
                      _folded.contains(k) ? _folded.remove(k) : _folded.add(k);
                    }),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$g · ${groups[g]!.length}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Icon(
                            _folded.contains('$key:$g')
                                ? Icons.chevron_right
                                : Icons.expand_more,
                            size: 18,
                            color: NColors.textDim,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!_folded.contains('$key:$g'))
                  for (final n in groups[g]!) tile(n),
              ],
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Ничего не нашлось',
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// «Связано» at the top of a note: the list itself is at its very bottom,
/// under all the photos.
class _LinksButton extends StatelessWidget {
  final Node node;
  const _LinksButton({required this.node});

  @override
  Widget build(BuildContext context) {
    final links = _Backlinks.of(context.vault, node);
    if (links.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ActionChip(
          key: const Key('linksButton'),
          visualDensity: VisualDensity.compact,
          avatar: const Icon(Icons.link, size: 18),
          label: Text('Связи · ${links.length}'),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (c) => SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(c).height * 0.8,
                ),
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(c).bottom,
                  ),
                  child: _Backlinks(node: node, open: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Скрыть лишнее": the whole note as one selectable text.
class _PlainView extends StatelessWidget {
  final Node node;
  const _PlainView({required this.node});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final text = exportText(node, vault: vault);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Всё одним текстом — можно выделить и скопировать целиком',
                style: TextStyle(fontSize: 12, color: NColors.textDim),
              ),
            ),
            FilledButton.tonalIcon(
              key: const Key('copyAll'),
              icon: const Icon(Icons.copy_all),
              label: const Text('Копировать всё'),
              onPressed: () async {
                final secret =
                    node.type == NodeType.account ||
                    node.template?.id == 'card' ||
                    (node.template?.fields.any((f) => f.secret) ?? false);
                await context.services.copy(
                  text,
                  clearAfter: secret ? clipboardClear(context) : null,
                );
                if (context.mounted) showSnack(context, 'Скопировано');
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        SelectableText(
          text.isEmpty ? 'Пусто' : text,
          key: const Key('plainText'),
          style: const TextStyle(fontSize: 16, height: 1.4),
        ),
      ],
    );
  }
}

class _ReminderChip extends StatelessWidget {
  final Node node;
  final VoidCallback? onEdit;
  const _ReminderChip({required this.node, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final r = node.reminder!;
    final next = r.nextAfter(DateTime.now());
    final when = next == null
        ? 'прошло: ${DateFormat('d MMM, HH:mm', 'ru').format(r.at)}'
        : DateFormat('d MMMM, HH:mm', 'ru').format(next);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          key: const Key('reminderChip'),
          avatar: Icon(
            Icons.alarm,
            size: 18,
            color: next == null ? NColors.textDim : const Color(0xFF80CBC4),
          ),
          label: Text(
            '$when${r.repeat == Repeat.none ? '' : ' · ${repeatLabels[r.repeat]!.toLowerCase()}'}',
          ),
          onPressed: onEdit,
        ),
      ),
    );
  }
}

/// Templates where links to characters and organisations make no sense.
/// Templates whose header shows the first photo.
/// What the name of a technique means, as a second name under it.
class _Meaning extends StatelessWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const _Meaning({
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = node.str('meaning');
    return InkWell(
      key: const Key('techMeaning'),
      borderRadius: BorderRadius.circular(8),
      onTap: readOnly
          ? null
          : () async {
              final r = await promptText(
                context,
                'Перевод названия',
                initial: t,
                hint: 'Что значит название',
              );
              if (r == null) return;
              if (r.trim().isEmpty) {
                node.data.remove('meaning');
              } else {
                node.data['meaning'] = r.trim();
              }
              onChanged();
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Text(
          t.isEmpty ? '+ Перевод названия' : t,
          style: TextStyle(
            color: NColors.textDim,
            fontStyle: t.isEmpty ? null : FontStyle.italic,
          ),
        ),
      ),
    );
  }
}

const _headerPhoto = {'title', 'event', 'group', 'technique', 'story'};

const _richCards = {
  'title',
  'character',
  'group',
  'event',
  'technique',
  'location',
  'creature',
  'item',
  'story',
};

const _noRelations = {'card', 'wifi', 'doc', 'ecp', 'med', 'car', 'workout'};
