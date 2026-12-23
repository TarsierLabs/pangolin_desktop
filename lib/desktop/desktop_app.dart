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

import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor, ServiceBuilderWidget, ServiceEntry;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/desktop/desktop_items.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/files/browser_view.dart' show NameDialog;
import 'package:pangolin/services/icon.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:pangolin/widgets/resource/auto_image.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

/// What the desktop works with. Null members turn the matching commands
/// off.
class DesktopBackend {
  final String home;
  final String desktopDir;
  final FileActions? actions;
  final DesktopLayoutStore? layout;
  final ShellAppearanceClient? appearance;
  final ProcessRunner runner;
  final String? pathEnv;
  final Future<String?> Function(String path) read;

  /// Reload when the folder changes (inotify). Off in widget tests.
  final bool watch;

  const DesktopBackend({
    required this.home,
    required this.desktopDir,
    required this.read,
    this.actions,
    this.layout,
    this.appearance,
    this.runner = const SystemProcessRunner(),
    this.pathEnv,
    this.watch = true,
  });

  static Future<DesktopBackend> forPlatform() async {
    final Map<String, String> env = Platform.environment;
    final String home = env['HOME'] ?? '/';
    final String dir = desktopDirectory(home, await readTextFile(p.join(xdg.configHome.path, 'user-dirs.dirs')));
    if (kIsWeb || !Platform.isLinux) return DesktopBackend(home: home, desktopDir: dir, read: readTextFile);
    final String state = env['XDG_STATE_HOME'] ?? p.join(home, '.local', 'state');
    return DesktopBackend(
      home: home,
      desktopDir: dir,
      read: readTextFile,
      actions: FileActions(runner: const SystemProcessRunner(), pathEnv: env['PATH']),
      layout: DesktopLayoutStore(p.join(state, 'tarsier')),
      appearance: ShellAppearanceClient(DBusBus.session()),
      pathEnv: env['PATH'],
    );
  }

  /// Starts a bundled app (`tarsier-files`, `tarsier-settings`) with
  /// [args]; false when it is not installed.
  Future<bool> startTool(String name, List<String> args) async {
    final String? exe = findExecutable(name, pathEnv, runner.isExecutable);
    if (exe == null) return false;
    await runner.startDetached(exe, args);
    return true;
  }
}

/// Entry point of the desktop (`pangolin_desktop --desktop`).
Future<void> runDesktop(List<String> args) async {
  setupLogger(Level.ALL, Level.OFF);
  WidgetsFlutterBinding.ensureInitialized();
  final DesktopBackend backend = await DesktopBackend.forPlatform();
  runApp(
    ServiceBuilderWidget(
      services: const [ServiceEntry<IconService>(IconServiceFactory())],
      builder: (context, loaded, child) => loaded ? child! : const SizedBox.shrink(),
      child: DesktopApp(backend: backend),
    ),
  );
}

class DesktopApp extends StatefulWidget {
  final DesktopBackend backend;

  const DesktopApp({required this.backend, super.key});

  @override
  State<DesktopApp> createState() => _DesktopAppState();
}

class _DesktopAppState extends State<DesktopApp> {
  late final AppearanceController _appearance = AppearanceController(widget.backend.appearance)..start();

  @override
  void dispose() {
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
          final Color accent =
              (a == null ? null : BuiltinColor.getFromName(a.accentColor)?.value) ?? TarsierColors.green;
          return MaterialApp(
            title: 'Desktop',
            color: Colors.transparent,
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: DesktopView(backend: widget.backend),
          );
        },
      ),
    );
  }
}

/// The icon grid over the wallpaper.
class DesktopView extends StatefulWidget {
  static const double cellWidth = 104;
  static const double cellHeight = 108;
  static const Size cell = Size(cellWidth, cellHeight);
  static const double margin = 12;

  final DesktopBackend backend;

  /// The icon for an item; the icon theme's by default.
  final Widget Function(DesktopItem item, double size)? iconBuilder;

  const DesktopView({required this.backend, this.iconBuilder, super.key});

  @override
  State<DesktopView> createState() => DesktopViewState();
}

