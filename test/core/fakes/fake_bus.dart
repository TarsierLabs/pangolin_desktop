import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

typedef CallHandler = FutureOr<List<DBusValue>> Function(
  String path,
  String interface,
  String method,
  List<DBusValue> args,
);

DBusMethodResponseException unknownObject(String path) =>
    DBusMethodResponseException(
      DBusMethodErrorResponse('org.freedesktop.DBus.Error.UnknownObject', [
        DBusString(path),
      ]),
    );

/// In-memory [Bus]: objects are property maps per interface; method calls go
/// to [onCall]; every call and property write is recorded in [log].
class FakeBus implements Bus {
  final Map<String, Map<String, Map<String, DBusValue>>> objects = {};
  final List<String> log = [];
  final Map<String, StreamController<void>> _changed = {};
  final StreamController<void> managedChanged = StreamController.broadcast();
  ManagedObjects managed = {};
  CallHandler? onCall;

  void setProps(String path, String interface, Map<String, DBusValue> props) {
    objects.putIfAbsent(path, () => {})[interface] = Map.of(props);
  }

  void remove(String path) => objects.remove(path);

  /// Simulates a PropertiesChanged signal.
  void emitChanged(String path) => _controller(path).add(null);

  StreamController<void> _controller(String path) =>
      _changed.putIfAbsent(path, () => StreamController<void>.broadcast());

  @override
  BusObject object(String name, String path) => _FakeObject(this, path);

  @override
  Future<ManagedObjects> managedObjects(String name, String path) async =>
      managed;

  @override
  Stream<void> managedObjectsChanged(String name, String path) =>
      managedChanged.stream;

  @override
  Future<void> close() async {}
}

class _FakeObject implements BusObject {
  final FakeBus bus;
  @override
  final String path;

  _FakeObject(this.bus, this.path);

  Map<String, DBusValue> _iface(String interface) {
    final Map<String, DBusValue>? props = bus.objects[path]?[interface];
    if (props == null) throw unknownObject(path);
    return props;
  }

  @override
  Future<DBusValue> getProperty(String interface, String name) async {
    final DBusValue? value = _iface(interface)[name];
    if (value == null) throw unknownObject('$path.$name');
    return value;
  }

  @override
  Future<Map<String, DBusValue>> getAllProperties(String interface) async =>
      Map.of(_iface(interface));

  @override
  Future<void> setProperty(
    String interface,
    String name,
    DBusValue value, {
    bool interactive = false,
  }) async {
    bus.log.add('set $path $name=${value.toNative()} interactive=$interactive');
    bus.objects.putIfAbsent(path, () => {}).putIfAbsent(interface, () => {})[
        name] = value;
  }

  @override
  Future<List<DBusValue>> call(
    String interface,
    String method, [
    List<DBusValue> args = const [],
    bool interactive = false,
  ]) async {
    bus.log.add('call $path $method');
    final CallHandler? handler = bus.onCall;
    if (handler == null) return const [];
    return await handler(path, interface, method, args);
  }

  @override
  Stream<void> get changed => bus._controller(path).stream;
}
