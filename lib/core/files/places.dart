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

import 'package:path/path.dart' as path;

/// Places are Linux paths whatever the build host.
final path.Context _p = path.posix;

/// `$XDG_CONFIG_HOME/user-dirs.dirs` (xdg-user-dirs): `XDG_<NAME>_DIR`
/// → absolute path. Values are `"$HOME/…"` or `"/…"`; anything else is
/// ignored, as the spec says. A directory equal to `$HOME` means the user
/// disabled it.
Map<String, String> parseUserDirs(String text, String home) {
  final Map<String, String> result = {};
  final RegExp line = RegExp(r'^\s*XDG_([A-Z]+)_DIR\s*=\s*"(.*)"\s*$');
  for (final String raw in text.split('\n')) {
    final RegExpMatch? m = line.firstMatch(raw);
    if (m == null) continue;
    String value = m.group(2)!.replaceAll(r'\"', '"');
    if (value.startsWith(r'$HOME')) {
      value = home + value.substring(5);
    } else if (!value.startsWith('/')) {
      continue;
    }
    value = _p.normalize(value);
    if (value == _p.normalize(home)) continue;
    result[m.group(1)!] = value;
  }
  return result;
}

/// A mounted volume the user may want to browse.
class Volume {
  final String device;
  final String mountPoint;
  final String type;

  const Volume(this.device, this.mountPoint, this.type);

  String get label => _p.basename(mountPoint);
}

/// `/proc/mounts` octal escapes (`\040` for a space).
String unescapeMount(String s) => s.replaceAllMapped(
      RegExp(r'\\([0-7]{3})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)),
    );

/// Removable and extra volumes from `/proc/mounts`: anything mounted below
/// `/media`, `/run/media` or `/mnt`, as udisks and users mount them.
List<Volume> parseUserMounts(String text) {
  final List<Volume> result = [];
  final Set<String> seen = {};
  for (final String line in text.split('\n')) {
    final List<String> f = line.split(' ');
    if (f.length < 3) continue;
    final String mount = unescapeMount(f[1]);
    final bool user = mount.startsWith('/media/') || mount.startsWith('/run/media/') || mount.startsWith('/mnt/');
    if (!user || !seen.add(mount)) continue;
    result.add(Volume(unescapeMount(f[0]), mount, f[2]));
  }
  result.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  return result;
}

/// Sidebar places, in order.
class Place {
  final String label;
  final String path;

  /// `home`, `desktop`, `documents`, `download`, `music`, `pictures`,
  /// `videos`, `root`.
  final String kind;

  const Place(this.label, this.path, this.kind);
}

/// Home, the XDG folders that exist, and the root of the file system.
List<Place> standardPlaces(String home, Map<String, String> userDirs, bool Function(String) isDir) {
  const List<(String, String, String)> wanted = [
    ('DESKTOP', 'Desktop', 'desktop'),
    ('DOCUMENTS', 'Documents', 'documents'),
    ('DOWNLOAD', 'Downloads', 'download'),
    ('MUSIC', 'Music', 'music'),
    ('PICTURES', 'Pictures', 'pictures'),
    ('VIDEOS', 'Videos', 'videos'),
  ];
  return [
    Place('Home', home, 'home'),
    for (final (String key, String label, String kind) in wanted)
      if (userDirs[key] case final String dir when isDir(dir)) Place(label, dir, kind),
    const Place('Computer', '/', 'root'),
  ];
}

/// The breadcrumbs of [path]: `('/', '/')`, then one per segment.
List<(String label, String path)> breadcrumbs(String path) {
  final String normal = _p.normalize(path);
  final List<(String, String)> result = [('/', '/')];
  String current = '/';
  for (final String segment in _p.split(normal).skip(1)) {
    current = _p.join(current, segment);
    result.add((segment, current));
  }
  return result;
}
