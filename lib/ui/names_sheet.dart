import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/name_book.dart';
import '../data/vault.dart';
import 'app_scope.dart';
import 'theme.dart';

/// «Имена и слова»: what is said one way in translations of [n], and how
/// widely it holds.
Future<void> showNames(BuildContext context, Node n) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _Names(n),
    );

String placeName(NamePlace p) => switch (p) {
  NodeNames(:final node) when node.isFolder =>
    'Вся папка «${node.displayTitle}»',
  NodeNames() => 'Только здесь',
  AuthorNames(:final author) => 'Всё у автора $author',
};

class _Names extends StatefulWidget {
  final Node node;
  const _Names(this.node);

  @override
  State<_Names> createState() => _NamesState();
}

class _NamesState extends State<_Names> {
  final _was = TextEditingController(), _now = TextEditingController();
  int _at = 0;

  @override
  void dispose() {
    _was.dispose();
    _now.dispose();
    super.dispose();
  }

  Vault get _v => context.vault;

  Future<void> _put(NamePlace p, String was, String? now) async {
    await setNamesAt(_v, p, [
      for (final (a, b) in namesAt(_v, p))
        if (a.toLowerCase() != was.toLowerCase()) (a, b),
      if (now != null) (was, now),
    ]);
    if (mounted) setState(() {});
  }

  Future<void> _add(List<NamePlace> places) async {
    final a = _was.text.trim(), b = _now.text.trim();
    if (a.isEmpty || b.isEmpty) return;
    _was.clear();
    _now.clear();
    await _put(places[_at], a, b);
  }

  @override
  Widget build(BuildContext context) {
    final places = namePlaces(_v, widget.node);
    if (_at >= places.length) _at = 0;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ListTile(
                title: Text('Имена и слова'),
                subtitle: Text(
                  'В новых переводах слева заменится на то, что справа. Можно '
                  'написать, как получилось в переводе («Кана»), или как '
                  'в оригинале («Kana»): так понимает умный переводчик',
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('nameWas'),
                        controller: _was,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(hintText: 'Было'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(Icons.arrow_forward, size: 18),
                    ),
                    Expanded(
                      child: TextField(
                        key: const Key('nameNow'),
                        controller: _now,
                        decoration: const InputDecoration(hintText: 'Стало'),
                        onSubmitted: (_) => _add(places),
                      ),
                    ),
                    IconButton(
                      key: const Key('nameAdd'),
                      tooltip: 'Добавить',
                      icon: Icon(Icons.add_circle, color: context.accent),
                      onPressed: () => _add(places),
                    ),
                  ],
                ),
              ),
              if (places.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final (i, p) in places.indexed)
                        ChoiceChip(
                          key: Key('namePlace_$i'),
                          label: Text(placeName(p)),
                          selected: _at == i,
                          onSelected: (_) => setState(() => _at = i),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              for (final p in places)
                for (final (a, b) in namesAt(_v, p))
                  ListTile(
                    dense: true,
                    title: Text('$a → $b'),
                    subtitle: places.length > 1 ? Text(placeName(p)) : null,
                    trailing: IconButton(
                      key: Key('nameDrop_$a'),
                      tooltip: 'Больше не заменять',
                      icon: const Icon(Icons.close),
                      onPressed: () => _put(p, a, null),
                    ),
                  ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
