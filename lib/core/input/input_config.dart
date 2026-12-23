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

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:path/path.dart' as p;

// Value patterns. They must match system/libexec/tarsier-labwc-config, which
// applies the file: a value the script would reject is never written.
final RegExp _yesNo = RegExp(r'^(yes|no)$');
final RegExp _speed = RegExp(r'^-?(0(\.[0-9]{1,2})?|1(\.0{1,2})?)$');
final RegExp _repeatRate = RegExp(r'^([1-9]|[1-9][0-9]|100)$');
final RegExp _repeatDelay = RegExp(r'^([1-9][0-9]{2}|1[0-9]{3}|2000)$');
final RegExp _xkbList = RegExp(r'^[a-z][a-z0-9_-]{0,31}(,[a-z][a-z0-9_-]{0,31}){0,3}$');
final RegExp _xkbVariants = RegExp(r'^[a-z0-9_-]{0,32}(,[a-z0-9_-]{0,32}){0,3}$');
final RegExp _xkbOption = RegExp(r'^[a-z0-9_]+:[a-z0-9_+-]+$');

/// One XKB name (layout or variant) as the script accepts it.
bool isValidXkbName(String name) => RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(name);

/// One XKB option such as `caps:escape`.
bool isValidXkbOption(String option) => _xkbOption.hasMatch(option);

/// Keyboard, mouse and touchpad settings, applied to labwc by
/// `tarsier-labwc-config`.
///
/// File format (`$XDG_CONFIG_HOME/tarsier/input.conf`): `key=value` lines;
/// other lines are ignored; the last valid line for a key wins.
@immutable
class InputConfig {
  static const int minRepeatRate = 1;
  static const int maxRepeatRate = 100;
  static const int minRepeatDelay = 150;
  static const int maxRepeatDelay = 2000;

  /// Key repeats per second.
  final int repeatRate;

  /// Milliseconds before a held key repeats.
  final int repeatDelay;

  /// XKB layouts, e.g. `['us', 'de']`; empty means the system default.
  final List<String> layouts;

  /// One variant per layout ('' = the layout's default).
  final List<String> variants;

  /// XKB options, e.g. `caps:escape`.
  final List<String> options;

  /// Swap the primary and secondary buttons of mice and touchpads.
  final bool leftHanded;
  final bool touchpadNaturalScroll;
  final bool touchpadTap;
  final bool touchpadDisableWhileTyping;

  /// -1.0 (slowest) to 1.0 (fastest), 0 = libinput default.
  final double touchpadPointerSpeed;
  final bool mouseNaturalScroll;
  final double mousePointerSpeed;

  const InputConfig({
    this.repeatRate = 25,
    this.repeatDelay = 600,
    this.layouts = const [],
    this.variants = const [],
    this.options = const [],
    this.leftHanded = false,
    this.touchpadNaturalScroll = true,
    this.touchpadTap = true,
    this.touchpadDisableWhileTyping = true,
    this.touchpadPointerSpeed = 0,
    this.mouseNaturalScroll = false,
    this.mousePointerSpeed = 0,
  });

  static final RegExp _line = RegExp(r'^[ \t]*([a-z_]+)[ \t]*=[ \t]*(.*\S)[ \t]*$');

  factory InputConfig.parse(String text) {
    final Map<String, String> v = {};
    for (final String raw in text.split('\n')) {
      final RegExpMatch? m = _line.firstMatch(raw.replaceAll('\r', ''));
      if (m == null) continue;
      final String key = m.group(1)!;
      final String value = m.group(2)!;
      final RegExp? pattern = switch (key) {
        'repeat_rate' => _repeatRate,
        'repeat_delay' => _repeatDelay,
        'layout' => _xkbList,
        'variant' => _xkbVariants,
        'options' => RegExp(r'^[a-z0-9_]+:[a-z0-9_+-]+(,[a-z0-9_]+:[a-z0-9_+-]+){0,15}$'),
        'left_handed' ||
        'touchpad_natural_scroll' ||
        'touchpad_tap' ||
        'touchpad_disable_while_typing' ||
        'mouse_natural_scroll' =>
          _yesNo,
        'touchpad_pointer_speed' || 'mouse_pointer_speed' => _speed,
        _ => null,
      };
      if (pattern != null && pattern.hasMatch(value)) v[key] = value;
    }

    bool flag(String key, bool fallback) => v[key] == null ? fallback : v[key] == 'yes';
    const InputConfig d = InputConfig();
    final List<String> layouts = v['layout']?.split(',') ?? const [];
    final List<String> variants =
        layouts.isEmpty ? const [] : (v['variant']?.split(',') ?? const []);
    return InputConfig(
      repeatRate: v['repeat_rate'] == null ? d.repeatRate : int.parse(v['repeat_rate']!),
      repeatDelay: v['repeat_delay'] == null
          ? d.repeatDelay
          : int.parse(v['repeat_delay']!).clamp(minRepeatDelay, maxRepeatDelay),
      layouts: layouts,
      variants: variants,
      options: v['options']?.split(',') ?? const [],
      leftHanded: flag('left_handed', d.leftHanded),
      touchpadNaturalScroll: flag('touchpad_natural_scroll', d.touchpadNaturalScroll),
      touchpadTap: flag('touchpad_tap', d.touchpadTap),
      touchpadDisableWhileTyping:
          flag('touchpad_disable_while_typing', d.touchpadDisableWhileTyping),
      touchpadPointerSpeed: double.tryParse(v['touchpad_pointer_speed'] ?? '') ?? 0,
      mouseNaturalScroll: flag('mouse_natural_scroll', d.mouseNaturalScroll),
      mousePointerSpeed: double.tryParse(v['mouse_pointer_speed'] ?? '') ?? 0,
    );
  }

