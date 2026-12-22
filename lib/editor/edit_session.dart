import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/vault.dart';
import '../ui/app_scope.dart';
import '../ui/theme.dart';
import '../ui/widgets/media_notes.dart' show openNotesWith;
import '../ui/widgets/toasts.dart';
import 'editor_widgets.dart';

/// What came out of an editor: the file that now shows the result, and
/// whether it is a new one next to the old.
typedef EditedFile = ({Attachment file, bool fresh});

/// The steps of an edit in the sound and video editors: undo and redo, a
/// draft that outlives closing the app, leaving, and keeping the result.
mixin EditSession<T extends Object, W extends StatefulWidget>
    on State<W>, WidgetsBindingObserver {
  Node get node;
  Attachment get file;
  Map<String, dynamic> pack(T edit);

  /// What the edit is kept under; [drafts] false: an unfinished one is not
  /// kept at all.
  String get keptAs => file.id;
  bool get drafts => true;

  /// Files the edit takes besides its own.
  Set<String> filesOf(T edit);

  /// Called after every change.
  void onEdit() {}

  late T edit;
  late T opened;
  bool ready = false;
  String? busy;
  final _undo = <T>[], _redo = <T>[];
  T? _from;
  Timer? _timer;
  bool closed = false;
  bool _found = false;
  late Vault vault;

  bool get canUndo => _undo.isNotEmpty && busy == null;
  bool get canRedo => _redo.isNotEmpty && busy == null;
  bool get changed => _undo.isNotEmpty && !identical(edit, opened);

  Future<void> openFile();

  @override
  void initState() {
    super.initState();
    Toasts.instance.raise(true);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_found) return;
    _found = true;
    vault = context.vault;
    unawaited(openFile());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    Toasts.instance.raise(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_saveDraft());
  }

  /// The edit that was saved, and one left unfinished, read by [read].
  Future<(T?, T?)> savedEdits(T Function(Map j) read) async {
    T? take(Map? j) {
      try {
        return j == null ? null : read(j);
      } catch (_) {
        return null;
      }
    }

    return (
      file.orig == null ? null : take(await vault.readEdit(keptAs)),
      take(await vault.readEdit(keptAs, draft: true)),
    );
  }

  /// Everything is there: goes on from the draft, if any.
  void begin(T start, T? draft) {
    setState(() {
      opened = start;
      edit = draft ?? start;
      if (draft != null) _undo.add(start);
      ready = true;
    });
    if (draft == null) return;
    Toasts.instance.show(
      'Продолжаем прошлую правку',
      action: ToastAction('СБРОСИТЬ', () async {
        if (!mounted) return;
        _undo.clear();
        _redo.clear();
        show(opened);
        await vault.writeEdit(keptAs, null, draft: true);
      }),
    );
  }

  /// A change that is not finished (a slider still moves).
  void live(T e) {
    _from ??= edit;
    setState(() => edit = e);
  }

  /// The change is done: one step for «Отменить».
  void done() {
    final from = _from;
    _from = null;
    if (from == null || identical(from, edit)) return;
    setState(() {
      _undo.add(from);
      if (_undo.length > 100) _undo.removeAt(0);
      _redo.clear();
    });
    onEdit();
    _draftSoon();
  }

  void put(T e) {
    live(e);
    done();
  }

  void show(T e) {
    setState(() {
      edit = e;
      _from = null;
    });
    onEdit();
    _draftSoon();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(edit);
    show(_undo.removeLast());
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(edit);
    show(_redo.removeLast());
  }

  void _draftSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), _saveDraft);
  }

  Future<void> _saveDraft() async {
    _timer?.cancel();
    if (closed || !ready || !drafts) return;
    await vault.writeEdit(keptAs, changed ? pack(edit) : null, draft: true);
  }

  Future<void> leave() async {
    if (busy != null) return;
    if (!ready || !changed) {
      closed = true;
      _timer?.cancel();
      Navigator.pop(context);
      return;
    }
    final drop = await askLeave(context, later: drafts);
    if (drop == null || !mounted) return;
    if (drop) {
      closed = true;
      _timer?.cancel();
      await vault.writeEdit(keptAs, null, draft: true);
      await vault.dropEditPictures(keptAs, keep: filesOf(opened));
    } else {
      await _saveDraft();
      closed = true;
    }
    if (mounted) Navigator.pop(context);
  }

  /// Asks where the result goes.
  Future<({SaveAs how, bool everywhere})?> askWhere() => askSave(
    context,
    notes: openNotesWith(vault, file).length,
    here: node.displayTitle,
  );

  /// Puts what [make] wrote where [how] says, and closes the editor. [make]
  /// gives null when it was stopped.
  Future<void> keepResult(
    ({SaveAs how, bool everywhere}) how,
    String ext,
    Future<bool> Function() make,
    File Function() result, {
    required String fresh,
    required String replaced,
    AttachmentKind? kind,
  }) async {
    try {
      if (!await make()) {
        if (mounted) setState(() => busy = null);
        return;
      }
      final f = result();
      final base = file.origName ?? file.name;
      final EditedFile res;
      if (how.how == SaveAs.fresh) {
        final now = await vault.addEdited(
          node,
          file,
          f,
          editedName(base, node.attachments.map((x) => x.name), ext: ext),
          kind: kind,
        );
        await vault.dropEditPictures(keptAs, keep: filesOf(opened));
        res = (file: now, fresh: true);
      } else {
        final keep = how.how == SaveAs.replace;
        final now = await vault.replaceEdited(
          node,
          file,
          f,
          name: base.replaceFirst(RegExp(r'\.\w{2,4}$'), ext),
          everywhere: how.everywhere,
          keep: keep,
        );
        // With the untouched file at hand the edit can be gone on with.
        await vault.writeEdit(now.id, keep ? pack(edit) : null);
        if (now.id == file.id) {
          await vault.dropEditPictures(
            keptAs,
            keep: keep ? filesOf(edit) : const {},
          );
        }
        res = (file: now, fresh: false);
      }
      closed = true;
      _timer?.cancel();
      await vault.writeEdit(keptAs, null, draft: true);
      Toasts.instance.show(res.fresh ? fresh : replaced);
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      // The file itself is replaced only after the new one is written.
      if (!mounted) return;
      setState(() => busy = null);
      Toasts.instance.show(
        noSpace(e)
            ? 'Не хватает места на телефоне. Файл не изменился'
            : 'Не получилось сохранить: $e',
      );
    }
  }
}

