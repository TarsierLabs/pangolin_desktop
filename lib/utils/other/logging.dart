import 'dart:developer';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/shell.dart';
import 'package:stack_trace/stack_trace.dart';

/// One-line (plus optional error/stack lines) text form of [record], as
/// written in release builds. Example:
/// `2026-12-22T10:00:00.000 WARNING [ActionManager] Could not restart`.
String formatLogRecord(LogRecord record) {
  final StringBuffer out = StringBuffer()
    ..write(record.time.toIso8601String())
    ..write(' ')
    ..write(record.level.name)
    ..write(' [')
    ..write(record.loggerName)
    ..write('] ')
    ..write(record.message);
  if (record.error != null) out.write('\n  error: ${record.error}');
  if (record.stackTrace != null) {
    out.write('\n${Trace.from(record.stackTrace!).terse}');
  }
  return out.toString();
}

void setupLogger([
  Level baseLoggingLevel = Level.ALL,
  Level notificationLoggingLevel = Level.WARNING,
  Level releaseLoggingLevel = Level.INFO,
]) {
  Logger.root.level = baseLoggingLevel;
  Logger.root.onRecord.listen((record) {
    if (!kDebugMode) {
      // Release: plain text on stdout. Under the systemd user unit
      // (roadmap M4) this lands in the journal.
      if (record.level >= releaseLoggingLevel) {
        // ignore: avoid_print
        print(formatLogRecord(record));
      }
      return;
    }

    {
      if (record.level.value >= notificationLoggingLevel.value) {
        Future.wait([
          ServiceManager.waitForService<ShellService>(),
          ServiceManager.waitForService<NotificationService>(),
        ]).then((value) {
          ShellService.current.onShellReadyCallback(() {
            _pushShellNotification(record);
          });
        });
      }

      log(
        record.message,
        time: record.time,
        sequenceNumber: record.sequenceNumber,
        level: record.level.value,
        name: record.loggerName,
        zone: record.zone,
        error: record.error,
        stackTrace: record.stackTrace,
      );
    }
  });
}

void _pushShellNotification(LogRecord record) {
  NotificationService.current.pushNotification(
    ShellNotification(
      appName: record.loggerName,
      summary:
          "Logged a ${record.level.name.toLowerCase()} for ${record.loggerName}",
      body: record.message,
      actions: [
        if (record.error != null)
          const NotificationAction("error", "Show error"),
        if (record.stackTrace != null &&
            record.stackTrace.toString().isNotEmpty)
          const NotificationAction("stackTrace", "Show stack trace"),
      ],
      onAction: (action) {
        switch (action) {
          case "error":
            ShellService.current.showInformativeDialog(
              "Error",
              record.error.toString(),
            );
          case "stackTrace":
            ShellService.current.showInformativeDialog(
              "Stack trace",
              Trace.from(record.stackTrace!).terse.toString(),
            );
        }
      },
    ),
  );
}
