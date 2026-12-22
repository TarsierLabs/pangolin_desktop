# Tarsier Desktop — Architecture Audit of the Pangolin Fork

Audit date: 2026-12-22. Baseline: branch `feature/initial` at `ce2ccca7`.
That is upstream Pangolin `a3e2795e` plus three fork commits that vendor every
git dependency under `packages/` and fix the resulting theme/API breakage.

Method: the repository was read in full. `flutter pub get`, `flutter analyze`
and `flutter build web` were run with Flutter 3.47.5 / Dart 3.13.4 on a
Windows 11 workstation. **Nothing was run on Linux.** No Linux machine,
VM, D-Bus system bus, NetworkManager, UPower or logind instance was available
during this audit. Any statement below about Linux run-time behaviour comes
from reading the code, and is marked *(code reading)*.

---

## 1. Build health at baseline

| Check | Upstream `main` | `feature/initial` |
|---|---|---|
| `flutter pub get` | **Fails.** Floating git deps (`yatl`) now need `intl ^0.19`; pubspec pins `^0.18`; Flutter 3.47's SDK pins `^0.20.3`. | Passes. All git deps vendored as `path:` packages. |
| `flutter analyze lib` | **20 errors** from upstream API drift (`zenit_ui` removed `ThemeData.surfaceColor/foregroundColor` and slider params; `jovial_svg` private API; nullable `DBusMethodCall.sender`). | **0 errors**, 6 warnings. |
| `flutter analyze` (repo root) | — | 3,593 errors, all inside `packages/` (vendored examples/tests analysed outside their own package). M1 excludes `packages/**`. |
| Tests | **None.** No `test/` directory, and `.gitignore` **ignores `/test`**, so tests could never have been committed. | Same. Fixed in M1. |
| `flutter build linux` | CI builds it on `ubuntu-latest`. | Not verifiable on this Windows host. |

**Root cause of the upstream breakage:** seven dependencies came from git
with no pinned commit, and `pubspec.lock` is git-ignored. `feature/initial`
solves this by vendoring. Remaining risks:

* `pubspec.lock` is still ignored, so hosted (pub.dev) deps still float.
  M1 commits the lock file.
* The vendored copies are now Tarsier's to maintain: upstream security fixes
  are no longer picked up automatically. `packages/` needs a
  `VENDORED.md` recording each package's origin URL, commit and licence.

## 2. Application architecture

```
main.dart
 └─ ServiceBuilderWidget (dahlia_shared)      ← service locator + lifecycle
     ├─ 13 ServiceEntry (critical / optional, each with an optional fallback)
     └─ YatlApp (i18n) → MaterialApp (zenit_ui theme) → Desktop
          └─ Stack[ WallpaperLayer, WindowHierarchy (utopia_wm) ]
               └─ "shell" window entry (always-on-top system overlay)
                    └─ Shell: Taskbar + 9 ShellOverlays + NotificationQueue
```

* **Service layer** (`lib/services/`). Each service is an abstract class
  with a `Factory.build()` that returns the real implementation and a
  `fallback()` that is used if `start()` throws. This is a good pattern and is
  kept; it is the seam where Tarsier Core clients will plug in.
* **State.** `ListenableService` + `ChangeNotifier` and `provider`. Simple;
  adequate for a shell.
* **Preferences.** `CustomizationService` / `PreferencesService` come from
  the external `dahlia_shared` package and are backed by
  `shared_preferences` (a JSON file). They are *preferences*, not system
  state. Several UI controls write only to these preferences (§5).
* **i18n.** `yatl` with generated `strings` (in `dahlia_shared`). Works.
* **Theme.** `zenit_ui` (`createZenitTheme`), vendored in `packages/zenit_ui`.

## 3. Window management (most important finding)

Pangolin's window manager is **`utopia_wm`, a pure-Flutter, in-process
window manager**. A "window" is a Flutter widget subtree inside the shell's one
GTK window (`linux/my_application.cc` creates a single 1280×720
`GtkApplicationWindow` with a header bar).

