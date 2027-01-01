import '../../data/author_of.dart' show authorFolders;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/day_log.dart' show keepFolder, lastFolders;
import '../../data/folder_rules.dart';
import '../app_scope.dart';
import 'folder_rules_sheet.dart';
import '../../core/natural_sort.dart';
import '../widgets/keep_typed.dart';
import '../../core/password_generator.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/toasts.dart';
import '../ages/prove.dart';

export '../widgets/toasts.dart' show ToastAction, Toasts;

/// A short message at the bottom; several stack (see [Toasts]).
void showSnack(
  BuildContext context,
  String message, {
  ToastAction? action,
  Color? color,
}) => Toasts.instance.show(message, action: action, color: color);

Future<bool> confirm(
  BuildContext context,
  String title, {
  String? message,
  String ok = 'OK',
  bool danger = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      // A long name in large letters is scrolled, not cut off.
      scrollable: true,
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          style: danger
              ? TextButton.styleFrom(foregroundColor: NColors.danger)
              : null,
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Something entered is about to be lost: true to keep it, false to drop
/// it, null to stay.
Future<bool?> askKeep(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (c) => AlertDialog(
    scrollable: true,
    title: const Text('Сохранить изменения?'),
    actions: [
      TextButton(
        key: const Key('keepNo'),
        onPressed: () => Navigator.pop(c, false),
        child: const Text(
          'НЕ СОХРАНЯТЬ',
          style: TextStyle(color: NColors.danger),
        ),
      ),
      TextButton(
        key: const Key('keepYes'),
        onPressed: () => Navigator.pop(c, true),
        child: const Text('СОХРАНИТЬ'),
      ),
    ],
  ),
);

Future<String?> promptText(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = '',
  bool obscure = false,
  String ok = 'СОХРАНИТЬ',
  TextInputType? keyboard,
  bool required = false,
  bool multiline = false,
  // What is wrong with the text, null when it may go: said in this very
  // window, which stays open with what was typed.
  FutureOr<String?> Function(String)? check,
  String? error,
}) {
  return showDialog<String>(
    context: context,
    builder: (c) => _TextPrompt(
      title: title,
      initial: initial,
      hint: hint,
      obscure: obscure,
      ok: ok,
      keyboard: keyboard,
      required: required,
      multiline: multiline,
      check: check,
      error: error,
    ),
  );
}

/// The shortest master and decoy password.
const minPassword = 4;

String? shortPassword(String s) =>
    s.length < minPassword ? 'Минимум $minPassword символа' : null;

/// A new password typed twice; null when left.
Future<String?> askNewPassword(
  BuildContext context,
  String title, {
  required String again,
  String hint = '',
  String ok = 'СОХРАНИТЬ',
  FutureOr<String?> Function(String)? check,
}) async {
  final first = await promptText(
    context,
    title,
    hint: hint,
    obscure: true,
    required: true,
    ok: 'ДАЛЕЕ',
    check: check,
  );
  if (first == null || !context.mounted) return null;
  return promptText(
    context,
    again,
    obscure: true,
    required: true,
    ok: ok,
    check: (s) => s == first ? null : 'Пароли не совпадают',
  );
}

class _TextPrompt extends StatefulWidget {
  final String title, initial, hint, ok;
  final bool obscure;
  final TextInputType? keyboard;

  /// The OK button waits for some text (a password): an empty one would
  /// otherwise close the dialog like «Отмена».
  final bool required;
  final bool multiline;
  final FutureOr<String?> Function(String)? check;
  final String? error;
  const _TextPrompt({
    required this.title,
    required this.initial,
    required this.hint,
    required this.obscure,
    required this.ok,
    this.keyboard,
    this.required = false,
    this.multiline = false,
    this.check,
    this.error,
  });

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _c = TextEditingController(text: widget.initial);
  late bool _hidden = widget.obscure;
  late String? _error = widget.error;
  bool _busy = false;

  Future<void> _done() async {
    if (_empty || _busy) return;
    final text = _c.text;
    if (widget.check case final check?) {
      setState(() => _busy = true);
      String? wrong;
      try {
        wrong = await check(text);
      } catch (e) {
        wrong = 'Не удалось: $e';
      }
      // Left meanwhile.
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _busy = false;
        _error = wrong;
      });
      if (wrong != null) return;
    }
    Navigator.pop(context, text);
  }

  /// Worth asking about before it is lost; a short name is not.
  bool get _long => widget.multiline || _c.text.length >= 20;

  bool get _empty => widget.required && _c.text.isEmpty;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return KeepTyped(
      entered: () => !widget.obscure && _long ? _c.text : widget.initial,
      onSave: _done,
      texts: () => [_c.text],
      child: AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _c,
          autofocus: true,
          obscureText: _hidden,
          maxLines: widget.multiline ? null : 1,
          keyboardType: widget.multiline
              ? TextInputType.multiline
              : widget.keyboard,
          decoration: InputDecoration(
            hintText: widget.hint,
            errorText: _error,
            errorMaxLines: 4,
            suffixIcon: widget.obscure
                ? IconButton(
                    icon: Icon(
                      _hidden ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  )
                : null,
          ),
          onChanged: widget.required || widget.check != null || _error != null
              ? (_) => setState(() => _error = null)
              : null,
          // The keyboard stays for another try.
          onEditingComplete: _done,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('promptOk'),
            onPressed: _empty || _busy ? null : _done,
            child: Text(widget.ok),
          ),
        ],
      ),
    );
  }
}

