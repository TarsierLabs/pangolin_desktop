import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:path/path.dart' as p;

void main() {
  test('parses [Default Applications] only, first key wins', () {
    final Map<String, List<String>> d = parseDefaultApplications('''
# comment
[Added Associations]
text/plain=gedit.desktop;
[Default Applications]
text/plain=org.gnome.TextEditor.desktop;gedit.desktop;
x-scheme-handler/https=firefox-esr.desktop
text/plain=ignored.desktop;
[Removed Associations]
image/png=eog.desktop;
''');
    expect(d['text/plain'], ['org.gnome.TextEditor.desktop', 'gedit.desktop']);
    expect(d['x-scheme-handler/https'], ['firefox-esr.desktop']);
    expect(d.containsKey('image/png'), isFalse);
  });

  group('setDefaultApplications', () {
    test('creates the group in an empty file', () {
      expect(
        setDefaultApplications('', {'text/plain': 'a.desktop'}),
        '[Default Applications]\ntext/plain=a.desktop;\n',
      );
    });

    test('replaces keys in place, keeps everything else, drops duplicates', () {
      const String before = '# mine\n'
          '[Added Associations]\n'
          'text/plain=b.desktop;\n'
          '\n'
          '[Default Applications]\n'
          'text/plain=old.desktop;\n'
          'image/png=eog.desktop;\n'
          'text/plain=dup.desktop;\n'
          '\n'
          '[Removed Associations]\n'
          'video/mp4=x.desktop;\n';
      final String after = setDefaultApplications(before, {
        'text/plain': 'new.desktop',
        'inode/directory': 'files.desktop',
      });
      expect(after, '# mine\n'
          '[Added Associations]\n'
          'text/plain=b.desktop;\n'
          '\n'
          '[Default Applications]\n'
          'text/plain=new.desktop;\n'
          'image/png=eog.desktop;\n'
          'inode/directory=files.desktop;\n'
          '\n'
          '[Removed Associations]\n'
          'video/mp4=x.desktop;\n');
      expect(parseDefaultApplications(after)['text/plain'], ['new.desktop']);
    });

    test('appends the group after other groups', () {
      expect(
        setDefaultApplications('[Added Associations]\na/b=c.desktop;\n', {'x/y': 'z.desktop'}),
        '[Added Associations]\na/b=c.desktop;\n\n[Default Applications]\nx/y=z.desktop;\n',
      );
    });
  });

  test('lookup order: desktop-specific before generic, config before data', () {
    expect(
      mimeappsListPaths(
        configHome: '/h/.config',
        configDirs: ['/etc/xdg'],
        dataHome: '/h/.local/share',
        dataDirs: ['/usr/share'],
        desktops: ['Tarsier'],
      ),
      [
        p.join('/h/.config', 'tarsier-mimeapps.list'),
        p.join('/h/.config', 'mimeapps.list'),
        p.join('/etc/xdg', 'tarsier-mimeapps.list'),
        p.join('/etc/xdg', 'mimeapps.list'),
        p.join('/h/.local/share', 'applications', 'tarsier-mimeapps.list'),
        p.join('/h/.local/share', 'applications', 'mimeapps.list'),
        p.join('/usr/share', 'applications', 'tarsier-mimeapps.list'),
        p.join('/usr/share', 'applications', 'mimeapps.list'),
      ],
    );
  });

  test('desktop entries: only visible applications with MIME types', () {
    final MimeHandler h = parseMimeHandler('firefox-esr.desktop', '''
[Desktop Entry]
Type=Application
Name=Firefox ESR
Name[de]=Firefox ESR (de)
Icon=firefox-esr
MimeType=text/html;x-scheme-handler/https;
[Desktop Action new-window]
Name=New Window
''')!;
    expect(h.name, 'Firefox ESR');
    expect(h.mimeTypes, {'text/html', 'x-scheme-handler/https'});
    expect(parseMimeHandler('a.desktop', '[Desktop Entry]\nName=A\nNoDisplay=true\nMimeType=a/b;\n'), isNull);
    expect(parseMimeHandler('a.desktop', '[Desktop Entry]\nName=A\n'), isNull);
    expect(parseMimeHandler('a.desktop', '[Desktop Entry]\nType=Link\nName=A\nMimeType=a/b;\n'), isNull);
  });

  test('desktop ids of nested entries', () {
    expect(
      desktopIdFor(p.join('/usr/share', 'applications'),
          p.join('/usr/share', 'applications', 'kde4', 'okular.desktop')),
      'kde4-okular.desktop',
    );
  });

  test('store: defaults skip uninstalled apps; setDefault writes the user list', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('mime');
    addTearDown(() => tmp.delete(recursive: true));
    final String config = p.join(tmp.path, 'config');
    final String sysApps = p.join(tmp.path, 'usr', 'applications');
    final Map<String, String> files = {
      p.join(sysApps, 'editor.desktop'):
          '[Desktop Entry]\nName=Editor\nMimeType=text/plain;\n',
      p.join(sysApps, 'viewer.desktop'):
          '[Desktop Entry]\nName=Viewer\nMimeType=image/png;\n',
      p.join(tmp.path, 'usr', 'applications', 'mimeapps.list'):
          '[Default Applications]\ntext/plain=gone.desktop;editor.desktop;\n',
    };
    final MimeAppsStore store = MimeAppsStore(
      configHome: config,
      configDirs: const [],
      dataHome: p.join(tmp.path, 'home'),
      dataDirs: [p.join(tmp.path, 'usr')],
      desktops: const [],
      read: (path) async =>
          files[path] ?? (File(path).existsSync() ? File(path).readAsStringSync() : null),
      list: (dir) => files.keys.where((f) => p.dirname(f) == dir).toList(),
    );
    final Map<String, MimeHandler> installed = await store.handlers();
    expect(installed.keys, unorderedEquals(['editor.desktop', 'viewer.desktop']));
    expect(await store.defaultFor('text/plain', installed), 'editor.desktop');
    expect(await store.defaultFor('image/png', installed), isNull);

    await store.setDefault(['image/png', 'image/jpeg'], 'viewer.desktop');
    expect(await store.defaultFor('image/png', installed), 'viewer.desktop');
    expect(File(store.userListPath).readAsStringSync(),
        contains('image/jpeg=viewer.desktop;'));
    expect(() => store.setDefault(['a/b'], '../evil'), throwsArgumentError);
  });
}
