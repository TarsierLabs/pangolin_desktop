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
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/core/time/timedate_client.dart';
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

  const SettingsBackends({
    this.appearance,
    this.timedate,
    this.hostname,
    this.idle,
    this.systemInfo,
  });

  static const SettingsBackends none = SettingsBackends();

  factory SettingsBackends.forPlatform() {
    if (kIsWeb || !Platform.isLinux) return none;
    final Bus system = DBusBus.system();
    return SettingsBackends(
      appearance: ShellAppearanceClient(DBusBus.session()),
      timedate: TimedateClient(system, read: readTextFile),
      hostname: HostnameClient(system),
      idle: IdleConfigStore(
        configDir: p.join(xdg.configHome.path, 'tarsier'),
        runner: const SystemProcessRunner(),
        pathEnv: Platform.environment['PATH'],
      ),
      systemInfo: const SystemInfoReader(),
    );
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
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()?.backends ??
      SettingsBackends.none;

  @override
  bool updateShouldNotify(SettingsScope oldWidget) =>
      backends != oldWidget.backends;
}