/// Asks for a folder's password if needed. Returns true when it is open.
Future<bool> ensureFolderOpen(
  BuildContext context,
  Vault vault,
  Node folder,
) async {
  for (final f in vault.path(folder.id)) {
    if (!vault.needsUnlock(f)) continue;
    if (!context.mounted) return false;
    if (AskAt.folders.on(context)) {
      if (await askFinger(context, 'Открыть «${f.displayTitle}»') ?? false) {
        vault.openFolderByOwner(f);
        continue;
      }
      if (!context.mounted) return false;
    }
    final pw = await promptText(
      context,
      'Папка «${f.displayTitle}» под паролем',
      hint: 'Пароль папки',
      obscure: true,
      required: true,
      ok: 'ОТКРЫТЬ',
      check: (s) async =>
          await vault.unlockFolder(f.id, s) ? null : 'Неверный пароль',
    );
    if (pw == null) return false;
  }
  return true;
}

class FolderDialogResult {
  final String name;
  final int color;
  final String? emblem;

  /// null = keep as is, '' = remove the password, otherwise new password.
  final String? password;

  /// What new records of it get, when that was changed.
  final FolderRules? rules;
  const FolderDialogResult(
    this.name,
    this.color,
    this.emblem,
    this.password, [
    this.rules,
  ]);
}

Future<FolderDialogResult?> showFolderDialog(
  BuildContext context, {
  Node? existing,
}) {
  return showDialog<FolderDialogResult>(
    context: context,
    builder: (_) => _FolderDialog(existing: existing),
  );
}

class _FolderDialog extends StatefulWidget {
  final Node? existing;
  const _FolderDialog({this.existing});
  @override
  State<_FolderDialog> createState() => _FolderDialogState();
}

class _FolderDialogState extends State<_FolderDialog> {
  late final _name = TextEditingController(text: widget.existing?.title ?? '');
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  late int _color = widget.existing?.color ?? NColors.yellow.toARGB32();
  late String? _emblem = widget.existing?.emblem;
  FolderRules? _rules;
  bool _removePassword = false;
  bool _hidden = true;
  String? _error;

  bool get _hasLock => widget.existing?.isLocked ?? false;

