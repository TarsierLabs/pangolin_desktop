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

import 'package:logging/logging.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:path/path.dart' as p;

/// What the notifier remembers between checks and sessions.
class UpdateNotifierState {
  /// When the package lists were last refreshed by the notifier.
  final DateTime? lastRefresh;

  /// The updates the user was last told about (PackageKit ids).
  final Set<String> notified;

  const UpdateNotifierState({this.lastRefresh, this.notified = const {}});
}

abstract interface class UpdateNotifierStore {
  Future<UpdateNotifierState> load();
  Future<void> save(UpdateNotifierState state);
}

/// `$XDG_STATE_HOME/tarsier/update-notifier`: `refreshed=<ISO time>` and one
/// `id=<package id>` per line. Anything else is ignored; a missing or
/// broken file is an empty state.
class FileUpdateNotifierStore implements UpdateNotifierStore {
  final String path;

  const FileUpdateNotifierStore(this.path);

  factory FileUpdateNotifierStore.forEnvironment(Map<String, String> env) {
    final String? state = env['XDG_STATE_HOME'];
    final String base =
        state != null && state.startsWith('/') ? state : p.posix.join(env['HOME'] ?? '/', '.local', 'state');
    return FileUpdateNotifierStore(p.posix.join(base, 'tarsier', 'update-notifier'));
  }

  @override
  Future<UpdateNotifierState> load() async {
    try {
      DateTime? refreshed;
      final Set<String> ids = {};
      for (final String line in await File(path).readAsLines()) {
        if (line.startsWith('refreshed=')) refreshed = DateTime.tryParse(line.substring(10));
        if (line.startsWith('id=') && line.length > 3) ids.add(line.substring(3));
      }
      return UpdateNotifierState(lastRefresh: refreshed, notified: ids);
    } on FileSystemException {
      return const UpdateNotifierState();
    } on FormatException {
      return const UpdateNotifierState();
    }
  }

  @override
  Future<void> save(UpdateNotifierState state) async {
    final StringBuffer b = StringBuffer();
    if (state.lastRefresh != null) b.writeln('refreshed=${state.lastRefresh!.toUtc().toIso8601String()}');
    for (final String id in state.notified) {
      // Ids never contain newlines; refuse one that would break the file.
      if (!id.contains('\n')) b.writeln('id=$id');
    }
    final File file = File(path);
    await file.parent.create(recursive: true);
    final File tmp = File('$path.tmp');
    await tmp.writeAsString(b.toString(), flush: true);
    await tmp.rename(path);
  }
}

class InMemoryUpdateNotifierStore implements UpdateNotifierStore {
  UpdateNotifierState state;

  InMemoryUpdateNotifierStore([this.state = const UpdateNotifierState()]);

  @override
  Future<UpdateNotifierState> load() async => state;

  @override
  Future<void> save(UpdateNotifierState state) async => this.state = state;
}

/// What to tell the user.
class UpdateNotice {
  final int total;
  final int security;

  const UpdateNotice({required this.total, required this.security});

  String get summary => security > 0 ? 'Security updates available' : 'Software updates available';

  String get body {
    final String count = total == 1 ? '1 update is ready to install.' : '$total updates are ready to install.';
    if (security == 0) return count;
    return security == 1
        ? '$count 1 of them fixes security problems.'
        : '$count $security of them fix security problems.';
  }
}

/// Looks for updates in the background and decides when to tell the user.
///
/// * The first check runs [initialDelay] after [start], so login is not
///   slowed down; then every [interval], and shortly after PackageKit says
///   its update list changed (for example after apt's daily refresh).
/// * The package lists are refreshed at most every [refreshEvery], always
///   non-interactively: a background check never asks for a password.
/// * The user is told once per set of updates: only updates not shown
///   before (also in earlier sessions) cause a new notice. Nothing is
///   shown while updates already wait for the next restart.
class UpdateNotifier {
  static const Duration refreshEvery = Duration(hours: 24);

  final Duration initialDelay;
  final Duration interval;
  final Duration changedDelay;

  static final Logger _log = Logger('UpdateNotifier');

  final PackageKitClient client;
  final UpdateNotifierStore store;
  final void Function(UpdateNotice notice) notify;
  final DateTime Function() _now;

  UpdateNotifier({
    required this.client,
    required this.store,
    required this.notify,
    DateTime Function()? now,
    this.initialDelay = const Duration(minutes: 5),
    this.interval = const Duration(hours: 6),
    this.changedDelay = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now;

  Timer? _timer;
  Timer? _changedTimer;
  StreamSubscription<void>? _changed;
  bool _checking = false;
  bool _stopped = false;

  /// Starts the schedule. Returns false (and does nothing) without
  /// PackageKit.
  Future<bool> start() async {
    if (await client.version() == null) return false;
    if (_stopped) return false;
    _timer = Timer(initialDelay, _tick);
    _changed = client.updatesChanged.listen((_) {
      _changedTimer?.cancel();
      _changedTimer = Timer(changedDelay, () => unawaited(check(refresh: false)));
    });
    return true;
  }

  void _tick() {
    if (_stopped) return;
    unawaited(check());
    _timer = Timer(interval, _tick);
  }

  /// One check. Returns the notice shown, if any. Failures are logged,
  /// never shown: a background check has nobody to tell.
  Future<UpdateNotice?> check({bool refresh = true}) async {
    if (_checking || _stopped) return null;
    _checking = true;
    try {
      UpdateNotifierState state = await store.load();
      final DateTime now = _now();
      final DateTime? last = state.lastRefresh;
      if (refresh && (last == null || now.difference(last) >= refreshEvery || now.isBefore(last))) {
        try {
          await client.refresh(interactive: false);
        } on Exception catch (e) {
          _log.info('Background refresh failed: $e');
        }
        // Also after a failure: retry tomorrow, not every few hours.
        state = UpdateNotifierState(lastRefresh: now, notified: state.notified);
        await store.save(state);
      }

      final List<PackageUpdate> updates = await client.getUpdates(interactive: false);
      final Set<String> ids = {for (final PackageUpdate u in updates) u.id.raw};
      if (ids.isEmpty) {
        if (state.notified.isNotEmpty) {
          await store.save(UpdateNotifierState(lastRefresh: state.lastRefresh));
        }
        return null;
      }
      if (ids.difference(state.notified).isEmpty) return null;
      if (await client.offlineUpdatePrepared()) return null;

      final UpdateNotice notice = UpdateNotice(
        total: ids.length,
        security: updates.where((u) => u.severity.isSecurity).length,
      );
      if (_stopped) return null;
      notify(notice);
      await store.save(UpdateNotifierState(lastRefresh: state.lastRefresh, notified: ids));
      return notice;
    } on FileSystemException catch (e) {
      _log.warning('Could not save the update notifier state', e);
      return null;
    } on Exception catch (e) {
      // PackageKit errors, or D-Bus failing under it.
      _log.info('Update check failed: $e');
      return null;
    } finally {
      _checking = false;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _changedTimer?.cancel();
    // Not awaited: nothing depends on it, and the stream's cancel future
    // need not complete promptly.
    final Future<void>? cancelled = _changed?.cancel();
    _changed = null;
    if (cancelled != null) unawaited(cancelled);
  }
}
