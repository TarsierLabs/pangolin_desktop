import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/dbus/errors.dart';

DBusMethodResponseException error(String name, [String? message]) =>
    DBusMethodResponseException(
      DBusMethodErrorResponse(name, [if (message != null) DBusString(message)]),
    );

void main() {
  test('polkit and bus errors read as plain sentences', () {
    expect(describeError(error('org.freedesktop.DBus.Error.AccessDenied')),
        'You are not allowed to do this.');
    expect(
      describeError(
          error('org.freedesktop.DBus.Error.InteractiveAuthorizationRequired')),
      contains('no authentication agent'),
    );
    expect(describeError(error('org.freedesktop.DBus.Error.ServiceUnknown')),
        'The system service is not running.');
    expect(describeError(error('org.bluez.Error.Failed', 'Page Timeout')),
        'Page Timeout');
    expect(describeError(error('org.example.Error.Empty')),
        'org.example.Error.Empty');
  });

  test('Dart errors use their message', () {
    expect(describeError(StateError('No adapter')), 'No adapter');
    expect(describeError(UnsupportedError('Not here')), 'Not here');
  });
}
