import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/crypto.dart';

/// Files of the vault through the phone's own threads (FileCrypt.kt). What
/// it cannot do (no plugin, no memory) is left to [Cipher] itself.
class PhoneCrypt implements FileCrypt {
  static const _phone = MethodChannel('notty/window');
  static int _jobs = 0;

  /// How often a long work says how far it is.
  static const _look = Duration(milliseconds: 100);

  Future<T?> _call<T>(String method, Map<String, Object?> args) async {
    try {
      return await _phone.invokeMethod<T>(method, {
        ...args,
        'key': Uint8List.fromList(args['key'] as List<int>),
      });
    } on PlatformException catch (e) {
      switch (e.code) {
        case 'damaged':
          throw CorruptDataException(e.message ?? 'вложение повреждено');
        case 'stopped':
          throw const FileStoppedException();
      }
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<int?> seal(
    File source,
    File target,
    List<int> key, {
    bool Function(int done, int all)? onPart,
  }) async {
    final job = ++_jobs;
    var asking = false, over = false, stopped = false;
    final all = onPart == null ? 0 : await source.length();
    void look(int done) {
      if (over || stopped || onPart!(done, all)) return;
      stopped = true;
      unawaited(_phone.invokeMethod<void>('cryptStop', {'job': job}));
    }

    final t = onPart == null
        ? null
        : Timer.periodic(_look, (_) async {
            if (asking || over) return;
            asking = true;
            try {
              look(
                await _phone.invokeMethod<int>('cryptDone', {'job': job}) ?? 0,
              );
            } catch (_) {
              // Only the share done is not shown.
            } finally {
              asking = false;
            }
          });
    try {
      final n = await _call<int>('cryptSeal', {
        'path': source.path,
        'out': target.path,
        'key': key,
        'job': job,
      });
      // Asked to stop just as the last piece was written.
      if (n != null && (stopped || !(onPart?.call(n, n) ?? true))) {
        if (await target.exists()) await target.delete();
        throw const FileStoppedException();
      }
      return n;
    } finally {
      over = true;
      t?.cancel();
    }
  }

  @override
  Future<bool> open(File source, File target, List<int> key) async =>
      await _call<bool>('cryptOpen', {
        'path': source.path,
        'out': target.path,
        'key': key,
      }) ??
      false;

  @override
  Future<Uint8List?> bytes(File source, List<int> key) =>
      _call('cryptBytes', {'path': source.path, 'key': key});

  @override
  Future<Uint8List?> chunk(File source, int index, List<int> key) =>
      _call('cryptChunk', {'path': source.path, 'index': index, 'key': key});

  @override
  Future<bool?> same(File plain, File sealed, List<int> key) => _call(
    'cryptSame',
    {'plain': plain.path, 'path': sealed.path, 'key': key},
  );

  @override
  Future<List<Uint8List?>?> many(List<String> paths, List<int> key) async {
    final l = await _call<List<Object?>>('cryptMany', {
      'paths': paths,
      'key': key,
    });
    return l == null || l.length != paths.length
        ? null
        : [for (final b in l) b as Uint8List?];
  }
}
