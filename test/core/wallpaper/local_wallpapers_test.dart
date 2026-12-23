import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/wallpaper/local_wallpapers.dart';
import 'package:path/path.dart' as p;

void main() {
  test('finds images in the backgrounds dirs, sorted, without duplicates', () {
    final List<String> dirs = wallpaperDirs(dataHome: '/h', dataDirs: ['/usr/share', '/usr/share']);
    expect(dirs, [p.join('/h', 'backgrounds'), p.join('/usr/share', 'backgrounds'), p.join('/usr/share', 'backgrounds')]);
    final Map<String, List<String>> tree = {
      p.join('/usr/share', 'backgrounds'): [
        '/usr/share/backgrounds/tarsier/b.JPG',
        '/usr/share/backgrounds/a.png',
        '/usr/share/backgrounds/readme.txt',
        '/usr/share/backgrounds/c.xml',
      ],
    };
    expect(
      findLocalWallpapers(dirs, (d) => tree[d] ?? const []),
      ['/usr/share/backgrounds/a.png', '/usr/share/backgrounds/tarsier/b.JPG'],
    );
  });
}
