import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/ages.dart';
import '../../data/vault.dart';
import '../../services/age_check.dart';
import '../../services/age_net.dart';
import '../../services/background_work.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../parts.dart';
import '../theme.dart';
import 'age_mark.dart';
import 'prove.dart';
import 'unsure_screen.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'age_chip.dart';

/// Handed to someone: only ordinary things are shown, and the way back asks
/// for the owner.
const agesLentKey = 'agesLent';

bool agesLent(Vault v) => v.settings.views[agesLentKey] == true;

/// «Что показывать»: three ticks, what waits for a word, and the check.
class AgesScreen extends StatefulWidget {
  const AgesScreen({super.key});

  @override
  State<AgesScreen> createState() => _AgesScreenState();
}

class _AgesScreenState extends State<AgesScreen> {
  bool _asked = false;

  /// What files there are is known.
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(AgePart.instance.look(context.services));
    unawaited(
      context.vault.store
          .fileSizes()
          .then<void>((_) {}, onError: (_) {})
          .whenComplete(() {
            if (mounted) setState(() => _ready = true);
          }),
    );
  }

  Future<void> _tick(Age a, bool on) async {
    final v = context.vault;
    final now = {...v.agesShown};
    on ? now.add(a) : now.remove(a);
    if (now.isEmpty) {
      showSnack(context, 'Хотя бы одно должно остаться');
      return;
    }
    // Taking away needs no proof, giving back may.
    if (on && !await proveIf(context, AskAt.ages, 'Показать ${a.label}')) {
      return;
    }
    if (!mounted) return;
    context.app.keepViews({
      Vault.agesKey: [for (final x in now) x.name],
    });
  }

  void _lend() {
    context.app.keepViews({
      Vault.agesKey: [Age.ordinary.name],
      agesLentKey: true,
    });
    // Nothing opened before is left under it.
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _back() async {
    if (!await proveOwner(context, 'Показать всё снова')) return;
    if (!mounted) return;
    context.app.keepViews({
      Vault.agesKey: [for (final a in Age.values) a.name],
      agesLentKey: false,
    });
  }

  Future<void> _run({required bool night}) async {
    final s = context.services, check = AgeCheck.of(context.vault);
    if (!await partReady(context, AgePart.instance) || !mounted) return;
    unawaited(check.run(s, night: night, now: !night));
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final check = AgeCheck.of(v);
    return Scaffold(
      appBar: AppBar(title: const Text('Что показывать')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          v,
          check,
          AgePart.instance,
          BackgroundWork.instance,
        ]),
        builder: (context, _) {
          if (agesLent(v)) {
            return Center(
              child: FilledButton.icon(
                key: const Key('agesBack'),
                icon: const Icon(Icons.fingerprint),
                label: const Text('ВЕРНУТЬ КАК БЫЛО'),
                onPressed: _back,
              ),
            );
          }
          if (!_ready) return const SizedBox.shrink();
          final shown = v.agesShown;
          final ready = AgePart.instance.ready;
          final (:first, :parts) = check.left();
          final ask = check.unsure().length;
          final t = check.working ? check.task : null;
          final dim = TextStyle(color: NColors.textDim);
          return ListView(
            children: [
              for (final a in Age.values)
                CheckboxListTile(
                  key: Key('agesShow_${a.name}'),
                  secondary: Icon(ageIcon(a)),
                  title: Text(a.label),
                  subtitle: Text(ageWhat[a]!),
                  value: shown.contains(a),
                  onChanged: (on) => unawaited(_tick(a, on ?? false)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Действует везде: в галерее, папках, заметках, комиксах, '
                  'поиске. Запоминается. Непроверенное считается 18+.',
                  style: dim,
                ),
              ),
              SwitchListTile(
                key: const Key('agesBadge'),
                title: const Text('Подписывать на фото'),
                subtitle: const Text(
                  '16+, 18+ и «?», где приложение не уверено. На заметках и '
                  'папках самое строгое из того, что внутри',
                ),
                value: v.settings.views[ageBadgeKey] != false,
                onChanged: (on) => context.app.keepView(ageBadgeKey, on),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('agesLend'),
                leading: const Icon(Icons.phonelink_lock),
                title: const Text('Показать другому'),
                subtitle: const Text(
                  'Останется только обычное. Вернуть можно отпечатком или '
                  'паролем',
                ),
                onTap: _lend,
              ),
              ListTile(
                key: const Key('agesUnsure'),
                leading: const Icon(Icons.help_outline),
                title: Text(ask == 0 ? 'Не уверен' : 'Не уверен · $ask'),
                subtitle: const Text(
                  'Приложение сомневается. До вашей метки считается 18+',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openUnsure(context),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('agesState'),
                leading: Icon(ready ? Icons.image_search : Icons.download),
                title: Text(
                  t != null
                      ? 'Проверяю: ${t.line}'
                      : !ready
                      ? 'Проверка не скачана'
                      : first > 0
                      ? 'Не проверено: $first'
                      : parts > 0
                      ? 'Проверено бегло: $parts'
                      : 'Всё проверено',
                ),
                subtitle: Text(
                  !ready
                      ? '${formatSize(AgePart.instance.size)}, один раз. '
                            'Работает без интернета, фото никуда не уходят'
                      : parts > 0
                      ? 'Подробно, по частям, ещё $parts. Проверенное и ваши '
                            'метки второй раз не смотрю'
                      : 'Проверенное и ваши метки второй раз не смотрю',
                ),
                onTap: ready || AgePart.instance.loading
                    ? null
                    : () => partReady(context, AgePart.instance),
              ),
              if (t == null && (first > 0 || parts > 0 || !ready)) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('agesNow'),
                        onPressed: () => _run(night: false),
                        child: const Text('ПРОВЕРИТЬ СЕЙЧАС'),
                      ),
                      OutlinedButton(
                        key: const Key('agesNight'),
                        onPressed: () => _run(night: true),
                        child: const Text('НОЧЬЮ, НА ЗАРЯДКЕ'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    'Пока проверка идёт или ждёт ночи, блокнот сам не '
                    'закрывается.',
                    style: dim,
                  ),
                ),
              ],
              SwitchListTile(
                key: const Key('agesNew'),
                title: const Text('Новое проверять сразу'),
                subtitle: const Text(
                  'Фото, видео и главы, как только добавлены',
                ),
                value: check.auto,
                onChanged: (on) => context.app.keepView(AgeCheck.newKey, on),
              ),
              SwitchListTile(
                key: const Key('agesVideo'),
                title: const Text('Проверять видео'),
                subtitle: const Text(
                  'По двенадцати кадрам. Речь и надписи не проверяются. '
                  'Без проверки видео считается 18+, пока не отметите сами',
                ),
                value: check.videos,
                onChanged: (on) => context.app.keepView(AgeCheck.videoKey, on),
              ),
              ListTile(
                key: const Key('agesAskAt'),
                leading: const Icon(Icons.fingerprint),
                title: const Text('Где спрашивать отпечаток или пароль'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const AskAtScreen()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: Text(
                  'Отдельные файлы PDF, архивы и текст не проверяются: они '
                  'обычные, пока не поставите метку сами (удержать › Возраст).',
                  style: dim,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> openAges(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const AgesScreen()),
);
