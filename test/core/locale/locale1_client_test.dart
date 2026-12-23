import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/locale/locale1_client.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/language_page.dart';

import '../fakes/fake_bus.dart';
import '../fakes/fake_runner.dart';

const String germanSource = '''
LC_IDENTIFICATION
title      "German locale for Germany"
language   "German"
territory  "Germany"
END LC_IDENTIFICATION
''';

Future<String?> readFake(String path) async => switch (path) {
      '/usr/share/i18n/locales/de_DE' => germanSource,
      '/usr/share/i18n/locales/en_US' => 'language "American English"\nterritory "United States"\n',
      '/usr/share/i18n/locales/sr_RS@latin' => 'language "Serbian"\nterritory "Serbia"\n',
      _ => null,
    };

Locale1Client client(FakeBus bus) => Locale1Client(
      bus,
      runner: FakeRunner(
        executables: {'/usr/bin/localectl'},
        respond: (_) => ProcessResult(1, 0, 'C.UTF-8\nde_DE.UTF-8\nen_US.UTF-8\nbad name\n', ''),
      ),
      read: readFake,
      pathEnv: '/usr/bin',
    );

FakeBus busWith(List<String> locale) =>
    FakeBus()..setProps(localePath, localeInterface, {'Locale': DBusArray.string(locale)});

