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

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/dbus/errors.dart';
import 'package:pangolin/core/updates/packagekit.dart';

enum UpdatesPhase {
  /// Asking PackageKit whether it exists.
  starting,

  /// PackageKit is not installed.
  unavailable,
  idle,
  checking,
  downloading,
  installing,
}

/// The state behind the Updates page.
class UpdatesController extends ChangeNotifier {
  final PackageKitClient client;

  /// Restarts the computer (logind, polkit-authorized).
  final Future<void> Function()? reboot;

  UpdatesController(this.client, {this.reboot});

  UpdatesPhase phase = UpdatesPhase.starting;
  List<PackageUpdate> updates = const [];
  TransactionProgress? progress;

  /// The last failure, as a sentence.
  String? error;

  /// Downloaded updates wait for a restart.
  bool offlinePrepared = false;

  /// An installed update needs this restart.
  RestartKind restartNeeded = RestartKind.none;

  /// Set after a successful check in this session.
  DateTime? lastChecked;

  PackageKitCancel? _cancel;
  StreamSubscription<void>? _changes;
  bool _disposed = false;

  bool get busy =>
      phase == UpdatesPhase.checking || phase == UpdatesPhase.downloading || phase == UpdatesPhase.installing;
  bool get canCancel => busy && _cancel != null;
  int get securityCount => updates.where((u) => u.severity.isSecurity).length;

  void _set(void Function() change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  /// Finds PackageKit and lists the updates it already knows of (no
  /// download).
  Future<void> start() async {
    try {
      if (await client.version() == null) {
        _set(() => phase = UpdatesPhase.unavailable);
        return;
      }
      _changes = client.updatesChanged.listen((_) {
        if (!busy) unawaited(_list());
      });
      final bool prepared = await client.offlineUpdatePrepared();
      _set(() {
        offlinePrepared = prepared;
        phase = UpdatesPhase.idle;
      });
      await _list();
    } on Exception catch (e) {
      _set(() {
        phase = UpdatesPhase.unavailable;
        error = describeError(e);
      });
    }
  }

  Future<void> _list() async {
    try {
      final List<PackageUpdate> found = await client.getUpdates();
      _set(() {
        updates = found;
        error = null;
      });
    } on Exception catch (e) {
      _set(() => error = describeError(e));
    }
  }

  Future<void> _job(UpdatesPhase busyPhase, Future<void> Function(PackageKitCancel cancel) body) async {
    if (busy || phase == UpdatesPhase.unavailable) return;
    final PackageKitCancel cancel = PackageKitCancel();
    _cancel = cancel;
    _set(() {
      phase = busyPhase;
      progress = null;
      error = null;
    });
    try {
      await body(cancel);
    } on PackageKitCancelled {
      // The user asked for it; nothing to report.
    } on Exception catch (e) {
      _set(() => error = describeError(e));
    } finally {
      _cancel = null;
      _set(() {
        phase = UpdatesPhase.idle;
        progress = null;
      });
    }
  }

  void _onProgress(TransactionProgress p) => _set(() => progress = p);

  /// Downloads fresh package lists, then lists the updates.
  Future<void> check() => _job(UpdatesPhase.checking, (cancel) async {
        await client.refresh(progress: _onProgress, cancel: cancel);
        await _list();
        lastChecked = DateTime.now();
      });

  /// Installs every update now, while the system runs.
  Future<void> installNow() => _job(UpdatesPhase.installing, (cancel) async {
        if (updates.isEmpty) return;
        final UpdateOutcome outcome =
            await client.update(updates.map((u) => u.id).toList(), progress: _onProgress, cancel: cancel);
        restartNeeded = outcome.restart;
        await _list();
      });

  /// Downloads every update and installs them during the next restart,
  /// when nothing that uses them is running. With [restartNow], restarts
  /// right away.
  Future<void> installOnRestart({bool restartNow = true}) => _job(UpdatesPhase.downloading, (cancel) async {
        if (updates.isNotEmpty) {
          await client.update(
            updates.map((u) => u.id).toList(),
            downloadOnly: true,
            progress: _onProgress,
            cancel: cancel,
          );
        }
        await client.triggerOfflineUpdate();
        offlinePrepared = true;
        if (restartNow && reboot != null) await reboot!();
      });

  /// Restarts to install updates that were already downloaded.
  Future<void> restartToInstall() => _job(UpdatesPhase.installing, (_) async {
        await client.triggerOfflineUpdate();
        if (reboot != null) await reboot!();
      });

  Future<void> cancelPrepared() async {
    try {
      await client.cancelOfflineUpdate();
      _set(() => offlinePrepared = false);
    } on Exception catch (e) {
      _set(() => error = describeError(e));
    }
  }

  Future<void> restart() async {
    try {
      await reboot?.call();
    } on Exception catch (e) {
      _set(() => error = describeError(e));
    }
  }

  Future<void> cancel() async {
    try {
      await _cancel?.cancel();
    } on Exception catch (e) {
      _set(() => error = describeError(e));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes?.cancel());
    super.dispose();
  }
}
