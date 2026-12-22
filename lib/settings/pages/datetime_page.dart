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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pangolin/core/time/timedate_client.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Time zone, network time and the clock, through systemd-timedated.
/// Every change is authorized by polkit, which may ask for a password.
class DateTimePage extends StatefulWidget {
  const DateTimePage({super.key});

  @override
  State<DateTimePage> createState() => _DateTimePageState();
}

class _DateTimePageState extends State<DateTimePage> {
  TimedateClient? _client;
  TimeSettings? _settings;
  Object? _error;
  bool _busy = false;
  StreamSubscription<void>? _changes;
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final TimedateClient? client = SettingsScope.of(context).timedate;
    if (client == _client) return;
    _client = client;
    _changes?.cancel();
    if (client != null) {
      _changes = client.changed.listen((_) => _load());
      _load();
    }
  }

  @override
  void dispose() {
    _tick.cancel();
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final TimeSettings settings = await _client!.read();
      if (mounted) {
        setState(() {
          _settings = settings;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(String verb, Future<void> Function() op) async {
    setState(() => _busy = true);
    await runSettingsAction(context, verb, op);
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: 'Date & Time',
      children: [
        SettingsSection(
          children: [
            ListTile(
              leading: const Icon(Icons.schedule_rounded),
              title: Text(
                DateFormat.yMMMMEEEEd().add_Hms().format(DateTime.now()),
              ),
            ),
          ],
        ),
        SettingsSection(children: _controls()),
      ],
    );
  }

  List<Widget> _controls() {
    if (_client == null) {
      return const [
        SettingsMessage('Date and time settings need systemd-timedated '
            '(Linux only).'),
      ];
    }
    if (_error != null) {
      return [
        SettingsMessage('systemd-timedated is not available: $_error',
            icon: Icons.error_outline_rounded),
      ];
    }
    final TimeSettings? s = _settings;
    if (s == null) {
      return const [ListTile(leading: SmallProgress(), title: Text('Loading…'))];
    }
    return [
      if (s.canNtp)
        SwitchListTile(
          secondary: const Icon(Icons.sync_rounded),
          title: const Text('Set the time automatically'),
          subtitle: Text(
            s.ntp
                ? (s.synchronized ? 'Synchronized' : 'Not synchronized yet')
                : 'Off',
          ),
          value: s.ntp,
          onChanged: _busy
              ? null
              : (on) => _run(
                    on ? 'turn on network time' : 'turn off network time',
                    () => _client!.setNtp(on),
                  ),
        )
      else
        const SettingsMessage('No network time service is installed '
            '(systemd-timesyncd or chrony).'),
      ListTile(
        leading: const Icon(Icons.public_rounded),
        title: const Text('Time zone'),
        subtitle: Text(s.timezone.isEmpty ? 'Not set' : s.timezone),
        trailing: const Icon(Icons.chevron_right_rounded),
        enabled: !_busy,
        onTap: () => _pickZone(s.timezone),
      ),
      ListTile(
        leading: const Icon(Icons.edit_calendar_rounded),
        title: const Text('Set the date and time'),
        subtitle: s.canSetTime
            ? null
            : const Text('Turn off automatic time first'),
        enabled: s.canSetTime && !_busy,
        onTap: _pickTime,
      ),
      if (s.localRtc)
        const SettingsMessage(
          'The hardware clock keeps local time (usually for dual boot '
          'with Windows).',
        ),
    ];
  }

  Future<void> _pickZone(String current) async {
    List<String> zones = const [];
    final bool ok = await runSettingsAction(
      context,
      'list time zones',
      () async => zones = await _client!.listTimezones(),
    );
    if (!ok || !mounted) return;
    if (zones.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No time zone data found (tzdata).')),
      );
      return;
    }
    final String? zone = await showDialog<String>(
      context: context,
      builder: (_) => TimezoneDialog(zones: zones, current: current),
    );
    if (zone == null || zone == current || !mounted) return;
    await _run('set the time zone', () => _client!.setTimezone(zone));
  }

  Future<void> _pickTime() async {
    final DateTime now = DateTime.now();
    final DateTime? date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now),
    );
    if (time == null || !mounted) return;
    final DateTime target = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    await _run('set the clock', () => _client!.setTime(target));
  }
}

/// Searchable list of time zones; pops the chosen one.
class TimezoneDialog extends StatefulWidget {
  final List<String> zones;
  final String current;

  const TimezoneDialog({required this.zones, required this.current, super.key});

  @override
  State<TimezoneDialog> createState() => _TimezoneDialogState();
}

class _TimezoneDialogState extends State<TimezoneDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final String q = _query.toLowerCase().replaceAll(' ', '_');
    final List<String> shown = q.isEmpty
        ? widget.zones
        : widget.zones.where((z) => z.toLowerCase().contains(q)).toList();
    return AlertDialog(
      title: const Text('Time zone'),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Search, e.g. Berlin',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (context, i) => ListTile(
                  dense: true,
                  title: Text(shown[i].replaceAll('_', ' ')),
                  selected: shown[i] == widget.current,
                  onTap: () => Navigator.of(context).pop(shown[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
