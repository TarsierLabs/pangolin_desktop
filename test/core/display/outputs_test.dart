import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/display/outputs.dart';

import '../fakes/fake_runner.dart';

const String json = '''
[{"name":"eDP-1","description":"BOE 0x0BCA (eDP-1)","make":"BOE","model":"0x0BCA",
  "serial":null,"physical_size":{"width":310,"height":170},"enabled":true,
  "modes":[{"width":2560,"height":1600,"refresh":60.002,"preferred":true,"current":true},
           {"width":1920,"height":1200,"refresh":59.95,"preferred":false,"current":false}],
  "position":{"x":0,"y":0},"transform":"normal","scale":1.5,"adaptive_sync":false},
 {"name":"HDMI-A-1","description":"Dell U2720Q","make":"Dell Inc.","model":"DELL U2720Q",
  "enabled":false,"modes":[{"width":3840,"height":2160,"refresh":60.0,"preferred":true,"current":false}],
  "position":{"x":1707,"y":0},"transform":"normal","scale":1.0},
 {"name":"bad name; rm","enabled":true,"modes":[]}]
''';

const String text = '''
eDP-1 "BOE 0x0BCA (eDP-1)"
  Make: BOE
  Model: 0x0BCA
  Serial: (null)
  Physical size: 310x170 mm
  Enabled: yes
  Modes:
    2560x1600 px, 60.002000 Hz (preferred, current)
    1920x1200 px, 59.950001 Hz
  Position: 0,0
  Transform: 90
  Scale: 1.500000
  Adaptive Sync: disabled
DP-2 "Some Monitor"
  Make: Unknown
  Model: Unknown
  Enabled: no
  Modes:
    1920x1080 px, 60.000000 Hz (preferred)
  Position: 0,0
  Transform: normal
  Scale: 1.000000
''';

