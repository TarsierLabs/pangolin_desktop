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
import 'dart:io' show FileSystemException;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/core/files/trash.dart';
import 'package:pangolin/core/system/system_info.dart' show formatBytes;
import 'package:pangolin/files/browser_controller.dart';
import 'package:pangolin/files/files_app.dart';
import 'package:path/path.dart' as p;

IconData iconFor(FileEntry e) => switch (kindOf(e)) {
      FileKind.folder => e.isLink ? Icons.folder_special_rounded : Icons.folder_rounded,
      FileKind.image => Icons.image_rounded,
      FileKind.audio => Icons.audio_file_rounded,
      FileKind.video => Icons.video_file_rounded,
      FileKind.text => Icons.description_rounded,
      FileKind.code => Icons.code_rounded,
      FileKind.pdf => Icons.picture_as_pdf_rounded,
      FileKind.archive => Icons.folder_zip_rounded,
      FileKind.document => Icons.article_rounded,
      FileKind.executable => Icons.terminal_rounded,
      FileKind.other => e.isLink ? Icons.link_rounded : Icons.insert_drive_file_rounded,
    };

IconData placeIcon(String kind) => switch (kind) {
      'home' => Icons.home_rounded,
      'desktop' => Icons.desktop_windows_rounded,
      'documents' => Icons.folder_copy_rounded,
      'download' => Icons.download_rounded,
      'music' => Icons.library_music_rounded,
      'pictures' => Icons.photo_library_rounded,
      'videos' => Icons.video_library_rounded,
      _ => Icons.computer_rounded,
    };

final DateFormat _date = DateFormat('yyyy-MM-dd HH:mm');

class BrowserView extends StatefulWidget {
  final FilesBackend backend;
  final String initialFolder;

  const BrowserView({required this.backend, required this.initialFolder, super.key});

  @override
  State<BrowserView> createState() => _BrowserViewState();
}

class _BrowserViewState extends State<BrowserView> {
  late final BrowserController _c = BrowserController(
    initial: widget.initialFolder,
    trash: widget.backend.trash,
    trashPaths: widget.backend.actions?.trash,
    watch: widget.backend.watchFolders ? BrowserController.watchDirectory : null,
  );
  final FocusNode _focus = FocusNode();
  bool _grid = false;
  bool _editingPath = false;
  bool _pressedItem = false;
  List<Place> _places = const [];
  List<Volume> _volumes = const [];

  FileActions? get _actions => widget.backend.actions;

  @override
  void initState() {
    super.initState();
    unawaited(_c.start());
    unawaited(_loadPlaces());
  }

