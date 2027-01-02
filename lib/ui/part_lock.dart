/// The mark of what works only with a part that is got separately: grey with
/// a closed lock until it is on the phone, then as usual with a small open
/// one.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/translate_text.dart' show translateLangs;
import '../services/extra_part.dart';
import '../services/light_translator.dart';
import '../services/platform_services.dart';
import '../services/speech_store.dart';
import '../services/voice_store.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'smart_choice.dart';
import 'story/voices_screen.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;

/// What an action cannot do without.
enum Needs {
  /// Reading letters of a photo.
  text,

  /// Reading words of a page or a photo with letters anywhere.
  pages,

  /// Any translator, for any pair of languages.
  translate,

  /// Hearing speech, in any language.
  hear,

  /// A voice to read aloud with.
  voice;

  /// The parts any one of which is enough.
  List<Listenable> _of(BuildContext c, String? lang) => switch (this) {
    text => [ExtraPart.text],
    pages => [ExtraPart.pages],
    translate =>
      smartOn(c)
          ? [smartPart(c)]
          : [
              for (final l in translateLangs.keys)
                if (l != 'ru') ...[
                  LightPart.of(l, 'ru'),
                  LightPart.of('ru', l),
                ],
            ],
    hear => lang == null ? SpeechStore.all : [SpeechStore.of(lang)],
    voice => [VoiceStore.instance],
  };
}

bool _here(Listenable l) => switch (l) {
  final ExtraPart p => p.ready,
  final SpeechStore p => p.ready,
  final VoiceStore p => p.ready,
  _ => true,
};

Future<void> _look(Listenable l, PlatformServices s) async => switch (l) {
  final ExtraPart p => p.loading ? null : await p.look(s),
  final SpeechStore p => p.loading ? null : await p.look(s),
  final VoiceStore p => await p.look(s),
  _ => null,
};

/// [child] is the name of the action, or its picture with [Locked.icon].
class Locked extends StatefulWidget {
  final Set<Needs> needs;
  final Widget child;
  final bool _icon;

  /// The language that is to be heard; null: any.
  final String? lang;
  const Locked(this.needs, {super.key, this.lang, required this.child})
    : _icon = false;
  const Locked.icon(this.needs, {super.key, required this.child})
    : _icon = true,
      lang = null;

  @override
  State<Locked> createState() => _LockedState();
}

class _LockedState extends State<Locked> {
  Map<Needs, List<Listenable>> _parts = const {};

  /// Not known until the phone is looked at: then nothing is marked.
  bool _known = false;

  Iterable<Listenable> get _all => _parts.values.expand((l) => l);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _take();
  }

  @override
  void didUpdateWidget(Locked old) {
    super.didUpdateWidget(old);
    _take();
  }

  void _take() {
    final now = {for (final n in widget.needs) n: n._of(context, widget.lang)};
    final same =
        now.length == _parts.length &&
        now.entries.every(
          (e) =>
              _parts[e.key]?.length == e.value.length &&
              _parts[e.key]!.first == e.value.first,
        );
    if (same) return;
    for (final l in _all) {
      l.removeListener(_changed);
    }
    _parts = now;
    for (final l in _all) {
      l.addListener(_changed);
    }
    unawaited(_see(context.services));
  }

  Future<void> _see(PlatformServices s) async {
    try {
      for (final l in _all.toList()) {
        await _look(l, s);
      }
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _known = true);
  }

  void _changed() {
    if (mounted && _known) setState(() {});
  }

  @override
  void dispose() {
    for (final l in _all) {
      l.removeListener(_changed);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = _parts.values.every((l) => l.any(_here));
    final shut = _known && !open;
    final lock = Icon(
      open ? Icons.lock_open : Icons.lock_outline,
      size: widget._icon ? 11 : (open ? 13 : 15),
      color: NColors.textDim,
      semanticLabel: open ? 'скачано' : 'нужно скачать',
    );
    final child = Opacity(opacity: shut ? 0.5 : 1, child: widget.child);
    if (widget._icon) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          if (_known) Positioned(right: -7, bottom: -4, child: lock),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: child),
        if (_known) ...[const SizedBox(width: 6), lock],
      ],
    );
  }
}

/// Whether there is a voice to read aloud with; offers to get one.
Future<bool> voiceReady(BuildContext context) async {
  final store = VoiceStore.instance;
  if (store.dir == null) await store.look(context.services);
  if (store.ready) return true;
  if (!context.mounted ||
      !await confirm(
        context,
        'Скачать голос?',
        message:
            'Вслух читает голос, которого на телефоне ещё нет. Один раз, '
            'около ${formatSize(VoiceStore.baseSize)}, дальше без интернета. '
            'Голос выберете на следующем экране, там же его можно послушать',
        ok: 'ВЫБРАТЬ ГОЛОС',
        no: 'НЕТ',
      ) ||
      !context.mounted) {
    return false;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const VoicesScreen()),
  );
  return store.ready;
}
