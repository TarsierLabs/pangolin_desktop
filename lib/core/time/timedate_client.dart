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
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/system/system_info.dart' show TextFileReader;

const String timedateBusName = 'org.freedesktop.timedate1';
const String timedatePath = '/org/freedesktop/timedate1';
const String timedateInterface = 'org.freedesktop.timedate1';

class TimeSettings {
  /// IANA zone, e.g. `Europe/Berlin`; empty if unset.
  final String timezone;

  /// An NTP service (systemd-timesyncd, chrony, …) is installed.
  final bool canNtp;
  final bool ntp;
  final bool synchronized;

  /// The RTC keeps local time (dual boot with Windows).
  final bool localRtc;

  const TimeSettings({
    required this.timezone,
    required this.canNtp,
    required this.ntp,
    required this.synchronized,
    required this.localRtc,
  });

  /// The clock may be set by hand only while NTP is off.
  bool get canSetTime => !ntp;
}

/// Zones from `zone1970.tab` (column 3), sorted; the tzdata fallback when
/// timedated has no `ListTimezones` (systemd < 239).
List<String> parseZoneTab(String text) {
  final Set<String> zones = {};
  for (final String line in text.split('\n')) {
    if (line.startsWith('#') || line.trim().isEmpty) continue;
    final List<String> cols = line.split('\t');
    if (cols.length >= 3 && cols[2].isNotEmpty) zones.add(cols[2].trim());
  }
  return zones.toList()..sort();
}

/// systemd-timedated. All writes are interactive: polkit decides
/// (`org.freedesktop.timedate1.*`) and may ask the user to authenticate.
class TimedateClient {
  final BusObject _object;
  final TextFileReader _read;

  TimedateClient(Bus bus, {required TextFileReader read})
      : _object = bus.object(timedateBusName, timedatePath),
        _read = read;

  Stream<void> get changed => _object.changed;

  Future<TimeSettings> read() async {
    final Map<String, DBusValue> p =
        await _object.getAllProperties(timedateInterface);
    bool flag(String key) {
      final DBusValue? v = p[key];
      return v is DBusBoolean && v.value;
    }

    final DBusValue? tz = p['Timezone'];
    return TimeSettings(
      timezone: tz is DBusString ? tz.value : '',
      canNtp: flag('CanNTP'),
      ntp: flag('NTP'),
      synchronized: flag('NTPSynchronized'),
      localRtc: flag('LocalRTC'),
    );
  }

  Future<List<String>> listTimezones() async {
    try {
      final List<DBusValue> reply =
          await _object.call(timedateInterface, 'ListTimezones');
      if (reply.isNotEmpty && reply.first is DBusArray) {
        return reply.first.asStringArray().toList()..sort();
      }
    } on DBusMethodResponseException {
      // Older systemd: fall through to tzdata.
    }
    final String? tab = await _read('/usr/share/zoneinfo/zone1970.tab') ??
        await _read('/usr/share/zoneinfo/zone.tab');
    return tab == null ? const [] : parseZoneTab(tab);
  }

  Future<void> setTimezone(String zone) => _object.call(
        timedateInterface,
        'SetTimezone',
        [DBusString(zone), const DBusBoolean(true)],
        true,
      );

  Future<void> setNtp(bool enabled) => _object.call(
        timedateInterface,
        'SetNTP',
        [DBusBoolean(enabled), const DBusBoolean(true)],
        true,
      );

  /// Sets the system clock (only allowed while NTP is off).
  Future<void> setTime(DateTime time) => _object.call(
        timedateInterface,
        'SetTime',
        [
          DBusInt64(time.toUtc().microsecondsSinceEpoch),
          const DBusBoolean(false), // absolute, not relative
          const DBusBoolean(true),
        ],
        true,
      );
}
