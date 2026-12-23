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

/// Parsers for the Linux `/proc` files the System Monitor reads (see
/// `proc(5)`). All of them are pure, take the file contents and ignore
/// lines they do not understand.
library;

/// Jiffies of one CPU line of `/proc/stat`.
class CpuTimes {
  /// user + nice + system + idle + iowait + irq + softirq + steal (guest
  /// time is already counted in user).
  final int total;

  /// idle + iowait.
  final int idle;

  const CpuTimes(this.total, this.idle);

  /// Busy share between [previous] and this sample, 0–100.
  double usageSince(CpuTimes previous) {
    final int dTotal = total - previous.total;
    if (dTotal <= 0) return 0;
    final int dIdle = idle - previous.idle;
    return ((dTotal - dIdle) / dTotal * 100).clamp(0, 100).toDouble();
  }
}

/// `/proc/stat`: the aggregate `cpu` line first, then `cpu0`, `cpu1`, …
List<CpuTimes> parseProcStat(String text) {
  final List<CpuTimes> result = [];
  for (final String line in text.split('\n')) {
    if (!line.startsWith('cpu')) continue;
    final List<String> f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 5) continue;
    final List<int> v = [for (final String s in f.skip(1).take(8)) int.tryParse(s) ?? 0];
    while (v.length < 8) {
      v.add(0);
    }
    result.add(CpuTimes(v.reduce((a, b) => a + b), v[3] + v[4]));
  }
  return result;
}

class MemoryInfo {
  final int totalBytes;
  final int availableBytes;
  final int swapTotalBytes;
  final int swapFreeBytes;

  const MemoryInfo({
    required this.totalBytes,
    required this.availableBytes,
    this.swapTotalBytes = 0,
    this.swapFreeBytes = 0,
  });

  int get usedBytes => totalBytes - availableBytes;
  int get swapUsedBytes => swapTotalBytes - swapFreeBytes;
  double get usedPercent => totalBytes == 0 ? 0 : usedBytes / totalBytes * 100;
  double get swapUsedPercent => swapTotalBytes == 0 ? 0 : swapUsedBytes / swapTotalBytes * 100;
}

/// `/proc/meminfo`. "Used" is total minus `MemAvailable` (page cache that
/// can be dropped does not count as used), as `free` and GNOME show it.
MemoryInfo? parseMemInfo(String text) {
  final Map<String, int> kb = {};
  final RegExp line = RegExp(r'^(\w+):\s+(\d+)(?:\s*kB)?\s*$');
  for (final String raw in text.split('\n')) {
    final RegExpMatch? m = line.firstMatch(raw.trim());
    if (m != null) kb[m.group(1)!] = int.parse(m.group(2)!);
  }
  final int? total = kb['MemTotal'];
  if (total == null) return null;
  // Kernels before 3.14 have no MemAvailable.
  final int available =
      kb['MemAvailable'] ?? (kb['MemFree'] ?? 0) + (kb['Buffers'] ?? 0) + (kb['Cached'] ?? 0);
  return MemoryInfo(
    totalBytes: total * 1024,
    availableBytes: available.clamp(0, total) * 1024,
    swapTotalBytes: (kb['SwapTotal'] ?? 0) * 1024,
    swapFreeBytes: (kb['SwapFree'] ?? 0) * 1024,
  );
}

/// The fields of `/proc/<pid>/stat` the monitor uses.
class PidStat {
  final String comm;

  /// R running, S sleeping, D disk sleep, Z zombie, T stopped, I idle, …
  final String state;
  final int ppid;

  /// utime + stime, in clock ticks.
  final int cpuTicks;

  /// Start time after boot, in clock ticks: tells a reused pid apart.
  final int startTime;

  const PidStat({
    required this.comm,
    required this.state,
    required this.ppid,
    required this.cpuTicks,
    required this.startTime,
  });
}

/// `/proc/<pid>/stat`. `comm` is in parentheses and may itself contain
/// spaces and `)`, so the fields after it start at the *last* `)`.
PidStat? parsePidStat(String text) {
  final int open = text.indexOf('(');
  final int close = text.lastIndexOf(')');
  if (open < 0 || close < open) return null;
  final List<String> f = text.substring(close + 1).trim().split(RegExp(r'\s+'));
  // f[0] is field 3 (state); utime is field 14, stime 15, starttime 22.
  if (f.length < 20) return null;
  final int? ppid = int.tryParse(f[1]);
  final int? utime = int.tryParse(f[11]);
  final int? stime = int.tryParse(f[12]);
  final int? start = int.tryParse(f[19]);
  if (ppid == null || utime == null || stime == null || start == null) return null;
  return PidStat(
    comm: text.substring(open + 1, close),
    state: f[0],
    ppid: ppid,
    cpuTicks: utime + stime,
    startTime: start,
  );
}

