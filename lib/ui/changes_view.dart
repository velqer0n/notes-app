import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/templates.dart';
import '../data/text_diff.dart';
import '../data/vault.dart';
import 'app_scope.dart';
import 'export_text.dart';
import 'theme.dart';

String _day(DateTime d) => DateFormat(
  d.year == DateTime.now().year ? 'd MMMM' : 'd MMMM yyyy',
  'ru',
).format(d);

/// At the top of a note not opened for a day or more: what was changed the
/// last time. Shown once for each change.
class ChangesStrip extends StatefulWidget {
  final Node node;
  const ChangesStrip({super.key, required this.node});

  @override
  State<ChangesStrip> createState() => _ChangesStripState();
}

class _ChangesStripState extends State<ChangesStrip> {
  bool _asked = false;
  NoteVersion? _was;
  late Node _now;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _now = widget.node.clone();
    _look(context.vault);
  }

  Future<void> _look(Vault vault) async {
    final v = await vault.unseenChange(_now);
    if (v == null || !mounted) return;
    // Only a mark or an order was changed: nothing to show in words.
    final was = v.asNode(_now);
    if (!hasChanges(vault, was, _now)) return;
    // It was still empty: the note was being made, not changed.
    if (exportText(was, vault: vault).trim().isEmpty) return;
    setState(() => _was = v);
    await vault.changeSeen(_now);
  }

  @override
  Widget build(BuildContext context) {
    final was = _was;
    if (was == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          key: const Key('changesStrip'),
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            openChanges(
              context,
              was.asNode(_now),
              _now,
              title: 'Изменено ${_day(_now.updatedAt)}',
            );
            setState(() => _was = null);
          },
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.difference_outlined, size: 20, color: context.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Что изменилось ${_day(_now.updatedAt)}',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              IconButton(
                key: const Key('changesClose'),
                tooltip: 'Закрыть',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => setState(() => _was = null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool hasChanges(Vault vault, Node was, Node now) =>
    exportText(was, vault: vault).trimRight() !=
    exportText(now, vault: vault).trimRight();

Future<void> openChanges(
  BuildContext context,
  Node was,
  Node now, {
  required String title,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => SecureZone(
      active: now.type == NodeType.account || now.template?.id == 'card',
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ChangesView(was: was, now: now),
      ),
    ),
  ),
);

/// Two states of a note, only the places that differ.
class ChangesView extends StatefulWidget {
  final Node was, now;
  const ChangesView({super.key, required this.was, required this.now});

  @override
  State<ChangesView> createState() => _ChangesViewState();
}

class _ChangesViewState extends State<ChangesView> {
  /// Null — lines that did not change, left out.
  List<Widget?>? _rows;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows ??= _make(context);
  }

  static const _red = Color(0xFFE57373), _green = Color(0xFF81C784);

  List<Widget?> _make(BuildContext context) {
    final vault = context.vault;
    final all = diffLines(
      exportText(widget.was, vault: vault),
      exportText(widget.now, vault: vault),
    );
    final out = <Widget?>[];
    var i = 0;
    while (i < all.length) {
      if (all[i].$1 == Change.same) {
        if (out.isEmpty || out.last != null) out.add(null);
        i++;
        continue;
      }
      final gone = <String>[], added = <String>[];
      for (; i < all.length && all[i].$1 != Change.same; i++) {
        (all[i].$1 == Change.gone ? gone : added).add(all[i].$2);
      }
      gone.removeWhere((l) => l.trim().isEmpty);
      added.removeWhere((l) => l.trim().isEmpty);
      // A line close to one that is gone is the same line, corrected.
      var next = 0;
      for (final g in gone) {
        final near = [
          for (var k = next; k < added.length && k < next + 5; k++)
            if (_corrected(g, added[k]) case final w?) (k, w),
        ].firstOrNull;
        if (near == null) {
          out.add(_line(g, Change.gone));
          continue;
        }
        out
          ..addAll([
            for (final l in added.sublist(next, near.$1))
              _line(l, Change.added),
          ])
          ..add(near.$2);
        next = near.$1 + 1;
      }
      out.addAll([for (final l in added.sublist(next)) _line(l, Change.added)]);
    }
    while (out.isNotEmpty && out.last == null) {
      out.removeLast();
    }
    if (out.isNotEmpty && out.first == null) out.removeAt(0);
    return out;
  }

  TextStyle _style(Change c) => switch (c) {
    Change.gone => const TextStyle(
      color: _red,
      decoration: TextDecoration.lineThrough,
      decorationColor: _red,
    ),
    Change.added => const TextStyle(color: _green),
    Change.same => const TextStyle(),
  };

  Widget _box(Change c, InlineSpan text) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
    decoration: BoxDecoration(
      border: Border(
        left: BorderSide(
          width: 3,
          color: switch (c) {
            Change.gone => _red,
            Change.added => _green,
            Change.same => NColors.textDim,
          },
        ),
      ),
    ),
    child: Text.rich(text, style: const TextStyle(fontSize: 16, height: 1.4)),
  );

  Widget _line(String l, Change c) =>
      _box(c, TextSpan(text: l, style: _style(c)));

  /// Null — another line altogether.
  Widget? _corrected(String a, String b) {
    final words = diffWords(a, b);
    var kept = 0, all = 0;
    for (final (c, t) in words) {
      all += t.length;
      if (c == Change.same) kept += t.length;
    }
    if (kept * 3 < all) return null;
    return _box(
      Change.same,
      TextSpan(
        children: [
          for (final (c, t) in words) TextSpan(text: t, style: _style(c)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows!;
    if (rows.isEmpty) {
      return Center(
        child: Text('Текст такой же', style: TextStyle(color: NColors.textDim)),
      );
    }
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: rows.length + 1,
        itemBuilder: (_, i) => i == rows.length
            ? Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'Зелёное — новое, красное — было раньше',
                  style: TextStyle(fontSize: 12, color: NColors.textDim),
                ),
              )
            : rows[i] ??
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 0, 6),
                    child: Text('…', style: TextStyle(color: NColors.textDim)),
                  ),
      ),
    );
  }
}
