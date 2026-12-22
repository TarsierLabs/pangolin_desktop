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

import 'package:dahlia_shared/dahlia_shared.dart';

class PrivacyServiceFactory extends ServiceFactory<PrivacyService> {
  const PrivacyServiceFactory();

  @override
  PrivacyService build() => PreferencesPrivacyService();

  @override
  PrivacyService fallback() => PreferencesPrivacyService.inMemory();
}

/// The shell's privacy choices. Everything that contacts a third party is
/// off until the user turns it on (Settings › Privacy, or the shell).
abstract class PrivacyService extends ListenableService {
  static PrivacyService get current => ServiceManager.getService<PrivacyService>()!;

  /// The wallpaper picker may contact online sources (the GitHub API and
  /// Bing) and load wallpapers from URLs.
  bool get onlineWallpapers;
  set onlineWallpapers(bool value);
}

class PreferencesPrivacyService extends PrivacyService {
  static const String onlineWallpapersKey = 'tarsier.privacy.onlineWallpapers';

  final bool _persist;
  bool _onlineWallpapers = false;

  PreferencesPrivacyService() : _persist = true;
  PreferencesPrivacyService.inMemory() : _persist = false;

  @override
  Future<void> start() async {
    if (!_persist) return;
    await ServiceManager.waitForService<PreferencesService>();
    _onlineWallpapers =
        PreferencesService.current.get<bool>(onlineWallpapersKey, false) ?? false;
  }

  @override
  void stop() {}

  @override
  bool get onlineWallpapers => _onlineWallpapers;

  @override
  set onlineWallpapers(bool value) {
    if (value == _onlineWallpapers) return;
    _onlineWallpapers = value;
    if (_persist) PreferencesService.current.set<bool>(onlineWallpapersKey, value);
    notifyListeners();
  }
}