void main() {
  test('parses wlr-randr --json and drops invalid names', () {
    final List<OutputInfo> o = parseWlrRandrJson(json);
    expect(o.map((e) => e.name), ['eDP-1', 'HDMI-A-1']);
    expect(o[0].builtIn, isTrue);
    expect(o[0].displayName, 'Built-in display');
    expect(o[0].config.mode, const OutputMode(2560, 1600, 60.002));
    expect(o[0].modes.first.preferred, isTrue);
    expect(o[0].config.scale, 1.5);
    expect(o[1].config.enabled, isFalse);
    expect(o[1].config.mode, isNull); // no current mode while off
    expect(o[1].displayName, 'Dell Inc. DELL U2720Q');
  });

  test('parses the text format of older wlr-randr', () {
    final List<OutputInfo> o = parseWlrRandrText(text);
    expect(o.map((e) => e.name), ['eDP-1', 'DP-2']);
    expect(o[0].description, 'BOE 0x0BCA (eDP-1)');
    expect(o[0].modes, hasLength(2));
    expect(o[0].config.mode, const OutputMode(2560, 1600, 60.002));
    expect(o[0].config.transform, '90');
    expect(o[0].config.scale, 1.5);
    expect(o[0].config.enabled, isTrue);
    expect(o[1].config.enabled, isFalse);
    expect(o[1].displayName, 'DP-2'); // "Unknown" make/model
  });

  test('virtual outputs hide the (null) make and model', () {
    const OutputConfig c = OutputConfig(enabled: true);
    const OutputInfo vm = OutputInfo(
      name: 'Virtual-1',
      description: '(null) (null) (Virtual-1)',
      make: '(null)',
      model: '(null)',
      config: c,
    );
    expect(vm.displayName, 'Virtual-1');
    expect(vm.detail, '');
    expect(const OutputInfo(name: 'DP-1', description: 'Dell U2720Q (DP-1)', config: c).detail, 'Dell U2720Q (DP-1)');
  });

  test('logical size follows rotation and scale', () {
    const OutputConfig c = OutputConfig(
      enabled: true,
      mode: OutputMode(2560, 1600, 60),
      scale: 1.25,
      transform: '90',
    );
    expect(c.logicalSize, (1280, 2048));
  });

  test('left-to-right layout has no gaps and skips disabled outputs', () {
    final List<OutputInfo> o = parseWlrRandrJson(json);
    final List<OutputInfo> on = [
      o[1].withConfig(o[1].config.copyWith(enabled: true, mode: o[1].modes.first)),
      o[0],
    ];
    final List<OutputInfo> laid = layoutLeftToRight(on);
    expect([laid[0].config.x, laid[1].config.x], [0, 3840]);
    expect(laid.every((e) => e.config.y == 0), isTrue);
  });

  test('argv: validated, one request, never all off', () {
    final List<OutputInfo> o = parseWlrRandrJson(json);
    expect(wlrRandrArguments(o), [
      '--output', 'eDP-1', '--on', '--mode', '2560x1600@60.002Hz',
      '--pos', '0,0', '--transform', 'normal', '--scale', '1.500',
      '--output', 'HDMI-A-1', '--off',
    ]);
    expect(
      () => wlrRandrArguments([o[0].withConfig(o[0].config.copyWith(enabled: false))]),
      throwsArgumentError,
    );
    expect(
      () => wlrRandrArguments([o[0].withConfig(o[0].config.copyWith(transform: 'x; reboot'))]),
      throwsArgumentError,
    );
  });

  test('outputs.conf lines match what tarsier-outputs accepts', () {
    final String conf = formatOutputsConf(parseWlrRandrJson(json));
    final List<String> lines =
        conf.split('\n').where((l) => l.startsWith('output ')).toList();
    expect(lines, [
      'output eDP-1 on mode 2560x1600@60.002 pos 0,0 transform normal scale 1.500',
      'output HDMI-A-1 off',
    ]);
    // The same patterns as system/libexec/tarsier-outputs.
    final RegExp mode = RegExp(r'^[0-9]{1,5}x[0-9]{1,5}@[0-9]{1,3}(\.[0-9]{1,3})?$');
    final RegExp scale = RegExp(r'^[0-4](\.[0-9]{1,3})?$');
    final List<String> f = lines.first.split(' ');
    expect(mode.hasMatch(f[4]), isTrue);
    expect(scale.hasMatch(f[10]), isTrue);
  });

  group('OutputManager', () {
    test('falls back to the text format when --json is not supported', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/wlr-randr'},
        respond: (args) => args.isEmpty
            ? ProcessResult(1, 0, text, '')
            : ProcessResult(1, 1, '', 'unknown option --json'),
      );
      final OutputManager m = OutputManager(
        runner: runner,
        configDir: '/tmp/x',
        pathEnv: '/usr/bin',
      );
      expect(m.available, isTrue);
      final List<OutputInfo> o = await m.read();
      expect(o.first.name, 'eDP-1'); // enabled first
      expect(runner.calls, [
        ['/usr/bin/wlr-randr', '--json'],
        ['/usr/bin/wlr-randr'],
      ]);
    });

    test('apply runs wlr-randr directly and reports failures', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/wlr-randr'},
        respond: (_) => ProcessResult(1, 1, '', 'failed to apply'),
      );
      final OutputManager m =
          OutputManager(runner: runner, configDir: '/tmp/x', pathEnv: '/usr/bin');
      await expectLater(
        m.apply(parseWlrRandrJson(json)),
        throwsA(isA<ProcessException>()),
      );
      expect(runner.calls.single.first, '/usr/bin/wlr-randr');
    });

    test('unavailable without wlr-randr', () {
      final OutputManager m = OutputManager(
        runner: FakeRunner(executables: const {}),
        configDir: '/tmp/x',
        pathEnv: '/usr/bin',
      );
      expect(m.available, isFalse);
      expect(m.read(), throwsStateError);
    });

    test('save writes outputs.conf atomically', () async {
      final Directory dir = await Directory.systemTemp.createTemp('outputs');
      addTearDown(() => dir.delete(recursive: true));
      final OutputManager m = OutputManager(
        runner: FakeRunner(executables: const {}),
        configDir: '${dir.path}/tarsier',
      );
      await m.save(parseWlrRandrJson(json));
      expect(File(m.confPath).readAsStringSync(), contains('output HDMI-A-1 off'));
      expect(File('${m.confPath}.new').existsSync(), isFalse);
    });
  });
}
