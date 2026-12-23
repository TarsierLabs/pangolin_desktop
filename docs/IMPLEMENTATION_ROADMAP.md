# Tarsier Desktop — Implementation Roadmap

Each milestone must leave the tree building (`flutter analyze lib` clean,
`flutter test` green, `flutter build linux` green in CI). It is reported in
`CHANGELOG.md` with files, dependencies, tests run and known issues. A
milestone is **Done** only when its exit criteria have been verified on the
stated environment. "Verified on Windows" is not "verified on Linux".

Legend: ✅ done · 🔄 in progress · ⏳ planned.

## Phase 1 — Audit & architecture ✅

* `docs/ARCHITECTURE_AUDIT.md`, `FEATURE_GAP_ANALYSIS.md`,
  `SYSTEM_ARCHITECTURE.md`, `SECURITY_AUDIT.md`, this file.

## M1 — Build hygiene & test harness ✅ (Linux CI run pending)

* Exclude `packages/**` from root analysis.
* Stop ignoring `/test` and `pubspec.lock`. Commit the lock file.
* `test/` with the first unit tests, plus a `make test` target.
* CI: run `flutter test` and `flutter analyze lib` on every PR.
* `CHANGELOG.md`.
* Follow-up: `packages/VENDORED.md` (origin, commit, licence per package).

Exit: CI green on `ubuntu-latest`.

## M2 — Tarsier Core foundation 🔄 (code + unit tests done; Linux VM verification pending)

* `lib/core/process/`: injectable `ProcessRunner`. No shell, ever.
* `lib/core/launcher/`: XDG `Exec` parser (quoting, escapes, all field
  codes) and a detached launcher that prefers `systemd-run --user --scope`
  (each app gets its own cgroup, so it survives a shell restart and its
  resources are visible to the Task Manager).
* `lib/core/session/`: logind client covering power off, reboot, suspend,
  hibernate (when `CanHibernate` says yes), lock and log out. Capability
  queries drive which buttons are shown, so no dead buttons.
* Fix the notification `replaces_id` and action-equality bugs, tray
  eviction (S-09), the third-party connectivity beacon (S-02) and
  release-mode logging (S-07).

Exit: unit tests green. **Linux verification:** each power action on a
Debian 13 VM, observed in `journalctl` and `busctl monitor org.freedesktop.login1`.

## M3 — Make quick settings real 🔄 (code + unit tests done; Linux VM verification pending)

NetworkManager (Wi-Fi list, connect with secrets over D-Bus, connectivity),
PipeWire volume/mute, BlueZ power and device list, brightness via logind,
DND (suppress popups, keep history), HTTPS-only opt-in wallpapers,
notification caps. Remove or disable every control that still has no backend.

Done: all of the above except the wallpaper opt-in setting (needs the
Settings app, M5). Exit: on a Debian 13 VM/laptop, check each tile against
`busctl monitor org.freedesktop.NetworkManager`, `busctl monitor org.bluez`,
`wpctl status` and `/sys/class/backlight/*/brightness`; connect to a
WPA2 and a WPA3 network and confirm with `ps -ef` that no PSK appears in
any process's argv.

## M4 — Compositor integration 🔄 (largest architectural change)

Split into sub-milestones, each on its own branch:

* **M4.1 — Session & layer-shell** 🔄 (code + unit tests done; Linux
  verification pending) — items 1, 2 and 4 below, plus the
  `io.tarsier.Shell` D-Bus interface, `tarsierctl` and swaybg wallpaper sync.
* **M4.2 — Real windows** 🔄 (code + unit tests done; Linux verification
  pending) — item 3.
* **M4.3 — Lock, idle, outputs** 🔄 (code + unit tests done; Linux
  verification pending) — item 5 and the first part of item 6.
* **M4.4 — One panel per output** 🔄 (code + unit tests done; Linux
  verification pending) — the rest of item 6, except display settings.

