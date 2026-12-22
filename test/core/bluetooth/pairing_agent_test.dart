import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/bluetooth/pairing_agent.dart';

const String bluez = ':1.7';
const String dev = '/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF';

class FakeUi implements PairingUi {
  final List<String> log = [];
  String? pin = '1234';
  int? passkey = 123456;
  bool answer = true;

  /// When set, prompts wait on this instead of answering at once.
  Completer<void>? hold;

  Future<void> _wait() async {
    if (hold != null) await hold!.future;
  }

  @override
  Future<String?> requestPinCode(String device) async {
    log.add('pin $device');
    await _wait();
    return pin;
  }

  @override
  Future<int?> requestPasskey(String device) async {
    log.add('passkey $device');
    await _wait();
    return passkey;
  }

  @override
  Future<bool> confirmPasskey(String device, int passkey) async {
    log.add('confirm $device $passkey');
    await _wait();
    return answer;
  }

  @override
  Future<bool> authorizePairing(String device) async {
    log.add('authorize $device');
    await _wait();
    return answer;
  }

  @override
  Future<bool> authorizeService(String device, String uuid) async {
    log.add('service $device $uuid');
    await _wait();
    return answer;
  }

  @override
  void displayPinCode(String device, String pin) => log.add('show-pin $device $pin');

  @override
  void displayPasskey(String device, int passkey, int entered) =>
      log.add('show-passkey $device $passkey $entered');

  @override
  void cancel() => log.add('cancel');
}

DBusMethodCall call(String name, List<DBusValue> values, {String sender = bluez}) =>
    DBusMethodCall(sender: sender, interface: agentInterface, name: name, values: values);

void main() {
  late FakeUi ui;
  late PairingAgent agent;

  setUp(() {
    ui = FakeUi();
    agent = PairingAgent(
      ui: ui,
      isTrustedSender: (s) async => s == bluez,
      deviceName: (path) async => path == dev ? 'Headset' : path,
    );
  });

  Future<DBusMethodResponse> run(String name, List<DBusValue> values, {String sender = bluez}) =>
      agent.handle(call(name, values, sender: sender));

  test('only bluetoothd may call the agent', () async {
    final r = await run('RequestPinCode', [DBusObjectPath(dev)], sender: ':1.99');
    expect(r, isA<DBusMethodErrorResponse>());
    expect((r as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.AccessDenied');
    expect(ui.log, isEmpty);
  });

  test('wrong interface and unknown methods are refused', () async {
    final other = await agent.handle(
      DBusMethodCall(sender: bluez, interface: 'org.example', name: 'RequestPinCode', values: [DBusObjectPath(dev)]),
    );
    expect((other as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownInterface');
    final unknown = await run('Frobnicate', []);
    expect((unknown as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownMethod');
  });

  test('arguments are type-checked', () async {
    final r = await run('RequestConfirmation', [DBusObjectPath(dev), const DBusString('123456')]);
    expect((r as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    expect(ui.log, isEmpty);
  });

  test('RequestPinCode returns the typed PIN; invalid or none rejects', () async {
    final ok = await run('RequestPinCode', [DBusObjectPath(dev)]);
    expect((ok as DBusMethodSuccessResponse).values, [const DBusString('1234')]);
    expect(ui.log, contains('pin Headset'));

    ui.pin = 'x' * 17;
    final tooLong = await run('RequestPinCode', [DBusObjectPath(dev)]);
    expect((tooLong as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Rejected');

    ui.pin = null;
    final none = await run('RequestPinCode', [DBusObjectPath(dev)]);
    expect((none as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Rejected');
  });

  test('RequestPasskey returns a uint32 in range', () async {
    final ok = await run('RequestPasskey', [DBusObjectPath(dev)]);
    expect((ok as DBusMethodSuccessResponse).values, [const DBusUint32(123456)]);
    ui.passkey = 1000000;
    final bad = await run('RequestPasskey', [DBusObjectPath(dev)]);
    expect((bad as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Rejected');
  });

  test('confirmation, authorization and service prompts', () async {
    final yes = await run('RequestConfirmation', [DBusObjectPath(dev), const DBusUint32(42)]);
    expect(yes, isA<DBusMethodSuccessResponse>());
    expect(ui.log, contains('confirm Headset 42'));

    ui.answer = false;
    final no = await run('RequestAuthorization', [DBusObjectPath(dev)]);
    expect((no as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Rejected');

    final service = await run('AuthorizeService', [
      DBusObjectPath(dev),
      const DBusString('0000110b-0000-1000-8000-00805f9b34fb'),
    ]);
    expect((service as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Rejected');
    expect(ui.log, contains('service Headset 0000110b-0000-1000-8000-00805f9b34fb'));
  });

  test('display requests show the code and return at once', () async {
    expect(await run('DisplayPinCode', [DBusObjectPath(dev), const DBusString('0000')]),
        isA<DBusMethodSuccessResponse>());
    expect(
      await run('DisplayPasskey', [DBusObjectPath(dev), const DBusUint32(7), const DBusUint16(2)]),
      isA<DBusMethodSuccessResponse>(),
    );
    expect(ui.log, containsAll(['show-pin Headset 0000', 'show-passkey Headset 7 2']));

    final bad = await run('DisplayPinCode', [DBusObjectPath(dev), const DBusString('')]);
    expect((bad as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
  });

  test('Cancel ends a pending prompt with Canceled and closes the UI', () async {
    ui.hold = Completer<void>();
    final Future<DBusMethodResponse> pending =
        run('RequestConfirmation', [DBusObjectPath(dev), const DBusUint32(1)]);
    await Future<void>.delayed(Duration.zero);

    expect(await run('Cancel', []), isA<DBusMethodSuccessResponse>());
    final r = await pending;
    expect((r as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Canceled');
    expect(ui.log.last, 'cancel');
    ui.hold!.complete();
  });

  test('a new request supersedes the previous one', () async {
    ui.hold = Completer<void>();
    final Future<DBusMethodResponse> first = run('RequestPinCode', [DBusObjectPath(dev)]);
    await Future<void>.delayed(Duration.zero);
    final Future<DBusMethodResponse> second = run('RequestPasskey', [DBusObjectPath(dev)]);
    expect(((await first) as DBusMethodErrorResponse).errorName, 'org.bluez.Error.Canceled');
    ui.hold!.complete();
    expect(((await second) as DBusMethodSuccessResponse).values, [const DBusUint32(123456)]);
  });

  test('helpers', () {
    expect(isValidPinCode('0000'), isTrue);
    expect(isValidPinCode(''), isFalse);
    expect(isValidPinCode('12 34'), isFalse);
    expect(isValidPasskey(999999), isTrue);
    expect(isValidPasskey(-1), isFalse);
    expect(formatPasskey(42), '000042');
  });
}
