import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/input/input_config.dart';
import 'package:path/path.dart' as p;

import '../fakes/fake_runner.dart';

const String evdev = '''
! model
  pc105           Generic 105-key PC

! layout
  us              English (US)
  de              German
  fr              French
  BAD!            Should be skipped

! variant
  dvorak          us: English (Dvorak)
  intl            us: English (US, intl., with dead keys)
  nodeadkeys      de: German (no dead keys)

! option
  grp                  Switching to another layout
  caps:escape          Make Caps Lock an additional Esc
''';

void main() {
  group('InputConfig', () {
    test('defaults match tarsier-labwc-config', () {
      final c = InputConfig.parse('');
      expect(c, const InputConfig());
      expect(c.repeatRate, 25);
      expect(c.repeatDelay, 600);
      expect(c.layouts, isEmpty);
      expect(c.touchpadTap, isTrue);
      expect(c.touchpadNaturalScroll, isTrue);
      expect(c.mouseNaturalScroll, isFalse);
    });

    test('round-trips through format and parse', () {
      const c = InputConfig(
        repeatRate: 40,
        repeatDelay: 300,
        layouts: ['us', 'de'],
        variants: ['', 'nodeadkeys'],
        options: ['caps:escape', 'compose:ralt'],
        leftHanded: true,
        touchpadTap: false,
        touchpadPointerSpeed: -0.5,
        mousePointerSpeed: 0.25,
      );
      final String text = c.format();
      expect(text, contains('layout=us,de\n'));
      expect(text, contains('variant=,nodeadkeys\n'));
      expect(text, contains('options=caps:escape,compose:ralt\n'));
      expect(text, contains('touchpad_pointer_speed=-0.50\n'));
      expect(InputConfig.parse(text), c);
    });

    test('invalid lines are ignored and the last valid one wins', () {
      final c = InputConfig.parse('''
repeat_rate=30
repeat_rate=1000
layout=us</repeatRate>
layout=fr
touchpad_tap=maybe
touchpad_pointer_speed=2
options=caps:escape;rm -rf /
mouse_pointer_speed=-1.00
repeat_delay=120
''');
      expect(c.repeatRate, 30);
      expect(c.layouts, ['fr']);
      expect(c.touchpadTap, isTrue);
      expect(c.touchpadPointerSpeed, 0);
      expect(c.options, isEmpty);
      expect(c.mousePointerSpeed, -1);
      expect(c.repeatDelay, 150, reason: 'clamped like the script');
    });

    test('a variant without a layout is dropped', () {
      expect(InputConfig.parse('variant=dvorak\n').variants, isEmpty);
    });

    test('validate refuses what the script would reject', () {
      expect(const InputConfig(repeatRate: 0).validate(), isNotNull);
      expect(const InputConfig(repeatDelay: 100).validate(), isNotNull);
      expect(const InputConfig(layouts: ['us"']).validate(), isNotNull);
      expect(const InputConfig(layouts: ['a', 'b', 'c', 'd', 'e']).validate(), isNotNull);
      expect(const InputConfig(layouts: ['us'], variants: ['x', 'y']).validate(), isNotNull);
      expect(const InputConfig(options: ['caps']).validate(), isNotNull);
      expect(const InputConfig(mousePointerSpeed: 1.5).validate(), isNotNull);
      expect(() => const InputConfig(repeatRate: 0).format(), throwsArgumentError);
      expect(const InputConfig(repeatRate: 0) == const InputConfig(repeatRate: 0), isTrue,
          reason: 'equality never throws');
    });
  });

  test('parseXkbRulesList reads layouts with their variants', () {
    final layouts = parseXkbRulesList(evdev);
    // Sorted by description: English (US), French, German.
    expect(layouts.map((l) => l.name), ['us', 'fr', 'de']);
    final us = layouts.firstWhere((l) => l.name == 'us');
    expect(us.variants.map((v) => v.name), ['dvorak', 'intl']);
    expect(us.variants.first.description, 'English (Dvorak)');
    expect(layouts.firstWhere((l) => l.name == 'fr').variants, isEmpty);
  });

  group('InputConfigStore', () {
    late Directory dir;
    late FakeRunner runner;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tarsier-input');
      runner = FakeRunner(executables: <String>{});
    });

    tearDown(() => dir.deleteSync(recursive: true));

    InputConfigStore store() => InputConfigStore(
          configDir: p.join(dir.path, 'tarsier'),
          runner: runner,
          read: (path) async {
            final f = File(path);
            return f.existsSync() ? f.readAsStringSync() : null;
          },
        );

    test('save writes the file and runs the fixed generator', () async {
      runner.executables.add(InputConfigStore.generator);
      final s = store();
      await s.save(const InputConfig(repeatRate: 33));

      expect(File(s.path).readAsStringSync(), contains('repeat_rate=33'));
      expect(File('${s.path}.new').existsSync(), isFalse);
      expect(runner.calls.single, [InputConfigStore.generator, '--reconfigure']);
      expect((await s.load()).repeatRate, 33);
    });

    test('a missing generator is an error after saving', () async {
      final s = store();
      await expectLater(s.save(const InputConfig()), throwsStateError);
      expect(File(s.path).existsSync(), isTrue);
      expect(runner.calls, isEmpty);
    });

    test('generator failure is reported', () async {
      runner.executables.add(InputConfigStore.generator);
      runner.respond = (args) => ProcessResult(0, 1, '', 'not in a labwc session');
      await expectLater(store().save(const InputConfig()), throwsA(isA<ProcessException>()));
    });

    test('a user labwc directory is detected', () {
      final s = store();
      expect(s.usesCustomLabwcConfig, isFalse);
      File(p.join(dir.path, 'tarsier', 'labwc', 'rc.xml')).createSync(recursive: true);
      expect(s.usesCustomLabwcConfig, isTrue);
    });
  });
}