1. `system/labwc/` (rc.xml, menu, autostart/shutdown, environment) and the
   Tarsier labwc theme. ✅ code
2. GTK runner on gtk-layer-shell: one transparent top-layer surface with a
   dynamic input region, plus an exclusive-zone reserver (see
   SYSTEM_ARCHITECTURE §3). ✅ code
3. Native foreign-toplevel client (`linux/toplevels.cc`) and
   `WindowListService`. The taskbar, overview and Show Desktop get real
   windows; Alt+Tab is labwc's own switcher. ✅ code
4. `tarsier-session.target` + `tarsier-shell.service` (restart on failure)
   + `tarsier-wallpaper.service`, session entry, `make install-session`.
   ✅ code
5. Lock screen on `ext-session-lock-v1` (swaylock in its own scope,
   triggered only through logind). Idle via `ext-idle-notify-v1`
   (swayidle: lock, screens off, lock before sleep). ✅ code
6. Multi-monitor:
   - the shell lives on one chosen output (`TARSIER_OUTPUT`, else the
     primary or first one) and moves when that output is unplugged ✅ code;
   - one panel per output (M4.4): extra Flutter views
     (`fl_view_new_for_engine`) in their own layer surfaces; the app runs
     with `runWidget` + `ViewCollection`; each taskbar shows its output's
     windows ✅ code;
   - display settings via `wlr-output-management` → **M5** Settings ›
     Display.

M4.1 exit, on Debian 13 with labwc ≥ 0.8:
* The session starts from the display manager.
* The taskbar reserves space and maximised windows stop above it.
* Clicks on the desktop area reach the windows below.
* Opening the launcher with Super grabs the keyboard; Esc or a click
  outside releases it.
* `systemctl --user kill tarsier-shell` restarts the shell while the apps
  keep running.
* Picking a wallpaper updates swaybg.

M4.2 exit, same setup:
* Opening foot, Firefox and a Files window shows them on the taskbar under
  their pinned or matched app, with the running and focused indicators
  right.
* A click on a focused single window minimizes it; a second click restores
  it. With two windows of one app, clicks alternate between them.
* "Close window", "Maximize" and the window list in the context menu act on
  the right window.
* The overview lists every window; a click focuses one; × closes it.
* Show Desktop minimizes everything and restores the same windows.
* `systemctl --user restart tarsier-shell` rebuilds the list from the
  compositor with no ghost entries.

M4.3 exit, same setup:
* Super+L, the account menu's Lock button and `loginctl lock-session`
  lock the screen. Only the password unlocks it.
* `systemctl --user restart tarsier-shell tarsier-idle` while locked
  leaves the screen locked.
* After `lock_after` seconds idle the session locks. Screens go off at
  `screen_off_after` and come back on input. A playing video in Firefox
  keeps the screen on.
* `systemctl suspend` locks before sleeping.
* The Lock button is hidden while tarsier-idle is stopped.
* Unplugging the shell's monitor moves the taskbar to the other one, and
  the shell keeps running.

M4.4 exit, same setup, two monitors:
* Each monitor has a taskbar. Maximised windows stop above it on both.
* A window moved to the other monitor moves to that monitor's taskbar.
* Clicks on a secondary taskbar act on that monitor's windows. Its context
  menu opens and closes. Clicks elsewhere on that monitor reach the apps.
* Opening the launcher on the primary panel and clicking the secondary
  taskbar closes the launcher.
* Unplugging and replugging either monitor leaves one taskbar per monitor.
  The shell keeps running and nothing is listed twice.
* `TARSIER_MULTI_PANEL=0` gives one taskbar.

Migration: `utopia_wm` stays in use for overlays. The window-related UI is
switched over component by component behind a `TARSIER_BACKEND=labwc|inprocess`
flag, so development on non-Linux hosts keeps working.

## M5 — Tarsier Settings & core apps 🟡

