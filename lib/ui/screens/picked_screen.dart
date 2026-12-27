import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../navigation.dart';
import '../widgets/node_grid.dart';
import '../widgets/quiet_builder.dart';

/// A list made for the moment, like a folder that is not saved: «Досмотрено
/// в 2026», titles of a day… Tapping opens the note.
class PickedScreen extends StatelessWidget {
  final String title;
  final List<String> ids;
  const PickedScreen({super.key, required this.title, required this.ids});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) => NodeGrid(
          key: const Key('pickedGrid'),
          nodes: [
            for (final id in ids)
              if (vault.get(id) case final n? when !vault.isHidden(n)) n,
          ],
          onTap: (n) => openNode(context, n),
          onLongPress: (n) => showItemActions(context, n),
          empty: 'Пусто',
        ),
      ),
    );
  }
}

/// Opens [nodes] as a list for the moment.
void openPicked(BuildContext context, String title, Iterable<String> ids) =>
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PickedScreen(title: title, ids: ids.toList()),
      ),
    );
