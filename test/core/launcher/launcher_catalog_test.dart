import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/overlays/launcher/launcher_view.dart';
import 'package:pangolin/core/launcher/launcher_catalog.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

DesktopEntry app(String id, String name, {String categories = '', String comment = '', String keywords = ''}) =>
    DesktopEntry.fromIni(
      '/usr/share/applications/$id.desktop',
      '[Desktop Entry]\nType=Application\nName=$name\nExec=$id\n'
          '${categories.isEmpty ? '' : 'Categories=$categories\n'}'
          '${comment.isEmpty ? '' : 'Comment=$comment\n'}'
          '${keywords.isEmpty ? '' : 'Keywords=$keywords\n'}',
    );

final List<DesktopEntry> apps = [
  app('firefox-esr', 'Firefox ESR', categories: 'Network;WebBrowser;', comment: 'Browse the Web'),
  app('org.gnome.Calculator', 'Calculator', categories: 'GNOME;GTK;Utility;Calculator;', keywords: 'math;sum;'),
  app('foot', 'Foot', categories: 'System;TerminalEmulator;', comment: 'Terminal emulator'),
  app('io.tarsier.Settings', 'Settings', categories: 'Settings;System;'),
  app('vlc', 'VLC media player', categories: 'AudioVideo;Player;Recorder;'),
  app('odd', 'Odd Tool'),
];

