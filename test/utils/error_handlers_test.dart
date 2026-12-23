import 'dart:async';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/utils/other/logging.dart';

void main() {
  late FlutterExceptionHandler? savedFlutter;
  late ErrorCallback? savedPlatform;
  final List<LogRecord> records = [];
  StreamSubscription<LogRecord>? sub;

  setUp(() {
    savedFlutter = FlutterError.onError;
    savedPlatform = PlatformDispatcher.instance.onError;
    records.clear();
    Logger.root.level = Level.ALL;
    sub = Logger('Unhandled').onRecord.listen(records.add);
    resetErrorHandlersForTest();
  });

  tearDown(() async {
    FlutterError.onError = savedFlutter;
    PlatformDispatcher.instance.onError = savedPlatform;
    await sub?.cancel();
  });

  test('framework errors are logged at SEVERE and passed on in debug', () {
    final List<FlutterErrorDetails> passedOn = [];
    FlutterError.onError = passedOn.add;
    installErrorHandlers();

    final StateError error = StateError('layout broke');
    FlutterError.reportError(FlutterErrorDetails(exception: error, library: 'rendering library'));

    expect(records, hasLength(1));
    expect(records.single.level, Level.SEVERE);
    expect(records.single.message, contains('rendering library'));
    expect(records.single.message, contains('layout broke'));
    expect(records.single.error, same(error));
    expect(passedOn, hasLength(kDebugMode ? 1 : 0));
  });

  test('uncaught asynchronous errors are logged and marked handled', () {
    installErrorHandlers();
    final bool handled = PlatformDispatcher.instance.onError!(ArgumentError('bad'), StackTrace.current);
    expect(handled, isTrue);
    expect(records.single.level, Level.SEVERE);
    expect(records.single.error, isA<ArgumentError>());
  });

  test('installing twice does not chain the handler to itself', () {
    FlutterError.onError = (_) {};
    installErrorHandlers();
    installErrorHandlers();
    FlutterError.reportError(FlutterErrorDetails(exception: Exception('once')));
    expect(records, hasLength(1));
  });
}