bool noSpace(Object e) =>
    '$e'.contains('No space') || '$e'.contains('errno = 28');

/// The dark screen of an editor: what is open, the panel of the tool, the
/// tools.
class EditorFrame extends StatelessWidget {
  final EditSession s;
  final String? error;
  final String loading;
  final Widget? compare;
  final VoidCallback onSave;
  final Widget Function() body;

  /// How far the saving is, 0…1.
  final double? progress;
  final VoidCallback? onStop;
  const EditorFrame({
    super.key,
    required this.s,
    this.error,
    required this.loading,
    this.compare,
    required this.onSave,
    required this.body,
    this.progress,
    this.onStop,
  });

  static const back = Color(0xFF141414);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (did, _) {
      if (!did) unawaited(s.leave());
    },
    child: Scaffold(
      backgroundColor: back,
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: back,
        scrolledUnderElevation: 0,
        foregroundColor: Colors.white,
        leading: IconButton(
          key: const Key('editorClose'),
          tooltip: 'Закрыть',
          icon: const Icon(Icons.close),
          onPressed: s.leave,
        ),
        actions: [
          IconButton(
            key: const Key('editorUndo'),
            tooltip: 'Отменить',
            color: Colors.white,
            disabledColor: Colors.white24,
            icon: const Icon(Icons.undo),
            onPressed: s.canUndo ? s.undo : null,
          ),
          IconButton(
            key: const Key('editorRedo'),
            tooltip: 'Вернуть',
            color: Colors.white,
            disabledColor: Colors.white24,
            icon: const Icon(Icons.redo),
            onPressed: s.canRedo ? s.redo : null,
          ),
          ?compare,
          TextButton(
            key: const Key('editorSave'),
            onPressed: s.ready && s.busy == null ? onSave : null,
            child: Text('СОХРАНИТЬ', style: TextStyle(color: context.accent)),
          ),
        ],
      ),
      body: error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            )
          : !s.ready
          ? _wait(loading, null)
          : SafeArea(
              top: false,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  body(),
                  if (s.busy != null)
                    ColoredBox(
                      color: Colors.black87,
                      child: _wait(s.busy!, onStop),
                    ),
                ],
              ),
            ),
    ),
  );

  Widget _wait(String what, VoidCallback? stop) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(value: s.busy == null ? null : progress),
        const SizedBox(height: 16),
        Text(what, style: const TextStyle(color: Colors.white70)),
        if (stop != null)
          TextButton(
            key: const Key('editorStop'),
            onPressed: stop,
            child: const Text('ОСТАНОВИТЬ'),
          ),
      ],
    ),
  );
}