  Future<void> _loadPlaces() async {
    final List<Place> places = await widget.backend.places();
    final List<Volume> volumes = await widget.backend.volumes();
    if (mounted) {
      setState(() {
        _places = places;
        _volumes = volumes;
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toast(String message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  /// Runs [op]; failures become a message instead of an exception.
  Future<void> _guard(String what, Future<void> Function() op) async {
    try {
      await op();
    } on FileOperationException catch (e) {
      _toast(e.message);
    } on FileSystemException catch (e) {
      _toast('Could not $what: ${_describe(e)}');
    } catch (e) {
      _toast('Could not $what: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: _shortcuts(),
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: ListenableBuilder(
          listenable: _c,
          builder: (context, _) => Scaffold(
            body: Row(
              children: [
                SizedBox(width: 220, child: _sidebar()),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    children: [
                      _toolbar(),
                      const Divider(height: 1),
                      if (_c.job != null) _jobBar(_c.job!),
                      Expanded(child: _content()),
                      const Divider(height: 1),
                      _statusBar(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts() => {
        const SingleActivator(LogicalKeyboardKey.keyC, control: true): _c.copySelection,
        const SingleActivator(LogicalKeyboardKey.keyX, control: true): _c.cutSelection,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () => _guard('paste', _c.paste),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): _c.selectAll,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () => _c.setShowHidden(!_c.showHidden),
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => setState(() => _editingPath = true),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true, shift: true): _newFolder,
        const SingleActivator(LogicalKeyboardKey.f2): _renameSelected,
        const SingleActivator(LogicalKeyboardKey.f5): () => unawaited(_c.reload()),
        const SingleActivator(LogicalKeyboardKey.delete): _trashSelected,
        const SingleActivator(LogicalKeyboardKey.delete, shift: true): _deleteSelected,
        const SingleActivator(LogicalKeyboardKey.enter): _openSelected,
        const SingleActivator(LogicalKeyboardKey.backspace): () => unawaited(_c.back()),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => unawaited(_c.back()),
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => unawaited(_c.forward()),
        const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => unawaited(_c.up()),
        const SingleActivator(LogicalKeyboardKey.escape): _c.clearSelection,
      };

  Widget _sidebar() {
    Widget tile(String label, IconData icon, bool selected, VoidCallback onTap) => ListTile(
          dense: true,
          leading: Icon(icon, size: 20),
          title: Text(label, overflow: TextOverflow.ellipsis),
          selected: selected,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          onTap: onTap,
        );
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final Place place in _places)
          tile(place.label, placeIcon(place.kind), _c.location == place.path, () => _c.go(place.path)),
        if (widget.backend.trash != null) tile('Trash', Icons.delete_rounded, _c.inTrash, _c.goTrash),
        if (_volumes.isNotEmpty) ...[
          const Divider(),
          for (final Volume v in _volumes)
            tile(v.label, Icons.usb_rounded, _c.location == v.mountPoint, () => _c.go(v.mountPoint)),
        ],
      ],
    );
  }

  Widget _toolbar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back (Alt+Left)',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _c.canGoBack ? _c.back : null,
          ),
          IconButton(
            tooltip: 'Forward (Alt+Right)',
            icon: const Icon(Icons.arrow_forward_rounded),
            onPressed: _c.canGoForward ? _c.forward : null,
          ),
          IconButton(
            tooltip: 'Up (Alt+Up)',
            icon: const Icon(Icons.arrow_upward_rounded),
            onPressed: _c.canGoUp ? _c.up : null,
          ),
          const SizedBox(width: 8),
          Expanded(child: _c.inTrash ? const Text('Trash') : _pathBar()),
          const SizedBox(width: 8),
          SizedBox(
            width: 180,
            child: TextField(
              key: const ValueKey('filter'),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                hintText: 'Filter',
              ),
              onChanged: _c.setFilter,
            ),
          ),
          IconButton(
            tooltip: _grid ? 'List view' : 'Grid view',
            icon: Icon(_grid ? Icons.view_list_rounded : Icons.grid_view_rounded),
            onPressed: () => setState(() => _grid = !_grid),
          ),
          PopupMenuButton<String>(
            tooltip: 'View options',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (v) => switch (v) {
              'hidden' => _c.setShowHidden(!_c.showHidden),
              'name' => _c.setSort(FileSort.name),
              'size' => _c.setSort(FileSort.size),
              'modified' => _c.setSort(FileSort.modified),
              'type' => _c.setSort(FileSort.type),
              'terminal' => _openTerminal(),
              _ => null,
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(value: 'hidden', checked: _c.showHidden, child: const Text('Show hidden files')),
              const PopupMenuDivider(),
              for (final (String v, String label, FileSort s) in const [
                ('name', 'Sort by name', FileSort.name),
                ('size', 'Sort by size', FileSort.size),
                ('modified', 'Sort by date modified', FileSort.modified),
                ('type', 'Sort by type', FileSort.type),
              ])
                CheckedPopupMenuItem(value: v, checked: _c.sort == s, child: Text(label)),
              if (!_c.inTrash && _actions != null) ...[
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'terminal', child: Text('Open in Terminal')),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _pathBar() {
    final String location = _c.location!;
    if (_editingPath) {
      return TextField(
        key: const ValueKey('path'),
        autofocus: true,
        controller: TextEditingController(text: location),
        decoration: const InputDecoration(isDense: true),
        onSubmitted: (v) async {
          setState(() => _editingPath = false);
          final String target = v.trim();
          if (target.isEmpty) return;
          await _c.go(target.startsWith('~') ? widget.backend.home + target.substring(1) : target);
          _focus.requestFocus();
        },
        onTapOutside: (_) => setState(() => _editingPath = false),
      );
    }
    final List<(String, String)> crumbs = breadcrumbs(location);
    return GestureDetector(
      onDoubleTap: () => setState(() => _editingPath = true),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: [
            for (int i = 0; i < crumbs.length; i++) ...[
              if (i > 1) const Icon(Icons.chevron_right_rounded, size: 16),
              TextButton(
                onPressed: i == crumbs.length - 1 ? null : () => _c.go(crumbs[i].$2),
                child: Text(i == 0 ? 'Computer' : crumbs[i].$1),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _jobBar(FileJob job) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${job.verb} ${p.basename(job.current)}…', overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  const LinearProgressIndicator(),
                ],
              ),
            ),
            TextButton(onPressed: _c.cancelJob, child: const Text('Cancel')),
          ],
        ),
      );

  Widget _statusBar() {
    final String text;
    if (_c.inTrash) {
      text = '${_c.trashItems.length} items in the trash';
    } else {
      final List<FileEntry> sel = _c.selectedEntries;
      final int count = _c.visible.length;
      text = sel.isEmpty
          ? '$count items'
          : sel.length == 1
              ? '"${sel.single.name}" selected${sel.single.isDirectory ? '' : ' (${formatBytes(sel.single.size)})'}'
              : '${sel.length} of $count items selected';
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(text, overflow: TextOverflow.ellipsis)),
          if (_c.clipboard.isNotEmpty) Text('${_c.clipboard.length} ${_c.clipboardIsCut ? 'to move' : 'to copy'}'),
        ],
      ),
    );
  }

  Widget _content() {
    if (_c.error != null) {
      return Center(child: Text('Cannot show this folder: ${_describe(_c.error!)}'));
    }
    if (_c.inTrash) return _trashView();
    final List<FileEntry> entries = _c.visible;
    final Widget body = entries.isEmpty
        ? Center(child: Text(_c.loading ? 'Loading…' : (_c.filter.isEmpty ? 'This folder is empty.' : 'No matches.')))
        : _grid
            ? GridView.builder(
                padding: const EdgeInsets.all(8),
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 120, mainAxisExtent: 110),
                itemCount: entries.length,
                itemBuilder: (context, i) => _gridItem(entries[i]),
              )
            : ListView.builder(
                itemCount: entries.length,
                itemExtent: 40,
                itemBuilder: (context, i) => _listItem(entries[i]),
              );
    return Listener(
      behavior: HitTestBehavior.translucent,
      // Items get the pointer first; a press on empty space clears.
      onPointerDown: (event) {
        final bool onItem = _pressedItem;
        _pressedItem = false;
        if (!onItem && event.buttons == kPrimaryButton) _c.clearSelection();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: (d) => _backgroundMenu(d.globalPosition),
        child: body,
      ),
    );
  }

  String _describe(Object error) => error is FileSystemException
      ? (error.osError?.message.isNotEmpty ?? false ? error.osError!.message : error.message)
      : error.toString();

  void _onTap(FileEntry e) {
    final Set<LogicalKeyboardKey> keys = HardwareKeyboard.instance.logicalKeysPressed;
    _c.select(
      e.path,
      toggle: keys.contains(LogicalKeyboardKey.controlLeft) || keys.contains(LogicalKeyboardKey.controlRight),
      range: keys.contains(LogicalKeyboardKey.shiftLeft) || keys.contains(LogicalKeyboardKey.shiftRight),
    );
    _focus.requestFocus();
  }

  Widget _selectable(FileEntry e, Widget child) {
    final bool selected = _c.selected.contains(e.path);
    // Select on press, at once: an InkWell onTap would wait out the
    // double-click timeout first.
    return Listener(
      onPointerDown: (event) {
        _pressedItem = true;
        if (event.buttons == kPrimaryButton) _onTap(e);
      },
      child: Material(
        color: selected ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: ValueKey(e.path),
          borderRadius: BorderRadius.circular(6),
          onDoubleTap: () => _open(e),
          onSecondaryTapDown: (d) {
            if (!_c.selected.contains(e.path)) _c.select(e.path);
            _entryMenu(d.globalPosition);
          },
          child: child,
        ),
      ),
    );
  }

  Widget _listItem(FileEntry e) => _selectable(
        e,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(iconFor(e), size: 20),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Text(
                  e.name,
                  overflow: TextOverflow.ellipsis,
                  style: e.isHidden ? TextStyle(color: Theme.of(context).disabledColor) : null,
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(e.isDirectory ? '' : formatBytes(e.size), textAlign: TextAlign.end),
              ),
              Expanded(flex: 3, child: Text(_date.format(e.modified), textAlign: TextAlign.end)),
            ],
          ),
        ),
      );

