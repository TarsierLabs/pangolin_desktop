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

import 'package:path/path.dart' as p;
import 'package:pangolin/core/apps/mime_apps.dart' show DirectoryLister;

/// Wallpapers shipped in the app bundle (paths below `assets/`).
const List<String> bundledWallpapers = [
  'images/wallpapers/modern.png',
  'images/wallpapers/lucerne.png',
];

const Set<String> wallpaperExtensions = {'.jpg', '.jpeg', '.png', '.webp'};

/// Where distributions and users put wallpapers (no network involved).
List<String> wallpaperDirs({required String dataHome, required List<String> dataDirs}) => [
      p.join(dataHome, 'backgrounds'),
      for (final String d in dataDirs) p.join(d, 'backgrounds'),
    ];

/// Image files below [dirs], de-duplicated and sorted by name.
List<String> findLocalWallpapers(List<String> dirs, DirectoryLister list) {
  final Set<String> seen = {};
  final List<String> found = [];
  for (final String dir in dirs) {
    for (final String file in list(dir)) {
      if (!wallpaperExtensions.contains(p.extension(file).toLowerCase())) continue;
      if (seen.add(file)) found.add(file);
    }
  }
  found.sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
  return found;
}
