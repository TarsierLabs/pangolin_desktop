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
import 'dart:io' show FileSystemEntity, FileSystemEntityType, FileSystemException;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/core/text/text_file.dart';
import 'package:pangolin/core/text/text_search.dart';
import 'package:pangolin/files/file_chooser.dart';
import 'package:pangolin/text_editor/editor_document.dart';
import 'package:pangolin/text_editor/text_editor_app.dart';
import 'package:path/path.dart' as p;

/// What the user chose for unsaved changes.
enum UnsavedChoice { save, discard, cancel }

class EditorView extends StatefulWidget {
  final TextEditorBackend backend;
  final List<String> files;

  const EditorView({required this.backend, this.files = const [], super.key});

  @override
  State<EditorView> createState() => _EditorViewState();
}

class _EditorViewState extends State<EditorView> {
  final EditorWorkspace _ws = EditorWorkspace();
  final FocusNode _editorFocus = FocusNode(debugLabel: 'editor');
  final FocusNode _findFocus = FocusNode(debugLabel: 'find');
  final GlobalKey _editorKey = GlobalKey();
  final Map<EditorDocument, ScrollController> _scroll = {};
  final TextEditingController _query = TextEditingController();
  final TextEditingController _replacement = TextEditingController();
  late final AppLifecycleListener _lifecycle;

  /// Documents whose file changed on disk while they had unsaved edits.
  final Set<EditorDocument> _conflicts = {};

