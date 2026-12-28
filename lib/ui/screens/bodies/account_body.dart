import 'package:material_ui/material_ui.dart';

import '../../../core/password_generator.dart';
import '../../../data/models.dart';
import '../../app_scope.dart';
import '../../dialogs/dialogs.dart';
import '../../theme.dart';
import '../../widgets/row_focus.dart';

const accountFields = <(String, String)>[
  ('url', 'Сайт'),
  ('login', 'Логин'),
  ('email', 'Почта'),
  ('phone', 'Телефон'),
  ('password', 'Пароль'),
];

/// How long a copied secret stays in the clipboard (null = not wiped).
Duration? clipboardClear(BuildContext context) {
  final s = context.vault.settings.clipboardSeconds;
  return s > 0 ? Duration(seconds: s) : null;
}

String clipboardLabel(int seconds) => switch (seconds) {
  <= 0 => 'Не очищать',
  < 60 => 'Через $seconds с',
  _ => 'Через ${seconds ~/ 60} мин',
};

/// The end of the "copied" message for a secret.
String clipboardNote(BuildContext context) {
  final s = context.vault.settings.clipboardSeconds;
  return s > 0 ? 'буфер очистится ${clipboardLabel(s).toLowerCase()}' : '';
}

class AccountBody extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const AccountBody({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<AccountBody> createState() => _AccountBodyState();
}

class _AccountBodyState extends State<AccountBody> {
  late final Map<String, TextEditingController> _c = {
    for (final (k, _) in accountFields)
      k: TextEditingController(text: widget.node.str(k)),
    'notes': TextEditingController(text: widget.node.str('notes')),
  };
  late final List<ExtraField> _extra = widget.node.extraFields;
  final List<(TextEditingController, TextEditingController)> _extraC = [];
  bool _showPassword = false;
  final Set<int> _shownExtra = {};

  @override
  void initState() {
    super.initState();
    for (final f in _extra) {
      _extraC.add((
        TextEditingController(text: f.label),
        TextEditingController(text: f.value),
      ));
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final (a, b) in _extraC) {
      a.dispose();
      b.dispose();
    }
    _rows.dispose();
    super.dispose();
  }

  // Words of a photo or a voice came in from outside.
  @override
  void didUpdateWidget(AccountBody old) {
    super.didUpdateWidget(old);
    final t = widget.node.str('notes');
    if (_c['notes']!.text != t) _c['notes']!.text = t;
  }

  void _set(String key, String value) {
    if (value.isEmpty) {
      widget.node.data.remove(key);
    } else {
      widget.node.data[key] = value;
    }
    widget.onChanged();
  }

  final _rows = RowFocus();

  void _commitExtra() {
    widget.node.extraFields = _extra;
    widget.onChanged();
  }

  Future<void> _copy(String value, String what, {bool secret = false}) async {
    if (value.isEmpty) return;
    final note = secret ? clipboardNote(context) : '';
    await context.services.copy(
      value,
      clearAfter: secret ? clipboardClear(context) : null,
    );
    if (mounted) {
      showSnack(
        context,
        note.isEmpty ? '$what скопирован' : '$what скопирован, $note',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final password = widget.node.str('password');
    return Container(
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (k, label) in accountFields)
            if (k == 'password') _passwordField(password) else _field(k, label),
          if (password.isNotEmpty) _StrengthBar(password: password),
          for (var i = 0; i < _extra.length; i++) _extraRow(i),
          if (!widget.viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addField'),
                icon: const Icon(Icons.add),
                label: const Text('Поле (PIN, кодовое слово, 2FA…)'),
                onPressed: () {
                  setState(() {
                    _extra.add(ExtraField(secret: true));
                    _extraC.add((
                      TextEditingController(),
                      TextEditingController(),
                    ));
                  });
                  _commitExtra();
                  _rows.ask(_extraC.last);
                },
              ),
            ),
          _SubAccounts(
            node: widget.node,
            viewMode: widget.viewMode,
            onChanged: widget.onChanged,
            copy: _copy,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _c['notes'],
            readOnly: widget.viewMode,
            maxLines: null,
            minLines: 3,
            decoration: InputDecoration(
              labelText: 'Заметка',
              fillColor: NColors.panelLight,
            ),
            onChanged: (v) => _set('notes', v),
          ),
        ],
      ),
    );
  }

  Widget _field(String key, String label) {
    final value = widget.node.str(key);
    if (widget.viewMode && value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: Key('acc_$key'),
        controller: _c[key],
        readOnly: widget.viewMode,
        keyboardType: switch (key) {
          'email' => TextInputType.emailAddress,
          'phone' => TextInputType.phone,
          'url' => TextInputType.url,
          _ => TextInputType.text,
        },
        decoration: InputDecoration(
          labelText: label,
          fillColor: NColors.panelLight,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (key == 'url' && value.isNotEmpty)
                IconButton(
                  tooltip: 'Открыть',
                  icon: const Icon(Icons.open_in_browser),
                  onPressed: () => context.services.openUrl(
                    value.contains('://') ? value : 'https://$value',
                  ),
                ),
              IconButton(
                key: Key('copy_$key'),
                tooltip: 'Копировать',
                icon: const Icon(Icons.copy, size: 20),
                onPressed: () => _copy(widget.node.str(key), label),
              ),
            ],
          ),
        ),
        onChanged: (v) {
          _set(key, v);
          if (key == 'url') setState(() {});
        },
      ),
    );
  }

  Widget _passwordField(String value) {
    if (widget.viewMode && value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TextField(
        key: const Key('acc_password'),
        controller: _c['password'],
        readOnly: widget.viewMode,
        obscureText: !_showPassword,
        enableSuggestions: false,
        autocorrect: false,
        style: const TextStyle(fontFamily: 'monospace'),
        decoration: InputDecoration(
          labelText: 'Пароль',
          fillColor: NColors.panelLight,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const Key('showPassword'),
                tooltip: _showPassword ? 'Скрыть' : 'Показать',
                icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _showPassword = !_showPassword),
              ),
              if (!widget.viewMode)
                IconButton(
                  key: const Key('generate'),
                  tooltip: 'Сгенерировать',
                  icon: const Icon(Icons.casino),
                  onPressed: _generate,
                ),
              IconButton(
                key: const Key('copy_password'),
                tooltip: 'Копировать',
                icon: const Icon(Icons.copy, size: 20),
                onPressed: () =>
                    _copy(widget.node.str('password'), 'Пароль', secret: true),
              ),
            ],
          ),
        ),
        onChanged: (v) {
          _set('password', v);
          setState(() {});
        },
      ),
    );
  }

  Future<void> _generate() async {
    final p = await showDialog<String>(
      context: context,
      builder: (_) => const GeneratorDialog(),
    );
    if (p == null) return;
    final old = widget.node.str('password');
    if (old.isNotEmpty) {
      // Keep the previous password, just in case the change on the site fails.
      final history = ((widget.node.data['passwordHistory'] as List?) ?? [])
          .cast<String>()
          .toList();
      history.insert(0, old);
      widget.node.data['passwordHistory'] = history.take(5).toList();
    }
    _c['password']!.text = p;
    setState(() => _showPassword = true);
    _set('password', p);
  }

  Widget _extraRow(int i) {
    final f = _extra[i];
    final (labelC, valueC) = _extraC[i];
    final hidden = f.secret && !_shownExtra.contains(i);
    if (widget.viewMode && f.value.isEmpty && f.label.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: TextField(
              controller: labelC,
              focusNode: _rows.of(_extraC[i]),
              readOnly: widget.viewMode,
              decoration: InputDecoration(
                hintText: 'Название',
                fillColor: NColors.panelLight,
              ),
              onChanged: (v) {
                f.label = v;
                _commitExtra();
              },
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: valueC,
              readOnly: widget.viewMode,
              obscureText: hidden,
              decoration: InputDecoration(
                hintText: 'Значение',
                fillColor: NColors.panelLight,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () => _copy(
                    f.value,
                    f.label.isEmpty ? 'Значение' : f.label,
                    secret: f.secret,
                  ),
                ),
              ),
              onChanged: (v) {
                f.value = v;
                _commitExtra();
              },
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'show':
                  setState(() {
                    if (!_shownExtra.remove(i)) _shownExtra.add(i);
                  });
                case 'secret':
                  setState(() => f.secret = !f.secret);
                  _commitExtra();
                case 'delete':
                  setState(() {
                    _extra.removeAt(i);
                    final (a, b) = _extraC.removeAt(i);
                    a.dispose();
                    b.dispose();
                    _shownExtra.clear();
                  });
                  _commitExtra();
              }
            },
            itemBuilder: (_) => [
              if (f.secret)
                PopupMenuItem(
                  value: 'show',
                  child: Text(hidden ? 'Показать' : 'Скрыть'),
                ),
              if (!widget.viewMode)
                PopupMenuItem(
                  value: 'secret',
                  child: Text(f.secret ? 'Сделать обычным' : 'Сделать скрытым'),
                ),
              if (!widget.viewMode)
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Удалить поле'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Ещё аккаунт": several logins in one note (personal and work…).
class _SubAccounts extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  final Future<void> Function(String value, String what, {bool secret}) copy;
  const _SubAccounts({
    required this.node,
    required this.viewMode,
    required this.onChanged,
    required this.copy,
  });

  @override
  State<_SubAccounts> createState() => _SubAccountsState();
}

