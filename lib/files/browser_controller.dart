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
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/trash.dart';
import 'package:path/path.dart' as p;

/// A copy or move in progress.
class FileJob {
  final String verb;
  final int total;
  int done = 0;
  String current = '';
  final CancelToken cancel = CancelToken();

  FileJob(this.verb, this.total);
}

/// The state of one Files window: where it is, what is listed and
/// selected, the history, the clipboard and running operations.
class BrowserController extends ChangeNotifier {
  final TrashStore? trash;

  /// Moves paths to the trash (`gio trash`).
  final Future<void> Function(List<String> paths)? trashPaths;

  /// Watches a directory for changes; injectable because tests and some
  /// file systems cannot watch.
  final Stream<FileSystemEvent> Function(String dir)? watch;

  BrowserController({
    required String initial,
    this.trash,
    this.trashPaths,
    this.watch = watchDirectory,
  }) : _location = initial;

  static Stream<FileSystemEvent> watchDirectory(String dir) => Directory(dir).watch();

  String? _location;
  bool _inTrash = false;
  List<FileEntry> _entries = const [];
  List<TrashItem> _trashItems = const [];
  Object? error;
  bool loading = false;

  bool showHidden = false;
  FileSort sort = FileSort.name;
  bool ascending = true;
  String filter = '';
  final Set<String> selected = {};
  String? _anchor;

  final List<String> _back = [];
  final List<String> _forward = [];

  List<String> clipboard = const [];
  bool clipboardIsCut = false;

  FileJob? job;

  StreamSubscription<FileSystemEvent>? _watchSub;
  Timer? _reloadTimer;
  bool _disposed = false;

  /// The listed folder; null in the trash.
  String? get location => _inTrash ? null : _location;
  bool get inTrash => _inTrash;
  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;
  bool get canGoUp => !_inTrash && _location != null && p.dirname(_location!) != _location;
  List<TrashItem> get trashItems => _trashItems;

  /// The entries shown: filtered by [filter], hidden files per
  /// [showHidden] (already applied when listing), sorted.
  List<FileEntry> get visible {
    final String f = filter.trim().toLowerCase();
    return sortEntries(
      [
        for (final FileEntry e in _entries)
          if (f.isEmpty || e.name.toLowerCase().contains(f)) e,
      ],
      sort: sort,
      ascending: ascending,
    );
  }

  List<FileEntry> get selectedEntries => [
        for (final FileEntry e in visible)
          if (selected.contains(e.path)) e,
      ];

  Future<void> start() => _load();

  String get _here => _inTrash ? 'trash:' : _location!;

  void _record() {
    _back.add(_here);
    _forward.clear();
  }

  Future<void> go(String path) async {
    _record();
    _inTrash = false;
    _location = p.normalize(path);
    filter = '';
    await _load();
  }

  Future<void> goTrash() async {
    if (_inTrash) return;
    _record();
    _inTrash = true;
    filter = '';
    await _load();
  }

  Future<void> back() => _jump(_back, _forward);
  Future<void> forward() => _jump(_forward, _back);

  Future<void> _jump(List<String> from, List<String> to) async {
    if (from.isEmpty) return;
    to.add(_here);
    _restoreLocation(from.removeLast());
    filter = '';
    await _load();
  }

  void _restoreLocation(String place) {
    if (place == 'trash:') {
      _inTrash = true;
    } else {
      _inTrash = false;
      _location = place;
    }
  }

  Future<void> up() async {
    if (!canGoUp) return;
    final String child = _location!;
    await go(p.dirname(child));
    // Select the folder we came from, like other file managers.
    selected
      ..clear()
      ..add(child);
    _notify();
  }

  Future<void> reload() => _load(keepSelection: true);

  Future<void> _load({bool keepSelection = false}) async {
    loading = true;
    if (!keepSelection) selected.clear();
    _notify();
    try {
      if (_inTrash) {
        _trashItems = await trash?.list() ?? const [];
        _entries = const [];
        _unwatch();
      } else {
        _entries = await listDirectory(_location!, showHidden: showHidden);
        _rewatch();
      }
      error = null;
      if (keepSelection) {
        final Set<String> present = _inTrash
            ? {for (final TrashItem t in _trashItems) t.trashName}
            : {for (final FileEntry e in _entries) e.path};
        selected.retainWhere(present.contains);
      }
    } catch (e) {
      error = e;
      _entries = const [];
    } finally {
      loading = false;
      _notify();
    }
  }

  void _rewatch() {
    _unwatch();
    final Stream<FileSystemEvent> Function(String)? w = watch;
    if (w == null) return;
    try {
      _watchSub = w(_location!).listen(
        (_) {
          // Coalesce bursts (a copy writes many events).
          _reloadTimer?.cancel();
          _reloadTimer = Timer(const Duration(milliseconds: 300), reload);
        },
        onError: (Object _) {},
      );
    } on FileSystemException {
      // Not watchable (e.g. some network file systems): reload by hand.
    }
  }