  /// Returns a problem with this configuration, or null if [format] can
  /// write it.
  String? validate() {
    if (repeatRate < minRepeatRate || repeatRate > maxRepeatRate) {
      return 'Repeat rate must be $minRepeatRate–$maxRepeatRate per second.';
    }
    if (repeatDelay < minRepeatDelay || repeatDelay > maxRepeatDelay) {
      return 'Repeat delay must be $minRepeatDelay–$maxRepeatDelay ms.';
    }
    if (layouts.length > 4) return 'At most 4 keyboard layouts can be used.';
    if (!layouts.every(isValidXkbName)) return 'Unknown keyboard layout.';
    if (variants.length > layouts.length) return 'More variants than layouts.';
    if (!variants.every((v) => v.isEmpty || isValidXkbName(v))) {
      return 'Unknown keyboard variant.';
    }
    if (options.length > 16 || !options.every(isValidXkbOption)) {
      return 'Unknown keyboard option.';
    }
    for (final double s in [touchpadPointerSpeed, mousePointerSpeed]) {
      if (s < -1 || s > 1 || s.isNaN) return 'Pointer speed must be between -1 and 1.';
    }
    return null;
  }

  static String _speedText(double s) {
    final String text = s.toStringAsFixed(2);
    // "-0.00" and "1.00" both match the script's pattern, but keep it tidy.
    return text == '-0.00' ? '0.00' : text;
  }

  static String _yn(bool b) => b ? 'yes' : 'no';

  /// The file contents. Throws an [ArgumentError] if [validate] fails.
  String format() {
    final String? problem = validate();
    if (problem != null) throw ArgumentError(problem);
    return _serialize();
  }

  String _serialize() {
    final StringBuffer b = StringBuffer()
      ..writeln('# Tarsier input settings, written by Settings.')
      ..writeln('# Applied by /usr/lib/tarsier/tarsier-labwc-config.')
      ..writeln('repeat_rate=$repeatRate')
      ..writeln('repeat_delay=$repeatDelay');
    if (layouts.isNotEmpty) {
      b.writeln('layout=${layouts.join(',')}');
      if (variants.any((v) => v.isNotEmpty)) b.writeln('variant=${variants.join(',')}');
    }
    if (options.isNotEmpty) b.writeln('options=${options.join(',')}');
    b
      ..writeln('left_handed=${_yn(leftHanded)}')
      ..writeln('touchpad_natural_scroll=${_yn(touchpadNaturalScroll)}')
      ..writeln('touchpad_tap=${_yn(touchpadTap)}')
      ..writeln('touchpad_disable_while_typing=${_yn(touchpadDisableWhileTyping)}')
      ..writeln('touchpad_pointer_speed=${_speedText(touchpadPointerSpeed)}')
      ..writeln('mouse_natural_scroll=${_yn(mouseNaturalScroll)}')
      ..writeln('mouse_pointer_speed=${_speedText(mousePointerSpeed)}');
    return b.toString();
  }

  /// The first layout and its variant, or null for the system default.
  String? get primaryLayout => layouts.isEmpty ? null : layouts.first;
  String get primaryVariant => variants.isEmpty ? '' : variants.first;

