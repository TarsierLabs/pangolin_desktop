import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/taskbar_item.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/core/windows/panel_windows.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/shell_surface.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

/// Pinned apps and running apps (grouped by app), in the user's order.
///
/// With several panels (one per output), each lists the windows on its
/// output, and pinned apps are on the primary panel only.
class AppListElement extends StatefulWidget {
  const AppListElement({super.key});

  @override
  State<AppListElement> createState() => _AppListElementState();
}

class _AppListElementState extends State<AppListElement> {
  CustomizationService get customization => CustomizationService.current;
  WindowListService get windowList => WindowListService.current;
  ShellSurfaceService get surface => ShellSurfaceService.current;

  /// Group keys in display order; survives rebuilds so drag order sticks.
  final List<String> _order = [];

  @override
  void initState() {
    super.initState();
    customization.addListener(_changed);
    windowList.addListener(_changed);
    surface.addListener(_changed);
    ServiceManager.getService<ApplicationService>()?.addListener(_changed);
  }

  @override
  void dispose() {
    customization.removeListener(_changed);
    windowList.removeListener(_changed);
    surface.removeListener(_changed);
    ServiceManager.getService<ApplicationService>()?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ApplicationService? apps =
        ServiceManager.getService<ApplicationService>();

    final List<ShellPanel> panels = surface.panels;
    final int? viewId = View.maybeOf(context)?.viewId;
    final ShellPanel? panel = viewId == null ? null : surface.panelOf(viewId);
    final bool showPinned = panels.length <= 1 || panel == null || panel.primary;

    // Pinned apps that are installed, then running apps in opening order.
    final List<String> pinned = [
      if (showPinned)
        for (final String id in customization.pinnedApps)
          if (apps?.getApp(id) != null) id,
    ];
    final List<ShellWindow> here =
        windowsForPanel(windowList.windows, panel, panels);
    final Set<String> hereIds = {for (final ShellWindow w in here) w.id};
    final Map<String, List<ShellWindow>> running = {};
    for (final ShellWindow w in here) {
      running.putIfAbsent(windowList.groupKeyOf(w), () => []);
    }
    for (final String key in running.keys) {
      running[key] = [
        for (final ShellWindow w in windowList.windowsOf(key))
          if (hereIds.contains(w.id)) w,
      ];
    }

    final Set<String> present = {...pinned, ...running.keys};
    _order.removeWhere((k) => !present.contains(k));
    for (final String key in [...pinned, ...running.keys]) {
      if (!_order.contains(key)) _order.add(key);
    }

    return ReorderableListView.builder(
      shrinkWrap: true,
      scrollDirection: TaskbarScope.of(context).axis,
      buildDefaultDragHandles: false,
      proxyDecorator: (child, index, animation) => child,
      onReorderItem: (oldIndex, newIndex) {
        setState(() => _order.insert(newIndex, _order.removeAt(oldIndex)));

        // Keep the saved pin order in step with what the user sees.
        // Pins of apps that are not installed right now keep their place
        // at the end.
        final List<String> saved = customization.pinnedApps;
        final List<String> pinnedOrder = [
          ..._order.where(saved.contains),
          ...saved.where((k) => !_order.contains(k)),
        ];
        if (!listEquals(pinnedOrder, saved)) {
          customization.pinnedApps = pinnedOrder;
        }
      },
      itemCount: _order.length,
      itemBuilder: (context, index) {
        final String key = _order[index];
        final List<ShellWindow> windows = running[key] ?? const [];
        final DesktopEntry? entry = apps?.getApp(key) ??
            (windows.isEmpty ? null : windowList.entryFor(windows.first));
        return ReorderableDragStartListener(
          key: ValueKey(key),
          index: index,
          child: TaskbarItem(groupKey: key, entry: entry, windows: windows),
        );
      },
    );
  }
}
