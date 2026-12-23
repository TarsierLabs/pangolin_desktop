import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/audio/pipewire.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/sound_page.dart';
import 'package:pangolin/settings/sound_controller.dart';

import '../fakes/fake_runner.dart';

Map<String, Object?> node(int id, String mediaClass, Map<String, Object?> props, {List<double>? volumes, bool mute = false}) => {
      'id': id,
      'type': 'PipeWire:Interface:Node',
      'info': {
        'props': {'media.class': mediaClass, ...props},
        'params': {
          'Props': [
            {'volume': 1.0, 'mute': mute, 'channelVolumes': volumes ?? [1.0, 1.0]},
            <String, Object?>{},
          ],
        },
      },
    };

/// Shaped like `pw-dump` on the Debian 13 VM (HDA card), plus a second
/// sink, a recording stream and an unavailable HDMI profile.
String dump({String defaultSink = 'alsa_output.pci-0000_00_05.0.analog-stereo', int activeProfile = 1, bool micMuted = false}) =>
    jsonEncode([
      {'id': 30, 'type': 'PipeWire:Interface:Node', 'info': {'props': {'node.name': 'Dummy-Driver'}}},
      {
        'id': 40,
        'type': 'PipeWire:Interface:Metadata',
        'props': {'metadata.name': 'default'},
        'metadata': [
          {'subject': 0, 'key': 'default.audio.sink', 'type': 'Spa:String:JSON', 'value': {'name': defaultSink}},
          {'subject': 0, 'key': 'default.audio.source', 'type': 'Spa:String:JSON', 'value': {'name': 'alsa_input.pci-0000_00_05.0.analog-stereo'}},
        ],
      },
      {
        'id': 48,
        'type': 'PipeWire:Interface:Device',
        'info': {
          'props': {'media.class': 'Audio/Device', 'device.name': 'alsa_card.pci-0000_00_05.0', 'device.description': 'Built-in Audio'},
          'params': {
            'EnumProfile': [
              {'index': 0, 'name': 'off', 'description': 'Off', 'available': 'yes'},
              {'index': 1, 'name': 'output:analog-stereo+input:analog-stereo', 'description': 'Analog Stereo Duplex', 'available': 'yes'},
              {'index': 5, 'name': 'output:hdmi-stereo', 'description': 'Digital Stereo (HDMI) Output', 'available': 'no'},
            ],
            'Profile': [
              {'index': activeProfile, 'description': 'whatever'},
            ],
            // As on the VM: the route, not the node, holds the mic's mute.
            'Route': [
              {'index': 0, 'direction': 'Input', 'device': 0, 'props': {'mute': micMuted, 'channelVolumes': [0.125, 0.125]}},
              {'index': 1, 'direction': 'Output', 'device': 7, 'props': {'mute': false, 'channelVolumes': [0.063997, 0.063997]}},
            ],
          },
        },
      },
      node(55, 'Audio/Sink', {'node.name': 'alsa_output.pci-0000_00_05.0.analog-stereo', 'node.description': 'Built-in Audio Analog Stereo'},
          volumes: [0.063997, 0.063997]),
      node(57, 'Audio/Sink', {'node.name': 'bluez_output.headset', 'node.description': 'Headset'}, mute: true),
      node(56, 'Audio/Source', {'node.name': 'alsa_input.pci-0000_00_05.0.analog-stereo', 'node.description': 'Built-in Audio Analog Stereo', 'device.id': 48, 'card.profile.device': 0}),
      node(61, 'Stream/Output/Audio', {'node.name': 'pw-play', 'application.name': 'pw-play', 'media.name': '/usr/share/sounds/alsa/Front_Center.wav'},
          volumes: [0.125]),
      node(62, 'Stream/Input/Audio', {'node.name': 'rec', 'application.name': 'Recorder', 'application.icon-name': 'audio-recorder'}),
      {'id': 70, 'type': 'PipeWire:Interface:Node', 'info': {'props': {'media.class': 'Video/Source', 'node.name': 'cam'}}},
    ]);

