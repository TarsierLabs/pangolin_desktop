import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/greetd/greetd.dart';
import 'package:pangolin/core/greetd/login_sessions.dart';

/// Answers greetd requests from a script and records them.
class FakeGreetdConnection implements GreetdConnection {
  final List<Map<String, Object?>> requests = [];
  final List<Map<String, Object?>> replies;
  bool closed = false;

  FakeGreetdConnection(this.replies);

  @override
  Future<Map<String, Object?>> request(Map<String, Object?> message) async {
    requests.add(message);
    if (replies.isEmpty) throw const SocketException('no scripted reply');
    return replies.removeAt(0);
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  group('framing', () {
    test('a message is a host-endian length and JSON', () {
      final Uint8List bytes = encodeGreetdMessage({'type': 'cancel_session'});
      final int length = ByteData.sublistView(bytes, 0, 4).getUint32(0, Endian.host);
      expect(length, bytes.length - 4);
      expect(jsonDecode(utf8.decode(bytes.sublist(4))), {'type': 'cancel_session'});
    });

    test('the decoder handles split and joined messages', () {
      final GreetdFrameDecoder decoder = GreetdFrameDecoder();
      final Uint8List a = encodeGreetdMessage({'type': 'success'});
      final Uint8List b = encodeGreetdMessage({'type': 'error', 'error_type': 'error', 'description': 'é'});
      final List<int> all = [...a, ...b];
      expect(decoder.add(all.sublist(0, 3)), isEmpty);
      expect(decoder.add(all.sublist(3, a.length + 2)), [
        {'type': 'success'},
      ]);
      expect(decoder.add(all.sublist(a.length + 2)), [
        {'type': 'error', 'error_type': 'error', 'description': 'é'},
      ]);
    });

    test('oversized or non-object messages are refused', () {
      final ByteData big = ByteData(4)..setUint32(0, maxGreetdMessageBytes + 1, Endian.host);
      expect(() => GreetdFrameDecoder().add(big.buffer.asUint8List()), throwsFormatException);
      final List<int> body = utf8.encode('[1]');
      final ByteData header = ByteData(4)..setUint32(0, body.length, Endian.host);
      expect(() => GreetdFrameDecoder().add([...header.buffer.asUint8List(), ...body]), throwsFormatException);
    });
  });

  group('responses', () {
    test('parse', () {
      expect(GreetdResponse.parse({'type': 'success'}), isA<GreetdSuccess>());
      final GreetdResponse err = GreetdResponse.parse({'type': 'error', 'error_type': 'auth_error', 'description': 'x'});
      expect(err, isA<GreetdError>().having((e) => e.authFailed, 'authFailed', isTrue));
      final GreetdResponse msg =
          GreetdResponse.parse({'type': 'auth_message', 'auth_message_type': 'secret', 'auth_message': 'Password:'});
      expect(msg, isA<GreetdAuthMessage>().having((m) => m.type, 'type', GreetdPromptType.secret));
      expect(() => GreetdResponse.parse({'type': 'auth_message', 'auth_message_type': 'x'}), throwsFormatException);
      expect(() => GreetdResponse.parse({'type': 'nope'}), throwsFormatException);
    });

    test('the client sends greetd-ipc requests', () async {
      final FakeGreetdConnection c = FakeGreetdConnection([
        for (int i = 0; i < 4; i++) {'type': 'success'},
      ]);
      final GreetdClient client = GreetdClient(c);
      await client.createSession('ana');
      await client.respond(null);
      await client.startSession(['tarsier-session'], env: ['A=b']);
      await client.cancelSession();
      expect(c.requests, [
        {'type': 'create_session', 'username': 'ana'},
        {'type': 'post_auth_message_response', 'response': null},
        {
          'type': 'start_session',
          'cmd': ['tarsier-session'],
          'env': ['A=b'],
        },
        {'type': 'cancel_session'},
      ]);
    });
  });

  test('socket connection talks over a UNIX socket', () async {
    final Directory dir = await Directory.systemTemp.createTemp('greetd');
    addTearDown(() => dir.delete(recursive: true));
    final String path = '${dir.path}/sock';
    final ServerSocket server = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
    addTearDown(server.close);
    final List<Map<String, Object?>> received = [];
    server.listen((Socket s) {
      final GreetdFrameDecoder d = GreetdFrameDecoder();
      s.listen((chunk) {
        for (final Map<String, Object?> m in d.add(chunk)) {
          received.add(m);
          // Reply in two writes to exercise reassembly.
          final Uint8List reply =
              encodeGreetdMessage({'type': 'auth_message', 'auth_message_type': 'secret', 'auth_message': 'Password:'});
          s.add(reply.sublist(0, 2));
          Timer(const Duration(milliseconds: 5), () => s.add(reply.sublist(2)));
        }
      });
    });
    final GreetdClient client = GreetdClient(await SocketGreetdConnection.connect(path));
    final GreetdResponse r = await client.createSession('ana');
    expect(r, isA<GreetdAuthMessage>());
    expect(received, [
      {'type': 'create_session', 'username': 'ana'},
    ]);
    await client.close();
  }, skip: !Platform.isLinux && !Platform.isMacOS ? 'UNIX sockets need Linux or macOS' : false);

  group('login sessions', () {
    test('desktop files', () {
      final LoginSession? s = parseLoginSession(
        'tarsier',
        '[Desktop Entry]\nName=Tarsier\nExec=tarsier-session\nDesktopNames=Tarsier;wlroots;\nType=Application\n',
      );
      expect(s!.command, ['tarsier-session']);
      expect(s.environment, [
        'XDG_SESSION_TYPE=wayland',
        'XDG_SESSION_DESKTOP=tarsier',
        'XDG_CURRENT_DESKTOP=Tarsier:wlroots',
      ]);
      expect(parseLoginSession('a', '[Desktop Entry]\nName=A\nExec="/usr/bin/a b" --x\n')!.command, ['/usr/bin/a b', '--x']);
      expect(parseLoginSession('h', '[Desktop Entry]\nName=H\nExec=h\nHidden=true\n'), isNull);
      expect(parseLoginSession('n', '[Desktop Entry]\nExec=n\n'), isNull);
      expect(parseLoginSession('e', '[Desktop Entry]\nName=E\nExec=bad %z\n'), isNull);
      expect(parseLoginSession('o', '[Other]\nName=O\nExec=o\n'), isNull);
    });

    test('Tarsier first, then by name; earlier directories win', () async {
      final Directory root = await Directory.systemTemp.createTemp('sessions');
      addTearDown(() => root.delete(recursive: true));
      final Directory local = await Directory('${root.path}/local').create();
      final Directory system = await Directory('${root.path}/system').create();
      await File('${system.path}/sway.desktop').writeAsString('[Desktop Entry]\nName=Sway\nExec=sway\n');
      await File('${system.path}/tarsier.desktop').writeAsString('[Desktop Entry]\nName=Tarsier\nExec=tarsier-session\n');
      await File('${system.path}/labwc.desktop').writeAsString('[Desktop Entry]\nName=labwc\nExec=labwc\n');
      await File('${local.path}/sway.desktop').writeAsString('[Desktop Entry]\nName=Sway\nExec=sway\nHidden=true\n');
      final List<LoginSession> found = await loadLoginSessions(dirs: [local.path, system.path, '${root.path}/missing']);
      expect(found.map((s) => s.id), ['tarsier', 'labwc']);
    });
  });
}
