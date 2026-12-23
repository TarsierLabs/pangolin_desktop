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

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('LauncherCatalog');

/// A launcher section, built from the freedesktop main categories.
@immutable
class LauncherCategory {
  final String id;
  final String label;

  /// The freedesktop `Categories` values that put an app here.
  final List<String> desktopCategories;

  const LauncherCategory(this.id, this.label, this.desktopCategories);

  @override
  String toString() => 'LauncherCategory($id)';
}

/// In the order the launcher shows them. The menu specification's main
/// categories; Audio and Video join AudioVideo.
const List<LauncherCategory> launcherCategories = [
  LauncherCategory('internet', 'Internet', ['Network']),
  LauncherCategory('office', 'Office', ['Office']),
  LauncherCategory('graphics', 'Graphics', ['Graphics']),
  LauncherCategory('media', 'Sound & Video', ['AudioVideo', 'Audio', 'Video']),
  LauncherCategory('games', 'Games', ['Game']),
  LauncherCategory('education', 'Education', ['Education', 'Science']),
  LauncherCategory('development', 'Development', ['Development']),
  LauncherCategory('accessories', 'Accessories', ['Utility']),
  LauncherCategory('system', 'System', ['System', 'Settings']),
];

/// Apps without a main category.
const LauncherCategory otherCategory = LauncherCategory('other', 'Other', []);

/// The section for an app's `Categories`: the first main category listed
/// in the file (the specification asks for exactly one), else Other.
LauncherCategory categoryFor(List<String>? categories) {
  for (final String c in categories ?? const <String>[]) {
    for (final LauncherCategory l in launcherCategories) {
      if (l.desktopCategories.contains(c)) return l;
    }
  }
  return otherCategory;
}

/// The categories that have at least one app, in launcher order, Other
/// last.
List<LauncherCategory> categoriesPresent(Iterable<List<String>?> apps) {
  final Set<String> ids = {for (final List<String>? c in apps) categoryFor(c).id};
  return [
    for (final LauncherCategory l in launcherCategories)
      if (ids.contains(l.id)) l,
    if (ids.contains(otherCategory.id)) otherCategory,
  ];
}

/// What the launcher searches for one app.
@immutable
class LauncherSearchText {
  final String name;
  final String? genericName;
  final String? comment;
  final List<String> keywords;
  final String id;

  const LauncherSearchText({
    required this.name,
    required this.id,
    this.genericName,
    this.comment,
    this.keywords = const [],
  });
}

/// How well [app] matches [query], 0 for no match. Every word of the query
/// must appear somewhere; a name that starts with the query ranks first,
/// then names containing it, then the other fields. Case is ignored.
int searchScore(LauncherSearchText app, String query) {
  final List<String> words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return 1;
  final String name = app.name.toLowerCase();
  final String rest = [app.genericName, app.comment, ...app.keywords, app.id]
      .whereType<String>()
      .map((s) => s.toLowerCase())
      .join('\n');
  for (final String w in words) {
    if (!name.contains(w) && !rest.contains(w)) return 0;
  }
  final String q = words.join(' ');
  if (name.startsWith(q)) return 4;
  if (name.split(RegExp(r'[\s\-_.]+')).any((part) => part.startsWith(words.first))) return 3;
  if (name.contains(q)) return 2;
  return 1;
}

/// Favourite and recently started apps, by desktop id.
@immutable
class LauncherPrefs {
  static const int maxRecents = 8;

  final List<String> favourites;

  /// Most recent first.
  final List<String> recents;

  const LauncherPrefs({this.favourites = const [], this.recents = const []});

  bool isFavourite(String id) => favourites.contains(id);

  LauncherPrefs toggleFavourite(String id) => LauncherPrefs(
        favourites: isFavourite(id) ? [...favourites.where((f) => f != id)] : [...favourites, id],
        recents: recents,
      );

  LauncherPrefs launched(String id) => LauncherPrefs(
        favourites: favourites,
        recents: [id, ...recents.where((r) => r != id)].take(maxRecents).toList(),
      );

  /// Forgets ids of apps that are no longer installed.
  LauncherPrefs only(Set<String> installed) => LauncherPrefs(
        favourites: favourites.where(installed.contains).toList(),
        recents: recents.where(installed.contains).toList(),
      );

  @override
  bool operator ==(Object other) =>
      other is LauncherPrefs && listEquals(other.favourites, favourites) && listEquals(other.recents, recents);

  @override
  int get hashCode => Object.hash(Object.hashAll(favourites), Object.hashAll(recents));
}

/// A desktop id as the specification allows: no path separators, no
/// control characters or line breaks.
bool isValidDesktopId(String id) => id.isNotEmpty && id.length <= 255 && RegExp(r'^[A-Za-z0-9_.\-+@]+$').hasMatch(id);

/// One id per line, `#` comments; invalid lines and duplicates dropped.
List<String> parseIdList(String text) {
  final List<String> ids = [];
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || !isValidDesktopId(line) || ids.contains(line)) continue;
    ids.add(line);
  }
  return ids;
}

/// Favourites in `$XDG_CONFIG_HOME/tarsier/launcher-favourites` (a
/// setting); recents in `$XDG_STATE_HOME/tarsier/launcher-recent` (state
/// that may be deleted).
class LauncherPrefsStore {
  final String configDir;
  final String stateDir;

  const LauncherPrefsStore({required this.configDir, required this.stateDir});

  String get favouritesPath => p.join(configDir, 'launcher-favourites');
  String get recentsPath => p.join(stateDir, 'launcher-recent');

  Future<LauncherPrefs> load() async {
    Future<List<String>> read(String path) async {
      try {
        final File f = File(path);
        if (!await f.exists()) return const [];
        return parseIdList((await f.readAsString()).replaceAll('\r', ''));
      } catch (e) {
        _log.warning('Could not read $path', e);
        return const [];
      }
    }

    final List<String> recents = await read(recentsPath);
    return LauncherPrefs(
      favourites: await read(favouritesPath),
      recents: recents.take(LauncherPrefs.maxRecents).toList(),
    );
  }

  Future<void> save(LauncherPrefs prefs) async {
    await _write(favouritesPath, '# Tarsier launcher favourites, one desktop id per line\n', prefs.favourites);
    await _write(recentsPath, '# Recently started apps, newest first\n', prefs.recents);
  }

  Future<void> _write(String path, String header, List<String> ids) async {
    try {
      await Directory(p.dirname(path)).create(recursive: true);
      final File temp = File('$path.new');
      await temp.writeAsString('$header${ids.where(isValidDesktopId).map((i) => '$i\n').join()}', flush: true);
      await temp.rename(path);
    } catch (e) {
      _log.warning('Could not save $path', e);
    }
  }
}
