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

import 'package:flutter/material.dart';

/// A fixed caption above a field whose label cannot sit inside the box.
///
/// Fields are filled boxes whose label is a placeholder that disappears once
/// the field has a value (see `tarsierInputDecorationTheme`). A dropdown always
/// shows its selected value, so its label would never be seen: give it this
/// caption instead, and no `labelText`. The caption does not float or move.
/// Screen readers read it just before the field.
class FieldCaption extends StatelessWidget {
  final String text;
  final Widget child;

  const FieldCaption({super.key, required this.text, required this.child});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6),
          child: Text(
            text,
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.75)),
          ),
        ),
        child,
      ],
    );
  }
}
