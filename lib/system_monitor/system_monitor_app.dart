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

import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/monitor/system_monitor.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/system_monitor/pages.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:zenit_ui/zenit_ui.dart';

/// What the System Monitor reads and controls. Null members mean "not
/// available on this system" and the pages say so.
class MonitorBackend {
  final SystemSampler? sampler;
  final FileSystemReader? fileSystems;
  final ProcessControl? control;
  final ShellAppearanceClient? appearance;

  const MonitorBackend({this.sampler, this.fileSystems, this.control, this.appearance});

  static const MonitorBackend none = MonitorBackend();

  static Future<MonitorBackend> forPlatform() async {
    if (kIsWeb || !Platform.isLinux) return none;
    final int? uid = await readOwnUid(readProcText);
    return MonitorBackend(
      sampler: SystemSampler(read: readProcText, listPids: listProcPids),
      fileSystems: FileSystemReader(
        runner: const SystemProcessRunner(),
        pathEnv: Platform.environment['PATH'],
      ),
      control: uid == null ? null : ProcessControl(myUid: uid, myPid: pid),
      appearance: ShellAppearanceClient(DBusBus.session()),
    );
  }
}

/// Entry point of the System Monitor (`pangolin_desktop --system-monitor`).
Future<void> runSystemMonitor(List<String> args) async {
  setupLogger(Level.ALL, Level.OFF);
  runApp(SystemMonitorApp(backend: await MonitorBackend.forPlatform()));
}

/// Samples every [interval] and keeps a short history for the graphs.
class MonitorController extends ChangeNotifier {
  static const int historyLength = 60;

  final MonitorBackend backend;
  final Duration interval;

  MonitorController(this.backend, {this.interval = const Duration(seconds: 2)});

  SystemSnapshot? snapshot;
  Object? error;
  final List<double> cpuHistory = [];
  final List<double> memoryHistory = [];
  Timer? _timer;
  bool _sampling = false;

  void start() {
    if (backend.sampler == null) return;
    // A first sample sets the baseline for rates; the second shows them.
    unawaited(refresh());
    _timer = Timer.periodic(interval, (_) => refresh());
  }

  Future<void> refresh() async {
    final SystemSampler? sampler = backend.sampler;
    if (sampler == null || _sampling) return;
    _sampling = true;
    try {
      final SystemSnapshot s = await sampler.sample();
      snapshot = s;
      error = null;
      _push(cpuHistory, s.cpuPercent);
      _push(memoryHistory, s.memory?.usedPercent ?? 0);
    } catch (e) {
      error = e;
    } finally {
      _sampling = false;
    }
    notifyListeners();
  }

  static void _push(List<double> list, double value) {
    list.add(value);
    if (list.length > historyLength) list.removeAt(0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class SystemMonitorApp extends StatefulWidget {
  final MonitorBackend backend;
  final Duration interval;

  const SystemMonitorApp({
    required this.backend,
    this.interval = const Duration(seconds: 2),
    super.key,
  });

  @override
  State<SystemMonitorApp> createState() => _SystemMonitorAppState();
}

class _SystemMonitorAppState extends State<SystemMonitorApp> {
  late final AppearanceController _appearance = AppearanceController(widget.backend.appearance)..start();
  late final MonitorController _monitor = MonitorController(widget.backend, interval: widget.interval)..start();

  @override
  void dispose() {
    _monitor.dispose();
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AccessibilityScope(
      child: ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          final Appearance? a = _appearance.appearance;
          // The brand green until the shell is reachable or names an accent.
          final Color accent =
              (a == null ? null : BuiltinColor.getFromName(a.accentColor)?.value) ?? TarsierColors.green;
          return MaterialApp(
            title: 'System Monitor',
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: DefaultTabController(
              length: 3,
              child: Scaffold(
                appBar: AppBar(
                  title: const Text('System Monitor'),
                  bottom: const TabBar(
                    tabs: [
                      Tab(text: 'Processes'),
                      Tab(text: 'Resources'),
                      Tab(text: 'File Systems'),
                    ],
                  ),
                ),
                body: widget.backend.sampler == null
                    ? const Center(
                        child: Text('The System Monitor needs Linux (/proc).'),
                      )
                    : TabBarView(
                        children: [
                          ProcessesPage(monitor: _monitor, control: widget.backend.control),
                          ResourcesPage(monitor: _monitor),
                          FileSystemsPage(reader: widget.backend.fileSystems),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
