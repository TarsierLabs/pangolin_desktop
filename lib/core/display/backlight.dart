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

import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/session/session_controller.dart';

/// Read access to sysfs, injectable for tests.
abstract interface class SysfsReader {
  /// Entry names in [path], or empty if it does not exist.
  List<String> list(String path);

  /// Trimmed file content, or null if unreadable.
  String? read(String path);
}

class RealSysfsReader implements SysfsReader {
  const RealSysfsReader();

  @override
  List<String> list(String path) {
    final Directory dir = Directory(path);
    if (!dir.existsSync()) return const [];
    return dir
        .listSync(followLinks: false)
        .map((e) => e.path.split('/').last)
        .toList();
  }

  @override
  String? read(String path) {
    try {
      return File(path).readAsStringSync().trim();
    } on FileSystemException {
      return null;
    }
  }
}

class Backlight {
  final String name;

  /// `firmware`, `platform` or `raw`.
  final String type;
  final int maxBrightness;
  final int brightness;

  const Backlight({
    required this.name,
    required this.type,
    required this.maxBrightness,
    required this.brightness,
  });

  double get fraction => maxBrightness <= 0 ? 0 : brightness / maxBrightness;
}

const String backlightRoot = '/sys/class/backlight';
const Map<String, int> _typePriority = {'firmware': 0, 'platform': 1, 'raw': 2};

/// Picks the panel backlight the way systemd-backlight and GNOME do:
/// firmware (ACPI) over platform over raw (GPU driver), then by name.
Backlight? findBacklight(SysfsReader fs, {String root = backlightRoot}) {
  final List<Backlight> found = [];
  for (final String name in fs.list(root)) {
    final int? max = int.tryParse(fs.read('$root/$name/max_brightness') ?? '');
    if (max == null || max <= 0) continue;
    final int current = int.tryParse(
          fs.read('$root/$name/actual_brightness') ??
              fs.read('$root/$name/brightness') ??
              '',
        ) ??
        0;
    found.add(
      Backlight(
        name: name,
        type: fs.read('$root/$name/type') ?? 'raw',
        maxBrightness: max,
        brightness: current,
      ),
    );
  }
  if (found.isEmpty) return null;
  found.sort((a, b) {
    final int byType =
        (_typePriority[a.type] ?? 3).compareTo(_typePriority[b.type] ?? 3);
    return byType != 0 ? byType : a.name.compareTo(b.name);
  });
  return found.first;
}

/// Raw value for [fraction], never 0 so the panel cannot be turned fully
/// black from a slider.
int brightnessValueFor(double fraction, int maxBrightness) =>
    max(1, (fraction.clamp(0.0, 1.0) * maxBrightness).round());

/// Panel brightness: reads sysfs, writes through logind
/// `Session.SetBrightness`, which lets the session owner change it
/// without root or udev rules.
class BacklightControl {
  final SysfsReader _fs;
  final LogindTransport _logind;
  final String _root;

  BacklightControl(this._logind, {SysfsReader fs = const RealSysfsReader(), String root = backlightRoot})
      : _fs = fs,
        _root = root;

  Backlight? read() => findBacklight(_fs, root: _root);

  Future<void> setFraction(Backlight backlight, double fraction) =>
      _logind.callOwnSession('SetBrightness', [
        const DBusString('backlight'),
        DBusString(backlight.name),
        DBusUint32(brightnessValueFor(fraction, backlight.maxBrightness)),
      ]);
}
