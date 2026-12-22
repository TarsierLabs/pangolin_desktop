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

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';
import 'package:pangolin/core/session/session_controller.dart';

final Logger _log = Logger('Greeter');

/// What the greeter talks to. Every part is optional: without greetd the
/// greeter explains that it cannot log in; without accountsservice it asks
/// for a user name; without logind it shows no power buttons.
class GreeterBackend {
  /// Opens the connection to greetd (`GREETD_SOCK`). Null when the greeter
  /// was not started by greetd.
  final Future<GreetdClient> Function()? connect;

  /// The accounts to offer (accountsservice).
  final Future<List<UserAccount>> Function()? users;
  final SessionController? power;
  final Future<List<LoginSession>> Function() sessions;

  /// Called after greetd accepted the session: greetd starts it once the
  /// greeter has exited.
  final void Function() exit;

  const GreeterBackend({
    this.connect,
    this.users,
    this.power,
    required this.sessions,
    required this.exit,
  });
}

enum GreeterStage {
  /// Choose or type a user.
  users,

  /// PAM asked something ([GreeterController.prompt]).
  prompt,

  /// Waiting for greetd.
  busy,

  /// The session was accepted; the greeter is about to exit.
  starting,
}

/// A login name the greeter passes to greetd. PAM decides whether it
/// exists; this only keeps out what no account can be called.
bool isPlausibleLoginName(String name) =>
    name.isNotEmpty && name.length <= 256 && !RegExp(r'[\s:/\x00-\x1f\x7f]').hasMatch(name);

class GreeterController extends ChangeNotifier {
  final GreeterBackend _backend;
  GreetdClient? _client;
  bool _disposed = false;

  GreeterStage stage = GreeterStage.users;
  bool loaded = false;

  /// greetd is reachable; nothing can log in otherwise.
  bool available = false;
  List<UserAccount> users = const [];
  List<LoginSession> sessions = const [];
  LoginSession? session;
  Map<PowerAction, Capability> powerActions = const {};

  /// The user being logged in.
  String? username;

  /// The question PAM asked, while [stage] is [GreeterStage.prompt].
  GreetdAuthMessage? prompt;

  /// PAM's informational messages during this login.
  final List<String> messages = [];

  /// Why the last step failed, shown until the next step.
  String? error;

  GreeterController(this._backend);

  Future<void> start() async {
    final Future<GreetdClient> Function()? connect = _backend.connect;
    if (connect != null) {
      try {
        _client = await connect();
        available = true;
      } on Exception catch (e) {
        _log.warning('Cannot connect to greetd: $e');
      }
    }
    try {
      users = (await _backend.users?.call() ?? const <UserAccount>[]).where((u) => !u.locked).toList();
    } on Exception catch (e) {
      _log.info('No user list (accountsservice): $e');
    }
    try {
      sessions = await _backend.sessions();
    } on Exception catch (e) {
      _log.warning('Cannot read the installed sessions: $e');
    }
    session = sessions.isEmpty ? null : sessions.first;
    try {
      powerActions = await _backend.power?.queryCapabilities() ?? const {};
    } on Exception catch (e) {
      _log.info('No power actions (logind): $e');
    }
    loaded = true;
    _notify();
  }

  void selectSession(LoginSession value) {
    session = value;
    _notify();
  }

  /// Starts logging in [name].
  Future<void> login(String name) async {
    final GreetdClient? client = _client;
    if (client == null || stage == GreeterStage.busy || stage == GreeterStage.starting) return;
    final String trimmed = name.trim();
    if (!isPlausibleLoginName(trimmed)) {
      error = 'Enter a user name.';
      _notify();
      return;
    }
    username = trimmed;
    messages.clear();
    error = null;
    // A failure here means PAM refused the user itself: nothing to retry.
    await _run(() => client.createSession(trimmed), retryOnAuthFailure: false);
  }

  /// Answers [prompt].
  Future<void> answer(String response) async {
    final GreetdClient? client = _client;
    if (client == null || stage != GreeterStage.prompt) return;
    error = null;
    await _run(() => client.respond(response), retryOnAuthFailure: true);
  }

  /// Gives up this login and goes back to the user list.
  Future<void> back() async {
    if (stage == GreeterStage.busy || stage == GreeterStage.starting) return;
    await _cancel();
    stage = GreeterStage.users;
    prompt = null;
    error = null;
    messages.clear();
    _notify();
  }

  Future<void> performPower(PowerAction action) async {
    try {
      await _backend.power?.perform(action);
    } on Exception catch (e) {
      error = 'Could not ${action == PowerAction.reboot ? 'restart' : 'shut down'}: $e';
      _notify();
    }
  }

  Future<void> _cancel() async {
    try {
      await _client?.cancelSession();
    } on Exception catch (e) {
      _log.fine('cancel_session: $e');
    }
  }

  void _toUsers(String message) {
    error = message;
    prompt = null;
    stage = GreeterStage.users;
    _notify();
  }

  /// Runs one request and follows greetd's answers until the greeter has
  /// to wait for the user (a prompt), the session starts, or it failed.
  Future<void> _run(Future<GreetdResponse> Function() request, {required bool retryOnAuthFailure}) async {
    final GreetdClient client = _client!;
    stage = GreeterStage.busy;
    _notify();
    bool retried = !retryOnAuthFailure;
    try {
      GreetdResponse response = await request();
      while (true) {
        switch (response) {
          case GreetdAuthMessage(:final GreetdPromptType type, :final String message) when !type.needsAnswer:
            if (type == GreetdPromptType.error) {
              error = message;
            } else if (message.isNotEmpty) {
              messages.add(message);
            }
            response = await client.respond(null);
          case GreetdAuthMessage():
            prompt = response;
            stage = GreeterStage.prompt;
            _notify();
            return;
          case GreetdError(authFailed: true) when !retried:
            // Wrong password: start over for the same user, so the next
            // attempt needs only the password again.
            retried = true;
            await _cancel();
            error = 'That did not work. Try again.';
            response = await client.createSession(username!);
          case GreetdError(:final bool authFailed, :final String description):
            await _cancel();
            _toUsers(authFailed ? 'Login failed.' : (description.isEmpty ? 'Login failed.' : description));
            return;
          case GreetdSuccess():
            final LoginSession? chosen = session;
            if (chosen == null) {
              await _cancel();
              _toUsers('No desktop session is installed.');
              return;
            }
            stage = GreeterStage.starting;
            prompt = null;
            _notify();
            final GreetdResponse started = await client.startSession(chosen.command, env: chosen.environment);
            if (started is GreetdSuccess) {
              _backend.exit();
              return;
            }
            await _cancel();
            _toUsers(started is GreetdError && started.description.isNotEmpty
                ? started.description
                : 'The session could not be started.');
            return;
        }
      }
    } on Exception catch (e) {
      _log.warning('greetd: $e');
      _toUsers('Login is not available: the login service did not answer.');
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_client?.close());
    super.dispose();
  }
}
