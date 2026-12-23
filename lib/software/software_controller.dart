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
import 'package:pangolin/core/software/flatpak.dart';
import 'package:pangolin/core/updates/packagekit.dart';

/// Something the Software app can install or remove: a Flatpak app or a
/// Debian package.
sealed class SoftwareItem {
  const SoftwareItem();

  String get key;
  String get name;
  String get summary;
  String get version;
  bool get installed;

  /// Where it comes from, for the list ("Flathub", "Debian").
  String get source;
}

class FlatpakItem extends SoftwareItem {
  final FlatpakApp app;
  final bool updateAvailable;

  const FlatpakItem(this.app, {this.updateAvailable = false});

  @override
  String get key => 'flatpak:${app.id}:${app.installation?.name ?? ''}';
  @override
  String get name => app.name.isEmpty ? app.id : app.name;
  @override
  String get summary => app.description;
  @override
  String get version => app.version;
  @override
  bool get installed => app.installed;
  @override
  String get source {
    final String origin = app.origin.split(',').first.trim();
    final String remote = origin == flathubName ? 'Flathub' : (origin.isEmpty ? 'Flatpak' : origin);
    return switch (app.installation) {
      FlatpakInstallation.system => '$remote · all users',
      _ => remote,
    };
  }
}

class DebianItem extends SoftwareItem {
  final PackageResult package;

  const DebianItem(this.package);

  @override
  String get key => 'deb:${package.id.name}';
  @override
  String get name => package.id.name;
  @override
  String get summary => package.summary;
  @override
  String get version => package.id.version;
  @override
  bool get installed => package.installed;
  @override
  String get source => 'Debian';

  /// Packages the system needs cannot be removed from here.
  bool get protected => isProtectedPackage(package.id.name);
}

/// A running install, removal or update.
class SoftwareJob {
  final String title;
  final int? percent;
  final String detail;

  const SoftwareJob(this.title, {this.percent, this.detail = ''});
}

class SoftwareBackend {
  /// Null when PackageKit cannot be used (not Linux).
  final PackageKitClient? packageKit;
  final FlatpakClient? flatpak;

  const SoftwareBackend({this.packageKit, this.flatpak});
}

/// The Software app's state. Searches PackageKit and Flatpak together and
/// runs one change at a time.
class SoftwareController extends ChangeNotifier {
  static const int minQueryLength = 2;

  /// Results shown per source; more needs a narrower search.
  static const int maxResults = 50;

  final SoftwareBackend backend;

  SoftwareController(this.backend);

  bool _started = false;
  bool get started => _started;

  bool _packageKit = false;

  /// PackageKit answers: Debian packages can be searched and installed.
  bool get debianAvailable => _packageKit;

  bool get flatpakAvailable => backend.flatpak?.available ?? false;

  List<FlatpakRemote> _remotes = const [];
  bool get hasFlathub => _remotes.any((r) => r.name == flathubName);

  List<FlatpakItem> _installed = const [];

  /// Installed Flatpak apps, by name.
  List<FlatpakItem> get installedApps => _installed;

  int get updatesAvailable => _installed.where((i) => i.updateAvailable).length;

  String _query = '';
  String get query => _query;
  int _searchId = 0;
  bool _searching = false;
  bool get searching => _searching;
  List<SoftwareItem> _results = const [];
  List<SoftwareItem> get results => _results;

  /// Per-source search failures, shown above the results.
  List<String> _searchErrors = const [];
  List<String> get searchErrors => _searchErrors;

  SoftwareJob? _job;
  SoftwareJob? get job => _job;
  bool get busy => _job != null;
  PackageKitCancel? _pkCancel;
  FlatpakCancelToken? _fpCancel;

  String? _error;

  /// The last failed change; cleared by the next one.
  String? get error => _error;

  String? _message;

  /// The last finished change, e.g. "Installed GIMP".
  String? get message => _message;

  bool _disposed = false;

  Future<void> start() async {
    final PackageKitClient? pk = backend.packageKit;
    if (pk != null) {
      try {
        _packageKit = await pk.version() != null;
      } on Exception {
        _packageKit = false;
      }
    }
    await _loadFlatpak();
    _started = true;
    _notify();
  }

  /// The installed app that [desktopFile] belongs to: the Flatpak app that
  /// exports it, or the Debian package that owns it. Null when neither
  /// does (copied by hand, or a source that is not available).
  Future<SoftwareItem?> ownerOf(String desktopFile) async {
    if (!desktopFile.startsWith('/') || !desktopFile.endsWith('.desktop') || desktopFile.contains('/../')) {
      return null;
    }
    if (desktopFile.contains('/flatpak/exports/share/applications/')) {
      final String name = desktopFile.split('/').last;
      final String id = name.substring(0, name.length - '.desktop'.length);
      return _installed.where((i) => i.app.id == id).firstOrNull;
    }
    final PackageKitClient? pk = backend.packageKit;
    if (pk == null || !_packageKit) return null;
    final PackageResult? owner = await pk.searchFile(desktopFile);
    return owner == null ? null : DebianItem(owner);
  }

