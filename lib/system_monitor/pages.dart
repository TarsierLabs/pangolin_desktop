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

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:pangolin/core/monitor/system_monitor.dart';
import 'package:pangolin/core/system/system_info.dart' show formatBytes;
import 'package:pangolin/system_monitor/system_monitor_app.dart';

enum ProcessSort { name, user, cpu, memory, pid }

/// Processes matching [query] (name, command or pid), optionally only those
/// of [uid], sorted by [sort]. CPU and memory sort largest first.
List<ProcessInfo> visibleProcesses(
  List<ProcessInfo> all, {
  String query = '',
  int? uid,
  ProcessSort sort = ProcessSort.cpu,
  bool ascending = false,
}) {
  final String q = query.trim().toLowerCase();
  final List<ProcessInfo> result = [
    for (final ProcessInfo p in all)
      if ((uid == null || p.uid == uid) &&
          (q.isEmpty ||
              p.name.toLowerCase().contains(q) ||
              p.command.toLowerCase().contains(q) ||
              p.pid.toString() == q))
        p,
  ];
  int compare(ProcessInfo a, ProcessInfo b) => switch (sort) {
        ProcessSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        ProcessSort.user => a.user.compareTo(b.user),
        ProcessSort.cpu => a.cpuPercent.compareTo(b.cpuPercent),
        ProcessSort.memory => a.rssBytes.compareTo(b.rssBytes),
        ProcessSort.pid => a.pid.compareTo(b.pid),
      };
  result.sort((a, b) {
    final int c = ascending ? compare(a, b) : compare(b, a);
    return c != 0 ? c : a.pid.compareTo(b.pid);
  });
  return result;
}

String formatRate(double bytesPerSecond) => '${formatBytes(bytesPerSecond.round())}/s';

String describeState(String state) => switch (state) {
      'R' => 'Running',
      'S' => 'Sleeping',
      'D' => 'Waiting (disk)',
      'Z' => 'Zombie',
      'T' || 't' => 'Stopped',
      'I' => 'Idle',
      _ => state,
    };

class ProcessesPage extends StatefulWidget {
  final MonitorController monitor;
  final ProcessControl? control;

  const ProcessesPage({required this.monitor, required this.control, super.key});

  @override
  State<ProcessesPage> createState() => _ProcessesPageState();
}

class _ProcessesPageState extends State<ProcessesPage> {
  String _query = '';
  bool _allUsers = false;
  ProcessSort _sort = ProcessSort.cpu;
  bool _ascending = false;
  int? _selected;

  void _sortBy(ProcessSort sort) => setState(() {
        if (_sort == sort) {
          _ascending = !_ascending;
        } else {
          _sort = sort;
          _ascending = sort == ProcessSort.name || sort == ProcessSort.user || sort == ProcessSort.pid;
        }
      });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.monitor,
      builder: (context, _) {
        final SystemSnapshot? s = widget.monitor.snapshot;
        if (s == null) {
          return Center(
            child: widget.monitor.error != null
                ? Text('Could not read processes: ${widget.monitor.error}')
                : const CircularProgressIndicator(),
          );
        }
        final ProcessControl? control = widget.control;
        final List<ProcessInfo> shown = visibleProcesses(
          s.processes,
          query: _query,
          uid: _allUsers ? null : control?.myUid,
          sort: _sort,
          ascending: _ascending,
        );
        ProcessInfo? selected;
        for (final ProcessInfo p in shown) {
          if (p.pid == _selected) selected = p;
        }
        final String? refusal = selected == null ? null : control?.refusal(selected);
        final bool canSignal = selected != null && control != null && refusal == null;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Search by name, command or PID',
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilterChip(
                    label: const Text('All users'),
                    selected: _allUsers,
                    onSelected: (v) => setState(() => _allUsers = v),
                  ),
                  const SizedBox(width: 12),
                  Tooltip(
                    message: refusal ?? '',
                    child: FilledButton.tonal(
                      onPressed: canSignal ? () => _signal(selected!, kill: false) : null,
                      child: const Text('End Process'),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    enabled: canSignal,
                    onSelected: (action) => switch (action) {
                      'kill' => _signal(selected!, kill: true),
                      'stop' => _run(() => control!.stop(selected!)),
                      _ => _run(() => control!.resume(selected!)),
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'kill', child: Text('Kill (force quit)')),
                      PopupMenuItem(value: 'stop', child: Text('Stop (pause)')),
                      PopupMenuItem(value: 'continue', child: Text('Continue')),
                    ],
                  ),
                ],
              ),
            ),
            _header(),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemExtent: 40,
                itemBuilder: (context, i) => _row(shown[i]),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '${shown.length} of ${s.processes.length} processes'
                '${selected == null ? '' : ' · ${selected.command}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _header() {
    Widget cell(String label, ProcessSort sort, {int flex = 1, bool end = false}) => Expanded(
          flex: flex,
          child: InkWell(
            onTap: () => _sortBy(sort),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (_sort == sort)
                    Icon(_ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 14),
                ],
              ),
            ),
          ),
        );
    return Row(
      children: [
        cell('Name', ProcessSort.name, flex: 4),
        cell('User', ProcessSort.user, flex: 2),
        cell('CPU', ProcessSort.cpu, end: true),
        cell('Memory', ProcessSort.memory, flex: 2, end: true),
        cell('PID', ProcessSort.pid, end: true),
      ],
    );
  }

  Widget _row(ProcessInfo p) {
    final bool selected = p.pid == _selected;
    Widget cell(String text, {int flex = 1, bool end = false}) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: end ? TextAlign.end : TextAlign.start,
            ),
          ),
        );
    return Material(
      color: selected ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18) : Colors.transparent,
      child: InkWell(
        key: ValueKey('pid-${p.pid}'),
        onTap: () => setState(() => _selected = p.pid),
        child: Row(
          children: [
            cell(p.state == 'T' ? '${p.name} (stopped)' : p.name, flex: 4),
            cell(p.user, flex: 2),
            cell('${p.cpuPercent.toStringAsFixed(1)} %', end: true),
            cell(p.rssBytes == 0 ? '—' : formatBytes(p.rssBytes), flex: 2, end: true),
            cell('${p.pid}', end: true),
          ],
        ),
      ),
    );
  }

  Future<void> _signal(ProcessInfo p, {required bool kill}) async {
    final bool critical = isSessionCritical(p);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kill ? 'Kill ${p.name}?' : 'End ${p.name}?'),
        content: Text(
          (kill
                  ? 'The process stops at once. Unsaved work in it is lost.'
                  : 'The process is asked to quit. Unsaved work in it may be lost.') +
              (critical
                  ? '\n\n${p.name} is part of your session. Ending it may log '
                      'you out, stop the sound or close other apps.'
                  : ''),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(kill ? 'Kill' : 'End Process'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => kill ? widget.control!.kill(p) : widget.control!.end(p));
  }

  Future<void> _run(void Function() action) async {
    try {
      action();
    } on ProcessControlException catch (e) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    }
    await widget.monitor.refresh();
  }
}

