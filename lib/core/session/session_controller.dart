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

import 'package:dbus/dbus.dart';

/// System power actions owned by systemd-logind.
enum PowerAction {
  powerOff('PowerOff', 'CanPowerOff'),
  reboot('Reboot', 'CanReboot'),
  suspend('Suspend', 'CanSuspend'),
  hibernate('Hibernate', 'CanHibernate');

  /// `org.freedesktop.login1.Manager` method that performs the action.
  final String method;

  /// Method that reports whether the action is possible.
  final String capabilityMethod;

  const PowerAction(this.method, this.capabilityMethod);
}

/// Answer of logind's `Can*()` methods.
enum Capability {
  /// Allowed without authentication.
  yes,

  /// Allowed after polkit authentication.
  challenge,

  /// Supported, but this user may not do it.
  no,

  /// Not supported on this hardware or configuration (e.g. no swap for
  /// hibernate).
  na,

  /// logind could not be asked.
  unknown;

  static Capability parse(String value) => switch (value) {
        'yes' => Capability.yes,
        'challenge' => Capability.challenge,
        'no' => Capability.no,
        'na' => Capability.na,
        _ => Capability.unknown,
      };

  /// Whether the UI should offer the action. With `challenge`, polkit will
  /// ask for a password when it is triggered.
  bool get isOffered => this == Capability.yes || this == Capability.challenge;
}

/// Transport to logind. The production one is [DBusLogindTransport]; tests
/// pass a fake.
abstract interface class LogindTransport {
  /// Calls a Manager method that takes no arguments and returns one string.
  Future<String> callManagerForString(String method);

  /// Calls a Manager power method with its `interactive` flag.
  Future<void> callManagerInteractive(String method, {required bool interactive});

  /// Calls a method on the caller's own Session object.
  Future<void> callOwnSession(String method, [List<DBusValue> args = const []]);

  Future<void> close();
}

/// Session and power control through `org.freedesktop.login1`.
///
/// Every action goes through logind, so polkit policy, inhibitor locks
/// (e.g. "an update is being installed") and multi-session rules are
/// respected. The shell never needs privileges for this.
class SessionController {
  final LogindTransport _transport;

  SessionController(this._transport);

  /// The underlying transport, shared with e.g. the backlight control.
  LogindTransport get transport => _transport;

  /// Asks logind which power actions this user may perform.
  Future<Map<PowerAction, Capability>> queryCapabilities() async {
    final Map<PowerAction, Capability> result = {};
    for (final PowerAction action in PowerAction.values) {
      try {
        result[action] = Capability.parse(
          await _transport.callManagerForString(action.capabilityMethod),
        );
      } on Exception {
        result[action] = Capability.unknown;
      }
    }
    return result;
  }

  /// Performs [action]. `interactive: true` lets polkit prompt for
  /// authentication. Throws the transport's exception on failure (e.g.
  /// `org.freedesktop.DBus.Error.AccessDenied`, or an inhibitor blocking it).
  Future<void> perform(PowerAction action) =>
      _transport.callManagerInteractive(action.method, interactive: true);

  /// Asks the session's screen locker to lock (emits `Session.Lock`).
  /// Nothing locks the screen unless a locker listens for the signal.
  Future<void> lock() => _transport.callOwnSession('Lock');

  /// Ends the current session (`Session.Terminate`), which signs the user
  /// out and closes their applications.
  Future<void> logout() => _transport.callOwnSession('Terminate');

  Future<void> close() => _transport.close();
}

/// [LogindTransport] over the D-Bus system bus.
class DBusLogindTransport implements LogindTransport {
  static const String _name = 'org.freedesktop.login1';
  static const String _managerInterface = 'org.freedesktop.login1.Manager';
  static const String _sessionInterface = 'org.freedesktop.login1.Session';

  final DBusClient _client;
  final bool _ownsClient;
  late final DBusRemoteObject _manager = DBusRemoteObject(
    _client,
    name: _name,
    path: DBusObjectPath('/org/freedesktop/login1'),
  );

  /// `session/auto` resolves to the caller's session or, when the caller
  /// (e.g. a systemd user service) is not in one, the user's graphical
  /// session.
  late final DBusRemoteObject _session = DBusRemoteObject(
    _client,
    name: _name,
    path: DBusObjectPath('/org/freedesktop/login1/session/auto'),
  );

  DBusLogindTransport([DBusClient? client])
      : _client = client ?? DBusClient.system(),
        _ownsClient = client == null;

  @override
  Future<String> callManagerForString(String method) async {
    final DBusMethodSuccessResponse response = await _manager.callMethod(
      _managerInterface,
      method,
      const [],
      replySignature: DBusSignature.string,
    );
    return response.values.first.asString();
  }

  @override
  Future<void> callManagerInteractive(
    String method, {
    required bool interactive,
  }) async {
    await _manager.callMethod(
      _managerInterface,
      method,
      [DBusBoolean(interactive)],
      replySignature: DBusSignature.empty,
      allowInteractiveAuthorization: interactive,
    );
  }

  @override
  Future<void> callOwnSession(
    String method, [
    List<DBusValue> args = const [],
  ]) async {
    await _session.callMethod(
      _sessionInterface,
      method,
      args,
      replySignature: DBusSignature.empty,
    );
  }

  @override
  Future<void> close() async {
    if (_ownsClient) await _client.close();
  }
}