Settings first (Appearance, Display, Network, Bluetooth, Sound, Power,
Users, Date & Time, System, Privacy). Then Files, Terminal, Task Manager /
System Monitor, Text Editor. Evaluate dahliaOS's existing apps for reuse
before writing new ones.

* **M5.1 — Settings app 🟡 (implemented, needs VM verification).**
  * A separate process from the shell bundle (`--settings`, app id
    `io.tarsier.Settings`).
  * Pages: Network, Bluetooth, Sound, Display (brightness), Appearance,
    Power & Lock, Date & Time, About.
  * Shell-owned appearance changes through the typed `DarkMode` and
    `AccentColor` properties of `io.tarsier.Shell`.
  * A polkit agent runs in the session.
* **M5.2 — more Settings 🟡 (implemented, needs VM verification).**
  * Display: resolution, scale, rotation and order via `wlr-randr`
    (`wlr-output-management`), a 15-second confirmation, and a layout
    saved and applied at login (`tarsier-outputs`).
  * Users: accountsservice (name, password as a SHA-512 crypt hash,
    account type, add, delete).
  * Privacy: online wallpapers are opt-in (S-06); the picker shows bundled
    and system wallpapers only, until allowed.
  * Default apps: `mimeapps.list` for the web browser, email, files, text,
    PDF, images, music and video.
* **M5.3 — input, pairing, Wi-Fi 🟡 (implemented, needs VM verification).**
  * Keyboard & Mouse: layout and variant, Caps Lock, Compose, repeat;
    touchpad and mouse. Applied by `tarsier-labwc-config`, which builds a
    per-session labwc directory from the system one plus the validated
    `input.conf`.
  * Bluetooth pairing: Settings is BlueZ's `Agent1` while the Bluetooth
    page is open.
  * Wi-Fi Enterprise (PEAP/TTLS, server domain required) and hidden
    networks.
  * The display layout is re-applied when monitors are plugged in or out.
* **M5.4 — System Monitor 🟡 (implemented, needs VM verification).**
  * A separate process from the same bundle (`--system-monitor`, app id
    `io.tarsier.SystemMonitor`, Ctrl+Shift+Esc).
  * Processes, CPU/memory/network, file systems, from `/proc` and `df`.
  * Only your own processes can be signalled.
  * Terminal: `foot` is packaged as `x-terminal-emulator` instead of a
    Flutter terminal.
* **M5.5 — Files 🟡 (implemented, needs VM verification).**
  * A separate process from the same bundle (`--files [PATH]`, app id
    `io.tarsier.Files`, a window per launch, Super+E).
  * Places, volumes, list and grid views, copy/move/rename/new folder,
    trash with restore, Open With, Open in Terminal.
  * `gio` opens, launches, detects types and trashes; file operations are
    in Dart and never follow symlinks.
* **M5.6 — Text Editor 🟡 (implemented, needs VM verification).**
  * A separate process from the same bundle (`--text-editor [FILE...]`,
    app id `io.tarsier.TextEditor`, a window per launch, files as tabs).
  * Keeps each file's encoding and line endings; atomic saves that keep
    permissions; refuses to overwrite a file changed by another program
    without asking.
  * Find and replace (case, whole words, regular expressions), go to line.
  * A native window channel lets every bundled app set its title, and the
    editor ask before the window closes with unsaved changes.

M5.6 exit checks, on Debian 13 + labwc:
* Double-clicking a `.txt` in Files (with Text Editor as the default in
  Settings › Default Apps) opens it in a tab.
* Closing the window with an edited file asks first; Cancel keeps it open.
* Saving a `chmod 750` script keeps it executable; `ls -li` shows a new
  inode (atomic save), and a symlink to it stays a symlink.
* Editing a file in another program while it is open: an unedited tab
  reloads when the window is focused; an edited one shows the conflict
  banner, and Save asks before overwriting.
* A Latin-1 file opens, shows ISO-8859-1, and saves back unchanged
  (`cmp`).