  InputConfig copyWith({
    int? repeatRate,
    int? repeatDelay,
    List<String>? layouts,
    List<String>? variants,
    List<String>? options,
    bool? leftHanded,
    bool? touchpadNaturalScroll,
    bool? touchpadTap,
    bool? touchpadDisableWhileTyping,
    double? touchpadPointerSpeed,
    bool? mouseNaturalScroll,
    double? mousePointerSpeed,
  }) =>
      InputConfig(
        repeatRate: repeatRate ?? this.repeatRate,
        repeatDelay: repeatDelay ?? this.repeatDelay,
        layouts: layouts ?? this.layouts,
        variants: variants ?? this.variants,
        options: options ?? this.options,
        leftHanded: leftHanded ?? this.leftHanded,
        touchpadNaturalScroll: touchpadNaturalScroll ?? this.touchpadNaturalScroll,
        touchpadTap: touchpadTap ?? this.touchpadTap,
        touchpadDisableWhileTyping: touchpadDisableWhileTyping ?? this.touchpadDisableWhileTyping,
        touchpadPointerSpeed: touchpadPointerSpeed ?? this.touchpadPointerSpeed,
        mouseNaturalScroll: mouseNaturalScroll ?? this.mouseNaturalScroll,
        mousePointerSpeed: mousePointerSpeed ?? this.mousePointerSpeed,
      );

  @override
  bool operator ==(Object other) =>
      other is InputConfig && other._serialize() == _serialize();

  @override
  int get hashCode => _serialize().hashCode;
}

class XkbVariant {
  final String name;
  final String description;
  const XkbVariant(this.name, this.description);
}

class XkbLayout {
  final String name;
  final String description;
  final List<XkbVariant> variants;
  const XkbLayout(this.name, this.description, this.variants);
}

/// Parses `/usr/share/X11/xkb/rules/evdev.lst` (xkb-data): the `! layout`
/// and `! variant` sections. Layouts are sorted by description.
List<XkbLayout> parseXkbRulesList(String text) {
  final Map<String, String> layouts = {};
  final Map<String, List<XkbVariant>> variants = {};
  String? section;
  final RegExp entry = RegExp(r'^\s+(\S+)\s+(.+?)\s*$');
  for (final String raw in text.split('\n')) {
    final String line = raw.replaceAll('\r', '');
    if (line.startsWith('!')) {
      section = line.substring(1).trim();
      continue;
    }
    final RegExpMatch? m = entry.firstMatch(line);
    if (m == null) continue;
    final String name = m.group(1)!;
    final String rest = m.group(2)!;
    if (section == 'layout' && isValidXkbName(name)) {
      layouts[name] = rest;
    } else if (section == 'variant' && isValidXkbName(name)) {
      // "us: English (Dvorak)"
      final int colon = rest.indexOf(':');
      if (colon <= 0) continue;
      final String layout = rest.substring(0, colon).trim();
      variants.putIfAbsent(layout, () => []).add(
            XkbVariant(name, rest.substring(colon + 1).trim()),
          );
    }
  }
  final List<XkbLayout> result = [
    for (final MapEntry<String, String> e in layouts.entries)
      XkbLayout(e.key, e.value, variants[e.key] ?? const []),
  ]..sort((a, b) => a.description.toLowerCase().compareTo(b.description.toLowerCase()));
  return result;
}

/// Loads and saves [InputConfig] and has labwc reload it.
class InputConfigStore {
  /// The fixed, root-owned generator: never looked up on PATH.
  static const String generator = '/usr/lib/tarsier/tarsier-labwc-config';
  static const String xkbRules = '/usr/share/X11/xkb/rules/evdev.lst';

  /// `$XDG_CONFIG_HOME/tarsier`.
  final String configDir;
  final ProcessRunner runner;
  final TextFileReader read;

  const InputConfigStore({
    required this.configDir,
    required this.runner,
    required this.read,
  });

  String get path => p.join(configDir, 'input.conf');

  /// A complete user labwc configuration is used as it is, so these
  /// settings do not apply to it.
  bool get usesCustomLabwcConfig => File(p.join(configDir, 'labwc', 'rc.xml')).existsSync();

  bool get available => runner.isExecutable(generator);

  Future<InputConfig> load() async {
    final String? text = await read(path);
    return text == null ? const InputConfig() : InputConfig.parse(text);
  }

  Future<List<XkbLayout>> layouts() async {
    final String? text = await read(xkbRules);
    return text == null ? const [] : parseXkbRulesList(text);
  }

  /// Writes atomically, then regenerates the labwc configuration and makes
  /// labwc reload it.
  Future<void> save(InputConfig config) async {
    final String contents = config.format();
    await Directory(configDir).create(recursive: true);
    final File temp = File('$path.new');
    await temp.writeAsString(contents, flush: true);
    await temp.rename(path);

    if (!available) throw StateError('tarsier-labwc-config is not installed');
    const List<String> args = ['--reconfigure'];
    final ProcessResult result = await runner.run(generator, args);
    if (result.exitCode != 0) {
      throw ProcessException(generator, args, result.stderr.toString().trim(), result.exitCode);
    }
  }
}
