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

import 'dart:ui';

import 'package:flutter/widgets.dart';

/// Renders into every view the engine has: the implicit view gets
/// [primary], each other view (a secondary panel the runner made for
/// another output) gets [secondary]. Views come and go with outputs.
class ShellViews extends StatefulWidget {
  final WidgetBuilder primary;
  final Widget Function(BuildContext context, int viewId) secondary;

  const ShellViews({
    required this.primary,
    required this.secondary,
    super.key,
  });

  @override
  State<ShellViews> createState() => _ShellViewsState();
}

class _ShellViewsState extends State<ShellViews> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Also called when a view is added or removed.
  @override
  void didChangeMetrics() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final PlatformDispatcher dispatcher = WidgetsBinding.instance.platformDispatcher;
    final List<FlutterView> views = dispatcher.views.toList()
      ..sort((a, b) => a.viewId.compareTo(b.viewId));
    final FlutterView? primary = dispatcher.implicitView ??
        (views.isEmpty ? null : views.first);

    return ViewCollection(
      views: [
        for (final FlutterView view in views)
          View(
            key: ValueKey(view.viewId),
            view: view,
            child: Builder(
              builder: (context) => view == primary
                  ? widget.primary(context)
                  : widget.secondary(context, view.viewId),
            ),
          ),
      ],
    );
  }
}
