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

/// Parsing of the `Exec` key of the freedesktop Desktop Entry
/// Specification 1.5, section "The Exec key".
///
/// The value goes through two layers, in this order:
///  1. the general *string* escapes of the file format (`\s \n \t \r \\`),
///     see [unescapeDesktopString];
///  2. the Exec-specific quoting and field codes, see [tokenizeExec] and
///     [expandExec].
library;

/// Values available to field codes when launching an entry.
class ExecContext {
  /// Local file paths, for `%f` / `%F`.
  final List<String> files;

  /// URLs, for `%u` / `%U`. Local [files] are passed as `file://` URLs too.
  final List<Uri> urls;

  /// The entry's `Icon` value, for `%i`.
  final String? icon;

  /// The entry's translated `Name`, for `%c`.
  final String? name;

  /// Location of the `.desktop` file, for `%k`.
  final String? desktopFilePath;

  const ExecContext({
    this.files = const [],
    this.urls = const [],
    this.icon,
    this.name,
    this.desktopFilePath,
  });
}

/// One argument of a tokenized Exec line.
class ExecToken {
  final String text;

  /// True if any part of the argument was inside double quotes. Field codes
  /// inside quoted arguments are not expanded (the spec forbids them there).
  final bool quoted;

  const ExecToken(this.text, {this.quoted = false});

  @override
  bool operator ==(Object other) =>
      other is ExecToken && other.text == text && other.quoted == quoted;

  @override
  int get hashCode => Object.hash(text, quoted);

  @override
  String toString() => quoted ? 'ExecToken("$text")' : 'ExecToken($text)';
}

const Map<String, String> _stringEscapes = {
  's': ' ',
  'n': '\n',
  't': '\t',
  'r': '\r',
  r'\': r'\',
};

/// Undoes the general string escapes of a desktop-entry value.
/// Unknown escapes are left untouched.
String unescapeDesktopString(String value) {
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < value.length; i++) {
    final String c = value[i];
    if (c == r'\' && i + 1 < value.length) {
      final String? replacement = _stringEscapes[value[i + 1]];
      if (replacement != null) {
        out.write(replacement);
        i++;
        continue;
      }
    }
    out.write(c);
  }
  return out.toString();
}

// Characters that may be backslash-escaped inside double quotes.
const String _quotedEscapable = r'"`$\';

/// Splits an (already string-unescaped) Exec value into arguments.
///
/// Arguments are separated by unquoted spaces/tabs. Inside double quotes the
/// characters `` " ` $ \ `` must be preceded by a backslash; any other
/// backslash is kept literally. Outside quotes a backslash escapes the next
/// character, which is how most real-world entries use it.
///
/// Throws [FormatException] on an unterminated quote.
List<ExecToken> tokenizeExec(String exec) {
  final List<ExecToken> tokens = [];
  final StringBuffer current = StringBuffer();
  bool inToken = false;
  bool inQuotes = false;
  bool tokenQuoted = false;

  void flush() {
    if (inToken) {
      tokens.add(ExecToken(current.toString(), quoted: tokenQuoted));
    }
    current.clear();
    inToken = false;
    tokenQuoted = false;
  }

  for (int i = 0; i < exec.length; i++) {
    final String c = exec[i];

    if (inQuotes) {
      if (c == '"') {
        inQuotes = false;
      } else if (c == r'\' &&
          i + 1 < exec.length &&
          _quotedEscapable.contains(exec[i + 1])) {
        current.write(exec[++i]);
      } else {
        current.write(c);
      }
      continue;
    }

    switch (c) {
      case '"':
        inQuotes = true;
        inToken = true;
        tokenQuoted = true;
      case ' ' || '\t' || '\n':
        flush();
      case r'\' when i + 1 < exec.length:
        current.write(exec[++i]);
        inToken = true;
      default:
        current.write(c);
        inToken = true;
    }
  }

  if (inQuotes) {
    throw FormatException('Unterminated quote in Exec value', exec);
  }
  flush();
  return tokens;
}

// Deprecated codes that the spec says to remove.
const Set<String> _deprecatedCodes = {'d', 'D', 'n', 'N', 'v', 'm'};

/// Expands field codes in [tokens] using [context].
///
/// * `%f %F %u %U %i` that make up a whole argument expand to zero or more
///   arguments.
/// * `%f %u %c %k %%` inside a longer argument expand in place.
/// * Deprecated codes are removed. An argument that becomes empty only
///   because a code expanded to nothing is dropped.
///
/// Throws [FormatException] for unknown field codes, and for `%F %U %i`
/// that are not a whole argument (the spec forbids both).
List<String> expandExec(List<ExecToken> tokens, ExecContext context) {
  final List<String> fileArgs = [
    ...context.files,
    for (final Uri url in context.urls)
      if (url.isScheme('file')) url.toFilePath(windows: false),
  ];
  final List<String> urlArgs = [
    ...context.urls.map((u) => u.toString()),
    for (final String file in context.files)
      Uri.file(file, windows: false).toString(),
  ];

  final List<String> out = [];

  for (final ExecToken token in tokens) {
    if (token.quoted) {
      out.add(token.text.replaceAll('%%', '%'));
      continue;
    }

    switch (token.text) {
      case '%f':
        if (fileArgs.isNotEmpty) out.add(fileArgs.first);
        continue;
      case '%F':
        out.addAll(fileArgs);
        continue;
      case '%u':
        if (urlArgs.isNotEmpty) out.add(urlArgs.first);
        continue;
      case '%U':
        out.addAll(urlArgs);
        continue;
      case '%i':
        if (context.icon != null && context.icon!.isNotEmpty) {
          out.addAll(['--icon', context.icon!]);
        }
        continue;
    }

    final StringBuffer buffer = StringBuffer();
    bool hadCode = false;
    for (int i = 0; i < token.text.length; i++) {
      final String c = token.text[i];
      if (c != '%') {
        buffer.write(c);
        continue;
      }
      if (i + 1 >= token.text.length) {
        throw FormatException('Dangling % in Exec argument', token.text, i);
      }
      final String code = token.text[++i];
      switch (code) {
        case '%':
          buffer.write('%');
        case 'f':
          hadCode = true;
          if (fileArgs.isNotEmpty) buffer.write(fileArgs.first);
        case 'u':
          hadCode = true;
          if (urlArgs.isNotEmpty) buffer.write(urlArgs.first);
        case 'c':
          hadCode = true;
          buffer.write(context.name ?? '');
        case 'k':
          hadCode = true;
          buffer.write(context.desktopFilePath ?? '');
        case 'F' || 'U' || 'i':
          throw FormatException(
            'Field code %$code must be a standalone argument',
            token.text,
            i - 1,
          );
        default:
          if (_deprecatedCodes.contains(code)) {
            hadCode = true;
            continue;
          }
          throw FormatException('Unknown field code %$code', token.text, i - 1);
      }
    }

    final String expanded = buffer.toString();
    if (expanded.isEmpty && hadCode) continue;
    out.add(expanded);
  }

  return out;
}

/// Convenience: string-unescape, tokenize and expand a raw `Exec` value as
/// read from a `.desktop` file. Returns `[program, ...arguments]`.
///
/// Throws [FormatException] if the value is malformed or empty.
List<String> parseDesktopExec(String rawExec, [ExecContext context = const ExecContext()]) {
  final List<String> argv =
      expandExec(tokenizeExec(unescapeDesktopString(rawExec)), context);
  if (argv.isEmpty || argv.first.isEmpty) {
    throw FormatException('Exec value has no program', rawExec);
  }
  return argv;
}