  void _generate() {
    final g = PasswordGenerator().generate();
    setState(() {
      _pw.text = g;
      _pw2.text = g;
      _hidden = false;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Введите имя папки');
      return;
    }
    if (_pw.text != _pw2.text) {
      setState(() => _error = 'Пароли не совпадают');
      return;
    }
    String? pw;
    if (_removePassword) {
      pw = '';
    } else if (_pw.text.isNotEmpty) {
      pw = _pw.text;
    }
    Navigator.pop(
      context,
      FolderDialogResult(name, _color, _emblem, pw, _rules),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('folderName'),
                      controller: _name,
                      autofocus: widget.existing == null,
                      decoration: const InputDecoration(hintText: 'Имя папки'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FolderGlyph(
                    size: 40,
                    color: Color(_color),
                    emblem: emblemById(_emblem),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  _emblemChoice(null),
                  for (final e in emblems) _emblemChoice(e),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in NColors.folderColors)
                    GestureDetector(
                      onTap: () => setState(() => _color = c.toARGB32()),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _color == c.toARGB32()
                                ? Colors.white
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (widget.existing case final folder?) ...[
                const SizedBox(height: 4),
                _rulesLine(folder),
              ],
              const SizedBox(height: 8),
              if (_hasLock)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _removePassword,
                  onChanged: (v) =>
                      setState(() => _removePassword = v ?? false),
                  title: const Text('Убрать пароль с папки'),
                ),
              if (!_removePassword) ...[
                TextField(
                  key: const Key('folderPw'),
                  controller: _pw,
                  obscureText: _hidden,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: _hasLock
                        ? 'Новый пароль (необязательно)'
                        : 'Пароль (необязательно)',
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const Key('folderPwShow'),
                          tooltip: _hidden ? 'Показать' : 'Скрыть',
                          icon: Icon(
                            _hidden ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => _hidden = !_hidden),
                        ),
                        IconButton(
                          key: const Key('folderPwGen'),
                          tooltip: 'Придумать пароль',
                          icon: const Icon(Icons.casino_outlined),
                          onPressed: _generate,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_pw.text.isNotEmpty) _PwStrength(_pw.text),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('folderPw2'),
                  controller: _pw2,
                  obscureText: _hidden,
                  decoration: const InputDecoration(
                    hintText: 'Подтвердите пароль',
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: NColors.danger),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(onPressed: _save, child: const Text('СОХРАНИТЬ')),
      ],
    );
  }

  Widget _rulesLine(Node folder) {
    final now = _rules ?? FolderRules.of(folder);
    final words = rulesWords(context.vault, now);
    return ListTile(
      key: const Key('folderRules'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.auto_fix_high),
      title: const Text('Новые записи в папке'),
      subtitle: Text(
        words.isEmpty ? 'что создаёт «+», свои теги, тайтл' : words,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final r = await askFolderRules(context, folder, now);
        if (r != null && mounted) setState(() => _rules = r);
      },
    );
  }

  Widget _emblemChoice(Emblem? e) {
    final selected = _emblem == e?.id;
    return InkWell(
      onTap: () => setState(() => _emblem = e?.id),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: selected ? NColors.panelLight : null,
          borderRadius: BorderRadius.circular(6),
          border: selected ? Border.all(color: NColors.yellow) : null,
        ),
        child: Tooltip(
          message: e?.label ?? 'Без значка',
          child: e == null
              ? const Icon(Icons.folder, color: NColors.yellow)
              : Icon(
                  e.icon,
                  color: e.color == const Color(0xFF212121)
                      ? Colors.white70
                      : e.color,
                ),
        ),
      ),
    );
  }
}

/// Lets the user browse folders and pick a target. Returns
/// `(true, folderId)`; `folderId == null` means the root. Opens at
/// [start] (by default the folder the moved items are in).
Future<(bool, String?)?> pickFolder(
  BuildContext context,
  Vault vault, {
  Set<String> moving = const {},
  String title = 'Переместить в…',
  String? start,
  String okLabel = 'СЮДА',
  // To put something in, not to look in: remembered for «Сюда же».
  bool puts = true,

  /// Whose work it is: the folder of that author is offered first.
  String author = '',
}) async {
  if (author.isEmpty) {
    final by = {for (final id in moving) vault.get(id)?.str('author').trim()};
    author = by.length == 1 ? by.first ?? '' : '';
  }
  start ??= moving.isEmpty ? null : vault.get(moving.first)?.parentId;
  final r = await showDialog<(bool, String?)>(
    context: context,
    builder: (_) => _FolderPicker(
      vault: vault,
      moving: moving,
      title: title,
      start: start,
      okLabel: okLabel,
      puts: puts,
      author: author,
    ),
  );
  if (puts && r != null && r.$1) keepFolder(vault, r.$2);
  return r;
}

