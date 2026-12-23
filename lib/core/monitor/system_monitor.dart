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

import 'dart:convert';
import 'dart:io';

import 'package:pangolin/core/monitor/procfs.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/system/system_info.dart';

export 'package:pangolin/core/monitor/procfs.dart' show FileSystemUsage, MemoryInfo;

class ProcessInfo {
  final int pid;
  final int ppid;
  final String name;

  /// The full command line, or `[name]` for kernel threads.
  final String command;
  final int? uid;
  final String user;
  final String state;

  /// Share of the whole machine since the previous sample, 0–100.
  final double cpuPercent;
  final int rssBytes;

  const ProcessInfo({
    required this.pid,
    required this.ppid,
    required this.name,
    required this.command,
    required this.uid,
    required this.user,
    required this.state,
    required this.cpuPercent,
    required this.rssBytes,
  });

  bool get isKernelThread => command.startsWith('[');
}

/// Network throughput of one interface, bytes per second.
class NetRate {
  final String interface;
  final double rxPerSecond;
  final double txPerSecond;
  const NetRate(this.interface, this.rxPerSecond, this.txPerSecond);
}

class SystemSnapshot {
  /// Whole-machine CPU use, 0–100; per logical CPU in [corePercent].
  final double cpuPercent;
  final List<double> corePercent;
  final MemoryInfo? memory;
  final List<ProcessInfo> processes;
  final List<NetRate> network;

  const SystemSnapshot({
    required this.cpuPercent,
    required this.corePercent,
    required this.memory,
    required this.processes,
    required this.network,
  });
}

/// Reads a `/proc` file. Command lines and names are arbitrary bytes, so
/// invalid UTF-8 is replaced instead of failing; null if it is gone.
Future<String?> readProcText(String path) async {
  try {
    return utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
  } on FileSystemException {
    return null;
  }
}

/// Lists the numeric entries of `/proc`.
typedef PidLister = Future<List<int>> Function();

Future<List<int>> listProcPids() async {
  final List<int> pids = [];
  await for (final FileSystemEntity e in Directory('/proc').list(followLinks: false)) {
    final String name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final int? pid = int.tryParse(name);
    if (pid != null) pids.add(pid);
  }
  return pids;
}

/// Samples `/proc`. Rates (CPU, network) are computed against the previous
/// call, so the first sample reports 0 for them.
class SystemSampler {
  final TextFileReader read;
  final PidLister listPids;
  final DateTime Function() now;