M5.5 exit checks, on Debian 13 + labwc:
* Super+E opens Files at home; `tarsier-files /etc` opens a second window
  at `/etc`.
* Double-clicking a text file opens it in the default editor; Open With
  lists the other installed editors.
* Copying a large folder shows progress; Cancel stops it.
* A file on a USB stick goes to the stick's `.Trash-<uid>`; one from home
  appears in Trash and Restore puts it back.
* Choosing Files for folders in Settings › Default Apps makes
  `gio open ~/Documents` open Files.
* Ctrl+Shift+Esc and the launcher open one System Monitor window; a second
  launch raises it.
* `yes > /dev/null &` shows about 100 % of one CPU (100 / number of CPUs
  in total). Ending it from the Processes tab stops it.
* A root process (e.g. `sshd`) is listed under "All users" and cannot be
  ended.
* Copying a large file shows network or disk changes. File Systems lists
  `/` with the same numbers as `df -h`.

M5.3 exit checks, on Debian 13 + labwc:
* Changing the repeat rate or tap-to-click takes effect without logging
  out. A new layout works in a text field (or at the next login, if labwc
  does not reload `XKB_DEFAULT_*`).
* With `~/.config/tarsier/labwc/rc.xml` present, the page says its settings
  have no effect, and labwc uses that directory.
* Pairing works for each method:
  * a phone (numeric comparison);
  * a keyboard (passkey shown on screen);
  * headphones (just works).

  Each then connects. Cancelling on the device closes the prompt.
* `busctl call` on the agent's path from another process gets
  `AccessDenied`.
* An eduroam-style PEAP network connects with the right domain. A wrong
  domain fails and leaves no saved profile (`nmcli c`).
* A hidden network connects, and `nmcli -f 802-11-wireless.hidden c show
  <ssid>` says `yes`.
* With a saved two-monitor layout, unplugging and replugging the external
  monitor restores it.

M5.2 exit checks, on Debian 13 + labwc:
* Changing resolution or scale applies at once. Not confirming reverts
  after 15 s; a confirmed layout survives logout.
* With two monitors, Move left/right swaps them and the pointer crosses
  where they meet.
* Renaming yourself updates `getent passwd`.
* Changing your password works at the lock screen and at the next login.
* Adding a standard user, then logging in as them, works. Deleting them
  with "also delete files" removes their home folder.
* With online wallpapers off, opening the picker makes no network
  requests (check with `ss -tp` or a proxy). Turning them on in Settings
  shows the online list in the open picker.
* After choosing a browser in Default Apps, `xdg-open https://example.org`
  opens it; `xdg-mime query default x-scheme-handler/https` agrees.

M5.1 exit checks, on Debian 13 + labwc with a polkit agent installed:
* Super+I, the desktop menu and the Settings buttons open one window; a
  second launch raises it.
* Turning Wi-Fi, Bluetooth and airplane mode on and off is reflected in
  quick settings and the taskbar.
* Connecting to a WPA2 network works; a wrong password gives the
  check-password message.
* Volume, mute and brightness move the quick-settings sliders.
* Dark mode and accent change the shell at once. Changing them in quick
  settings updates the open Settings window.
* An idle timeout of 1 minute locks after 1 minute.
* Changing the time zone prompts for a password and updates `timedatectl`.
  Turning NTP off allows setting the time.
* Renaming the device updates `hostnamectl`.
* About shows the values `/etc/os-release`, `uname -r` and `lscpu`
  report.
* Without a polkit agent, protected changes fail with "no authentication
  agent".
## M6 — Software, updates, security services 🟡 (implemented, needs VM verification)

PackageKit + Flatpak Software Center, System Updater, firewalld UI,
`tarsier-helper` (polkit) for the few operations without a stock daemon.

