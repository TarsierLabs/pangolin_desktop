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

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/appearance/desktop_interface.dart';
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:pangolin/core/audio/pipewire.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/display/night_light.dart';
import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/core/firewall/firewalld.dart';
import 'package:pangolin/core/input/input_config.dart';
import 'package:pangolin/core/launcher/show_in.dart';
import 'package:pangolin/core/locale/locale1_client.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/core/storage/disk_encryption.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/core/time/timedate_client.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/settings/settings_sidebar.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

/// The system interfaces Settings talks to besides the shared services.
/// A null member means "not available on this system": the page says so
/// instead of offering controls that cannot work.
class SettingsBackends {
  /// The shell's appearance properties (session bus).
  final ShellAppearanceClient? appearance;
  final TimedateClient? timedate;
  final HostnameClient? hostname;
  final IdleConfigStore? idle;
  final SystemInfoReader? systemInfo;
  final AccountsClient? accounts;
  final MimeAppsStore? mimeApps;
  final OutputManager? outputs;
  final NightLightStore? nightLight;

  /// Devices, volumes and streams (PipeWire: pw-dump and wpctl).
  final PipeWireAudio? sound;

  /// Remembers the sidebar's compact view.
  final SidebarPrefsStore? sidebarPrefs;

  /// Whether the computer has a lid (UPower `LidIsPresent`).
  final Future<bool> Function()? lidPresent;

  /// Icon and cursor themes, fonts, animations (GSettings).
  final InterfaceStore? interface;
  final ThemeCatalog? themes;

  /// System language and formats (systemd-localed).
  final Locale1Client? locale;

  /// Whether the system volumes are encrypted (lsblk).
  final DiskEncryptionReader? diskEncryption;
  final InputConfigStore? input;
  final PackageKitClient? packageKit;
  final FirewalldClient? firewall;

  /// The accessibility keys in GSettings, shared with the app's
  /// AccessibilityScope so a change shows at once.
  final AccessibilityStore? accessibility;

  /// Whether the Orca screen reader is installed.
  final bool screenReaderInstalled;

  /// Restarts the computer through logind (polkit may ask).
  final Future<void> Function()? reboot;

  /// Reads `/proc/self/status` (for this process's uid).
  final TextFileReader? read;

  const SettingsBackends({
    this.appearance,
    this.timedate,
    this.hostname,
    this.idle,
    this.systemInfo,
    this.accounts,
    this.mimeApps,
    this.outputs,
    this.nightLight,
    this.sound,
    this.sidebarPrefs,
    this.lidPresent,
    this.interface,
    this.themes,
    this.locale,
    this.diskEncryption,
    this.input,
    this.packageKit,
    this.firewall,
    this.accessibility,
    this.screenReaderInstalled = false,
    this.reboot,
    this.read,
  });

  static const SettingsBackends none = SettingsBackends();

  factory SettingsBackends.forPlatform() {
    if (kIsWeb || !Platform.isLinux) return none;
    final Bus system = DBusBus.system();
    final Map<String, String> env = Platform.environment;
    final String configDir = p.join(xdg.configHome.path, 'tarsier');
    return SettingsBackends(
      appearance: ShellAppearanceClient(DBusBus.session()),
      timedate: TimedateClient(system, read: readTextFile),
      hostname: HostnameClient(system),
      idle: IdleConfigStore(
        configDir: configDir,
        runner: const SystemProcessRunner(),
        pathEnv: env['PATH'],
      ),
      systemInfo: const SystemInfoReader(),
      accounts: AccountsClient(system),
      mimeApps: MimeAppsStore(
        configHome: xdg.configHome.path,
        configDirs: xdg.configDirs.map((d) => d.path).toList(),
        dataHome: xdg.dataHome.path,
        dataDirs: xdg.dataDirs.map((d) => d.path).toList(),
        desktops: currentDesktops(env['XDG_CURRENT_DESKTOP']),
        read: readTextFile,
      ),
      outputs: OutputManager(
        runner: const SystemProcessRunner(),
        configDir: configDir,
        pathEnv: env['PATH'],
      ),
      nightLight: NightLightStore(
        configDir: configDir,
        runner: const SystemProcessRunner(),
        pathEnv: env['PATH'],
      ),
      sound: PipeWireAudio(pathEnv: env['PATH']),
      sidebarPrefs: SidebarPrefsStore(configDir),
      lidPresent: () => _lidPresent(system),
      interface: GSettingsInterfaceStore(),
      locale: Locale1Client(system, runner: const SystemProcessRunner(), read: readTextFile, pathEnv: env['PATH']),
      diskEncryption: DiskEncryptionReader(runner: const SystemProcessRunner(), pathEnv: env['PATH']),
      themes: ThemeCatalog(
        iconDirs: [
          if (env['HOME'] != null) p.join(env['HOME']!, '.icons'),
          p.join(xdg.dataHome.path, 'icons'),
          for (final Directory d in xdg.dataDirs) p.join(d.path, 'icons'),
        ],
        runner: const SystemProcessRunner(),
        pathEnv: env['PATH'],
      ),
      input: InputConfigStore(
        configDir: configDir,
        runner: const SystemProcessRunner(),
        read: readTextFile,
      ),
      packageKit: PackageKitClient(system, locale: env['LC_ALL'] ?? env['LANG']),
      firewall: FirewalldClient(system),
      accessibility: GSettingsAccessibilityStore(),
      screenReaderInstalled: findExecutable('orca', env['PATH'], const SystemProcessRunner().isExecutable) != null,
      reboot: _reboot,
      read: readTextFile,
    );
  }
}

Future<bool> _lidPresent(Bus system) async {
  if (!await system.hasOwner('org.freedesktop.UPower')) return false;
  final Object? v = (await system
          .object('org.freedesktop.UPower', '/org/freedesktop/UPower')
          .getProperty('org.freedesktop.UPower', 'LidIsPresent'))
      .toNative();
  return v == true;
}

Future<void> _reboot() async {
  final SessionController session = SessionController(DBusLogindTransport());
  try {
    await session.perform(PowerAction.reboot);
  } finally {
    await session.close();
  }
}

/// Makes [SettingsBackends] available to the pages.
class SettingsScope extends InheritedWidget {
  final SettingsBackends backends;

  const SettingsScope({
    required this.backends,
    required super.child,
    super.key,
  });

  static SettingsBackends of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()?.backends ?? SettingsBackends.none;

  @override
  bool updateShouldNotify(SettingsScope oldWidget) => backends != oldWidget.backends;
}