class _SubAccountsState extends State<_SubAccounts> {
  late final List<SubAccount> _items = widget.node.subAccounts;

  /// Controllers by account id and field ("id/login").
  final Map<String, TextEditingController> _c = {};
  final Set<String> _shown = {};

  TextEditingController _ctl(SubAccount a, String field, String value) => _c
      .putIfAbsent('${a.id}/$field', () => TextEditingController(text: value));

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _commit({bool rebuild = false}) {
    widget.node.subAccounts = _items;
    widget.onChanged();
    if (rebuild) setState(() {});
  }

  Future<void> _generate(SubAccount a) async {
    final p = await showDialog<String>(
      context: context,
      builder: (_) => const GeneratorDialog(),
    );
    if (p == null || !mounted) return;
    a.password = p;
    _ctl(a, 'password', '').text = p;
    _shown.add(a.id);
    _commit(rebuild: true);
  }

  Future<void> _remove(int i) async {
    final a = _items[i];
    if (!a.isEmpty &&
        !await confirm(
          context,
          'Удалить «${a.name.isEmpty ? 'аккаунт' : a.name}»?',
          ok: 'УДАЛИТЬ',
          danger: true,
        )) {
      return;
    }
    _items.removeAt(i);
    _commit(rebuild: true);
  }

  Widget _text(
    SubAccount a,
    int i,
    String field,
    String label,
    String value,
    ValueChanged<String> set, {
    TextInputType? keyboard,
    bool multi = false,
  }) {
    if (widget.viewMode && value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: Key('sub_${field}_$i'),
        controller: _ctl(a, field, value),
        readOnly: widget.viewMode,
        keyboardType: keyboard,
        maxLines: multi ? null : 1,
        decoration: InputDecoration(
          labelText: label,
          fillColor: NColors.panelLight,
          suffixIcon: multi
              ? null
              : IconButton(
                  tooltip: 'Копировать',
                  icon: const Icon(Icons.copy, size: 20),
                  onPressed: () => widget.copy(value, label),
                ),
        ),
        onChanged: (v) {
          set(v);
          _commit();
        },
      ),
    );
  }

  Widget _card(int i) {
    final a = _items[i];
    final shown = _shown.contains(a.id);
    return Container(
      key: ValueKey(a.id),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      decoration: BoxDecoration(
        border: Border.all(color: NColors.panelLight),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.person_outline, size: 18, color: NColors.textDim),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  key: Key('sub_label_$i'),
                  controller: _ctl(a, 'label', a.label),
                  readOnly: widget.viewMode,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    hintText: 'Аккаунт ${i + 2} (например: рабочий)',
                    fillColor: Colors.transparent,
                    isDense: true,
                  ),
                  onChanged: (v) {
                    a.label = v;
                    _commit();
                  },
                ),
              ),
              if (!widget.viewMode)
                IconButton(
                  key: Key('sub_delete_$i'),
                  tooltip: 'Удалить аккаунт',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _remove(i),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _text(a, i, 'login', 'Логин', a.login, (v) => a.login = v),
          _text(
            a,
            i,
            'email',
            'Почта',
            a.email,
            (v) => a.email = v,
            keyboard: TextInputType.emailAddress,
          ),
          if (!widget.viewMode || a.password.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                key: Key('sub_password_$i'),
                controller: _ctl(a, 'password', a.password),
                readOnly: widget.viewMode,
                obscureText: !shown,
                enableSuggestions: false,
                autocorrect: false,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: 'Пароль',
                  fillColor: NColors.panelLight,
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: shown ? 'Скрыть' : 'Показать',
                        icon: Icon(
                          shown ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () => setState(
                          () => shown ? _shown.remove(a.id) : _shown.add(a.id),
                        ),
                      ),
                      if (!widget.viewMode)
                        IconButton(
                          tooltip: 'Сгенерировать',
                          icon: const Icon(Icons.casino),
                          onPressed: () => _generate(a),
                        ),
                      IconButton(
                        key: Key('sub_copyPassword_$i'),
                        tooltip: 'Копировать',
                        icon: const Icon(Icons.copy, size: 20),
                        onPressed: () =>
                            widget.copy(a.password, 'Пароль', secret: true),
                      ),
                    ],
                  ),
                ),
                onChanged: (v) {
                  a.password = v;
                  _commit();
                },
              ),
            ),
          _text(
            a,
            i,
            'note',
            'Заметка',
            a.note,
            (v) => a.note = v,
            multi: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _items.length; i++) _card(i),
        if (!widget.viewMode)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('addSubAccount'),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Ещё аккаунт'),
              onPressed: () {
                _items.add(SubAccount());
                _commit(rebuild: true);
              },
            ),
          ),
      ],
    );
  }
}

