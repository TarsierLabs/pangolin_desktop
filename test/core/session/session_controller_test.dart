import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/session/session_controller.dart';

import '../fakes/fake_logind.dart';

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
