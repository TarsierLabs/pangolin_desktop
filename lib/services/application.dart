import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/window/window_surface.dart';
import 'package:pangolin/components/window/window_toolbar.dart';
import 'package:pangolin/core/launcher/app_launcher.dart';
import 'package:pangolin/core/launcher/desktop_exec.dart';
import 'package:pangolin/core/launcher/show_in.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/services/langpacks.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/wm.dart';
import 'package:pangolin/utils/extensions/extensions.dart';
import 'package:pangolin/utils/wm/wm.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_desktop/xdg_desktop.dart';
import 'package:xdg_directories/xdg_directories.dart' as xdg;

class ApplicationServiceFactory extends ServiceFactory<ApplicationService> {
  const ApplicationServiceFactory();

  @override
  ApplicationService build() => _LinuxApplicationService();

  @override
  ApplicationService? fallback() => _BuiltInApplicationService();
}

abstract class ApplicationService extends ListenableService {
  ApplicationService();

  static ApplicationService get current {
    return ServiceManager.getService<ApplicationService>()!;
  }

  List<DesktopEntry> listApplications();

  /// Starts the app with desktop-file id [name]; [arguments] follow its
  /// `Exec` command (e.g. `--page=updates` for Settings).
  FutureOr<void> startApp(String name, {List<String> arguments = const []});
  DesktopEntry? getApp(String name);
}

class _LinuxApplicationService extends ApplicationService {
  final Map<String, DesktopEntry> entries = {};
  final List<StreamSubscription<FileSystemEvent>> directoryWatchers = [];

  @override
  List<DesktopEntry> listApplications() => entries.values.toList();

  final AppLauncher _launcher = AppLauncher();

  final List<String> _desktops =
      currentDesktops(Platform.environment['XDG_CURRENT_DESKTOP']);

  @override
  Future<void> startApp(String name, {List<String> arguments = const []}) async {
    final DesktopEntry? app = getApp(name);

    if (app == null) {
      logger.warning(
        "The specified app $name can't be opened as it doesn't exist",
      );
      return;
    }

    final String? exec = app.exec;
    if (exec == null || exec.isEmpty) {
      _reportLaunchFailure(
        app,
        LaunchException('"${app.name.main}" has no command to run'),
      );
      return;
    }

    final LaunchSpec spec = LaunchSpec(
      id: app.id,
      exec: exec,
      workingDirectory: app.path,
      terminal: app.terminal ?? false,
      icon: app.icon?.main,
      name: app.name.main,
      desktopFilePath: app.filePath,
    );

    try {
      final int pid;
      if (Platform.isLinux) {
        pid = await _launcher.launch(spec, arguments: arguments);
      } else {
        // Development hosts: no $PATH/systemd semantics; run the parsed argv.
        final List<String> argv = parseDesktopExec(exec);
        pid = await const SystemProcessRunner().startDetached(
          argv.first,
          [...argv.sublist(1), ...arguments],
          workingDirectory: spec.workingDirectory,
        );
      }
      logger.info("Launched ${app.id} (pid $pid)");
    } on LaunchException catch (e) {
      _reportLaunchFailure(app, e);
    } on FormatException catch (e) {
      _reportLaunchFailure(app, LaunchException("Invalid Exec line", e));
    } on ProcessException catch (e) {
      _reportLaunchFailure(app, LaunchException("Could not start", e));
    }
  }

  void _reportLaunchFailure(DesktopEntry app, LaunchException error) {
    logger.warning("Failed to launch ${app.id}", error);
    NotificationService.current.pushNotification(
      ShellNotification(
        appName: "Applications",
        summary: "Couldn't open ${app.name.main}",
        body: error.message,
      ),
    );
  }

  @override
  Future<void> start() async {
    await ServiceManager.waitForService<LangPacksService>();
    logger.info("Starting loading app service");

    if (Platform.isLinux) {
        _loadFolder(p.join(xdg.dataHome.path, "applications"));
        // xdg.dataDirs already defaults to /usr/local/share:/usr/share.
        for (final Directory dir in xdg.dataDirs) {
          _loadFolder(p.join(dir.path, "applications"));
        }
    } else {
       final dataHome = getDataHome();
      _loadFolder(p.join(dataHome.path, "applications"));
    }
  }

  @override
  DesktopEntry? getApp(String name) => entries.values.firstWhereOrNull(
        (e) => e.id == name,
      );

    Directory getDataHome() {
      if (Platform.isWindows) {
        final appData = Platform.environment['APPDATA'];
        if (appData != null) {
          return Directory(appData);
        }

        final profile = Platform.environment['USERPROFILE'];
        if (profile != null) {
          return Directory(p.join(profile, 'AppData', 'Roaming'));
        }

        throw StateError('Unable to locate AppData.');
      }

      return xdg.dataHome;
    }

