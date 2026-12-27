/// Tables of files: Excel (.xlsx) and text ones (.csv, .tsv).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml_events.dart';

import 'story.dart' show decodeTextFile;

class TableSheet {
  final String name;
  final List<List<String>> rows;

  /// There were more rows than are kept.
  final bool cut;
  const TableSheet(this.name, this.rows, {this.cut = false});

  int get columns => rows.fold(0, (a, r) => r.length > a ? r.length : a);
}

class TableError implements Exception {
  final String message;
  const TableError(this.message);
  @override
  String toString() => message;
}

const _types = {'xlsx', 'xlsm', 'csv', 'tsv', 'ods'};
bool looksLikeTable(String name) =>
    _types.contains(name.toLowerCase().split('.').last);

/// More is not read on a phone, and a spoiled file must not ask for it.
const maxTableRows = 50000;
const _maxColumns = 512;

List<TableSheet> readTable(Uint8List bytes, String name) {
  if (bytes.length > 3 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return _xlsx(bytes);
  }
  if (bytes.length > 3 && bytes[0] == 0xD0 && bytes[1] == 0xCF) {
    throw const TableError(
      'Это таблица старого вида (.xls) или под паролем: здесь такие не '
      'читаются. Сохраните её в Excel как .xlsx',
    );
  }
  return [_csv(decodeTextFile(bytes))];
}

// ---- text

