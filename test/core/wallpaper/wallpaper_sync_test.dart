import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/wallpaper/wallpaper_sync.dart';
import 'package:path/path.dart' as p;

import '../fakes/fake_runner.dart';

void main() {
  late Directory tmp;
  late FakeRunner runner;
  late List<Uri> fetched;

  WallpaperSync sync({Uint8List? body}) => WallpaperSync(
        runner: runner,
        stateDir: p.join(tmp.path, 'state'),
        cacheDir: p.join(tmp.path, 'cache'),
        assetRoot: '/usr/lib/tarsier/shell/data/flutter_assets',
        pathEnv: '/usr/bin',
        fetch: (url) async {
          fetched.add(url);
          return body ?? Uint8List.fromList([1, 2, 3]);
        },
      );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tarsier_wp');
    runner = FakeRunner(
      executables: {'/usr/bin/systemctl'},
      respond: (_) => ProcessResult(1, 0, '', ''),
    );
    fetched = [];
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('assets resolve inside the bundle, files stay as they are', () async {
    expect(
      await sync().localFileFor(WallpaperKind.asset, 'assets/images/wallpapers/a.jpg'),
      p.join('/usr/lib/tarsier/shell/data/flutter_assets', 'assets/images/wallpapers/a.jpg'),
    );
    expect(await sync().localFileFor(WallpaperKind.file, '/home/u/pic.png'), '/home/u/pic.png');
  });

  test('downloads over https once, into the cache', () async {
    final s = sync();
    const url = 'https://example.org/wall/photo.JPG';
    final String first = await s.localFileFor(WallpaperKind.network, url);
    final String second = await s.localFileFor(WallpaperKind.network, url);

    expect(first, second);
    expect(p.basename(first), endsWith('.jpg'));
    expect(File(first).readAsBytesSync(), [1, 2, 3]);
    expect(fetched, hasLength(1));
  });

  test('plain http and empty downloads are refused', () {
    expect(sync().localFileFor(WallpaperKind.network, 'http://example.org/a.jpg'), throwsArgumentError);
    expect(
      sync(body: Uint8List(0)).localFileFor(WallpaperKind.network, 'https://example.org/b.jpg'),
      throwsFormatException,
    );
  });

  test('restartUnit runs systemctl --user restart', () async {
    await sync().restartUnit();
    expect(runner.calls, [
      ['/usr/bin/systemctl', '--user', 'restart', 'tarsier-wallpaper.service'],
    ]);
  });

  test(
    'apply points the state symlink at the file and restarts swaybg',
    () async {
      final File picture = File(p.join(tmp.path, 'pic.png'))..writeAsBytesSync([0]);
      final s = sync();
      await s.apply(WallpaperKind.file, picture.path);
      await s.apply(WallpaperKind.file, picture.path); // replacing works too

      expect(Link(s.linkPath).targetSync(), picture.path);
      expect(runner.calls, hasLength(2));
    },
    // Creating symlinks needs extra privileges on Windows.
    skip: Platform.isWindows,
  );

  test('apply refuses a missing file without touching the unit', () {
    expect(sync().apply(WallpaperKind.file, p.join(tmp.path, 'missing.png')),
        throwsA(isA<FileSystemException>()));
    expect(runner.calls, isEmpty);
  });

  test('cache names are stable and distinct', () {
    expect(wallpaperCacheFileName('https://a/x.png'), wallpaperCacheFileName('https://a/x.png'));
    expect(wallpaperCacheFileName('https://a/x.png') == wallpaperCacheFileName('https://a/y.png'), isFalse);
    expect(wallpaperCacheFileName('https://a/x?raw=1'), isNot(contains('?')));
    expect(fnv1a32Hex(''), '811c9dc5');
    expect(fnv1a32Hex('a'), 'e40c292c');
  });
}
