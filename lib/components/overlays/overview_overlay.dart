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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:pangolin/utils/extensions/extensions.dart';
import 'package:pangolin/utils/wm/wm.dart';
import 'package:pangolin/widgets/resource/auto_image.dart';
import 'package:pangolin/widgets/resource/image/image.dart';
import 'package:xdg_desktop/xdg_desktop.dart';
import 'package:yatl_flutter/yatl_flutter.dart';

/// Every open window, to switch to or close one.
class OverviewOverlay extends ShellOverlay {
  static const String overlayId = "overview";

  OverviewOverlay({super.key}) : super(id: overlayId);

  @override
  _OverviewOverlayState createState() => _OverviewOverlayState();
}

class _OverviewOverlayState extends ShellOverlayState<OverviewOverlay>
    with StateServiceListener<CustomizationService, OverviewOverlay> {
  WindowListService get _windowList => WindowListService.current;

  @override
  void initState() {
    super.initState();
    _windowList.addListener(_changed);
  }

  @override
  void dispose() {
    _windowList.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  FutureOr<void> requestShow(Map<String, dynamic> args) {
    controller.showing = true;
    animationController.value = 1;
  }

  @override
  FutureOr<void> requestDismiss(Map<String, dynamic> args) {
    controller.showing = false;
    animationController.value = 0;
  }

  void _dismiss() {
    ShellService.current.dismissEverything();
    setState(() {});
  }

  @override
  Widget buildChild(BuildContext context, CustomizationService service) {
    if (shouldHide) return const SizedBox();

    final WindowHierarchyController hierarchy = WindowHierarchy.of(context);
    final ThemeData theme = Theme.of(context);
    final List<ShellWindow> windows = _windowList.byFocus;

    return Positioned.fromRect(
      rect: hierarchy.wmBounds,
      child: GestureDetector(
        onTap: _dismiss,
        child: DecoratedBox(
          decoration: BoxDecoration(color: theme.colorScheme.surface),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainer),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    children: [
                      SizedBox(
                        height: 128,
                        width: 228,
                        child: Material(
                          color: Colors.transparent,
                          clipBehavior: Clip.antiAlias,
                          shape: Constants.smallShape.copyWith(
                            side: BorderSide(
                              color: theme.colorScheme.primary,
                              width: 2,
                            ),
                          ),
                          child: Tooltip(
                            message: 'Change wallpaper',
                            child: InkWell(
                              onTap: () {
                                _dismiss();
                                ShellService.current.showWallpaperPicker();
                              },
                              child: ResourceImage(
                                resource: service.wallpaper,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        windows.isEmpty
                            ? 'No open windows'
                            : windows.length == 1
                                ? '1 window'
                                : '${windows.length} windows',
                        style: theme.textTheme.titleMedium,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: GridView.extent(
                  padding: const EdgeInsets.all(24),
                  maxCrossAxisExtent: 280,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  childAspectRatio: 16 / 10,
                  children: [
                    for (final ShellWindow w in windows)
                      _WindowCard(
                        key: ValueKey(w.id),
                        window: w,
                        entry: _windowList.entryFor(w),
                        icon: _windowList.iconOf(w),
                        onActivate: () {
                          _dismiss();
                          _windowList.activate(w.id);
                        },
                        onClose: () => _windowList.close(w.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WindowCard extends StatelessWidget {
  final ShellWindow window;
  final DesktopEntry? entry;
  final ImageProvider? icon;
  final VoidCallback onActivate;
  final VoidCallback onClose;

  const _WindowCard({
    required this.window,
    required this.entry,
    required this.icon,
    required this.onActivate,
    required this.onClose,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? entryIcon = entry?.icon?.main;
    final Widget iconWidget = icon != null
        ? Image(image: icon!, width: 48, height: 48)
        : entryIcon != null
            ? AutoVisualResource(resource: entryIcon, size: 48)
            : const Icon(Icons.web_asset_rounded, size: 48);
    final String appName =
        entry?.name.resolve(context.locale) ?? window.appId;

    return Material(
      color: theme.colorScheme.surfaceContainer,
      shape: Constants.mediumShape.copyWith(
        side: window.activated
            ? BorderSide(color: theme.colorScheme.primary, width: 2)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onActivate,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Opacity(
                    opacity: window.minimized ? 0.5 : 1,
                    child: iconWidget,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    window.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (appName.isNotEmpty && appName != window.label)
                    Text(
                      window.minimized ? '$appName · minimized' : appName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Close window',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: onClose,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
