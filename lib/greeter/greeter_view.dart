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
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/greeter/greeter_controller.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';

/// The login screen: a clock, the user list (or a user name field), PAM's
/// questions, the session choice and power buttons.
class GreeterView extends StatelessWidget {
  final GreeterController controller;

  const GreeterView({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [TarsierColors.forest, TarsierColors.forestDeep],
          ),
        ),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Stack(
            children: [
              // The default Tarsier wallpaper, from the same bundle; the
              // gradient above shows if it cannot be loaded.
              Positioned.fill(
                child: Image.asset(
                  'assets/images/wallpapers/tarsier-canopy.png',
                  fit: BoxFit.cover,
                  cacheWidth: 1920,
                  excludeFromSemantics: true,
                  errorBuilder: (context, error, stack) => const SizedBox(),
                ),
              ),
              const Positioned(
                left: 24,
                bottom: 20,
                child: TarsierLockup(height: 32, textColor: Colors.white),
              ),
              const Positioned(top: 48, left: 0, right: 0, child: GreeterClock()),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Card(
                    margin: const EdgeInsets.all(24),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: AnimatedSize(
                        duration: motionDuration(context, const Duration(milliseconds: 150)),
                        child: _body(context),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 16,
                bottom: 16,
                child: Row(
                  children: [
                    if (controller.sessions.length > 1) _SessionMenu(controller: controller),
                    for (final (PowerAction action, IconData icon, String label) in const [
                      (PowerAction.reboot, Icons.restart_alt_rounded, 'Restart'),
                      (PowerAction.powerOff, Icons.power_settings_new_rounded, 'Shut Down'),
                    ])
                      if (controller.powerActions[action]?.isOffered ?? false)
                        IconButton(
                          tooltip: label,
                          color: Colors.white,
                          icon: Icon(icon),
                          onPressed: () => controller.performPower(action),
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

  Widget _body(BuildContext context) {
    if (!controller.loaded) {
      return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
    }
    if (!controller.available) {
      return const _Message(
        icon: Icons.error_outline_rounded,
        text: 'The login service (greetd) is not available, so nobody can log in from here. '
            'Switch to a text console with Ctrl+Alt+F2.',
      );
    }
    return switch (controller.stage) {
      GreeterStage.users => _UserChooser(controller: controller),
      GreeterStage.prompt => _PromptForm(controller: controller, prompt: controller.prompt!),
      GreeterStage.busy => _Waiting(controller: controller, text: 'Checking…'),
      GreeterStage.starting => _Waiting(controller: controller, text: 'Starting ${controller.session?.name ?? ''}…'),
    };
  }
}

class GreeterClock extends StatefulWidget {
  const GreeterClock({super.key});

  @override
  State<GreeterClock> createState() => _GreeterClockState();
}

class _GreeterClockState extends State<GreeterClock> {
  late DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final MaterialLocalizations l = MaterialLocalizations.of(context);
    final bool h24 = MediaQuery.alwaysUse24HourFormatOf(context);
    return Column(
      children: [
        Text(
          l.formatTimeOfDay(TimeOfDay.fromDateTime(_now), alwaysUse24HourFormat: h24),
          style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w300),
        ),
        Text(l.formatFullDate(_now), style: const TextStyle(color: Colors.white70, fontSize: 18)),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Message({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 40),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
      ],
    );
  }
}

class _ErrorLine extends StatelessWidget {
  final String? error;

  const _ErrorLine(this.error);

  @override
  Widget build(BuildContext context) {
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    );
  }
}

String _initials(String name) {
  final List<String> words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  return words.take(2).map((w) => w.characters.first.toUpperCase()).join();
}

class _UserChooser extends StatefulWidget {
  final GreeterController controller;

  const _UserChooser({required this.controller});

  @override
  State<_UserChooser> createState() => _UserChooserState();
}

class _UserChooserState extends State<_UserChooser> {
  late final TextEditingController _name = TextEditingController(text: widget.controller.username ?? '');
  late bool _typing = widget.controller.users.isEmpty;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final GreeterController c = widget.controller;
    if (!_typing) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Choose a user', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final UserAccount user in c.users)
                  ListTile(
                    leading: CircleAvatar(child: Text(_initials(user.displayName))),
                    title: Text(user.displayName),
                    subtitle: user.realName.isNotEmpty ? Text(user.userName) : null,
                    onTap: () => c.login(user.userName),
                  ),
              ],
            ),
          ),
          TextButton(onPressed: () => setState(() => _typing = true), child: const Text('Other user…')),
          _ErrorLine(c.error),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Log in', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(
              labelText: 'User name', hintText: 'User name', prefixIcon: Icon(Icons.person_outline_rounded)),
          onSubmitted: c.login,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (c.users.isNotEmpty)
              TextButton(onPressed: () => setState(() => _typing = false), child: const Text('Back')),
            const Spacer(),
            FilledButton(onPressed: () => c.login(_name.text), child: const Text('Next')),
          ],
        ),
        _ErrorLine(c.error),
      ],
    );
  }
}

