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

import 'package:flutter/widgets.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart';

/// Marks [child] as always clickable when the shell is a layer surface:
/// everything else on the desktop lets clicks through to app windows.
class InputRegion extends StatefulWidget {
  final Widget child;

  const InputRegion({required this.child, super.key});

  @override
  State<InputRegion> createState() => _InputRegionState();
}

class _InputRegionState extends State<InputRegion> {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    ShellInputRegions.instance.add(_key);
  }

  @override
  void dispose() {
    ShellInputRegions.instance.remove(_key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}

/// Global bounds of a registered key, or null if it isn't laid out.
Rect? globalBoundsOf(Object key) {
  if (key is! GlobalKey) return null;
  final RenderObject? object = key.currentContext?.findRenderObject();
  if (object is! RenderBox || !object.attached || !object.hasSize) return null;
  if (object.size.isEmpty) return null;
  return MatrixUtils.transformRect(
    object.getTransformTo(null),
    Offset.zero & object.size,
  );
}

/// The view (panel) a registered key is shown on; the primary one if it
/// is not mounted.
int viewIdOf(Object key) {
  if (key is! GlobalKey) return ShellModality.primaryView;
  final BuildContext? context = key.currentContext;
  if (context == null) return ShellModality.primaryView;
  return View.maybeOf(context)?.viewId ?? ShellModality.primaryView;
}

/// Feeds dialogs and other pop-up routes into [ShellModality]. Each panel's
/// navigator gets an observer with that panel's [viewId].
class ShellModalityObserver extends NavigatorObserver {
  final int viewId;

  ShellModalityObserver({this.viewId = ShellModality.primaryView});

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) {
      ShellModality.instance.enter(route, viewId: viewId);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      ShellModality.instance.leave(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      ShellModality.instance.leave(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) ShellModality.instance.leave(oldRoute);
    if (newRoute is PopupRoute) {
      ShellModality.instance.enter(newRoute, viewId: viewId);
    }
  }
}
