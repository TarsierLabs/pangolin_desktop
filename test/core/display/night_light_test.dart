import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/display/night_light.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/night_light_section.dart';
import 'package:path/path.dart' as p;

import '../fakes/fake_runner.dart';

void main() {
  group('NightLightConfig', () {
    test('defaults when the file is empty or garbage', () {
      expect(NightLightConfig.parse(''), const NightLightConfig());
      expect(NightLightConfig.parse('enabled=yes\nfrom=25:00\nrm -rf /\n'), const NightLightConfig());
    });

    test('parses every key, last valid line wins, CRLF tolerated', () {
      final NightLightConfig c = NightLightConfig.parse(
        '# comment\r\nenabled=1\r\ntemperature=3000\r\nfrom=21:30\nto=06:15\nto=99:99\n',
      );
      expect(c, const NightLightConfig(enabled: true, temperature: 3000, from: 21 * 60 + 30, to: 6 * 60 + 15));
    });

    test('clamps the temperature', () {
      expect(NightLightConfig.parse('temperature=1000').temperature, NightLightConfig.minTemperature);
      expect(NightLightConfig.parse('temperature=9000').temperature, NightLightConfig.maxTemperature);
    });

    test('format round-trips', () {
      const NightLightConfig c = NightLightConfig(enabled: true, temperature: 3500, from: 19 * 60 + 5, to: 5 * 60);
      expect(c.format(), contains('from=19:05\n'));
      expect(c.format(), contains('to=05:00\n'));
      expect(NightLightConfig.parse(c.format()), c);
    });

    test('time helpers', () {
      expect(NightLightConfig.parseTime('00:00'), 0);
      expect(NightLightConfig.parseTime('23:59'), 23 * 60 + 59);
      expect(NightLightConfig.parseTime('24:00'), isNull);
      expect(NightLightConfig.parseTime('7:00'), isNull);
      expect(NightLightConfig.formatTime(65), '01:05');
    });

    test('coversTime across midnight and within a day', () {
      const NightLightConfig night = NightLightConfig(); // 20:00–07:00
      expect(night.coversTime(23 * 60), isTrue);
      expect(night.coversTime(3 * 60), isTrue);
      expect(night.coversTime(7 * 60), isFalse);
      expect(night.coversTime(12 * 60), isFalse);
      const NightLightConfig day = NightLightConfig(from: 9 * 60, to: 17 * 60);
      expect(day.coversTime(10 * 60), isTrue);
      expect(day.coversTime(18 * 60), isFalse);
      expect(const NightLightConfig(from: 60, to: 60).coversTime(60), isFalse);
    });
  });

  group('NightLightStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('night-light'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('availability follows wlsunset on PATH', () {
      final String config = p.join(dir.path, 'tarsier');
      expect(
        NightLightStore(configDir: config, runner: FakeRunner(executables: {'/usr/bin/wlsunset'}), pathEnv: '/usr/bin')
            .available,
        isTrue,
      );
      expect(NightLightStore(configDir: config, runner: FakeRunner(executables: {}), pathEnv: '/usr/bin').available,
          isFalse);
    });

    test('save writes the file and restarts the unit; load reads it back', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/systemctl'},
        respond: (_) => ProcessResult(1, 0, '', ''),
      );
      final NightLightStore store =
          NightLightStore(configDir: p.join(dir.path, 'tarsier'), runner: runner, pathEnv: '/usr/bin');
      expect(await store.load(), const NightLightConfig());

      const NightLightConfig c = NightLightConfig(enabled: true, temperature: 3200);
      await store.save(c);
      expect(File(store.path).readAsStringSync(), c.format());
      expect(File('${store.path}.new').existsSync(), isFalse);
      expect(runner.calls, [
        ['/usr/bin/systemctl', '--user', 'restart', nightLightUnit],
      ]);
      expect(await store.load(), c);
    });

    test('save reports a failed restart', () async {
      final NightLightStore store = NightLightStore(
        configDir: p.join(dir.path, 'tarsier'),
        runner: FakeRunner(executables: {'/usr/bin/systemctl'}, respond: (_) => ProcessResult(1, 5, '', 'no unit')),
        pathEnv: '/usr/bin',
      );
      await expectLater(store.save(const NightLightConfig()), throwsA(isA<ProcessException>()));
    });

    test('save without systemctl fails', () async {
      final NightLightStore store =
          NightLightStore(configDir: p.join(dir.path, 'tarsier'), runner: FakeRunner(executables: {}), pathEnv: '/x');
      await expectLater(store.save(const NightLightConfig()), throwsStateError);
    });
  });

  group('NightLightSection', () {
    Widget host(SettingsBackends backends) => MaterialApp(
          home: Scaffold(
            body: SettingsScope(
              backends: backends,
              child: const SingleChildScrollView(child: NightLightSection()),
            ),
          ),
        );

    testWidgets('explains when unavailable', (tester) async {
      await tester.pumpWidget(host(SettingsBackends.none));
      expect(find.textContaining('only available in a Tarsier session'), findsOneWidget);
    });

    testWidgets('asks for wlsunset when it is missing', (tester) async {
      await tester.pumpWidget(host(SettingsBackends(
        nightLight: NightLightStore(configDir: '/nonexistent/tarsier', runner: FakeRunner(executables: {}), pathEnv: '/usr/bin'),
      )));
      expect(find.textContaining('needs wlsunset'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('shows the controls, disabled while off', (tester) async {
      // A config file that does not exist: load() returns the defaults
      // without real IO, so the fake clock is safe.
      await tester.pumpWidget(host(SettingsBackends(
        nightLight: NightLightStore(
          configDir: '/nonexistent/tarsier',
          runner: FakeRunner(executables: {'/usr/bin/wlsunset'}),
          pathEnv: '/usr/bin',
        ),
      )));
      await tester.pump();
      expect(find.byType(Switch), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text('4000 K'), findsOneWidget);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(find.text('8:00 PM'), findsOneWidget);
      expect(find.text('7:00 AM'), findsOneWidget);
    });

    test('warmth labels', () {
      expect(warmthLabel(2500), 'Very warm');
      expect(warmthLabel(4000), 'Warm');
      expect(warmthLabel(4500), 'Slightly warm');
      expect(warmthLabel(6000), 'Barely warm');
    });
  });
}
