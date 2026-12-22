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
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/core/updates/update_notifier.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';

/// Tells the user, through a shell notification, when software updates
/// are available (see [UpdateNotifier]). "View Updates" opens
/// Settings › Updates.
class UpdateNotifierServiceFactory extends ServiceFactory<UpdateNotifierService> {
  const UpdateNotifierServiceFactory();

  @override
  UpdateNotifierService build() => _PackageKitUpdateNotifierService();

  @override
  UpdateNotifierService? fallback() => _NoUpdateNotifierService();
}

abstract class UpdateNotifierService extends Service {}

/// The action key of "View Updates".
const String viewUpdatesAction = 'view-updates';

/// The notification for [notice]. [openUpdates] runs for "View Updates"
/// and for a click on the notification.
ShellNotification updateNotification(UpdateNotice notice, void Function() openUpdates) => ShellNotification(
      appName: 'Software Updates',
      appIcon: 'system-software-update',
      summary: notice.summary,
      body: notice.body,
      actions: const [
        NotificationAction('default', 'View Updates'),
        NotificationAction(viewUpdatesAction, 'View Updates'),
      ],
      closeOnAction: true,
      onAction: (action) {
        if (action == 'default' || action == viewUpdatesAction) openUpdates();
      },
    );

class _PackageKitUpdateNotifierService extends UpdateNotifierService {
  Bus? _bus;
  UpdateNotifier? _notifier;

  @override
  Future<void> start() async {
    if (!Platform.isLinux) return;
    await ServiceManager.waitForService<NotificationService>();
    await ServiceManager.waitForService<ApplicationService>();
    final Map<String, String> env = Platform.environment;
    final Bus bus = _bus = DBusBus.system();
    final UpdateNotifier notifier = _notifier = UpdateNotifier(
      client: PackageKitClient(bus, locale: env['LC_ALL'] ?? env['LANG']),
      store: FileUpdateNotifierStore.forEnvironment(env),
      notify: (notice) => NotificationService.current.pushNotification(
        updateNotification(notice, () {
          unawaited(Future.sync(
            () => ApplicationService.current.startApp(
              ActionManager.settingsAppId,
              arguments: const ['--page=updates'],
            ),
          ));
        }),
      ),
    );
    try {
      if (!await notifier.start()) logger.info('PackageKit is not installed: no update notifications');
    } on Exception catch (e) {
      logger.info('Update notifications are off: $e');
    }
  }

  @override
  Future<void> stop() async {
    await _notifier?.stop();
    await _bus?.close();
  }
}

class _NoUpdateNotifierService extends UpdateNotifierService {
  @override
  void start() {}

  @override
  void stop() {}
}