  Future<void> _loadFolder(String path) async {
    final Directory directory = Directory(path);
    final List<FileSystemEntity> entities;

    if (!directory.existsSync()) return;

    try {
      entities = await directory.list(recursive: true).toList();
    } catch (e) {
      logger.warning("Exception while listing applications for $path", e);
      return;
    }

    for (final FileSystemEntity entity in entities) {
      await _parseEntity(entity);
    }

    final Stream<FileSystemEvent> watcher = directory.watch();
    directoryWatchers.add(watcher.listen(_onDirectoryEvent));
  }

  Future<void> _parseEntity(FileSystemEntity entity) async {
    if (entity is! File) return;
    if (p.extension(entity.path) != ".desktop") return;

    final String content = await entity.readAsString();
    try {
      final DesktopEntry entry = DesktopEntry.fromIni(entity.path, content);
      if (entry.noDisplay == true || entry.hidden == true) return;

      // TryExec may be a bare program name; resolve it on $PATH (spec).
      final String? tryExec = entry.tryExec;
      if (tryExec != null && tryExec.isNotEmpty) {
        final bool available = Platform.isLinux
            ? _launcher.isAvailable(tryExec)
            : File(tryExec).existsSync();
        if (!available) return;
      }

      if (!shownIn(
        _desktops,
        onlyShowIn: entry.onlyShowIn ?? const [],
        notShowIn: entry.notShowIn ?? const [],
      )) {
        return;
      }

      if (entry.domainKey != null) {
        LangPacksService.current.warmup(entry.domain!);
      }

      entries[entity.path] = entry;
      notifyListeners();
    } catch (e) {
      logger.warning("Failed to parse desktop entry at '${entity.path}'");
      return;
    }
  }

  Future<void> _onDirectoryEvent(FileSystemEvent event) async {
    if (event.isDirectory) return;

    switch (event.type) {
      case FileSystemEvent.delete:
        entries.remove(event.path);
        notifyListeners();
      case FileSystemEvent.create:
      case FileSystemEvent.modify:
        await _parseEntity(File(event.path));
    }
  }

  @override
  Future<void> stop() async {
    for (final StreamSubscription watcher in directoryWatchers) {
      await watcher.cancel();
    }
  }
}

class _BuiltInApplicationService extends ApplicationService {
  final List<_BuiltinDesktopEntry> entries = [];
  final Map<DesktopEntry, Widget> builders = {};

  static const WindowEntry windowEntry = WindowEntry(
    features: [
      ResizeWindowFeature(),
      SurfaceWindowFeature(),
      FocusableWindowFeature(),
      ToolbarWindowFeature(),
    ],
    layoutInfo: FreeformLayoutInfo(
      position: Offset(32, 32),
      size: Size(1280, 720),
    ),
    properties: {
      ResizeWindowFeature.minSize: Size(480, 360),
      SurfaceWindowFeature.elevation: 4.0,
      SurfaceWindowFeature.shape: Constants.mediumShape,
      SurfaceWindowFeature.background: PangolinWindowSurface(),
      ToolbarWindowFeature.widget: PangolinWindowToolbar(
        barColor: Colors.transparent,
        textColor: Colors.black,
      ),
      ToolbarWindowFeature.size: 40.0,
    },
  );

  @override
  void start() {}

  @override
  _BuiltinDesktopEntry? getApp(String name) =>
      entries.firstWhereOrNull((e) => e.id == name);

  @override
  List<_BuiltinDesktopEntry> listApplications() => entries;

  @override
  void startApp(String name, {List<String> arguments = const []}) {
    final _BuiltinDesktopEntry? app = getApp(name);

    if (app == null) {
      logger.warning(
        "The specified app $name can't be opened as it doesn't exist",
      );
      return;
    }

    WindowManagerService.current.push(
      windowEntry.newInstance(
        content: app.content,
        overrideProperties: {
          WindowExtras.stableId: app.id,
          WindowEntry.title: app.name.main,
          WindowEntry.icon: app.icon != null
              ? AssetImage(
                  app.icon!.main.toResource().resolve().toString(),
                )
              : null,
        },
      ),
    );
  }

  @override
  void stop() {
    entries.clear();
    builders.clear();
  }
}

class _BuiltinDesktopEntry extends DesktopEntry {
  final Widget content;

  const _BuiltinDesktopEntry({
    required super.id,
    required this.content,
    required super.type,
    required super.name,
  });
}
