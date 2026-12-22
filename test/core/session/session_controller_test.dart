import 'package:flutter_test/flutter_test.dart';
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
  Future<void> callOwnSession(String method) async {
    calls.add('Session.$method');
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('Capability.parse and isOffered', () {
    expect(Capability.parse('yes').isOffered, isTrue);
    expect(Capability.parse('challenge').isOffered, isTrue);
    expect(Capability.parse('no').isOffered, isFalse);
    expect(Capability.parse('na').isOffered, isFalse);
    expect(Capability.parse('garbage'), Capability.unknown);
  });

  test('queryCapabilities asks logind for every action', () async {
    final logind = FakeLogind({
      'CanPowerOff': 'yes',
      'CanReboot': 'challenge',
      'CanSuspend': 'no',
      'CanHibernate': 'na',
    });
    final caps = await SessionController(logind).queryCapabilities();

    expect(caps, {
      PowerAction.powerOff: Capability.yes,
      PowerAction.reboot: Capability.challenge,
      PowerAction.suspend: Capability.no,
      PowerAction.hibernate: Capability.na,
    });
  });

  test('a failing capability query becomes unknown, not an error', () async {
    final logind = FakeLogind({'CanPowerOff': 'yes'}, failing: {'CanReboot'});
    final caps = await SessionController(logind).queryCapabilities();
    expect(caps[PowerAction.powerOff], Capability.yes);
    expect(caps[PowerAction.reboot], Capability.unknown);
  });

  test('actions call the logind methods interactively', () async {
    final logind = FakeLogind({});
    final controller = SessionController(logind);

    await controller.perform(PowerAction.powerOff);
    await controller.perform(PowerAction.reboot);
    await controller.perform(PowerAction.suspend);
    await controller.perform(PowerAction.hibernate);
    await controller.lock();
    await controller.logout();

    expect(logind.calls, [
      'PowerOff(interactive: true)',
      'Reboot(interactive: true)',
      'Suspend(interactive: true)',
      'Hibernate(interactive: true)',
      'Session.Lock',
      'Session.Terminate',
    ]);
  });
}
