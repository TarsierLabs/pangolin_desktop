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

/// Desktop names this shell answers to: `$XDG_CURRENT_DESKTOP` (a
/// colon-separated list, `Tarsier:wlroots` in the Tarsier session) plus
/// `Tarsier` and the historical `Pangolin`, so entries written for either
/// show up when the shell runs elsewhere during development.
List<String> currentDesktops(String? xdgCurrentDesktop) => {
      ...?xdgCurrentDesktop
          ?.split(':')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty),
      'Tarsier',
      'Pangolin',
    }.toList();

/// The `OnlyShowIn`/`NotShowIn` rules of the Desktop Entry Specification:
/// hidden if any current desktop is in [notShowIn]; else, if [onlyShowIn]
/// is set, shown only when a current desktop is in it.
bool shownIn(
  List<String> desktops, {
  List<String> onlyShowIn = const [],
  List<String> notShowIn = const [],
}) {
  if (notShowIn.any(desktops.contains)) return false;
  if (onlyShowIn.isEmpty) return true;
  return onlyShowIn.any(desktops.contains);
}
