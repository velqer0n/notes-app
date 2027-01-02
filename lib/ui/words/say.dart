import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/comic_voice.dart' show spokenLangs;
import '../../services/say_text.dart';
import '../../services/voice_store.dart' show VoiceStore;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../story/voices_screen.dart';

/// Says [text] aloud, or stops if this very text sounds. Where no voice is
/// on the phone yet, they are offered.
Future<void> sayAloud(BuildContext context, String text, String lang) async {
  final services = context.services, views = context.vault.settings.views;
  if (SayText.instance.now == text) return SayText.instance.stop();
  final store = VoiceStore.instance;
  await store.look(services);
  if (!context.mounted) return;
  if (!store.ready) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const VoicesScreen()),
    );
    if (!store.ready || !context.mounted) return;
  }
  final why = await SayText.instance.say(
    services,
    text,
    lang: lang,
    voice: '${views['comicVoice'] ?? 'F1'}',
  );
  if (why != null && context.mounted) showSnack(context, why);
}

/// A loudspeaker beside [text]; nothing for a language with no voice.
class SayButton extends StatelessWidget {
  final String text, lang;
  final double size;
  const SayButton(this.text, this.lang, {super.key, this.size = 22});

  @override
  Widget build(BuildContext context) =>
      !spokenLangs.contains(lang) || text.trim().isEmpty
      ? const SizedBox()
      : ListenableBuilder(
          listenable: SayText.instance,
          builder: (context, _) {
            final on = SayText.instance.now == text;
            return IconButton(
              tooltip: on ? 'Остановить' : 'Произнести',
              iconSize: size,
              icon: Icon(on ? Icons.stop_circle_outlined : Icons.volume_up),
              onPressed: () => unawaited(sayAloud(context, text, lang)),
            );
          },
        );
}
