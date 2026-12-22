// Fuzz tests for everything that parses input another program controls:
// files other packages or users write, command output, D-Bus messages from
// session-bus peers. Each parser gets mutated variants of a valid sample and
// random input; it may reject input (return null or a default, or throw
// FormatException), but nothing else: no RangeError, TypeError, StateError
// or hang. The generator is seeded, so a failure reproduces; set
// TARSIER_FUZZ_ITERATIONS for a longer run.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:pangolin/core/audio/wpctl_audio.dart';
import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';
import 'package:pangolin/core/input/input_config.dart';
import 'package:pangolin/core/launcher/desktop_exec.dart';
import 'package:pangolin/core/monitor/procfs.dart';
import 'package:pangolin/core/network/network_manager_client.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/core/software/flatpak.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/core/text/text_file.dart';
import 'package:pangolin/core/time/timedate_client.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/services/dbus/image.dart';

final int iterations = int.tryParse(Platform.environment['TARSIER_FUZZ_ITERATIONS'] ?? '') ?? 400;

const String _alphabet = 'aZ09 \t\n\r=%"\'\\:;,.[]{}()<>#@!/-_~*?|&\$`\u0000\u00e9\u4e2d\u{1F600}';

String mutate(Random r, String seed) {
  final StringBuffer b = StringBuffer();
  final List<int> runes = seed.runes.toList();
  switch (r.nextInt(6)) {
    case 0: // random text
      for (int i = r.nextInt(200); i > 0; i--) {
        b.write(_alphabet[r.nextInt(_alphabet.length)]);
      }
      return b.toString();
    case 1: // truncated
      return String.fromCharCodes(runes.take(r.nextInt(runes.length + 1)));
    case 2: // repeated
      return seed * (1 + r.nextInt(4));
    default: // point mutations
      final List<int> out = [...runes];
      for (int i = 1 + r.nextInt(8); i > 0; i--) {
        final int pos = out.isEmpty ? 0 : r.nextInt(out.length + 1);
        final int c = _alphabet.runes.elementAt(r.nextInt(_alphabet.runes.length));
        switch (r.nextInt(3)) {
          case 0:
            out.insert(pos, c);
          case 1:
            if (pos < out.length) out.removeAt(pos);
          default:
            if (pos < out.length) out[pos] = c;
        }
      }
      return String.fromCharCodes(out);
  }
}

List<int> mutateBytes(Random r, List<int> seed) {
  final List<int> out = r.nextBool() ? [...seed] : [];
  for (int i = r.nextInt(64); i > 0; i--) {
    final int pos = out.isEmpty ? 0 : r.nextInt(out.length + 1);
    if (r.nextBool() || out.isEmpty) {
      out.insert(pos, r.nextInt(256));
    } else if (pos < out.length) {
      out[pos] = r.nextInt(256);
    }
  }
  return out;
}

/// Runs [body] on mutated variants of [seeds]; only FormatException may
/// escape.
void fuzz(String name, List<String> seeds, void Function(String input) body) {
  test(name, () {
    final Random r = Random(name.hashCode);
    for (final String s in seeds) {
      body(s); // the samples themselves must parse
    }
    for (int i = 0; i < iterations; i++) {
      final String input = mutate(r, seeds[r.nextInt(seeds.length)]);
      try {
        body(input);
      } on FormatException {
        // a clean refusal
      } catch (e, s) {
        fail('$name threw ${e.runtimeType} for ${jsonEncode(input)}: $e\n$s');
      }
    }
  });
}

