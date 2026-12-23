/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/session/idle_config.dart';

final Logger _log = Logger('Lid');

/// A held logind inhibitor lock; [release] gives it back.
abstract interface class InhibitorLock {
  Future<void> release();
}

/// What the lid handler needs from the system.
abstract interface class LidPlatform {
  /// Takes logind's `handle-lid-switch` block lock: logind then leaves the
  /// lid to us instead of suspending.
  Future<InhibitorLock> inhibitLidSwitch();

  /// Whether an external display or dock is connected (logind's
  /// `Docked`); logind ignores the lid then, and so do we.
  Future<bool> docked();

  /// Locks the session's screen.
  Future<void> lock();
}

/// Applies the user's [LidCloseAction].
///
/// With [LidCloseAction.suspend] (logind's default) nothing is held and
/// logind acts as usual. Otherwise, while a lid is present, this holds
/// logind's lid inhibitor and on each close locks the screen or does
/// nothing. If the shell exits, the lock is released by the kernel and
/// logind's default applies again: the safe fallback.
class LidHandler {
  final LidPlatform platform;

  LidCloseAction _action = LidCloseAction.suspend;
  bool _lidPresent = false;
  bool? _closed;
  InhibitorLock? _lock;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  LidHandler(this.platform);

  LidCloseAction get action => _action;
  bool get holdsInhibitor => _lock != null;

  /// Whether the inhibitor should be held for the current state.
  bool get _wantsInhibitor => !_disposed && _lidPresent && _action != LidCloseAction.suspend;

  /// Updates the user's choice (e.g. after idle.conf changed).
  Future<void> setAction(LidCloseAction action) {
    _action = action;
    return _sync();
  }

  /// Updates the lid state from UPower (`LidIsPresent`, `LidIsClosed`).
  Future<void> update({required bool present, required bool closed}) {
    final bool justClosed = present && closed && _closed == false;
    _lidPresent = present;
    _closed = present ? closed : null;
    return _serial(() async {
      await _syncNow();
      if (justClosed && _lock != null) await _onClosed();
    });
  }

  Future<void> _onClosed() async {
    try {
      if (await platform.docked()) return;
    } catch (e) {
      _log.warning('Could not ask logind whether docked', e);
    }
    if (_action == LidCloseAction.lock) {
      try {
        await platform.lock();
      } catch (e) {
        _log.warning('Could not lock on lid close', e);
      }
    }
  }

  Future<void> _sync() => _serial(_syncNow);

  Future<void> _syncNow() async {
    if (_wantsInhibitor && _lock == null) {
      try {
        _lock = await platform.inhibitLidSwitch();
      } catch (e) {
        _log.warning('Could not take the lid inhibitor; logind keeps its default', e);
      }
    } else if (!_wantsInhibitor && _lock != null) {
      final InhibitorLock lock = _lock!;
      _lock = null;
      await lock.release();
    }
  }

  /// Runs [step] after the previous one, so lock and release never race.
  Future<void> _serial(Future<void> Function() step) {
    final Future<void> next = _pending.then((_) => step());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> dispose() {
    _disposed = true;
    return _sync();
  }
}

/// [LidPlatform] over logind on the system bus.
class LogindLidPlatform implements LidPlatform {
  static const String _manager = 'org.freedesktop.login1.Manager';

  final DBusClient client;
  late final DBusRemoteObject _login1 =
      DBusRemoteObject(client, name: 'org.freedesktop.login1', path: DBusObjectPath('/org/freedesktop/login1'));
  late final DBusRemoteObject _session = DBusRemoteObject(
    client,
    name: 'org.freedesktop.login1',
    path: DBusObjectPath('/org/freedesktop/login1/session/auto'),
  );

  LogindLidPlatform(this.client);

  @override
  Future<InhibitorLock> inhibitLidSwitch() async {
    final DBusMethodSuccessResponse r = await _login1.callMethod(
      _manager,
      'Inhibit',
      const [
        DBusString('handle-lid-switch'),
        DBusString('Tarsier'),
        DBusString('Closing the lid does what Settings › Power & Lock says'),
        DBusString('block'),
      ],
      replySignature: DBusSignature('h'),
    );
    return _FdLock(r.values.first as DBusUnixFd);
  }

  @override
  Future<bool> docked() async =>
      (await _login1.getProperty(_manager, 'Docked', signature: DBusSignature.boolean)).asBoolean();

  @override
  Future<void> lock() async {
    await _session.callMethod('org.freedesktop.login1.Session', 'Lock', const [],
        replySignature: DBusSignature.empty);
  }
}

class _FdLock implements InhibitorLock {
  final DBusUnixFd fd;
  _FdLock(this.fd);

  @override
  Future<void> release() async {
    // Closing our copy of the descriptor ends the inhibitor.
    await fd.handle.toFile().close();
  }
}
