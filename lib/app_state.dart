import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'core/crypto.dart';
import 'data/settings.dart';
import 'data/vault.dart';
import 'data/vault_store.dart';
import 'services/platform_services.dart';

enum LockStatus { loading, needsSetup, locked, unlocked }

/// Owns the vault lifecycle: setup, unlock, auto-lock, biometrics.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  final PlatformServices services;
  final int iterations;
  late VaultStore store;
  Vault? _vault;
  LockStatus status = LockStatus.loading;
  bool biometricsReady = false;
  DateTime? _backgroundSince;
  DateTime Function() clock;

  /// Called right before the vault is closed, so screens can be popped.
  VoidCallback? onLock;

  /// Open editors register here to write unsaved edits before locking.
  final Set<VoidCallback> beforeLock = {};

  AppState(
    this.services, {
    this.iterations = VaultStore.defaultIterations,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  Vault get vault => _vault!;
  bool get isUnlocked => _vault != null;

  Future<void> init({Directory? root}) async {
    final base = root ?? await services.appDir();
    store = VaultStore(Directory('${base.path}/vault'));
    final settings = AppSettings.fromJson(await store.readSettings());
    await services.setSecureScreen(settings.secureScreen);
    if (await store.exists()) {
      biometricsReady =
          settings.biometrics &&
          await services.biometricsAvailable() &&
          await services.readBiometricKey() != null;
      status = LockStatus.locked;
    } else {
      status = LockStatus.needsSetup;
    }
    notifyListeners();
  }

  Future<void> setup(String password) async {
    final key = await store.create(password, iterations: iterations);
    await _open(key);
  }

  /// Throws [WrongPasswordException].
  Future<void> unlock(String password) async {
    final key = await store.unlock(password);
    await _open(key);
  }

  Future<bool> unlockWithBiometrics() async {
    if (!biometricsReady) return false;
    if (!await services.authenticate('Вход в Notty')) return false;
    final key = await services.readBiometricKey();
    if (key == null) return false;
    try {
      await _open(key);
      return true;
    } catch (_) {
      // Key no longer matches (e.g. backup restored): fall back to password.
      await services.clearBiometricKey();
      biometricsReady = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> _open(List<int> key) async {
    final v = await Vault.open(store, key, clock: clock);
    if (v.count == 0 && v.broken.isNotEmpty) {
      throw const WrongPasswordException();
    }
    _vault = v;
    status = LockStatus.unlocked;
    notifyListeners();
  }

  Future<void> lock() async {
    final v = _vault;
    if (v == null) return;
    for (final f in beforeLock.toList()) {
      f();
    }
    onLock?.call();
    await v.flush();
    _vault = null;
    status = LockStatus.locked;
    notifyListeners();
    v.dispose();
    await _cleanTemp();
  }

  Future<void> _cleanTemp() async {
    try {
      final t = await services.tempDir();
      if (await t.exists()) await t.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> updateSettings(AppSettings s) async {
    final old = vault.settings;
    await vault.saveSettings(s);
    if (s.secureScreen != old.secureScreen) {
      await services.setSecureScreen(s.secureScreen);
    }
  }

  /// Turns fingerprint unlock on (needs a successful scan) or off.
  Future<bool> setBiometrics(bool on) async {
    if (on) {
      if (!await services.biometricsAvailable()) return false;
      if (!await services.authenticate('Подтвердите отпечаток')) return false;
      await services.storeBiometricKey(vault.rawKey);
    } else {
      await services.clearBiometricKey();
    }
    biometricsReady = on;
    await updateSettings(vault.settings.copyWith(biometrics: on));
    return true;
  }

  Future<void> changePassword(String oldPassword, String newPassword) async {
    await vault.flush();
    await store.changePassword(oldPassword, newPassword);
  }

  /// Replaces the vault with a backup; the app locks afterwards and the
  /// backup's own master password must be used.
  Future<void> restoreBackup(File backup, String password) async {
    await vault.flush();
    await store.importBackup(backup, password);
    await services.clearBiometricKey();
    biometricsReady = false;
    await lock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundSince ??= clock();
      case AppLifecycleState.resumed:
        final since = _backgroundSince;
        _backgroundSince = null;
        if (since != null) maybeAutoLock(clock().difference(since));
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Locks if the app stayed in background longer than the setting allows.
  void maybeAutoLock(Duration away) {
    final v = _vault;
    if (v == null || services.busy > 0) return;
    final limit = v.settings.autoLockSeconds;
    if (limit < 0) return;
    if (away.inSeconds >= limit) unawaited(lock());
  }
}
