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

import 'package:flutter/widgets.dart';
import 'package:pangolin/core/text/text_file.dart';
import 'package:path/path.dart' as p;

/// One open file (or an unsaved new one).
class EditorDocument extends ChangeNotifier {
  /// Null until an untitled document is first saved.
  String? path;
  final int untitledNumber;
  final TextEditingController controller;
  String _saved;
  TextEncoding encoding;
  LineEnding lineEnding;
  FileStamp? stamp;

  /// The file cannot be written by this user. Editing is still allowed;
  /// saving asks for another name.
  bool readOnly;

  /// Encoding or line ending changed since the last save.
  bool _formatChanged = false;
  bool _dirty = false;

  EditorDocument._({
    required this.path,
    required this.untitledNumber,
    required String text,
    required this.encoding,
    required this.lineEnding,
    required this.stamp,
    required this.readOnly,
  })  : controller = TextEditingController(text: text),
        _saved = text {
    controller.addListener(_changed);
  }

  /// A new, empty document. With [path] (a file that does not exist yet),
  /// saving creates it.
  factory EditorDocument.untitled(int number, {String? path}) => EditorDocument._(
        path: path,
        untitledNumber: number,
        text: '',
        encoding: TextEncoding.utf8,
        lineEnding: LineEnding.lf,
        stamp: null,
        readOnly: false,
      );

  factory EditorDocument.loaded(String path, LoadedText loaded) => EditorDocument._(
        path: path,
        untitledNumber: 0,
        text: loaded.content.text,
        encoding: loaded.content.encoding,
        lineEnding: loaded.content.lineEnding,
        stamp: loaded.stamp,
        readOnly: !loaded.writable,
      );

  static Future<EditorDocument> open(String path) async => EditorDocument.loaded(path, await loadTextFile(path));

  String get title => path == null ? 'Untitled $untitledNumber' : p.basename(path!);

  bool get dirty => _dirty;

  /// Never saved and never typed into: replaced when a file is opened.
  bool get pristine => path == null && !_dirty && controller.text.isEmpty;

  void _changed() {
    final bool dirty = _formatChanged || controller.text != _saved;
    if (dirty != _dirty) {
      _dirty = dirty;
      notifyListeners();
    }
  }

  void setEncoding(TextEncoding value) {
    if (value == encoding) return;
    encoding = value;
    _formatChanged = true;
    _changed();
    notifyListeners();
  }

  void setLineEnding(LineEnding value) {
    if (value == lineEnding) return;
    lineEnding = value;
    _formatChanged = true;
    _changed();
    notifyListeners();
  }

  /// Saves to [to] (Save As) or the current path. With [overwrite], saves
  /// even if the file changed on disk. Throws [TextFileException] or
  /// [FileSystemException]-like errors from dart:io.
  Future<void> save({String? to, bool overwrite = false}) async {
    final String target = to ?? path!;
    final String text = controller.text;
    final bool samePath = target == path;
    final FileStamp newStamp = await saveTextFile(
      target,
      encodeText(text, encoding, lineEnding),
      expected: overwrite || !samePath ? null : stamp,
    );
    path = target;
    stamp = newStamp;
    _saved = text;
    _formatChanged = false;
    readOnly = !await canWrite(target);
    _dirty = controller.text != _saved;
    notifyListeners();
  }

  /// Whether the file on disk differs from what was loaded or saved.
  Future<bool> changedOnDisk() async {
    if (path == null || stamp == null) return false;
    return await FileStamp.of(path!) != stamp;
  }

  /// Reads the file again, dropping unsaved changes.
  Future<void> reload() async {
    final LoadedText loaded = await loadTextFile(path!);
    encoding = loaded.content.encoding;
    lineEnding = loaded.content.lineEnding;
    stamp = loaded.stamp;
    readOnly = !loaded.writable;
    _saved = loaded.content.text;
    _formatChanged = false;
    controller.value = TextEditingValue(
      text: loaded.content.text,
      selection: TextSelection.collapsed(
        offset: controller.selection.baseOffset.clamp(0, loaded.content.text.length),
      ),
    );
    _dirty = false;
    notifyListeners();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}

/// The tabs of one editor window.
class EditorWorkspace extends ChangeNotifier {
  final List<EditorDocument> documents = [];
  int _active = 0;
  int _nextUntitled = 1;

  EditorDocument? get active => documents.isEmpty ? null : documents[_active];
  int get activeIndex => _active;
  bool get anyDirty => documents.any((d) => d.dirty);
  List<EditorDocument> get dirtyDocuments => [
        for (final d in documents)
          if (d.dirty) d
      ];

  void _add(EditorDocument doc) {
    doc.addListener(notifyListeners);
    // A fresh empty tab gives way to the first real file.
    if (documents.length == 1 && documents.single.pristine && doc.path != null) {
      _remove(documents.single);
    }
    documents.add(doc);
    _active = documents.length - 1;
    notifyListeners();
  }

  EditorDocument newDocument({String? path}) {
    final EditorDocument doc = EditorDocument.untitled(_nextUntitled++, path: path);
    _add(doc);
    return doc;
  }

  /// Opens [path], or switches to it when it is already open.
  Future<EditorDocument> open(String path) async {
    final String normal = p.normalize(path);
    for (int i = 0; i < documents.length; i++) {
      if (documents[i].path == normal) {
        activate(i);
        return documents[i];
      }
    }
    final EditorDocument doc = await EditorDocument.open(normal);
    _add(doc);
    return doc;
  }

  void activate(int index) {
    if (index < 0 || index >= documents.length || index == _active) return;
    _active = index;
    notifyListeners();
  }

  void _remove(EditorDocument doc, {bool now = false}) {
    final int i = documents.indexOf(doc);
    if (i < 0) return;
    documents.removeAt(i);
    doc.removeListener(notifyListeners);
    if (now) {
      doc.dispose();
    } else {
      // Its text field may still hold the controller until the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => doc.dispose());
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    if (_active >= documents.length) _active = documents.isEmpty ? 0 : documents.length - 1;
    if (i < _active) _active--;
  }

  /// Closes [doc] without asking; the view asks about unsaved changes.
  void close(EditorDocument doc) {
    _remove(doc);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final EditorDocument d in [...documents]) {
      _remove(d, now: true);
    }
    super.dispose();
  }
}
