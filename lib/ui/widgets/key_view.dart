/// An electronic signature among the notes: its files, whether the password
/// fits, until when it works, and handing it over.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/key_file.dart';
import '../../data/lifestyle.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../media_add.dart';
import '../pc_link_screen.dart';
import '../theme.dart';
import 'attachments_view.dart' show shareAttachment;

/// The key files of a note.
List<Attachment> keyFilesOf(Node n) => [
  for (final a in n.attachments)
    if (a.kind == AttachmentKind.file && a.hasBlob && isKeyName(a.name)) a,
];

// Outside of the screen: what goes to an isolate must not hold it.
Future<KeyInfo> _read(Uint8List b, String password) =>
    Isolate.run(() => readKeyFile(b, password));

class KeyActions extends StatefulWidget {
  final Node node;

  /// The fields above have to show what was found.
  final VoidCallback onChanged;
  const KeyActions({super.key, required this.node, required this.onChanged});
  @override
  State<KeyActions> createState() => _KeyActionsState();
}

class _KeyActionsState extends State<KeyActions> {
  /// What each file said: fine or not, and the words.
  final _said = <String, (bool, String)>{};
  bool _busy = false;

  Node get _node => widget.node;

  Future<void> _add() async {
    final got = await addFromFiles(context, _node);
    if (got == null || !mounted) return;
    setState(() {});
    if (keyFilesOf(_node).isNotEmpty) await _check();
  }

  Future<void> _check() async {
    if (_busy) return;
    final vault = context.vault;
    final password = _node.str('password');
    setState(() => _busy = true);
    final found = <KeyInfo>[];
    try {
      for (final a in keyFilesOf(_node)) {
        try {
          final bytes = await vault.readAttachment(a.id);
          final k = await _read(bytes, password);
          found.add(k);
          final past = k.until.isBefore(DateTime.now());
          _said[a.id] = (
            !past,
            '${past ? 'Срок вышел' : 'Работает до'} ${showDay(k.until)}'
                '${k.owner.isEmpty ? '' : ' · ${k.owner}'}',
          );
        } on KeyPassword {
          _said[a.id] = (
            false,
            password.isEmpty
                ? 'Впишите пароль выше и проверьте ещё раз'
                : 'Пароль не подошёл',
          );
        } on KeyUnread {
          _said[a.id] = (
            false,
            'Срок из этого файла не прочитать — поставьте его сами',
          );
        }
      }
      if (found.isEmpty) return;
      // The one that ends first is the one to change in time.
      found.sort((a, b) => a.until.compareTo(b.until));
      final k = found.first;
      final d = _node.data;
      d['expiry'] = storeDay(k.until);
      d['issued'] = storeDay(k.from);
      if (_node.str('owner').isEmpty) d['owner'] = k.owner;
      if (_node.str('issuer').isEmpty) d['issuer'] = k.issuer;
      await vault.save(_node);
      widget.onChanged();
    } catch (e) {
      if (mounted) showSnack(context, 'Файл не прочитался: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _give(Attachment a) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(a.name)),
              ListTile(
                key: const Key('keyToPc'),
                leading: const Icon(Icons.laptop),
                title: const Text('На компьютер по Wi-Fi'),
                subtitle: const Text('Прямо с телефона, без интернета'),
                onTap: () => Navigator.pop(c, 'pc'),
              ),
              ListTile(
                key: const Key('keyShare'),
                leading: const Icon(Icons.share),
                title: const Text('В приложение'),
                subtitle: const Text(
                  'Кому отправите, тот сможет им подписывать',
                ),
                onTap: () => Navigator.pop(c, 'share'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'share') return shareAttachment(context, a);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => PcLinkScreen(give: [a])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = keyFilesOf(_node);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in files)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              switch (_said[a.id]?.$1) {
                null => Icons.key,
                true => Icons.check_circle,
                false => Icons.error_outline,
              },
              color: switch (_said[a.id]?.$1) {
                null => NColors.textDim,
                true => const Color(0xFF66BB6A),
                false => NColors.danger,
              },
            ),
            title: Text(a.name),
            subtitle: switch (_said[a.id]) {
              null => null,
              final s => Text(s.$2),
            },
            trailing: IconButton(
              key: Key('keyGive_${a.name}'),
              tooltip: 'Передать',
              icon: const Icon(Icons.send_to_mobile),
              onPressed: () => _give(a),
            ),
          ),
        Wrap(
          spacing: 8,
          children: [
            if (files.isNotEmpty)
              FilledButton.tonalIcon(
                key: const Key('keyCheck'),
                icon: const Icon(Icons.verified_user_outlined),
                label: const Text('Проверить пароль и срок'),
                onPressed: _busy ? null : _check,
              ),
            FilledButton.tonalIcon(
              key: const Key('keyAdd'),
              icon: const Icon(Icons.attach_file),
              label: Text(files.isEmpty ? 'Добавить файл ключа' : 'Ещё файл'),
              onPressed: _busy ? null : _add,
            ),
          ],
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}
