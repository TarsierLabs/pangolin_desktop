# Tarsier Desktop — Feature Gap Analysis

Legend:
**✅ Implemented** · **🟡 Partial** · **❌ Missing** · **💥 Broken** ·
**🏗 Needs architectural change**.

"Implemented" means the code path reaches a real system API. A status marked
*(cr)* is from code reading only and has **not** been run on Linux. See
`ARCHITECTURE_AUDIT.md` for the evidence behind each row.

## 1. Desktop shell

| Feature | Status | Notes |
|---|---|---|
| Wallpaper (local asset / URL) | ✅ *(cr)* | Slideshow ❌. Online sources leak to GitHub/Bing. |
| Desktop icons, file shortcuts, drag & drop | ✅ | **Desktop branch:** `tarsier-desktop.service` runs the shell binary with `--desktop` as a layer-shell surface on the BOTTOM layer (over swaybg, under windows). Shows `XDG_DESKTOP_DIR` (from `user-dirs.dirs`, else `~/Desktop`), folders first; themed icons; `.desktop` launchers only when owner-executable (trusted). Click/Ctrl-click select, double-click or Enter opens (launchers via `gio launch`, folders in Files, files via `gio open`), Delete → trash, F2 rename, drag to another cell (positions in `~/.local/state/tarsier/desktop-layout`). The folder is watched. Verified on the VM. Dragging files in from other apps ❌; primary output only; no Home/Trash icons. |
| Desktop context menu / refresh | ✅ | Desktop menu: New Folder…, Open Desktop in Files, Open Terminal Here, Arrange Icons by Name, Change Wallpaper… (the shell's picker over D-Bus), Display Settings. Icon menu: Open/Start, Rename…, Move to Trash. Refresh is automatic (folder watch). Verified on the VM. |
| Desktop widgets | ❌ | |
| Multiple workspaces | ✅ | **Workspaces:** four labwc workspaces; taskbar switcher over `ext-workspace-v1` (click, scroll); Super+1…4, Super+Shift+1…4, Ctrl+Super+Left/Right. Verified on the VM. The taskbar lists the windows of every workspace (the protocol does not map windows to workspaces). |
| Taskbar / dock | 🟡 | **M4.2:** real compositor windows (wlr-foreign-toplevel), grouped by app (desktop-id / WM class / Exec matching). Running and focused indicators; click to focus, minimize or cycle; context menu with New window, Pin, window list, Minimize/Maximize, Close. Show Desktop works on real windows. Needs Linux VM verification. Window previews ❌. |
| Dock position, auto-hide | ✅ | **Dock branch:** bottom, top, left or right, and auto-hide (Settings › Appearance › Taskbar, or the `TaskbarPosition`/`TaskbarAutoHide` properties of `io.tarsier.Shell`). Items run along the bar (columns on a side bar, the time on stacked lines); panels, the tray and notification toasts open beside it; the compositor reserves the bar's edge (nothing while it auto-hides). Auto-hide: slides away 0.6 s after the pointer leaves, back when it touches the edge (a 2 px strip) or a panel opens. Saved in the shell's preferences. Verified on the VM. |
| Top panel | ❌ | Single bottom taskbar. |
| Application launcher | ✅ *(cr)* | **Launcher branch:** search (name, generic name, comment, keywords; every word must match; Enter starts the best match), sections for All apps, Favourites, Recent and the freedesktop main categories that have apps; star to favourite; right-click menu (Open, favourite, pin to taskbar, Uninstall…). Favourites in `~/.config/tarsier/launcher-favourites`, the last 8 started apps in `~/.local/state/tarsier/launcher-recent`. |
| App search | ✅ *(cr)* | Name/comment/keywords substring. |
| App launch | 💥 | `Exec` split on spaces; field codes `%i %c %k` passed literally; child not detached. **Fixed in M2.** |
| Uninstall shortcut | ✅ | Launcher › right-click › Uninstall… opens Software with `--remove=<desktop file>`. Software finds the owner (the Flatpak app that exports it, or the Debian package via PackageKit `SearchFiles`) and shows its usual confirmation: the simulated plan for Debian packages, protected system packages refused. Files copied by hand are explained, not removed. |
| Notification server | 🟡 | `replaces_id` and action equality bugs (**fixed in M2**). `expire_timeout` honoured only by UI queue. DND, urgency (critical stays until dismissed) and history caps **added in M3**. |
| Notification centre UI | ✅ | |
| System tray (SNI) | 🟡 | Item eviction bug (**fixed in M2**). |
| Quick settings | 🟡 | **M3:** Wi-Fi (NetworkManager), Bluetooth power (BlueZ), airplane mode, DND, volume/mute (WirePlumber), brightness (logind). Tiles hide when their backend is missing; dead shortcuts and the fake auto-brightness were removed. Needs Linux VM verification. |
| Lock screen | 🟡 | **M4.3:** swaylock (`ext-session-lock-v1`) via logind: Super+L, account menu, idle, before sleep. Tarsier-themed swaylock, not yet a Flutter-drawn lock screen. Needs Linux VM verification. |
| Login screen | 🟡 | **M7.2:** Flutter greeter for greetd; see *Greeter* in section 5. |
| Keyboard shortcuts | ✅ | labwc `rc.xml` keybinds calling the shell over D-Bus (`tarsierctl`): launcher, overview, quick settings, Super+L, workspaces (Super+1…4, Super+Shift+1…4, Ctrl+Super+Left/Right), Super+Enter terminal, Ctrl+Shift+Esc System Monitor, Super+Alt+S screen reader, Super+arrows window snapping, media volume keys. Not user-editable yet. |
| Multi-monitor | 🟡 | **M4.3:** the shell picks an output (`TARSIER_OUTPUT`/primary/first) and survives hotplug. **M4.4:** a taskbar per output listing that output's windows (secondary panels: windows + clock; overlays stay on the primary). Display settings → M5. Needs Linux VM verification. |
| Alt+Tab / overview | 🟡 | Alt+Tab is labwc's switcher. **M4.2:** the overview lists real windows (icon, title, app) and can focus or close them. Live thumbnails ❌ (need a screencopy protocol). |

## 2. Window management

| Feature | Status |
|---|---|
| Drag, resize, min/max/restore, close, snap, fullscreen | 🟡 🏗 Implemented for in-process Flutter windows only (`utopia_wm`). No effect on real apps. |
| Focus management | 🟡 🏗 Same. |
| Move window between monitors | ❌ 🏗 |
| Workspaces | ✅ See section 1. |

## 3. System settings (Tarsier Settings)

**M5.1:** Tarsier Settings exists (`lib/settings/`, `tarsier-settings`). Rows
marked *(S)* have a Settings page. Every row is **❌** unless noted.

| Category | Status | Backend to use |
|---|---|---|
| Appearance: accent, dark mode | ✅ *(S)* | Shell preference; Settings changes it via typed `io.tarsier.Shell` properties (M5.1). **Appearance branch:** the shell mirrors dark mode into `color-scheme` (GTK 4, libadwaita, Qt and browsers via the portal) and, while a stock Adwaita theme is in use, `gtk-theme` (GTK 3). The accent is the shell's only. |
| Appearance: wallpaper | 🟡 *(S)* | Shell picker (swaybg); Settings opens it (M5.1). |
| Accessibility: text size, high contrast, reduced motion, screen reader | 🟡 *(S)* | **M8.2:** standard GSettings keys (org.gnome.desktop.interface, a11y.interface, a11y.applications), followed live by the shell, greeter and apps; contrast-checked theme; Orca via `tarsier-screen-reader.service` and Super+Alt+S; GTK portal for Settings. No zoom, sticky/slow keys, on-screen keyboard or login-screen toggles yet. Needs VM verification. |
| Appearance: icons, fonts, cursors, animations | ✅ *(S)* | Settings › Appearance › Style and Fonts: installed icon and cursor themes, cursor size, animations (the same key as Reduce motion), interface/document/monospace fonts (fontconfig families, size) as `org.gnome.desktop.interface` keys. labwc's own cursor follows at the next sign-in (`XCURSOR_*` from `tarsier-labwc-config`). |
| Dock / panel customisation | 🟡 | Position and auto-hide (see §1). Size, item order beyond pin order, and per-output settings ❌. |
| Display: resolution, refresh, scale, rotation, primary, multi-monitor | 🟡 *(S)* | **M5.2:** `wlr-randr` (`wlr-output-management`): mode, scale, rotation, on/off, left-to-right order; 15 s confirmation; saved and applied at login; **M5.3:** re-applied when monitors are plugged in or out. No free positioning or primary yet. |
| Night light | ✅ | Settings › Display: on/off, warmth, hours; wlsunset over `wlr-gamma-control` (`tarsier-night-light.service`) |
| Network: Ethernet, Wi-Fi, saved, VPN, proxy, DNS | 🟡 | Quick settings: Wi-Fi on/off, scan, connect (open/WPA2/WPA3, saved profiles) over NetworkManager D-Bus (M3). **M5.1 Settings:** same plus airplane mode and status. **M5.3:** Enterprise (PEAP/TTLS, server certificate always validated, domain required) and hidden networks. EAP-TLS, saved-connection editor, VPN, proxy, DNS ❌. |
| Bluetooth | 🟡 | Adapter power and paired/connected device list over BlueZ D-Bus (M3). **M5.1 Settings:** connect/disconnect/forget. **M5.3:** discovery and pairing, with Settings as `org.bluez.Agent1` while its Bluetooth page is open. |
| Keyboard, mouse, touchpad | 🟡 *(S)* | **M5.3:** layout and variant, Caps Lock, Compose, repeat; tap, natural scrolling, disable while typing, pointer speed, left-handed. Written by `tarsier-labwc-config` into a per-session labwc directory. No layout switching or per-device settings. |
| Sound: devices, volume, mic, per-app, profiles | ✅ | Quick settings: default-sink volume and mute via `wpctl` (M3). **Settings › Sound:** output and input device choice, volume and mute (card routes respected), per-application playback and recording volume and mute, sound card profiles; read from `pw-dump` every 2 s while open, changed with `wpctl`. |
| Power: battery | ✅ *(cr)* | UPower |
| Power: profiles | ✅ *(cr)* | power-profiles-daemon |
| Power: screen timeout, auto-suspend, lid | ✅ *(S)* | **M4.3:** idle lock and screen-off (swayidle + wlopm, `idle.conf`). **M5.1 Settings** Power & Lock page edits them. **Power branch:** suspend after an idle time (swayidle → logind, inhibitors respected) and what closing the lid does (suspend, lock, nothing): the shell holds logind's `handle-lid-switch` inhibitor only when needed and follows UPower's lid state; docked → nothing. Lid handling is unit-tested only (the test VM has no lid). |
| Users: create/delete/password/admin | 🟡 *(S)* | **M5.2:** accountsservice + polkit: name, password (SHA-512 crypt), account type, add, delete. No avatars, auto-login or language. |
| Privacy & Security: firewall | 🟡 | **M6.1:** Settings › Firewall over firewalld D-Bus: on/off (systemd unit, polkit), zone for new connections, active zones and interfaces, allowed services (permanent and runtime), panic mode. No rich rules, ports or per-connection zones yet. Needs VM verification. |
| Privacy & Security: app permissions | ❌ | Flatpak permission store / portals |
| Privacy: online content | 🟡 *(S)* | **M5.2:** online wallpaper sources are opt-in (S-06). |
| Default applications | 🟡 *(S)* | **M5.2:** `mimeapps.list` (browser, email, files, text, PDF, images, music, video). The terminal is a system alternative (`x-terminal-emulator`). |
| Disk encryption status | ✅ | **Settings › Privacy & Security › Disk encryption:** whether the system (`/`), home, `/var` and swap are encrypted, with the scheme (LUKS1/LUKS2/dm-crypt) and the device the encryption sits on; zram swap is shown as in-memory. Read from `lsblk --json --inverse` (util-linux, no privileges), which follows LVM-on-LUKS and LUKS-on-RAID to the disk; core UDisks2 cannot trace LVM without the `udisks2-lvm2` module. Read-only: encryption is chosen in the installer. |
| System: OS info, kernel, hardware | 🟡 *(S)* | **M5.1 About:** `os-release`, `/proc`, hostnamed (incl. rename). The unused hard-coded dahliaOS version/kernel strings in `globals.dart` were removed; `username` reads the environment instead of running `whoami`. |
| System: processes, services, logs | ❌ | `/proc`, systemd D-Bus, journald (`sd-journal` / `journalctl --output=json`) |
| System updates | 🟡 | **M6.1:** Settings › Updates over PackageKit D-Bus: refresh, list (security first), details (CVEs, changelog), install now, or download and install on restart (offline updates), progress, cancel, restart. **M6.3:** background checks in the shell (non-interactive, daily refresh) and one notice per new set of updates, opening Settings › Updates. Needs VM verification. |
| Date & time: zone, NTP | 🟡 *(S)* | **M5.1:** `org.freedesktop.timedate1` (zone, NTP, manual time; polkit). |
| Language | ✅ | **Settings › Language & Region:** the system language (`LANG`) and formats (`LC_TIME`, `LC_NUMERIC`, `LC_MONETARY`, `LC_PAPER`, `LC_MEASUREMENT`) from the installed locales, with readable names. Read from `org.freedesktop.locale1`; written to `/etc/default/locale` by `tarsier-set-locale` through pkexec (Debian makes localed read-only). Applies at the next sign-in. The shell UI itself is not translated. |

## 4. Built-in applications

All 20 requested applications are **❌ Missing** from this repository.
dahliaOS ships some of them (settings, files, terminal, calculator, notes)
in separate upstream repos. Each must be evaluated for reuse (licence,
quality, build health) in M5 before Tarsier writes its own.

Progress:

| App | Status | Notes |
|---|---|---|
| Settings | 🟡 | **M5.1–M5.3** (see section 3). |
| System Monitor / Task Manager | 🟡 | **M5.4:** processes (search, sort, own or all users; end, kill, stop, continue your own), CPU per core with history, memory and swap, network rates, file systems. Reads `/proc` and `df`. Ctrl+Shift+Esc. |
| Terminal | 🟡 | **M5.4 decision:** not written in Flutter (it would need a PTY bridge and a VT emulator). The session depends on `foot`, a Wayland-native terminal, as `x-terminal-emulator` (Super+Enter). |
| Files | 🟡 | **M5.5:** places and mounted volumes; list and grid views; filter, sort and hidden files; copy, move, rename, new folder, permanent delete; trash (through `gio trash`) with restore and empty; Open, Open With (by MIME type), Open in Terminal; properties. No thumbnails, drag and drop, system clipboard, mounting or network locations yet. Needs VM verification. |
| Text Editor | 🟡 | **M5.6:** tabs; open and save with an in-app file chooser; UTF-8 (with or without BOM), UTF-16 with BOM and ISO-8859-1, LF/CRLF/CR kept per file; atomic saves keeping permissions; conflict detection with programs that change the file; find and replace with regular expressions; go to line; zoom; unsaved-changes prompts for tabs and the window. No syntax highlighting, line numbers, word-wrap toggle, session restore or spell check yet. Needs VM verification. |
| Software center | 🟡 | **M6.2:** Software: one search over Debian packages (PackageKit) and Flatpak apps; details; Debian install/remove simulated and confirmed first, protected system packages cannot be removed; Flatpak per-user install, remove, Update All, Add Flathub; progress and cancel. No icons, screenshots or categories (AppStream) yet. Needs VM verification. |
| Others (calculator, notes, …) | ❌ | Later. |

dahliaOS's apps live in separate upstream repositories and are not vendored here. None was reused for M5.4.
## 5. Session, boot and OS

| Feature | Status |
|---|---|
| Session startup (`.desktop` session file, systemd user units) | ✅ **M4.1:** `tarsier.desktop` → `tarsier-session` → labwc → `tarsier-session.target` (shell, wallpaper, idle, night light, polkit agent, screen reader). |
| Shell crash recovery | ✅ `tarsier-shell.service` restarts the shell on failure; the lock screen and apps keep running (separate units and cgroups). |
| Power off / reboot | 💥 Calls binaries directly; fails silently without root. **Fixed in M2** (logind). |
| Suspend / hibernate | ✅ **M2:** logind, with polkit and inhibitors. |
| Lock | ✅ **M2:** logind `Lock`; **M4.3:** swaylock through `ext-session-lock-v1` (see *Lock screen*). |
| Logout | ✅ **M2:** logind `Session.Terminate`. |
| Boot splash (Plymouth theme) | 🟡 **M7.2:** `plymouth-theme-tarsier` (script module: name, progress, password and question prompts, messages); the live ISO uses it. **Image branch:** shown while the ISO boots (VirtualBox, UEFI). |
| Greeter | 🟡 **M7.2:** Flutter greeter for greetd (in cage as `_greetd`): account list or user name, PAM prompts, retry after a wrong password, Wayland session choice, Restart/Shut Down. **M8.2:** follows the system's text size and high contrast (dconf defaults for _greetd). No last-user memory, avatars, keyboard layout, accessibility toggles or screen reader on the login screen yet. Needs VM verification. |
| Distribution build, ISO, installer, recovery, updates | 🟡 **M7.1:** `tarsier-desktop` Debian package (built, lintian-checked, installed and removed in CI on Debian 13), `YYYY.MM` versions. **M7.2:** live ISO (live-build, Debian 13, amd64; BIOS + UEFI with Secure Boot), built and checked in CI. **M7.3:** Calamares installer (offline, BIOS/UEFI with Secure Boot, optional LUKS), signed APT repository for updates, signed release checksums and tags, Release workflow. **Image branch:** ISO built on Debian 13 and booted in VirtualBox (UEFI): Tarsier splash, live session logged in, **Install Tarsier** starts the branded Calamares; hybrid (MBR + EFI partition) for USB drives, `distro/write-usb` writes and verifies a drive; README section on building and flashing. A full install to disk from the ISO was not run in this pass. No recovery mode, OEM install or arm64 image yet. |

## 6. Cross-cutting

| Concern | Status |
|---|---|
| Automated tests | ✅ Unit, widget and fuzz tests (`flutter test`, about 650), run in CI with the analyzer; packaging checked by lintian and install tests in CI. |
| Release-mode logging | ✅ **M2:** INFO and above go to stdout, which the journal captures under the systemd user unit. |
| Crash reporting | 🟡 **M8.1:** errors the code does not catch (framework and asynchronous) are logged at SEVERE to the journal, and systemd restarts a crashed shell. Nothing is sent off the machine, and there is no core-dump collection. |
| Reproducible dependency resolution | ✅ All dependencies are vendored in `packages/` (see `packages/VENDORED.md`), and the root `pubspec.lock` is committed. |
| Robustness against hostile input | 🟡 **M8.1:** seeded fuzz tests for the parsers and D-Bus entry points, and validated D-Bus images. No coverage-guided fuzzing. |
| Tarsier branding | 🟡 **Branding:** Tarsier logo, icon theme, four wallpapers (forest greens and Bohol's Chocolate Hills), a green default accent, and a green greeter, boot splash, installer, lock screen and window decorations, all generated from code (`docs/BRANDING.md`). The dahliaOS logos and wallpapers are removed. Left to do: the internal `pangolin` package and binary names, the dahliaOS online wallpaper source, and the locale strings inherited from upstream. |
| Changelog | ✅ `CHANGELOG.md`, one entry per milestone and branch. |