void main() {
  group('parsePwDump', () {
    test('devices, defaults, cube-root volumes, streams and cards', () {
      final AudioGraph g = parsePwDump(dump());
      expect(g.outputs.map((n) => n.id), [55, 57]);
      expect(g.outputs.first.volume, 0.4); // wpctl shows 0.40
      expect(g.outputs.first.isDefault, isTrue);
      expect(g.outputs[1].muted, isTrue);
      expect(g.defaultOf(AudioNodeKind.output)!.label, 'Built-in Audio Analog Stereo');
      expect(g.defaultOf(AudioNodeKind.input)!.id, 56);

      final AudioNode play = g.playback.single;
      expect(play.label, 'pw-play');
      expect(play.detail, '/usr/share/sounds/alsa/Front_Center.wav');
      expect(play.volume, 0.5);
      final AudioNode rec = g.recording.single;
      expect(rec.label, 'Recorder');
      expect(rec.iconName, 'audio-recorder');

      final AudioCard card = g.cards.single;
      expect(card.label, 'Built-in Audio');
      expect(card.activeProfile, 1);
      expect(card.profiles.map((p) => p.available), [true, true, false]);
    });

    test('device nodes take volume and mute from the card route', () {
      final AudioNode mic = parsePwDump(dump(micMuted: true)).inputs.single;
      expect(mic.muted, isTrue); // the node Props still say unmuted
      expect(mic.volume, 0.5);
      expect(parsePwDump(dump()).inputs.single.muted, isFalse);
    });

    test('without a stored default the first device is used', () {
      final AudioGraph g = parsePwDump(dump(defaultSink: 'gone'));
      expect(g.outputs.any((n) => n.isDefault), isFalse);
      expect(g.defaultOf(AudioNodeKind.output)!.id, 55);
    });

    test('malformed input', () {
      expect(() => parsePwDump('{}'), throwsFormatException);
      final AudioGraph g = parsePwDump(jsonEncode([
        1,
        {'id': 'x', 'info': {}},
        {'id': 3, 'type': 'PipeWire:Interface:Node', 'info': {'props': {'media.class': 'Audio/Sink'}, 'params': {'Props': [{'channelVolumes': ['a']}]}}},
      ]));
      expect(g.outputs.single.label, '3');
      expect(g.outputs.single.volume, 1.0);
    });
  });

  group('PipeWireAudio', () {
    test('runs fixed wpctl arguments with graph ids', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/wpctl', '/usr/bin/pw-dump'},
        respond: (args) => ProcessResult(1, 0, args.isEmpty ? dump() : '', ''),
      );
      final PipeWireAudio audio = PipeWireAudio(runner: runner, pathEnv: '/usr/bin');
      expect(audio.available, isTrue);
      expect((await audio.read()).outputs, hasLength(2));
      await audio.setDefault(57);
      await audio.setVolume(61, 1.7);
      await audio.setMuted(56, true);
      await audio.setProfile(48, 0);
      expect(runner.calls, [
        ['/usr/bin/pw-dump'],
        ['/usr/bin/wpctl', 'set-default', '57'],
        ['/usr/bin/wpctl', 'set-volume', '-l', '1.0', '61', '1.00'],
        ['/usr/bin/wpctl', 'set-mute', '56', '1'],
        ['/usr/bin/wpctl', 'set-profile', '48', '0'],
      ]);
    });

    test('unavailable without the tools; failures are reported', () async {
      expect(PipeWireAudio(runner: FakeRunner(executables: {'/usr/bin/wpctl'}), pathEnv: '/usr/bin').available, isFalse);
      final PipeWireAudio audio = PipeWireAudio(
        runner: FakeRunner(executables: {'/usr/bin/wpctl', '/usr/bin/pw-dump'}, respond: (_) => ProcessResult(1, 1, '', 'boom')),
        pathEnv: '/usr/bin',
      );
      await expectLater(audio.read(), throwsA(isA<ProcessException>()));
      await expectLater(audio.setMuted(1, false), throwsA(isA<ProcessException>()));
    });
  });

  group('Sound page', () {
    late String current;
    late FakeRunner runner;

    setUp(() {
      current = dump();
      runner = FakeRunner(
        executables: {'/usr/bin/wpctl', '/usr/bin/pw-dump'},
        respond: (args) {
          if (args.isEmpty) return ProcessResult(1, 0, current, '');
          if (args.first == 'set-default') current = dump(defaultSink: 'bluez_output.headset');
          return ProcessResult(1, 0, '', '');
        },
      );
    });

    Future<void> tall(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Widget host() => MaterialApp(
          home: Scaffold(
            body: SettingsScope(
              backends: SettingsBackends(sound: PipeWireAudio(runner: runner, pathEnv: '/usr/bin')),
              child: const SoundPage(),
            ),
          ),
        );

    testWidgets('lists devices, applications and cards; switches the output', (tester) async {
      await tall(tester);
      await tester.pumpWidget(host());
      await tester.pump();
      expect(find.text('Built-in Audio Analog Stereo'), findsWidgets);
      expect(find.text('40%'), findsOneWidget);
      expect(find.text('pw-play'), findsOneWidget);
      expect(find.text('Recorder'), findsOneWidget);
      expect(find.text('Analog Stereo Duplex'), findsOneWidget);

      await tester.tap(find.byType(DropdownButton<int>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Headset').last);
      await tester.pumpAndSettle();
      expect(runner.calls, anyElement(equals(['/usr/bin/wpctl', 'set-default', '57'])));
      expect(find.text('Muted'), findsOneWidget); // the headset is muted

      // The page re-reads the graph while it is open.
      final int reads = runner.calls.where((c) => c.length == 1).length;
      await tester.pump(const Duration(seconds: 2));
      expect(runner.calls.where((c) => c.length == 1).length, greaterThan(reads));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('mute buttons and the profile menu', (tester) async {
      await tall(tester);
      await tester.pumpWidget(host());
      await tester.pump();
      await tester.tap(find.byTooltip('Mute Microphone volume'));
      await tester.pump();
      expect(runner.calls, anyElement(equals(['/usr/bin/wpctl', 'set-mute', '56', '1'])));

      await tester.ensureVisible(find.text('Analog Stereo Duplex'));
      await tester.tap(find.text('Analog Stereo Duplex'));
      await tester.pumpAndSettle();
      // The unavailable HDMI profile is not offered.
      expect(find.text('Digital Stereo (HDMI) Output'), findsNothing);
      await tester.tap(find.text('Off').last);
      await tester.pumpAndSettle();
      expect(runner.calls, anyElement(equals(['/usr/bin/wpctl', 'set-profile', '48', '0'])));
      await tester.pumpWidget(const SizedBox());
    });
  });

  test('slider values stay until written', () async {
    final List<List<String>> writes = [];
    final FakeRunner runner = FakeRunner(
      executables: {'/usr/bin/wpctl', '/usr/bin/pw-dump'},
      respond: (args) {
        if (args.isNotEmpty) writes.add(args);
        return ProcessResult(1, 0, args.isEmpty ? dump() : '', '');
      },
    );
    final SoundController c = SoundController(PipeWireAudio(runner: runner, pathEnv: '/usr/bin'), interval: const Duration(hours: 1));
    await c.refresh();
    final AudioNode sink = c.graph!.outputs.first;
    c.setVolume(sink, 0.7);
    expect(c.graph!.outputs.first.volume, 0.7);
    await Future<void>.delayed(Duration.zero);
    expect(writes.last, ['set-volume', '-l', '1.0', '55', '0.70']);
    c.dispose();
  });
}
