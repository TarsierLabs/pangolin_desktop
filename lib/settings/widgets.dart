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
import 'package:logging/logging.dart';
import 'package:pangolin/core/dbus/errors.dart';

final Logger _log = Logger('Settings');

/// Runs [op]; on failure logs it and tells the user "Could not [verb]: …"
/// in a snack bar (Settings has no notification center of its own).
/// Returns whether [op] succeeded.
Future<bool> runSettingsAction(
  BuildContext context,
  String verb,
  Future<void> Function() op,
) async {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await op();
    return true;
  } catch (e, stack) {
    _log.warning('Could not $verb', e, stack);
    messenger?.showSnackBar(
      SnackBar(content: Text('Could not $verb: ${describeError(e)}')),
    );
    return false;
  }
}

/// A page: title and a scrollable column of [children].
class SettingsPage extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final List<Widget> children;

  const SettingsPage({
    required this.title,
    required this.children,
    this.actions = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            ...actions,
          ],
        ),
        const SizedBox(height: 16),
        ...children,
      ],
    );
  }
}

/// A titled card of rows.
class SettingsSection extends StatelessWidget {
  final String? title;
  final List<Widget> children;

  const SettingsSection({this.title, required this.children, super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                title!,
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}

/// Explains why a page or section has nothing to control.
class SettingsMessage extends StatelessWidget {
  final IconData icon;
  final String text;

  const SettingsMessage(this.text, {this.icon = Icons.info_outline_rounded, super.key});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(text),
    );
  }
}

/// A read-only "label: value" row.
class SettingsValueTile extends StatelessWidget {
  final String label;
  final String value;
  final Widget? trailing;

  const SettingsValueTile(this.label, this.value, {this.trailing, super.key});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label),
      subtitle: SelectableText(value),
      trailing: trailing,
    );
  }
}

/// Progress indicator sized for a list tile's trailing slot.
class SmallProgress extends StatelessWidget {
  const SmallProgress({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}
