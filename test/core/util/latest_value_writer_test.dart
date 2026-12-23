import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/util/latest_value_writer.dart';

void main() {
  test('writes the first value, then only the latest of a burst', () async {
    final List<int> written = [];
    final Completer<void> gate = Completer();
    final writer = LatestValueWriter<int>((v) async {
      written.add(v);
      if (v == 1) await gate.future;
    });

    writer.submit(1);
    for (int i = 2; i <= 10; i++) {
      writer.submit(i);
    }
    gate.complete();
    await writer.idle;

    expect(written, [1, 10]);
  });

  test('errors are reported and do not stop later writes', () async {
    final List<Object> errors = [];
    final List<int> written = [];
    final writer = LatestValueWriter<int>(
      (v) async {
        if (v == 1) throw StateError('boom');
        written.add(v);
      },
      onError: (e, _) => errors.add(e),
    );

    writer.submit(1);
    writer.submit(2);
    await writer.idle;

    expect(errors.single, isStateError);
    expect(written, [2]);
  });

  test('idle completes immediately when nothing is pending', () async {
    final writer = LatestValueWriter<int>((_) async {});
    await writer.idle.timeout(const Duration(milliseconds: 100));
  });
}