class _StrengthBar extends StatelessWidget {
  final String password;
  const _StrengthBar({required this.password});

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
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: (s + 1) / 5,
              color: colors[s],
              backgroundColor: NColors.panelLight,
            ),
          ),
          const SizedBox(width: 8),
          Text(labels[s], style: TextStyle(fontSize: 12, color: colors[s])),
        ],
      ),
    );
  }
}

class GeneratorDialog extends StatefulWidget {
  const GeneratorDialog({super.key});
  @override
  State<GeneratorDialog> createState() => _GeneratorDialogState();
}

class _GeneratorDialogState extends State<GeneratorDialog> {
  final _gen = PasswordGenerator();
  double _length = 16;
  bool _upper = true, _digits = true, _symbols = true;
  late String _value = _make();

  String _make() => _gen.generate(
    PasswordOptions(
      length: _length.round(),
      upper: _upper,
      digits: _digits,
      symbols: _symbols,
    ),
  );

  void _regen() => setState(() => _value = _make());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Новый пароль'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            _value,
            key: const Key('generated'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 18),
          ),
          Row(
            children: [
              Text('Длина: ${_length.round()}'),
              Expanded(
                child: Slider(
                  value: _length,
                  min: 6,
                  max: 40,
                  divisions: 34,
                  onChanged: (v) {
                    _length = v;
                    _regen();
                  },
                ),
              ),
            ],
          ),
          SwitchListTile(
            dense: true,
            title: const Text('Заглавные A-Z'),
            value: _upper,
            onChanged: (v) {
              _upper = v;
              _regen();
            },
          ),
          SwitchListTile(
            dense: true,
            title: const Text('Цифры 0-9'),
            value: _digits,
            onChanged: (v) {
              _digits = v;
              _regen();
            },
          ),
          SwitchListTile(
            dense: true,
            title: const Text('Символы !@#'),
            value: _symbols,
            onChanged: (v) {
              _symbols = v;
              _regen();
            },
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: _regen, child: const Text('ЕЩЁ')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('useGenerated'),
          onPressed: () => Navigator.pop(context, _value),
          child: const Text('ВЗЯТЬ'),
        ),
      ],
    );
  }
}
