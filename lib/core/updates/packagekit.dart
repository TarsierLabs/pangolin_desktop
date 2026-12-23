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

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

/// A PackageKit package id: `name;version;arch;data` (data is the
/// repository, e.g. `debian-security`, or `installed`).
class PackageId {
  final String raw;
  final String name;
  final String version;
  final String arch;
  final String data;

  const PackageId._(this.raw, this.name, this.version, this.arch, this.data);

  factory PackageId.parse(String raw) {
    final List<String> f = raw.split(';');
    String at(int i) => i < f.length ? f[i] : '';
    return PackageId._(raw, at(0), at(1), at(2), at(3));
  }

  @override
  bool operator ==(Object other) => other is PackageId && other.raw == raw;

  @override
  int get hashCode => raw.hashCode;

  @override
  String toString() => raw;
}

/// How urgent an update is, from PackageKit's `info` of the package.
enum UpdateSeverity {
  low,
  enhancement,
  normal,
  bugfix,
  important,
  security,
  critical;

  /// PkInfoEnum: LOW=3, ENHANCEMENT=4, NORMAL=5, BUGFIX=6, IMPORTANT=7,
  /// SECURITY=8, CRITICAL=26. Anything else is treated as normal.
  static UpdateSeverity fromInfo(int info) => switch (info) {
        3 => low,
        4 => enhancement,
        6 => bugfix,
        7 => important,
        8 => security,
        26 => critical,
        _ => normal,
      };

  bool get isSecurity => this == security || this == critical;
}

class PackageUpdate {
  final PackageId id;
  final String summary;
  final UpdateSeverity severity;

  const PackageUpdate(this.id, this.summary, this.severity);
}

/// A search result.
class PackageResult {
  final PackageId id;
  final String summary;
  final bool installed;

  const PackageResult(this.id, this.summary, {required this.installed});
}

class PackageDetails {
  final PackageId id;
  final String summary;
  final String description;
  final String url;
  final String license;

  /// Download or installed size in bytes; 0 if unknown.
  final int size;

  const PackageDetails({
    required this.id,
    this.summary = '',
    this.description = '',
    this.url = '',
    this.license = '',
    this.size = 0,
  });
}

/// What a simulated transaction would do to one package.
enum PlannedAction {
  install,
  update,
  remove;

  /// PkInfoEnum: UPDATING=11, INSTALLING=12, REMOVING=13, OBSOLETING=15,
  /// REINSTALLING=19, DOWNGRADING=20.
  static PlannedAction? fromInfo(int info) => switch (info) {
        12 || 19 => install,
        11 || 20 => update,
        13 || 15 => remove,
        _ => null,
      };
}

class PlannedChange {
  final PackageId id;
  final PlannedAction action;

  const PlannedChange(this.id, this.action);
}

/// Packages the desktop cannot work without. A removal that would take
/// any of them away is refused, whatever asked for it.
const List<String> protectedPackagePatterns = [
  'apt',
  'dpkg',
  'libc6',
  'libc-bin',
  'base-files',
  'base-passwd',
  'bash',
  'coreutils',
  'login',
  'passwd',
  'sudo',
  'systemd',
  'systemd-sysv',
  'udev',
  'dbus',
  'dbus-broker',
  'dbus-daemon',
  'init',
  'polkitd',
  'packagekit',
  'network-manager',
  'labwc',
  'linux-image-*',
  'grub-*',
  'tarsier-*',
];

bool isProtectedPackage(String name) => protectedPackagePatterns.any(
      (p) => p.endsWith('*') ? name.startsWith(p.substring(0, p.length - 1)) : name == p,
    );

/// Throws [PackageKitException] if [plan] removes a protected package.
void checkRemovalAllowed(List<PlannedChange> plan) {
  final List<String> blocked = [
    for (final PlannedChange c in plan)
      if (c.action == PlannedAction.remove && isProtectedPackage(c.id.name)) c.id.name,
  ];
  if (blocked.isNotEmpty) {
    throw PackageKitException('This would remove ${blocked.join(', ')}, which the system needs. Nothing was removed.');
  }
}

/// What has to restart for an update to take effect.
enum RestartKind {
  none,
  application,
  session,
  system;

