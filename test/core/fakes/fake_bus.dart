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
  final List<({String path, String interface, String method, List<DBusValue> args, bool interactive})> calls = [];
  final Map<String, StreamController<void>> _changed = {};
  final StreamController<void> managedChanged = StreamController.broadcast();
  ManagedObjects managed = {};
  CallHandler? onCall;

  /// Bus names with no owner: every use of their objects fails with
  /// `ServiceUnknown`, as for a service that is not installed.
  final Set<String> unknownServices = {};

  void setProps(String path, String interface, Map<String, DBusValue> props) {
    objects.putIfAbsent(path, () => {})[interface] = Map.of(props);
  }

  void remove(String path) => objects.remove(path);

  /// Simulates a PropertiesChanged signal.
  void emitChanged(String path) => _controller(path).add(null);

  final Map<String, StreamController<List<DBusValue>>> _signals = {};

  StreamController<List<DBusValue>> _signal(String path, String interface, String name) =>
      _signals.putIfAbsent('$path|$interface|$name', () => StreamController<List<DBusValue>>.broadcast(sync: true));

  /// Simulates a signal [name] of [interface] from the object at [path].
  void emitSignal(String path, String interface, String name, [List<DBusValue> values = const []]) =>
      _signal(path, interface, name).add(values);

  /// Whether something listens for that signal.
  bool hasListener(String path, String interface, String name) =>
      _signals['$path|$interface|$name']?.hasListener ?? false;

  StreamController<void> _controller(String path) =>
      _changed.putIfAbsent(path, () => StreamController<void>.broadcast());

  @override
  BusObject object(String name, String path) => _FakeObject(this, path, name);

  @override
  Future<ManagedObjects> managedObjects(String name, String path) async =>
      managed;

  @override
  Future<bool> hasOwner(String name) async => !unknownServices.contains(name);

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

  final String name;

  _FakeObject(this.bus, this.path, this.name);

  void _checkService() {
    if (bus.unknownServices.contains(name)) {
      throw DBusServiceUnknownException(
        DBusMethodErrorResponse('org.freedesktop.DBus.Error.ServiceUnknown', [DBusString(name)]),
      );
    }
  }

  Map<String, DBusValue> _iface(String interface) {
    _checkService();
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
    _checkService();
    bus.log.add('call $path $method');
    bus.calls.add((path: path, interface: interface, method: method, args: args, interactive: interactive));
    final CallHandler? handler = bus.onCall;
    if (handler == null) return const [];
    return await handler(path, interface, method, args);
  }

  @override
  Stream<void> get changed => bus._controller(path).stream;

  @override
  Stream<List<DBusValue>> signal(String interface, String name) => bus._signal(path, interface, name).stream;
}