Consequences *(code reading)*:

1. Only Flutter widgets compiled into the shell can be windows. The
   `_BuiltInApplicationService` that would supply them registers **zero**
   entries. On Linux it is only the fallback anyway.
2. On Linux, `ApplicationService.startApp` runs `Process.run(exec)`. The
   new process opens its **own top-level X11/Wayland window**, which the
   shell cannot see, list in the taskbar, focus, minimise, snap or close.
3. The taskbar's running-app indicators, Alt+Tab-style overview, snapping
   (`PangolinLayoutDelegate.getRectForDock`), minimise/maximise and
   "Show desktop" therefore apply only to in-process Flutter windows, of which
   there are none in a real session.
4. The shell itself is an ordinary app window. It is not a panel, does not
   reserve screen space, and cannot draw over or under other clients.

**Verdict.** The window-management UI exists and is polished, but it has no
Linux backend. This is an architectural gap, not a bug. It needs a real
Wayland compositor (see `SYSTEM_ARCHITECTURE.md` §3).

## 4. Linux integrations inventory

| Area | Implementation | Mechanism | Status |
|---|---|---|---|
| App discovery | `services/application.dart` | XDG `.desktop` parsing (`xdg_desktop`), dir watching | Works *(code reading)*. Defects: `/usr/share/applications` is scanned and watched twice (it is normally already in `$XDG_DATA_DIRS`); entries are keyed by file path, not desktop-file ID, so a user override in `~/.local/share/applications` shows up **next to** the system entry instead of replacing it; `TryExec` is checked only as an absolute path, with no `$PATH` lookup. |
| App launch | same | `Process.run(exec.split(" "))` | **Broken** for any `Exec` with quoted arguments or field codes other than `%f %u %F %U` (`%i %c %k` are passed literally). Child is not detached; its stdout pipe is held by the shell. |
| Notifications | `services/notifications.dart` | Own `org.freedesktop.Notifications` D-Bus server on the session bus | Mostly works. Spec defects: `replaces_id` gets a new id instead of keeping the old one; `expire_timeout` ignored by the server object; `NotificationAction ==` returns `true` for any non-action object. |
| System tray | `services/tray.dart` | Own `org.kde.StatusNotifierWatcher` + DBusMenu client | Mostly works. Defect: an item is replaced if **either** bus name **or** object path matches. Most apps use path `/StatusNotifierItem`, so the second tray app evicts the first. |
| Battery/lid | `services/power.dart` | UPower over the system bus (`upower` pkg) | Works *(code reading)*. Read-only. |
| Power profiles | `services/dbus/power_profiles.dart` | `net.hadess.PowerProfiles` | Works *(code reading)*. |
| Power actions | `utils/action_manager/action_manager.dart` | `Process.run("poweroff")` / `("reboot")`; **suspend, lock, logout are empty functions** | **Partially broken.** `poweroff` without logind/polkit needs root and fails silently; errors are ignored. |
| Wi-Fi | `services/network_manager.dart` | `nmcli` via synchronous `Process.runSync` on the UI isolate | **Broken / insecure.** UI freezes during scans; column-index parsing of terse output; Wi-Fi password passed in argv (visible to every local user via `/proc/*/cmdline`); after connecting it `curl`s a dahliaOS-owned URL. |
| System info | `utils/data/globals.dart` | `uname`, `whoami` via `Process.runSync` on every getter access | Works but blocks the UI thread on every rebuild; OS name/version hard-coded to `dahliaOS Linux 220222`. |
| Wallpapers | `globals.dart` | GitHub API + Bing over **plain HTTP** | Works online; leaks usage to third parties; HTTP is MITM-able. |
| Localisation of `.desktop` | `services/langpacks.dart` | gettext `.mo` parsing | Works *(code reading)*. |
| Icons | `services/icon.dart` | freedesktop icon-theme lookup | Works *(code reading)*. |
| Volume / brightness / Bluetooth / Wi-Fi toggle / airplane / DND | `quick_settings_overlay.dart` | **Writes a preference only** | **Simulated controls.** Nothing reaches PipeWire, logind/backlight, BlueZ, NetworkManager or rfkill. |
| Display / multi-monitor | — | none | Missing. |
| Keyboard shortcuts | — | none (no `Shortcuts`/`LogicalKeyboardKey` anywhere) | Missing. |
| Lock screen / login | — | none | Missing. |
| Logging | `utils/other/logging.dart` | `dart:developer log` **only when `kDebugMode`** | **Release builds log nothing.** |