class _PromptForm extends StatefulWidget {
  final GreeterController controller;
  final GreetdAuthMessage prompt;

  const _PromptForm({required this.controller, required this.prompt});

  @override
  State<_PromptForm> createState() => _PromptFormState();
}

class _PromptFormState extends State<_PromptForm> {
  final TextEditingController _answer = TextEditingController();

  @override
  void didUpdateWidget(covariant _PromptForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.prompt, widget.prompt)) _answer.clear();
  }

  @override
  void dispose() {
    _answer.clear(); // do not keep the secret around longer than needed
    _answer.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _answer.text;
    _answer.clear();
    widget.controller.answer(value);
  }

  @override
  Widget build(BuildContext context) {
    final GreeterController c = widget.controller;
    final bool secret = widget.prompt.type == GreetdPromptType.secret;
    final String label = widget.prompt.message.trim().replaceFirst(RegExp(r':$'), '');
    final String fieldLabel = label.isEmpty ? (secret ? 'Password' : 'Answer') : label;
    // Show the account's real name, as the user list does, when it is known.
    final String name = c.username ?? '';
    final UserAccount? account = c.users.where((u) => u.userName == name).firstOrNull;
    final String shown = account?.displayName ?? name;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(child: Text(_initials(shown))),
          title: Text(shown),
          subtitle: shown != name ? Text(name) : null,
        ),
        for (final String m in c.messages) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(m)),
        TextField(
          controller: _answer,
          autofocus: true,
          obscureText: secret,
          enableSuggestions: !secret,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: fieldLabel,
            hintText: fieldLabel,
            prefixIcon: Icon(secret ? Icons.lock_outline_rounded : Icons.edit_outlined),
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            TextButton(onPressed: c.back, child: const Text('Back')),
            const Spacer(),
            FilledButton(onPressed: _submit, child: const Text('Log In')),
          ],
        ),
        _ErrorLine(c.error),
      ],
    );
  }
}

class _Waiting extends StatelessWidget {
  final GreeterController controller;
  final String text;

  const _Waiting({required this.controller, required this.text});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(text),
      ],
    );
  }
}

class _SessionMenu extends StatelessWidget {
  final GreeterController controller;

  const _SessionMenu({required this.controller});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<LoginSession>(
      tooltip: 'Session',
      initialValue: controller.session,
      onSelected: controller.selectSession,
      itemBuilder: (_) => [
        for (final LoginSession s in controller.sessions) PopupMenuItem(value: s, child: Text(s.name)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.desktop_windows_rounded, color: Colors.white),
            const SizedBox(width: 8),
            Text(controller.session?.name ?? '', style: const TextStyle(color: Colors.white)),
          ],
        ),
      ),
    );
  }
}