  /// PkRestartEnum: NONE=1, APPLICATION=2, SESSION=3, SYSTEM=4,
  /// SECURITY_SESSION=5, SECURITY_SYSTEM=6.
  static RestartKind fromCode(int code) => switch (code) {
        2 => application,
        3 || 5 => session,
        4 || 6 => system,
        _ => none,
      };
}

class UpdateDetail {
  final PackageId id;
  final String text;
  final String changelog;
  final List<String> cves;
  final List<String> bugs;
  final RestartKind restart;

  const UpdateDetail({
    required this.id,
    required this.text,
    required this.changelog,
    required this.cves,
    required this.bugs,
    required this.restart,
  });
}

/// What a transaction is doing (PkStatusEnum), for the progress line.
String describeStatus(int status) => switch (status) {
      1 => 'Waiting in queue',
      2 => 'Starting',
      4 => 'Querying',
      5 => 'Getting information',
      6 => 'Removing packages',
      7 || 20 || 21 || 25 => 'Refreshing software sources',
      8 => 'Downloading packages',
      9 => 'Installing packages',
      10 => 'Updating packages',
      11 => 'Cleaning up',
      13 => 'Resolving dependencies',
      14 => 'Checking signatures',
      15 => 'Testing changes',
      16 => 'Applying changes',
      18 => 'Finished',
      19 => 'Cancelling',
      27 => 'Loading cache',
      30 => 'Waiting for the package manager lock',
      31 => 'Waiting for authentication',
      _ => 'Working',
    };

/// Progress of a running transaction.
class TransactionProgress {
  /// 0–100, or null when PackageKit cannot tell (it reports 101).
  final int? percent;
  final int status;

  /// The package being worked on, if any.
  final String? package;

  const TransactionProgress({this.percent, this.status = 0, this.package});

  String get label => describeStatus(status);
}

typedef TransactionProgressCallback = void Function(TransactionProgress progress);

class PackageKitException implements Exception {
  final String message;

  /// PkErrorEnum, when PackageKit sent one.
  final int? code;

  const PackageKitException(this.message, {this.code});

  @override
  String toString() => message;
}

class PackageKitCancelled extends PackageKitException {
  const PackageKitCancelled() : super('Cancelled.');
}

/// Lets the UI cancel the transaction it started.
class PackageKitCancel {
  BusObject? _tx;
  bool _requested = false;

  bool get requested => _requested;

  Future<void> cancel() async {
    _requested = true;
    final BusObject? tx = _tx;
    if (tx != null) await tx.call(PackageKitClient.transactionInterface, 'Cancel');
  }
}

/// The outcome of installing updates.
class UpdateOutcome {
  /// The strongest restart any updated package asked for.
  final RestartKind restart;
  final int packages;

  const UpdateOutcome(this.restart, this.packages);
}

class _Signal {
  final String name;
  final List<DBusValue> values;
  const _Signal(this.name, this.values);
}

/// Software updates through the PackageKit daemon (system bus).
///
/// PackageKit runs the package manager (apt on Debian) as root, and
/// polkit authorizes each change, so Settings needs no privileges. Every
/// transaction is created with `interactive=true` so polkit can ask for a
/// password.
class PackageKitClient {
  static const String busName = 'org.freedesktop.PackageKit';
  static const String daemonPath = '/org/freedesktop/PackageKit';
  static const String daemonInterface = 'org.freedesktop.PackageKit';
  static const String transactionInterface = 'org.freedesktop.PackageKit.Transaction';
  static const String offlineInterface = 'org.freedesktop.PackageKit.Offline';

  /// PkTransactionFlag bit values (1 << PkTransactionFlagEnum).
  static const int flagOnlyTrusted = 1 << 1;
  static const int flagSimulate = 1 << 2;
  static const int flagOnlyDownload = 1 << 3;

  /// PkFilterEnum NONE, as a bitfield.
  static const int filterNone = 1 << 1;
  static const int filterInstalled = 1 << 2;

  /// PkFilterEnum NEWEST and ARCH, as bits.
  static const int filterNewest = 1 << 16;
  static const int filterArch = 1 << 18;

  /// PkInfoEnum INSTALLED.
  static const int infoInstalled = 1;

  /// PkExitEnum.
  static const int exitSuccess = 1;
  static const int exitCancelled = 3;

