import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models.dart';
import '../../app_scope.dart';
import '../../dialogs/dialogs.dart';
import '../../theme.dart';
import '../../widgets/attachments_view.dart';
import '../../widgets/photo_gallery.dart';
import '../../widgets/row_focus.dart';

/// Age in full years on [today].
int ageOn(DateTime birthday, DateTime today) {
  var age = today.year - birthday.year;
  if (today.month < birthday.month ||
      (today.month == birthday.month && today.day < birthday.day)) {
    age--;
  }
  return age;
}

String yearsWord(int n) {
  final m10 = n % 10, m100 = n % 100;
  if (m10 == 1 && m100 != 11) return 'год';
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return 'года';
  return 'лет';
}

class PersonBody extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const PersonBody({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<PersonBody> createState() => _PersonBodyState();
}

class _PersonBodyState extends State<PersonBody> {
  late final _relation = TextEditingController(
    text: widget.node.str('relation'),
  );
  late final _phone = TextEditingController(text: widget.node.str('phone'));
  late final _about = TextEditingController(text: widget.node.str('about'));
  late final List<TimelineEntry> _entries = widget.node.entries;
  final Map<String, TextEditingController> _entryC = {};

  @override
  void dispose() {
    _relation.dispose();
    _phone.dispose();
    _about.dispose();
    for (final c in _entryC.values) {
      c.dispose();
    }
    _rows.dispose();
    super.dispose();
  }

  // Words of a photo or a voice came in from outside.
  @override
  void didUpdateWidget(PersonBody old) {
    super.didUpdateWidget(old);
    final t = widget.node.str('about');
    if (_about.text != t) _about.text = t;
  }

  void _set(String k, String v) {
    if (v.isEmpty) {
      widget.node.data.remove(k);
    } else {
      widget.node.data[k] = v;
    }
    widget.onChanged();
  }

  final _rows = RowFocus();

  void _commitEntries() {
    widget.node.entries = _entries;
    widget.onChanged();
  }

  /// Avatar tapped: add the first photo, or look at the photos.
  Future<void> _avatarTap() async {
    if (widget.node.gallery.isNotEmpty) {
      openGallery(context, widget.node, 0);
      return;
    }
    if (!widget.viewMode) await _changePhoto();
  }

  Future<void> _changePhoto() => changeMainPhoto(context, widget.node, () {
    if (!mounted) return;
    widget.onChanged();
    setState(() {});
  });

  Future<void> _pickBirthday() async {
    final cur = DateTime.tryParse(widget.node.str('birthday'));
    final d = await showDatePicker(
      context: context,
      initialDate: cur ?? DateTime(2000),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.input,
      helpText: 'День рождения',
    );
    if (d == null) return;
    _set('birthday', DateFormat('yyyy-MM-dd').format(d));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final photoId = node.data['photoId'] as String?;
    final birthday = DateTime.tryParse(node.str('birthday'));
    final view = widget.viewMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: NColors.panel,
            borderRadius: BorderRadius.circular(4),
          ),
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                key: const Key('personAvatar'),
                onTap: _avatarTap,
                onLongPress: view ? null : _changePhoto,
                child: Stack(
                  children: [
                    _Avatar(photoId: photoId, editable: !view),
                    if (!view && photoId != null)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Material(
                          color: NColors.panelLight,
                          shape: const CircleBorder(),
                          child: InkWell(
                            key: const Key('personPhotoChange'),
                            customBorder: const CircleBorder(),
                            onTap: _changePhoto,
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                Icons.photo_camera,
                                size: 18,
                                color: context.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  children: [
                    TextField(
                      key: const Key('person_relation'),
                      controller: _relation,
                      readOnly: view,
                      decoration: InputDecoration(
                        hintText: 'Кто это (друг, коллега, брат…)',
                        fillColor: NColors.panelLight,
                        isDense: true,
                      ),
                      onChanged: (v) => _set('relation', v),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: view ? null : _pickBirthday,
                      child: InputDecorator(
                        decoration: InputDecoration(
                          fillColor: NColors.panelLight,
                          isDense: true,
                          prefixIcon: const Icon(Icons.cake, size: 18),
                          suffixIcon: birthday != null && !view
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () {
                                    _set('birthday', '');
                                    setState(() {});
                                  },
                                )
                              : null,
                        ),
                        child: Text(
                          birthday == null
                              ? 'День рождения'
                              : '${DateFormat('d MMMM yyyy', 'ru').format(birthday)}'
                                    ' (${ageOn(birthday, DateTime.now())} ${yearsWord(ageOn(birthday, DateTime.now()))})',
                          style: TextStyle(
                            color: birthday == null ? NColors.textDim : null,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _phone,
                      readOnly: view,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        hintText: 'Телефон',
                        fillColor: NColors.panelLight,
                        isDense: true,
                        suffixIcon: node.str('phone').isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(
                                  Icons.call,
                                  size: 18,
                                  color: NColors.ok,
                                ),
                                onPressed: () => context.services.openUrl(
                                  'tel:${node.str('phone').replaceAll(RegExp(r'[\s()-]'), '')}',
                                ),
                              ),
                      ),
                      onChanged: (v) {
                        _set('phone', v);
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        PhotoGallery(
          node: node,
          readOnly: view,
          compact: true,
          onChanged: () {
            widget.onChanged();
            setState(() {});
          },
        ),
        Container(
          decoration: BoxDecoration(
            color: NColors.panel,
            borderRadius: BorderRadius.circular(4),
          ),
          child: TextField(
            key: const Key('person_about'),
            controller: _about,
            readOnly: view,
            maxLines: null,
            minLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'О человеке: характер, интересы, что важно помнить…',
            ),
            onChanged: (v) => _set('about', v),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text(
              'Записи',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            if (!view)
              TextButton.icon(
                key: const Key('addEntry'),
                icon: const Icon(Icons.add),
                label: const Text('Запись'),
                onPressed: () {
                  final e = TimelineEntry(date: DateTime.now());
                  setState(() => _entries.insert(0, e));
                  _commitEntries();
                  _rows.ask(e.id);
                },
              ),
          ],
        ),
        if (_entries.isEmpty)
          Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'Что произошло, что сказал, что обещали — с датой.',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        for (final e in _entries) _entry(e),
      ],
    );
  }

  Widget _entry(TimelineEntry e) {
    final c = _entryC.putIfAbsent(
      e.id,
      () => TextEditingController(text: e.text),
    );
    return Container(
      key: ValueKey(e.id),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
        border: const Border(left: BorderSide(color: NColors.yellow, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TextButton(
                onPressed: widget.viewMode
                    ? null
                    : () async {
                        final d = await showDatePicker(
                          context: context,
                          initialDate: e.date,
                          firstDate: DateTime(1900),
                          lastDate: DateTime(2100),
                        );
                        if (d == null) return;
                        setState(() {
                          e.date = d;
                          _entries.sort((a, b) => b.date.compareTo(a.date));
                        });
                        _commitEntries();
                      },
                child: Text(DateFormat('d MMMM yyyy', 'ru').format(e.date)),
              ),
              const Spacer(),
              if (!widget.viewMode)
                IconButton(
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: NColors.textDim,
                  ),
                  onPressed: () async {
                    if (e.text.isNotEmpty &&
                        !await confirm(
                          context,
                          'Удалить запись?',
                          ok: 'УДАЛИТЬ',
                          danger: true,
                        )) {
                      return;
                    }
                    setState(() => _entries.remove(e));
                    _commitEntries();
                  },
                ),
            ],
          ),
          TextField(
            controller: c,
            readOnly: widget.viewMode,
            maxLines: null,
            focusNode: _rows.of(e.id),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Текст записи',
              fillColor: Colors.transparent,
              isDense: true,
            ),
            onChanged: (v) {
              e.text = v;
              _commitEntries();
            },
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String? photoId;
  final bool editable;
  const _Avatar({this.photoId, this.editable = true});

  @override
  Widget build(BuildContext context) {
    const size = 96.0;
    if (photoId == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: NColors.panelLight,
          shape: BoxShape.circle,
        ),
        child: Icon(
          editable ? Icons.add_a_photo : Icons.person,
          color: NColors.textDim,
          size: 32,
        ),
      );
    }
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: EncryptedImage(attachmentId: photoId!),
      ),
    );
  }
}
