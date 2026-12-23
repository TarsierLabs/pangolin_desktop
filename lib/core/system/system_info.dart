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

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

/// Reads a whole text file; null if it does not exist or is unreadable.
typedef TextFileReader = Future<String?> Function(String path);

Future<String?> readTextFile(String path) async {
  try {
    return await File(path).readAsString();
  } on FileSystemException {
    return null;
  }
}

/// `os-release(5)`: `KEY=value` lines, values optionally quoted with
/// shell-style escapes. Comments and malformed lines are ignored.
Map<String, String> parseOsRelease(String text) {
  final Map<String, String> result = {};
  final RegExp line = RegExp(r'^([A-Z][A-Z0-9_]*)=(.*)$');
  for (final String raw in text.split('\n')) {
    final RegExpMatch? m = line.firstMatch(raw.trimRight());
    if (m == null) continue;
    String value = m.group(2)!;
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      final bool doubleQuoted = value.startsWith('"');
      value = value.substring(1, value.length - 1);
      if (doubleQuoted) {
        value = value.replaceAllMapped(
          RegExp(r'\\([\\$"`])'),
          (m) => m.group(1)!,
        );
      }
    }
    result[m.group(1)!] = value;
  }
  return result;
}

class CpuInfo {
  final String model;

  /// Logical CPUs (threads).
  final int threads;

  const CpuInfo(this.model, this.threads);
}

/// `/proc/cpuinfo`: x86 has `model name`; ARM has `Model`/`Hardware` or
/// only `CPU part`, so fall back to those.
CpuInfo? parseCpuInfo(String text) {
  String? model;
  String? fallback;
  int threads = 0;
  for (final String raw in text.split('\n')) {
    final int colon = raw.indexOf(':');
    if (colon < 0) continue;
    final String key = raw.substring(0, colon).trim();
    final String value = raw.substring(colon + 1).trim();
    switch (key) {
      case 'processor':
        threads++;
      case 'model name':
        model ??= value;
      case 'Model':
      case 'Hardware':
        fallback ??= value;
    }
  }
  final String? name = model ?? fallback;
  if (name == null && threads == 0) return null;
  return CpuInfo(name ?? 'Unknown processor', threads);
}

/// `MemTotal` of `/proc/meminfo`, in bytes.
int? parseMemTotal(String text) {
  final RegExpMatch? m =
      RegExp(r'^MemTotal:\s+(\d+)\s*kB', multiLine: true).firstMatch(text);
  if (m == null) return null;
  return int.parse(m.group(1)!) * 1024;
}

/// "7.6 GiB" style, binary units as /proc reports them.
String formatBytes(int bytes) {
  const List<String> units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  double value = bytes.toDouble();
  int unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return unit == 0
      ? '$bytes B'
      : '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

/// What the About page shows. Every field comes from the running system;
/// null means the system did not say.
class SystemInfo {
  final String? osName;
  final String? osVersion;
  final String? osUrl;
  final String? kernel;
  final CpuInfo? cpu;
  final int? memoryBytes;

  const SystemInfo({
    this.osName,
    this.osVersion,
    this.osUrl,
    this.kernel,
    this.cpu,
    this.memoryBytes,
  });
}

class SystemInfoReader {
  final TextFileReader read;

  const SystemInfoReader({this.read = readTextFile});

  Future<SystemInfo> load() async {
    // os-release(5): /etc first, /usr/lib as the vendor fallback.
    final String? osText =
        await read('/etc/os-release') ?? await read('/usr/lib/os-release');
    final Map<String, String> os =
        osText == null ? const {} : parseOsRelease(osText);
    final String? cpuText = await read('/proc/cpuinfo');
    final String? memText = await read('/proc/meminfo');
    return SystemInfo(
      osName: os['PRETTY_NAME'] ?? os['NAME'],
      osVersion: os['VERSION'] ?? os['VERSION_ID'],
      osUrl: os['HOME_URL'],
      kernel: (await read('/proc/sys/kernel/osrelease'))?.trim(),
      cpu: cpuText == null ? null : parseCpuInfo(cpuText),
      memoryBytes: memText == null ? null : parseMemTotal(memText),
    );
  }
}

const String hostnameBusName = 'org.freedesktop.hostname1';
const String hostnamePath = '/org/freedesktop/hostname1';
const String hostnameInterface = 'org.freedesktop.hostname1';

class HostInfo {
  /// The kernel hostname in use.
  final String hostname;
  final String staticHostname;
  final String prettyHostname;

  /// `desktop`, `laptop`, `vm`, … (may be empty).
  final String chassis;
  final String? vendor;
  final String? model;

  const HostInfo({
    required this.hostname,
    this.staticHostname = '',
    this.prettyHostname = '',
    this.chassis = '',
    this.vendor,
    this.model,
  });

  /// The name to show: pretty, else static, else transient.
  String get displayName => prettyHostname.isNotEmpty
      ? prettyHostname
      : staticHostname.isNotEmpty
          ? staticHostname
          : hostname;
}

/// RFC 1123 label rules systemd-hostnamed enforces for the static name:
/// 1–64 chars of `[a-z0-9-]` (dots separate labels), no leading or
/// trailing hyphen or dot.
bool isValidStaticHostname(String name) {
  if (name.isEmpty || name.length > 64) return false;
  return RegExp('^[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?'
          r'(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?)*$')
      .hasMatch(name);
}

/// Pretty name → static name the way GNOME does it: lower-case, spaces and
/// other characters become hyphens, runs collapsed, ends trimmed.
String staticHostnameFor(String pretty) {
  final String lowered = pretty.toLowerCase();
  final String replaced = lowered.replaceAll(RegExp('[^a-z0-9]+'), '-');
  String trimmed = replaced.replaceAll(RegExp(r'^-+|-+$'), '');
  if (trimmed.length > 64) {
    trimmed = trimmed.substring(0, 64).replaceAll(RegExp(r'-+$'), '');
  }
  return trimmed;
}

/// systemd-hostnamed. Changing the name needs polkit
/// (`org.freedesktop.hostname1.set-static-hostname`), so calls are
/// interactive and an authentication agent may prompt.
class HostnameClient {
  final BusObject _object;

  HostnameClient(Bus bus)
      : _object = bus.object(hostnameBusName, hostnamePath);

  Stream<void> get changed => _object.changed;

  Future<HostInfo> read() async {
    final Map<String, DBusValue> p =
        await _object.getAllProperties(hostnameInterface);
    String str(String key) {
      final DBusValue? v = p[key];
      return v is DBusString ? v.value : '';
    }

    String? opt(String key) {
      final String v = str(key);
      return v.isEmpty ? null : v;
    }

    return HostInfo(
      hostname: str('Hostname'),
      staticHostname: str('StaticHostname'),
      prettyHostname: str('PrettyHostname'),
      chassis: str('Chassis'),
      vendor: opt('HardwareVendor'),
      model: opt('HardwareModel'),
    );
  }

  /// Sets the pretty name and the static name derived from it.
  /// Throws [ArgumentError] if no valid static name can be derived.
  Future<void> rename(String pretty) async {
    final String trimmed = pretty.trim();
    final String staticName = staticHostnameFor(trimmed);
    if (!isValidStaticHostname(staticName)) {
      throw ArgumentError.value(pretty, 'pretty', 'not usable as a hostname');
    }
    await _object.call(hostnameInterface, 'SetPrettyHostname', [
      DBusString(trimmed),
      const DBusBoolean(true),
    ], true);
    await _object.call(hostnameInterface, 'SetStaticHostname', [
      DBusString(staticName),
      const DBusBoolean(true),
    ], true);
  }
}