  Widget _gridItem(FileEntry e) => _selectable(
        e,
        Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            children: [
              Icon(iconFor(e), size: 48),
              const SizedBox(height: 6),
              Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
            ],
          ),
        ),
      );

  Widget _trashView() {
    final List<TrashItem> items = _c.trashItems;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              FilledButton.tonal(
                onPressed: _c.selectedTrashItems.isEmpty ? null : () => _guard('restore', _c.restoreSelection),
                child: const Text('Restore'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _c.selectedTrashItems.isEmpty ? null : _deleteFromTrash,
                child: const Text('Delete Permanently'),
              ),
              const Spacer(),
              TextButton(onPressed: items.isEmpty ? null : _emptyTrash, child: const Text('Empty Trash')),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? const Center(child: Text('The trash is empty.'))
              : ListView.builder(
                  itemCount: items.length,
                  itemExtent: 48,
                  itemBuilder: (context, i) {
                    final TrashItem t = items[i];
                    return ListTile(
                      dense: true,
                      selected: _c.selected.contains(t.trashName),
                      leading: const Icon(Icons.insert_drive_file_outlined),
                      title: Text(t.name, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${p.posix.dirname(t.originalPath)}'
                        '${t.deletedAt == null ? '' : ' · deleted ${_date.format(t.deletedAt!)}'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _c.select(t.trashName, toggle: HardwareKeyboard.instance.isControlPressed),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _showMenu(Offset at, List<PopupMenuEntry<VoidCallback>> items) async {
    final RenderBox overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final VoidCallback? chosen = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: items,
    );
    chosen?.call();
  }

  PopupMenuItem<VoidCallback> _item(String label, VoidCallback action, {bool enabled = true}) =>
      PopupMenuItem(value: action, enabled: enabled, child: Text(label));

  void _entryMenu(Offset at) {
    final List<FileEntry> sel = _c.selectedEntries;
    if (sel.isEmpty) return;
    final bool one = sel.length == 1;
    unawaited(
      _showMenu(at, [
        _item('Open', _openSelected),
        if (one && !sel.single.isDirectory && _actions != null && widget.backend.mimeApps != null)
          _item('Open With…', () => _openWith(sel.single)),
        const PopupMenuDivider(),
        _item('Cut', _c.cutSelection),
        _item('Copy', _c.copySelection),
        if (one && sel.single.isDirectory)
          _item('Paste Into Folder', () => _pasteInto(sel.single), enabled: _c.canPaste),
        const PopupMenuDivider(),
        _item('Rename…', _renameSelected, enabled: one),
        if (_actions != null) _item('Move to Trash', _trashSelected),
        _item('Delete Permanently…', _deleteSelected),
        const PopupMenuDivider(),
        _item('Properties', () => _properties(sel.single), enabled: one),
      ]),
    );
  }

  void _backgroundMenu(Offset at) {
    if (_c.inTrash) return;
    unawaited(
      _showMenu(at, [
        _item('New Folder…', _newFolder),
        _item('Paste', () => _guard('paste', _c.paste), enabled: _c.canPaste),
        _item('Select All', _c.selectAll),
        if (_actions != null) ...[
          const PopupMenuDivider(),
          _item('Open in Terminal', _openTerminal),
        ],
      ]),
    );
  }

  Future<void> _pasteInto(FileEntry folder) async {
    await _guard('paste', () async {
      await _c.go(folder.path);
      await _c.paste();
    });
  }

  void _openSelected() {
    final List<FileEntry> sel = _c.selectedEntries;
    if (sel.length == 1 && sel.single.isDirectory) {
      unawaited(_c.go(sel.single.path));
      return;
    }
    for (final FileEntry e in sel) {
      if (!e.isDirectory) unawaited(_open(e));
    }
  }

  Future<void> _open(FileEntry e) async {
    if (e.isDirectory) {
      await _c.go(e.path);
      return;
    }
    final FileActions? a = _actions;
    if (a == null) {
      _toast('Opening files needs the gio tool.');
      return;
    }
    await _guard('open ${e.name}', () => a.open(e.path));
  }

  Future<void> _openWith(FileEntry e) async {
    final FileActions a = _actions!;
    final String? type = await a.contentType(e.path);
    final Map<String, MimeHandler> handlers = await widget.backend.mimeApps!.handlers();
    final List<MimeHandler> options = [
      for (final MimeHandler h in handlers.values)
        if (h.path != null && type != null && h.mimeTypes.contains(type)) h,
    ]..sort((x, y) => x.name.toLowerCase().compareTo(y.name.toLowerCase()));
    if (!mounted) return;
    final MimeHandler? chosen = await showDialog<MimeHandler>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Open "${e.name}" with'),
        children: [
          if (options.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('No installed application opens ${type ?? 'this type of file'}.'),
            ),
          for (final MimeHandler h in options)
            SimpleDialogOption(onPressed: () => Navigator.of(context).pop(h), child: Text(h.name)),
        ],
      ),
    );
    if (chosen == null) return;
    await _guard('open ${e.name}', () => a.openWith(chosen.path!, [e.path]));
  }

  Future<void> _openTerminal() async {
    final FileActions? a = _actions;
    final String? dir = _c.location;
    if (a == null || dir == null) return;
    await _guard('open a terminal', () => a.openTerminal(dir));
  }

  Future<String?> _askName(String title, String initial, String action) => showDialog<String>(
        context: context,
        builder: (_) => NameDialog(title: title, initial: initial, action: action),
      );

  Future<void> _newFolder() async {
    if (_c.inTrash || _c.location == null) return;
    final String? name = await _askName('New Folder', await _c.suggestFolderName(), 'Create');
    if (name == null) return;
    await _guard('create the folder', () => _c.newFolder(name));
  }

  Future<void> _renameSelected() async {
    final List<FileEntry> sel = _c.selectedEntries;
    if (sel.length != 1) return;
    final String? name = await _askName('Rename', sel.single.name, 'Rename');
    if (name == null || name == sel.single.name) return;
    await _guard('rename', () => _c.rename(sel.single, name));
  }

  Future<void> _trashSelected() async {
    if (_c.inTrash || _c.selected.isEmpty) return;
    await _guard('move to the trash', _c.trashSelection);
  }

  Future<bool> _confirm(String title, String message, String action) async =>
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

  Future<void> _deleteSelected() async {
    if (_c.inTrash) {
      await _deleteFromTrash();
      return;
    }
    final List<FileEntry> sel = _c.selectedEntries;
    if (sel.isEmpty) return;
    final String what = sel.length == 1 ? '"${sel.single.name}"' : '${sel.length} items';
    if (!await _confirm(
        'Delete $what permanently?', 'They will not go to the trash and cannot be restored.', 'Delete')) {
      return;
    }
    await _guard('delete', _c.deleteSelection);
  }

  Future<void> _deleteFromTrash() async {
    final int n = _c.selectedTrashItems.length;
    if (n == 0) return;
    if (!await _confirm(
        'Delete ${n == 1 ? 'this item' : '$n items'} permanently?', 'This cannot be undone.', 'Delete')) {
      return;
    }
    await _guard('delete', _c.deleteTrashSelection);
  }

  Future<void> _emptyTrash() async {
    if (!await _confirm('Empty the trash?', 'Everything in the trash is deleted permanently.', 'Empty Trash')) return;
    await _guard('empty the trash', _c.emptyTrash);
  }

  Future<void> _properties(FileEntry e) => showDialog<void>(
        context: context,
        builder: (_) => PropertiesDialog(entry: e),
      );
}

/// Asks for a file or folder name, validated before it is returned.
class NameDialog extends StatefulWidget {
  final String title;
  final String initial;
  final String action;

  const NameDialog({required this.title, required this.initial, required this.action, super.key});

  @override
  State<NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<NameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      // Select the name without its extension, like other file managers.
      extentOffset: widget.initial.lastIndexOf('.') > 0 ? widget.initial.lastIndexOf('.') : widget.initial.length,
    );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error = validateFileName(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          key: const ValueKey('name'),
          controller: _controller,
          autofocus: true,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: 'Name', hintText: 'Name', errorText: _error),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: Text(widget.action)),
        ],
      );
}

