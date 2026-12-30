import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../dialogs/dialogs.dart';

/// Where the fingerprint (or the face, if the phone has it so) or the
/// password is asked for besides the way in. All of it is off at first.
enum AskAt {
  ages(
    'askAges',
    'Смена галочек «Что показывать»',
    'Иначе спрашивается только выход из «Показать другому»',
  ),
  folders(
    'askFolders',
    'Папки и альбомы с паролем',
    'Открывать отпечатком. Их собственный пароль тоже подходит',
  ),
  hidden(
    'askHidden',
    'Скрытое из галереи',
    'Спрашивать, когда открывается альбом «Скрытые»',
  ),
  purge(
    'askPurge',
    'Удаление навсегда',
    'Спрашивать, когда удаляется из корзины: всё или одно',
  ),
  export(
    'askExport',
    'Выгрузка в файл',
    'Спрашивать перед выгрузкой заметок и папок',
  );

  final String key, title, what;
  const AskAt(this.key, this.title, this.what);

  bool on(BuildContext context) => context.vault.settings.views[key] == true;
}

/// The phone's own check: true — it is the owner, false — not, null — there
/// is none on this phone.
Future<bool?> askFinger(BuildContext context, String why) async {
  final s = context.services;
  if (!await s.biometricsAvailable()) return null;
  return s.authenticate(why);
}

/// Whether it is the owner: a fingerprint, or the password of the notebook
/// when the phone has none or it did not work out.
Future<bool> proveOwner(BuildContext context, String why) async {
  if (await askFinger(context, why) ?? false) return true;
  if (!context.mounted) return false;
  final app = context.app;
  final pw = await promptText(
    context,
    why,
    hint: 'Пароль от Notty',
    obscure: true,
    required: true,
    ok: 'ДАЛЬШЕ',
    check: (s) async => await app.isPassword(s) ? null : 'Неверный пароль',
  );
  return pw != null;
}

/// Goes on at once unless the user chose to be asked [at] this.
Future<bool> proveIf(BuildContext context, AskAt at, String why) async =>
    !at.on(context) || await proveOwner(context, why);

class AskAtScreen extends StatefulWidget {
  const AskAtScreen({super.key});

  @override
  State<AskAtScreen> createState() => _AskAtScreenState();
}

class _AskAtScreenState extends State<AskAtScreen> {
  bool? _has;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_has != null) return;
    context.services.biometricsAvailable().then((x) {
      if (mounted) setState(() => _has = x);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Где спрашивать')),
    body: ListenableBuilder(
      listenable: context.vault,
      builder: (context, _) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              _has == false
                  ? 'На телефоне не настроен отпечаток, поэтому везде '
                        'спрашивается пароль от Notty.'
                  : 'Отпечаток, а если не вышло, то пароль от Notty. Лицо '
                        'подойдёт, если телефон разрешает его приложениям.',
            ),
          ),
          for (final a in AskAt.values)
            if (a != AskAt.folders || _has != false)
              SwitchListTile(
                key: Key(a.key),
                title: Text(a.title),
                subtitle: Text(a.what),
                value: a.on(context),
                onChanged: (on) async {
                  // What guards is not to be taken off by a passer-by, and
                  // opening folders by a finger is the owner's to allow.
                  final guard = a == AskAt.folders ? on : !on;
                  if (guard && !await proveOwner(context, a.title)) return;
                  if (context.mounted) context.app.keepView(a.key, on);
                },
              ),
        ],
      ),
    ),
  );
}
