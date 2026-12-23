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

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// SHA-512 `crypt(3)` (`$6$`), as specified by Ulrich Drepper ("Unix crypt
/// using SHA-256 and SHA-512"). accountsservice's `SetPassword` takes an
/// already-hashed password, and pam_unix/glibc verify this format, so the
/// clear-text password never leaves this process.
class Sha512Crypt {
  static const String _alphabet =
      './0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  static const int defaultRounds = 5000;
  static const int minRounds = 1000;
  static const int maxRounds = 999999999;
  static const int maxSaltLength = 16;

  /// Rounds used for new passwords: well above the 5000 default, still
  /// about a second to compute.
  static const int newPasswordRounds = 100000;

  const Sha512Crypt._();

  /// A random 16-character salt from the crypt alphabet.
  static String randomSalt([Random? random]) {
    final Random r = random ?? Random.secure();
    return String.fromCharCodes(
      List.generate(maxSaltLength, (_) => _alphabet.codeUnitAt(r.nextInt(64))),
    );
  }

  /// Hash for a new password: random salt, [newPasswordRounds].
  static String hashNew(String password, {Random? random}) => hash(
        password,
        salt: randomSalt(random),
        rounds: newPasswordRounds,
      );

  /// `crypt(password, "$6$[rounds=N$]salt")`. With [rounds] null the
  /// default 5000 is used and not written into the result.
  static String hash(String password, {required String salt, int? rounds}) {
    final List<int> p = utf8.encode(password);
    final List<int> s = utf8
        .encode(salt.length > maxSaltLength ? salt.substring(0, maxSaltLength) : salt);
    final int r = rounds == null ? defaultRounds : rounds.clamp(minRounds, maxRounds);

    // Digest B: P S P.
    final List<int> b = sha512.convert([...p, ...s, ...p]).bytes;

    // Digest A: P S, then B for each 64 bytes of P, then B or P per bit
    // of len(P).
    final BytesBuilder a = BytesBuilder(copy: false)
      ..add(p)
      ..add(s);
    int n = p.length;
    for (; n > 64; n -= 64) {
      a.add(b);
    }
    a.add(b.sublist(0, n));
    for (int len = p.length; len > 0; len >>= 1) {
      a.add(len & 1 != 0 ? b : p);
    }
    List<int> prev = sha512.convert(a.takeBytes()).bytes;

    // P sequence: digest of P repeated len(P) times, stretched to len(P).
    final BytesBuilder dp = BytesBuilder(copy: false);
    for (int i = 0; i < p.length; i++) {
      dp.add(p);
    }
    final List<int> pSeq = _stretch(sha512.convert(dp.takeBytes()).bytes, p.length);

    // S sequence: digest of S repeated 16 + A[0] times, stretched to len(S).
    final BytesBuilder ds = BytesBuilder(copy: false);
    for (int i = 0; i < 16 + prev[0]; i++) {
      ds.add(s);
    }
    final List<int> sSeq = _stretch(sha512.convert(ds.takeBytes()).bytes, s.length);

    for (int i = 0; i < r; i++) {
      final BytesBuilder c = BytesBuilder(copy: false);
      c.add(i.isOdd ? pSeq : prev);
      if (i % 3 != 0) c.add(sSeq);
      if (i % 7 != 0) c.add(pSeq);
      c.add(i.isOdd ? prev : pSeq);
      prev = sha512.convert(c.takeBytes()).bytes;
    }

    final StringBuffer out = StringBuffer(r'$6$');
    if (rounds != null) out.write('rounds=$r\$');
    out
      ..write(utf8.decode(s))
      ..write(r'$');
    const List<List<int>> order = [
      [0, 21, 42], [22, 43, 1], [44, 2, 23], [3, 24, 45], [25, 46, 4], //
      [47, 5, 26], [6, 27, 48], [28, 49, 7], [50, 8, 29], [9, 30, 51],
      [31, 52, 10], [53, 11, 32], [12, 33, 54], [34, 55, 13], [56, 14, 35],
      [15, 36, 57], [37, 58, 16], [59, 17, 38], [18, 39, 60], [40, 61, 19],
      [62, 20, 41],
    ];
    for (final List<int> o in order) {
      _b64(out, prev[o[0]], prev[o[1]], prev[o[2]], 4);
    }
    _b64(out, 0, 0, prev[63], 2);
    return out.toString();
  }

  static List<int> _stretch(List<int> digest, int length) {
    final List<int> out = [];
    while (out.length < length) {
      out.addAll(digest.take(length - out.length));
    }
    return out;
  }

  static void _b64(StringBuffer out, int b2, int b1, int b0, int n) {
    int w = (b2 << 16) | (b1 << 8) | b0;
    for (int i = 0; i < n; i++) {
      out.writeCharCode(_alphabet.codeUnitAt(w & 0x3f));
      w >>= 6;
    }
  }
}