void main() {
  group('categories', () {
    test('first main category wins; Audio and Video join AudioVideo', () {
      expect(categoryFor(['GNOME', 'GTK', 'Utility', 'Calculator']).id, 'accessories');
      expect(categoryFor(['Video', 'Player']).id, 'media');
      expect(categoryFor(['Settings', 'System']).id, 'system');
      expect(categoryFor(['Science', 'Math']).id, 'education');
      expect(categoryFor(null), otherCategory);
      expect(categoryFor(['X-Unknown']), otherCategory);
    });

    test('only categories with apps, in launcher order, Other last', () {
      expect(categoriesPresent(apps.map((a) => a.categories)).map((c) => c.id),
          ['internet', 'media', 'accessories', 'system', 'other']);
    });
  });

  group('search', () {
    LauncherSearchText t(String name, {String? comment, List<String> keywords = const []}) =>
        LauncherSearchText(name: name, id: name.toLowerCase(), comment: comment, keywords: keywords);

    test('ranks name prefix, word prefix, name substring, other fields', () {
      expect(searchScore(t('Files'), 'fil'), 4);
      expect(searchScore(t('GNOME Files'), 'fil'), 3);
      expect(searchScore(t('Profiles'), 'fil'), 2);
      expect(searchScore(t('Nautilus', comment: 'Access and organize files'), 'fil'), 1);
      expect(searchScore(t('Calculator', keywords: ['math']), 'MATH'), 1);
      expect(searchScore(t('Calculator'), 'math'), 0);
    });

    test('every word must match somewhere', () {
      expect(searchScore(t('VLC media player'), 'media vlc'), greaterThan(0));
      expect(searchScore(t('VLC media player'), 'media zzz'), 0);
      expect(searchScore(t('Anything'), '   '), 1);
    });
  });

  group('prefs', () {
    test('favourites toggle; recents are newest first, unique, capped', () {
      LauncherPrefs p = const LauncherPrefs();
      p = p.toggleFavourite('a').toggleFavourite('b').toggleFavourite('a');
      expect(p.favourites, ['b']);
      for (int i = 0; i < 12; i++) {
        p = p.launched('app$i');
      }
      p = p.launched('app5');
      expect(p.recents.first, 'app5');
      expect(p.recents, hasLength(LauncherPrefs.maxRecents));
      expect(p.recents.where((r) => r == 'app5'), hasLength(1));
      expect(p.only({'b', 'app5'}), const LauncherPrefs(favourites: ['b'], recents: ['app5']));
    });

    test('id lists drop comments, junk and duplicates', () {
      expect(parseIdList('# c\nfirefox-esr\n\n../etc/passwd\nfoo bar\nfirefox-esr\norg.gnome.Calculator\n'),
          ['firefox-esr', 'org.gnome.Calculator']);
      expect(isValidDesktopId('a\nb'), isFalse);
    });

    test('store round trip in config and state dirs', () async {
      final Directory tmp = await Directory.systemTemp.createTemp('launcher');
      addTearDown(() => tmp.delete(recursive: true));
      final LauncherPrefsStore store =
          LauncherPrefsStore(configDir: '${tmp.path}/config', stateDir: '${tmp.path}/state');
      expect(await store.load(), const LauncherPrefs());
      const LauncherPrefs prefs = LauncherPrefs(favourites: ['foot'], recents: ['vlc', 'foot']);
      await store.save(prefs);
      expect(await store.load(), prefs);
      expect(File(store.favouritesPath).readAsStringSync(), contains('foot\n'));
      expect(File(store.recentsPath).existsSync(), isTrue);
    });
  });

  group('launcher entries', () {
    const Locale en = Locale('en');

    test('sections, filtering and search order', () {
      const LauncherPrefs prefs = LauncherPrefs(favourites: ['vlc', 'gone'], recents: ['foot', 'firefox-esr']);
      expect(launcherSections(apps, prefs).map((s) => s.id),
          ['all', 'favourites', 'recent', 'internet', 'media', 'accessories', 'system', 'other']);
      expect(launcherSections(apps, const LauncherPrefs()).map((s) => s.id).take(2), ['all', 'internet']);

      List<String> ids(LauncherSection s, [String q = '']) =>
          launcherEntries(apps: apps, section: s, prefs: prefs, query: q, locale: en).map((a) => a.id).toList();
      expect(ids(LauncherSection.all).first, 'org.gnome.Calculator');
      expect(ids(LauncherSection.favourites), ['vlc']);
      expect(ids(LauncherSection.recent), ['foot', 'firefox-esr']);
      expect(ids(const LauncherSection('system', 'System', Icons.abc)), ['foot', 'io.tarsier.Settings']);
      expect(ids(LauncherSection.favourites, 'term'), ['foot'], reason: 'a search covers every app');
      expect(ids(LauncherSection.all, 'math'), ['org.gnome.Calculator']);
    });
  });

  group('LauncherBrowser', () {
    late List<String> launched;
    late List<String> favourited;
    late List<String> pinned;
    late List<String> uninstalled;

    Future<void> pump(WidgetTester tester, {LauncherPrefs prefs = const LauncherPrefs(), bool uninstall = true}) async {
      launched = [];
      favourited = [];
      pinned = [];
      uninstalled = [];
      tester.view.physicalSize = const Size(720, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LauncherBrowser(
            applications: apps,
            prefs: prefs,
            actions: LauncherActions(
              launch: (a) => launched.add(a.id),
              toggleFavourite: favourited.add,
              togglePin: pinned.add,
              isPinned: (id) => id == 'foot',
              uninstall: uninstall ? (a) => uninstalled.add(a.filePath!) : null,
              icon: (_) => const SizedBox.square(dimension: 32),
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('type to search, Enter starts the best match', (tester) async {
      await pump(tester);
      expect(find.text('All apps'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'calc');
      await tester.pump();
      expect(find.text('Calculator'), findsOneWidget);
      expect(find.text('Firefox ESR'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(launched, ['org.gnome.Calculator']);

      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump();
      expect(find.text('No apps match "zzz"'), findsOneWidget);
    });

    testWidgets('categories filter; favourites and recents appear when used', (tester) async {
      await pump(tester, prefs: const LauncherPrefs(favourites: ['vlc'], recents: ['foot']));
      await tester.tap(find.text('Internet'));
      await tester.pump();
      expect(find.text('Firefox ESR'), findsOneWidget);
      expect(find.text('Calculator'), findsNothing);
      await tester.tap(find.text('Favourites'));
      await tester.pump();
      expect(find.text('VLC media player'), findsOneWidget);
      await tester.tap(find.text('Recent'));
      await tester.pump();
      expect(find.text('Foot'), findsOneWidget);
      await tester.tap(find.text('Foot'));
      expect(launched, ['foot']);
    });

    testWidgets('star and the right-click menu', (tester) async {
      await pump(tester);
      await tester.tap(find.byTooltip('Add Calculator to favourites'));
      expect(favourited, ['org.gnome.Calculator']);

      await tester.tap(find.text('Foot'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Unpin from taskbar'), findsOneWidget);
      await tester.tap(find.text('Uninstall…'));
      await tester.pumpAndSettle();
      expect(uninstalled, ['/usr/share/applications/foot.desktop']);

      await tester.tap(find.text('Foot'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpin from taskbar'));
      await tester.pumpAndSettle();
      expect(pinned, ['foot']);
    });

    testWidgets('no Uninstall without Software', (tester) async {
      await pump(tester, uninstall: false);
      await tester.tap(find.text('Foot'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Add to favourites'), findsOneWidget);
      expect(find.text('Uninstall…'), findsNothing);
    });
  });
}
