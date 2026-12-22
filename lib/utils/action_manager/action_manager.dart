/*
Copyright 2021 The dahliaOS Authors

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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/components/overlays/account_overlay.dart';
import 'package:pangolin/components/overlays/power_overlay.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/services/shell.dart';

class ActionManager {
  const ActionManager._();

  static final Logger _log = Logger("ActionManager");

  static ShellService get _shell => ShellService.current;

  static Future<void> showPowerMenu(BuildContext context) async {
    _shell.dismissEverything();
    await Future.delayed(Constants.animationDuration);
    _shell.showOverlay(
      PowerOverlay.overlayId,
      dismissEverything: false,
    );
  }

  static Future<void> showAccountMenu(BuildContext context) async {
    _shell.dismissEverything();
    await Future.delayed(Constants.animationDuration);
    _shell.showOverlay(
      AccountOverlay.overlayId,
      dismissEverything: false,
    );
  }

  /// Desktop-file ID of the system settings app.
  static const String settingsAppId = "io.dahlia.settings";

  /// Whether a settings app is installed, so callers can hide the button
  /// instead of showing one that does nothing.
  static bool get canOpenSettings =>
      ApplicationService.current.getApp(settingsAppId) != null;

  static void openSettings(BuildContext context) {
    _shell.dismissEverything();
    ApplicationService.current.startApp(settingsAppId);
  }

  static Future<void> powerOff() => _power(PowerAction.powerOff, "power off");

  static Future<void> reboot() => _power(PowerAction.reboot, "restart");

  static Future<void> suspend() => _power(PowerAction.suspend, "sleep");

  static Future<void> hibernate() =>
      _power(PowerAction.hibernate, "hibernate");

  static Future<void> logout() async {
    _shell.dismissEverything();
    try {
      await SessionService.current.logout();
    } catch (e) {
      reportFailure("sign out", e);
    }
  }

  static Future<void> lock() async {
    _shell.dismissEverything();
    try {
      await SessionService.current.lock();
    } catch (e) {
      reportFailure("lock the screen", e);
    }
  }

  static Future<void> _power(PowerAction action, String verb) async {
    _shell.dismissEverything();
    try {
      await SessionService.current.perform(action);
    } catch (e) {
      reportFailure(verb, e);
    }
  }

  /// Logs [error] and shows the user a "Could not [verb]" notification.
  static void reportFailure(String verb, Object error) {
    _log.warning("Could not $verb", error);
    final String reason = error is DBusMethodResponseException
        ? (error.errorName == "org.freedesktop.DBus.Error.AccessDenied" ||
                error.errorName ==
                    "org.freedesktop.DBus.Error.InteractiveAuthorizationRequired"
            ? "You are not allowed to do this."
            : error.response.values.isNotEmpty
                ? error.response.values.first.toNative().toString()
                : error.errorName)
        : error.toString();
    NotificationService.current.pushNotification(
      ShellNotification(
        appName: "System",
        summary: "Could not $verb",
        body: reason,
      ),
    );
  }
}