class ResourcesPage extends StatelessWidget {
  final MonitorController monitor;

  const ResourcesPage({required this.monitor, super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) {
        final SystemSnapshot? s = monitor.snapshot;
        if (s == null) return const Center(child: CircularProgressIndicator());
        final MemoryInfo? mem = s.memory;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Card(
              title: 'CPU',
              trailing: '${s.cpuPercent.toStringAsFixed(0)} %',
              children: [
                SizedBox(height: 80, child: HistoryGraph(values: monitor.cpuHistory)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < s.corePercent.length; i++)
                      SizedBox(
                        width: 120,
                        child: _Meter(label: 'CPU ${i + 1}', percent: s.corePercent[i]),
                      ),
                  ],
                ),
              ],
            ),
            _Card(
              title: 'Memory',
              trailing: mem == null
                  ? '—'
                  : '${formatBytes(mem.usedBytes)} of ${formatBytes(mem.totalBytes)}',
              children: [
                SizedBox(height: 80, child: HistoryGraph(values: monitor.memoryHistory)),
                if (mem != null) ...[
                  const SizedBox(height: 12),
                  _Meter(label: 'Memory', percent: mem.usedPercent),
                  if (mem.swapTotalBytes > 0) ...[
                    const SizedBox(height: 8),
                    _Meter(
                      label: 'Swap  ${formatBytes(mem.swapUsedBytes)} of ${formatBytes(mem.swapTotalBytes)}',
                      percent: mem.swapUsedPercent,
                    ),
                  ],
                ],
              ],
            ),
            _Card(
              title: 'Network',
              children: [
                if (s.network.isEmpty) const Text('No network interfaces.'),
                for (final NetRate n in s.network)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(n.interface),
                    trailing: Text(
                      '↓ ${formatRate(n.rxPerSecond)}    ↑ ${formatRate(n.txPerSecond)}',
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class FileSystemsPage extends StatefulWidget {
  final FileSystemReader? reader;

  const FileSystemsPage({required this.reader, super.key});

  @override
  State<FileSystemsPage> createState() => _FileSystemsPageState();
}

class _FileSystemsPageState extends State<FileSystemsPage> {
  List<FileSystemUsage>? _list;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final FileSystemReader? reader = widget.reader;
    if (reader == null) return;
    try {
      final List<FileSystemUsage> list = await reader.read();
      if (mounted) {
        setState(() {
          _list = list;
          _error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reader == null) {
      return const Center(child: Text('File system information is not available.'));
    }
    final List<FileSystemUsage>? list = _list;
    if (list == null) {
      return Center(
        child: _error == null ? const CircularProgressIndicator() : Text('Could not read file systems: $_error'),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _load,
            ),
          ),
          for (final FileSystemUsage f in list)
            _Card(
              title: f.mountPoint,
              trailing: '${formatBytes(f.availableBytes)} free of ${formatBytes(f.sizeBytes)}',
              children: [
                Text('${f.device} · ${f.type}'),
                const SizedBox(height: 8),
                _Meter(label: '${f.usedPercent.toStringAsFixed(0)} % used', percent: f.usedPercent),
              ],
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String title;
  final String? trailing;
  final List<Widget> children;

  const _Card({required this.title, required this.children, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                if (trailing != null) Text(trailing!),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  final String label;
  final double percent;

  const _Meter({required this.label, required this.percent});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: (percent / 100).clamp(0, 1)),
      ],
    );
  }
}

/// A 0–100 % line graph of [values], newest on the right.
class HistoryGraph extends StatelessWidget {
  final List<double> values;

  const HistoryGraph({required this.values, super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme c = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: _GraphPainter(List.of(values), c.primary, c.outlineVariant),
      size: Size.infinite,
    );
  }
}

class _GraphPainter extends CustomPainter {
  final List<double> values;
  final Color line;
  final Color grid;

  _GraphPainter(this.values, this.line, this.grid);

  @override
  void paint(Canvas canvas, Size size) {
    final Paint gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) {
      final double y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (values.length < 2) return;
    final double step = size.width / (MonitorController.historyLength - 1);
    final double start = size.width - step * (values.length - 1);
    final Path path = Path();
    for (int i = 0; i < values.length; i++) {
      final double x = start + step * i;
      final double y = size.height * (1 - math.min(100, math.max(0, values[i])) / 100);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_GraphPainter old) => !listEquals(old.values, values) || old.line != line;
}