  bool _findOpen = false;
  bool _replaceOpen = false;
  SearchOptions _options = const SearchOptions();
  double _fontSize = 14;
  List<Place> _places = const [];

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _checkDisk);
    _ws.addListener(_workspaceChanged);
    widget.backend.window.onCloseRequested = _closeWindow;
    unawaited(_openInitial());
    widget.backend.places().then((v) {
      if (mounted) setState(() => _places = v);
    }).ignore();
  }

  Future<void> _openInitial() async {
    for (final String path in widget.files) {
      if (await FileSystemEntity.type(path) == FileSystemEntityType.notFound) {
        _ws.newDocument(path: path); // created on first save
      } else {
        await _openPath(path);
      }
    }
    if (_ws.documents.isEmpty) _ws.newDocument();
    _editorFocus.requestFocus();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.backend.window.onCloseRequested = null;
    _ws
      ..removeListener(_workspaceChanged)
      ..dispose();
    for (final ScrollController c in _scroll.values) {
      c.dispose();
    }
    _editorFocus.dispose();
    _findFocus.dispose();
    _query.dispose();
    _replacement.dispose();
    super.dispose();
  }

  void _workspaceChanged() {
    _scroll.removeWhere((doc, c) {
      if (_ws.documents.contains(doc)) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
      return true;
    });
    _conflicts.removeWhere((d) => !_ws.documents.contains(d));
    final EditorDocument? doc = _ws.active;
    unawaited(widget.backend.window.setCloseGuard(_ws.anyDirty));
    unawaited(widget.backend.window.setTitle(
      doc == null ? 'Text Editor' : '${doc.dirty ? '• ' : ''}${doc.title} — Text Editor',
    ));
    if (mounted) setState(() {});
  }

  void _toast(String message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  String _describe(Object e) => switch (e) {
        TextFileException(:final message) => message,
        FileSystemException(:final osError?) when osError.message.isNotEmpty => osError.message,
        FileSystemException(:final message) => message,
        _ => e.toString(),
      };

  String get _folder {
    final String? path = _ws.active?.path;
    return path == null ? widget.backend.home : p.dirname(path);
  }

  // Files.

  Future<void> _openPath(String path) async {
    try {
      await _ws.open(path);
    } on Exception catch (e) {
      _toast('Could not open ${p.basename(path)}: ${_describe(e)}');
    }
  }

  Future<void> _open() async {
    final String? path = await showFileChooser(
      context,
      mode: FileChooserMode.open,
      folder: _folder,
      places: _places,
    );
    if (path != null) await _openPath(path);
    _editorFocus.requestFocus();
  }

  /// Saves [doc]; asks for a name when it has none, is read-only, or
  /// [asNew]. Returns whether it was saved.
  Future<bool> _save(EditorDocument doc, {bool asNew = false}) async {
    String? target = doc.path;
    if (target == null || asNew || doc.readOnly) {
      target = await showFileChooser(
        context,
        mode: FileChooserMode.save,
        folder: doc.path == null ? _folder : p.dirname(doc.path!),
        name: doc.path == null ? '${doc.title}.txt' : p.basename(doc.path!),
        places: _places,
      );
      if (target == null) return false;
    }
    try {
      await doc.save(to: target);
    } on FileChangedException {
      if (!mounted) return false;
      final bool overwrite = await _ask(
        '"${doc.title}" was changed by another program',
        'Saving replaces those changes with yours.',
        'Save Anyway',
      );
      if (!overwrite) return false;
      try {
        await doc.save(to: target, overwrite: true);
      } on Exception catch (e) {
        _toast('Could not save: ${_describe(e)}');
        return false;
      }
    } on Exception catch (e) {
      _toast('Could not save: ${_describe(e)}');
      return false;
    }
    _conflicts.remove(doc);
    if (mounted) setState(() {});
    return true;
  }

  Future<bool> _ask(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<UnsavedChoice> _askUnsaved(String title) async =>
      await showDialog<UnsavedChoice>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: const Text('Your changes will be lost if you do not save them.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(UnsavedChoice.discard),
              child: const Text('Close Without Saving'),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(UnsavedChoice.cancel), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(context).pop(UnsavedChoice.save), child: const Text('Save')),
          ],
        ),
      ) ??
      UnsavedChoice.cancel;

  Future<void> _closeTab(EditorDocument doc) async {
    if (doc.dirty) {
      _ws.activate(_ws.documents.indexOf(doc));
      switch (await _askUnsaved('Save changes to "${doc.title}" before closing?')) {
        case UnsavedChoice.cancel:
          return;
        case UnsavedChoice.save:
          if (!await _save(doc)) return;
        case UnsavedChoice.discard:
          break;
      }
    }
    _ws.close(doc);
    // The window keeps one tab; closing the last opens a new empty one.
    if (_ws.documents.isEmpty) _ws.newDocument();
    _editorFocus.requestFocus();
  }

  Future<void> _closeWindow() async {
    final List<EditorDocument> dirty = _ws.dirtyDocuments;
    if (dirty.isNotEmpty) {
      final String what = dirty.length == 1 ? '"${dirty.single.title}"' : '${dirty.length} documents';
      switch (await _askUnsaved('Save changes to $what before closing?')) {
        case UnsavedChoice.cancel:
          return;
        case UnsavedChoice.save:
          for (final EditorDocument d in dirty) {
            _ws.activate(_ws.documents.indexOf(d));
            if (!await _save(d)) return;
          }
        case UnsavedChoice.discard:
          break;
      }
    }
    await widget.backend.window.setCloseGuard(false);
    await widget.backend.window.close();
  }

  /// When the window comes back: reload files changed on disk that have no
  /// unsaved edits; flag the others.
  Future<void> _checkDisk() async {
    for (final EditorDocument doc in [..._ws.documents]) {
      if (!await doc.changedOnDisk()) continue;
      if (!doc.dirty) {
        try {
          await doc.reload();
        } on Exception {
          _conflicts.add(doc); // e.g. deleted: say so instead
        }
      } else {
        _conflicts.add(doc);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _reload(EditorDocument doc) async {
    if (doc.dirty && !await _ask('Reload "${doc.title}"?', 'Your unsaved changes will be lost.', 'Reload')) {
      return;
    }
    try {
      await doc.reload();
      _conflicts.remove(doc);
    } on Exception catch (e) {
      _toast('Could not reload: ${_describe(e)}');
    }
    if (mounted) setState(() {});
  }

  // Search.

  List<SearchMatch> _matches(EditorDocument doc) {
    if (!_findOpen || _query.text.isEmpty) return const [];
    try {
      return findAll(doc.controller.text, _query.text, _options);
    } on FormatException {
      return const [];
    }
  }

  String? get _patternError {
    if (!_options.regex || _query.text.isEmpty) return null;
    try {
      searchPattern(_query.text, _options);
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }

  void _openFind({bool replace = false}) {
    final EditorDocument? doc = _ws.active;
    if (doc == null) return;
    final TextSelection sel = doc.controller.selection;
    if (sel.isValid && !sel.isCollapsed) {
      final String picked = sel.textInside(doc.controller.text);
      if (!picked.contains('\n')) _query.text = picked;
    }
    setState(() {
      _findOpen = true;
      _replaceOpen = replace;
    });
    _query.selection = TextSelection(baseOffset: 0, extentOffset: _query.text.length);
    _findFocus.requestFocus();
  }

  void _closeFind() {
    setState(() => _findOpen = false);
    _editorFocus.requestFocus();
  }

  void _findNext({bool backwards = false}) {
    final EditorDocument? doc = _ws.active;
    if (doc == null) return;
    if (!_findOpen) {
      _openFind();
      return;
    }
    final List<SearchMatch> matches = _matches(doc);
    final TextSelection sel = doc.controller.selection;
    final int from = !sel.isValid ? 0 : (backwards ? sel.start : sel.end);
    final int i = nextMatch(matches, from, backwards: backwards);
    if (i < 0) return;
    _select(doc, matches[i].start, matches[i].end);
  }

  void _select(EditorDocument doc, int start, int end) {
    doc.controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(doc, start));
    setState(() {});
  }

  /// Scrolls the editor so [offset] is visible, without moving focus out
  /// of the find bar.
  void _reveal(EditorDocument doc, int offset) {
    final ScrollController? sc = _scroll[doc];
    if (sc == null || !sc.hasClients) return;
    RenderEditable? editable;
    void visit(RenderObject r) {
      if (editable != null) return;
      if (r is RenderEditable) {
        editable = r;
      } else {
        r.visitChildren(visit);
      }
    }

    final RenderObject? root = _editorKey.currentContext?.findRenderObject();
    if (root == null) return;
    visit(root);
    final RenderEditable? e = editable;
    if (e == null || !e.hasSize) return;
    final Rect caret = e.getLocalRectForCaret(TextPosition(offset: offset));
    if (caret.top >= 0 && caret.bottom <= e.size.height) return; // already visible
    final double target = sc.offset + caret.top - e.size.height / 3;
    sc.jumpTo(target.clamp(sc.position.minScrollExtent, sc.position.maxScrollExtent));
  }

  bool _selectionIsMatch(EditorDocument doc, SearchMatch m) {
    final TextSelection sel = doc.controller.selection;
    return sel.isValid && sel.start == m.start && sel.end == m.end;
  }

  void _replaceOne() {
    final EditorDocument? doc = _ws.active;
    if (doc == null) return;
    final List<SearchMatch> matches = _matches(doc);
    final SearchMatch? current = matches.where((m) => _selectionIsMatch(doc, m)).firstOrNull;
    if (current == null) {
      _findNext();
      return;
    }
    final String text = expandReplacement(_replacement.text, current, regex: _options.regex);
    doc.controller.value = doc.controller.value.replaced(TextRange(start: current.start, end: current.end), text);
    doc.controller.selection = TextSelection.collapsed(offset: current.start + text.length);
    _findNext();
  }

  void _replaceEverything() {
    final EditorDocument? doc = _ws.active;
    if (doc == null || _query.text.isEmpty || _patternError != null) return;
    final ({String text, int count}) r = replaceAll(doc.controller.text, _query.text, _replacement.text, _options);
    if (r.count > 0) {
      final int at = doc.controller.selection.isValid ? doc.controller.selection.start : 0;
      doc.controller.value = TextEditingValue(
        text: r.text,
        selection: TextSelection.collapsed(offset: at.clamp(0, r.text.length)),
      );
    }
    _toast(r.count == 0 ? 'Nothing to replace.' : 'Replaced ${r.count} ${r.count == 1 ? 'match' : 'matches'}.');
    setState(() {});
  }

  Future<void> _goToLine() async {
    final EditorDocument? doc = _ws.active;
    if (doc == null) return;
    final int lines = lineCount(doc.controller.text);
    final int? line = await showDialog<int>(context: context, builder: (_) => GoToLineDialog(lines: lines));
    if (line == null) return;
    final int offset = offsetOfLine(doc.controller.text, line);
    doc.controller.selection = TextSelection.collapsed(offset: offset);
    _editorFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(doc, offset));
  }

  // Editing.

  KeyEventResult _editorKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.tab) return KeyEventResult.ignored;
    final HardwareKeyboard k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isAltPressed || k.isMetaPressed || k.isShiftPressed) return KeyEventResult.ignored;
    final EditorDocument? doc = _ws.active;
    if (doc == null) return KeyEventResult.ignored;
    // Tab inserts a tab instead of moving focus.
    final TextEditingValue v = doc.controller.value;
    final TextSelection sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    doc.controller.value = v.replaced(sel, '\t');
    return KeyEventResult.handled;
  }

  void _zoom(double by) => setState(() => _fontSize = by == 0 ? 14 : (_fontSize + by).clamp(8, 40));

  void _cycleTab(int by) {
    if (_ws.documents.isEmpty) return;
    _ws.activate((_ws.activeIndex + by) % _ws.documents.length);
    _editorFocus.requestFocus();
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts => {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
          _ws.newDocument();
          _editorFocus.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _open,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (_ws.active != null) unawaited(_save(_ws.active!));
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true): () {
          if (_ws.active != null) unawaited(_save(_ws.active!, asNew: true));
        },
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () {
          if (_ws.active != null) unawaited(_closeTab(_ws.active!));
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openFind,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () => _openFind(replace: true),
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): _goToLine,
        const SingleActivator(LogicalKeyboardKey.f3): _findNext,
        const SingleActivator(LogicalKeyboardKey.f3, shift: true): () => _findNext(backwards: true),
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () => _zoom(1),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () => _zoom(-1),
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () => _zoom(0),
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () => _cycleTab(1),
        const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => _cycleTab(-1),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_findOpen) _closeFind();
        },
      };

  // Layout.

  @override
  Widget build(BuildContext context) {
    final EditorDocument? doc = _ws.active;
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Scaffold(
        body: Column(
          children: [
            _toolbar(doc),
            const Divider(height: 1),
            if (_findOpen && doc != null) _findBar(doc),
            if (doc != null && _conflicts.contains(doc)) _conflictBanner(doc),
            if (doc != null && doc.readOnly) _readOnlyBanner(),
            Expanded(child: doc == null ? const SizedBox() : _editor(doc)),
            const Divider(height: 1),
            if (doc != null) _statusBar(doc),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(EditorDocument? doc) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'New (Ctrl+N)',
              icon: const Icon(Icons.note_add_outlined),
              onPressed: () {
                _ws.newDocument();
                _editorFocus.requestFocus();
              },
            ),
            IconButton(tooltip: 'Open (Ctrl+O)', icon: const Icon(Icons.folder_open_outlined), onPressed: _open),
            IconButton(
              tooltip: 'Save (Ctrl+S)',
              icon: const Icon(Icons.save_outlined),
              onPressed: doc == null ? null : () => _save(doc),
            ),
            const SizedBox(width: 6),
            Expanded(child: _tabs()),
            PopupMenuButton<VoidCallback>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                if (doc != null) PopupMenuItem(value: () => _save(doc, asNew: true), child: const Text('Save As…')),
                if (doc?.path != null && doc!.stamp != null)
                  PopupMenuItem(value: () => _reload(doc), child: const Text('Reload')),
                const PopupMenuDivider(),
                PopupMenuItem(value: _openFind, child: const Text('Find…')),
                PopupMenuItem(value: () => _openFind(replace: true), child: const Text('Find and Replace…')),
                PopupMenuItem(value: _goToLine, child: const Text('Go to Line…')),
                const PopupMenuDivider(),
                PopupMenuItem(value: () => _zoom(1), child: const Text('Zoom In')),
                PopupMenuItem(value: () => _zoom(-1), child: const Text('Zoom Out')),
                PopupMenuItem(value: () => _zoom(0), child: const Text('Normal Size')),
              ],
            ),
          ],
        ),
      );

  Widget _tabs() => SizedBox(
        height: 36,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: _ws.documents.length,
          itemBuilder: (context, i) {
            final EditorDocument d = _ws.documents[i];
            final bool active = i == _ws.activeIndex;
            final ColorScheme cs = Theme.of(context).colorScheme;
            return Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Material(
                color: active ? cs.primary.withValues(alpha: 0.16) : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  key: ValueKey('tab:$i'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    _ws.activate(i);
                    _editorFocus.requestFocus();
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12, right: 2),
                    child: Row(
                      children: [
                        Tooltip(
                          message: d.path ?? 'Not saved yet',
                          child: Text(
                            '${d.dirty ? '• ' : ''}${d.title}',
                            style: TextStyle(fontWeight: active ? FontWeight.w600 : FontWeight.normal),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close (Ctrl+W)',
                          iconSize: 16,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => _closeTab(d),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );

  Widget _editor(EditorDocument doc) {
    final ScrollController sc = _scroll.putIfAbsent(doc, ScrollController.new);
    return Focus(
      onKeyEvent: _editorKeys,
      skipTraversal: true,
      canRequestFocus: false,
      child: KeyedSubtree(
        key: _editorKey,
        child: TextField(
          key: ObjectKey(doc),
          controller: doc.controller,
          focusNode: _editorFocus,
          scrollController: sc,
          maxLines: null,
          expands: true,
          keyboardType: TextInputType.multiline,
          textAlignVertical: TextAlignVertical.top,
          style: TextStyle(fontFamily: 'monospace', fontSize: _fontSize, height: 1.4),
          decoration: const InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.fromLTRB(16, 12, 16, 12),
          ),
        ),
      ),
    );
  }

  Widget _banner(IconData icon, String text, List<Widget> actions) => Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(text)),
              ...actions,
            ],
          ),
        ),
      );

  Widget _conflictBanner(EditorDocument doc) => _banner(
        Icons.sync_problem_rounded,
        'The file changed on disk while you were editing it.',
        [
          TextButton(onPressed: () => _reload(doc), child: const Text('Reload')),
          TextButton(
            onPressed: () => setState(() => _conflicts.remove(doc)),
            child: const Text('Keep Mine'),
          ),
        ],
      );

  Widget _readOnlyBanner() =>
      _banner(Icons.lock_outline_rounded, 'You cannot change this file. Saving asks for a new name.', const []);

  Widget _findBar(EditorDocument doc) {
    Widget toggle(String tip, IconData icon, bool on, SearchOptions Function(bool) next) => IconButton(
          tooltip: tip,
          isSelected: on,
          icon: Icon(icon, size: 20),
          onPressed: () => setState(() => _options = next(!on)),
        );
    return ListenableBuilder(
      listenable: Listenable.merge([doc.controller, _query]),
      builder: (context, _) {
        final List<SearchMatch> matches = _matches(doc);
        final int current = matches.indexWhere((m) => _selectionIsMatch(doc, m));
        final String? error = _patternError;
        final String status = error != null
            ? 'Invalid pattern'
            : _query.text.isEmpty
                ? ''
                : matches.isEmpty
                    ? 'No matches'
                    : current >= 0
                        ? '${current + 1} of ${matches.length}'
                        : '${matches.length} ${matches.length == 1 ? 'match' : 'matches'}';
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('find'),
                      controller: _query,
                      focusNode: _findFocus,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Find',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        errorText: error,
                      ),
                      onSubmitted: (_) {
                        _findNext(backwards: HardwareKeyboard.instance.isShiftPressed);
                        _findFocus.requestFocus();
                      },
                    ),
                  ),
                  SizedBox(width: 110, child: Text(status, textAlign: TextAlign.center)),
                  toggle(
                    'Match case',
                    Icons.text_fields_rounded,
                    _options.caseSensitive,
                    (v) => SearchOptions(caseSensitive: v, wholeWord: _options.wholeWord, regex: _options.regex),
                  ),
                  toggle(
                    'Whole words',
                    Icons.space_bar_rounded,
                    _options.wholeWord,
                    (v) => SearchOptions(caseSensitive: _options.caseSensitive, wholeWord: v, regex: _options.regex),
                  ),
                  toggle(
                    'Regular expression',
                    Icons.code_rounded,
                    _options.regex,
                    (v) =>
                        SearchOptions(caseSensitive: _options.caseSensitive, wholeWord: _options.wholeWord, regex: v),
                  ),
                  IconButton(
                    tooltip: 'Previous (Shift+F3)',
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                    onPressed: matches.isEmpty ? null : () => _findNext(backwards: true),
                  ),
                  IconButton(
                    tooltip: 'Next (F3)',
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    onPressed: matches.isEmpty ? null : _findNext,
                  ),
                  IconButton(
                    tooltip: _replaceOpen ? 'Hide Replace' : 'Replace (Ctrl+H)',
                    isSelected: _replaceOpen,
                    icon: const Icon(Icons.find_replace_rounded),
                    onPressed: () => setState(() => _replaceOpen = !_replaceOpen),
                  ),
                  IconButton(tooltip: 'Close (Esc)', icon: const Icon(Icons.close_rounded), onPressed: _closeFind),
                ],
              ),
              if (_replaceOpen)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('replace'),
                          controller: _replacement,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: _options.regex ? r'Replace with ($1 … $9 for groups)' : 'Replace with',
                            prefixIcon: const Icon(Icons.edit_rounded, size: 18),
                          ),
                          onSubmitted: (_) => _replaceOne(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(onPressed: matches.isEmpty ? null : _replaceOne, child: const Text('Replace')),
                      TextButton(
                        onPressed: matches.isEmpty ? null : _replaceEverything,
                        child: const Text('Replace All'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _statusBar(EditorDocument doc) => ListenableBuilder(
        listenable: doc.controller,
        builder: (context, _) {
          final TextSelection sel = doc.controller.selection;
          final ({int line, int column}) lc = lineColumn(doc.controller.text, sel.isValid ? sel.extentOffset : 0);
          final int selected = sel.isValid ? sel.end - sel.start : 0;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Text('Ln ${lc.line}, Col ${lc.column}${selected > 0 ? ' · $selected selected' : ''}'),
                const Spacer(),
                if (_fontSize != 14) Text('${(_fontSize / 14 * 100).round()} %  '),
                PopupMenuButton<LineEnding>(
                  tooltip: 'Line endings',
                  initialValue: doc.lineEnding,
                  onSelected: doc.setLineEnding,
                  itemBuilder: (_) => [
                    for (final LineEnding e in LineEnding.values) PopupMenuItem(value: e, child: Text(e.label)),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(doc.lineEnding.name.toUpperCase()),
                  ),
                ),
                PopupMenuButton<TextEncoding>(
                  tooltip: 'Character encoding (used when saving)',
                  initialValue: doc.encoding,
                  onSelected: doc.setEncoding,
                  itemBuilder: (_) => [
                    for (final TextEncoding e in TextEncoding.values) PopupMenuItem(value: e, child: Text(e.label)),
                  ],
                  child: Padding(padding: const EdgeInsets.all(8), child: Text(doc.encoding.label)),
                ),
              ],
            ),
          );
        },
      );
}

/// Asks for a line number between 1 and [lines].
class GoToLineDialog extends StatefulWidget {
  final int lines;

  const GoToLineDialog({required this.lines, super.key});

  @override
  State<GoToLineDialog> createState() => _GoToLineDialogState();
}

class _GoToLineDialogState extends State<GoToLineDialog> {
  final TextEditingController _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final int? n = int.tryParse(_c.text.trim());
    if (n == null || n < 1 || n > widget.lines) {
      setState(() => _error = 'Enter a line from 1 to ${widget.lines}.');
      return;
    }
    Navigator.of(context).pop(n);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Go to Line'),
        content: TextField(
          key: const ValueKey('line'),
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: 'Line (1–${widget.lines})', hintText: 'Line (1–${widget.lines})', errorText: _error),
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Go')),
        ],
      );
}