  /// PkInfoEnum of the `Package` signals sent while installing.
  static const Set<int> _workingInfos = {10, 11, 12, 21, 22};

  final Bus bus;

  /// `LANG`-style locale for update texts, e.g. `en_US.UTF-8`.
  final String? locale;

  PackageKitClient(this.bus, {this.locale});

  BusObject get _daemon => bus.object(busName, daemonPath);

  /// The daemon's version, or null when PackageKit is not installed.
  Future<String?> version() async {
    try {
      final Map<String, DBusValue> p = await _daemon.getAllProperties(daemonInterface);
      return '${p['VersionMajor']?.asUint32()}.${p['VersionMinor']?.asUint32()}.${p['VersionMicro']?.asUint32()}';
    } on DBusServiceUnknownException {
      return null;
    } on DBusMethodResponseException catch (e) {
      if (e.errorName == 'org.freedesktop.DBus.Error.ServiceUnknown') return null;
      rethrow;
    }
  }

  /// Fires when PackageKit learns the list of updates changed (for
  /// example after the apt timers refreshed the cache).
  Stream<void> get updatesChanged => _daemon.signal(daemonInterface, 'UpdatesChanged').map((_) {});

  /// Downloads fresh package lists from the software sources. A background
  /// check passes [interactive] false: polkit then never asks for a
  /// password, and the refresh fails instead if it would need one.
  Future<void> refresh({
    bool force = false,
    bool interactive = true,
    TransactionProgressCallback? progress,
    PackageKitCancel? cancel,
  }) =>
      _run('RefreshCache', [DBusBoolean(force)], progress: progress, cancel: cancel, interactive: interactive);

  /// The available updates, most urgent first.
  Future<List<PackageUpdate>> getUpdates({bool interactive = true}) async {
    final List<_Signal> signals = await _run('GetUpdates', [const DBusUint64(filterNone)], interactive: interactive);
    final Map<String, PackageUpdate> byId = {};
    for (final _Signal s in signals) {
      if (s.name != 'Package') continue;
      final PackageId id = PackageId.parse(s.values[1].asString());
      byId[id.raw] = PackageUpdate(id, s.values[2].asString(), UpdateSeverity.fromInfo(s.values[0].asUint32()));
    }
    return byId.values.toList()
      ..sort((a, b) {
        final int c = b.severity.index.compareTo(a.severity.index);
        return c != 0 ? c : a.id.name.compareTo(b.id.name);
      });
  }

  Future<List<UpdateDetail>> getUpdateDetails(List<PackageId> ids) async {
    if (ids.isEmpty) return const [];
    final List<_Signal> signals = await _run('GetUpdateDetail', [DBusArray.string(ids.map((i) => i.raw))]);
    return [
      for (final _Signal s in signals)
        if (s.name == 'UpdateDetail')
          UpdateDetail(
            id: PackageId.parse(s.values[0].asString()),
            bugs: s.values[4].asStringArray().toList(),
            cves: s.values[5].asStringArray().toList(),
            restart: RestartKind.fromCode(s.values[6].asUint32()),
            text: s.values[7].asString(),
            changelog: s.values[8].asString(),
          ),
    ];
  }

  /// Installs [ids] now, or with [downloadOnly] only downloads them and
  /// prepares an offline update, which is installed by the next restart
  /// after [triggerOfflineUpdate]. Only trusted (signed) packages are
  /// accepted.
  Future<UpdateOutcome> update(
    List<PackageId> ids, {
    bool downloadOnly = false,
    TransactionProgressCallback? progress,
    PackageKitCancel? cancel,
  }) async {
    final List<_Signal> signals = await _run(
      'UpdatePackages',
      [
        DBusUint64(flagOnlyTrusted | (downloadOnly ? flagOnlyDownload : 0)),
        DBusArray.string(ids.map((i) => i.raw)),
      ],
      progress: progress,
      cancel: cancel,
    );
    RestartKind restart = RestartKind.none;
    for (final _Signal s in signals) {
      if (s.name != 'RequireRestart') continue;
      final RestartKind k = RestartKind.fromCode(s.values[0].asUint32());
      if (k.index > restart.index) restart = k;
    }
    return UpdateOutcome(restart, ids.length);
  }

