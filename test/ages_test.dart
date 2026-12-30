import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/photo_look.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/trash_rules.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/age_check.dart';
import 'package:notty/services/age_net.dart';
import 'package:notty/services/background_work.dart';

import 'age_fakes.dart';
import 'fakes.dart';
import 'helpers.dart';

AgeMark sure(Age a) => AgeMark(a, AgeBy.sure, full: true);

Future<void> show(Vault v, Set<Age> s) => v.saveSettings(
  v.settings.copyWith(
    views: {
      ...v.settings.views,
      Vault.agesKey: [for (final a in s) a.name],
    },
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the rules', () {
    PhotoSigns photo(double nsfw, [Map<int, double> body = const {}]) =>
        PhotoSigns(nsfw, [
          for (var i = 0; i < PhotoSigns.kinds; i++) body[i] ?? 0,
        ]);

    test('a drawing', () {
      const calm = [0.9, 0.1, 0.0];
      AgeGuess of(AgeSigns s, [List<double> r = calm]) => ageOf(s, rating: r);
      expect(of(const AgeSigns()), (age: Age.ordinary, sure: true));
      expect(of(const AgeSigns(light: 0.6)).age, Age.teen);
      expect(of(const AgeSigns(net: 0.7)).age, Age.teen);
      expect(of(const AgeSigns(explicit: 0.6)).age, Age.adult);
      // Bound in clothes, and meant so.
      expect(of(const AgeSigns(bound: 0.5, questionable: 0.3)).age, Age.adult);
      // Covered over on a drawing: there was a reason.
      expect(
        of(const AgeSigns(covered: 0.5, questionable: 0.3)).age,
        Age.adult,
      );
      // Nothing else about it: a face, maybe. Asked.
      expect(of(const AgeSigns(covered: 0.5)), (
        age: Age.ordinary,
        sure: false,
      ));
      // The other network says otherwise: the user is asked.
      expect(of(const AgeSigns(), const [0.3, 0.3, 0.4]).sure, isFalse);
      expect(of(const AgeSigns(tied: 0.4)).sure, isFalse);
    });

    test('a photograph', () {
      expect(ageOf(const AgeSigns(), photo: photo(0.1)), (
        age: Age.ordinary,
        sure: true,
      ));
      expect(ageOf(const AgeSigns(), photo: photo(0.9)).age, Age.teen);
      expect(ageOf(const AgeSigns(), photo: photo(0.7)).sure, isFalse);
      expect(
        ageOf(const AgeSigns(), photo: photo(0.6, {4: 0.6})).age,
        Age.adult,
      );
      // A face, a child or a number covered on a plain photograph.
      expect(ageOf(const AgeSigns(covered: 0.9), photo: photo(0.05)), (
        age: Age.ordinary,
        sure: true,
      ));
      // A body covered: the rest of it tells.
      expect(
        ageOf(const AgeSigns(covered: 0.9), photo: photo(0.5)).sure,
        isFalse,
      );
      expect(
        ageOf(
          const AgeSigns(covered: 0.9, light: 0.6),
          photo: photo(0.05),
        ).sure,
        isFalse,
      );
    });

    test('latex, and two looks that do not agree, are asked about', () {
      expect(ageOf(const AgeSigns(gloss: 0.4)).sure, isFalse);
      expect(
        stricter((age: Age.teen, sure: true), (age: Age.ordinary, sure: false)),
        (age: Age.teen, sure: false),
      );
    });

    test('a covered face is not 18+ by parts either', () {
      const o = (age: Age.ordinary, sure: true);
      const face = AgeSigns(covered: 0.9);
      const body = AgeSigns(covered: 0.9, questionable: 0.5);
      AgeGuess of(AgeSigns s, {required bool drawing}) =>
          withParts(o, List.filled(3, ageOfPart(s, drawing: drawing)));
      expect(of(face, drawing: false), o);
      expect(of(face, drawing: true).sure, isFalse);
      expect(of(body, drawing: false).sure, isFalse);
      expect(of(body, drawing: true).age, Age.adult);
    });

    test('parts, frames and pages', () {
      const o = (age: Age.ordinary, sure: true);
      const x = (age: Age.adult, sure: true);
      const l = (age: Age.teen, sure: true);
      expect(withParts(o, [o, o, x]), (age: Age.ordinary, sure: false));
      expect(withParts(o, [o, x, x]).age, Age.adult);
      expect(withParts(l, [o, o]), l);
      expect(ofMany([...List.filled(11, o), x]).sure, isFalse);
      expect(ofMany([...List.filled(10, o), x, x]), x);
      expect(ofMany([...List.filled(10, o), l, l]).age, Age.teen);
      expect(ofMany(List.filled(12, o)), o);
    });
  });

  group('what is shown', () {
    late Vault v;
    late Directory dir;
    var made = 0;
    setUp(() async {
      (_, v) = await newVault();
      dir = await tempDir();
    });
    Future<Attachment> file(
      Node n, [
      AttachmentKind kind = AttachmentKind.image,
    ]) async {
      final f = File('${dir.path}/${made++}.bin')..writeAsBytesSync([made, 2]);
      return v.addFileAttachment(n, f, kind: kind, name: 'f$made');
    }

    test('nothing is left out while all three are on', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      await file(n);
      expect(v.ages.files, isEmpty);
      expect(v.isAgeOut(n), isFalse);
    });

    test('a file by its mark, not looked at or in doubt: 18+', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final a = await file(n), b = await file(n), c = await file(n);
      final d = await file(n), pdf = await file(n, AttachmentKind.file);
      v.media.ages.addAll({
        a.id: sure(Age.ordinary),
        b.id: sure(Age.teen),
        c.id: const AgeMark(Age.ordinary, AgeBy.unsure),
      });
      await v.saveMedia();
      await show(v, {Age.ordinary});
      expect(v.ages.files, {b.id, c.id, d.id});
      expect(v.ages.files, isNot(contains(pdf.id)));
      expect(v.hiddenMedia, containsAll([b.id, c.id, d.id]));
      await show(v, {Age.teen});
      expect(v.ages.files, {a.id, c.id, d.id, pdf.id});
      await show(v, {Age.ordinary, Age.teen});
      expect(v.ages.files, {c.id, d.id});
      // The note itself stays: something of it is seen.
      expect(v.isAgeOut(v.get(n.id)!), isFalse);
    });

    test('a note goes when all in it goes, a folder likewise', () async {
      final f = await v.createFolder(null, 'Полка');
      final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
      final a = await file(n);
      final plain = await v.createNode(NodeType.note, null, title: 'Слова');
      await show(v, {Age.ordinary});
      // Not looked at yet: the pictures go, the note does not.
      expect(v.ages.files, {a.id});
      expect(v.isAgeOut(v.get(n.id)!), isFalse);
      v.media.ages[a.id] = sure(Age.adult);
      await v.saveMedia();
      expect(v.isAgeOut(v.get(n.id)!), isTrue);
      expect(v.isAgeOut(v.get(f.id)!), isTrue);
      expect(v.isAgeOut(v.get(plain.id)!), isFalse);
      expect(v.children(null).map((x) => x.id), [plain.id]);
      expect(v.search('Кит'), isEmpty);
      expect(v.agesHideIn([f.id]), isTrue);
      expect(v.agesHideIn([plain.id]), isFalse);
      // For work with the notes themselves they are all there.
      expect(v.everyNote.map((x) => x.id), contains(n.id));
    });

    test(
      'the mark of a folder goes for all in it, a nearer one wins',
      () async {
        final f = await v.createFolder(null, 'Полка');
        final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
        final m = await v.createNode(NodeType.note, f.id, title: 'Лис');
        final a = await file(n), b = await file(n), c = await file(m);
        v.media.ages[a.id] = sure(Age.ordinary);
        await v.setAgeOfNotes([f.id], Age.adult);
        await v.setAge([b.id], Age.ordinary);
        await v.setAgeOfNotes([m.id], Age.ordinary);
        await show(v, {Age.ordinary});
        expect(v.ages.files, {a.id});
        expect(v.ages.files, isNot(contains(c.id)));
        await v.setAgeOfNotes([f.id], null);
        expect(v.ages.files, isEmpty);
      },
    );

    test('own marks are kept and go along with a move and a copy', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final m = await v.createNode(NodeType.note, null, title: 'Лис');
      final a = await file(n);
      await v.setAge([a.id], Age.teen);
      await v.setAgeOfNotes([n.id], Age.adult);
      v.media.copyAge(a.id, 'copy');
      final back = MediaLibrary.fromJson(v.media.toJson());
      expect(back.ages[a.id]!.by, AgeBy.own);
      expect(back.ages['copy']!.age, Age.teen);
      expect(back.ageNotes[n.id], Age.adult);
      expect(m.id, isNot(n.id));
    });

    test('the trash shows and empties only what is seen', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final a = await file(n), b = await file(n);
      v.media.ages.addAll({a.id: sure(Age.ordinary), b.id: sure(Age.adult)});
      await v.trashAttachments([(v.get(n.id)!, a), (v.get(n.id)!, b)]);
      expect(trashOf(v), hasLength(2));
      await show(v, {Age.ordinary});
      expect(trashOf(v).single.media!.attachment.id, a.id);
      await v.purgeTrashed(trashOf(v));
      await show(v, {...Age.values});
      expect(trashOf(v).single.media!.attachment.id, b.id);
    });
  });

  group('the check', () {
    late Vault v;
    late FakeServices s;
    late Directory dir;
    late ColourNet net;
    setUp(() async {
      (_, v) = await newVault();
      dir = await tempDir();
      s = FakeServices(dir);
      net = await useColourNet();
      BackgroundWork.instance.tasks.clear();
    });
    tearDown(dropColourNet);

    Future<Attachment> picture(Node n, int colour, {int side = 300}) async {
      final f = File('${dir.path}/${n.attachments.length}_$colour.png');
      await writeImage(f.path, colour, width: side, height: side);
      return v.addFileAttachment(n, f, kind: AttachmentKind.image);
    }

    test('marks by what is seen, once', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final o = await picture(n, ColourNet.ordinary);
      final t = await picture(n, ColourNet.teen);
      final x = await picture(n, ColourNet.adult);
      final q = await picture(n, ColourNet.doubt);
      final tiny = await picture(n, ColourNet.ordinary, side: 60);
      final mine = await picture(n, 0xfefefe);
      await v.setAge([mine.id], Age.adult);
      final c = AgeCheck.of(v);
      expect(c.left().first, 5);
      await c.run(s, now: true);
      Age age(Attachment a) => v.media.ages[a.id]!.age;
      expect(age(o), Age.ordinary);
      expect(v.media.ages[o.id]!.by, AgeBy.sure);
      expect(v.media.ages[o.id]!.full, isTrue);
      expect(age(t), Age.teen);
      expect(age(x), Age.adult);
      expect(c.unsure().map((e) => e.$2.id).toSet(), {q.id, tiny.id});
      expect(age(mine), Age.adult);
      expect(c.left(), (first: 0, parts: 0));
      // Nothing is asked of the networks again.
      final looks = net.looks;
      await c.run(s, now: true);
      expect(net.looks, looks);
      // Nor after the user has said it.
      await v.setAge([q.id], Age.teen);
      await c.run(s, now: true);
      expect(net.looks, looks);
      expect(v.media.ages[q.id]!.by, AgeBy.own);
      expect(c.unsure().map((e) => e.$2.id), [tiny.id]);
      // Only when told to.
      await c.run(s, only: {q.id}, again: true, now: true);
      expect(net.looks, greaterThan(looks));
      expect(v.media.ages[q.id]!.by, AgeBy.unsure);
    });

    test('only what is chosen, folders with all in them', () async {
      final f = await v.createFolder(null, 'Полка');
      final deep = await v.createFolder(f.id, 'Ещё');
      final n = await v.createNode(NodeType.note, deep.id, title: 'Кит');
      final m = await v.createNode(NodeType.note, null, title: 'Лис');
      final a = await picture(n, ColourNet.adult);
      final own = await picture(n, ColourNet.adult, side: 320);
      final other = await picture(m, ColourNet.teen);
      await v.setAge([own.id], Age.ordinary);
      final c = AgeCheck.of(v);
      expect(c.inside([f]).fresh, {a.id});
      expect(c.inside([m]).fresh, {other.id});
      await c.run(s, only: c.inside([f]).fresh, chosen: true, now: true);
      expect(v.media.ages[a.id]!.age, Age.adult);
      expect(v.media.ages[own.id]!.by, AgeBy.own);
      expect(v.media.ages[other.id], isNull);
      expect(c.inside([f]).fresh, isEmpty);
      expect(c.inside([f]).known, {a.id});
    });

    test('the same picture elsewhere takes the mark', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final m = await v.createNode(NodeType.note, null, title: 'Лис');
      final a = await picture(n, ColourNet.ordinary);
      await AgeCheck.of(v).run(s, now: true);
      await v.setAge([a.id], Age.teen);
      final looks = net.looks;
      final f = File('${dir.path}/again.png');
      await v.exportAttachment(a.id, f);
      final b = await v.addFileAttachment(m, f, kind: AttachmentKind.image);
      await AgeCheck.of(v).run(s, now: true);
      expect(v.media.ages[b.id]!.age, Age.teen);
      expect(net.looks, looks);
    });

    test('new ones only, and not when switched off', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final a = await picture(n, ColourNet.ordinary);
      final c = AgeCheck.of(v);
      await c.lookAtNew(s, DateTime.now().add(const Duration(days: 1)));
      expect(v.media.ages[a.id], isNull);
      await v.saveSettings(
        v.settings.copyWith(views: {AgeCheck.newKey: false}),
      );
      await c.lookAtNew(s, DateTime(2020));
      expect(v.media.ages[a.id], isNull);
      await v.saveSettings(v.settings.copyWith(views: {AgeCheck.newKey: true}));
      await c.lookAtNew(s, DateTime(2020));
      expect(v.media.ages[a.id], isNotNull);
    });

    test('a folder with a password is not looked into', () async {
      final f = await v.createFolder(null, 'Своё');
      final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
      final a = await picture(n, ColourNet.ordinary);
      await v.setFolderPassword(f.id, 'abcd');
      v.unlockedFolders.clear();
      await AgeCheck.of(v).run(s, now: true);
      expect(v.media.ages[a.id], isNull);
    });

    test('what waits for the night does not hold up the rest', () async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final a = await picture(n, ColourNet.ordinary);
      final work = BackgroundWork.instance;
      work.clock = () => DateTime(2026, 12, 29, 14);
      addTearDown(() => work.clock = DateTime.now);
      s.charger = false;
      final c = AgeCheck.of(v);
      final going = c.run(s, night: true);
      while (!(c.task?.waiting ?? false)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(v.media.ages[a.id], isNull);
      final other = work.start(s, 'Другое');
      await work.turn(other).timeout(const Duration(seconds: 5));
      work.finish(other);
      work.stop(c.task!);
      await going;
      expect(v.media.ages[a.id], isNull);
    });
  });

  test('a strip is cut along, a sheet into six', () {
    expect(agePieces(const Box(0, 0, 300, 400)), hasLength(6));
    final l = agePieces(const Box(0, 0, 300, 3000));
    expect(l.length, greaterThan(6));
    expect(l.first.t, 0);
    expect(l.last.b, closeTo(3000, 0.01));
  });
}
