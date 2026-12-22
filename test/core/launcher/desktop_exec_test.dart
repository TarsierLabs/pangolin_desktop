import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/launcher/desktop_exec.dart';

void main() {
  group('unescapeDesktopString', () {
    test('decodes the general string escapes', () {
      expect(unescapeDesktopString(r'a\sb\tc\nd\re\\f'), 'a b\tc\nd\re\\f');
    });

    test('leaves unknown escapes and a trailing backslash alone', () {
      expect(unescapeDesktopString(r'\q'), r'\q');
      expect(unescapeDesktopString(r'end\'), r'end\');
    });
  });

  group('tokenizeExec', () {
    test('splits on whitespace and collapses repeats', () {
      expect(
        tokenizeExec('gedit  --new-window\t%U'),
        const [ExecToken('gedit'), ExecToken('--new-window'), ExecToken('%U')],
      );
    });

    test('keeps quoted arguments together and marks them quoted', () {
      expect(
        tokenizeExec('"/opt/My App/bin/app" --title "Hello World"'),
        const [
          ExecToken('/opt/My App/bin/app', quoted: true),
          ExecToken('--title'),
          ExecToken('Hello World', quoted: true),
        ],
      );
    });

    test('handles the four escapable characters inside quotes', () {
      expect(
        tokenizeExec(r'sh -c "echo \"\$HOME\" \`x\` \\"'),
        const [
          ExecToken('sh'),
          ExecToken('-c'),
          ExecToken(r'echo "$HOME" `x` \', quoted: true),
        ],
      );
    });

    test('keeps other backslashes inside quotes literally', () {
      expect(tokenizeExec(r'"a\nb"'), const [ExecToken(r'a\nb', quoted: true)]);
    });

    test('an empty quoted argument is preserved', () {
      expect(
        tokenizeExec('prog ""'),
        const [ExecToken('prog'), ExecToken('', quoted: true)],
      );
    });

    test('throws on an unterminated quote', () {
      expect(() => tokenizeExec('prog "oops'), throwsFormatException);
    });
  });

  group('expandExec', () {
    const ctx = ExecContext(
      files: ['/home/u/a b.txt', '/home/u/c.txt'],
      icon: 'org.example.App',
      name: 'Example App',
      desktopFilePath: '/usr/share/applications/org.example.App.desktop',
    );

    List<String> expand(String exec, [ExecContext c = ctx]) =>
        expandExec(tokenizeExec(exec), c);

    test('%f takes the first file, %F all files', () {
      expect(expand('app %f'), ['app', '/home/u/a b.txt']);
      expect(expand('app %F'), ['app', '/home/u/a b.txt', '/home/u/c.txt']);
    });

    test('%u/%U pass local files as file:// URLs', () {
      expect(expand('app %u'), ['app', 'file:///home/u/a%20b.txt']);
      expect(expand('app %U').length, 3);
    });

    test('file codes expand to nothing when no files are given', () {
      expect(expand('app %U --flag %f', const ExecContext()), ['app', '--flag']);
    });

    test('%i expands to --icon <icon>, or nothing without an icon', () {
      expect(expand('app %i'), ['app', '--icon', 'org.example.App']);
      expect(expand('app %i', const ExecContext()), ['app']);
    });

    test('%c and %k expand inside an argument', () {
      expect(
        expand('app --name=%c --from=%k'),
        [
          'app',
          '--name=Example App',
          '--from=/usr/share/applications/org.example.App.desktop',
        ],
      );
    });

    test('%% is a literal percent, also inside quotes', () {
      expect(expand('app 100%% "50%%"'), ['app', '100%', '50%']);
    });

    test('field codes inside quotes are not expanded', () {
      expect(expand('app "%f"'), ['app', '%f']);
    });

    test('deprecated codes are removed', () {
      expect(expand('app %d %D %n %N %v %m'), ['app']);
    });

    test('unknown codes and misplaced list codes are rejected', () {
      expect(() => expand('app %z'), throwsFormatException);
      expect(() => expand('app --files=%F'), throwsFormatException);
      expect(() => expand('app 100%'), throwsFormatException);
    });

    test('file:// URLs are usable by %f; other schemes are not', () {
      final c = ExecContext(
        urls: [Uri.parse('file:///tmp/x.png'), Uri.parse('https://e.org/y')],
      );
      expect(expand('app %F', c), ['app', '/tmp/x.png']);
      expect(expand('app %U', c), ['app', 'file:///tmp/x.png', 'https://e.org/y']);
    });
  });

  group('parseDesktopExec', () {
    test('applies string unescaping before Exec quoting', () {
      // In the file, a literal backslash in a quoted arg is written \\\\.
      // \s becomes a real space, which separates unquoted arguments.
      expect(
        parseDesktopExec(r'prog "a\\\\b" x\sy "p\sq"'),
        ['prog', r'a\b', 'x', 'y', 'p q'],
      );
    });

    test('real-world entries', () {
      expect(
        parseDesktopExec('firefox-esr %u'),
        ['firefox-esr'],
      );
      expect(
        parseDesktopExec(
          'env GDK_BACKEND=x11 /usr/bin/code --unity-launch %F',
          const ExecContext(files: ['/w']),
        ),
        ['env', 'GDK_BACKEND=x11', '/usr/bin/code', '--unity-launch', '/w'],
      );
      expect(
        parseDesktopExec('flatpak run --branch=stable --arch=x86_64 '
            '--command=gimp-2.10 --file-forwarding org.gimp.GIMP @@u %U @@'),
        [
          'flatpak', 'run', '--branch=stable', '--arch=x86_64',
          '--command=gimp-2.10', '--file-forwarding', 'org.gimp.GIMP',
          '@@u', '@@',
        ],
      );
    });

    test('rejects empty commands', () {
      expect(() => parseDesktopExec(''), throwsFormatException);
      expect(() => parseDesktopExec('%U'), throwsFormatException);
    });
  });
}