class PropertiesDialog extends StatefulWidget {
  final FileEntry entry;

  const PropertiesDialog({required this.entry, super.key});

  @override
  State<PropertiesDialog> createState() => _PropertiesDialogState();
}

class _PropertiesDialogState extends State<PropertiesDialog> {
  ({int bytes, int files, int folders})? _size;

  @override
  void initState() {
    super.initState();
    if (widget.entry.isDirectory && !widget.entry.isLink) {
      measure(widget.entry.path).then((s) {
        if (mounted) setState(() => _size = s);
      }).ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final FileEntry e = widget.entry;
    final String size = e.isDirectory
        ? (e.isLink
            ? '—'
            : _size == null
                ? 'Counting…'
                : '${formatBytes(_size!.bytes)} · ${_size!.files} files, ${_size!.folders} folders')
        : formatBytes(e.size);
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 110, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(child: SelectableText(v)),
            ],
          ),
        );
    return AlertDialog(
      title: Text(e.name),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row('Location', p.dirname(e.path)),
            row('Type',
                e.isLink ? 'Link to ${e.isDirectory ? 'a folder' : 'a file'}' : (e.isDirectory ? 'Folder' : 'File')),
            row('Size', size),
            row('Modified', _date.format(e.modified)),
            row('Permissions', formatMode(e.mode)),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}
