import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/accounts/sha512_crypt.dart';

void main() {
  // Test vectors from Ulrich Drepper's "Unix crypt using SHA-256 and
  // SHA-512" specification.
  test('reference vectors', () {
    expect(
      Sha512Crypt.hash('Hello world!', salt: 'saltstring'),
      r'$6$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJu'
      'esI68u4OTLiBFdcbYEdFCoEOfaS35inz1',
    );
    expect(
      Sha512Crypt.hash('Hello world!', salt: 'saltstringsaltstring', rounds: 10000),
      r'$6$rounds=10000$saltstringsaltst$OW1/O6BYHV6BcXZu8QVeXbDWra3Oeqh0sbHb'
      'bMCVNSnCM/UrjmM0Dp8vOuZeHBy/YTBmSK6H9qs/y3RnOaw5v.',
    );
    expect(
      Sha512Crypt.hash('This is just a test', salt: 'toolongsaltstring', rounds: 5000),
      r'$6$rounds=5000$toolongsaltstrin$lQ8jolhgVRVhY4b5pZKaysCLi0QBxGoNeKQz'
      'Q3glMhwllF7oGDZxUhx1yxdYcz/e1JSbq3y6JMxxl8audkUEm0',
    );
  });

  test('rounds are clamped like glibc', () {
    expect(
      Sha512Crypt.hash('the minimum number is still observed',
          salt: 'roundstoolow', rounds: 10),
      startsWith(r'$6$rounds=1000$roundstoolow$'),
    );
  });

  test('new hashes use a random 16-char salt and many rounds', () {
    final String salt = Sha512Crypt.randomSalt(Random(1));
    expect(salt, hasLength(16));
    expect(RegExp(r'^[./0-9A-Za-z]{16}$').hasMatch(salt), isTrue);
    expect(Sha512Crypt.randomSalt(Random(2)), isNot(salt));
  });
}
