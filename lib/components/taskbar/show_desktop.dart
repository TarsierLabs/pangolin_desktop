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
import 'package:pangolin/services/window_list.dart';

class ShowDesktopButton extends StatefulWidget {
  const ShowDesktopButton({super.key});

  @override
  State<ShowDesktopButton> createState() => _ShowDesktopButtonState();
}

class _ShowDesktopButtonState extends State<ShowDesktopButton> {
  bool isHovered = false;

  @override
  Widget build(BuildContext context) {
    final bool vertical = TaskbarScope.of(context).vertical;
    return Tooltip(
      message: strings.desktop.miscShowDesktop,
      child: InkWell(
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        onHover: (hover) {
          setState(() {
            isHovered = hover;
          });
        },
        onTap: () {
          ShellService.current.dismissEverything();
          WindowListService.current.toggleShowDesktop();
        },
        child: SizedBox(
          width: vertical ? null : 16,
          height: vertical ? 16 : null,
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Container(
                height: vertical ? 2 : 20,
                width: vertical ? 20 : 2,
                color: isHovered
                    ? context.theme.textTheme.bodyLarge?.color
                    : Colors.transparent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