## 5. Simulated or dead UI (violates "no fake functionality")

| Location | Control | Behaviour |
|---|---|---|
| Quick settings | Wi-Fi toggle | flips `CustomizationService.enableWifi` only |
| Quick settings | Bluetooth toggle | flips a preference only |
| Quick settings | Airplane mode | flips a preference only |
| Quick settings | Do-not-disturb | no `onPressed` at all |
| Quick settings | Volume slider + mute | preference only |
| Quick settings | Brightness slider + auto | preference only |
| Quick settings | Shortcuts row ("New event", "Alpha build", "dahliaos.io", blank) | no handlers |
| Quick settings | Account page | empty `Scaffold` |
| Account overlay | Sign out, Lock | empty functions |
| Power overlay | Sleep | empty function |
| Settings buttons (QS, account overlay) | open `io.dahlia.settings` | app is not part of this repo; does nothing unless dahliaOS's settings `.desktop` happens to be installed |
| Overview overlay | wallpaper tile, "New desktop" | `onTap: () {}` |
| Taskbar item context menu | "info" entry | `onTap: () {}` |
| Wallpaper picker | tile | `onTap: () {}` |

## 6. Technical debt

1. No committed lock file; ~1,000 vendored files with no provenance record (§1).
2. `dahlia_shared` (now vendored at `packages/dahlia/shared`) owns core types
   (`CustomizationService`, `Constants`, strings). Branding and the settings
   schema change there.
3. `Process.runSync` on the UI isolate (network, globals).
4. Synchronous getters with side effects (`kernel`, `username`).
5. No tests, no integration harness, CI only analyses and builds.
6. ~130 deprecation infos (`withOpacity`, `colorScheme.background`,
   `Matrix4.translate`, `Radio.groupValue`). Harmless today; they will become
   errors on a future Flutter major.
7. Linux runner still uses the Flutter template's `com.example.pangolin_desktop`
   application ID and a GNOME header bar, which is wrong for a shell.
8. `macos/`, `windows/`, `web/` runners exist only for development; they are
   not product targets for an OS.

## 7. Performance observations *(code reading; not profiled)*

* `DateTimeService` wakes the isolate every 200 ms to detect a second
  change: 5 wakeups per second for a seconds-resolution clock.
* `username`/`kernel` spawn a process on each access and are read in
  `build()` methods.
* `QsNetworkPage` runs `nmcli dev wifi` synchronously inside `build()`, so
  each rebuild rescans.
* Acrylic/blur surfaces (`widgets/acrylic`) are expensive on software
  rendering. Not measured.

No baseline performance numbers exist. Targets are proposed in
`IMPLEMENTATION_ROADMAP.md` and must be measured on reference hardware.

## 8. Reusable components (keep)

* Service locator / fallback pattern (`dahlia_shared` `ServiceManager`).
* Shell overlay framework (`services/shell.dart`).
* Notification server and queue UI.
* StatusNotifierItem host + DBusMenu renderer.
* `.desktop` discovery + gettext langpacks + icon-theme resolver.
* UPower + power-profiles integration.
* Taskbar, launcher, search and quick-settings UI (to be rewired to real
  backends).
* `utopia_wm` as an in-shell **surface/overlay manager**. Its rôle changes
  from "window manager" to "layout engine for shell surfaces and, later,
  compositor-provided client textures".