  SystemSampler({
    required this.read,
    required this.listPids,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  List<CpuTimes>? _cpu;
  final Map<int, ({int ticks, int start})> _proc = {};
  Map<String, NetCounters>? _net;
  DateTime? _netTime;
  Map<int, String>? _users;

  Future<Map<int, String>> _userNames() async =>
      _users ??= parsePasswd(await read('/etc/passwd') ?? '');

  Future<SystemSnapshot> sample() async {
    final List<CpuTimes> cpu = parseProcStat(await read('/proc/stat') ?? '');
    final List<CpuTimes>? previousCpu = _cpu;
    _cpu = cpu;
    double total = 0;
    final List<double> cores = [];
    if (cpu.isNotEmpty && previousCpu != null && previousCpu.length == cpu.length) {
      total = cpu.first.usageSince(previousCpu.first);
      for (int i = 1; i < cpu.length; i++) {
        cores.add(cpu[i].usageSince(previousCpu[i]));
      }
    } else if (cpu.length > 1) {
      cores.addAll(List.filled(cpu.length - 1, 0));
    }
    // Clock ticks of all CPUs since the last sample: a process using one of
    // eight CPUs fully shows 12.5 %.
    final int dTotal = (cpu.isNotEmpty && previousCpu != null && previousCpu.isNotEmpty)
        ? cpu.first.total - previousCpu.first.total
        : 0;

    final Map<int, String> users = await _userNames();
    final List<ProcessInfo> processes = [];
    final Set<int> alive = {};
    for (final int pid in await listPids()) {
      final String? statText = await read('/proc/$pid/stat');
      if (statText == null) continue; // exited
      final PidStat? stat = parsePidStat(statText);
      if (stat == null) continue;
      final PidStatus status = parsePidStatus(await read('/proc/$pid/status') ?? '');
      final List<String> argv = parseCmdline(await read('/proc/$pid/cmdline') ?? '');

      alive.add(pid);
      final ({int ticks, int start})? before = _proc[pid];
      _proc[pid] = (ticks: stat.cpuTicks, start: stat.startTime);
      double cpuPercent = 0;
      if (before != null && before.start == stat.startTime && dTotal > 0) {
        cpuPercent = ((stat.cpuTicks - before.ticks) / dTotal * 100).clamp(0, 100).toDouble();
      }

      final String name = status.name ?? stat.comm;
      processes.add(
        ProcessInfo(
          pid: pid,
          ppid: stat.ppid,
          name: name,
          command: argv.isEmpty ? '[$name]' : argv.join(' '),
          uid: status.uid,
          user: status.uid == null ? '?' : (users[status.uid] ?? '${status.uid}'),
          state: stat.state,
          cpuPercent: cpuPercent,
          rssBytes: status.rssBytes,
        ),
      );
    }
    _proc.removeWhere((pid, _) => !alive.contains(pid));

    final Map<String, NetCounters> net = parseNetDev(await read('/proc/net/dev') ?? '');
    final DateTime time = now();
    final List<NetRate> rates = [];
    final Map<String, NetCounters>? previousNet = _net;
    final DateTime? previousTime = _netTime;
    final double seconds =
        previousTime == null ? 0 : time.difference(previousTime).inMicroseconds / 1e6;
    for (final MapEntry<String, NetCounters> e in net.entries) {
      final NetCounters? b = previousNet?[e.key];
      // A counter that went down means the interface was reset.
      final bool valid = b != null &&
          seconds > 0 &&
          e.value.rxBytes >= b.rxBytes &&
          e.value.txBytes >= b.txBytes;
      rates.add(
        NetRate(
          e.key,
          valid ? (e.value.rxBytes - b.rxBytes) / seconds : 0,
          valid ? (e.value.txBytes - b.txBytes) / seconds : 0,
        ),
      );
    }
    rates.sort((a, b) => a.interface.compareTo(b.interface));
    _net = net;
    _netTime = time;

    return SystemSnapshot(
      cpuPercent: total,
      corePercent: cores,
      memory: parseMemInfo(await read('/proc/meminfo') ?? ''),
      processes: processes,
      network: rates,
    );
  }
}

/// Reads mounted file systems with GNU `df`.
class FileSystemReader {
  final ProcessRunner runner;
  final String? pathEnv;

  const FileSystemReader({required this.runner, this.pathEnv});

  Future<List<FileSystemUsage>> read() async {
    final String? df = findExecutable('df', pathEnv, runner.isExecutable);
    if (df == null) throw StateError('df not found');
    final ProcessResult r = await runner.run(df, dfArguments);
    // df exits 1 when one mount cannot be read but still prints the rest.
    final String out = r.stdout.toString();
    if (r.exitCode != 0 && out.trim().isEmpty) {
      throw ProcessException(df, dfArguments, r.stderr.toString().trim(), r.exitCode);
    }
    return parseDf(out);
  }
}

/// Process names whose end takes the session (or sound, or the bus) with
/// it; the UI asks twice before signalling them.
const Set<String> sessionCriticalNames = {
  'labwc',
  'pangolin_desktop',
  'systemd',
  'dbus-daemon',
  'dbus-broker',
  'pipewire',
  'wireplumber',
  'Xwayland',
  'swaylock',
};

bool isSessionCritical(ProcessInfo p) => sessionCriticalNames.contains(p.name);

/// Sends [signal] to [pid]; false if it is gone or not permitted.
typedef Signaller = bool Function(int pid, ProcessSignal signal);

bool _killPid(int pid, ProcessSignal signal) => Process.killPid(pid, signal);

/// A signal was refused or could not be delivered; [message] says why.
class ProcessControlException implements Exception {
  final String message;
  const ProcessControlException(this.message);

  @override
  String toString() => message;
}

/// Ends, kills, stops and continues processes.
///
/// Only the user's own processes may be signalled. There is no privilege
/// escalation: another user's or a system process cannot be ended from the
/// System Monitor.
class ProcessControl {
  /// The real uid of this process.
  final int myUid;

  /// The pid of this process, which is never signalled.
  final int myPid;
  final Signaller signal;

  const ProcessControl({required this.myUid, required this.myPid, this.signal = _killPid});

  /// Why [p] cannot be signalled, or null if it can.
  String? refusal(ProcessInfo p) {
    if (p.pid <= 1) return 'The init process cannot be signalled.';
    if (p.pid == myPid) return 'This is the System Monitor itself.';
    if (p.isKernelThread) return 'Kernel threads cannot be signalled.';
    if (p.uid != myUid) {
      return 'It belongs to ${p.user}. Only your own processes can be ended here.';
    }
    return null;
  }

  void send(ProcessInfo p, ProcessSignal s) {
    final String? problem = refusal(p);
    if (problem != null) throw ProcessControlException(problem);
    if (!signal(p.pid, s)) {
      throw ProcessControlException('${p.name} (${p.pid}) has exited or cannot be signalled.');
    }
  }

  /// SIGTERM: asks the process to quit.
  void end(ProcessInfo p) => send(p, ProcessSignal.sigterm);

  /// SIGKILL: stops it at once; unsaved work is lost.
  void kill(ProcessInfo p) => send(p, ProcessSignal.sigkill);

  void stop(ProcessInfo p) => send(p, ProcessSignal.sigstop);

  void resume(ProcessInfo p) => send(p, ProcessSignal.sigcont);
}

/// The real uid from `/proc/self/status`.
Future<int?> readOwnUid(TextFileReader read) async =>
    parsePidStatus(await read('/proc/self/status') ?? '').uid;
