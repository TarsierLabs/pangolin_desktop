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
import 'dart:io';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/session/screen_locker.dart';
import 'package:pangolin/core/session/session_controller.dart';

export 'package:pangolin/core/session/session_controller.dart'
    show Capability, PowerAction;

class SessionServiceFactory extends ServiceFactory<SessionService> {
  const SessionServiceFactory();

  @override
  SessionService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableSessionService();
    final ScreenLockerProbe locker = ScreenLockerProbe(
      runner: const SystemProcessRunner(),
      pathEnv: Platform.environment['PATH'],
    );
    return LogindSessionService(
      SessionController(DBusLogindTransport()),
      lockerAvailable: locker.isAvailable,
    );
  }

  @override
  SessionService fallback() => UnavailableSessionService();
}

/// Session and power actions for the shell UI.
///
/// The UI should show an action only when [canPerform] (or [canLogout]) is
/// true, so there are no buttons that silently do nothing.
abstract class SessionService extends ListenableService {
  SessionService();

  static SessionService get current {
    return ServiceManager.getService<SessionService>()!;
  }

  bool canPerform(PowerAction action);
  bool get canLogout;

  /// Whether a screen locker is running, so that [lock] really locks.
  bool get canLock;

  /// Re-checks [canLock] (the idle service may have started or stopped).
  Future<void> refreshLock();

  /// Throws if logind refuses (permission denied, inhibited, …).
  Future<void> perform(PowerAction action);
  Future<void> logout();

  /// Asks logind to lock the session; the locker answers its signal.
  /// Throws [StateError] when no locker is running.
  Future<void> lock();
}

class LogindSessionService extends SessionService {
  final SessionController _controller;
  final Future<bool> Function() _lockerAvailable;
  Map<PowerAction, Capability> _capabilities = const {};
  bool _canLock = false;

  LogindSessionService(
    this._controller, {
    Future<bool> Function()? lockerAvailable,
  }) : _lockerAvailable = lockerAvailable ?? _noLocker;

  static Future<bool> _noLocker() async => false;

  @override
  Future<void> start() async {
    _capabilities = await _controller.queryCapabilities();
    if (_capabilities.values.every((c) => c == Capability.unknown)) {
      // logind is not reachable: let ServiceManager use the fallback.
      throw StateError('systemd-logind is not reachable on the system bus');
    }
    logger.info('logind capabilities: $_capabilities');
    await refreshLock();
  }

  @override
  bool get canLock => _canLock;

  @override
  Future<void> refreshLock() async {
    bool available;
    try {
      available = await _lockerAvailable();
    } catch (e) {
      available = false;
    }
    if (available != _canLock) {
      _canLock = available;
      notifyListeners();
    }
  }

  @override
  Future<void> lock() async {
    await refreshLock();
    if (!_canLock) {
      throw StateError('No screen locker is running (tarsier-idle.service)');
    }
    logger.info('Requesting session lock from logind');
    await _controller.lock();
  }

  @override
  Future<void> stop() => _controller.close();

  @override
  bool canPerform(PowerAction action) =>
      _capabilities[action]?.isOffered ?? false;

  @override
  bool get canLogout => true;

  @override
  Future<void> perform(PowerAction action) {
    logger.info('Requesting ${action.name} from logind');
    return _controller.perform(action);
  }

  @override
  Future<void> logout() {
    logger.info('Requesting session termination from logind');
    return _controller.logout();
  }
}

/// Used where logind does not exist (web, non-Linux development hosts,
/// containers without a system bus). Offers nothing.
class UnavailableSessionService extends SessionService {
  @override
  void start() {}

  @override
  void stop() {}

  @override
  bool canPerform(PowerAction action) => false;

  @override
  bool get canLogout => false;

  @override
  bool get canLock => false;

  @override
  Future<void> refreshLock() async {}

  @override
  Future<void> lock() =>
      Future.error(UnsupportedError('Locking is not available'));

  @override
  Future<void> perform(PowerAction action) =>
      Future.error(UnsupportedError('Power actions are not available'));

  @override
  Future<void> logout() =>
      Future.error(UnsupportedError('Logging out is not available'));
}