  /// Packages whose name matches [query], newest version for this
  /// architecture, installed or not.
  Future<List<PackageResult>> searchNames(String query) async {
    final List<String> terms = query.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (terms.isEmpty) return const [];
    final List<_Signal> signals =
        await _run('SearchNames', [const DBusUint64(filterNewest | filterArch), DBusArray.string(terms)]);
    final Map<String, PackageResult> byName = {};
    for (final _Signal s in signals) {
      if (s.name != 'Package') continue;
      final PackageId id = PackageId.parse(s.values[1].asString());
      final bool installed = s.values[0].asUint32() == infoInstalled;
      final PackageResult r = PackageResult(id, s.values[2].asString(), installed: installed);
      // One entry per name; the installed one wins.
      final PackageResult? old = byName[id.name];
      if (old == null || (installed && !old.installed)) byName[id.name] = r;
    }
    return byName.values.toList();
  }

  /// The installed package that owns the file at [path] (SearchFiles), or
  /// null when none does.
  Future<PackageResult?> searchFile(String path) async {
    final List<_Signal> signals =
        await _run('SearchFiles', [const DBusUint64(filterInstalled), DBusArray.string([path])]);
    for (final _Signal s in signals) {
      if (s.name != 'Package') continue;
      return PackageResult(PackageId.parse(s.values[1].asString()), s.values[2].asString(), installed: true);
    }
    return null;
  }

  /// Descriptions, sizes and licences. PackageKit ≥ 1.2 sends a dict;
  /// older versions six positional values.
  Future<List<PackageDetails>> getDetails(List<PackageId> ids) async {
    if (ids.isEmpty) return const [];
    final List<_Signal> signals = await _run('GetDetails', [DBusArray.string(ids.map((i) => i.raw))]);
    final List<PackageDetails> result = [];
    for (final _Signal s in signals) {
      if (s.name != 'Details') continue;
      if (s.values.length == 1 && s.values.first is DBusDict) {
        final Map<String, Object?> d = {
          for (final MapEntry<DBusValue, DBusValue> e in s.values.first.asDict().entries)
            e.key.asString(): e.value.asVariant().toNative(),
        };
        result.add(PackageDetails(
          id: PackageId.parse('${d['package-id'] ?? ''}'),
          summary: '${d['summary'] ?? ''}',
          description: '${d['description'] ?? ''}',
          url: '${d['url'] ?? ''}',
          license: '${d['license'] ?? ''}',
          size: d['size'] is int ? d['size']! as int : 0,
        ));
      } else if (s.values.length >= 6) {
        result.add(PackageDetails(
          id: PackageId.parse(s.values[0].asString()),
          license: s.values[1].asString(),
          description: s.values[3].asString(),
          url: s.values[4].asString(),
          size: s.values[5].asUint64(),
        ));
      }
    }
    return result;
  }

  /// What installing [ids] would change, without changing anything.
  Future<List<PlannedChange>> planInstall(List<PackageId> ids) async => _changes(await _run(
      'InstallPackages', [const DBusUint64(flagOnlyTrusted | flagSimulate), DBusArray.string(ids.map((i) => i.raw))]));

  /// What removing [ids] would change (dependent packages included).
  Future<List<PlannedChange>> planRemove(List<PackageId> ids) async => _changes(await _run('RemovePackages', [
        const DBusUint64(flagSimulate),
        DBusArray.string(ids.map((i) => i.raw)),
        const DBusBoolean(true),
        const DBusBoolean(false),
      ]));

  /// Installs [ids] and the packages they need. Only trusted packages.
  Future<void> install(List<PackageId> ids, {TransactionProgressCallback? progress, PackageKitCancel? cancel}) async {
    await _run(
      'InstallPackages',
      [const DBusUint64(flagOnlyTrusted), DBusArray.string(ids.map((i) => i.raw))],
      progress: progress,
      cancel: cancel,
    );
  }

  /// Removes [ids] and the packages that depend on them, after
  /// [checkRemovalAllowed] on the plan; nothing is auto-removed.
  Future<void> remove(List<PackageId> ids, {TransactionProgressCallback? progress, PackageKitCancel? cancel}) async {
    checkRemovalAllowed(await planRemove(ids));
    await _run(
      'RemovePackages',
      [const DBusUint64(0), DBusArray.string(ids.map((i) => i.raw)), const DBusBoolean(true), const DBusBoolean(false)],
      progress: progress,
      cancel: cancel,
    );
  }

