/*
Copyright 2021 The dahliaOS Authors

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

import 'package:dahlia_shared/dahlia_shared.dart' show ServiceManager;
import 'package:flutter/material.dart';
import 'package:pangolin/components/desktop/wallpaper_picker.dart';
import 'package:pangolin/components/overlays/notifications/queue.dart';
import 'package:pangolin/components/taskbar/app_list.dart';
import 'package:pangolin/components/taskbar/launcher.dart';
import 'package:pangolin/components/taskbar/notifications.dart';
import 'package:pangolin/components/taskbar/overview.dart';
import 'package:pangolin/components/taskbar/quick_settings.dart';
import 'package:pangolin/components/taskbar/search.dart';
import 'package:pangolin/components/taskbar/show_desktop.dart';
import 'package:pangolin/components/taskbar/taskbar.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/components/taskbar/tray.dart';
import 'package:pangolin/components/taskbar/workspaces.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/taskbar_prefs.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:pangolin/widgets/shell/input_region.dart';

class Shell extends StatefulWidget {
  final List<ShellOverlay> overlays;

  const Shell({
    required this.overlays,
    super.key,
  });

  @override
  ShellState createState() => ShellState();
}

class ShellState extends State<Shell> with TickerProviderStateMixin {
  /// Takes the keyboard focus when a panel opens without focusing anything
  /// itself (opened with the pointer), so that Escape still closes it.
  final FocusNode _focus = FocusNode(debugLabel: 'Shell');
  final List<VoidCallback> _overlayListeners = [];

  /// Some panel is open: keeps an auto-hiding taskbar on screen.
  final ValueNotifier<bool> _panelOpen = ValueNotifier(false);
  WindowListService? _windows;
  String? _activeWindow;
  final Set<String> _knownWindows = {};

  @override
  void initState() {
    super.initState();
    ShellService.current.registerShell(this, widget.overlays);
    for (final ShellOverlay overlay in widget.overlays) {
      final ValueNotifier<bool> showing = ShellService.current.getShowingNotifier(overlay.id);
      void listener() {
        _panelOpen.value = ShellService.current.anyOverlayShown;
        if (showing.value) WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocusIfNone());
      }

      showing.addListener(listener);
      _overlayListeners.add(() => showing.removeListener(listener));
    }
    // A window that becomes active (opened with a shortcut, or focused by a
    // click) takes the keyboard away from the shell: close the panels so
    // they do not stay open over it.
    _windows = ServiceManager.getService<WindowListService>();
    _activeWindow = _windows?.active?.id;
    _knownWindows.addAll(_windows?.windows.map((w) => w.id) ?? const []);
    _windows?.addListener(_onWindowsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ShellService.current.notifyStartupComplete();
    });
  }

  @override
  void dispose() {
    for (final VoidCallback remove in _overlayListeners) {
      remove();
    }
    _windows?.removeListener(_onWindowsChanged);
    _focus.dispose();
    _panelOpen.dispose();
    super.dispose();
  }

  /// Focus somewhere inside the shell (a panel's search field, say) is
  /// kept; otherwise the primary focus is nothing or the route's scope,
  /// above this widget's Escape action.
  void _takeFocusIfNone() {
    if (!mounted || _focus.hasFocus) return;
    _focus.requestFocus();
  }

  void _onWindowsChanged() {
    final List<ShellWindow> windows = _windows?.windows ?? const [];
    final String? active = _windows?.active?.id;
    // While a panel is open the shell holds the keyboard, so a new window
    // is not activated: its appearing is what closes the panels.
    final bool opened = windows.any((w) => !_knownWindows.contains(w.id));
    final bool activated = active != null && active != _activeWindow;
    _knownWindows
      ..clear()
      ..addAll(windows.map((w) => w.id));
    _activeWindow = active;
    if ((opened || activated) && ShellService.current.anyOverlayShown) {
      ShellService.current.dismissEverything();
    }
  }

  void notify() {
    setState(() {});
  }

  void showInformativeDialog(String title, String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message, style: const TextStyle(fontFamily: "monospace")),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  void showWallpaperPicker() {
    showDialog(
      barrierColor: Colors.transparent,
      context: context,
      builder: (context) => const WallpaperPicker(),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Escape (DismissIntent in the app's default shortcuts) closes the open
    // panels while one of them, or the taskbar, has keyboard focus.
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) {
            ShellService.current.dismissEverything();
            return null;
          },
        ),
      },
      child: Focus(
        focusNode: _focus,
        skipTraversal: true,
        child: SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (event) {
                    ShellService.current.dismissEverything();
                  },
                  behavior: HitTestBehavior.translucent,
                ),
              ),
              Taskbar(
                panelOpen: _panelOpen,
                leading: const [
                  LauncherButton(),
                  SearchButton(),
                  OverviewButton(),
                  WorkspaceSwitcher(),
                ],
                centerRelativeToScreen: true,
                center: const [AppListElement()],
                trailing: const [
                  //TODO: here is the keyboard button
                  //KeyboardButton(),
                  TrayMenuButton(),
                  QuickSettingsButton(),
                  NotificationsButton(),
                  ShowDesktopButton(),
                ],
              ),
              ...widget.overlays,
              // Toasts by the end of the taskbar, as the notifications panel.
              ListenableBuilder(
                listenable: TaskbarPrefsService.maybeCurrent ?? _panelOpen,
                builder: (context, child) {
                  final PanelAnchor at = PanelAnchor.of(currentTaskbarPosition(), end: true);
                  return Positioned(
                    width: 420,
                    left: at.left,
                    top: at.top,
                    right: at.right,
                    bottom: at.bottom,
                    child: child!,
                  );
                },
                child: const InputRegion(child: NotificationQueue()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