void main() {
  group('SystemLocale', () {
    test('parses localed entries', () {
      final SystemLocale l =
          SystemLocale.parse(const ['LANG=de_DE.UTF-8', 'LC_TIME=en_GB.UTF-8', 'junk', 'FOO=bar', 'LC_X=']);
      expect(l.variables, {'LANG': 'de_DE.UTF-8', 'LC_TIME': 'en_GB.UTF-8'});
      expect(l.language, 'de_DE.UTF-8');
      expect(l.formats, 'en_GB.UTF-8');
      expect(const SystemLocale({}).language, 'C.UTF-8');
      expect(const SystemLocale({'LANG': 'de_DE.UTF-8'}).formats, 'de_DE.UTF-8');
    });

    test('entries: formats set all five categories, or none when equal', () {
      const SystemLocale l = SystemLocale({'LANG': 'en_US.UTF-8', 'LANGUAGE': 'en_US:en', 'LC_COLLATE': 'C.UTF-8'});
      expect(l.entriesFor(language: 'de_DE.UTF-8', formats: 'de_DE.UTF-8'), ['LC_COLLATE=C.UTF-8', 'LANG=de_DE.UTF-8']);
      expect(l.entriesFor(language: 'en_US.UTF-8', formats: 'de_DE.UTF-8'), [
        'LC_COLLATE=C.UTF-8',
        'LANG=en_US.UTF-8',
        for (final String c in formatCategories) '$c=de_DE.UTF-8',
      ]);
      expect(() => l.entriesFor(language: 'x;rm -rf', formats: 'C'), throwsArgumentError);
    });

    test('locale names', () {
      for (final String ok in ['C', 'C.UTF-8', 'en_US.UTF-8', 'sr_RS.UTF-8@latin', 'ast_ES.UTF-8']) {
        expect(isValidLocaleName(ok), isTrue, reason: ok);
      }
      for (final String bad in ['', 'a b', '../x', 'en_US.UTF-8\nLANG=x', 'LANG=en']) {
        expect(isValidLocaleName(bad), isFalse, reason: bad);
      }
    });

    test('identification fields', () {
      expect(parseLocaleIdentification(germanSource), (language: 'German', territory: 'Germany'));
      expect(parseLocaleIdentification('nothing'), (language: null, territory: null));
    });
  });

  group('Locale1Client', () {
    test('loads, lists and names locales', () async {
      final Locale1Client c = client(busWith(['LANG=en_US.UTF-8']));
      expect((await c.load()).language, 'en_US.UTF-8');
      expect(await c.installed(), ['C.UTF-8', 'de_DE.UTF-8', 'en_US.UTF-8']);
      expect(await c.displayName('de_DE.UTF-8'), 'German (Germany)');
      expect(await c.displayName('en_US.UTF-8'), 'American English (United States)');
      expect(await c.displayName('sr_RS.UTF-8@latin'), 'Serbian (Serbia, latin)');
      expect(await c.displayName('C.UTF-8'), 'None (C)');
      expect(await c.displayName('xx_YY.UTF-8'), 'xx_YY.UTF-8');
    });

    test('SetLocale is interactive with the computed entries', () async {
      final FakeBus bus = busWith(['LANG=en_US.UTF-8']);
      final Locale1Client c = client(bus);
      await c.save(await c.load(), language: 'en_US.UTF-8', formats: 'de_DE.UTF-8');
      final call = bus.calls.single;
      expect(call.method, 'SetLocale');
      expect(call.interactive, isTrue);
      expect(call.args[0].asStringArray().first, 'LANG=en_US.UTF-8');
      expect(call.args[0].asStringArray(), contains('LC_TIME=de_DE.UTF-8'));
      expect(call.args[1], const DBusBoolean(true));
    });

    Locale1Client withHelper(FakeBus bus, FakeRunner runner) =>
        Locale1Client(bus, runner: runner, read: readFake, pathEnv: '/usr/bin', setLocaleHelper: '/helper');

    test('the installed helper runs through pkexec instead of SetLocale', () async {
      final FakeBus bus = busWith(['LANG=en_US.UTF-8', 'LC_COLLATE=C.UTF-8']);
      final FakeRunner runner =
          FakeRunner(executables: {'/helper', '/usr/bin/pkexec'}, respond: (_) => ProcessResult(1, 0, '', ''));
      final Locale1Client c = withHelper(bus, runner);
      await c.save(await c.load(), language: 'de_DE.UTF-8', formats: 'de_DE.UTF-8');
      expect(runner.calls.single, ['/usr/bin/pkexec', '/helper', 'LC_COLLATE=C.UTF-8', 'LANG=de_DE.UTF-8']);
      expect(bus.calls, isEmpty);
    });

    test('helper failures become readable errors', () async {
      final FakeBus bus = busWith(['LANG=en_US.UTF-8']);
      Future<Object?> failure(int code, String stderr, {bool pkexec = true}) async {
        final FakeRunner runner = FakeRunner(
          executables: {'/helper', if (pkexec) '/usr/bin/pkexec'},
          respond: (_) => ProcessResult(1, code, '', stderr),
        );
        try {
          await withHelper(bus, runner).save(const SystemLocale({}), language: 'de_DE.UTF-8', formats: 'de_DE.UTF-8');
        } on LocaleChangeException catch (e) {
          return e.message;
        }
        return null;
      }

      expect(await failure(126, ''), 'Not authorized.');
      expect(await failure(127, ''), 'Not authorized.');
      expect(await failure(3, 'tarsier-set-locale: locale not installed: de_DE.UTF-8\n'),
          'locale not installed: de_DE.UTF-8');
      expect(await failure(1, ''), 'The locale helper failed (1).');
      expect(await failure(0, '', pkexec: false), 'pkexec is not installed.');
      expect(bus.calls, isEmpty);
    });
  });

  group('LanguagePage', () {
    Widget host(SettingsBackends b) =>
        MaterialApp(home: Scaffold(body: SettingsScope(backends: b, child: const LanguagePage())));

    testWidgets('without localed', (tester) async {
      await tester.pumpWidget(host(SettingsBackends.none));
      expect(find.textContaining('systemd-localed'), findsOneWidget);
    });

    testWidgets('shows names and changes the formats only', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final FakeBus bus = busWith(['LANG=en_US.UTF-8']);
      bus.onCall = (path, interface, method, args) {
        bus.setProps(localePath, localeInterface, {'Locale': args[0]});
        return const [];
      };
      await tester.pumpWidget(host(SettingsBackends(locale: client(bus))));
      await tester.pump();
      await tester.pump();
      expect(find.text('American English (United States)'), findsNWidgets(2));

      await tester.tap(find.text('American English (United States)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('German (Germany)').last);
      await tester.pumpAndSettle();
      expect(bus.calls.single.args[0].asStringArray(),
          ['LANG=en_US.UTF-8', for (final String c in formatCategories) '$c=de_DE.UTF-8']);
      expect(find.textContaining('Sign out and in again'), findsOneWidget);
    });
  });
}
