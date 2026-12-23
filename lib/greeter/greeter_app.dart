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
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/greeter/greeter_controller.dart';
import 'package:pangolin/greeter/greeter_view.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:zenit_ui/zenit_ui.dart';

/// The greeter's backend on this machine. greetd passes its socket in
/// `GREETD_SOCK`; without it the greeter cannot log anybody in.
GreeterBackend greeterBackendForPlatform() {
  if (kIsWeb || !Platform.isLinux) {
    return GreeterBackend(sessions: () async => const [], exit: () {});
  }
  final String? socket = Platform.environment['GREETD_SOCK'];
  return GreeterBackend(
    connect: socket == null || socket.isEmpty
        ? null
        : () async => GreetdClient(await SocketGreetdConnection.connect(socket)),
    users: AccountsClient(DBusBus.system()).listUsers,
    power: SessionController(DBusLogindTransport()),
    sessions: loadLoginSessions,
    exit: () => exit(0),
  );
}

/// Entry point of the greeter (`pangolin_desktop --greeter`), run by
/// greetd as its unprivileged greeter user inside the cage compositor.
void runGreeter(List<String> args) {
  setupLogger(Level.ALL, Level.OFF);
  runApp(GreeterApp(backend: greeterBackendForPlatform()));
}

class GreeterApp extends StatefulWidget {
  final GreeterBackend backend;

  const GreeterApp({required this.backend, super.key});

  @override
  State<GreeterApp> createState() => _GreeterAppState();
}

class _GreeterAppState extends State<GreeterApp> {
  late final GreeterController _controller = GreeterController(widget.backend);

  @override
  void initState() {
    super.initState();
    unawaited(_controller.start());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The greeter user's own GSettings (system defaults from /etc/dconf),
    // so an administrator can turn on large text or high contrast here.
    return AccessibilityScope(
      child: Builder(
        builder: (context) => MaterialApp(
          title: 'Tarsier',
          debugShowCheckedModeBanner: false,
          theme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: TarsierColors.green),
          builder: accessibilityBuilder,
          home: GreeterView(controller: _controller),
        ),
      ),
    );
  }
}