class _FolderPicker extends StatefulWidget {
  final Vault vault;
  final Set<String> moving;
  final String title;
  final String? start;
  final String okLabel;
  final bool puts;
  final String author;
  const _FolderPicker({
    required this.vault,
    required this.moving,
    required this.title,
    this.start,
    this.okLabel = 'СЮДА',
    this.puts = true,
    this.author = '',
  });
  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  String? _current;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Folders whose name contains the search text, anywhere in the vault,
  /// except inside locked folders (their names stay private).
  List<Node> _found(String q) {
    final v = widget.vault;
    final needle = q.toLowerCase();
    final out = v.all.where((f) {
      if (!f.isFolder || v.isHidden(f) || v.isAgeOut(f)) return false;
      if (!f.displayTitle.toLowerCase().contains(needle)) return false;
      return !v.path(f.parentId).any(v.needsUnlock);
    }).toList();
    out.sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
    return out;
  }

  Future<void> _newFolder() async {
    final r = await showFolderDialog(context);
    if (r == null || !mounted) return;
    final f = await widget.vault.createFolder(
      _current,
      r.name,
      color: r.color,
      emblem: r.emblem,
      password: (r.password?.isEmpty ?? true) ? null : r.password,
    );
    if (!mounted) return;
    _search.clear();
    setState(() => _current = f.id);
  }

  Widget _folderTile(Node f, {bool withPath = false}) {
    final v = widget.vault;
    final where = v.path(f.parentId).map((n) => n.displayTitle).join(' › ');
    return ListTile(
      key: Key('pick_${f.id}'),
      enabled: !widget.moving.contains(f.id),
      leading: FolderGlyph(
        size: 28,
        color: Color(f.color ?? NColors.yellow.toARGB32()),
      ),
      title: Text(f.displayTitle),
      subtitle: withPath ? Text(where.isEmpty ? 'Главная' : where) : null,
      trailing: v.needsUnlock(f) ? const Icon(Icons.lock, size: 18) : null,
      onTap: () async {
        if (await ensureFolderOpen(context, v, f)) {
          _search.clear();
          setState(() => _current = f.id);
        }
      },
    );
  }

  @override
  void initState() {
    super.initState();
    final v = widget.vault;
    final f = v.get(widget.start);
    // Only a folder the user can already see (unlocked, not in the trash).
    if (f != null &&
        f.isFolder &&
        !v.isHidden(f) &&
        !v.path(f.id).any(v.needsUnlock)) {
      _current = f.id;
    }
  }

  bool _allowed(String? target) =>
      widget.moving.every((id) => widget.vault.canMove(id, target));

  /// Everything moved is already in [target].
  bool _alreadyThere(String? target) =>
      widget.moving.isNotEmpty &&
      widget.moving.every((id) => widget.vault.get(id)?.parentId == target);