  void _unwatch() {
    _reloadTimer?.cancel();
    unawaited(_watchSub?.cancel());
    _watchSub = null;
  }

  void setShowHidden(bool value) {
    showHidden = value;
    unawaited(reload());
  }

  void setSort(FileSort value) {
    if (sort == value) {
      ascending = !ascending;
    } else {
      sort = value;
      ascending = value == FileSort.name || value == FileSort.type;
    }
    _notify();
  }

  void setFilter(String value) {
    filter = value;
    _notify();
  }

  /// Click: select only [path]. Ctrl: toggle it. Shift: the range from the
  /// last clicked entry.
  void select(String path, {bool toggle = false, bool range = false}) {
    final List<String> order =
        _inTrash ? [for (final TrashItem t in _trashItems) t.trashName] : [for (final FileEntry e in visible) e.path];
    if (range && _anchor != null && order.contains(_anchor)) {
      final int a = order.indexOf(_anchor!);
      final int b = order.indexOf(path);
      selected
        ..clear()
        ..addAll(order.sublist(a < b ? a : b, (a < b ? b : a) + 1));
    } else if (toggle) {
      if (!selected.remove(path)) selected.add(path);
      _anchor = path;
    } else {
      selected
        ..clear()
        ..add(path);
      _anchor = path;
    }
    _notify();
  }

  void selectAll() {
    selected
      ..clear()
      ..addAll(_inTrash ? _trashItems.map((t) => t.trashName) : visible.map((e) => e.path));
    _notify();
  }

  void clearSelection() {
    selected.clear();
    _notify();
  }

  void copySelection() => _toClipboard(cut: false);
  void cutSelection() => _toClipboard(cut: true);

  void _toClipboard({required bool cut}) {
    if (_inTrash || selected.isEmpty) return;
    clipboard = List.unmodifiable(selectedEntries.map((e) => e.path));
    clipboardIsCut = cut;
    _notify();
  }

  bool get canPaste => !_inTrash && clipboard.isNotEmpty && job == null;

  /// Pastes into the current folder. After a cut the clipboard is emptied.
  Future<List<String>> paste() async {
    if (!canPaste) return const [];
    final List<String> sources = clipboard;
    final bool cut = clipboardIsCut;
    final List<String> result = await _runJob(
      cut ? 'Moving' : 'Copying',
      sources.length,
      (j) => (cut ? moveInto : copyInto)(
        sources,
        _location!,
        cancel: j.cancel,
        progress: (done, current) {
          j
            ..done = done
            ..current = current;
          _notify();
        },
      ),
    );
    if (cut) {
      clipboard = const [];
      clipboardIsCut = false;
    }
    selected
      ..clear()
      ..addAll(result);
    _notify();
    return result;
  }

  Future<T> _runJob<T>(String verb, int total, Future<T> Function(FileJob job) body) async {
    final FileJob j = FileJob(verb, total);
    job = j;
    _notify();
    try {
      return await body(j);
    } finally {
      job = null;
      await reload();
    }
  }

  void cancelJob() => job?.cancel.cancel();

  Future<String> newFolder(String name) async {
    final String path = await createFolder(_location!, name);
    await reload();
    selected
      ..clear()
      ..add(path);
    _notify();
    return path;
  }

  /// A free "New Folder" name for the current folder.
  Future<String> suggestFolderName() => uniqueName(_location!, 'New Folder');

  Future<void> rename(FileEntry entry, String newName) async {
    final String path = await renameEntry(entry.path, newName);
    await reload();
    selected
      ..clear()
      ..add(path);
    _notify();
  }

  Future<void> trashSelection() async {
    final Future<void> Function(List<String>)? t = trashPaths;
    if (t == null) throw const FileOperationException('The trash is not available.');
    final List<String> paths = selectedEntries.map((e) => e.path).toList();
    if (paths.isEmpty) return;
    await t(paths);
    await reload();
  }

  Future<void> deleteSelection() async {
    final List<String> paths = selectedEntries.map((e) => e.path).toList();
    await _runJob('Deleting', paths.length, (j) async {
      for (final String path in paths) {
        if (j.cancel.cancelled) break;
        j.current = path;
        await deleteRecursively(path);
        j.done++;
        _notify();
      }
    });
  }

  List<TrashItem> get selectedTrashItems => [
        for (final TrashItem t in _trashItems)
          if (selected.contains(t.trashName)) t,
      ];

  Future<void> restoreSelection() async {
    for (final TrashItem t in selectedTrashItems) {
      await trash!.restore(t);
    }
    await reload();
  }

  Future<void> deleteTrashSelection() async {
    for (final TrashItem t in selectedTrashItems) {
      await trash!.delete(t);
    }
    await reload();
  }

  Future<void> emptyTrash() async {
    await trash!.empty();
    await reload();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _unwatch();
    job?.cancel.cancel();
    super.dispose();
  }
}
