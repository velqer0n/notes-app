import 'package:material_ui/material_ui.dart';

import '../../data/age_states.dart';
import '../../data/models.dart';
import '../app_scope.dart';

/// Kept in the settings: «16+», «18+» and «?» are written on pictures.
const ageBadgeKey = 'agesBadge';

/// A chip among the others above the pictures: only those of one age. Holds
/// for the place it stands in, not for the whole notebook.
class AgeChip extends StatelessWidget {
  final AgeState? value;
  final ValueChanged<AgeState?> onChanged;
  const AgeChip({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    key: const Key('ageChip'),
    tooltip: 'Отобрать по возрасту',
    onSelected: (i) => onChanged(i < 0 ? null : ageStates[i]),
    itemBuilder: (_) => [
      CheckedPopupMenuItem(
        key: const Key('ageOnly_any'),
        value: -1,
        checked: value == null,
        child: const Text('Любой'),
      ),
      for (final (i, s) in ageStates.indexed)
        CheckedPopupMenuItem(
          key: Key('ageOnly_${s.name}'),
          value: i,
          checked: value == s,
          child: Text(s.label),
        ),
    ],
    // The menu button takes the tap.
    child: IgnorePointer(
      child: FilterChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value?.label ?? 'Возраст'),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
        showCheckmark: false,
        selected: value != null,
        onSelected: (_) {},
      ),
    ),
  );
}

/// «16+», «18+» or «?» in the corner of a picture; nothing on an ordinary
/// one or one not looked at.
class AgeBadge extends StatelessWidget {
  final Node node;
  final Attachment attachment;
  const AgeBadge(this.node, this.attachment, {super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    if (v.settings.views[ageBadgeKey] == false ||
        v.media.ages.isEmpty && v.media.ageNotes.isEmpty) {
      return const SizedBox.shrink();
    }
    final s = ageStateOf(v, node, attachment);
    return s.badge.isEmpty ? const SizedBox.shrink() : AgeSign(s);
  }
}

/// The same on a note or a folder: the strictest of what is in it.
class NoteAgeBadge extends StatelessWidget {
  final Node node;
  const NoteAgeBadge(this.node, {super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    if (v.settings.views[ageBadgeKey] == false ||
        v.media.ages.isEmpty && v.media.ageNotes.isEmpty) {
      return const SizedBox.shrink();
    }
    final s = noteAgeState(v, node);
    return s.badge.isEmpty ? const SizedBox.shrink() : AgeSign(s);
  }
}

class AgeSign extends StatelessWidget {
  final AgeState state;
  const AgeSign(this.state, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      state.badge,
      style: const TextStyle(color: Colors.white, fontSize: 11),
    ),
  );
}
