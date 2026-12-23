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
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/services/privacy.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/taskbar_prefs.dart';

export 'package:pangolin/core/appearance/appearance.dart'
    show Appearance, accentColorNames, taskbarPositionNames;

const String shellBusName = 'io.tarsier.Shell';
const String shellInterface = 'io.tarsier.Shell';
const String shellObjectPath = '/io/tarsier/Shell';

/// Public action names → overlay ids. Only these can be triggered over the
/// bus: the interface cannot run commands or reach arbitrary shell state.
const Map<String, String> shellActions = {
  'launcher': 'compactlauncher',
  'search': 'search',
  'overview': 'overview',
  'quicksettings': 'quicksettings',
  'notifications': 'notifications',
  'power': 'power',
  'account': 'account',
};

/// What the bus object asks the shell to do (injectable for tests).
abstract interface class ShellActions {
  Future<void> toggleOverlay(String overlayId);
  Future<void> showOverlay(String overlayId);
  void dismissAll();
  void showWallpaperPicker();

  /// The shell's current appearance (its own preferences).
  Appearance get appearance;
  void setDarkMode(bool value);

  /// [name] is one of [accentColorNames] (checked by the bus object).
  void setAccentColor(String name);

  void setOnlineWallpapers(bool value);

  /// [name] is one of [taskbarPositionNames] (checked by the bus object).
  void setTaskbarPosition(String name);

  void setTaskbarAutoHide(bool value);
}

/// Appearance of [service]; an accent that is not a built-in color (e.g. a
/// hex value set by an older version) is reported as empty.
Appearance appearanceOf(
  CustomizationService service, {
  bool onlineWallpapers = false,
  TaskbarPosition taskbarPosition = TaskbarPosition.bottom,
  bool taskbarAutoHide = false,
}) {
  final ColorResource accent = service.accentColor;
  return Appearance(
    darkMode: service.darkMode,
    onlineWallpapers: onlineWallpapers,
    taskbarPosition: taskbarPosition.name,
    taskbarAutoHide: taskbarAutoHide,
    accentColor: accent.subtype == ColorResourceType.dahlia &&
            accentColorNames.contains(accent.value)
        ? accent.value
        : '',
  );
}

class _ShellServiceActions implements ShellActions {
  const _ShellServiceActions();

  @override
  Appearance get appearance => appearanceOf(
        CustomizationService.current,
        onlineWallpapers: PrivacyService.current.onlineWallpapers,
        taskbarPosition: TaskbarPrefsService.current.position,
        taskbarAutoHide: TaskbarPrefsService.current.autoHide,
      );

  @override
  void setTaskbarPosition(String name) => TaskbarPrefsService.current.position = TaskbarPosition.parse(name);

  @override
  void setTaskbarAutoHide(bool value) => TaskbarPrefsService.current.autoHide = value;

  @override
  void setOnlineWallpapers(bool value) =>
      PrivacyService.current.onlineWallpapers = value;

  @override
  void setDarkMode(bool value) => CustomizationService.current.darkMode = value;

  @override
  void setAccentColor(String name) => CustomizationService.current.accentColor =
      ColorResource(type: ColorResourceType.dahlia, value: name);

  @override
  Future<void> toggleOverlay(String id) => ShellService.current.toggleOverlay(id);

  @override
  Future<void> showOverlay(String id) => ShellService.current.showOverlay(id);

  @override
  void dismissAll() => ShellService.current.dismissEverything();

  @override
  void showWallpaperPicker() {
    ShellService.current.dismissEverything();
    ShellService.current.showWallpaperPicker();
  }
}

/// `io.tarsier.Shell` on the session bus, used by labwc keybinds and menus
/// (via `tarsierctl`). Reachable only by processes of the same user.
class ShellBusObject extends DBusObject {
  final ShellActions actions;

  ShellBusObject(this.actions) : super(DBusObjectPath(shellObjectPath));