  Widget _crumb(String label, String? id, {required bool last}) => last
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            label,
            style: TextStyle(
              color: NColors.text,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
        )
      : TextButton(
          key: id == null ? null : Key('crumb_$id'),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            foregroundColor: last ? NColors.text : NColors.textDim,
          ),
          onPressed: last ? null : () => setState(() => _current = id),
          child: Text(
            label,
            style: TextStyle(fontWeight: last ? FontWeight.bold : null),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final theirs = authorFolders(widget.vault, widget.author);
    final v = widget.vault;
    final folders = v.children(_current).where((n) => n.isFolder).toList();
    final path = v.path(_current);
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: 340,
        height: 400,
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  key: const Key('folderUp'),
                  tooltip: 'Выше',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: _current == null
                      ? null
                      : () => setState(
                          () => _current = v.get(_current)?.parentId,
                        ),
                ),
                IconButton(
                  key: const Key('crumb_root'),
                  tooltip: 'Главная',
                  icon: const Icon(Icons.home),
                  color: _current == null ? context.accent : null,
                  onPressed: _current == null
                      ? null
                      : () => setState(() => _current = null),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true, // keep the current folder in sight
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: c.maxWidth),
                        child: Row(
                          children: [
                            if (path.isEmpty)
                              _crumb('Главная', null, last: true),
                            for (final (i, n) in path.indexed) ...[
                              if (i > 0)
                                Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: NColors.textDim,
                                ),
                              _crumb(
                                n.displayTitle,
                                n.id,
                                last: i == path.length - 1,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('folderSearch'),
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Найти папку',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    setState(() => _search.clear()),
                              ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('newFolderHere'),
                    tooltip: 'Новая папка здесь',
                    icon: const Icon(Icons.create_new_folder),
                    onPressed: _newFolder,
                  ),
                ],
              ),
            ),
            // One tap: where the last things went.
            if (widget.puts && _search.text.trim().isEmpty)
              if ([
                    for (final f in {...theirs, ...lastFolders(v)})
                      if (_allowed(f.id) && !_alreadyThere(f.id)) f,
                  ]
                  case final last when last.isNotEmpty)
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      Center(
                        child: Text(
                          'Сюда же: ',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                      for (final f in last)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            key: Key('pickLast_${f.id}'),
                            visualDensity: VisualDensity.compact,
                            avatar: theirs.contains(f)
                                ? const Icon(Icons.brush_outlined, size: 16)
                                : null,
                            label: Text(f.displayTitle),
                            onPressed: () =>
                                Navigator.pop(context, (true, f.id)),
                          ),
                        ),
                    ],
                  ),
                ),
            const Divider(height: 1),
            Expanded(
              child: Builder(
                builder: (context) {
                  final q = _search.text.trim();
                  final list = q.isEmpty ? folders : _found(q);
                  if (list.isEmpty) {
                    return Center(
                      child: Text(
                        q.isEmpty ? 'Нет вложенных папок' : 'Не найдено',
                      ),
                    );
                  }
                  return ListView(
                    children: [
                      for (final f in list)
                        _folderTile(f, withPath: q.isNotEmpty),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('folderHere'),
          onPressed: _allowed(_current) && !_alreadyThere(_current)
              ? () => Navigator.pop(context, (true, _current))
              : null,
          child: Text(_alreadyThere(_current) ? 'УЖЕ ЗДЕСЬ' : widget.okLabel),
        ),
      ],
    );
  }
}

/// A thin strength hint shown under a password field: colour + word, nothing
/// that blocks a short password — it is only a warning.
class _PwStrength extends StatelessWidget {
  const _PwStrength(this.password);
  final String password;

  @override
  Widget build(BuildContext context) {
    final s = PasswordGenerator.strength(password);
    const labels = ['очень слабый', 'слабый', 'средний', 'хороший', 'отличный'];
    const colors = [
      NColors.danger,
      Color(0xFFFF7043),
      Color(0xFFFFCA28),
      Color(0xFF9CCC65),
      NColors.ok,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: (s + 1) / 5,
              color: colors[s],
              backgroundColor: NColors.panelLight,
              minHeight: 4,
            ),
          ),
          const SizedBox(width: 8),
          Text(labels[s], style: TextStyle(color: colors[s], fontSize: 12)),
        ],
      ),
    );
  }
}

/// The result of [work]; when it takes time, a window says so at once. Null
/// when the window was closed before the end.
Future<T?> whileWaiting<T>(
  BuildContext context,
  String text,
  Future<T> work,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    builder: (_) => AlertDialog(
      key: const Key('waiting'),
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
  var closed = false;
  // A quick answer needs no window: it would only blink.
  final soon = Timer(const Duration(milliseconds: 150), () {
    if (!nav.mounted) return;
    unawaited(nav.push(route).then((_) => closed = true));
  });
  try {
    final r = await work;
    return closed ? null : r;
  } finally {
    soon.cancel();
    if (route.isActive) nav.removeRoute(route);
  }
}