/// The fields of `/proc/<pid>/status` the monitor uses.
class PidStatus {
  final String? name;

  /// Real user id.
  final int? uid;

  /// Resident memory; 0 for kernel threads.
  final int rssBytes;

  const PidStatus({this.name, this.uid, this.rssBytes = 0});
}

PidStatus parsePidStatus(String text) {
  String? name;
  int? uid;
  int rss = 0;
  for (final String line in text.split('\n')) {
    final int colon = line.indexOf(':');
    if (colon < 0) continue;
    final String value = line.substring(colon + 1).trim();
    switch (line.substring(0, colon)) {
      case 'Name':
        name = value;
      case 'Uid':
        uid = int.tryParse(value.split(RegExp(r'\s+')).first);
      case 'VmRSS':
        rss = (int.tryParse(value.split(RegExp(r'\s+')).first) ?? 0) * 1024;
    }
  }
  return PidStatus(name: name, uid: uid, rssBytes: rss);
}

/// `/proc/<pid>/cmdline`: NUL-separated arguments; empty for kernel threads
/// and zombies.
List<String> parseCmdline(String text) {
  final List<String> parts = text.split('\u0000');
  while (parts.isNotEmpty && parts.last.isEmpty) {
    parts.removeLast();
  }
  return parts;
}

/// `/etc/passwd`: uid → login name.
Map<int, String> parsePasswd(String text) {
  final Map<int, String> result = {};
  for (final String line in text.split('\n')) {
    final List<String> f = line.split(':');
    if (f.length < 3) continue;
    final int? uid = int.tryParse(f[2]);
    if (uid != null && f[0].isNotEmpty) result.putIfAbsent(uid, () => f[0]);
  }
  return result;
}

class NetCounters {
  final int rxBytes;
  final int txBytes;
  const NetCounters(this.rxBytes, this.txBytes);
}

/// `/proc/net/dev`: interface → byte counters, loopback excluded.
Map<String, NetCounters> parseNetDev(String text) {
  final Map<String, NetCounters> result = {};
  for (final String line in text.split('\n')) {
    final int colon = line.indexOf(':');
    if (colon < 0) continue;
    final String name = line.substring(0, colon).trim();
    if (name.isEmpty || name == 'lo' || name.contains(' ')) continue;
    final List<String> f = line.substring(colon + 1).trim().split(RegExp(r'\s+'));
    // 8 receive fields, then 8 transmit fields.
    if (f.length < 9) continue;
    final int? rx = int.tryParse(f[0]);
    final int? tx = int.tryParse(f[8]);
    if (rx != null && tx != null) result[name] = NetCounters(rx, tx);
  }
  return result;
}

class FileSystemUsage {
  final String device;
  final String type;
  final String mountPoint;
  final int sizeBytes;
  final int usedBytes;
  final int availableBytes;

  const FileSystemUsage({
    required this.device,
    required this.type,
    required this.mountPoint,
    required this.sizeBytes,
    required this.usedBytes,
    required this.availableBytes,
  });

  double get usedPercent {
    // df's "Use%": used / (used + available), reserved blocks excluded.
    final int usable = usedBytes + availableBytes;
    return usable == 0 ? 0 : usedBytes / usable * 100;
  }
}

/// Arguments for GNU `df` whose output [parseDf] reads. Pseudo and
/// in-memory file systems are left out.
const List<String> dfArguments = [
  '-B1',
  '--output=source,fstype,size,used,avail,target',
  '-x', 'tmpfs',
  '-x', 'devtmpfs',
  '-x', 'squashfs',
  '-x', 'overlay',
  '-x', 'efivarfs',
  '-x', 'ramfs',
];

/// Output of `df` with [dfArguments]. The mount point is the last column
/// and may contain spaces. A device mounted twice is listed once.
List<FileSystemUsage> parseDf(String text) {
  final List<FileSystemUsage> result = [];
  final Set<String> seen = {};
  final RegExp row = RegExp(r'^(\S+)\s+(\S+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(/.*)$');
  for (final String line in text.split('\n').skip(1)) {
    final RegExpMatch? m = row.firstMatch(line.trimRight());
    if (m == null) continue;
    if (!seen.add(m.group(1)!)) continue;
    result.add(
      FileSystemUsage(
        device: m.group(1)!,
        type: m.group(2)!,
        sizeBytes: int.parse(m.group(3)!),
        usedBytes: int.parse(m.group(4)!),
        availableBytes: int.parse(m.group(5)!),
        mountPoint: m.group(6)!,
      ),
    );
  }
  return result;
}
