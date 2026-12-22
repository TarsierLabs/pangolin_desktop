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

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pangolin/core/process/process_runner.dart';
import 'package:path/path.dart' as p;

/// Where a wallpaper comes from, independent of the shell's resource types.
enum WallpaperKind { asset, file, network }

/// Under the compositor backend the wallpaper is drawn by `swaybg` on the
/// background layer (below app windows), not by the shell. This keeps the
/// systemd unit's input — a symlink at `$XDG_STATE_HOME/tarsier/wallpaper` —
/// pointing at the user's choice and restarts `tarsier-wallpaper.service`.
class WallpaperSync {
  static const int maxDownloadBytes = 50 * 1024 * 1024;
  static const String unit = 'tarsier-wallpaper.service';

  final ProcessRunner runner;
  final String stateDir;
  final String cacheDir;
  final String assetRoot;
  final String? pathEnv;
  final Future<Uint8List> Function(Uri url) fetch;

  WallpaperSync({
    required this.runner,
    required this.stateDir,
    required this.cacheDir,
    required this.assetRoot,
    required this.fetch,
    this.pathEnv,
  });

  String get linkPath => p.join(stateDir, 'wallpaper');

  /// Local file for the wallpaper; downloads (HTTPS only) into the cache.
  Future<String> localFileFor(WallpaperKind kind, String resolved) async {
    switch (kind) {
      case WallpaperKind.asset:
        return p.join(assetRoot, resolved);
      case WallpaperKind.file:
        return resolved;
      case WallpaperKind.network:
        final Uri url = Uri.parse(resolved);
        if (url.scheme != 'https') {
          throw ArgumentError.value(resolved, 'url', 'only https wallpapers are fetched');
        }
        final File cached = File(p.join(cacheDir, wallpaperCacheFileName(resolved)));
        if (cached.existsSync() && cached.lengthSync() > 0) return cached.path;
        final Uint8List bytes = await fetch(url);
        if (bytes.isEmpty || bytes.length > maxDownloadBytes) {
          throw const FormatException('wallpaper download is empty or too large');
        }
        await cached.parent.create(recursive: true);
        final File partial = File('${cached.path}.part');
        await partial.writeAsBytes(bytes, flush: true);
        await partial.rename(cached.path);
        return cached.path;
    }
  }

  Future<void> apply(WallpaperKind kind, String resolved) async {
    final String target = await localFileFor(kind, resolved);
    if (!File(target).existsSync()) {
      throw FileSystemException('wallpaper file does not exist', target);
    }
    await pointLinkAt(target);
    await restartUnit();
  }

  /// Replaces the symlink atomically (create beside it, then rename).
  Future<void> pointLinkAt(String target) async {
    await Directory(stateDir).create(recursive: true);
    final String temp = '$linkPath.new';
    final Link tempLink = Link(temp);
    if (tempLink.existsSync() || File(temp).existsSync()) {
      await tempLink.delete();
    }
    await tempLink.create(target);
    await tempLink.rename(linkPath);
  }

  Future<void> restartUnit() async {
    final String? systemctl = findExecutable('systemctl', pathEnv, runner.isExecutable);
    if (systemctl == null) throw StateError('systemctl not found');
    final ProcessResult result =
        await runner.run(systemctl, ['--user', 'restart', unit]);
    if (result.exitCode != 0) {
      throw ProcessException(systemctl, ['--user', 'restart', unit],
          result.stderr.toString().trim(), result.exitCode);
    }
  }
}

/// Stable cache name for [url] (hash + length + image extension), so the
/// same wallpaper is downloaded once.
String wallpaperCacheFileName(String url) {
  final String ext = p.extension(Uri.tryParse(url)?.path ?? '').toLowerCase();
  const Set<String> known = {'.jpg', '.jpeg', '.png', '.webp'};
  return 'wallpaper-${fnv1a32Hex(url)}-${url.length}${known.contains(ext) ? ext : ''}';
}

/// 32-bit FNV-1a over the UTF-8 bytes of [input].
String fnv1a32Hex(String input) {
  int hash = 0x811c9dc5;
  for (final int byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
