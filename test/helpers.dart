import 'dart:io';

import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

/// Low iteration count keeps tests fast; production uses 210 000.
const testIterations = 1000;

Future<Directory> tempDir() => Directory.systemTemp.createTemp('notty_test_');

Future<(VaultStore, Vault)> newVault({DateTime Function()? clock}) async {
  final dir = await tempDir();
  final store = VaultStore(Directory('${dir.path}/vault'));
  final key = await store.create('master', iterations: testIterations);
  final vault = await Vault.open(store, key, clock: clock);
  return (store, vault);
}

/// Re-open from disk, as after an app restart.
Future<Vault> reopen(VaultStore store, {String password = 'master'}) async {
  final key = await store.unlock(password);
  return Vault.open(store, key);
}
