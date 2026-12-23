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

/// Nested result of `org.freedesktop.DBus.ObjectManager.GetManagedObjects`:
/// object path → interface → property → value.
typedef ManagedObjects = Map<String, Map<String, Map<String, DBusValue>>>;

/// A remote D-Bus object. The small surface every Tarsier Core client needs,
/// so clients can be unit-tested against an in-memory fake.
abstract interface class BusObject {
  String get path;

  Future<DBusValue> getProperty(String interface, String name);
  Future<Map<String, DBusValue>> getAllProperties(String interface);

  /// `interactive` lets polkit prompt the user for authentication.
  Future<void> setProperty(
    String interface,
    String name,
    DBusValue value, {
    bool interactive = false,
  });

  Future<List<DBusValue>> call(
    String interface,
    String method, [
    List<DBusValue> args = const [],
    bool interactive = false,
  ]);

  /// Fires whenever any property of this object changes (PropertiesChanged).
  Stream<void> get changed;

  /// The arguments of each [name] signal of [interface] this object emits.
  /// The bus delivers it from the moment the stream is listened to, so
  /// listen before calling the method that causes the signal.
  Stream<List<DBusValue>> signal(String interface, String name);
}

/// A connection to one bus.
abstract interface class Bus {
  BusObject object(String name, String path);

  Future<ManagedObjects> managedObjects(String name, String path);

  /// Whether a process owns the bus name [name] now. Unlike a method call,
  /// this never asks the bus to start the service, which can take the bus's
  /// whole activation timeout (25 s) when the service cannot start.
  Future<bool> hasOwner(String name);

  /// Fires on InterfacesAdded/Removed and on property changes of any object
  /// below the object manager at [path].
  Stream<void> managedObjectsChanged(String name, String path);

  Future<void> close();
}

/// [Bus] backed by package:dbus.
class DBusBus implements Bus {
  final DBusClient _client;

  DBusBus(this._client);

  factory DBusBus.system() => DBusBus(DBusClient.system());
  factory DBusBus.session() => DBusBus(DBusClient.session());

  @override
  BusObject object(String name, String path) =>
      _DBusBusObject(DBusRemoteObject(_client, name: name, path: DBusObjectPath(path)));

  @override
  Future<ManagedObjects> managedObjects(String name, String path) async {
    final manager = DBusRemoteObjectManager(
      _client,
      name: name,
      path: DBusObjectPath(path),
    );
    final result = await manager.getManagedObjects();
    return {
      for (final entry in result.entries) entry.key.value: entry.value,
    };
  }

  @override
  Future<bool> hasOwner(String name) => _client.nameHasOwner(name);

  @override
  Stream<void> managedObjectsChanged(String name, String path) {
    final manager = DBusRemoteObjectManager(
      _client,
      name: name,
      path: DBusObjectPath(path),
    );
    return manager.signals.map((_) {});
  }

  @override
  Future<void> close() => _client.close();
}

class _DBusBusObject implements BusObject {
  final DBusRemoteObject _object;

  _DBusBusObject(this._object);

  @override
  String get path => _object.path.value;

  @override
  Future<DBusValue> getProperty(String interface, String name) =>
      _object.getProperty(interface, name);

  @override
  Future<Map<String, DBusValue>> getAllProperties(String interface) =>
      _object.getAllProperties(interface);

  @override
  Future<void> setProperty(
    String interface,
    String name,
    DBusValue value, {
    bool interactive = false,
  }) async {
    // DBusRemoteObject.setProperty cannot request interactive auth, so
    // call org.freedesktop.DBus.Properties.Set directly.
    await _object.callMethod(
      'org.freedesktop.DBus.Properties',
      'Set',
      [DBusString(interface), DBusString(name), DBusVariant(value)],
      replySignature: DBusSignature.empty,
      allowInteractiveAuthorization: interactive,
    );
  }

  @override
  Future<List<DBusValue>> call(
    String interface,
    String method, [
    List<DBusValue> args = const [],
    bool interactive = false,
  ]) async {
    final response = await _object.callMethod(
      interface,
      method,
      args,
      allowInteractiveAuthorization: interactive,
    );
    return response.values;
  }

  @override
  Stream<void> get changed => _object.propertiesChanged.map((_) {});

  @override
  Stream<List<DBusValue>> signal(String interface, String name) =>
      DBusRemoteObjectSignalStream(object: _object, interface: interface, name: name).map((s) => s.values);
}