**Decision (M6.1): no `tarsier-helper`.** Every operation so far has a stock
daemon that authorizes callers with polkit: PackageKit (packages,
offline updates), firewalld (zones, services, panic mode), systemd (the
firewalld unit), logind (restart), accountsservice and timedated (M5).
A root helper would only add attack surface. It stays out until an
operation without such a daemon is needed.

* **M6.1 — Updates & Firewall 🟡 (implemented, needs VM verification).**
  * Settings › Updates: PackageKit transactions (refresh, list, details,
    install now, or download and install on restart with
    `pk-offline-update`), progress, cancel, restart through logind.
  * Settings › Firewall: firewalld on/off (systemd unit), zone for new
    connections, active zones, allowed services (permanent + runtime),
    panic mode.
* **M6.2 — Software 🟡 (implemented, needs VM verification).** One search
  over Debian packages (PackageKit) and Flatpak apps; details; Debian
  install/remove simulated and confirmed first, removal of packages the
  system needs refused; Flatpak per-user installs, Update All, Add Flathub;
  progress and cancel.
* **M6.3 — Update notifications 🟡 (implemented, needs VM verification).**
  The shell checks PackageKit 5 minutes after login, every 6 hours and on
  `UpdatesChanged` (a non-interactive refresh at most daily). It tells the
  user once per set of updates, and View Updates opens Settings › Updates,
  also in an open Settings window (a unique app's second launch now hands
  over its arguments).

M6.1 exit checks, on Debian 13 + labwc:
* With `packagekit` installed, Settings › Updates lists the same updates as
  `apt list --upgradable` (after `pkcon refresh`). "Check for Updates"
  shows progress; Cancel stops it.
* "Restart & Install" asks for the password, downloads, restarts, installs
  in `system-update.target` and comes back to the login screen;
  `apt list --upgradable` is then empty.
* Without `packagekit`, the page says how to install it.
* With `firewalld`, turning the firewall off and on asks for the password
  and `systemctl is-enabled firewalld` follows. Blocking `ssh` makes
  `ssh` from another machine fail; allowing it again works, also after
  `firewall-cmd --reload`.
* Panic mode stops all traffic (`ping` fails) until it is turned off.

M6.2 exit checks, on Debian 13 + labwc:
* Searching `gimp` lists the Debian package and, after Add Flathub, the
  Flatpak app. Installing the Debian package shows the plan, asks for the
  password and `dpkg -l gimp` shows it installed; removing it works.
* Removing `bash` or `systemd` from search is impossible (button disabled),
  and a removal whose plan includes `systemd` is refused.
* Installing a Flathub app needs no password and it starts from the
  launcher; Update All and Remove work; Cancel stops a download.

M6.3 exit checks, on Debian 13 + labwc:
* With updates pending, a notice appears about 5 minutes after login,
  without a password prompt, and not again at the next login.
  View Updates opens Settings on Updates, also when Settings is already
  open on another page.
* After the updates are installed, the next new update causes a notice.
## M7 — Distribution 🟡 (implemented, needs CI and VM verification)

live-build config (Debian 13), Plymouth theme, greetd + Flutter greeter,
Calamares branding, BIOS + UEFI + Secure Boot (shim), live/rescue ISO,
APT repository and release signing, versioning scheme `YYYY.MM`.

* **M7.1 — Debian package and versioning 🟡 (implemented, needs CI and VM
  verification).** `debian/` builds `tarsier-desktop` (amd64, arm64)
  from the same `make install-session` as development installs. Runtime
  dependencies are declared (`shlibs` from the bundle, labwc and the
  session tools, a polkit agent). The `YYYY.MM` scheme is in
  `docs/RELEASING.md` and checked by `tool/tarsier-version`. CI builds the
  package in a Debian 13 container, runs lintian, installs it and removes
  it. Settings › About lists the open-source licences; `NOTICE` credits
  the dahliaOS authors.
