import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/releases.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import 'toasts.dart';
import 'quiet_builder.dart';

/// «Сегодня выходит»: new episodes of what is being watched and announced
/// parts with their day, today and tomorrow, on the home screen. Closed,
/// it stays closed until the next day.
class ReleaseBanner extends StatefulWidget {
  const ReleaseBanner({super.key});

  /// The day it was closed (for this run of the app).
  static String? closedOn;

  @override
  State<ReleaseBanner> createState() => _ReleaseBannerState();
}

class _ReleaseBannerState extends State<ReleaseBanner> {
  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: context.vault,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final vault = context.vault;
    if (!vault.settings.releaseBanner) return const SizedBox.shrink();
    final now = episodeClock();
    final today = releaseDay(now);
    if (ReleaseBanner.closedOn == today) return const SizedBox.shrink();
    final list = upcomingReleases(
      vault.all.where((n) => !vault.isHidden(n) && !vault.isBehindLock(n)),
      now,
      days: 2,
    );
    if (list.isEmpty) return const SizedBox.shrink();
    final todays = list.where((r) => releaseDay(r.at) == today).length;
    return Card(
      key: const Key('releaseBanner'),
      color: NColors.panel,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 0, 0),
            child: Row(
              children: [
                Icon(Icons.new_releases_outlined, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    todays > 0 ? 'Сегодня выходит' : 'Завтра выходит',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  key: const Key('releaseClose'),
                  tooltip: 'Скрыть до завтра',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () =>
                      setState(() => ReleaseBanner.closedOn = today),
                ),
              ],
            ),
          ),
          for (final r in list)
            ListTile(
              key: Key('release_${r.title.id}_${releaseDay(r.at)}'),
              dense: true,
              title: Text(
                r.title.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${r.what} — ${airingLabel(r.at, now)}'),
              trailing: IconButton(
                key: Key('releaseCal_${r.title.id}'),
                tooltip: 'В календарь',
                icon: const Icon(Icons.event_available_outlined),
                onPressed: () => addReleaseToCalendar(context, r),
              ),
              onTap: () => openNode(context, r.title),
            ),
        ],
      ),
    );
  }
}

/// Opens the phone's calendar with the release filled in.
Future<void> addReleaseToCalendar(BuildContext context, Release r) async {
  final ok = await context.services.addCalendarEvent(
    title: r.eventTitle,
    start: r.at,
    allDay: !r.hasTime,
    weekly: r.weekly,
    description: 'Из Notty',
  );
  if (!ok) Toasts.instance.show('Не нашлось приложения календаря');
}