TableSheet _csv(String text) {
  final sep = _separator(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false, cut = false;
  void end() {
    row.add(cell.toString().trim());
    cell.clear();
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      quoted = true;
    } else if (c == sep) {
      end();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      end();
      rows.add(row);
      row = [];
      if (rows.length >= maxTableRows) {
        cut = i + 1 < text.length;
        break;
      }
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    end();
    rows.add(row);
  }
  while (rows.isNotEmpty && rows.last.every((s) => s.isEmpty)) {
    rows.removeLast();
  }
  return TableSheet('', rows, cut: cut);
}

/// The sign that parts the first lines into most cells, outside quotes.
String _separator(String text) {
  final head = text
      .substring(0, text.length < 8000 ? text.length : 8000)
      .replaceAll(RegExp('"[^"]*"'), '')
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .take(10)
      .toList();
  var best = ',', most = 0;
  for (final s in [';', '\t', ',', '|']) {
    // In every line, or it is only a comma in some words.
    final n = head
        .map((l) => s.allMatches(l).length)
        .fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    if ((n ?? 0) > most) {
      most = n!;
      best = s;
    }
  }
  return best;
}

// ---- Excel

List<TableSheet> _xlsx(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const TableError('Файл повреждён');
  }
  String? part(String name) {
    final f = zip.files
        .where((f) => f.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;
    final b = f?.readBytes();
    return b == null ? null : utf8.decode(b, allowMalformed: true);
  }

  final book = part('xl/workbook.xml');
  if (book == null) {
    if (part('content.xml') case final x?) {
      if ((part('META-INF/manifest.xml') ?? '').contains('encryption-data')) {
        throw const TableError('Таблица под паролем — здесь не откроется');
      }
      return _ods(x);
    }
  }
  if (book == null) throw const TableError('Это не таблица Excel');
  final links = <String, String>{};
  for (final e in _starts(part('xl/_rels/workbook.xml.rels') ?? '')) {
    if (e.localName != 'Relationship') continue;
    final id = _attr(e, 'Id'), to = _attr(e, 'Target');
    if (id == null || to == null) continue;
    links[id] = to.startsWith('/') ? to.substring(1) : 'xl/$to';
  }
  final words = _shared(part('xl/sharedStrings.xml') ?? '');
  final kinds = _formats(part('xl/styles.xml') ?? '');
  final out = <TableSheet>[];
  var no = 0;
  var since1904 = false;
  for (final e in _starts(book)) {
    if (e.localName == 'workbookPr') {
      since1904 = const {'1', 'true'}.contains(_attr(e, 'date1904'));
    }
    if (e.localName != 'sheet') continue;
    no++;
    final x = part(links[_attr(e, 'id')] ?? 'xl/worksheets/sheet$no.xml');
    if (x == null || _attr(e, 'state') == 'veryHidden') continue;
    out.add(_sheet(_attr(e, 'name') ?? 'Лист $no', x, words, kinds, since1904));
  }
  if (out.isEmpty) throw const TableError('В таблице нет листов');
  return out;
}

/// LibreOffice writes beside each number how it is shown.
List<TableSheet> _ods(String xml) {
  final out = <TableSheet>[];
  var name = '';
  var rows = <List<String>>[], row = <String>[];
  final cell = StringBuffer();
  var words = 0, notes = 0, tables = 0, times = 1, wide = 1;
  var cut = false, lines = 0;
  // «And so to the end of the sheet» is a million empty ones.
  var gap = 0;
  void endCell() {
    final s = cell.toString().trim();
    cell.clear();
    for (var i = 0; i < wide && row.length < _maxColumns; i++) {
      row.add(s);
    }
  }

  void endRow() {
    while (row.isNotEmpty && row.last.isEmpty) {
      row.removeLast();
    }
    if (row.isEmpty) {
      gap += times;
      return;
    }
    for (; gap > 0 && rows.length < maxTableRows; gap--) {
      rows.add([]);
    }
    for (var i = 0; i < times; i++) {
      if (rows.length >= maxTableRows) {
        cut = true;
        break;
      }
      rows.add(i == 0 ? row : [...row]);
    }
  }

  int many(XmlStartElementEvent e, String what) =>
      int.tryParse(_attr(e, 'number-$what-repeated') ?? '') ?? 1;
  for (final e in parseEvents(xml)) {
    if (e is XmlStartElementEvent) {
      switch (e.localName) {
        case 'table' when e.name.startsWith('table:'):
          if (!e.isSelfClosing) tables++;
          if (tables > 1) break;
          name = _attr(e, 'name') ?? 'Лист ${out.length + 1}';
          rows = [];
          gap = 0;
          cut = false;
        case 'table-row' when tables == 1:
          row = [];
          times = many(e, 'rows');
          if (e.isSelfClosing) endRow();
        case 'table-cell' || 'covered-table-cell' when tables == 1:
          wide = many(e, 'columns');
          lines = 0;
          if (e.isSelfClosing) endCell();
        case 'annotation':
          if (!e.isSelfClosing) notes++;
        case 'p' when notes == 0:
          if (lines++ > 0) cell.write('\n');
          if (!e.isSelfClosing) words++;
        case 's' when words > 0:
          cell.write(' ' * (int.tryParse(_attr(e, 'c') ?? '') ?? 1));
        case 'line-break' when words > 0:
          cell.write('\n');
      }
    } else if (e is XmlEndElementEvent) {
      switch (e.localName) {
        case 'table' when e.name.startsWith('table:'):
          if (--tables == 0) out.add(TableSheet(name, rows, cut: cut));
        case 'table-row' when tables == 1:
          endRow();
        case 'table-cell' || 'covered-table-cell' when tables == 1:
          endCell();
        case 'annotation':
          notes--;
        case 'p' when notes == 0:
          words--;
      }
    } else if (words > 0 && notes == 0) {
      cell.write(_text(e));
    }
  }
  if (out.isEmpty) throw const TableError('В таблице нет листов');
  return out;
}

Iterable<XmlStartElementEvent> _starts(String xml) =>
    parseEvents(xml).whereType<XmlStartElementEvent>();

String? _attr(XmlStartElementEvent e, String name) {
  for (final a in e.attributes) {
    if (a.localName == name) return a.value;
  }
  return null;
}

List<String> _shared(String xml) {
  final out = <String>[];
  final s = StringBuffer();
  var word = false, sound = 0;
  for (final e in parseEvents(xml)) {
    if (e is XmlStartElementEvent) {
      if (e.localName == 'si') {
        s.clear();
        if (e.isSelfClosing) out.add('');
      }
      // How a Japanese word is read stands beside it.
      if (e.localName == 'rPh' && !e.isSelfClosing) sound++;
      if (e.localName == 't' && !e.isSelfClosing) word = sound == 0;
    } else if (e is XmlEndElementEvent) {
      if (e.localName == 't') word = false;
      if (e.localName == 'rPh') sound--;
      if (e.localName == 'si') out.add(s.toString());
    } else if (word) {
      s.write(_text(e));
    }
  }
  return out;
}

String _text(XmlEvent e) => switch (e) {
  XmlTextEvent(:final value) => value,
  XmlCDATAEvent(:final value) => value,
  _ => '',
};

enum _Kind { plain, date, time, both, percent }

/// What each style of a cell makes of its number.
List<_Kind> _formats(String xml) {
  final own = <int, String>{};
  final out = <_Kind>[];
  var cells = false;
  for (final e in parseEvents(xml)) {
    if (e is XmlEndElementEvent && e.localName == 'cellXfs') cells = false;
    if (e is! XmlStartElementEvent) continue;
    if (e.localName == 'numFmt') {
      own[int.tryParse(_attr(e, 'numFmtId') ?? '') ?? -1] =
          _attr(e, 'formatCode') ?? '';
    } else if (e.localName == 'cellXfs') {
      cells = !e.isSelfClosing;
    } else if (cells && e.localName == 'xf') {
      final id = int.tryParse(_attr(e, 'numFmtId') ?? '') ?? 0;
      out.add(_kindOf(id, own[id]));
    }
  }
  return out;
}

_Kind _kindOf(int id, String? code) {
  if (code == null) {
    if (id == 9 || id == 10) return _Kind.percent;
    if (id >= 14 && id <= 17) return _Kind.date;
    if (id >= 18 && id <= 21 || id >= 45 && id <= 47) return _Kind.time;
    return id == 22 ? _Kind.both : _Kind.plain;
  }
  final c = code
      .replaceAll(RegExp(r'"[^"]*"|\\.|\[[^\]]*\]'), '')
      .toLowerCase();
  final day = c.contains('y') || c.contains('d');
  final hour = c.contains('h') || c.contains('s') && !c.contains('general');
  if (day && hour) return _Kind.both;
  if (day) return _Kind.date;
  if (hour) return _Kind.time;
  return c.contains('%') ? _Kind.percent : _Kind.plain;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _number(String raw, _Kind kind, bool since1904) {
  final v = double.tryParse(raw);
  if (v == null || !v.isFinite) return raw;
  String plain(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) return v.toStringAsFixed(0);
    // 0.30000000000000004 is 0.3.
    final s = double.parse(v.toStringAsPrecision(12)).toString();
    return s.contains('e') ? s : s.replaceFirst('.', ',');
  }

  switch (kind) {
    case _Kind.plain:
      return plain(v);
    case _Kind.percent:
      return '${plain(v * 100)}%';
    case _Kind.date || _Kind.time || _Kind.both:
      if (v < 0 || v > 2958466) return plain(v);
      final d = DateTime.utc(
        since1904 ? 1904 : 1899,
        since1904 ? 1 : 12,
        since1904 ? 1 : 30,
      ).add(Duration(seconds: (v * 86400).round()));
      final day = '${_two(d.day)}.${_two(d.month)}.${d.year}';
      final time =
          '${_two(d.hour)}:${_two(d.minute)}'
          '${d.second == 0 ? '' : ':${_two(d.second)}'}';
      return switch (kind) {
        _Kind.date => day,
        _Kind.time => time,
        _ => '$day $time',
      };
  }
}

TableSheet _sheet(
  String name,
  String xml,
  List<String> words,
  List<_Kind> kinds,
  bool since1904,
) {
  final rows = <List<String>>[];
  final value = StringBuffer();
  var inside = false, cut = false;
  var type = '', style = 0, col = 0, row = 0;
  void put(String s) {
    if (s.isEmpty || col >= _maxColumns) return;
    while (rows.length <= row) {
      rows.add([]);
    }
    final r = rows[row];
    while (r.length <= col) {
      r.add('');
    }
    r[col] = s;
  }

  var nextRow = 0, nextCol = 0;
  for (final e in parseEvents(xml)) {
    if (e is XmlStartElementEvent) {
      switch (e.localName) {
        case 'row':
          row = (int.tryParse(_attr(e, 'r') ?? '') ?? nextRow + 1) - 1;
          nextRow = row + 1;
          nextCol = 0;
        case 'c':
          type = _attr(e, 't') ?? '';
          style = int.tryParse(_attr(e, 's') ?? '') ?? 0;
          col = _column(_attr(e, 'r')) ?? nextCol;
          nextCol = col + 1;
          value.clear();
        case 'v' || 't':
          inside = !e.isSelfClosing;
      }
    } else if (e is XmlEndElementEvent) {
      if (e.localName == 'v' || e.localName == 't') inside = false;
      if (e.localName == 'c') {
        final raw = value.toString();
        put(switch (type) {
          's' => words.elementAtOrNull(int.tryParse(raw) ?? -1) ?? '',
          'b' => raw == '1' ? 'да' : 'нет',
          '' || 'n' when raw.isNotEmpty => _number(
            raw,
            kinds.elementAtOrNull(style) ?? _Kind.plain,
            since1904,
          ),
          _ => raw,
        });
      }
    } else if (inside) {
      value.write(_text(e));
    }
    if (row >= maxTableRows) {
      cut = true;
      break;
    }
  }
  return TableSheet(name, rows, cut: cut);
}

int? _column(String? ref) {
  if (ref == null) return null;
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c < 0x41 || c > 0x5A) break;
    n = n * 26 + c - 0x40;
  }
  return n == 0 ? null : n - 1;
}

/// «A», «B»… «AA» as in Excel.
String columnName(int i) {
  var s = '';
  for (var n = i + 1; n > 0; n = (n - 1) ~/ 26) {
    s = String.fromCharCode(0x41 + (n - 1) % 26) + s;
  }
  return s;
}
