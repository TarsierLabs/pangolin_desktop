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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/taskbar/app_list.dart';
import 'package:pangolin/components/taskbar/taskbar.dart';
import 'package:pangolin/services/date_time.dart';
import 'package:pangolin/services/shell.dart';

/// The taskbar of a secondary output: the windows on that output and a
/// clock. The launcher, quick settings and notifications stay on the
/// primary panel, so this panel has no buttons that would open something
/// on another screen.
class SecondaryPanel extends StatelessWidget {
  const SecondaryPanel({super.key});

  @override
  Widget build(BuildContext context) {
    return Listener(
      // Like a click on the primary desktop: close any open shell overlay.
      onPointerDown: (_) => ShellService.current.dismissEverything(),
      behavior: HitTestBehavior.translucent,
      child: const Stack(
        children: [
          Taskbar(
            centerRelativeToScreen: true,
            center: [AppListElement()],
            trailing: [PanelClock()],
          ),
        ],
      ),
    );
  }
}

/// Read-only time, as on the primary panel's quick-settings button.
class PanelClock extends StatelessWidget {
  const PanelClock({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableServiceBuilder<DateTimeService>(
      builder: (context, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(
          child: Text(
            DateTimeService.current.formattedTime,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }
}
