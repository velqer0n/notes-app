import 'episodes.dart';
import 'events.dart';
import 'models.dart';
import 'vault.dart';

/// Episode of its title where [n] first shows up (counted through all
/// parts): an event's own episode, else «Появляется с серии».
int? firstEpisodeOf(Node n) {
  if (n.isEvent && n.eventEpisode != null) return n.eventEpisode;
  final raw = n.data['firstEp'];
  if (raw is int) return raw > 0 ? raw : null;
  final v = int.tryParse('${raw ?? ''}'.trim());
  return v != null && v > 0 ? v : null;
}

/// The episode [n] would spoil, or null: when hiding is on, it first shows
/// up in an episode of its title not watched yet.
int? spoilerEpisode(Vault v, Node n) {
  if (!v.settings.hideSpoilers || n.isFolder) return null;
  final ep = firstEpisodeOf(n);
  if (ep == null) return null;
  final id = n.data['sourceId'];
  final title = id is String ? v.get(id) : null;
  if (title == null || title.data['template'] != 'title') return null;
  return isWatched(title, ep) ? null : ep;
}