  static List<PlannedChange> _changes(List<_Signal> signals) => [
        for (final _Signal s in signals)
          if (s.name == 'Package')
            if (PlannedAction.fromInfo(s.values[0].asUint32()) case final PlannedAction a)
              PlannedChange(PackageId.parse(s.values[1].asString()), a),
      ];

  /// Whether downloaded updates wait to be installed at the next restart.
  Future<bool> offlineUpdatePrepared() async {
    try {
      return (await _daemon.getProperty(offlineInterface, 'UpdatePrepared')).asBoolean();
    } on DBusMethodResponseException {
      return false; // no offline support in this PackageKit
    }
  }

  /// Makes the next restart install the prepared updates
  /// (`pk-offline-update` runs in `system-update.target`).
  Future<void> triggerOfflineUpdate() async {
    await _daemon.call(offlineInterface, 'Trigger', [const DBusString('reboot')], true);
  }

  /// Installs nothing at the next restart (the download stays cached).
  Future<void> cancelOfflineUpdate() async {
    await _daemon.call(offlineInterface, 'Cancel', const [], true);
  }

  /// Runs one transaction: creates it, sets hints, subscribes to its
  /// signals, calls [method] and waits for `Finished`. Returns the signals
  /// it emitted, in order.
  Future<List<_Signal>> _run(
    String method,
    List<DBusValue> args, {
    TransactionProgressCallback? progress,
    PackageKitCancel? cancel,
    bool interactive = true,
  }) async {
    if (cancel?.requested ?? false) throw const PackageKitCancelled();
    final List<DBusValue> created = await _daemon.call(daemonInterface, 'CreateTransaction');
    final BusObject tx = bus.object(busName, created.first.asObjectPath().value);

    final List<_Signal> signals = [];
    final Completer<int> finished = Completer<int>();
    String? errorText;
    int? errorCode;
    String? current;
    final List<StreamSubscription<Object?>> subs = [];
    void on(String name, [void Function(List<DBusValue>)? also]) {
      subs.add(tx.signal(transactionInterface, name).listen((v) {
        signals.add(_Signal(name, v));
        also?.call(v);
      }));
    }

    Future<void> report() async {
      if (progress == null) return;
      try {
        final Map<String, DBusValue> p = await tx.getAllProperties(transactionInterface);
        final int? pct = p['Percentage']?.asUint32();
        progress(TransactionProgress(
          percent: pct == null || pct > 100 ? null : pct,
          status: p['Status']?.asUint32() ?? 0,
          package: current,
        ));
      } on Exception {
        // The transaction is gone (finished); nothing to report.
      }
    }

    on('Package', (v) {
      if (_workingInfos.contains(v[0].asUint32())) {
        current = PackageId.parse(v[1].asString()).name;
        unawaited(report());
      }
    });
    on('ErrorCode', (v) {
      errorCode = v[0].asUint32();
      errorText = v[1].asString();
    });
    on('RequireRestart');
    on('UpdateDetail');
    on('Details');
    on('Finished', (v) {
      if (!finished.isCompleted) finished.complete(v[0].asUint32());
    });
    // A transaction that vanishes without Finished (daemon crash) must not
    // hang the caller.
    subs.add(tx.signal(transactionInterface, 'Destroy').listen((_) {
      if (!finished.isCompleted) finished.complete(0);
    }));
    if (progress != null) subs.add(tx.changed.listen((_) => unawaited(report())));

    try {
      await tx.call(transactionInterface, 'SetHints', [
        DBusArray.string([
          'interactive=$interactive',
          if (locale != null && locale!.isNotEmpty) 'locale=$locale',
        ]),
      ]);
      cancel?._tx = tx;
      if (cancel?.requested ?? false) throw const PackageKitCancelled();
      await tx.call(transactionInterface, method, args, interactive);
      final int exit = await finished.future;
      if (exit == exitCancelled) throw const PackageKitCancelled();
      if (exit != exitSuccess) {
        throw PackageKitException(errorText ?? 'PackageKit could not finish the operation.', code: errorCode);
      }
      return signals;
    } finally {
      cancel?._tx = null;
      for (final StreamSubscription<Object?> s in subs) {
        unawaited(s.cancel());
      }
    }
  }
}
