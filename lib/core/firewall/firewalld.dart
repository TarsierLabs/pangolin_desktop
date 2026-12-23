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
import 'package:pangolin/core/dbus/bus.dart';

/// Whether the firewall service exists and runs.
enum FirewallService {
  /// firewalld is not installed.
  notInstalled,

  /// Installed, not running.
  stopped,
  running,
}

/// A snapshot of the firewall.
class FirewallState {
  final FirewallService service;

  /// Starts at boot (`systemctl is-enabled firewalld`).
  final bool enabledAtBoot;
  final String defaultZone;
  final List<String> zones;

  /// Zone → network interfaces in it, for zones in use.
  final Map<String, List<String>> activeZones;

  /// Services allowed in [defaultZone] (runtime configuration).
  final List<String> allowedServices;

  /// Every service firewalld knows.
  final List<String> knownServices;

  /// Panic mode: all traffic is dropped.
  final bool panic;

  const FirewallState({
    required this.service,
    this.enabledAtBoot = false,
    this.defaultZone = '',
    this.zones = const [],
    this.activeZones = const {},
    this.allowedServices = const [],
    this.knownServices = const [],
    this.panic = false,
  });

  bool get running => service == FirewallService.running;
}

/// A firewalld zone or service name. Both are file names in
/// `/usr/lib/firewalld/{zones,services}`; anything else is refused before
/// it reaches the bus.
bool isValidFirewallName(String name) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9_+.-]{0,63}$').hasMatch(name);

/// The firewall, through firewalld (system bus) and its systemd unit.
///
/// firewalld and systemd authorize every change with polkit, so Settings
/// needs no privileges. A service change is made in the permanent
/// configuration and in the running one, so it takes effect at once and
/// survives a reload or restart.
class FirewalldClient {
  static const String busName = 'org.fedoraproject.FirewallD1';
  static const String path = '/org/fedoraproject/FirewallD1';
  static const String mainInterface = 'org.fedoraproject.FirewallD1';
  static const String zoneInterface = 'org.fedoraproject.FirewallD1.zone';
  static const String configPath = '/org/fedoraproject/FirewallD1/config';
  static const String configInterface = 'org.fedoraproject.FirewallD1.config';
  static const String configZoneInterface = 'org.fedoraproject.FirewallD1.config.zone';

  static const String unit = 'firewalld.service';
  static const String systemdName = 'org.freedesktop.systemd1';
  static const String systemdPath = '/org/freedesktop/systemd1';
  static const String systemdInterface = 'org.freedesktop.systemd1.Manager';

  final Bus bus;

  FirewalldClient(this.bus);

  BusObject get _fw => bus.object(busName, path);
  BusObject get _systemd => bus.object(systemdName, systemdPath);

  /// firewalld signals that mean the state changed.
  Stream<void> get changed {
    final List<Stream<List<DBusValue>>> streams = [
      for (final String s in ['Reloaded', 'DefaultZoneChanged', 'PanicModeEnabled', 'PanicModeDisabled'])
        _fw.signal(mainInterface, s),
      for (final String s in ['ServiceAdded', 'ServiceRemoved', 'ZoneOfInterfaceChanged']) _fw.signal(zoneInterface, s),
    ];
    final StreamController<void> out = StreamController<void>.broadcast();
    final List<StreamSubscription<List<DBusValue>>> subs = [];
    out
      ..onListen = () {
        for (final Stream<List<DBusValue>> s in streams) {
          subs.add(s.listen((_) => out.add(null), onError: (Object _) {}));
        }
      }
      ..onCancel = () async {
        for (final StreamSubscription<List<DBusValue>> s in subs) {
          await s.cancel();
        }
        subs.clear();
      };
    return out.stream;
  }

  /// The unit file state (`enabled`, `disabled`, …), or null when the
  /// unit does not exist.
  Future<String?> _unitFileState() async {
    try {
      return (await _systemd.call(systemdInterface, 'GetUnitFileState', [const DBusString(unit)])).first.asString();
    } on DBusMethodResponseException catch (e) {
      if (e.errorName == 'org.freedesktop.systemd1.NoSuchUnit' ||
          e.errorName == 'org.freedesktop.DBus.Error.FileNotFound') {
        return null;
      }
      rethrow;
    }
  }

