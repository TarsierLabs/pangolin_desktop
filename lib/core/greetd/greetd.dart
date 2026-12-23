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

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The greetd IPC protocol (greetd-ipc(7)): every message is a 32-bit
/// length in host byte order followed by that many bytes of UTF-8 JSON.
/// The greeter sends one request and reads one response at a time.

/// Largest response accepted. greetd's messages are a few hundred bytes;
/// anything bigger means the peer is not greetd.
const int maxGreetdMessageBytes = 64 * 1024;

Uint8List encodeGreetdMessage(Map<String, Object?> message) {
  final List<int> body = utf8.encode(jsonEncode(message));
  final ByteData header = ByteData(4)..setUint32(0, body.length, Endian.host);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
}

/// Splits a byte stream into greetd messages.
class GreetdFrameDecoder {
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  /// Adds [chunk] and returns every message now complete. Throws
  /// [FormatException] for an oversized or malformed message.
  List<Map<String, Object?>> add(List<int> chunk) {
    _buffer.add(chunk);
    Uint8List data = _buffer.takeBytes();
    final List<Map<String, Object?>> out = [];
    while (data.length >= 4) {
      final int length = ByteData.sublistView(data, 0, 4).getUint32(0, Endian.host);
      if (length > maxGreetdMessageBytes) {
        throw FormatException('greetd message of $length bytes');
      }
      if (data.length < 4 + length) break;
      final Object? decoded = jsonDecode(utf8.decode(Uint8List.sublistView(data, 4, 4 + length)));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('greetd message is not a JSON object');
      }
      out.add(decoded);
      data = Uint8List.sublistView(data, 4 + length);
    }
    _buffer.add(data);
    return out;
  }
}

/// What PAM asks for.
enum GreetdPromptType {
  /// Ask and show the answer (e.g. a user name or an OTP).
  visible,

  /// Ask and hide the answer (a password).
  secret,

  /// Show; no answer needed.
  info,

  /// Show as an error; no answer needed.
  error;

  bool get needsAnswer => this == visible || this == secret;
}

sealed class GreetdResponse {
  const GreetdResponse();

  static GreetdResponse parse(Map<String, Object?> json) {
    switch (json['type']) {
      case 'success':
        return const GreetdSuccess();
      case 'error':
        return GreetdError(
          authFailed: json['error_type'] == 'auth_error',
          description: json['description'] is String ? json['description']! as String : '',
        );
      case 'auth_message':
        final GreetdPromptType? type = switch (json['auth_message_type']) {
          'visible' => GreetdPromptType.visible,
          'secret' => GreetdPromptType.secret,
          'info' => GreetdPromptType.info,
          'error' => GreetdPromptType.error,
          _ => null,
        };
        if (type == null) {
          throw FormatException('unknown auth_message_type ${json['auth_message_type']}');
        }
        return GreetdAuthMessage(
          type,
          json['auth_message'] is String ? json['auth_message']! as String : '',
        );
    }
    throw FormatException('unknown greetd response ${json['type']}');
  }
}

class GreetdSuccess extends GreetdResponse {
  const GreetdSuccess();
}

class GreetdError extends GreetdResponse {
  /// PAM refused the credentials (`auth_error`), rather than greetd failing.
  final bool authFailed;
  final String description;

  const GreetdError({required this.authFailed, required this.description});
}

class GreetdAuthMessage extends GreetdResponse {
  final GreetdPromptType type;
  final String message;

  const GreetdAuthMessage(this.type, this.message);
}

/// A request/response channel to greetd. Tests use a fake.
abstract interface class GreetdConnection {
  Future<Map<String, Object?>> request(Map<String, Object?> message);
  Future<void> close();
}

/// The UNIX socket greetd names in `GREETD_SOCK`.
class SocketGreetdConnection implements GreetdConnection {
  final Socket _socket;
  final GreetdFrameDecoder _decoder = GreetdFrameDecoder();
  final List<Map<String, Object?>> _pending = [];
  Completer<Map<String, Object?>>? _waiting;
  Object? _failure;
  late final StreamSubscription<Uint8List> _subscription;

  SocketGreetdConnection._(this._socket) {
    _subscription = _socket.listen(
      (chunk) {
        try {
          _pending.addAll(_decoder.add(chunk));
        } on FormatException catch (e) {
          _fail(e);
          return;
        }
        _deliver();
      },
      onError: _fail,
      onDone: () => _fail(const SocketException('greetd closed the connection')),
    );
  }

  static Future<SocketGreetdConnection> connect(String path) async {
    final Socket socket = await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0);
    return SocketGreetdConnection._(socket);
  }

  void _deliver() {
    final Completer<Map<String, Object?>>? waiting = _waiting;
    if (waiting != null && _pending.isNotEmpty) {
      _waiting = null;
      waiting.complete(_pending.removeAt(0));
    }
  }

  void _fail(Object error) {
    _failure ??= error;
    final Completer<Map<String, Object?>>? waiting = _waiting;
    _waiting = null;
    waiting?.completeError(error);
  }

  @override
  Future<Map<String, Object?>> request(Map<String, Object?> message) {
    if (_waiting != null) throw StateError('a greetd request is already pending');
    if (_failure != null) return Future.error(_failure!);
    final Completer<Map<String, Object?>> completer = Completer();
    _waiting = completer;
    _socket.add(encodeGreetdMessage(message));
    _deliver();
    return completer.future;
  }

  @override
  Future<void> close() async {
    unawaited(_subscription.cancel());
    await _socket.close();
  }
}

/// The greeter's side of greetd's login conversation.
class GreetdClient {
  final GreetdConnection _connection;

  GreetdClient(this._connection);

  Future<GreetdResponse> _send(Map<String, Object?> message) async =>
      GreetdResponse.parse(await _connection.request(message));

  /// Starts a login for [username]; PAM answers with a prompt, success or
  /// an error.
  Future<GreetdResponse> createSession(String username) =>
      _send({'type': 'create_session', 'username': username});

  /// Answers the last prompt. [response] is null for info and error
  /// messages, which only need to be acknowledged.
  Future<GreetdResponse> respond(String? response) =>
      _send({'type': 'post_auth_message_response', 'response': response});

  /// After authentication succeeded: the session greetd starts once the
  /// greeter has exited.
  Future<GreetdResponse> startSession(List<String> command, {List<String> env = const []}) =>
      _send({'type': 'start_session', 'cmd': command, 'env': env});

  Future<GreetdResponse> cancelSession() => _send({'type': 'cancel_session'});

  Future<void> close() => _connection.close();
}
