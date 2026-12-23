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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/services/taskbar_prefs.dart';
import 'package:pangolin/widgets/separated_flex.dart';
import 'package:pangolin/widgets/shell/input_region.dart';
import 'package:pangolin/widgets/surface/surface_layer.dart';

/// The taskbar, on the edge chosen in Settings › Appearance. With
/// auto-hide it slides off the screen and comes back when the pointer
/// touches that edge or a panel opens.
class Taskbar extends StatefulWidget {
  final List<Widget> leading;
  final List<Widget> center;
  final List<Widget> trailing;
  final bool centerRelativeToScreen;

  /// True while a shell panel is open: an auto-hiding bar stays on screen.
  final ValueListenable<bool>? panelOpen;

  /// For tests; the running service otherwise.
  final TaskbarPrefsService? prefs;

  const Taskbar({
    this.leading = const [],
    this.center = const [],
    this.trailing = const [],
    this.centerRelativeToScreen = false,
    this.panelOpen,
    this.prefs,
    super.key,
  });

  @override
  State<Taskbar> createState() => _TaskbarState();
}

class _TaskbarState extends State<Taskbar> with SingleTickerProviderStateMixin {
  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  late final TaskbarVisibility _visibility = TaskbarVisibility(
    autoHide: _prefs?.autoHide ?? false,
    schedule: (delay, callback) => Timer(delay, callback),
    cancel: (handle) => (handle as Timer).cancel(),
  );
  bool _barHover = false;
  bool _stripHover = false;

  TaskbarPrefsService? get _prefs => widget.prefs ?? TaskbarPrefsService.maybeCurrent;

  @override
  void initState() {
    super.initState();
    _prefs?.addListener(_prefsChanged);
    widget.panelOpen?.addListener(_panelChanged);
    _visibility.addListener(_visibilityChanged);
    _panelChanged();
  }

  @override
  void didUpdateWidget(Taskbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.panelOpen != widget.panelOpen) {
      oldWidget.panelOpen?.removeListener(_panelChanged);
      widget.panelOpen?.addListener(_panelChanged);
      _panelChanged();
    }
  }

  @override
  void dispose() {
    _prefs?.removeListener(_prefsChanged);
    widget.panelOpen?.removeListener(_panelChanged);
    _visibility.dispose();
    _slide.dispose();
    super.dispose();
  }

  void _prefsChanged() {
    _visibility.autoHide = _prefs?.autoHide ?? false;
    setState(() {});
  }

  void _panelChanged() => _visibility.pinnedOpen = widget.panelOpen?.value ?? false;

  void _hover({bool? bar, bool? strip}) {
    _barHover = bar ?? _barHover;
    _stripHover = strip ?? _stripHover;
    _visibility.hovered = _barHover || _stripHover;
  }

  void _visibilityChanged() {
    final bool reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _slide.value = _visibility.shown ? 1 : 0;
    } else if (_visibility.shown) {
      _slide.forward();
    } else {
      _slide.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final TaskbarPosition position = _prefs?.position ?? TaskbarPosition.bottom;
    final bool autoHide = _prefs?.autoHide ?? false;
    final Size screen = MediaQuery.sizeOf(context);
    final Widget bar = _bar(context, position);
    return Positioned.fill(
      child: Stack(
        children: [
          // Under the bar: only the part of the edge the bar does not cover
          // while it is shown takes the pointer.
          if (autoHide)
            Positioned.fromRect(
              rect: revealStrip(screen, position),
              child: InputRegion(
                child: MouseRegion(
                  onEnter: (_) => _hover(strip: true),
                  onExit: (_) => _hover(strip: false),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          AnimatedBuilder(
            animation: _slide,
            builder: (context, child) => Positioned.fromRect(
              rect: taskbarRect(screen, position, shown: Curves.easeOut.transform(_slide.value)),
              child: child!,
            ),
            child: bar,
          ),
        ],
      ),
    );
  }

  Widget _bar(BuildContext context, TaskbarPosition position) {
    final Axis axis = position.axis;
    final bool vertical = position.vertical;
    final Widget gap = vertical ? const SizedBox(height: 4) : const SizedBox(width: 4);
    return TaskbarScope(
      position: position,
      child: MouseRegion(
        onEnter: (_) => _hover(bar: true),
        onExit: (_) => _hover(bar: false),
        child: InputRegion(
          child: SurfaceLayer(
            padding: vertical ? const EdgeInsets.symmetric(vertical: 4.0) : const EdgeInsets.symmetric(horizontal: 4.0),
            child: SizedBox.expand(
              child: Material(
                type: MaterialType.transparency,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Flex(
                        direction: axis,
                        children: [
                          SeparatedFlex(
                            axis: axis,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            separator: gap,
                            children: widget.leading,
                          ),
                          Expanded(
                            child: !widget.centerRelativeToScreen
                                ? Flex(
                                    direction: axis,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: widget.center,
                                  )
                                : const SizedBox.shrink(),
                          ),
                          SeparatedFlex(
                            axis: axis,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            separator: gap,
                            children: widget.trailing,
                          ),
                        ],
                      ),
                    ),
                    if (widget.centerRelativeToScreen)
                      Positioned.fill(
                        child: Flex(
                          direction: axis,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: widget.center,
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
