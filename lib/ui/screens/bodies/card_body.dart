import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/card_utils.dart';
import '../../../data/models.dart';
import '../../app_scope.dart';
import '../../dialogs/dialogs.dart';
import '../../theme.dart';
import 'account_body.dart' show clipboardClear, clipboardNote;

/// Bank card: a picture of the card plus fields with copy buttons.
/// The number, CVV and PIN stay hidden until the eye is tapped.
class CardBody extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const CardBody({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<CardBody> createState() => _CardBodyState();
}

class _CardBodyState extends State<CardBody> {
  Node get node => widget.node;
  late final Map<String, TextEditingController> _c = {
    for (final k in const [
      'bank',
      'number',
      'expiry',
      'holder',
      'cvv',
      'pin',
      'phone',
    ])
      k: TextEditingController(
        text: k == 'number' ? formatCardNumber(node.str(k)) : node.str(k),
      ),
  };
  final Set<String> _shown = {};

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(String key, String value) {
    if (value.isEmpty) {
      node.data.remove(key);
    } else {
      node.data[key] = value;
    }
    widget.onChanged();
  }

  /// Card colours: "Авто" (by bank or payment system) or a chosen one.
  Widget _stylePicker() {
    final chosen = node.str('cardStyle');
    Widget dot(String id, String label, Gradient? g) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(
        message: label,
        child: InkWell(
          key: Key('cardStyle_${id.isEmpty ? 'auto' : id}'),
          customBorder: const CircleBorder(),
          onTap: () {
            _set('cardStyle', id);
            setState(() {});
          },
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: g,
              color: g == null ? NColors.panel : null,
              border: Border.all(
                color: chosen == id ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: g == null ? const Icon(Icons.auto_awesome, size: 16) : null,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SizedBox(
        height: 32,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            dot('', 'Авто: по банку или платёжной системе', null),
            for (final (id, label, a, b) in cardStyles)
              dot(
                id,
                label,
                LinearGradient(
                  colors: [Color(a), Color(b)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _copy(String key, String what) async {
    var v = node.str(key);
    if (key == 'number') v = digitsOnly(v);
    if (v.isEmpty) return;
    final secret = const {'number', 'cvv', 'pin'}.contains(key);
    final note = secret ? clipboardNote(context) : '';
    await context.services.copy(
      v,
      clearAfter: secret ? clipboardClear(context) : null,
    );
    if (mounted) {
      showSnack(
        context,
        note.isEmpty ? '$what: скопировано' : '$what: скопировано, $note',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardPicture(
          node: node,
          showNumber: _shown.contains('number'),
          onToggleNumber: () => setState(
            () => _shown.contains('number')
                ? _shown.remove('number')
                : _shown.add('number'),
          ),
        ),
        if (!widget.viewMode) _stylePicker(),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: NColors.panel,
            borderRadius: BorderRadius.circular(4),
          ),
          padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
          child: Column(
            children: [
              _field(
                'number',
                'Номер карты',
                secret: true,
                keyboard: TextInputType.number,
                formatters: [_CardNumberFormatter()],
                helper: _numberHelper(),
              ),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      'expiry',
                      'ММ/ГГ',
                      keyboard: TextInputType.number,
                      formatters: [_ExpiryFormatter()],
                      helper: _expiryHelper(),
                    ),
                  ),
                  Expanded(
                    child: _field(
                      'cvv',
                      'CVV',
                      secret: true,
                      keyboard: TextInputType.number,
                      formatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(4),
                      ],
                    ),
                  ),
                ],
              ),
              _field(
                'holder',
                'Имя на карте',
                caps: TextCapitalization.characters,
              ),
              _field(
                'pin',
                'PIN-код',
                secret: true,
                keyboard: TextInputType.number,
                formatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(8),
                ],
              ),
              _field('bank', 'Банк'),
              _field(
                'phone',
                'Привязанный телефон',
                keyboard: TextInputType.phone,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static const _warnings = {
    'Похоже, в номере опечатка',
    'Срок истёк',
    'Скоро истекает',
    'Месяц от 01 до 12',
  };

  String? _numberHelper() {
    final d = digitsOnly(node.str('number'));
    if (d.length < 12) return null;
    final sys = cardSystem(d);
    if (!luhnValid(d)) return 'Похоже, в номере опечатка';
    return sys.isEmpty ? null : sys;
  }

  String? _expiryHelper() =>
      switch (expiryState(node.str('expiry'), DateTime.now())) {
        ExpiryState.expired => 'Срок истёк',
        ExpiryState.soon => 'Скоро истекает',
        ExpiryState.invalid => 'Месяц от 01 до 12',
        _ => null,
      };

  Widget _field(
    String key,
    String label, {
    bool secret = false,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    TextCapitalization caps = TextCapitalization.none,
    String? helper,
  }) {
    final hidden = secret && !_shown.contains(key);
    final value = node.str(key);
    if (widget.viewMode && value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              key: Key('card_$key'),
              controller: _c[key],
              readOnly: widget.viewMode,
              obscureText: hidden,
              enableSuggestions: !secret,
              autocorrect: false,
              keyboardType: keyboard,
              inputFormatters: formatters,
              textCapitalization: caps,
              style: const TextStyle(letterSpacing: 1),
              decoration: InputDecoration(
                labelText: label,
                helperText: helper,
                helperStyle: TextStyle(
                  color: _warnings.contains(helper)
                      ? NColors.danger
                      : NColors.textDim,
                ),
                fillColor: Colors.transparent,
                isDense: true,
              ),
              onChanged: (v) =>
                  _set(key, key == 'number' ? digitsOnly(v) : v.trim()),
            ),
          ),
          if (secret && value.isNotEmpty)
            IconButton(
              tooltip: hidden ? 'Показать' : 'Скрыть',
              icon: Icon(
                hidden ? Icons.visibility : Icons.visibility_off,
                size: 20,
              ),
              onPressed: () =>
                  setState(() => hidden ? _shown.add(key) : _shown.remove(key)),
            ),
          if (value.isNotEmpty)
            IconButton(
              key: Key('copy_$key'),
              tooltip: 'Скопировать',
              icon: const Icon(Icons.copy, size: 20),
              onPressed: () => _copy(key, label),
            ),
        ],
      ),
    );
  }
}

/// The card as a picture: bank, masked number, expiry, holder.
class _CardPicture extends StatelessWidget {
  final Node node;
  final bool showNumber;
  final VoidCallback onToggleNumber;
  const _CardPicture({
    required this.node,
    required this.showNumber,
    required this.onToggleNumber,
  });

  static List<Color> _colors(String sys) => switch (sys) {
    'МИР' => const [Color(0xFF0F754E), Color(0xFF1FA463)],
    'Visa' => const [Color(0xFF1A1F71), Color(0xFF3949AB)],
    'Mastercard' => const [Color(0xFF3A3A3A), Color(0xFFEB6F2D)],
    'American Express' => const [Color(0xFF2E77BB), Color(0xFF5AA9E6)],
    'UnionPay' => const [Color(0xFF8B1E2D), Color(0xFF00467F)],
    _ => const [Color(0xFF37474F), Color(0xFF607D8B)],
  };

  @override
  Widget build(BuildContext context) {
    final number = node.str('number');
    final sys = cardSystem(number);
    final style = cardStyleColors(node.str('cardStyle'), node.str('bank'));
    final title = node.str('bank').isNotEmpty
        ? node.str('bank')
        : (node.title.isEmpty ? 'Карта' : node.title);
    return AspectRatio(
      aspectRatio: 1.586, // ISO card proportions
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: style == null
                ? _colors(sys)
                : [Color(style.$1), Color(style.$2)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black45)],
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(sys, style: const TextStyle(fontSize: 16)),
                ],
              ),
              const Spacer(),
              Container(
                width: 42,
                height: 30,
                decoration: BoxDecoration(
                  color: const Color(0xFFE0C068),
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
              const Spacer(),
              InkWell(
                key: const Key('cardNumberToggle'),
                onTap: number.isEmpty ? null : onToggleNumber,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    number.isEmpty
                        ? '•••• •••• •••• ••••'
                        : (showNumber
                              ? formatCardNumber(number)
                              : maskCardNumber(number)),
                    style: const TextStyle(
                      fontSize: 22,
                      letterSpacing: 2,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      node.str('holder').toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(letterSpacing: 1),
                    ),
                  ),
                  if (node.str('expiry').isNotEmpty)
                    // Four digits, but a pack may bring anything.
                    Flexible(
                      child: Text(
                        node.str('expiry'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(letterSpacing: 1),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue v) {
    final digits = digitsOnly(v.text);
    final capped = digits.length > 19 ? digits.substring(0, 19) : digits;
    final text = formatCardNumber(capped);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class _ExpiryFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue v) {
    var digits = digitsOnly(v.text);
    if (digits.length > 4) digits = digits.substring(0, 4);
    final text = formatExpiry(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
