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
import 'package:flutter/material.dart';
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

/// Loads the accessibility preferences, follows changes made anywhere (the
/// Settings page, `gsettings`, another desktop's control panel) and provides
/// them below. Put it above the `MaterialApp`; pick the theme with
/// [AccessibilityScope.themeOf] and pass [accessibilityBuilder] as the app's
/// `builder`.
///
/// Flutter's Linux engine also reads some of these keys (through the
/// desktop portal when one runs), so the overrides set exact values rather
/// than scaling again.
class AccessibilityScope extends StatefulWidget {
  final AccessibilityStore? store;
  final Widget child;

  const AccessibilityScope({super.key, this.store, required this.child});

  /// The default store: GSettings on Linux, fixed defaults elsewhere and
  /// under `flutter test` (which sets FLUTTER_TEST), so widget tests never
  /// reach the session bus or the user's dconf database.
  static AccessibilityStore defaultStore() =>
      !kIsWeb && Platform.isLinux && !Platform.environment.containsKey('FLUTTER_TEST')
          ? GSettingsAccessibilityStore()
          : FixedAccessibilityStore();

  static AccessibilityPrefs of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AccessibilityInherited>()?.prefs ?? AccessibilityPrefs.defaults;

  /// [tarsierTheme] for [brightness] and [accent], in high contrast when the
  /// user asked for it.
  static ThemeData themeOf(BuildContext context, {Brightness brightness = Brightness.light, Color? accent}) =>
      tarsierTheme(
        brightness: brightness,
        accent: accent,
        // The view's MediaQuery carries the platform's own request, if any.
        highContrast: of(context).highContrast || (MediaQuery.maybeHighContrastOf(context) ?? false),
      );

  @override
  State<AccessibilityScope> createState() => _AccessibilityScopeState();
}

class _AccessibilityScopeState extends State<AccessibilityScope> {
  late final AccessibilityStore _store = widget.store ?? AccessibilityScope.defaultStore();
  late final bool _ownsStore = widget.store == null;
  StreamSubscription<void>? _changes;
  AccessibilityPrefs _prefs = AccessibilityPrefs.defaults;

  @override
  void initState() {
    super.initState();
    _changes = _store.changes.listen((_) => _reload());
    _reload();
  }

  Future<void> _reload() async {
    try {
      final AccessibilityPrefs next = await _store.load();
      if (mounted && next != _prefs) setState(() => _prefs = next);
    } on Exception {
      // Keep the last known preferences; the defaults if none were read.
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    if (_ownsStore) unawaited(_store.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AccessibilityInherited(prefs: _prefs, child: widget.child);
}

class _AccessibilityInherited extends InheritedWidget {
  final AccessibilityPrefs prefs;

  const _AccessibilityInherited({required this.prefs, required super.child});

  @override
  bool updateShouldNotify(_AccessibilityInherited old) => old.prefs != prefs;
}

/// For `MaterialApp.builder`: applies text size, reduced motion and high
/// contrast from [AccessibilityScope] to the app's [MediaQuery]. A platform
/// request for less motion or more contrast is kept even if the stored
/// preference is off.
Widget accessibilityBuilder(BuildContext context, Widget? child) {
  final AccessibilityPrefs prefs = AccessibilityScope.of(context);
  final MediaQueryData base = MediaQuery.of(context);
  return MediaQuery(
    data: base.copyWith(
      textScaler: TextScaler.linear(prefs.textScale),
      disableAnimations: base.disableAnimations || prefs.reduceMotion,
      highContrast: base.highContrast || prefs.highContrast,
    ),
    child: child ?? const SizedBox.shrink(),
  );
}

/// [duration], or none when the user asked for reduced motion.
Duration motionDuration(BuildContext context, Duration duration) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false ? Duration.zero : duration;
