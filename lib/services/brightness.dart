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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/display/backlight.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/core/util/latest_value_writer.dart';

class BrightnessServiceFactory extends ServiceFactory<BrightnessService> {
  const BrightnessServiceFactory();

  @override
  BrightnessService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableBrightnessService();
    return BacklightBrightnessService(BacklightControl(DBusLogindTransport()));
  }

  @override
  BrightnessService fallback() => UnavailableBrightnessService();
}

/// Built-in panel brightness. Desktops with external monitors only and VMs
/// have no backlight: then [available] is false and the UI hides the slider.
abstract class BrightnessService extends ListenableService {
  BrightnessService();

  static BrightnessService get current => ServiceManager.getService<BrightnessService>()!;

  bool get available;

  /// 0.0–1.0.
  double get brightness;

  void refresh();
  void setBrightness(double fraction);
}

class BacklightBrightnessService extends BrightnessService {
  final BacklightControl _control;
  Backlight? _backlight;
  double _fraction = 0;
  late final LatestValueWriter<double> _writer = LatestValueWriter(
    (f) => _control.setFraction(_backlight!, f),
    onError: (e, _) => logger.warning('Could not set brightness', e),
  );

  BacklightBrightnessService(this._control);

  @override
  bool get available => _backlight != null;

  @override
  double get brightness => _fraction;

  @override
  void start() => refresh();

  @override
  void stop() {}

  @override
  void refresh() {
    _backlight = _control.read();
    final double fraction = _backlight?.fraction ?? 0;
    if (fraction != _fraction) {
      _fraction = fraction;
      notifyListeners();
    }
  }

  @override
  void setBrightness(double fraction) {
    if (_backlight == null) return;
    _fraction = fraction;
    notifyListeners();
    _writer.submit(fraction);
  }
}

class UnavailableBrightnessService extends BrightnessService {
  @override
  bool get available => false;

  @override
  double get brightness => 0;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  void refresh() {}

  @override
  void setBrightness(double fraction) {}
}
