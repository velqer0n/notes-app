import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

void showSnack(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        // With an action Flutter would keep it on screen until tapped.
        persist: false,
        duration: Duration(seconds: action == null ? 3 : 5),
      ),
    );
}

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

Future<String?> promptText(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = '',
  bool obscure = false,
  String ok = 'СОХРАНИТЬ',
  TextInputType? keyboard,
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
    ),
  );
}

class _TextPrompt extends StatefulWidget {
  final String title, initial, hint, ok;
  final bool obscure;
  final TextInputType? keyboard;
  const _TextPrompt({
    required this.title,
    required this.initial,
    required this.hint,
    required this.obscure,
    required this.ok,
    this.keyboard,
  });

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _c = TextEditingController(text: widget.initial);
  late bool _hidden = widget.obscure;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _c,
        autofocus: true,
        obscureText: _hidden,
        keyboardType: widget.keyboard,
        decoration: InputDecoration(
          hintText: widget.hint,
          suffixIcon: widget.obscure
              ? IconButton(
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidden = !_hidden),
                )
              : null,
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _c.text),
          child: Text(widget.ok),
        ),
      ],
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
    final pw = await promptText(
      context,
      'Папка «${f.displayTitle}» под паролем',
      hint: 'Пароль папки',
      obscure: true,
      ok: 'ОТКРЫТЬ',
    );
    if (pw == null) return false;
    if (!await vault.unlockFolder(f.id, pw)) {
      if (context.mounted) showSnack(context, 'Неверный пароль');
      return false;
    }
  }
  return true;
}

class FolderDialogResult {
  final String name;
  final int color;
  final String? emblem;

  /// null = keep as is, '' = remove the password, otherwise new password.
  final String? password;
  const FolderDialogResult(this.name, this.color, this.emblem, this.password);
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
  bool _removePassword = false;
  String? _error;

  bool get _hasLock => widget.existing?.isLocked ?? false;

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
    Navigator.pop(context, FolderDialogResult(name, _color, _emblem, pw));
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
              const SizedBox(height: 12),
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
                  obscureText: true,
                  decoration: InputDecoration(
                    hintText: _hasLock
                        ? 'Новый пароль (необязательно)'
                        : 'Пароль (необязательно)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('folderPw2'),
                  controller: _pw2,
                  obscureText: true,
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
/// `(true, folderId)`; `folderId == null` means the root.
Future<(bool, String?)?> pickFolder(
  BuildContext context,
  Vault vault, {
  Set<String> moving = const {},
  String title = 'Переместить в…',
}) {
  return showDialog<(bool, String?)>(
    context: context,
    builder: (_) => _FolderPicker(vault: vault, moving: moving, title: title),
  );
}

class _FolderPicker extends StatefulWidget {
  final Vault vault;
  final Set<String> moving;
  final String title;
  const _FolderPicker({
    required this.vault,
    required this.moving,
    required this.title,
  });
  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  String? _current;

  bool _allowed(String? target) =>
      widget.moving.every((id) => widget.vault.canMove(id, target));

  @override
  Widget build(BuildContext context) {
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
            ListTile(
              dense: true,
              leading: Icon(_current == null ? Icons.home : Icons.arrow_upward),
              title: Text(
                path.isEmpty
                    ? 'Главная'
                    : path.map((n) => n.displayTitle).join(' / '),
              ),
              onTap: _current == null
                  ? null
                  : () => setState(() => _current = v.get(_current)?.parentId),
            ),
            const Divider(height: 1),
            Expanded(
              child: folders.isEmpty
                  ? const Center(child: Text('Нет вложенных папок'))
                  : ListView(
                      children: [
                        for (final f in folders)
                          ListTile(
                            enabled: !widget.moving.contains(f.id),
                            leading: FolderGlyph(
                              size: 28,
                              color: Color(
                                f.color ?? NColors.yellow.toARGB32(),
                              ),
                            ),
                            title: Text(f.displayTitle),
                            trailing: v.needsUnlock(f)
                                ? const Icon(Icons.lock, size: 18)
                                : null,
                            onTap: () async {
                              if (await ensureFolderOpen(context, v, f)) {
                                setState(() => _current = f.id);
                              }
                            },
                          ),
                      ],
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
          onPressed: _allowed(_current)
              ? () => Navigator.pop(context, (true, _current))
              : null,
          child: const Text('СЮДА'),
        ),
      ],
    );
  }
}
