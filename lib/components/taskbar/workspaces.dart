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

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/core/workspaces/workspaces.dart';
import 'package:pangolin/services/workspaces.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

/// The workspace switcher: one button per workspace, the active one filled
/// with the accent. Scrolling over it switches to the previous or next
/// workspace. Hidden with fewer than two workspaces.
class WorkspaceSwitcher extends StatelessWidget {
  /// For tests; the running service otherwise.
  final WorkspaceService? service;

  const WorkspaceSwitcher({this.service, super.key});

  @override
  Widget build(BuildContext context) {
    final WorkspaceService? service = this.service ?? WorkspaceService.maybeCurrent;
    if (service == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final List<Workspace> workspaces = service.workspaces;
        if (workspaces.length < 2) return const SizedBox.shrink();
        final bool vertical = TaskbarScope.of(context).vertical;
        return Semantics(
          container: true,
          label: 'Workspaces',
          explicitChildNodes: true,
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
                _run(() => service.step(event.scrollDelta.dy > 0 ? 1 : -1));
              }
            },
            child: Padding(
              padding: vertical ? const EdgeInsets.symmetric(vertical: 4) : const EdgeInsets.symmetric(horizontal: 4),
              child: Flex(
                direction: vertical ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (int i, Workspace w) in workspaces.indexed)
                    _WorkspaceButton(
                      vertical: vertical,
                      workspace: w,
                      label: workspaceLabel(w, i),
                      onPressed: () => _run(() => service.activate(w)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static void _run(Future<void> Function() op) {
    unawaited(
      op().catchError((Object e) => ActionManager.reportFailure('switch workspace', e)),
    );
  }
}

/// What a workspace is called on its button and to screen readers: its own
/// name when the compositor gives one, otherwise its number.
String workspaceLabel(Workspace workspace, int index) =>
    workspace.name.trim().isNotEmpty ? workspace.name.trim() : '${index + 1}';

class _WorkspaceButton extends StatefulWidget {
  final Workspace workspace;
  final String label;
  final VoidCallback onPressed;
  final bool vertical;

  const _WorkspaceButton({
    required this.workspace,
    required this.label,
    required this.onPressed,
    this.vertical = false,
  });

  @override
  State<_WorkspaceButton> createState() => _WorkspaceButtonState();
}

class _WorkspaceButtonState extends State<_WorkspaceButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Workspace w = widget.workspace;
    // A short name fits the button; a long one shows only its first letters
    // and appears whole in the tooltip.
    final String text = widget.label.length <= 3 ? widget.label : widget.label.substring(0, 3);
    final Color fill = w.active ? scheme.primary : Colors.transparent;
    final Color foreground = w.active ? scheme.onPrimary : scheme.onSurface;

    return Tooltip(
      message: 'Workspace ${widget.label}${w.urgent ? ' (needs attention)' : ''}',
      child: Semantics(
        button: true,
        selected: w.active,
        label: 'Workspace ${widget.label}',
        hint: w.urgent ? 'Needs attention' : null,
        excludeSemantics: true,
        onTap: widget.onPressed,
        child: Padding(
          padding: widget.vertical ? const EdgeInsets.symmetric(vertical: 2) : const EdgeInsets.symmetric(horizontal: 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            child: Material(
              color: fill,
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadius.all(Radius.circular(buttonCornerRadius)),
                side: _focused
                    ? BorderSide(color: focusOutlineColor(scheme), width: focusOutlineWidth)
                    : w.active
                        ? BorderSide.none
                        : BorderSide(color: scheme.onSurface.withValues(alpha: 0.3)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: widget.onPressed,
                onFocusChange: (value) => setState(() => _focused = value),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        text,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: foreground,
                          fontWeight: w.active ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (w.urgent)
                      Positioned(
                        top: 3,
                        right: 3,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: scheme.error, shape: BoxShape.circle),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
