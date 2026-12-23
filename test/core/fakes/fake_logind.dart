import 'package:dbus/dbus.dart';
import 'package:pangolin/core/session/session_controller.dart';

class FakeLogind implements LogindTransport {
  final Map<String, String> answers;
  final Set<String> failing;
  final List<String> calls = [];

  FakeLogind(this.answers, {this.failing = const {}});

  @override
  Future<String> callManagerForString(String method) async {
    calls.add(method);
    if (failing.contains(method)) throw Exception('no logind');
    return answers[method] ?? 'na';
  }

  @override
  Future<void> callManagerInteractive(
    String method, {
    required bool interactive,
  }) async {
    calls.add('$method(interactive: $interactive)');
  }

  @override
  Future<void> callOwnSession(String method, [List<DBusValue> args = const []]) async {
    calls.add(
      args.isEmpty
          ? 'Session.$method'
          : 'Session.$method(${args.map((a) => a.toNative()).join(', ')})',
    );
  }

  @override
  Future<void> close() async {}
}
