import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import '../ui/app_scope.dart';
import '../ui/theme.dart';
import '../ui/widgets/audio_player.dart' show soundTitle;
import '../ui/widgets/gallery_home.dart' show allMedia;
import '../ui/widgets/media_grid.dart' show MediaItem;
import 'sound_dsp.dart' show SoundSource;
import 'sound_edit.dart';
import 'sound_engine.dart';

/// The sounds an editor works on, unpacked into a folder of its own that
/// goes away with the editor.
class SoundStore {
  final Vault vault;
  final PlatformServices services;
  final sounds = <String, Sound>{};
  Directory? _dir;
  bool _closed = false;
  SoundStore(this.vault, this.services);

  Future<Directory> dir() async => _dir ??= await Directory(
    '${(await services.tempDir()).path}/sound_${newId()}',
  ).create(recursive: true);

  Map<String, SoundSource> get sources => {
    for (final e in sounds.entries) e.key: e.value.source,
  };
  Map<String, List<int>> get peaks => {
    for (final e in sounds.entries) e.key: e.value.peaks,
  };

  /// Unpacks the stored file [id] as [key]; false: no sound in it.
  Future<bool> load(String key, String id) async {
    if (sounds.containsKey(key)) return true;
    final plain = File('${(await dir()).path}/${newId()}');
    try {
      await vault.exportAttachment(id, plain);
      return await loadFile(key, plain);
    } finally {
      if (await plain.exists()) await plain.delete();
    }
  }

  Future<bool> loadFile(String key, File f) async {
    final d = (await dir()).path;
    final raw = File('$d/${newId()}.raw');
    try {
      final r = await services.soundDecode(f.path, raw);
      if (r == null || _closed) return false;
      final s = await prepareSound(
        raw.path,
        '$d/${newId()}.pcm',
        rate: r.rate,
        channels: r.channels,
      );
      if (s.frames < SoundEdit.least * 2) return false;
      sounds[key] = s;
      return true;
    } finally {
      if (await raw.exists()) await raw.delete();
    }
  }

  Future<void> close() async {
    _closed = true;
    await services.soundStop();
    try {
      await _dir?.delete(recursive: true);
    } catch (_) {
      // Swept with the other temporary files.
    }
  }
}

/// Lets a sound (or the sound of a video) be chosen: from the phone, or from
/// the notes, those of [node] first.
Future<({File? file, Attachment? own, String name})?> pickSound(
  BuildContext context,
  Node node, {
  String? but,
}) async {
  final vault = context.vault, services = context.services;
  final seen = <String>{?but};
  final all =
      <MediaItem>[
        for (final a in node.attachments) (node, a),
        ...allMedia(vault, audio: true),
      ].where((it) {
        final k = it.$2.kind;
        return (k == AttachmentKind.audio || k == AttachmentKind.video) &&
            seen.add(it.$2.id);
      }).toList();
  final got = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(c).height * 0.6,
        child: ListView.builder(
          itemCount: all.length + 1,
          itemBuilder: (c, i) {
            if (i == 0) {
              return ListTile(
                key: const Key('soundFromPhone'),
                leading: Icon(Icons.folder_open, color: c.accent),
                title: const Text('С телефона'),
                onTap: () => Navigator.pop(c, true),
              );
            }
            final (n, a) = all[i - 1];
            return ListTile(
              key: Key('pickSound_${a.id}'),
              leading: Icon(
                a.kind == AttachmentKind.video ? Icons.movie : Icons.music_note,
              ),
              title: Text(
                soundTitle(a.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                n.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.pop(c, a),
            );
          },
        ),
      ),
    ),
  );
  if (got is Attachment) {
    return (file: null, own: got, name: soundTitle(got.name));
  }
  if (got != true) return null;
  final files = await services.pickFiles();
  if (files.isEmpty) return null;
  return (
    file: files.first,
    own: null,
    name: soundTitle(files.first.uri.pathSegments.last),
  );
}

/// Plays an edit as it is made. Starts anew from the same place when the
/// edit changes.
class EditPlayer extends ChangeNotifier {
  final PlatformServices services;
  SoundMixer? _mixer;
  int _run = 0;
  bool playing = false;

  /// Where it is, in samples.
  int at = 0;

  /// It came to the end by itself.
  VoidCallback? onEnd;
  EditPlayer(this.services);

  /// Plays [edit] from [from] up to [to]; false when the phone cannot.
  Future<bool> play(
    SoundEdit edit,
    Map<String, SoundSource> sources,
    int from, {
    int? to,
  }) async {
    final run = ++_run;
    playing = true;
    at = from;
    notifyListeners();
    _mixer ??= await SoundMixer.start();
    if (run != _run) return true;
    final m = _mixer!..cue(edit, sources, from);
    if (!await services.pcmStart(soundRate)) {
      if (run == _run) await stop();
      return false;
    }
    final end = (to ?? edit.length).clamp(from, edit.length);
    var sent = 0;
    const bit = soundRate ~/ 10;
    // Two at once, so that the phone never waits for the next one.
    Future<void> feed() async {
      while (run == _run && from + sent < end) {
        final n = (end - from - sent).clamp(0, bit);
        sent += n;
        final b = await m.next(n);
        if (b == null || run != _run) return;
        await services.pcmWrite(b);
      }
    }

    final fed = Future.wait([feed(), feed()]);
    var all = false;
    fed.whenComplete(() => all = true).ignore();
    var stuck = 0;
    while (run == _run) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final h = await services.pcmHead();
      if (run != _run) break;
      final now = (from + h).clamp(from, end);
      stuck = now == at ? stuck + 1 : 0;
      at = now;
      notifyListeners();
      // The last bit may stay unheard in the phone's own buffer.
      if (at >= end || (all && stuck > 12)) {
        at = end;
        await stop();
        onEnd?.call();
        break;
      }
    }
    return true;
  }

  Future<void> stop() async {
    _run++;
    playing = false;
    notifyListeners();
    await services.pcmStop();
  }

  void moveTo(int t) {
    at = t;
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    if (playing) services.pcmStop();
    _mixer?.close();
    super.dispose();
  }
}