  Future<void> _loadFlatpak() async {
    final FlatpakClient? fp = backend.flatpak;
    if (fp == null || !fp.available) return;
    try {
      _remotes = await fp.remotes();
      final List<FlatpakApp> apps = await fp.installed();
      Set<String> updatable = const {};
      try {
        updatable = await fp.updatable();
      } on FlatpakException {
        // No network: the list is still useful without update marks.
      }
      _installed = [for (final FlatpakApp a in apps) FlatpakItem(a, updateAvailable: updatable.contains(a.id))]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } on FlatpakException catch (e) {
      _error = e.message;
    }
  }

  /// Searches both sources; a newer search supersedes a running one.
  Future<void> search(String query) async {
    _query = query.trim();
    final int id = ++_searchId;
    if (_query.length < minQueryLength) {
      _results = const [];
      _searchErrors = const [];
      _searching = false;
      _notify();
      return;
    }
    _searching = true;
    _notify();

    final List<String> errors = [];
    final Future<List<SoftwareItem>> flatpak = _searchFlatpak(_query, errors);
    final Future<List<SoftwareItem>> debian = _searchDebian(_query, errors);
    final List<SoftwareItem> fp = await flatpak;
    final List<SoftwareItem> deb = await debian;
    if (id != _searchId) return;
    _results = [...fp, ...deb];
    _searchErrors = errors;
    _searching = false;
    _notify();
  }

  Future<List<SoftwareItem>> _searchFlatpak(String q, List<String> errors) async {
    final FlatpakClient? fp = backend.flatpak;
    if (fp == null || !fp.available) return const [];
    try {
      final List<FlatpakApp> found = await fp.search(q);
      final Map<String, FlatpakItem> installed = {for (final FlatpakItem i in _installed) i.app.id: i};
      return [
        for (final FlatpakApp a in found.take(maxResults)) installed[a.id] ?? FlatpakItem(a),
      ];
    } on FlatpakException catch (e) {
      errors.add('Flatpak: ${e.message}');
      return const [];
    }
  }

  Future<List<SoftwareItem>> _searchDebian(String q, List<String> errors) async {
    final PackageKitClient? pk = backend.packageKit;
    if (pk == null || !_packageKit) return const [];
    try {
      final String lower = q.toLowerCase();
      final List<PackageResult> found = [...await pk.searchNames(q)];
      // Exact and prefix matches first, then by name.
      int rank(PackageResult r) => r.id.name == lower ? 0 : (r.id.name.startsWith(lower) ? 1 : 2);
      found.sort((a, b) {
        final int c = rank(a).compareTo(rank(b));
        return c != 0 ? c : a.id.name.compareTo(b.id.name);
      });
      return [for (final PackageResult r in found.take(maxResults)) DebianItem(r)];
    } on PackageKitException catch (e) {
      errors.add('Debian: ${e.message}');
      return const [];
    }
  }

  /// Description, homepage, licence and size of a Debian package.
  Future<PackageDetails?> details(DebianItem item) async {
    final PackageKitClient? pk = backend.packageKit;
    if (pk == null) return null;
    final List<PackageDetails> d = await pk.getDetails([item.package.id]);
    return d.isEmpty ? null : d.first;
  }

  /// What installing or removing [item] would change. Throws
  /// [PackageKitException] when a removal would take away a package the
  /// system needs.
  Future<List<PlannedChange>> plan(DebianItem item) async {
    final PackageKitClient pk = backend.packageKit!;
    if (item.installed) {
      if (item.protected) throw PackageKitException('${item.name} is needed by the system and cannot be removed.');
      final List<PlannedChange> p = await pk.planRemove([item.package.id]);
      checkRemovalAllowed(p);
      return p;
    }
    return await pk.planInstall([item.package.id]);
  }

