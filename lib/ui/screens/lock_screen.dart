import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/crypto.dart';
import '../../core/password_generator.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

/// First launch: create the master password. Later: unlock.
class LockScreen extends StatefulWidget {
  final AppState app;
  const LockScreen({super.key, required this.app});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  bool _busy = false;
  bool _hidden = true;
  String? _error;

  bool get _setup => widget.app.status == LockStatus.needsSetup;

  @override
  void initState() {
    super.initState();
    if (!_setup && widget.app.biometricsReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _biometric());
    }
  }

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _biometric() async {
    setState(() => _busy = true);
    await widget.app.unlockWithBiometrics();
    if (mounted) setState(() => _busy = false);
  }

  void _generate() {
    final g = PasswordGenerator().generate();
    setState(() {
      _pw.text = g;
      _pw2.text = g;
      _hidden = false;
    });
  }

  Future<void> _submit() async {
    final pw = _pw.text;
    setState(() => _error = null);
    if (_setup) {
      if (pw.length < 4) {
        setState(() => _error = 'Минимум 4 символа');
        return;
      }
      if (pw != _pw2.text) {
        setState(() => _error = 'Пароли не совпадают');
        return;
      }
    } else if (pw.isEmpty) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (_setup) {
        await widget.app.setup(pw);
      } else {
        await widget.app.unlock(pw);
      }
    } on WrongPasswordException {
      if (mounted) setState(() => _error = 'Неверный пароль');
    } catch (e) {
      if (mounted) setState(() => _error = 'Ошибка: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(
                    child: FolderGlyph(size: 84, color: NColors.yellow),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Notty',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28),
                  ),
                  const SizedBox(height: 24),
                  if (_setup) ...[
                    const Text(
                      'Придумайте мастер-пароль',
                      style: TextStyle(fontSize: 18),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Им шифруются все заметки, учётки и файлы. Восстановить его нельзя — '
                      'если забудете, данные не открыть никак. Запишите его в надёжное место.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: NColors.textDim),
                    ),
                    const SizedBox(height: 16),
                  ],
                  TextField(
                    key: const Key('masterPw'),
                    controller: _pw,
                    obscureText: _hidden,
                    autofocus: !widget.app.biometricsReady,
                    enabled: !_busy,
                    onChanged: _setup ? (_) => setState(() {}) : null,
                    decoration: InputDecoration(
                      hintText: _setup ? 'Мастер-пароль' : 'Пароль',
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              _hidden ? Icons.visibility : Icons.visibility_off,
                            ),
                            onPressed: () => setState(() => _hidden = !_hidden),
                          ),
                          if (_setup)
                            IconButton(
                              key: const Key('masterPwGen'),
                              tooltip: 'Придумать пароль',
                              icon: const Icon(Icons.casino_outlined),
                              onPressed: _busy ? null : _generate,
                            ),
                        ],
                      ),
                    ),
                    onSubmitted: (_) => _setup ? null : _submit(),
                  ),
                  if (_setup) ...[
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('masterPw2'),
                      controller: _pw2,
                      obscureText: _hidden,
                      enabled: !_busy,
                      decoration: const InputDecoration(
                        hintText: 'Повторите пароль',
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                    if (_pw.text.isNotEmpty &&
                        PasswordGenerator.strength(_pw.text) <= 1)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Короткий или простой пароль легко подобрать. '
                          'Сделайте его длиннее — это всё равно можно, но так надёжнее.',
                          style: TextStyle(
                            color: Color(0xFFFF7043),
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        key: const Key('lockError'),
                        style: const TextStyle(color: NColors.danger),
                      ),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      key: const Key('unlockBtn'),
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_setup ? 'СОЗДАТЬ' : 'ВОЙТИ'),
                    ),
                  ),
                  if (!_setup && widget.app.biometricsReady) ...[
                    const SizedBox(height: 16),
                    IconButton(
                      iconSize: 56,
                      icon: const Icon(
                        Icons.fingerprint,
                        color: NColors.yellow,
                      ),
                      onPressed: _busy ? null : _biometric,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
