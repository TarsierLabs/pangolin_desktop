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
import 'package:pangolin/core/power/lid.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/services/power.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

class LidServiceFactory extends ServiceFactory<LidService> {
  const LidServiceFactory();

  @override
  LidService build() {
    if (kIsWeb || !Platform.isLinux) return LidService.unavailable();
    final DBusClient bus = DBusClient.system();
    return LidService(
      handler: LidHandler(LogindLidPlatform(bus)),
      store: IdleConfigStore(
        configDir: p.join(xdg.configHome.path, 'tarsier'),
        runner: const SystemProcessRunner(),
      ),
      onStop: bus.close,
    );
  }

  @override
  LidService fallback() => LidService.unavailable();
}

/// Closing the lid does what Settings â€º Power & Lock says (`lid_close` in
/// idle.conf), following UPower's lid state from [PowerService].
class LidService extends Service {
  final LidHandler? handler;
  final IdleConfigStore? store;
  final Future<void> Function()? onStop;
  StreamSubscription<FileSystemEvent>? _watch;
  PowerService? _power;

  LidService({required LidHandler this.handler, required IdleConfigStore this.store, this.onStop});

  LidService.unavailable()
      : handler = null,
        store = null,
        onStop = null;

  @override
  Future<void> start() async {
    final LidHandler? handler = this.handler;
    final IdleConfigStore? store = this.store;
    if (handler == null || store == null) return;
    await _reload();
    try {
      final Directory dir = Directory(store.configDir);
      await dir.create(recursive: true);
      _watch = dir.watch().where((e) => p.basename(e.path) == p.basename(store.path)).listen((_) => _reload());
    } catch (e) {
      logger.warning('Cannot watch the idle settings; lid changes apply after a restart', e);
    }
    await ServiceManager.waitForService<PowerService>();
    _power = ServiceManager.getService<PowerService>()?..addListener(_onPower);
    _onPower();
  }

  Future<void> _reload() async {
    try {
      await handler!.setAction((await store!.load()).lidClose);
    } catch (e) {
      logger.warning('Could not read the idle settings', e);
    }
  }

  void _onPower() {
    final LidStatus status = _power?.lidStatus ?? LidStatus.unknown;
    unawaited(handler!.update(present: status != LidStatus.unknown, closed: status == LidStatus.closed));
  }

  @override
  Future<void> stop() async {
    _power?.removeListener(_onPower);
    await _watch?.cancel();
    await handler?.dispose();
    await onStop?.call();
  }
}
