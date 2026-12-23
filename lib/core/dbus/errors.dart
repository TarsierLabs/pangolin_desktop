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

import 'package:dbus/dbus.dart';

/// A one-line reason for [error], fit to show to the user.
String describeError(Object error) {
  if (error is DBusMethodResponseException) {
    switch (error.errorName) {
      case 'org.freedesktop.DBus.Error.AccessDenied':
      case 'org.freedesktop.PolicyKit1.Error.NotAuthorized':
        return 'You are not allowed to do this.';
      case 'org.freedesktop.DBus.Error.InteractiveAuthorizationRequired':
        // polkit wanted to ask for a password but no agent answered.
        return 'Authentication is required, but no authentication agent '
            'is running.';
      case 'org.freedesktop.DBus.Error.ServiceUnknown':
      case 'org.freedesktop.DBus.Error.NameHasNoOwner':
        return 'The system service is not running.';
    }
    final List<DBusValue> values = error.response.values;
    return values.isNotEmpty
        ? values.first.toNative().toString()
        : error.errorName;
  }
  if (error is ArgumentError) return error.message?.toString() ?? '$error';
  if (error is StateError) return error.message;
  if (error is UnsupportedError) return error.message ?? '$error';
  return error.toString();
}
