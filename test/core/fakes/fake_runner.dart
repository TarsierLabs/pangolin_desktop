import 'dart:io';

import 'package:pangolin/core/process/process_runner.dart';

/// [ProcessRunner] that records calls and answers with [respond].
class FakeRunner implements ProcessRunner {
  final Set<String> executables;
  final List<List<String>> calls = [];
  final List<({String executable, List<String> arguments, String? workingDirectory})> detached = [];
  ProcessResult Function(List<String> args) respond;

  FakeRunner({
    this.executables = const {'/usr/bin/wpctl'},
    ProcessResult Function(List<String> args)? respond,
  }) : respond = respond ?? ((_) => ProcessResult(1, 0, '', ''));

  @override
  bool isExecutable(String path) => executables.contains(path);

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    calls.add([executable, ...arguments]);
    return respond(arguments);
  }

  @override
  Future<int> startDetached(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    detached.add((executable: executable, arguments: arguments, workingDirectory: workingDirectory));
    return 4242;
  }
}
