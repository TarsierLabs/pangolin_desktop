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
import 'package:pangolin/services/shell.dart';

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
}

class _ShellServiceActions implements ShellActions {
  const _ShellServiceActions();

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
  }

  @override
  Future<void> stop() async {
    final DBusClient? client = _client;
    if (client == null) return;
    if (_object != null) await client.unregisterObject(_object!);
    await client.releaseName(shellBusName);
    await client.close();
    _client = null;
  }
}