* **M7.2 — Live ISO 🟡 (implemented, needs CI and VM verification).**
  `distro/live` (live-build, Debian 13, amd64) with the M7.1 packages:
  BIOS (isolinux) and UEFI boot through Debian's signed shim and GRUB
  (Secure Boot), the Tarsier Plymouth theme (`plymouth-theme-tarsier`),
  and greetd with the **Tarsier greeter**. The greeter is a Flutter login
  screen (`--greeter`) that speaks greetd's IPC and runs in cage as
  `_greetd`. `distro/build-iso` builds the image; the "Live ISO" CI
  workflow builds it and checks its boot files and contents.
* **M7.3 — Installer and APT repository 🟡 (implemented, needs CI and VM
  verification).** Calamares in the live ISO with Tarsier branding
  (**Install Tarsier**): erase/alongside/manual partitioning, optional
  LUKS, the first user as administrator. It copies the image, removes the
  live packages, installs GRUB for BIOS or UEFI with Debian's signed shim
  (Secure Boot), and sets the login screen without automatic login. It
  works offline. The signed APT repository (`distro/publish-repo`,
  reprepro, `Signed-By` sources) serves `tarsier-desktop` updates. Release
  checksums are signed offline (`distro/sign-release`), and the tag is
  signed and checked against the changelog. The Release workflow drafts
  the GitHub release. The system keyboard layout from the installer
  reaches the session and the login screen.

M7.1 exit checks:
* CI's Debian 13 job builds the package; lintian reports no errors; the
  package installs with `apt install ./tarsier-desktop_*.deb` using only
  its Depends, the shell has no missing libraries, and removing it leaves
  no files.
* On a Debian 13 VM, installing the package and logging in to **Tarsier**
  from the display manager starts the same session as `make
  install-session`.

M7.2 exit checks:
* CI's "Live ISO" workflow builds the ISO; `bootx64.efi` is shim signed by
  Microsoft's UEFI CA, and the image has the shell, greeter, theme and
  greetd enabled.
* The ISO boots in VirtualBox (BIOS and EFI) and in QEMU/OVMF with Secure
  Boot on; the Tarsier splash shows; the live user reaches the Tarsier
  desktop without a password.
* After logging out, the greeter shows the live user. A wrong password
  says so and asks again; `live` logs in. Picking another installed
  Wayland session starts it. Restart and Shut Down work.
* On an installed Debian 13 with `/usr/share/tarsier/greetd/config.toml`
  copied to `/etc/greetd/`, the greeter lists the accounts and logs them
  in.

M7.3 exit checks:
* CI: the throw-away-key repository is accepted by APT, offers
  `tarsier-desktop`, and is refused once its index is changed; signed
  checksums verify; the ISO contains the installer, its configuration
  (valid YAML, version filled in) and both GRUB packages.
* With the network off, **Install Tarsier** installs to an empty disk in
  VirtualBox: once with BIOS, once with EFI. The EFI install is repeated
  in QEMU/OVMF with Secure Boot on, and once more with encryption. Each
  installed system boots with the splash to the login screen (no automatic
  login), and the user logs in with the chosen keyboard layout.
  `dpkg -l live-boot calamares` shows them removed, and `dpkg -l grub-pc`
  or `grub-efi-amd64` shows one installed. `sudo apt install --reinstall
  linux-image-amd64` keeps the system bootable.
* A system with the repository configured gets a newer `tarsier-desktop`
  through Settings › Updates.
* Pushing a test tag that does not match the changelog fails the Release
  workflow; a matching one creates a draft release.

## M8 — Production hardening ⏳

* **M8.1 — Security hardening and robustness** (branch
  `feature/m8.1-hardening`):
  * validate D-Bus images from session-bus peers (S-26);
  * seeded fuzz tests for every parser of untrusted input and for the
    shell's bus object;
  * log uncaught errors in release builds;
  * review the vendored packages: `packages/VENDORED.md`, plus
    `tool/audit-vendored` in CI (S-10).