void main() {
  group('desktop files and launch commands', () {
    fuzz('tokenizeExec / parseDesktopExec', [
      'firefox %u',
      r'"/opt/My App/run" --name="a b" %F',
      r'sh -c "echo \"\\$HOME\""',
      'app --x=%%done %i %c %k',
    ], (s) {
      tokenizeExec(s);
      parseDesktopExec(s, ExecContext(files: const ['/tmp/a b'], urls: [Uri.parse('https://x.org/')]));
    });
    fuzz(
        'parseMimeHandler',
        [
          '[Desktop Entry]\nName=Files\nIcon=folder\nMimeType=inode/directory;text/plain;\nType=Application\n',
        ],
        (s) => parseMimeHandler('a.desktop', s));
    fuzz(
        'parseDefaultApplications',
        [
          '[Default Applications]\ntext/plain=org.gnome.gedit.desktop;vim.desktop\n[Added Associations]\nimage/png=eog.desktop;\n',
        ],
        parseDefaultApplications);
    fuzz(
        'parseLoginSession',
        [
          '[Desktop Entry]\nName=Tarsier\nExec=tarsier-session\nDesktopNames=Tarsier;wlroots;\n',
        ],
        (s) => parseLoginSession('tarsier', s));
  });

  group('system files and command output', () {
    fuzz('parseOsRelease', ['NAME="Debian GNU/Linux"\nVERSION_ID="13"\nID=debian\n# c\nPRETTY_NAME=\'x\'\n'],
        parseOsRelease);
    fuzz('parseCpuInfo', ['processor\t: 0\nmodel name\t: AMD Ryzen 7\n\nprocessor\t: 1\nmodel name\t: AMD Ryzen 7\n'],
        parseCpuInfo);
    fuzz(
        'parseMemTotal / parseMemInfo', ['MemTotal:       16303284 kB\nMemAvailable:    9011264 kB\nSwapTotal: 0 kB\n'],
        (s) {
      parseMemTotal(s);
      parseMemInfo(s);
    });
    fuzz('parseProcStat', ['cpu  10 0 5 100 2 0 1 0 0 0\ncpu0 5 0 2 50 1 0 0 0 0 0\nintr 1\n'], parseProcStat);
    fuzz('parsePidStat', ['1234 (my (odd) app) S 1 1234 1234 0 -1 4194560 100 0 0 0 7 3 0 0 20 0 1 0 50 1000 200'],
        parsePidStat);
    fuzz('parsePidStatus', ['Name:\tbash\nUid:\t1000\t1000\t1000\t1000\nVmRSS:\t  4096 kB\n'], parsePidStatus);
    fuzz('parseCmdline', ['/usr/bin/foo\u0000--bar\u0000baz\u0000'], parseCmdline);
    fuzz('parsePasswd / parseUid', ['root:x:0:0:root:/root:/bin/bash\nana:x:1000:1000:Ana,,,:/home/ana:/bin/bash\n'],
        (s) {
      parsePasswd(s);
      parseUid(s);
    });
    fuzz(
        'parseNetDev',
        [
          'Inter-|   Receive\n face |bytes packets\n    lo: 100 2 0 0 0 0 0 0 100 2 0 0 0 0 0 0\n  eth0: 5 1 0 0 0 0 0 0 7 1 0 0 0 0 0 0\n',
        ],
        parseNetDev);
    fuzz(
        'parseDf',
        [
          'Filesystem 1B-blocks Used Available Mounted on\n/dev/sda1 1000 400 600 /\ntmpfs 10 0 10 /run\n',
        ],
        parseDf);
    fuzz(
        'parseWlrRandrJson',
        [
          '[{"name":"eDP-1","make":"BOE","model":"0x1","enabled":true,"modes":[{"width":1920,"height":1080,'
              '"refresh":60.0,"preferred":true,"current":true}],"position":{"x":0,"y":0},"transform":"normal","scale":1.0}]',
          '[{"name":1,"modes":"x","position":[],"scale":"big"},null,{}]',
          '[{"name":"HDMI-A-1","modes":[{"width":1e400,"height":"x","refresh":null},{}],"position":{"x":1e400}}]',
        ],
        parseWlrRandrJson);
    fuzz(
        'parseWlrRandrText',
        [
          'eDP-1 "BOE 0x1"\n  Enabled: yes\n  Modes:\n    1920x1080 px, 60.000000 Hz (preferred, current)\n'
              '  Position: 0,0\n  Transform: normal\n  Scale: 1.000000\n',
        ],
        parseWlrRandrText);
    fuzz('parseUserDirs', ['XDG_DESKTOP_DIR="\$HOME/Desktop"\nXDG_MUSIC_DIR="/srv/music"\n# x\n'],
        (s) => parseUserDirs(s, '/home/ana'));
    fuzz(
        'parseUserMounts', ['/dev/sdb1 /media/ana/USB vfat rw,nosuid 0 0\n/dev/sda1 / ext4 rw 0 0\n'], parseUserMounts);
    fuzz('parseXkbRulesList', ['! layout\n  us              English (US)\n  de              German\n\n! variant\n'],
        parseXkbRulesList);
    fuzz('parseZoneTab',
        ['# comment\nUS\t+404251-0740023\tAmerica/New_York\tEastern\nDE\t+5230+01322\tEurope/Berlin\n'], parseZoneTab);
    fuzz('parseWpctlVolume', ['Volume: 0.45', 'Volume: 1.00 [MUTED]'], parseWpctlVolume);
    fuzz('parseFlatpakPercent / parseColumns', ['Installing 1/2… ████ 45%  1.2 MB/s', 'a\tb\tc\nd\te\tf\n'], (s) {
      parseFlatpakPercent(s);
      parseColumns(s, 3);
    });
    fuzz('parseContentType', ['text/plain', 'standard::content-type: image/png\n'], parseContentType);
    fuzz('PackageId.parse', ['gimp;2.10.38-1;amd64;debian-trixie-main', 'a;;;'], PackageId.parse);
  });

  group('Tarsier configuration files', () {
    fuzz('IdleConfig.parse', ['lock_after=300\nscreen_off_after=600\n'], IdleConfig.parse);
    fuzz('InputConfig.parse', ['repeat_rate=25\nlayout=us,de\nvariant=,nodeadkeys\noptions=caps:escape\n'],
        InputConfig.parse);
  });

  group('bytes', () {
    test('decodeText and decodeSsid accept any bytes', () {
      final Random r = Random(7);
      final List<int> seed = [0xEF, 0xBB, 0xBF, ...utf8.encode('héllo\r\nwörld'), 0xFF, 0xFE];
      for (int i = 0; i < iterations; i++) {
        final List<int> bytes = mutateBytes(r, seed);
        try {
          decodeText(bytes);
        } on BinaryFileException {
          // binary refused, as documented
        }
        decodeSsid(bytes);
      }
    });

    test('greetd frames: only FormatException, never a crash', () {
      final Random r = Random(11);
      final List<int> seed = encodeGreetdMessage({'type': 'auth_message', 'auth_message_type': 'secret'});
      for (int i = 0; i < iterations; i++) {
        final GreetdFrameDecoder d = GreetdFrameDecoder();
        try {
          for (final Map<String, Object?> m in d.add(mutateBytes(r, seed))) {
            GreetdResponse.parse(m);
          }
        } on FormatException {
          // refused
        }
      }
    });
  });

  group('images from D-Bus peers', () {
    const List<int> extremes = [-2147483648, -1, 0, 1, 2, 3, 4, 7, 8, 64, 1023, 1024, 1025, 65536, 2147483647];

    test('notification image-data is checked before any allocation', () {
      final Random r = Random(13);
      int accepted = 0;
      for (int i = 0; i < iterations * 4; i++) {
        int pick() => r.nextBool() ? extremes[r.nextInt(extremes.length)] : r.nextInt(80);
        final int width = pick(), height = pick(), stride = pick();
        final bool alpha = r.nextBool();
        final List<int> data = List<int>.filled(r.nextInt(20000), 7);
        final RawDBusImage? image = rawImageFromNotification(
          width: width,
          height: height,
          rowStride: stride,
          hasAlpha: alpha,
          bitsPerSample: r.nextInt(10) == 0 ? pick() : 8,
          channels: r.nextInt(10) == 0 ? pick() : (alpha ? 4 : 3),
          data: data,
        );
        if (image != null) {
          accepted++;
          expect(image.width, inInclusiveRange(1, maxRawImageSide));
          expect(image.height, inInclusiveRange(1, maxRawImageSide));
          expect(image.rowStride, image.width * 4);
          expect(image.bytes.length, image.width * image.height * 4);
        }
      }
      expect(accepted, greaterThan(0), reason: 'the generator must also produce valid images');
    });

    test('notification image-data converts RGB with padding to RGBA', () {
      // 2x2 RGB, rows padded to 8 bytes.
      final RawDBusImage image = rawImageFromNotification(
        width: 2,
        height: 2,
        rowStride: 8,
        hasAlpha: false,
        bitsPerSample: 8,
        channels: 3,
        data: [1, 2, 3, 4, 5, 6, 0, 0, 7, 8, 9, 10, 11, 12],
      )!;
      expect(image.bytes, [1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255]);
      expect(
          rawImageFromNotification(
              width: 100000,
              height: 100000,
              rowStride: 400000,
              hasAlpha: true,
              bitsPerSample: 8,
              channels: 4,
              data: [1]),
          isNull);
      expect(
          rawImageFromNotification(
              width: 2,
              height: 2,
              rowStride: 8,
              hasAlpha: true,
              bitsPerSample: 8,
              channels: 4,
              data: List.filled(15, 0)),
          isNull);
    });

    test('tray pixmaps: ARGB to RGBA, inconsistent ones dropped', () {
      final RawDBusImage image = parseTrayPixmap(DBusStruct([
        const DBusInt32(1),
        const DBusInt32(1),
        DBusArray.byte([9, 1, 2, 3]),
      ]))!;
      expect(image.bytes, [1, 2, 3, 9]);
      expect(
          parseTrayPixmap(DBusStruct([
            const DBusInt32(64),
            const DBusInt32(64),
            DBusArray.byte([1, 2])
          ])),
          isNull);
      expect(parseTrayPixmap(DBusStruct([const DBusInt32(-1), const DBusInt32(1), DBusArray.byte([])])), isNull);
      expect(parseTrayPixmap(DBusStruct([const DBusString('x'), const DBusInt32(1), DBusArray.byte([])])), isNull);
      final Random r = Random(17);
      for (int i = 0; i < iterations; i++) {
        final int w = extremes[r.nextInt(extremes.length)], h = extremes[r.nextInt(extremes.length)];
        final RawDBusImage? p = rawImageFromArgb32(width: w, height: h, data: List<int>.filled(r.nextInt(5000), 1));
        if (p != null) expect(p.bytes.length, w * h * 4);
      }
    });
  });
}
