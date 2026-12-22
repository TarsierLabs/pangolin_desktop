# Changelog

All notable changes to Tarsier Desktop. Each milestone entry lists what was
implemented, the files touched, dependencies, tests and known issues, as
required by `docs/IMPLEMENTATION_ROADMAP.md`.

## [Unreleased]

### M2 — Tarsier Core foundation (branch `feature/m2-tarsier-core`)

**Implemented**
- `lib/core/process/`: `ProcessRunner` (never uses a shell; injectable for
  tests) and an `execvp`-style `findExecutable`.
- `lib/core/launcher/desktop_exec.dart`: Desktop Entry Spec 1.5 `Exec`
  parsing. Applies string escapes, then quoting/escapes, field codes
  `%f %F %u %U %i %c %k %%`, removal of deprecated codes, and rejection of
  unknown or misplaced codes.
- `lib/core/launcher/app_launcher.dart`: resolves the program on `$PATH`,
  wraps `Terminal=true` apps, and starts each app detached in its own
  `systemd-run --user --scope` unit (`app.slice`) when a user manager runs.
  Failures raise `LaunchException`, which the shell shows as a notification.
  Replaces `Exec.split(" ")`, which broke quoted arguments (S-03).
- `lib/core/session/session_controller.dart` + `lib/services/session.dart`:
  systemd-logind client (`PowerOff`, `Reboot`, `Suspend`, `Hibernate`,
  `Session.Terminate`, `Session.Lock`) with polkit-interactive
  authorisation and `Can*` capability queries. Falls back to "unavailable"
  where logind is absent.
- Power overlay shows only the actions logind allows, adds Hibernate where
  supported, and says so when none are available. Sleep and Sign out
  were empty functions before. Power off and Restart used to run the
  `poweroff`/`reboot` binaries and ignore errors (S-04).
- Failures to power off, sign out or launch now show a notification with the
  reason (e.g. "You are not allowed to do this.").
- Settings buttons (quick settings, launcher, account menu) are shown only
  when a settings app is installed. The launcher's dead "edit" button was
  removed; its "exit" button now opens the account menu.
- `TryExec` is resolved on `$PATH` (it used to work only with absolute
  paths). `/usr/share/applications` is no longer scanned twice.
- Notifications: `replaces_id` keeps the original id (spec), the
  notification queue restarts the expiry timer on replace, and the overlay no
  longer drops a same-id replacement. `NotificationAction ==` no longer
  returns true for any non-action object (S-11).
- Tray: items are matched on bus name **and** path. Before, a second app
  using `/StatusNotifierItem` evicted the first (S-09).
- Wi-Fi connect: removed the post-connect request to
  `packages.dahliaos.io` (S-02); reports `nmcli`'s own result; no longer
  blocks the UI isolate.
- Release builds log INFO+ to stdout (S-07). Debug behaviour unchanged.
- Clock wakes once per second, aligned to the boundary, instead of 5×/s.

**Files created:** `lib/core/process/process_runner.dart`,
`lib/core/launcher/desktop_exec.dart`, `lib/core/launcher/app_launcher.dart`,
`lib/core/session/session_controller.dart`, `lib/services/session.dart`,
`test/core/launcher/desktop_exec_test.dart`,
`test/core/launcher/app_launcher_test.dart`,
`test/core/session/session_controller_test.dart`,
`test/services/shell_services_test.dart`.
**Files modified:** `lib/main.dart`, `lib/services/application.dart`,
`lib/services/notifications.dart`, `lib/services/tray.dart`,
`lib/services/date_time.dart`, `lib/services/network_manager.dart`,
`lib/utils/action_manager/action_manager.dart`,
`lib/utils/other/logging.dart`, `lib/components/overlays/power_overlay.dart`,
`lib/components/overlays/account_overlay.dart`,
`lib/components/overlays/launcher/compact_launcher_overlay.dart`,
`lib/components/overlays/quick_settings/quick_settings_overlay.dart`,
`lib/components/overlays/notifications/overlay.dart`,
`lib/components/overlays/notifications/queue.dart`, `.gitignore` (Flutter
tool removed an obsolete web entry).
**Dependencies introduced:** none.

**Tests performed (Windows 11, Flutter 3.47.5):** `flutter test`: 46 tests,
all pass (Exec parsing, launcher command building with a fake process
runner, logind calls with a fake transport, notification ids, action
equality, tray matching, log formatting, clock alignment).
`flutter analyze lib test`: 0 errors, no new warnings.
`flutter build web --release`: passes.

**Not tested — needs a Linux machine:** real logind calls and polkit
prompts; `systemd-run --scope` launches; tray behaviour with several real
SNI apps; `nmcli` connect path. Roadmap exit criterion: verify each on a
Debian 13 VM with `busctl monitor org.freedesktop.login1` and `journalctl`.

**Known issues**
- Lock is hidden until the M4 lock screen exists. `SessionController.lock()`
  exists but nothing would lock the screen today.
- Wi-Fi PSK is still passed in argv (S-01). Fixed by the NetworkManager
  D-Bus client in M3.
- `DBusActivatable=true` entries are launched through `Exec`, not D-Bus
  activation.
- Desktop entries are still keyed by file path, so a user override in
  `~/.local/share/applications` appears next to the system entry instead of
  replacing it.
- The Settings app (`io.dahlia.settings`) is not part of this repository
  (M5).

### M1 — Build hygiene & test harness (branch `feature/m1-build-hygiene`)

**Implemented**
- `pubspec.lock` is now committed (it used to be git-ignored), so builds are
  reproducible. Lock files inside vendored `packages/` stay ignored.
- `/test` is no longer git-ignored. Tests could never be committed before.
- `analysis_options.yaml` excludes `packages/**` (3,593 false errors from
  vendored examples analysed outside their own package) and platform/build
  directories.
- `flutter_test` dev dependency; first widget test.
- `make test` and `make lint` (`flutter analyze lib test`). `make clean` no
  longer deletes the lock file.
- CI (`.github/workflows/dart.yml`): analyze → test → `flutter build linux`
  on `main` and `feature/**`.

**Files modified:** `.gitignore`, `analysis_options.yaml`, `pubspec.yaml`,
`Makefile`, `.github/workflows/dart.yml`.
**Files created:** `pubspec.lock`, `CHANGELOG.md`,
`test/widgets/power_account_button_test.dart`.
**Dependencies introduced:** `flutter_test` (Flutter SDK).

**Tests performed (Windows 11, Flutter 3.47.5):** `flutter analyze lib test`
(0 errors), `flutter test` (all pass), `flutter build web --release` (passes).
**Not performed:** `flutter build linux` (needs a Linux host; CI runs it).

**Known issues**
- `packages/VENDORED.md` (origin/commit/licence of each vendored package) is
  still to do.
- ~130 deprecation infos in `lib/` remain.

### Phase 1 — Audit & architecture (branch `feature/initial`)

- Added `docs/ARCHITECTURE_AUDIT.md`, `FEATURE_GAP_ANALYSIS.md`,
  `SYSTEM_ARCHITECTURE.md`, `IMPLEMENTATION_ROADMAP.md`, `SECURITY_AUDIT.md`.
