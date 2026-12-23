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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/services/shell.dart';

typedef ArgsBuilder = Map<String, dynamic> Function();

class TaskbarElement extends StatefulWidget {
  final Widget child;
  final String? overlayID;
  final ArgsBuilder? buildShowArgs;
  final double? width;
  final double? height;
  final bool shrinkWrap;
  final double? iconSize;

  /// What a screen reader announces; the button is icon-only.
  final String? semanticLabel;

  const TaskbarElement({
    super.key,
    required this.child,
    this.overlayID,
    this.buildShowArgs,
    this.width,
    this.height,
    this.shrinkWrap = false,
    this.iconSize,
    this.semanticLabel,
  });

  @override
  _TaskbarElementState createState() => _TaskbarElementState();
}

class _TaskbarElementState extends State<TaskbarElement> {
  bool _hover = false;
  bool _focus = false;

  void _activate() => ShellService.current.toggleOverlay(
        widget.overlayID!,
        args: widget.buildShowArgs?.call() ?? const {},
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accentColor = theme.colorScheme.secondary;
    final darkMode = theme.brightness == Brightness.dark;

    final minSize = Size(
      !widget.shrinkWrap ? 40.0 : 0.0,
      !widget.shrinkWrap ? 40.0 : 0.0,
    );

    final bool enabled = widget.overlayID != null;
    // [width] runs along the bar and [height] across it: swapped on a
    // vertical bar.
    final bool vertical = TaskbarScope.of(context).vertical;
    final double? width = vertical ? widget.height : widget.width;
    final double? height = vertical ? widget.width : widget.height;
    final Widget element = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: width ?? minSize.width,
        minHeight: height ?? minSize.height,
        maxWidth: width ?? double.infinity,
        maxHeight: height ?? double.infinity,
      ),
      child: GestureDetector(
        onTap: enabled ? _activate : null,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (state) => setState(() => _hover = true),
          onExit: (state) => setState(() => _hover = false),
          child: Material(
            type: MaterialType.transparency,
            shape: Constants.smallShape,
            clipBehavior: Clip.antiAlias,
            child: ValueListenableBuilder<bool>(
              valueListenable: widget.overlayID != null
                  ? ShellService.current.getShowingNotifier(widget.overlayID!)
                  : ValueNotifier(false),
              builder: (context, showing, child) {
                return IconTheme.merge(
                  data: IconThemeData(
                    color: showing
                        ? accentColor.computeLuminance() < 0.3
                            ? const Color(0xffffffff)
                            : const Color(0xff000000)
                        : darkMode
                            ? const Color(0xffffffff)
                            : const Color(0xff000000),
                    size: widget.iconSize ?? 20,
                  ),
                  child: Material(
                    shape: Constants.smallShape,
                    clipBehavior: Clip.antiAlias,
                    color: _hover || _focus ? context.theme.hoverColor : Colors.transparent,
                    child: DefaultTextStyle(
                      style: TextStyle(
                        color: showing
                            ? accentColor.computeLuminance() < 0.3
                                ? const Color(0xffffffff)
                                : const Color(0xff000000)
                            : darkMode
                                ? const Color(0xffffffff)
                                : const Color(0xff000000),
                      ),
                      child: Material(
                        clipBehavior: Clip.antiAlias,
                        color: showing ? accentColor : Colors.transparent,
                        // A visible ring for keyboard focus.
                        shape: _focus
                            ? Constants.smallShape.copyWith(side: BorderSide(color: accentColor, width: 2))
                            : null,
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: widget.child,
            ),
          ),
        ),
      ),
    );

    if (!enabled) return element;
    // Tab reaches it; Enter or Space opens its overlay, as a click does.
    return ValueListenableBuilder<bool>(
      valueListenable: ShellService.current.getShowingNotifier(widget.overlayID!),
      builder: (context, showing, child) => Semantics(
        container: true,
        button: true,
        label: widget.semanticLabel,
        expanded: showing,
        onTap: _activate,
        child: child,
      ),
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _activate();
            return null;
          }),
        },
        child: ExcludeSemantics(child: element),
      ),
    );
  }
}