  static DBusMethodErrorResponse _unknownAction(String name) =>
      DBusMethodErrorResponse('$shellInterface.Error.UnknownAction', [
        DBusString('Unknown action "$name". Known: ${shellActions.keys.join(', ')}'),
      ]);

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != shellInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'ToggleOverlay':
      case 'ShowOverlay':
        if (call.signature != DBusSignature('s')) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        final String action = call.values.first.asString();
        final String? overlay = shellActions[action];
        if (overlay == null) return _unknownAction(action);
        if (call.name == 'ToggleOverlay') {
          await actions.toggleOverlay(overlay);
        } else {
          await actions.showOverlay(overlay);
        }
        return DBusMethodSuccessResponse();
      case 'DismissAll':
        if (call.values.isNotEmpty) return DBusMethodErrorResponse.invalidArgs();
        actions.dismissAll();
        return DBusMethodSuccessResponse();
      case 'ShowWallpaperPicker':
        if (call.values.isNotEmpty) return DBusMethodErrorResponse.invalidArgs();
        actions.showWallpaperPicker();
        return DBusMethodSuccessResponse();
      case 'ListActions':
        if (call.values.isNotEmpty) return DBusMethodErrorResponse.invalidArgs();
        return DBusMethodSuccessResponse([DBusArray.string(shellActions.keys)]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Map<String, DBusValue> _properties() {
    final Appearance a = actions.appearance;
    return {
      darkModeProperty: DBusBoolean(a.darkMode),
      accentColorProperty: DBusString(a.accentColor),
      onlineWallpapersProperty: DBusBoolean(a.onlineWallpapers),
      taskbarPositionProperty: DBusString(a.taskbarPosition),
      taskbarAutoHideProperty: DBusBoolean(a.taskbarAutoHide),
    };
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != shellInterface) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    final DBusValue? value = _properties()[name];
    if (value == null) return DBusMethodErrorResponse.unknownProperty();
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != shellInterface) return DBusGetAllPropertiesResponse({});
    return DBusGetAllPropertiesResponse(_properties());
  }

  /// The only writable state: five typed values. Anything else is
  /// refused; the change notification is sent by [notifyAppearance] once
  /// the shell has applied it.
  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface != shellInterface) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    switch (name) {
      case darkModeProperty:
        if (value is! DBusBoolean) return DBusMethodErrorResponse.invalidArgs();
        actions.setDarkMode(value.value);
        return DBusMethodSuccessResponse();
      case accentColorProperty:
        if (value is! DBusString || !accentColorNames.contains(value.value)) {
          return DBusMethodErrorResponse.invalidArgs(
            'AccentColor must be one of: ${accentColorNames.join(', ')}',
          );
        }
        actions.setAccentColor(value.value);
        return DBusMethodSuccessResponse();
      case onlineWallpapersProperty:
        if (value is! DBusBoolean) return DBusMethodErrorResponse.invalidArgs();
        actions.setOnlineWallpapers(value.value);
        return DBusMethodSuccessResponse();
      case taskbarPositionProperty:
        if (value is! DBusString || !taskbarPositionNames.contains(value.value)) {
          return DBusMethodErrorResponse.invalidArgs(
            'TaskbarPosition must be one of: ${taskbarPositionNames.join(', ')}',
          );
        }
        actions.setTaskbarPosition(value.value);
        return DBusMethodSuccessResponse();
      case taskbarAutoHideProperty:
        if (value is! DBusBoolean) return DBusMethodErrorResponse.invalidArgs();
        actions.setTaskbarAutoHide(value.value);
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownProperty();
    }
  }

  Appearance? _announced;

  /// Emits PropertiesChanged if the appearance differs from the last one
  /// announced. Called whenever the shell's preferences change.
  Future<void> notifyAppearance() async {
    final Appearance current = actions.appearance;
    final Appearance? previous = _announced;
    _announced = current;
    if (previous == null || previous == current) return;
    await emitPropertiesChanged(shellInterface, changedProperties: {
      if (previous.darkMode != current.darkMode)
        darkModeProperty: DBusBoolean(current.darkMode),
      if (previous.accentColor != current.accentColor)
        accentColorProperty: DBusString(current.accentColor),
      if (previous.onlineWallpapers != current.onlineWallpapers)
        onlineWallpapersProperty: DBusBoolean(current.onlineWallpapers),
      if (previous.taskbarPosition != current.taskbarPosition)
        taskbarPositionProperty: DBusString(current.taskbarPosition),
      if (previous.taskbarAutoHide != current.taskbarAutoHide)
        taskbarAutoHideProperty: DBusBoolean(current.taskbarAutoHide),
    });
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectArgument action() => DBusIntrospectArgument(
          DBusSignature('s'),
          DBusArgumentDirection.in_,
          name: 'action',
        );
    return [
      DBusIntrospectInterface(
        shellInterface,
        methods: [
          DBusIntrospectMethod('ToggleOverlay', args: [action()]),
          DBusIntrospectMethod('ShowOverlay', args: [action()]),
          DBusIntrospectMethod('DismissAll'),
          DBusIntrospectMethod('ShowWallpaperPicker'),
          DBusIntrospectMethod('ListActions', args: [
            DBusIntrospectArgument(
              DBusSignature('as'),
              DBusArgumentDirection.out,
              name: 'actions',
            ),
          ]),
        ],
        properties: [
          DBusIntrospectProperty(darkModeProperty, DBusSignature('b')),
          DBusIntrospectProperty(accentColorProperty, DBusSignature('s')),
          DBusIntrospectProperty(onlineWallpapersProperty, DBusSignature('b')),
          DBusIntrospectProperty(taskbarPositionProperty, DBusSignature('s')),
          DBusIntrospectProperty(taskbarAutoHideProperty, DBusSignature('b')),
        ],
      ),
    ];
  }
}