class DesktopViewState extends State<DesktopView> {
  DesktopBackend get b => widget.backend;
  final FocusNode _focus = FocusNode(debugLabel: 'Desktop');
  List<DesktopItem> _items = const [];
  Map<String, GridCell> _saved = {};
  Map<String, GridCell> _shown = {};
  final Set<String> _selected = {};
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _reloadTimer;
  String? _dragging;
  Offset _dragDelta = Offset.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    _saved = await b.layout?.load() ?? {};
    await reload();
    _startWatching();
  }

  void _startWatching() {
    if (!b.watch || _watch != null) return;
    final Directory dir = Directory(b.desktopDir);
    if (!dir.existsSync()) return;
    _watch = dir.watch().listen((_) {
      _reloadTimer?.cancel();
      _reloadTimer = Timer(const Duration(milliseconds: 250), () => unawaited(reload()));
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    _reloadTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final List<DesktopItem> items = await loadDesktopItems(b.desktopDir, b.read);
    if (!mounted) return;
    setState(() {
      _items = items;
      _selected.removeWhere((path) => !items.any((i) => i.path == path));
    });
  }

  List<DesktopItem> get _selection => _items.where((i) => _selected.contains(i.path)).toList();

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating, width: 480));
  }

  Future<void> _guard(String what, Future<void> Function() action) async {
    try {
      await action();
    } on FileOperationException catch (e) {
      _snack('Could not $what: ${e.message}');
    } on Exception catch (e) {
      _snack('Could not $what: $e');
    }
  }

  // --- actions --------------------------------------------------------------

  Future<void> open(DesktopItem item) => _guard('open ${item.label}', () async {
        final FileActions? a = b.actions;
        if (a == null) return;
        if (item.launcher) {
          await a.openWith(item.path, const []);
        } else if (item.entry.isDirectory) {
          if (!await b.startTool('tarsier-files', [item.path])) await a.open(item.path);
        } else {
          await a.open(item.path);
        }
      });

  Future<void> _rename(DesktopItem item) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => NameDialog(title: 'Rename', initial: item.name, action: 'Rename'),
    );
    if (name == null || name == item.name) return;
    await _guard('rename', () async {
      await renameEntry(item.path, name);
      // The icon keeps its place under the new name.
      final GridCell? cell = _shown[item.name];
      if (cell != null) {
        _saved = {..._shown}
          ..remove(item.name)
          ..[name] = cell;
        await b.layout?.save(_saved);
      }
      await reload();
    });
  }

  Future<void> _trash(List<DesktopItem> items) async {
    if (items.isEmpty || b.actions == null) return;
    await _guard('move to the trash', () async {
      await b.actions!.trash([for (final DesktopItem i in items) i.path]);
      await reload();
    });
  }

  Future<void> _newFolder() async {
    final String suggested = await uniqueName(b.desktopDir, 'New Folder');
    if (!mounted) return;
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => NameDialog(title: 'New Folder', initial: suggested, action: 'Create'),
    );
    if (name == null) return;
    await _guard('create the folder', () async {
      await Directory(b.desktopDir).create(recursive: true);
      await createFolder(b.desktopDir, name);
      _startWatching();
      await reload();
    });
  }

  Future<void> _openDesktopFolder() => _guard('open the Desktop folder', () async {
        await Directory(b.desktopDir).create(recursive: true);
        if (!await b.startTool('tarsier-files', [b.desktopDir])) await b.actions?.open(b.desktopDir);
      });

  Future<void> _arrangeByName() async {
    _saved = {};
    await b.layout?.save(_saved);
    setState(() {});
  }

  // --- menus ----------------------------------------------------------------

  RelativeRect _at(Offset position) {
    final RenderBox overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    return RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size);
  }

  Future<void> _desktopMenu(Offset position) async {
    final String? choice = await showMenu<String>(
      context: context,
      position: _at(position),
      items: [
        const PopupMenuItem(value: 'folder', child: Text('New Folder…')),
        const PopupMenuItem(value: 'files', child: Text('Open Desktop in Files')),
        if (b.actions != null) const PopupMenuItem(value: 'terminal', child: Text('Open Terminal Here')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'arrange', child: Text('Arrange Icons by Name')),
        const PopupMenuDivider(),
        if (b.appearance != null) const PopupMenuItem(value: 'wallpaper', child: Text('Change Wallpaper…')),
        const PopupMenuItem(value: 'display', child: Text('Display Settings')),
      ],
    );
    switch (choice) {
      case 'folder':
        await _newFolder();
      case 'files':
        await _openDesktopFolder();
      case 'terminal':
        await _guard('open a terminal', () async {
          await Directory(b.desktopDir).create(recursive: true);
          await b.actions!.openTerminal(b.desktopDir);
        });
      case 'arrange':
        await _arrangeByName();
      case 'wallpaper':
        await _guard('open the wallpaper picker', () => b.appearance!.showWallpaperPicker());
      case 'display':
        await _guard('open Settings', () async {
          if (!await b.startTool('tarsier-settings', ['--page=display'])) {
            throw const FileOperationException('Settings is not installed.');
          }
        });
    }
  }

  Future<void> _itemMenu(DesktopItem item, Offset position) async {
    if (!_selected.contains(item.path)) {
      setState(() => _selected
        ..clear()
        ..add(item.path));
    }
    final List<DesktopItem> sel = _selection;
    final String? choice = await showMenu<String>(
      context: context,
      position: _at(position),
      items: [
        PopupMenuItem(value: 'open', child: Text(item.launcher ? 'Start' : 'Open')),
        if (sel.length == 1) const PopupMenuItem(value: 'rename', child: Text('Rename…')),
        if (b.actions != null) const PopupMenuItem(value: 'trash', child: Text('Move to Trash')),
      ],
    );
    switch (choice) {
      case 'open':
        for (final DesktopItem i in sel) {
          await open(i);
        }
      case 'rename':
        await _rename(item);
      case 'trash':
        await _trash(sel);
    }
  }

  // --- selection, keyboard, dragging ----------------------------------------

  void _tap(DesktopItem item) {
    _focus.requestFocus();
    final bool add = HardwareKeyboard.instance.isControlPressed;
    setState(() {
      if (add) {
        if (!_selected.remove(item.path)) _selected.add(item.path);
      } else {
        _selected
          ..clear()
          ..add(item.path);
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final List<DesktopItem> sel = _selection;
    final LogicalKeyboardKey k = event.logicalKey;
    if (k == LogicalKeyboardKey.delete) {
      unawaited(_trash(sel));
    } else if (k == LogicalKeyboardKey.f2 && sel.length == 1) {
      unawaited(_rename(sel.single));
    } else if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && sel.isNotEmpty) {
      for (final DesktopItem i in sel) {
        unawaited(open(i));
      }
    } else if (k == LogicalKeyboardKey.keyA && HardwareKeyboard.instance.isControlPressed) {
      setState(() => _selected.addAll(_items.map((i) => i.path)));
    } else if (k == LogicalKeyboardKey.escape) {
      setState(_selected.clear);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _drop(DesktopItem item, int columns, int rows) async {
    final GridCell? from = _shown[item.name];
    final Offset delta = _dragDelta;
    setState(() {
      _dragging = null;
      _dragDelta = Offset.zero;
    });
    if (from == null) return;
    final GridCell to = GridCell(
      (from.column + (delta.dx / DesktopView.cell.width).round()).clamp(0, columns - 1),
      (from.row + (delta.dy / DesktopView.cell.height).round()).clamp(0, rows - 1),
    );
    if (to == from) return;
    // Whatever was there takes the dragged icon's old place.
    final Map<String, GridCell> next = {..._shown};
    final String? other = next.entries.where((e) => e.value == to).map((e) => e.key).firstOrNull;
    if (other != null) next[other] = from;
    next[item.name] = to;
    setState(() => _saved = next);
    await b.layout?.save(next);
  }

  // --- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: LayoutBuilder(
          builder: (context, constraints) {
            const Size cell = DesktopView.cell;
            final int columns = ((constraints.maxWidth - 2 * DesktopView.margin) / cell.width).floor();
            final int rows = ((constraints.maxHeight - 2 * DesktopView.margin) / cell.height).floor();
            _shown = arrangeIcons([for (final DesktopItem i in _items) i.name], _saved, columns, rows);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _focus.requestFocus();
                setState(_selected.clear);
              },
              onSecondaryTapUp: (d) {
                setState(_selected.clear);
                unawaited(_desktopMenu(d.globalPosition));
              },
              child: Stack(
                children: [
                  for (final DesktopItem item in _items)
                    if (_shown[item.name] case final GridCell c)
                      Positioned(
                        left: DesktopView.margin + c.column * cell.width + (_dragging == item.name ? _dragDelta.dx : 0),
                        top: DesktopView.margin + c.row * cell.height + (_dragging == item.name ? _dragDelta.dy : 0),
                        width: cell.width,
                        height: cell.height,
                        child: GestureDetector(
                          onTap: () => _tap(item),
                          onDoubleTap: () => unawaited(open(item)),
                          onSecondaryTapUp: (d) => unawaited(_itemMenu(item, d.globalPosition)),
                          onPanStart: (_) => setState(() {
                            _dragging = item.name;
                            _dragDelta = Offset.zero;
                          }),
                          onPanUpdate: (d) => setState(() => _dragDelta += d.delta),
                          onPanEnd: (_) => unawaited(_drop(item, columns, rows)),
                          child: DesktopIcon(
                            item: item,
                            selected: _selected.contains(item.path),
                            icon:
                                widget.iconBuilder?.call(item, 48) ?? AutoVisualResource(resource: item.icon, size: 48),
                          ),
                        ),
                      ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// An icon and its label, readable on any wallpaper.
class DesktopIcon extends StatelessWidget {
  final DesktopItem item;
  final bool selected;
  final Widget icon;

  const DesktopIcon({required this.item, required this.selected, required this.icon, super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Semantics(
      label: item.label,
      selected: selected,
      button: true,
      child: Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
        decoration: BoxDecoration(
          color: selected ? colors.primary.withValues(alpha: 0.45) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? colors.primary : Colors.transparent),
        ),
        child: Column(
          children: [
            SizedBox.square(dimension: 48, child: icon),
            const SizedBox(height: 4),
            Text(
              item.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                height: 1.2,
                shadows: [Shadow(blurRadius: 3, color: Colors.black87), Shadow(blurRadius: 1)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
