import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/windows/toplevel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('io.tarsier/toplevels');
  const StandardMethodCodec codec = StandardMethodCodec();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> fromNative(String method, [Object? args]) async {
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('start is false without the native side', () async {
    expect(await MethodChannelToplevels().start(), isFalse);
  });

  test('sends requests in the wire format', () async {
    final List<MethodCall> calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'start' ? true : null;
    });

    final MethodChannelToplevels t = MethodChannelToplevels();
    expect(await t.start(), isTrue);
    await t.activate('4');
    await t.close('4');
    await t.setMinimized('4', true);
    await t.setMaximized('4', false);
    await t.setFullscreen('4', true);

    expect(calls.map((c) => c.method), [
      'start',
      'activate',
      'close',
      'setMinimized',
      'setMaximized',
      'setFullscreen',
    ]);
    expect(calls[1].arguments, 4);
    expect(calls[3].arguments, [4, true]);
    expect(calls[4].arguments, [4, false]);
    expect(() => t.activate('not-a-number'), throwsArgumentError);
  });

  test('turns native calls into events', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => true);
    final MethodChannelToplevels t = MethodChannelToplevels();
    final List<ToplevelEvent> events = [];
    t.events.listen(events.add);
    await t.start();

    await fromNative('changed', {
      'id': 9,
      'title': 'Terminal',
      'appId': 'foot',
      'maximized': false,
      'minimized': false,
      'activated': true,
      'fullscreen': false,
      'parent': null,
    });
    await fromNative('closed', 9);
    await fromNative('finished');
    await Future<void>.delayed(Duration.zero);

    expect(events, hasLength(3));
    final ToplevelChanged changed = events[0] as ToplevelChanged;
    expect(changed.window.id, '9');
    expect(changed.window.title, 'Terminal');
    expect(changed.window.activated, isTrue);
    expect((events[1] as ToplevelClosed).id, '9');
    expect(events[2], isA<ToplevelsFinished>());
  });
}