class ShellDBusServiceFactory extends ServiceFactory<ShellDBusService> {
  const ShellDBusServiceFactory();

  @override
  ShellDBusService build() {
    if (kIsWeb || !Platform.isLinux) return ShellDBusService.disabled();
    return ShellDBusService();
  }

  @override
  ShellDBusService fallback() => ShellDBusService.disabled();
}

class ShellDBusService extends Service {
  final bool _enabled;
  DBusClient? _client;
  ShellBusObject? _object;

  ShellDBusService() : _enabled = true;
  ShellDBusService.disabled() : _enabled = false;

  @override
  Future<void> start() async {
    if (!_enabled) return;
    await ServiceManager.waitForService<CustomizationService>();
    await ServiceManager.waitForService<PrivacyService>();
    await ServiceManager.waitForService<TaskbarPrefsService>();
    final DBusClient client = DBusClient.session();
    final DBusRequestNameReply reply = await client.requestName(
      shellBusName,
      flags: {DBusRequestNameFlag.doNotQueue},
    );
    if (reply != DBusRequestNameReply.primaryOwner &&
        reply != DBusRequestNameReply.alreadyOwner) {
      await client.close();
      // Another shell instance owns the name: don't steal it.
      throw StateError('$shellBusName is already owned ($reply)');
    }
    final ShellBusObject object = ShellBusObject(const _ShellServiceActions());
    await client.registerObject(object);
    _client = client;
    _object = object;
    // Baseline, then announce every later appearance change (Settings
    // follows the shell through PropertiesChanged).
    await object.notifyAppearance();
    CustomizationService.current.addListener(_onCustomization);
    PrivacyService.current.addListener(_onCustomization);
    TaskbarPrefsService.current.addListener(_onCustomization);
  }

  void _onCustomization() => _object?.notifyAppearance();

  @override
  Future<void> stop() async {
    final DBusClient? client = _client;
    if (client == null) return;
    CustomizationService.current.removeListener(_onCustomization);
    PrivacyService.current.removeListener(_onCustomization);
    TaskbarPrefsService.current.removeListener(_onCustomization);
    if (_object != null) await client.unregisterObject(_object!);
    await client.releaseName(shellBusName);
    await client.close();
    _client = null;
  }
}
