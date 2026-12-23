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

import 'package:dbus/dbus.dart';

/// What the pairing agent needs from the user. Every request names the
/// device by its display name. Returning null or false refuses.
abstract interface class PairingUi {
  /// Legacy pairing: the user types the PIN shown on (or printed for) the
  /// device. 1–16 characters.
  Future<String?> requestPinCode(String device);

  /// The user types the 6-digit passkey shown on the device.
  Future<int?> requestPasskey(String device);

  /// The user checks that both screens show [passkey].
  Future<bool> confirmPasskey(String device, int passkey);

  /// "Just works" pairing: allow [device] to pair, with nothing to compare.
  Future<bool> authorizePairing(String device);

  /// An untrusted, paired device wants to use the service [uuid].
  Future<bool> authorizeService(String device, String uuid);

  /// Show [pin] for the user to type on [device] (e.g. a keyboard).
  void displayPinCode(String device, String pin);

  /// Show [passkey] for the user to type on [device]; [entered] digits
  /// have been typed so far.
  void displayPasskey(String device, int passkey, int entered);

  /// BlueZ cancelled the current request (timeout, device gone, or the
  /// device itself cancelled): close any prompt that is open.
  void cancel();
}

const String agentInterface = 'org.bluez.Agent1';
const String agentObjectPath = '/io/tarsier/Settings/BluetoothAgent';

/// `KeyboardDisplay` lets BlueZ pick the strongest method both sides
/// support: numeric comparison, passkey entry in either direction, or PINs.
const String agentCapability = 'KeyboardDisplay';

DBusMethodErrorResponse _rejected() =>
    DBusMethodErrorResponse('org.bluez.Error.Rejected', [const DBusString('Rejected by the user')]);

DBusMethodErrorResponse _canceled() =>
    DBusMethodErrorResponse('org.bluez.Error.Canceled', [const DBusString('Canceled')]);

/// A PIN typed by the user: 1–16 printable ASCII characters (BlueZ limit).
bool isValidPinCode(String pin) => RegExp(r'^[\x21-\x7E]{1,16}$').hasMatch(pin);

/// A passkey: 0–999999.
bool isValidPasskey(int passkey) => passkey >= 0 && passkey <= 999999;

/// Formats a passkey as the six digits both devices display.
String formatPasskey(int passkey) => passkey.toString().padLeft(6, '0');

class _Cancelled implements Exception {}

/// The `org.bluez.Agent1` method handler, separated from the D-Bus object so
/// it can be tested without a bus.
///
/// Only calls from bluetoothd itself are answered: [isTrustedSender] checks
/// the caller's unique name, so another process on the system bus cannot
/// make the user's screen show pairing prompts or read typed PINs.
class PairingAgent {
  final PairingUi ui;
  final Future<bool> Function(String? sender) isTrustedSender;
  final Future<String> Function(String devicePath) deviceName;

  Completer<void>? _cancel;

  PairingAgent({
    required this.ui,
    required this.isTrustedSender,
    required this.deviceName,
  });

  Future<DBusMethodResponse> handle(DBusMethodCall call) async {
    if (call.interface != agentInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    if (!await isTrustedSender(call.sender)) {
      return DBusMethodErrorResponse.accessDenied('Only bluetoothd may use this agent');
    }

    final List<DBusValue> v = call.values;
    bool sig(String s) => call.signature == DBusSignature(s);

    switch (call.name) {
      case 'Release':
      case 'Cancel':
        if (!sig('')) return DBusMethodErrorResponse.invalidArgs();
        _cancelPending();
        return DBusMethodSuccessResponse();

      case 'RequestPinCode':
        if (!sig('o')) return DBusMethodErrorResponse.invalidArgs();
        return await _ask(v[0], (name) async {
          final String? pin = await ui.requestPinCode(name);
          if (pin == null || !isValidPinCode(pin)) return null;
          return [DBusString(pin)];
        });

      case 'RequestPasskey':
        if (!sig('o')) return DBusMethodErrorResponse.invalidArgs();
        return await _ask(v[0], (name) async {
          final int? passkey = await ui.requestPasskey(name);
          if (passkey == null || !isValidPasskey(passkey)) return null;
          return [DBusUint32(passkey)];
        });

      case 'RequestConfirmation':
        if (!sig('ou')) return DBusMethodErrorResponse.invalidArgs();
        final int passkey = v[1].asUint32();
        return await _ask(v[0], (name) async => await ui.confirmPasskey(name, passkey) ? [] : null);

      case 'RequestAuthorization':
        if (!sig('o')) return DBusMethodErrorResponse.invalidArgs();
        return await _ask(v[0], (name) async => await ui.authorizePairing(name) ? [] : null);

      case 'AuthorizeService':
        if (!sig('os')) return DBusMethodErrorResponse.invalidArgs();
        final String uuid = v[1].asString();
        return await _ask(v[0], (name) async => await ui.authorizeService(name, uuid) ? [] : null);

      case 'DisplayPinCode':
        if (!sig('os')) return DBusMethodErrorResponse.invalidArgs();
        final String pin = v[1].asString();
        if (!isValidPinCode(pin)) return DBusMethodErrorResponse.invalidArgs();
        ui.displayPinCode(await deviceName(v[0].asObjectPath().value), pin);
        return DBusMethodSuccessResponse();

      case 'DisplayPasskey':
        if (!sig('ouq')) return DBusMethodErrorResponse.invalidArgs();
        ui.displayPasskey(
          await deviceName(v[0].asObjectPath().value),
          v[1].asUint32(),
          v[2].asUint16(),
        );
        return DBusMethodSuccessResponse();

      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  /// Runs one prompt. A newer request or BlueZ's Cancel ends the previous
  /// one with `Canceled`; refusing replies `Rejected`.
  Future<DBusMethodResponse> _ask(
    DBusValue device,
    Future<List<DBusValue>?> Function(String name) prompt,
  ) async {
    _cancelPending();
    final Completer<void> cancel = Completer<void>();
    _cancel = cancel;
    try {
      final String name = await deviceName(device.asObjectPath().value);
      final List<DBusValue>? reply = await Future.any([
        prompt(name),
        cancel.future.then<List<DBusValue>?>((_) => throw _Cancelled()),
      ]);
      return reply == null ? _rejected() : DBusMethodSuccessResponse(reply);
    } on _Cancelled {
      return _canceled();
    } finally {
      if (identical(_cancel, cancel)) _cancel = null;
    }
  }

  void _cancelPending() {
    final Completer<void>? pending = _cancel;
    _cancel = null;
    ui.cancel();
    if (pending != null && !pending.isCompleted) pending.complete();
  }
}

/// [PairingAgent] exported on a bus connection.
class PairingAgentObject extends DBusObject {
  final PairingAgent agent;

  PairingAgentObject(this.agent) : super(DBusObjectPath(agentObjectPath));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) =>
      agent.handle(methodCall);
}