  Future<FirewallState> read() async {
    final String? fileState = await _unitFileState();
    if (fileState == null) return const FirewallState(service: FirewallService.notInstalled);
    final bool enabled = fileState == 'enabled' || fileState == 'enabled-runtime';
    final String state;
    try {
      state = (await _fw.getProperty(mainInterface, 'state')).asString();
    } on DBusMethodResponseException {
      return FirewallState(service: FirewallService.stopped, enabledAtBoot: enabled);
    }
    if (state != 'RUNNING') return FirewallState(service: FirewallService.stopped, enabledAtBoot: enabled);

    Future<List<DBusValue>> fw(String iface, String method, [List<DBusValue> args = const []]) =>
        _fw.call(iface, method, args);
    final String defaultZone = (await fw(mainInterface, 'getDefaultZone')).first.asString();
    final List<String> zones = (await fw(zoneInterface, 'getZones')).first.asStringArray().toList()..sort();
    final Map<String, List<String>> active = {};
    final DBusValue activeValue = (await fw(zoneInterface, 'getActiveZones')).first;
    for (final MapEntry<DBusValue, DBusValue> zone in activeValue.asDict().entries) {
      final Map<DBusValue, DBusValue> info = zone.value.asDict();
      final DBusValue? interfaces = info[const DBusString('interfaces')];
      active[zone.key.asString()] = interfaces == null ? const [] : interfaces.asStringArray().toList();
    }
    final List<String> allowed =
        (await fw(zoneInterface, 'getServices', [DBusString(defaultZone)])).first.asStringArray().toList()..sort();
    final List<String> known = (await fw(mainInterface, 'listServices')).first.asStringArray().toList()..sort();
    final bool panic = (await fw(mainInterface, 'queryPanicMode')).first.asBoolean();
    return FirewallState(
      service: FirewallService.running,
      enabledAtBoot: enabled,
      defaultZone: defaultZone,
      zones: zones,
      activeZones: active,
      allowedServices: allowed,
      knownServices: known,
      panic: panic,
    );
  }

  /// Starts firewalld now and at every boot, or stops and disables it.
  Future<void> setEnabled(bool on) async {
    if (on) {
      await _systemd.call(
        systemdInterface,
        'EnableUnitFiles',
        [
          DBusArray.string([unit]),
          const DBusBoolean(false),
          const DBusBoolean(false)
        ],
        true,
      );
      await _systemd.call(systemdInterface, 'Reload', const [], true);
      await _systemd.call(systemdInterface, 'StartUnit', [const DBusString(unit), const DBusString('replace')], true);
    } else {
      await _systemd.call(systemdInterface, 'StopUnit', [const DBusString(unit), const DBusString('replace')], true);
      await _systemd.call(
        systemdInterface,
        'DisableUnitFiles',
        [
          DBusArray.string([unit]),
          const DBusBoolean(false)
        ],
        true,
      );
      await _systemd.call(systemdInterface, 'Reload', const [], true);
    }
  }

  /// Waits until firewalld answers after a start (it takes a moment).
  Future<FirewallState> waitUntilRunning({Duration timeout = const Duration(seconds: 15)}) async {
    final DateTime end = DateTime.now().add(timeout);
    while (true) {
      final FirewallState s = await read();
      if (s.running || DateTime.now().isAfter(end)) return s;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> setDefaultZone(String zone) async {
    _check(zone);
    await _fw.call(mainInterface, 'setDefaultZone', [DBusString(zone)], true);
  }

  /// Allows or blocks incoming connections for [service] in [zone].
  Future<void> setServiceAllowed(String zone, String service, {required bool allowed}) async {
    _check(zone);
    _check(service);
    final List<DBusValue> found = await _fw.call(configInterface, 'getZoneByName', [DBusString(zone)]);
    final BusObject config = bus.object(busName, found.first.asObjectPath().value);
    await _tolerant(
      () => config.call(configZoneInterface, allowed ? 'addService' : 'removeService', [DBusString(service)], true),
    );
    await _tolerant(
      () => _fw.call(
        zoneInterface,
        allowed ? 'addService' : 'removeService',
        [DBusString(zone), DBusString(service), if (allowed) const DBusInt32(0)],
        true,
      ),
    );
  }

  /// Drops all incoming and outgoing traffic while [on].
  Future<void> setPanic(bool on) async {
    await _tolerant(() => _fw.call(mainInterface, on ? 'enablePanicMode' : 'disablePanicMode', const [], true));
  }

  static void _check(String name) {
    if (!isValidFirewallName(name)) throw ArgumentError.value(name, 'name', 'not a firewalld name');
  }

  /// firewalld reports "already so" as errors; the result is what was
  /// asked, so they are not failures.
  static Future<void> _tolerant(Future<Object?> Function() op) async {
    try {
      await op();
    } on DBusMethodResponseException catch (e) {
      final List<DBusValue> values = e.response.values;
      final String message = values.isNotEmpty ? values.first.toNative().toString() : '';
      const List<String> fine = ['ALREADY_ENABLED', 'NOT_ENABLED', 'ALREADY_SET'];
      if (fine.any(message.startsWith)) return;
      rethrow;
    }
  }
}
