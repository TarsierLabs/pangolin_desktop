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

/// The shell's appearance (and its privacy choices) as other processes
/// (Tarsier Settings) see them, through the typed properties of
/// `io.tarsier.Shell`. The shell owns the
/// preferences; Settings never writes them itself, because preference
/// writes are not visible across processes.
class Appearance {
  final bool darkMode;

  /// One of [accentColorNames].
  final String accentColor;

  /// The wallpaper picker may use online sources (off by default).
  final bool onlineWallpapers;

  /// The output edge the taskbar is on: one of [taskbarPositionNames].
  final String taskbarPosition;

  /// The taskbar hides until the pointer touches its edge.
  final bool taskbarAutoHide;

  const Appearance({
    required this.darkMode,
    required this.accentColor,
    this.onlineWallpapers = false,
    this.taskbarPosition = 'bottom',
    this.taskbarAutoHide = false,
  });

  Appearance copyWith({
    bool? darkMode,
    String? accentColor,
    bool? onlineWallpapers,
    String? taskbarPosition,
    bool? taskbarAutoHide,
  }) =>
      Appearance(
        darkMode: darkMode ?? this.darkMode,
        accentColor: accentColor ?? this.accentColor,
        onlineWallpapers: onlineWallpapers ?? this.onlineWallpapers,
        taskbarPosition: taskbarPosition ?? this.taskbarPosition,
        taskbarAutoHide: taskbarAutoHide ?? this.taskbarAutoHide,
      );

  @override
  bool operator ==(Object other) =>
      other is Appearance &&
      other.darkMode == darkMode &&
      other.accentColor == accentColor &&
      other.onlineWallpapers == onlineWallpapers &&
      other.taskbarPosition == taskbarPosition &&
      other.taskbarAutoHide == taskbarAutoHide;

  @override
  int get hashCode => Object.hash(darkMode, accentColor, onlineWallpapers, taskbarPosition, taskbarAutoHide);
}

/// The accent colors the shell accepts, in display order. Same names as
/// dahlia_shared's `BuiltinColor` (a test keeps them in step).
const List<String> accentColorNames = [
  'red',
  'orange',
  'yellow',
  'green',
  'teal',
  'blue',
  'purple',
  'cyan',
  'grey',
];

/// The taskbar positions the shell accepts (TaskbarPosition names).
const List<String> taskbarPositionNames = ['bottom', 'top', 'left', 'right'];

const String appearanceBusName = 'io.tarsier.Shell';
const String appearancePath = '/io/tarsier/Shell';
const String appearanceInterface = 'io.tarsier.Shell';
const String darkModeProperty = 'DarkMode';
const String accentColorProperty = 'AccentColor';
const String onlineWallpapersProperty = 'OnlineWallpapers';
const String taskbarPositionProperty = 'TaskbarPosition';
const String taskbarAutoHideProperty = 'TaskbarAutoHide';

/// Client of the shell's appearance properties.
class ShellAppearanceClient {
  final BusObject _object;

  ShellAppearanceClient(Bus sessionBus)
      : _object = sessionBus.object(appearanceBusName, appearancePath);

  /// Fires when the shell changes appearance (from any source).
  Stream<void> get changed => _object.changed;

  Future<Appearance> read() async {
    final Map<String, DBusValue> p =
        await _object.getAllProperties(appearanceInterface);
    final DBusValue? dark = p[darkModeProperty];
    final DBusValue? accent = p[accentColorProperty];
    final DBusValue? online = p[onlineWallpapersProperty];
    final DBusValue? position = p[taskbarPositionProperty];
    final DBusValue? autoHide = p[taskbarAutoHideProperty];
    return Appearance(
      darkMode: dark is DBusBoolean && dark.value,
      accentColor: accent is DBusString ? accent.value : '',
      onlineWallpapers: online is DBusBoolean && online.value,
      taskbarPosition: position is DBusString && taskbarPositionNames.contains(position.value) ? position.value : 'bottom',
      taskbarAutoHide: autoHide is DBusBoolean && autoHide.value,
    );
  }

  Future<void> setDarkMode(bool value) => _object.setProperty(
        appearanceInterface,
        darkModeProperty,
        DBusBoolean(value),
      );

  Future<void> setAccentColor(String name) {
    if (!accentColorNames.contains(name)) {
      throw ArgumentError.value(name, 'name', 'unknown accent color');
    }
    return _object.setProperty(
      appearanceInterface,
      accentColorProperty,
      DBusString(name),
    );
  }

  Future<void> setOnlineWallpapers(bool value) => _object.setProperty(
        appearanceInterface,
        onlineWallpapersProperty,
        DBusBoolean(value),
      );

  Future<void> setTaskbarPosition(String name) {
    if (!taskbarPositionNames.contains(name)) {
      throw ArgumentError.value(name, 'name', 'unknown taskbar position');
    }
    return _object.setProperty(appearanceInterface, taskbarPositionProperty, DBusString(name));
  }

  Future<void> setTaskbarAutoHide(bool value) =>
      _object.setProperty(appearanceInterface, taskbarAutoHideProperty, DBusBoolean(value));

  /// Opens the shell's wallpaper picker (`ShowWallpaperPicker`).
  Future<void> showWallpaperPicker() =>
      _object.call(appearanceInterface, 'ShowWallpaperPicker');
}
