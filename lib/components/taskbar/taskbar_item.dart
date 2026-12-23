/*
Copyright 2021 The dahliaOS Authors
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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:pangolin/utils/extensions/extensions.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/context_menu.dart';
import 'package:pangolin/widgets/resource/auto_image.dart';
import 'package:xdg_desktop/xdg_desktop.dart';
import 'package:yatl_flutter/yatl_flutter.dart';

/// One app on the taskbar: pinned, running, or both.
class TaskbarItem extends StatefulWidget {
  /// [WindowListService.groupKeyOf] of the app's windows.
  final String groupKey;

  /// The installed app, if the windows could be matched to one.
  final DesktopEntry? entry;

  /// The app's windows, most recently focused first.
  final List<ShellWindow> windows;

  const TaskbarItem({
    required this.groupKey,
    required this.entry,
    required this.windows,
    super.key,
  });

  @override
  State<TaskbarItem> createState() => _TaskbarItemState();
}

class _TaskbarItemState extends State<TaskbarItem> {
  bool _hovering = false;

  WindowListService get _windows => WindowListService.current;

  bool get _running => widget.windows.isNotEmpty;

  bool get _focused => widget.windows.any((w) => w.activated && !w.minimized);

  String _name(BuildContext context) {
    final DesktopEntry? entry = widget.entry;
    if (entry != null) return entry.name.resolve(context.locale);
    if (widget.windows.isNotEmpty) return widget.windows.first.label;
    return widget.groupKey;
  }

  @override
  Widget build(BuildContext context) {
    final bool focused = _focused;
    final ThemeData theme = Theme.of(context);
    final String name = _name(context);
    final String tooltip = widget.windows.length == 1
        ? widget.windows.first.label
        : widget.windows.length > 1
            ? '$name (${widget.windows.length} windows)'
            : name;

    final TaskbarPosition position = TaskbarScope.of(context);
    final bool vertical = position.vertical;
    return Padding(
      padding: vertical
          ? const EdgeInsets.symmetric(horizontal: 3.0, vertical: 4.0)
          : const EdgeInsets.symmetric(horizontal: 4.0, vertical: 3.0),
      child: SizedBox(
        height: vertical ? 42 : 44,
        width: vertical ? 44 : 42,
        child: ContextMenu(
          entries: _menuEntries(context, name),
          child: Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 600),
            child: Material(
              borderRadius: BorderRadius.circular(4),
              color: focused ? theme.textTheme.bodyLarge?.color?.withValues(alpha: 0.2) : Colors.transparent,
              child: InkWell(
                onHover: (value) => setState(() => _hovering = value),
                borderRadius: BorderRadius.circular(4),
                onTap: () => _windows.clickGroup(widget.groupKey, widget.windows),
                child: Stack(
                  children: [
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6.0, 5, 6, 7),
                        child: _icon(),
                      ),
                    ),
                    _indicator(theme, position),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon() {
    final ImageProvider? windowIcon = _running ? _windows.iconOf(widget.windows.first) : null;
    if (windowIcon != null) return Image(image: windowIcon);
    final String? icon = widget.entry?.icon?.main;
    if (icon != null) return AutoVisualResource(resource: icon, size: 36);
    return const Icon(Icons.web_asset_rounded, size: 28);
  }

  /// On the side of the icon towards the screen edge.
  Widget _indicator(ThemeData theme, TaskbarPosition position) {
    // A short line when running, wider on hover, full width when focused.
    final double inset = !_running
        ? 21
        : _focused
            ? 4
            : _hovering
                ? 8
                : 14;
    final double thickness = _running ? 3 : 0;
    final bool vertical = position.vertical;
    return AnimatedPositioned(
      duration: motionDuration(context, const Duration(milliseconds: 150)),
      curve: Curves.ease,
      bottom: position == TaskbarPosition.bottom ? 1 : (vertical ? inset : null),
      top: position == TaskbarPosition.top ? 1 : (vertical ? inset : null),
      left: position == TaskbarPosition.left ? 1 : (vertical ? null : inset),
      right: position == TaskbarPosition.right ? 1 : (vertical ? null : inset),
      height: vertical ? null : thickness,
      width: vertical ? thickness : null,
      child: Material(
        borderRadius: BorderRadius.circular(2),
        color: theme.colorScheme.secondary,
      ),
    );
  }

  List<BaseContextMenuItem> _menuEntries(BuildContext context, String name) {
    final DesktopEntry? entry = widget.entry;
    final CustomizationService customization = CustomizationService.current;
    final List<ShellWindow> windows = widget.windows;
    final ShellWindow? recent = windows.isEmpty ? null : windows.first;

    return [
      if (entry != null)
        ContextMenuItem(
          leading: const Icon(Icons.open_in_new_rounded),
          child: Text(_running ? 'New window' : 'Open $name'),
          onTap: () => ApplicationService.current.startApp(entry.id),
        ),
      if (entry != null)
        ContextMenuItem(
          leading: const Icon(Icons.push_pin_outlined),
          child: Text(
            customization.pinnedApps.contains(entry.id) ? 'Unpin from taskbar' : 'Pin to taskbar',
          ),
          onTap: () => customization.togglePinnedApp(entry.id),
        ),
      if (windows.length > 1)
        SubmenuMenuItem(
          leading: const Icon(Icons.layers_outlined),
          menuChildren: [
            for (final ShellWindow w in windows)
              ContextMenuItem(
                leading: Icon(
                  w.activated ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: Text(w.label, overflow: TextOverflow.ellipsis),
                ),
                onTap: () => _windows.activate(w.id),
              ),
          ],
          child: const Text('Windows'),
        ),
      if (recent != null) ...[
        const ContextMenuDivider(),
        ContextMenuItem(
          leading: Icon(
            recent.minimized ? Icons.open_in_full_rounded : Icons.minimize_rounded,
          ),
          child: Text(recent.minimized ? 'Restore' : 'Minimize'),
          onTap: () => recent.minimized ? _windows.activate(recent.id) : _windows.setMinimized(recent.id, true),
        ),
        ContextMenuItem(
          leading: Icon(
            recent.maximized ? Icons.fullscreen_exit_rounded : Icons.crop_square_rounded,
          ),
          child: Text(recent.maximized ? 'Unmaximize' : 'Maximize'),
          onTap: () => _windows.setMaximized(recent.id, !recent.maximized),
        ),
        ContextMenuItem(
          leading: const Icon(Icons.close_rounded),
          child: Text(windows.length > 1 ? 'Close all windows' : 'Close window'),
          onTap: () {
            for (final ShellWindow w in windows) {
              _windows.close(w.id);
            }
          },
        ),
      ],
    ];
  }
}