* **M8.2 — Accessibility** (branch `feature/m8.2-accessibility`; see
  docs/ACCESSIBILITY.md):
  * text size, high contrast, reduced motion and screen reader in Settings
    › Accessibility, stored in the standard GSettings keys;
  * a contrast-checked theme for the shell, greeter and apps (WCAG AA, AAA
    in high contrast);
  * reduced motion in every shell animation;
  * labels, roles and keyboard focus on the taskbar and icon-only controls;
  * Orca through `tarsier-screen-reader.service` and Super+Alt+S;
  * the GTK portal for Settings, so other apps follow the same choices;
  * the greeter follows the system defaults (no toggles on the login
    screen yet).
* **M8.3 — Performance, hardware and release documentation:**
  * measure the budgets below on reference hardware and fix regressions;
  * a hardware matrix: Intel, AMD and NVIDIA GPUs, common Wi-Fi chipsets,
    and laptops for suspend, lid and backlight;
  * user and administrator guides;
  * the first stable release (`2027.01`).

M8.1 exit checks:
* CI: `tool/audit-vendored` passes, and the full test suite (including
  `test/fuzz/`) passes. `TARSIER_FUZZ_ITERATIONS=20000 flutter test
  test/fuzz` also passes.
* On the VM, `notify-send` with an `image-data` hint whose width, height
  and data length do not match shows the notification with the app's icon,
  and the shell keeps running.
* `journalctl --user -u tarsier-shell` shows a SEVERE `[Unhandled]` line
  after an error is forced in a debug build.
* With `DBUS_SESSION_BUS_ADDRESS` unset, Settings still reaches the shell
  through `$XDG_RUNTIME_DIR/bus`.

M8.2 exit checks:
* CI: the full test suite passes, including the contrast matrix and
  Flutter's text-contrast and labelled-tap-target guidelines on Settings ›
  Accessibility and the greeter.
* On the VM, Super+Alt+S starts Orca, which reads the taskbar buttons by
  name while Tab moves between them; Super+Alt+S again stops it.
* 200 % text and high contrast, set in Settings, apply at once to the shell,
  Settings and a GTK app.
* `busctl --user call org.freedesktop.portal.Desktop
  /org/freedesktop/portal/desktop org.freedesktop.portal.Settings ReadOne
  ss org.gnome.desktop.interface text-scaling-factor` returns the value
  from Settings.

## Performance targets (to be measured in M4 on reference hardware)

Proposed starting budgets: shell cold start < 2 s on a 4-core / 8 GB / SSD
machine; idle shell CPU < 1 % with no animation; shell RSS < 250 MB;
panel/dock interaction at 60 fps with software rendering disabled. They will
be revised once baselines exist.

## Branding

Rebranding (`pangolin` → `tarsier` package name, application ID
`io.tarsier.Shell`, OS strings, logo, wallpapers) is spread across M2–M7.
It lands in visible pieces as each touched area is rewritten. A single
mass rename would conflict with every open change. Upstream Apache-2.0
copyright headers are kept on every file derived from Pangolin, and a
`NOTICE` file credits the dahliaOS authors.

**Visual identity (branch `feature/branding-green`).** Done:
* the logo, the `tarsier` icon theme and four wallpapers (one of them the
  Chocolate Hills of Bohol);
* a green palette for the default accent, greeter, boot splash, installer,
  lock screen and window decorations;
* the welcome screen and the web demo;
* the dahliaOS logos and wallpapers are removed.

The images are generated by `tool/branding/render_branding_test.dart`; see
`docs/BRANDING.md`.

Still to do:
* the `pangolin` Dart package and binary names;
* the dahliaOS online wallpaper source;
* upstream locale strings that name dahliaOS.

Exit checks on the VM:
* a new account gets the canopy wallpaper and the green accent;
* the greeter, boot splash and installer show the logo on forest green;
* `gtk-update-icon-cache` finds `tarsier` in hicolor.
