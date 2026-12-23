/*
Copyright 2021 The dahliaOS Authors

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

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart';
import 'package:pangolin/utils/api_models/bing_wallpaper_api_model.dart';
import 'package:pangolin/utils/api_models/wallpaper_api_model.dart';
import 'package:pangolin/utils/wm/wm.dart';

/// The login name, for the account header. From the environment (set by
/// the login manager / PAM), so no process is spawned on each build.
String get username {
  if (kIsWeb) return "User";
  final Map<String, String> env = Platform.environment;
  return env['USER'] ?? env['LOGNAME'] ?? env['USERNAME'] ?? "User";
}

/// The user's real name for headers ("Tarsier Tester"), or [username] when
/// the account has none. Read from the GECOS field of /etc/passwd, which
/// accountsservice (Settings › Users) writes; re-read only when the file
/// changes, so a rename shows without a restart.
String get displayName {
  if (kIsWeb) return username;
  try {
    final File file = File('/etc/passwd');
    final DateTime modified = file.statSync().modified;
    if (_passwdModified != modified) {
      _passwdModified = modified;
      _realName = realNameFromPasswd(file.readAsStringSync(), username);
    }
  } on FileSystemException {
    _realName = null;
  }
  final String? real = _realName;
  return real == null || real.isEmpty ? username : real;
}

DateTime? _passwdModified;
String? _realName;

/// The real name of [user] in passwd(5) text: the GECOS field up to its
/// first comma (the rest is room, phone…). Null when [user] is not listed.
@visibleForTesting
String? realNameFromPasswd(String passwd, String user) {
  for (final String line in const LineSplitter().convert(passwd)) {
    final List<String> fields = line.split(':');
    if (fields.length >= 5 && fields[0] == user) {
      return fields[4].split(',').first.trim();
    }
  }
  return null;
}

double horizontalPadding(BuildContext context, double size) =>
    WindowHierarchy.of(context).wmBounds.width / 2 - size / 2;

double verticalPadding(BuildContext context, double size) =>
    WindowHierarchy.of(context).wmBounds.height / 2 - size / 3.5;

Future<List<Wallpaper>?> getWallpapers() async {
  final response = await get(
    Uri.parse(
      'https://api.github.com/repos/dahliaOS/wallpapers/contents/Official/Desktop/PNG?ref=main',
    ),
    headers: {
      "Access-Control-Allow-Origin": "true",
      "Access-Control-Allow-Methods": "POST, GET, OPTIONS, PUT, DELETE, HEAD",
    },
  );

  if (response.statusCode == 200) {
    return wallpaperParser
        .validate(jsonDecode(response.body))
        ?.cast<Wallpaper>();
  } else {
    throw Exception(
      "Failed to fetch data from dahliaOS' GitHub Wallpaper repository API.",
    );
  }
}

Future<BingImageOfTheDay?> getBingWallpaper() async {
  final response = await get(
    Uri.parse(
      'https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=1&mkt=en-US',
    ),
  );

  if (response.statusCode == 200) {
    return bingParser.validate(jsonDecode(response.body));
  } else {
    throw Exception(
      "Failed to fetch data from the Bing's Wallpaper of the Day API.",
    );
  }
}
