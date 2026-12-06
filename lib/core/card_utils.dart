/// Helpers for bank card fields.
library;

String digitsOnly(String s) => s.replaceAll(RegExp(r'\D'), '');

/// "2200123412341234" → "2200 1234 1234 1234" (Amex: 4-6-5).
String formatCardNumber(String raw) {
  final d = digitsOnly(raw);
  final groups = cardSystem(d) == 'American Express'
      ? const [4, 6, 5]
      : const [4, 4, 4, 4, 3];
  final b = StringBuffer();
  var i = 0;
  for (final g in groups) {
    if (i >= d.length) break;
    if (b.isNotEmpty) b.write(' ');
    final end = i + g > d.length ? d.length : i + g;
    b.write(d.substring(i, end));
    i = end;
  }
  return b.toString();
}

/// "•••• 1234".
String maskCardNumber(String raw) {
  final d = digitsOnly(raw);
  if (d.length < 4) return d.isEmpty ? '' : '••••';
  return '•••• ${d.substring(d.length - 4)}';
}

/// Luhn checksum: catches a mistyped digit.
bool luhnValid(String raw) {
  final d = digitsOnly(raw);
  if (d.length < 12) return false;
  var sum = 0;
  for (var i = 0; i < d.length; i++) {
    var x = d.codeUnitAt(d.length - 1 - i) - 48;
    if (i.isOdd) {
      x *= 2;
      if (x > 9) x -= 9;
    }
    sum += x;
  }
  return sum % 10 == 0;
}

/// Payment system by the first digits, '' when unknown.
String cardSystem(String raw) {
  final d = digitsOnly(raw);
  if (d.isEmpty) return '';
  int p(int n) => d.length >= n ? int.parse(d.substring(0, n)) : -1;
  if (p(4) >= 2200 && p(4) <= 2204) return 'МИР';
  if (d.startsWith('4')) return 'Visa';
  if ((p(2) >= 51 && p(2) <= 55) || (p(4) >= 2221 && p(4) <= 2720)) {
    return 'Mastercard';
  }
  if (d.startsWith('34') || d.startsWith('37')) return 'American Express';
  if (d.startsWith('62')) return 'UnionPay';
  if (p(4) >= 3528 && p(4) <= 3589) return 'JCB';
  if (d.startsWith('50') ||
      d.startsWith('56') ||
      d.startsWith('57') ||
      d.startsWith('58') ||
      d.startsWith('63') ||
      d.startsWith('67')) {
    return 'Maestro';
  }
  return '';
}

/// Typing "1227" gives "12/27".
String formatExpiry(String raw) {
  final d = digitsOnly(raw);
  if (d.length <= 2) return d;
  return '${d.substring(0, 2)}/${d.substring(2, d.length > 4 ? 4 : d.length)}';
}

enum ExpiryState { unknown, valid, soon, expired, invalid }

/// A card is valid through the last day of its month.
ExpiryState expiryState(String raw, DateTime now) {
  final d = digitsOnly(raw);
  if (d.length != 4) return ExpiryState.unknown;
  final m = int.parse(d.substring(0, 2));
  final y = 2000 + int.parse(d.substring(2));
  if (m < 1 || m > 12) return ExpiryState.invalid;
  final end = DateTime(y, m + 1); // first moment after validity
  if (!now.isBefore(end)) return ExpiryState.expired;
  if (end.difference(now).inDays <= 60) return ExpiryState.soon;
  return ExpiryState.valid;
}
