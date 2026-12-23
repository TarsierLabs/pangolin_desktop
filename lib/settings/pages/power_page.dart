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
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Choices offered for the idle timeouts, in seconds (0 = never).
const List<int> idleChoices = [0, 60, 120, 300, 600, 900, 1800, 3600];

String describeIdle(int seconds) {
  if (seconds == 0) return 'Never';
  if (seconds % 3600 == 0) {
    final int h = seconds ~/ 3600;
    return h == 1 ? '1 hour' : '$h hours';
  }
  if (seconds % 60 == 0) {
    final int m = seconds ~/ 60;
    return m == 1 ? '1 minute' : '$m minutes';
  }
  return '$seconds seconds';
}

/// The dropdown entries for [current]: the standard choices plus [current]
/// itself when the file holds a value that is not one of them.
List<int> idleChoicesFor(int current) =>
    idleChoices.contains(current) ? idleChoices : ([...idleChoices, current]..sort());

/// Idle lock and screen-off timeouts (tarsier-idle / swayidle).
class PowerPage extends StatefulWidget {
  const PowerPage({super.key});

  @override
  State<PowerPage> createState() => _PowerPageState();
}

class _PowerPageState extends State<PowerPage> {
  IdleConfig? _config;
  Object? _loadError;
  bool _saving = false;
  IdleConfigStore? _store;
  bool _hasLid = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final IdleConfigStore? store = SettingsScope.of(context).idle;
    if (store != _store) {
      _store = store;
      _load();
      SettingsScope.of(context).lidPresent?.call().then((v) {
        if (mounted && v != _hasLid) setState(() => _hasLid = v);
      }, onError: (Object _) {});
    }
    SessionService.current.refreshLock();
  }

  Future<void> _load() async {
    final IdleConfigStore? store = _store;
    if (store == null) return;
    try {
      final IdleConfig config = await store.load();
      if (mounted) setState(() => _config = config);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _save(IdleConfig config) async {
    final IdleConfig? previous = _config;
    setState(() {
      _config = config;
      _saving = true;
    });
    final bool ok = await runSettingsAction(
      context,
      'save the idle settings',
      () => _store!.save(config),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!ok) _config = previous;
    });
  }

  @override
  Widget build(BuildContext context) {
    final SessionService session = SessionService.current;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        return SettingsPage(
          title: 'Power & Lock',
          children: [
            SettingsSection(
              title: 'When idle',
              children: _idle(session),
            ),
            if (session.canLock)
              SettingsSection(
                children: [
                  ListTile(
                    leading: const Icon(Icons.lock_rounded),
                    title: const Text('Lock the screen now'),
                    onTap: () => runSettingsAction(
                      context,
                      'lock the screen',
                      session.lock,
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  List<Widget> _idle(SessionService session) {
    if (_store == null) {
      return const [
        SettingsMessage('Idle settings are only available in a Tarsier '
            'session on Linux.'),
      ];
    }
    if (_loadError != null) {
      return [SettingsMessage('Could not read the idle settings: $_loadError')];
    }
    final IdleConfig? config = _config;
    if (config == null) {
      return const [ListTile(leading: SmallProgress(), title: Text('Loading…'))];
    }
    return [
      if (!session.canLock)
        const SettingsMessage(
          'The idle service (tarsier-idle) is not running: these settings '
          'apply when it starts.',
          icon: Icons.warning_amber_rounded,
        ),
      _choice(
        icon: Icons.lock_clock_rounded,
        title: 'Lock the screen after',
        value: config.lockAfter,
        onChanged: (v) => _save(config.copyWith(lockAfter: v)),
      ),
      _choice(
        icon: Icons.desktop_access_disabled_rounded,
        title: 'Turn the screen off after',
        value: config.screenOffAfter,
        onChanged: (v) => _save(config.copyWith(screenOffAfter: v)),
      ),
      _choice(
        icon: Icons.bedtime_rounded,
        title: 'Suspend after',
        value: config.suspendAfter,
        onChanged: (v) => _save(config.copyWith(suspendAfter: v)),
      ),
      if (_hasLid)
        ListTile(
          leading: const Icon(Icons.laptop_rounded),
          title: const Text('When the lid is closed'),
          trailing: DropdownButton<LidCloseAction>(
            value: config.lidClose,
            onChanged: _saving
                ? null
                : (v) {
                    if (v != null && v != config.lidClose) _save(config.copyWith(lidClose: v));
                  },
            items: const [
              DropdownMenuItem(value: LidCloseAction.suspend, child: Text('Suspend')),
              DropdownMenuItem(value: LidCloseAction.lock, child: Text('Lock the screen')),
              DropdownMenuItem(value: LidCloseAction.nothing, child: Text('Do nothing')),
            ],
          ),
        ),
    ];
  }

  Widget _choice({
    required IconData icon,
    required String title,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: DropdownButton<int>(
        value: value,
        onChanged: _saving
            ? null
            : (v) {
                if (v != null && v != value) onChanged(v);
              },
        items: [
          for (final int s in idleChoicesFor(value))
            DropdownMenuItem(value: s, child: Text(describeIdle(s))),
        ],
      ),
    );
  }
}
