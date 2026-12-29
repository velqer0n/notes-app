import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';

/// What a folder is about, its tags and its reminder, above what is in it.
/// Nothing said: takes no place.
class FolderAbout extends StatefulWidget {
  final Node folder;
  const FolderAbout(this.folder, {super.key});

  @override
  State<FolderAbout> createState() => _FolderAboutState();
}

class _FolderAboutState extends State<FolderAbout> {
  bool _whole = false;

  @override
  Widget build(BuildContext context) {
    final n = widget.folder, r = n.reminder;
    final next = r?.nextAfter(context.vault.clock());
    if (n.text.isEmpty && n.tags.isEmpty && next == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const Key('folderAbout'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (n.text.isNotEmpty)
            InkWell(
              onTap: () => setState(() => _whole = !_whole),
              onLongPress: () => editFolderAbout(context, n),
              child: ConstrainedBox(
                // A long one is scrolled, what is in the folder stays seen.
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.3,
                ),
                child: SingleChildScrollView(
                  physics: _whole ? null : const NeverScrollableScrollPhysics(),
                  child: Text(
                    n.text,
                    maxLines: _whole ? null : 2,
                    overflow: _whole ? null : TextOverflow.ellipsis,
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
              ),
            ),
          if (n.tags.isNotEmpty || next != null)
            Wrap(
              spacing: 12,
              children: [
                if (next != null)
                  InkWell(
                    key: const Key('folderReminder'),
                    onTap: () => setReminder(context, n),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        '⏰ ${DateFormat('d MMM, HH:mm', 'ru').format(next)}'
                        '${r!.text.isEmpty ? '' : ' · ${r.text}'}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                for (final t in n.tags)
                  InkWell(
                    onTap: () => editTags(context, n),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        '#$t',
                        style: TextStyle(fontSize: 13, color: context.accent),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
