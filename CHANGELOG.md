# Changelog

All notable changes to Tarsier Desktop. Each milestone entry lists what was
implemented, the files touched, dependencies, tests and known issues, as
required by `docs/IMPLEMENTATION_ROADMAP.md`.

## [Unreleased]

### M3 — Real quick settings (branch `feature/m3-quick-settings`)

**Implemented**
- `lib/core/dbus/bus.dart`: small `Bus`/`BusObject` interface over
  package:dbus (properties, calls with polkit-interactive auth, change
  signals, ObjectManager). Clients are unit-tested against an in-memory fake.
- `lib/core/network/network_manager_client.dart`: NetworkManager D-Bus
  client. It reads radio state, connectivity, the primary connection and
  Wi-Fi networks (deduplicated by SSID, hidden SSIDs dropped). It
  classifies security as open/OWE, WPA/WPA2, WPA3-SAE, Enterprise or WEP.
  Its operations:
  - turn Wi-Fi and WWAN on and off, and scan;
  - connect through a saved profile (`ActivateConnection`) or a new one
    (`AddAndActivateConnection`);
  - wait for activation through signals, with a timeout;
  - delete a profile that it created for an attempt that failed.

  The PSK travels only in the D-Bus settings dictionary. **Fixes S-01**:
  `lib/services/network_manager.dart` (`nmcli` scraping with the password
  in argv) is deleted.
- `lib/core/bluetooth/bluez_client.dart`: BlueZ adapter power and
  paired/connected devices from `GetManagedObjects`, live via ObjectManager
  signals.
- `lib/core/audio/wpctl_audio.dart`: default-sink volume/mute through
  WirePlumber's `wpctl`. The executable is resolved on `$PATH`, its argv is
  fixed, there is no shell, and a nonzero exit is raised as an error.
- `lib/core/display/backlight.dart`: picks the panel backlight from sysfs
  (firmware > platform > raw) and writes it through logind
  `Session.SetBrightness`, so no root and no udev rule is needed. The value
  never goes below 1.
- `lib/core/util/latest_value_writer.dart`: slider writes are serialised
  and intermediate values dropped (no process/D-Bus call per pixel).
- Services `NetworkService`, `BluetoothService`, `AudioService` and
  `BrightnessService`, registered in `main.dart`. Each falls back to an
  "unavailable" implementation when its backend is missing.
- Quick settings rewritten on these services:
  - Toggles exist only for hardware or daemons that are present. Wi-Fi
    honours rfkill hard blocks. Airplane mode is derived from Wi-Fi, WWAN
    and Bluetooth.
  - New Do Not Disturb toggle. Theme now toggles dark mode.
  - Volume (tap the icon to mute) and brightness sliders are hidden when
    there is nothing to control.
  - Values are re-read each time the panel opens. Failures show "Could not
    …" notifications.
  - Removed: the dead shortcuts row ("New event", "Alpha build",
    "dahliaos.io", blank), the slider chevrons with no function, and the
    fake auto-brightness toggle.
- Wi-Fi page: network list with strength and lock icons, password dialog
  with WPA rules (8–63 ASCII or 64 hex), progress and a result message.
  Enterprise and WEP networks are shown but not offered.
- Taskbar shows real network (Ethernet / Wi-Fi strength / searching / off),
  Bluetooth and DND icons. It used to show a fixed Ethernet icon and
  preference-driven Wi-Fi/BT icons.
- Notifications:
  - The `urgency` hint is parsed. Critical notifications do not expire and
    still pop up under DND.
  - DND suppresses pop-ups but keeps the history.
  - At most 50 notifications per app and 200 in total; the oldest are
    closed as *expired* (**fixes S-08**).
- Bing wallpaper over HTTPS (**fixes S-05**). Removed bogus CORS
  *request* headers.

**Files created:** `lib/core/dbus/bus.dart`,
`lib/core/network/network_manager_client.dart`,
`lib/core/bluetooth/bluez_client.dart`, `lib/core/audio/wpctl_audio.dart`,
`lib/core/display/backlight.dart`, `lib/core/util/latest_value_writer.dart`,
`lib/services/network.dart`, `lib/services/bluetooth.dart`,
`lib/services/audio.dart`, `lib/services/brightness.dart`,
`lib/widgets/status/system_status.dart`,
`lib/components/overlays/quick_settings/widgets/qs_system_controls.dart`,
`test/core/fakes/fake_bus.dart`, `test/core/fakes/fake_logind.dart`,
`test/core/network/network_manager_client_test.dart`,
`test/core/bluetooth/bluez_client_test.dart`,
`test/core/audio/wpctl_audio_test.dart`,
`test/core/display/backlight_test.dart`,
`test/core/util/latest_value_writer_test.dart`,
`test/services/m3_shell_state_test.dart`.
**Files modified:** `lib/main.dart`, `lib/services/notifications.dart`,
`lib/core/session/session_controller.dart` (`callOwnSession`),
`lib/utils/action_manager/action_manager.dart` (`reportFailure` public),
`lib/utils/data/globals.dart`,
`lib/components/overlays/quick_settings/quick_settings_overlay.dart`,
`lib/components/overlays/quick_settings/pages/qs_network_page.dart`,
`lib/components/overlays/quick_settings/widgets/qs_slider.dart`,
`lib/components/overlays/notifications/queue.dart`,
`lib/components/taskbar/quick_settings.dart`,
`test/core/session/session_controller_test.dart`, docs.
**Files removed:** `lib/services/network_manager.dart`,
`lib/components/overlays/quick_settings/widgets/qs_shortcut_button.dart`.
**Dependencies introduced:** none (uses the vendored `dbus`). Runtime:
NetworkManager ≥ 1.2, BlueZ 5, WirePlumber (`wpctl`), systemd-logind ≥ 243
(`SetBrightness`). Each is optional: a missing backend just hides its tile.

**Tests performed (Windows 11, Flutter 3.47.5):** `flutter test`: 93
tests, all pass (47 new). The new tests cover:
- NM: security classification, AP merging, password rules, the settings
  dict, `read()`, and connect for new, failed, timed-out and saved profiles
  (the PSK is checked to travel only in the D-Bus args).
- BlueZ: object parsing and the power write.
- wpctl: output parsing and the exact argv.
- Backlight: selection, value clamping and the logind call.
- The latest-value writer.
- Notification caps, urgency and DND.
- Airplane-mode derivation and status icons/text.

`flutter analyze lib test`: 0 errors, no new warnings.
`flutter build web --release`: passes.

**Not tested — needs Linux:**
- Every real D-Bus interaction: NM, BlueZ and logind `SetBrightness`.
- polkit prompts for Wi-Fi/BT toggles.
- `wpctl` on a real PipeWire session.
- The password dialog and snackbar inside the overlay.
- The visual layout of the six-tile grid.

**Known issues**
- Volume has no change subscription: changes made elsewhere show up the
  next time the panel opens.
- New strings ("Not connected", Wi-Fi page texts) are English-only, not
  yet in the yatl locale files.
- The DND state is not persisted across shell restarts.
- Hidden SSIDs, Enterprise (802.1X) and VPN need the Settings app (M5).
- Wallpaper sources still need an explicit opt-in setting (S-06, M5).
- `CustomizationService.enableWifi/enableBluetooth/enableAirplaneMode/`
  `volume/brightness` preferences are now unused by the shell. They stay in
  the shared schema for compatibility.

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
- Wi-Fi PSK is still passed in argv (S-01). Fixed in M3.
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
