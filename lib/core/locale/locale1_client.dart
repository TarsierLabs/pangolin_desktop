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

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/system/system_info.dart' show TextFileReader;

const String localeBusName = 'org.freedesktop.locale1';
const String localePath = '/org/freedesktop/locale1';
const String localeInterface = 'org.freedesktop.locale1';

/// The categories "Formats" sets: dates and times, numbers, currency,
/// paper size and units. Messages (the language) stay with `LANG`.
const List<String> formatCategories = ['LC_TIME', 'LC_NUMERIC', 'LC_MONETARY', 'LC_PAPER', 'LC_MEASUREMENT'];

/// A locale name as glibc and localed accept it, e.g. `en_US.UTF-8`,
/// `sr_RS.UTF-8@latin`, `C.UTF-8`.
bool isValidLocaleName(String s) =>
    RegExp(r'^[A-Za-z]{1,8}(_[A-Za-z0-9]{2,3})?(\.[A-Za-z0-9-]{1,16})?(@[A-Za-z0-9]{1,16})?$').hasMatch(s);

/// The system locale: `LANG` and the `LC_*` overrides (localed's `Locale`).
@immutable
class SystemLocale {
  final Map<String, String> variables;

  const SystemLocale(this.variables);

  /// From `["LANG=de_DE.UTF-8", "LC_TIME=en_GB.UTF-8"]`; bad entries are
  /// dropped.
  factory SystemLocale.parse(Iterable<String> entries) {
    final Map<String, String> vars = {};
    for (final String e in entries) {
      final int eq = e.indexOf('=');
      if (eq <= 0) continue;
      final String key = e.substring(0, eq);
      final String value = e.substring(eq + 1);
      if (RegExp(r'^(LANG|LANGUAGE|LC_[A-Z]+)$').hasMatch(key) && value.isNotEmpty) vars[key] = value;
    }
    return SystemLocale(vars);
  }

  String get language => variables['LANG'] ?? 'C.UTF-8';

  /// The formats locale: `LC_TIME` if set, else the language.
  String get formats => variables['LC_TIME'] ?? language;

  /// The entries for `SetLocale` with [language] and [formats]. Format
  /// categories equal to the language are left out (they inherit it);
  /// `LANGUAGE` is dropped because it would override the new language;
  /// other `LC_*` overrides are kept.
  List<String> entriesFor({required String language, required String formats}) {
    if (!isValidLocaleName(language) || !isValidLocaleName(formats)) {
      throw ArgumentError('not a locale name: $language / $formats');
    }
    final Map<String, String> next = {
      for (final MapEntry<String, String> e in variables.entries)
        if (e.key != 'LANG' && e.key != 'LANGUAGE' && !formatCategories.contains(e.key)) e.key: e.value,
      'LANG': language,
      if (formats != language)
        for (final String c in formatCategories) c: formats,
    };
    return [for (final MapEntry<String, String> e in next.entries) '${e.key}=${e.value}'];
  }

  @override
  bool operator ==(Object other) => other is SystemLocale && mapEquals(other.variables, variables);

  @override
  int get hashCode => Object.hashAll(variables.entries.map((e) => '${e.key}=${e.value}'));
}

/// `localectl list-locales` output: one installed locale per line.
List<String> parseLocaleList(String output) => {
      for (final String l in output.split('\n'))
        if (isValidLocaleName(l.trim())) l.trim()
    }.toList()
      ..sort();

/// glibc's `LC_IDENTIFICATION` of a locale source file: its `language`
/// and `territory` fields, e.g. ("German", "Germany").
({String? language, String? territory}) parseLocaleIdentification(String text) {
  String? field(String name) {
    final RegExpMatch? m = RegExp('^$name\\s+"([^"]*)"', multiLine: true).firstMatch(text);
    final String? v = m?.group(1)?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  return (language: field('language'), territory: field('territory'));
}

/// Where the Tarsier package installs its locale helper.
const String setLocaleHelperPath = '/usr/lib/tarsier/tarsier-set-locale';

/// Why the system locale could not be changed.
class LocaleChangeException implements Exception {
  final String message;

  const LocaleChangeException(this.message);

  @override
  String toString() => message;
}

/// systemd-localed for reading the system locale, plus the installed
/// locales and their names.
///
/// Writing: Debian makes localed read-only (its D-Bus policy denies
/// `SetLocale`) and keeps the locale in /etc/default/locale. When
/// [setLocaleHelper] is installed, [save] runs it through pkexec (polkit
/// asks for an administrator); otherwise it calls localed's interactive
/// `SetLocale`.
class Locale1Client {
  final BusObject _object;
  final ProcessRunner runner;
  final String? pathEnv;
  final TextFileReader read;
  final String setLocaleHelper;

  Locale1Client(
    Bus bus, {
    required this.runner,
    required this.read,
    this.pathEnv,
    this.setLocaleHelper = setLocaleHelperPath,
  }) : _object = bus.object(localeBusName, localePath);

  Stream<void> get changed => _object.changed;

  Future<SystemLocale> load() async {
    final DBusValue v = await _object.getProperty(localeInterface, 'Locale');
    return SystemLocale.parse(v is DBusArray ? v.asStringArray() : const []);
  }

  Future<void> save(SystemLocale current, {required String language, required String formats}) async {
    final List<String> entries = current.entriesFor(language: language, formats: formats);
    if (runner.isExecutable(setLocaleHelper)) {
      final String? pkexec = findExecutable('pkexec', pathEnv, runner.isExecutable);
      if (pkexec == null) throw const LocaleChangeException('pkexec is not installed.');
      final ProcessResult r = await runner.run(pkexec, [setLocaleHelper, ...entries]);
      switch (r.exitCode) {
        case 0:
          return;
        // pkexec: the dialog was dismissed, or the user is not allowed.
        case 126:
        case 127:
          throw const LocaleChangeException('Not authorized.');
        default:
          final String err = r.stderr.toString().trim().replaceFirst('tarsier-set-locale: ', '');
          throw LocaleChangeException(err.isEmpty ? 'The locale helper failed (${r.exitCode}).' : err);
      }
    }
    await _object.call(localeInterface, 'SetLocale', [DBusArray.string(entries), const DBusBoolean(true)], true);
  }

  /// The locales generated on this system.
  Future<List<String>> installed() async {
    final String? localectl = findExecutable('localectl', pathEnv, runner.isExecutable);
    if (localectl == null) return const [];
    final ProcessResult r = await runner.run(localectl, ['list-locales', '--no-pager']);
    return r.exitCode == 0 ? parseLocaleList(r.stdout.toString()) : const [];
  }

  /// "German (Germany)" for `de_DE.UTF-8`, from glibc's locale sources;
  /// the name itself when they are not installed.
  Future<String> displayName(String locale) async {
    final String base = locale.split('.').first.split('@').first;
    if (base == 'C' || base == 'POSIX') return 'None (C)';
    final String modifier = locale.contains('@') ? locale.split('@').last : '';
    final String? text = await read('/usr/share/i18n/locales/$base${modifier.isEmpty ? '' : '@$modifier'}') ??
        await read('/usr/share/i18n/locales/$base');
    if (text == null) return locale;
    final ({String? language, String? territory}) id = parseLocaleIdentification(text);
    if (id.language == null) return locale;
    final String extra = [if (id.territory != null) id.territory!, if (modifier.isNotEmpty) modifier].join(', ');
    return extra.isEmpty ? id.language! : '${id.language} ($extra)';
  }
}