  /// The installation a Flatpak app from [origin] goes to: the user's if
  /// the remote is configured there (no administrator needed), else the
  /// system's.
  FlatpakInstallation? installationFor(String origin) {
    final String remote = origin.split(',').map((s) => s.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final Iterable<FlatpakRemote> matching = _remotes.where((r) => r.name == remote);
    if (matching.isEmpty) return null;
    return matching.any((r) => r.installation == FlatpakInstallation.user)
        ? FlatpakInstallation.user
        : FlatpakInstallation.system;
  }

  Future<void> install(SoftwareItem item) => switch (item) {
        FlatpakItem() => _flatpakJob('Installing ${item.name}', 'Installed ${item.name}', (fp, progress, cancel) {
            final String remote = item.app.origin.split(',').first.trim();
            final FlatpakInstallation? where = installationFor(item.app.origin);
            if (where == null) throw FlatpakException('The source “$remote” is not set up.');
            return fp.install(remote, item.app.id, installation: where, progress: progress, cancel: cancel);
          }),
        DebianItem() => _packageKitJob('Installing ${item.name}', 'Installed ${item.name}',
            (pk, progress, cancel) => pk.install([item.package.id], progress: progress, cancel: cancel)),
      };

  Future<void> remove(SoftwareItem item) => switch (item) {
        FlatpakItem() => _flatpakJob(
            'Removing ${item.name}',
            'Removed ${item.name}',
            (fp, progress, cancel) => fp.uninstall(item.app.id,
                installation: item.app.installation ?? FlatpakInstallation.user, progress: progress, cancel: cancel),
          ),
        DebianItem() => _packageKitJob('Removing ${item.name}', 'Removed ${item.name}',
            (pk, progress, cancel) => pk.remove([item.package.id], progress: progress, cancel: cancel)),
      };

  /// Updates every Flatpak app and runtime (per-user and system-wide).
  Future<void> updateFlatpaks() => _flatpakJob('Updating apps', 'Apps are up to date', (fp, progress, cancel) async {
        final Set<FlatpakInstallation> where = {
          for (final FlatpakItem i in _installed)
            if (i.updateAvailable) i.app.installation ?? FlatpakInstallation.user,
        };
        for (final FlatpakInstallation w in where.isEmpty ? {FlatpakInstallation.user} : where) {
          await fp.updateAll(installation: w, progress: progress, cancel: cancel);
        }
      });

  /// Adds Flathub for this user, so apps install without an administrator.
  Future<void> addFlathub() =>
      _flatpakJob('Adding Flathub', 'Flathub added', (fp, progress, cancel) => fp.addFlathub());

  Future<void> cancel() async {
    _fpCancel?.cancel();
    await _pkCancel?.cancel();
  }

  void clearMessages() {
    _error = null;
    _message = null;
    _notify();
  }

  Future<void> _flatpakJob(
    String title,
    String done,
    Future<void> Function(FlatpakClient fp, void Function(int?, String) progress, FlatpakCancelToken cancel) work,
  ) async {
    final FlatpakClient? fp = backend.flatpak;
    if (fp == null || busy) return;
    final FlatpakCancelToken token = _fpCancel = FlatpakCancelToken();
    await _runJob(title, done, () async {
      try {
        await work(fp, (percent, line) {
          _job = SoftwareJob(title, percent: percent ?? _job?.percent, detail: line);
          _notify();
        }, token);
      } on FlatpakCancelled {
        throw const _Cancelled();
      } on FlatpakException catch (e) {
        throw _Failed(e.message);
        // Ids and remotes are checked before flatpak runs.
        // ignore: avoid_catching_errors
      } on ArgumentError catch (e) {
        throw _Failed('${e.message}');
      }
    });
    _fpCancel = null;
  }

  Future<void> _packageKitJob(
    String title,
    String done,
    Future<void> Function(PackageKitClient pk, TransactionProgressCallback progress, PackageKitCancel cancel) work,
  ) async {
    final PackageKitClient? pk = backend.packageKit;
    if (pk == null || busy) return;
    final PackageKitCancel token = _pkCancel = PackageKitCancel();
    await _runJob(title, done, () async {
      try {
        await work(pk, (p) {
          _job =
              SoftwareJob(title, percent: p.percent, detail: p.package == null ? p.label : '${p.label}: ${p.package}');
          _notify();
        }, token);
      } on PackageKitCancelled {
        throw const _Cancelled();
      } on PackageKitException catch (e) {
        throw _Failed(e.message);
      }
    });
    _pkCancel = null;
  }

  Future<void> _runJob(String title, String done, Future<void> Function() work) async {
    _job = SoftwareJob(title);
    _error = null;
    _message = null;
    _notify();
    try {
      await work();
      _message = done;
    } on _Cancelled {
      _message = 'Cancelled';
    } on _Failed catch (e) {
      _error = e.message;
    }
    // The lists show the new state, also after a partial failure.
    await _loadFlatpak();
    _job = null;
    _notify();
    if (_query.length >= minQueryLength) await search(_query);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class _Failed implements Exception {
  final String message;
  const _Failed(this.message);
}
