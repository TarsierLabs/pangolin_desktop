import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/monitor/system_monitor.dart';
import 'package:pangolin/system_monitor/pages.dart';
import 'package:pangolin/system_monitor/system_monitor_app.dart';

ProcessInfo proc(int pid, String name, {int uid = 1000, double cpu = 0, int rss = 0}) => ProcessInfo(
      pid: pid,
      ppid: 1,
      name: name,
      command: '/usr/bin/$name',
      uid: uid,
      user: uid == 0 ? 'root' : 'alice',
      state: 'S',
      cpuPercent: cpu,
      rssBytes: rss,
    );

void main() {
  final List<ProcessInfo> all = [
    proc(10, 'zsh', cpu: 1, rss: 300),
    proc(20, 'Firefox', cpu: 30, rss: 900),
    proc(30, 'sshd', uid: 0, cpu: 5, rss: 100),
  ];

  test('visibleProcesses filters and sorts', () {
    expect(visibleProcesses(all).map((p) => p.pid), [20, 30, 10]);
    expect(visibleProcesses(all, uid: 1000).map((p) => p.pid), [20, 10]);
    expect(visibleProcesses(all, query: 'fire').single.pid, 20);
    expect(visibleProcesses(all, query: '30').single.name, 'sshd');
    expect(visibleProcesses(all, sort: ProcessSort.name, ascending: true).map((p) => p.name),
        ['Firefox', 'sshd', 'zsh']);
    expect(visibleProcesses(all, sort: ProcessSort.memory).first.pid, 20);
  });

  test('formatting helpers', () {
    expect(formatRate(2048), '2.0 KiB/s');
    expect(describeState('Z'), 'Zombie');
  });

  testWidgets('without /proc the app says so', (tester) async {
    await tester.pumpWidget(const SystemMonitorApp(backend: MonitorBackend.none));
    await tester.pumpAndSettle();
    expect(find.textContaining('needs Linux'), findsOneWidget);
  });

  testWidgets('lists own processes and ends the selected one after confirming', (tester) async {
    final List<int> signalled = [];
    final backend = MonitorBackend(
      sampler: SystemSampler(
        read: (path) async => switch (path) {
          '/proc/stat' => 'cpu  0 0 0 0 0 0 0 0\n',
          '/proc/meminfo' => 'MemTotal: 1000 kB\nMemAvailable: 500 kB\n',
          '/proc/20/stat' => '20 (Firefox) S 1 1 1 0 -1 0 0 0 0 0 5 5 0 0 20 0 1 0 100 0 0\n',
          '/proc/20/status' => 'Name:\tFirefox\nUid:\t1000\t1000\t1000\t1000\nVmRSS:\t900 kB\n',
          '/proc/20/cmdline' => 'firefox\u0000',
          '/proc/30/cmdline' => '/usr/sbin/sshd\u0000',
          '/proc/30/stat' => '30 (sshd) S 1 1 1 0 -1 0 0 0 0 0 5 5 0 0 20 0 1 0 100 0 0\n',
          '/proc/30/status' => 'Name:\tsshd\nUid:\t0\t0\t0\t0\n',
          _ => null,
        },
        listPids: () async => [20, 30],
      ),
      control: ProcessControl(
        myUid: 1000,
        myPid: 1,
        signal: (pid, _) {
          signalled.add(pid);
          return true;
        },
      ),
    );
    await tester.pumpWidget(SystemMonitorApp(backend: backend, interval: const Duration(hours: 1)));
    await tester.pump();
    await tester.pump();

    expect(find.text('Firefox'), findsOneWidget);
    expect(find.text('sshd'), findsNothing, reason: 'other users hidden by default');

    await tester.tap(find.text('Firefox'));
    await tester.pump();
    await tester.tap(find.text('End Process'));
    await tester.pumpAndSettle();
    expect(find.text('End Firefox?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'End Process').last);
    await tester.pumpAndSettle();
    expect(signalled, [20]);

    await tester.tap(find.text('All users'));
    await tester.pump();
    expect(find.text('sshd'), findsOneWidget);
    await tester.tap(find.text('sshd'));
    await tester.pump();
    final FilledButton end = tester.widget(find.widgetWithText(FilledButton, 'End Process'));
    expect(end.onPressed, isNull, reason: 'root process cannot be ended');

    await tester.pumpWidget(const SizedBox());
  });
}
