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

import 'dart:io';

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/files/browser_view.dart' show iconFor, placeIcon;
import 'package:path/path.dart' as p;

enum FileChooserMode { open, save }

/// Asks for a file to open, or a name and folder to save to. Returns the
/// absolute path, or null when cancelled. Saving over an existing file
/// asks first.
Future<String?> showFileChooser(
  BuildContext context, {
  required FileChooserMode mode,
  required String folder,
  String? name,
  List<Place> places = const [],
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => FileChooserDialog(mode: mode, folder: folder, name: name, places: places),
    );

class FileChooserDialog extends StatefulWidget {
  final FileChooserMode mode;
  final String folder;
  final String? name;
  final List<Place> places;

  const FileChooserDialog({
    required this.mode,
    required this.folder,
    this.name,
    this.places = const [],
    super.key,
  });

  @override
  State<FileChooserDialog> createState() => _FileChooserDialogState();
}

class _FileChooserDialogState extends State<FileChooserDialog> {
  late String _dir = widget.folder;
  List<FileEntry> _entries = const [];
  Object? _error;
  String? _selected;
  bool _showHidden = false;
  String? _problem;
  late final TextEditingController _name = TextEditingController(text: widget.name ?? '');

  bool get _saving => widget.mode == FileChooserMode.save;

  @override
  void initState() {
    super.initState();
    _load(_dir);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load(String dir) async {
    final String target = p.normalize(dir);
    try {
      final List<FileEntry> entries = sortEntries(await listDirectory(target, showHidden: _showHidden));
      if (!mounted) return;
      setState(() {
        _dir = target;
        _entries = entries;
        _error = null;
        _selected = null;
        _problem = null;
      });
    } on FileSystemException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.osError?.message ?? e.message);
    }
  }

  void _press(FileEntry e) {
    setState(() {
      _selected = e.path;
      _problem = null;
      if (_saving && !e.isDirectory) _name.text = e.name;
    });
  }

  Future<void> _activate(FileEntry e) async {
    if (e.isDirectory) {
      await _load(e.path);
    } else {
      _press(e);
      await _accept();
    }
  }

  Future<void> _accept() async {
    if (!_saving) {
      final FileEntry? e = _entries.where((x) => x.path == _selected).firstOrNull;
      if (e == null) return;
      if (e.isDirectory) {
        await _load(e.path);
        return;
      }
      Navigator.of(context).pop(e.path);
      return;
    }
    final String name = _name.text;
    final String? problem = validateFileName(name);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final String path = p.join(_dir, name);
    final FileSystemEntityType type = await FileSystemEntity.type(path);
    if (!mounted) return;
    if (type == FileSystemEntityType.directory) {
      await _load(path);
      return;
    }
    if (type != FileSystemEntityType.notFound) {
      final bool replace = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text('Replace "$name"?'),
              content: Text('A file with this name already exists in ${p.basename(_dir)}. Replacing it '
                  'overwrites its contents.'),
              actions: [
                TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Replace')),
              ],
            ),
          ) ??
          false;
      if (!replace || !mounted) return;
    }
    Navigator.of(context).pop(path);
  }

  @override
  Widget build(BuildContext context) {
    final List<(String, String)> crumbs = breadcrumbs(_dir);
    return Dialog(
      child: SizedBox(
        width: 820,
        height: 540,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Text(_saving ? 'Save As' : 'Open', style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Up',
                    icon: const Icon(Icons.arrow_upward_rounded),
                    onPressed: p.dirname(_dir) == _dir ? null : () => _load(p.dirname(_dir)),
                  ),
                  IconButton(
                    tooltip: _showHidden ? 'Hide hidden files' : 'Show hidden files',
                    isSelected: _showHidden,
                    icon: const Icon(Icons.visibility_off_rounded),
                    selectedIcon: const Icon(Icons.visibility_rounded),
                    onPressed: () {
                      _showHidden = !_showHidden;
                      _load(_dir);
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  SizedBox(
                    width: 180,
                    child: ListView(
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final Place place in widget.places)
                          ListTile(
                            dense: true,
                            leading: Icon(placeIcon(place.kind), size: 20),
                            title: Text(place.label, overflow: TextOverflow.ellipsis),
                            selected: place.path == _dir,
                            onTap: () => _load(place.path),
                          ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Column(
                      children: [
                        SizedBox(
                          height: 40,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            reverse: true,
                            children: [
                              for (int i = crumbs.length - 1; i >= 0; i--)
                                TextButton(
                                  onPressed: i == crumbs.length - 1 ? null : () => _load(crumbs[i].$2),
                                  child: Text(i == 0 ? 'Computer' : crumbs[i].$1),
                                ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(child: _list()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  if (_saving)
                    Expanded(
                      child: TextField(
                        key: const ValueKey('chooser-name'),
                        controller: _name,
                        autofocus: true,
                        decoration: InputDecoration(isDense: true, labelText: 'Name', hintText: 'Name', errorText: _problem),
                        onSubmitted: (_) => _accept(),
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 12),
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving || _selected != null ? _accept : null,
                    child: Text(_saving ? 'Save' : 'Open'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    if (_error != null) return Center(child: Text('Cannot show this folder: $_error'));
    if (_entries.isEmpty) return const Center(child: Text('This folder is empty.'));
    return ListView.builder(
      itemCount: _entries.length,
      itemExtent: 36,
      itemBuilder: (context, i) {
        final FileEntry e = _entries[i];
        final bool selected = e.path == _selected;
        // Files are listed when saving too, to show what is there and to
        // pick a name to replace.
        return Listener(
          onPointerDown: (event) {
            if (event.buttons == kPrimaryButton) _press(e);
          },
          child: Material(
            color: selected ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18) : Colors.transparent,
            child: InkWell(
              key: ValueKey('chooser:${e.name}'),
              onDoubleTap: () => _activate(e),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(iconFor(e), size: 20),
                    const SizedBox(width: 12),
                    Expanded(child: Text(e.name, overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
