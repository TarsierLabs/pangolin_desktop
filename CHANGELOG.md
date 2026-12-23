# Changelog

All notable changes to Tarsier Desktop. Each milestone entry lists what was
implemented, the files touched, dependencies, tests and known issues, as
required by `docs/IMPLEMENTATION_ROADMAP.md`.

## [Unreleased]

### Bootable USB image (branch `feature/bootable-image`)

**Added**
- **README › Install from a USB flash drive**: how to get the ISO (the CI
  artifact, a Debian 13 build, or the same build in a `debian:trixie`
  container), write it to a USB drive on Linux, Windows (Rufus in DD mode,
  balenaEtcher) and macOS, boot it, and install.
- **README › Screenshots**: ten screenshots from a real session on the
  Debian 13 VM (login, Welcome, desktop, launcher and its search, quick settings, Settings
  in light and dark, Files, LibreOffice Writer). Stored in `docs/screenshots/`.
- `distro/write-usb`: writes the ISO to a USB drive. It refuses anything
  that is not a whole removable or USB disk, a drive with mounted
  partitions, the disk the running system is on, and a drive smaller than
  the ISO. It asks for the device name to be typed again, then reads the
  drive back and compares it with the ISO.
- `distro/test-write-usb`, run in the Live ISO workflow: each refusal and
  two real writes, against a loop device.
- The Live ISO workflow now also checks that the ISO is a hybrid image (MBR
  boot signature and an EFI partition), so it boots from a USB drive.

**Fixed**
- `build-iso` makes `auto/config`, the hooks and the installer scripts
  executable in its working copy. It now stops if live-build did not apply
  the configuration. A checkout or archive that had lost the modes used to
  build a default Debian *testing* image without any warning.
- The Live ISO workflow's boot-file check failed: Debian 13's `xorriso`
  has no `-find -iname`. The EFI loader is now found with a
  case-insensitive match on the file list.
- The live session listed two installers ("Install System" from Calamares
  and "Install Tarsier"). Only "Install Tarsier" shows now.

**Files:** `README.md`, `distro/write-usb`, `distro/test-write-usb`,
`distro/build-iso`, `distro/live/config/hooks/normal/9000-tarsier.hook.chroot`,
`distro/README.md`, `.github/workflows/iso.yml`,
`docs/FEATURE_GAP_ANALYSIS.md`.

**Tests:** on the Debian 13 VM:
- `distro/test-write-usb` passed (15 checks);
- `distro/build-iso` built `tarsier-desktop-2026.12~dev1-amd64.iso`
  (1.5 GB), which passed the workflow's checks (checksum; MBR `55aa`; EFI
  partition; shim signed by the Microsoft UEFI CA 2011; GRUB, isolinux,
  kernel, squashfs; Debian 13 trixie; shell, greeter, desktop service,
  installer and GRUB packages present; `Theme=tarsier`).

The ISO was booted in a new VirtualBox VM with UEFI firmware: GRUB menu,
Tarsier splash, the live session logged in automatically, and **Install
Tarsier** opened the branded Calamares welcome page.

**Known issues:**
- A full installation to disk from this ISO was not run in this pass.
- The boot menus (GRUB, isolinux) use live-build's default look, not
  Tarsier branding.
- amd64 only.
- Writing a physical USB drive was not tested: the VM has none. The writer
  was tested against a loop device.

### Taskbar position and auto-hide (branch `feature/dock-position`)

**Added**
- **Settings › Appearance › Taskbar:** Position (Bottom, Top, Left, Right)
  and Hide automatically. The shell owns both settings and keeps them in
  its preferences. Settings changes them through two new typed properties
  of `io.tarsier.Shell`, `TaskbarPosition` (`s`: bottom, top, left or
  right) and `TaskbarAutoHide` (`b`). Any other value is refused.
- The taskbar lays out along its edge. On a side bar the items run
  top to bottom: workspace buttons in a column, the time on stacked lines,
  the running-app line on the screen-edge side of each icon, and the tray
  arrow pointing where the tray opens.
- Panels open beside the bar, wherever it is: the launcher at the bar's
  start; quick settings, notifications and their toasts at its end; the
  tray next to its button.
- The space the compositor reserves follows the bar's edge. The native
  `setExclusiveZone` takes `{size, edge}`. Maximized windows keep clear of
  the bar, and of nothing while it auto-hides.
- **Auto-hide:** the bar slides off 0.6 s after the pointer leaves it. It
  comes back when the pointer touches the edge (a 2 px strip) or when a
  panel opens, for example with the Super key. With Reduce motion it
  appears and disappears without sliding.

**Fixed**
- Restored the backticks and letters that had become control characters
  in `docs/FEATURE_GAP_ANALYSIS.md`, `docs/IMPLEMENTATION_ROADMAP.md` and
  `docs/SECURITY_AUDIT.md` (written through PowerShell, which reads `` `t``,
  `` `f`` and `` `b`` as escape sequences).

**Files:** `lib/core/taskbar/taskbar_layout.dart`,
`lib/services/taskbar_prefs.dart`, `lib/components/taskbar/` (taskbar,
scope, element, item, tray, quick settings, workspaces, app list, show
desktop), `lib/components/shell/{shell,desktop}.dart`, the launcher, quick
settings, notifications and tray overlays,
`lib/core/appearance/appearance.dart`, `lib/services/shell_dbus.dart`,
`lib/services/shell_surface.dart`,
`lib/core/shell_surface/shell_surface.dart`, `lib/settings/`,
`lib/main.dart`, `linux/shell_surface.cc`, `system/README.md`.

**Tests:** `test/core/taskbar/taskbar_layout_test.dart`: the bar,
insets and reveal strip on each edge; panel anchors; popup placement and
clamping; the auto-hide state machine; a widget test that moves the bar
and hides and reveals it with a mouse. Also updated: the D-Bus property
tests (new properties, refused values, introspection), the channel's
`setExclusiveZone` arguments, and the Settings Appearance page (position
and auto-hide). On the Debian 13 VM, with its window shown:
- choosing Left in Settings moved the bar, and a maximized window
  started at x = 48;
- the launcher opened at the top of a left bar, quick settings at the
  bottom;
- with auto-hide on, the bar slid away and the window took the full
  width; touching the left edge brought the bar back, and it hid again;
- Top (set over D-Bus) updated Settings and opened the tray below its
  button; Right worked; an unknown position was refused;
- the position survived a shell restart.

**Known issues:**
- A right-click menu opened from an auto-hiding bar does not keep it
  shown: the bar hides once the pointer moves into the menu (the menu
  stays usable).
- Bar size, and a different position per monitor, are not configurable.

### Desktop icons (branch `feature/desktop-icons`)

**Added**
- **Desktop icons.** A new user unit, `tarsier-desktop.service` (wanted by
  `tarsier-session.target`), runs the shell binary with `--desktop`. It is a
  full-screen, transparent layer-shell surface on the BOTTOM layer: above
  the wallpaper, below every window. It takes the keyboard only when
  clicked.
  - Shows the Desktop folder (`XDG_DESKTOP_DIR` from `user-dirs.dirs`, else
    `~/Desktop`) in a grid, folders first, with themed icons. A `.desktop`
    launcher shows its own name and icon only when it is owner-executable
    (trusted), like other desktops.
  - Click selects, Ctrl-click adds to the selection, Ctrl+A selects all,
    Escape clears it. Double-click or Enter opens: launchers through
    `gio launch`, folders in Files, other files with their default app
    (`gio open`). Delete moves to the trash, F2 renames.
  - Drag an icon to another cell; dropping on an occupied cell swaps the
    two. Positions are saved in `~/.local/state/tarsier/desktop-layout`.
  - The folder is watched, so files created elsewhere appear at once.
  - Desktop right-click menu: New Folder…, Open Desktop in Files, Open
    Terminal Here, Arrange Icons by Name, Change Wallpaper… (opens the
    shell's picker), Display Settings. Icon menu: Open (Start for
    launchers), Rename…, Move to Trash.

**Files:** `lib/core/desktop/desktop_items.dart`,
`lib/desktop/desktop_app.dart`, `lib/main.dart`, `linux/shell_surface.cc/.h`,
`linux/my_application.cc/.h`, `linux/main.cc`,
`system/systemd/user/tarsier-desktop.service`,
`system/systemd/user/tarsier-session.target`, `Makefile`,
`system/README.md`.

**Tests:** `test/core/desktop/desktop_items_test.dart`: the Desktop folder
lookup, themed icons, trusted launchers, loading from disk, cell
arrangement, the layout file, and the view (selection, open, trash, both
menus, dragging). On the Debian 13 VM, with its window shown:
- icons showed over the wallpaper, and windows opened above them;
- New Folder… created a folder, and it appeared;
- double-click opened a folder in Files, and Enter started Calculator from
  its launcher;
- Rename… renamed a folder;
- Delete moved a file to `~/.local/share/Trash`, and the other icons kept
  their cells;
- Change Wallpaper… opened the picker.

**Known issues:**
- You can't drag files onto the desktop from other apps, or drag icons out
  to other apps.
- Icons show on the primary output only.
- There are no Home or Trash icons.
- Dragging could not be tested on the VM (wlrctl cannot hold a button
  down). The widget test covers it.

### Launcher: search, categories, favourites, recents, uninstall (branch `feature/launcher-categories`)

**Added**
- The launcher is wider and has three parts: the Settings/Account/Power
  rail, a list of sections, and the apps.
  - **Search** is focused when the launcher opens. It matches name, generic
    name, comment, keywords and desktop id; every word must match. Names
    that start with the query come first. Enter starts the best match;
    Escape clears the search.
  - **Sections:** All apps, Favourites and Recent (shown once they have
    apps), then the freedesktop main categories that have apps (Internet,
    Office, Graphics, Sound & Video, Games, Education, Development,
    Accessories, System, Other).
  - **Favourites:** the star on each app. Stored in
    `~/.config/tarsier/launcher-favourites`.
  - **Recent:** the last 8 apps started from the launcher or the search
    overlay, in `~/.local/state/tarsier/launcher-recent`.
  - **Right-click menu** (or long press): Open, Add to/Remove from
    favourites, Pin/Unpin taskbar, and Uninstall….
- **Uninstall…** starts Software with `--remove=<desktop file>`. Software
  finds the app's owner: the Flatpak app that exports the file, or the
  Debian package that owns it (new PackageKit `SearchFiles` call). It then
  shows the usual removal confirmation; Debian removals are simulated first
  and list everything that would go. Protected system packages are refused,
  and a launcher file nobody owns is explained, not deleted.

**Files:** `lib/core/launcher/launcher_catalog.dart`,
`lib/components/overlays/launcher/launcher_view.dart`,
`lib/components/overlays/launcher/compact_launcher_overlay.dart`,
`lib/services/launcher_prefs.dart`, `lib/main.dart`,
`lib/components/overlays/search/search_tile.dart`,
`lib/core/updates/packagekit.dart`, `lib/software/`.

**Tests:** `test/core/launcher/launcher_catalog_test.dart` (categories,
search ranking, favourites and recents, the files, sections, the browser:
search and Enter, sections, star, right-click menu). In
`test/software/software_test.dart`: owner lookup for Flatpak and Debian,
and the Uninstall dialogs. On the Debian 13 VM, with its window shown:
- searching "calc" listed Calculator and LibreOffice Calc;
- the star and Enter wrote the favourites and recents files and started
  Calculator;
- Favourites and Recent appeared;
- the right-click menu's Uninstall… opened Software at "Remove
  gnome-calculator?" with the dependent metapackages listed. It was
  cancelled.

**Known issues:**
- When Software is already open, Uninstall… only raises its window: the
  running instance does not receive the argument.
- Clicking a star moves keyboard focus off the search field.

### Disk encryption status (branch `feature/disk-encryption`)

**Added**
- **Settings › Privacy & Security › Disk encryption** (the Privacy page is
  renamed): one row each for the system (`/`), home folders, `/var` and
  swap, saying Encrypted (with LUKS1, LUKS2 or dm-crypt and the device the
  encryption sits on), Not encrypted, or In memory only (zram swap). A
  summary on top says whether everything is encrypted. When something is
  not, it explains what that means and that encryption is chosen in the
  installer. Nothing on the page pretends to change encryption.
- The status comes from `lsblk --json --inverse` (util-linux, run with a
  fixed argv and no privileges). It follows each mounted device down to the
  disk, so LVM on LUKS (the Debian installer's encrypted layout), btrfs
  subvolumes on LUKS (Calamares) and LUKS on RAID are all recognised. Core
  UDisks2 was not used because it cannot trace LVM without the
  `udisks2-lvm2` module.

**Files:** `lib/core/storage/disk_encryption.dart`,
`lib/settings/disk_encryption_section.dart`,
`lib/settings/pages/privacy_page.dart`, `lib/settings/backends.dart`,
`lib/settings/settings_app.dart`, `lib/settings/settings_sidebar.dart`.

**Tests:** `test/core/storage/disk_encryption_test.dart` (plain disks, LVM
on LUKS2, subvolumes on LUKS1, zram, plain dm-crypt, bad input, older
lsblk, the reader's argv and failures, the section). On the Debian 13 VM
the page showed root and swap as not encrypted. A temporary LUKS2 swap on
a loop device showed as "Encrypted · LUKS2 · on /dev/loop0".

**Known issues:** the page reads the state once when it opens. A volume
unlocked later, or a new swap device, shows after reopening the page.

### Language & Region (branch `feature/system-locale`)

**Added**
- **Settings › Language & Region:** the system language (menus and
  messages, `LANG`) and formats (dates, times, numbers, currency, paper and
  units: `LC_TIME`, `LC_NUMERIC`, `LC_MONETARY`, `LC_PAPER`,
  `LC_MEASUREMENT`), chosen from the generated locales (`localectl
  list-locales`). Names such as "German (Germany)" come from glibc's locale
  sources. Other `LC_*` overrides are kept, and `LANGUAGE` is dropped so it
  cannot override the new language. A note says when a sign-out is needed,
  and with only one locale generated the page explains how to add more.
- The current locale is read from `org.freedesktop.locale1`. Debian's
  systemd makes localed read-only (`systemd-localed-read-only.conf` denies
  `SetLocale`), so the change is written to `/etc/default/locale` by
  `/usr/lib/tarsier/tarsier-set-locale`. Settings runs that small helper
  through pkexec, and polkit (action `io.tarsier.set-locale`,
  `auth_admin_keep`) asks for an administrator. The helper accepts only
  `LANG`/`LC_*` set to installed locales and runs `update-locale --reset`.
  On systems without the helper, Settings calls localed's interactive
  `SetLocale` instead. See SECURITY_AUDIT S-29.
- Locale names are looked up in parallel, so the page opens in under two
  seconds even with every locale installed.
- `debian/control` recommends `pkexec` and `locales`.

**Files:** `lib/core/locale/locale1_client.dart`,
`lib/settings/pages/language_page.dart`, `lib/settings/settings_app.dart`,
`lib/settings/settings_sidebar.dart`, `lib/settings/backends.dart`,
`system/libexec/tarsier-set-locale`,
`system/polkit/io.tarsier.set-locale.policy`, `Makefile`, `debian/control`.

**Tests:** `test/core/locale/locale1_client_test.dart` (parsing, entries,
name validation, pkexec path and its errors, the page). The sidebar test
checks a page near the top, since the list grew. On the Debian 13 VM: the
page lists about 160 locales; choosing English (Singapore) for Formats
showed the polkit dialog and wrote the five `LC_*` lines; localed reported
them; the helper rejected every bad input.

**Known issues:** Settings must run inside the graphical session for the
polkit dialog: launched from an SSH shell, pkexec finds no agent and the
change fails with "Not authorized". Locales are not generated from the
page; that still needs `dpkg-reconfigure locales`.

### Appearance: icons, cursors, fonts, apps' dark mode (branch `feature/appearance-themes`)

**Added**
- **Settings › Appearance › Style:** icon theme and cursor theme (the
  installed ones, from `~/.icons`, `$XDG_DATA_HOME/icons` and each
  `$XDG_DATA_DIRS/icons`), cursor size (24–96 px) and animations (the same
  `enable-animations` key as Accessibility › Reduce motion).
- **Settings › Appearance › Fonts:** interface, document and monospace
  fonts: a searchable list of fontconfig families (`fc-list`; fixed-width
  only for monospace, colour emoji fonts left out) and a size.
- All of these are the standard `org.gnome.desktop.interface` keys that
  GTK, Qt (portal) and Flutter apps read; names are validated before they
  are written. Changes made elsewhere show up live.
- **Apps follow the shell's dark mode:** `ColorSchemeService` in the shell
  writes `color-scheme` (`prefer-dark`/`default`) and, only while a stock
  Adwaita theme is set, `gtk-theme` (`Adwaita-dark`/`Adwaita`) for GTK 3,
  whatever changed the mode (quick settings, Settings, welcome screen).
- `tarsier-labwc-config` puts the validated cursor theme and size into
  labwc's environment (`XCURSOR_THEME`, `XCURSOR_SIZE`), so the cursor on
  window borders and the desktop matches at the next sign-in.
- `debian/control` depends on `fontconfig` (fc-list).

**Tests:** `test/core/appearance/desktop_interface_test.dart` (font
descriptions, GSettings diffs and types, name validation, theme and font
discovery, the dark mode mirroring and its respect for custom GTK themes,
the Settings sections). Checked on the Debian 13 VM: the shell's dark mode
sets `color-scheme`/`gtk-theme` and the portal reports prefer-dark; the
cursor size and monospace font are written from Settings;
`tarsier-labwc-config` emits `XCURSOR_THEME`/`XCURSOR_SIZE`.

**Known issues**
- Font names are listed in the interface font: Flutter does not load
  system fonts by family name, so there is no per-font preview.
- labwc's own cursor changes only at the next sign-in.
### Auto-suspend and lid (branch `feature/power-lid-suspend`)

**Added**
- **Settings › Power & Lock › Suspend after** (never by default, up to
  1 hour): `tarsier-idle` adds `timeout N 'systemctl suspend
  --no-ask-password'` to swayidle, so logind's inhibitors (e.g. a running
  update) and apps that inhibit idle (a playing video) are respected, and
  there is never a password prompt on an idle screen.
- **When the lid is closed: Suspend, Lock the screen, or Do nothing**
  (shown only when UPower reports a lid). Suspend is logind's own default
  and the shell does not interfere. For the other two the shell's
  `LidService` holds logind's `handle-lid-switch` block inhibitor while a
  lid is present, follows UPower's `LidIsClosed`, locks on close (or does
  nothing), and does nothing while docked, as logind would. If the shell
  stops, the inhibitor goes with it and logind's default applies again.
- `idle.conf` gains `suspend_after=` and `lid_close=`; the existing keys
  and defaults are unchanged.

**Changed**
- `docs/FEATURE_GAP_ANALYSIS.md`: stale rows brought up to date (login
  screen, keyboard shortcuts, session startup, crash recovery, suspend,
  lock, logout, tests, changelog).

**Tests:** `test/core/power/lid_test.dart` (config parsing and round
trip, the lid handler's inhibitor and actions: default, lock, nothing,
docked, a lid already closed at start, release, a refused inhibitor), and
a Power page test (the lid choice only with a lid). Checked on the Debian
13 VM: swayidle gets the suspend timeout from Settings; logind answers
`CanSuspend` "yes" for the session's user services; the Dart D-Bus client
takes and releases the lid inhibitor from a user service (`systemd-inhibit
--list`).

**Known issues**
- The test VM has no lid, so closing a real lid is covered by unit tests
  only. An actual suspend was not triggered in VirtualBox.
### Settings sidebar search and compact view (branch `feature/settings-sidebar`)

**Added**
- A **search field** at the top of the Settings sidebar filters the pages
  by name and by keywords ("wifi" finds Network, "night light" Display,
  "microphone" Sound, "lid" Power & Lock). Enter opens the first match;
  Escape or the clear button shows every page again.
- A **compact view** toggle next to it: icons only, with the page name as
  a tooltip and for screen readers. In compact view the search button
  brings the names back with the field focused. The choice is kept in
  `~/.config/tarsier/settings-app.conf`.
- Settings › Sound rows are compact too: icon, label and description on
  the left, the controls on the right (branch `feature/sound-devices`).

**Tests:** `test/settings/settings_sidebar_test.dart` (search, Enter,
Escape, no match, compact view and its search button, the saved choice);
the Tab-order test now starts with the search field and the toggle.
Checked on the Debian 13 VM.
### Sound devices (branch `feature/sound-devices`)

**Added**
- **Settings › Sound** shows the whole PipeWire graph: choose the output
  and input device, set their volume and mute (the microphone included),
  set the volume of and mute each application playing or recording, and
  pick a sound card profile (only available ones; e.g. HDMI, output only,
  off). The page re-reads the graph every 2 seconds while it is open, so
  devices and applications come and go live.
- `lib/core/audio/pipewire.dart`: `parsePwDump` reads `pw-dump`'s JSON
  (nodes, cards with profiles and routes, the `default` metadata) and
  `PipeWireAudio` changes it with fixed `wpctl` arguments (`set-default`,
  `set-volume`, `set-mute`, `set-profile`) and integer ids from the graph.
  Volumes use wpctl's cubic scale; for device nodes the card's active
  route is authoritative, as in wpctl (a route mute does not show in the
  node's own properties).
- `debian/control` recommends `pipewire-bin` (pw-dump).

**Changed**
- Settings no longer starts the shell's `AudioService`; the Sound page
  has its own `SoundController`.

**Tests:** `test/core/audio/pipewire_test.dart` (fixture shaped like the
VM's `pw-dump`: defaults, cubic volumes, route mute, streams, profiles,
malformed input, the exact wpctl calls, the page's device switch, mute,
profile menu and polling, slider writes). Checked on the Debian 13 VM:
output volume, microphone mute and unmute, a pw-play stream's volume (kept
by WirePlumber across restarts of the stream), and switching to an
output-only profile, after which the input disappears.

**Known issues**
- Reading every 2 seconds rather than subscribing (`pw-dump --monitor`).
- Moving one application to another device is not offered yet.
### Night light (branch `feature/night-light`)

**Added**
- **Settings › Display › Night light**: on/off, a warmth slider (6000 K to
  2500 K) and the hours it is on (from/to, may cross midnight). Each change
  is saved to `~/.config/tarsier/night-light.conf` and applied at once.
- `system/libexec/tarsier-night-light` and `tarsier-night-light.service`
  (part of `tarsier-session.target`) run **wlsunset** over
  `wlr-gamma-control` with fixed sunset/sunrise times and a 30-minute
  transition. The script parses the file with `sed` (never sources it) and
  exits cleanly when night light is off, the hours are equal, or wlsunset is
  missing. Settings restarts the unit after every change.
- `debian/control` recommends `wlsunset`; the live image includes it.
  Without it the section says what to install.

**Fixed**
- Display page: virtual outputs no longer show "(null) (null) (Virtual-1)";
  wlroots' `(null)` placeholders for make and model are hidden.
- The time and date pickers have the same 8 px corners as other dialogs.

**Tests:** `test/core/display/night_light_test.dart` (file format, clamping,
the warm period across midnight, saving and the unit restart, the
section's states), `outputs_test.dart`, `theme_shapes_test.dart`. Checked on
the Debian 13 VM: the switch starts and stops wlsunset ("setting
temperature on output to 3000 K"), the slider and the time picker rewrite
the file and restart it.

**Known issues**
- The VirtualBox screenshot does not show the gamma ramp, so the colour
  change itself was only confirmed through wlsunset's log.

### Workspaces (branch `feature/workspaces`)

**Added**
- **Four workspaces** (labwc virtual desktops, `system/labwc/rc.xml`):
  Super+1…4 goes to one, Super+Shift+1…4 moves the active window there
  (and follows it), Ctrl+Super+Left/Right steps through them, wrapping.
- **Workspace switcher in the taskbar**, next to the overview button: one
  button per workspace, the current one filled with the accent; a click
  switches, and scrolling over it steps to the previous or next one. A
  workspace that needs attention has a dot. Screen readers hear "Workspace
  2" and whether it is the current one. Hidden with fewer than two.
- It follows the compositor through **ext-workspace-v1** (labwc 0.8.3+):
  `linux/workspaces.cc` binds the protocol (XML vendored from
  wayland-protocols 1.44, `linux/protocols/ext-workspace-v1.xml`) and sends
  the whole list after each atomic update over `io.tarsier/workspaces`;
  `WorkspaceService` drops hidden workspaces and keeps the compositor's
  order. Without the protocol (other compositors, the window backend) the
  switcher stays hidden.

**Known issues**
- The taskbar lists the windows of every workspace: ext-workspace-v1 does not
  say which workspace a window is on. Clicking a window on another workspace
  switches to it (labwc does this when activating a window).

**Tests:** `test/core/workspaces/workspaces_test.dart` (wire format, ordering,
stepping, the service, the switcher's clicks, scrolling and semantics).
Checked on the Debian 13 VM: keys, clicks, moving a window, stepping.

### Known issues from the VM run, fixed (branch `feature/known-issues`)

All checked on the Debian 13 VM. That VM now has a virtual sound card and a
simulated Wi-Fi network (`tool/hwsim-test-ap`, below), so audio, speech
and Wi-Fi are tested there too.

**Fixed**
- **Keyboard focus was hard to see** on rows, tiles and buttons (Flutter's
  default is a 12 % grey tint). Focused rows and tiles get an accent tint
  (24 %, 40 % with high contrast); focused buttons and quick settings tiles
  get a 2 px outline in the text colour, which shows on the accent fill too.
- **Quick settings tiles cut off their labels** with large text ("Do not
  disturb" at 1.5×). Tiles grow taller instead, and a label longer than two
  lines ends with an ellipsis.
- **Settings › Tab order jumped** between sidebar rows and page rows at the
  same height. The sidebar and the page are separate focus groups: Tab walks
  all of the sidebar, in order, then the page.
- **The launcher and quick settings headers showed the login name.** They show
  the real name from the account (passwd GECOS, which Settings › Users
  writes), re-read when it changes, with the login name below it.
- **logind's LockedHint stayed "no"** while the screen was locked.
  `tarsier-lock` sets it once swaylock has locked the screen, and a watcher
  clears it when swaylock exits (new dependency: `procps`, for `pidwait`).
- **Escape did not close a panel opened with the pointer** (or the welcome
  screen): nothing in the shell had keyboard focus. The shell takes the focus
  when a panel opens without focusing anything itself.
- **The launcher stayed open over a new window** (Super+I with the launcher
  open): while a panel is open the shell holds the keyboard, so labwc never
  activates the new window. A window that appears or becomes active now
  closes the panels.
- **A Wi-Fi network showed "Connected" while still connecting**, also with a
  wrong password: NetworkManager sets the active access point as soon as it
  starts associating. A network counts as connected once its device is
  activated, and the row says "Connecting…" meanwhile.

**Not bugs**
- *Slow shutdown*: shutdown takes about 2 s. The delay came from the test's
  own `systemd-run --on-active` timer, which fires up to a minute late.
- *Orca was silent*: the VM had no sound card. With one, the speech goes
  from speech-dispatcher and espeak-ng through PipeWire to the sound card.

**Added**
- `tool/hwsim-test-ap`: a simulated WPA2 network (mac80211_hwsim, hostapd,
  dnsmasq in a network namespace) for testing the Wi-Fi pages without a
  Wi-Fi adapter.

**Tests:** `test/widgets/focus_visibility_test.dart` (focus outline and tint,
tiles with large text, real names); new cases in
`test/settings/settings_app_test.dart` (Tab order) and
`test/core/network/network_manager_client_test.dart` (connected only when
activated). 601 tests pass.

### Verified on Debian 13, and the fixes it needed (branch `feature/vm-verification`)

The package was built, linted and installed on a Debian 13.8 VirtualBox VM,
and the greeter, login and desktop session were exercised there.

**Fixed**
- **Building on Debian 13:** `desktop-file-validate` 0.28 rejects
  `DesktopNames` and the `Tarsier` desktop name in `OnlyShowIn`. The new
  `tool/validate-desktop-files` accepts those two deliberate deviations and
  fails on every other error (`make check-session`, the package workflow).
- **Lintian:** the plugin libraries carried the build machine's RUNPATH
  (`…/linux/flutter/ephemeral`). `debian/rules` now strips every RUNPATH
  entry that is not `$ORIGIN` (new build dependency: `patchelf`). Overrides
  explain the Flutter engine's bundled freetype and libjpeg.
- **No GPU acceleration:** on a VM without 3D, wlroots cannot create its GLES
  renderer, so cage and labwc exited and the login screen never appeared.
  `tarsier-greeter` and `tarsier-session` retry with `WLR_RENDERER=pixman`
  (software rendering) when the compositor fails within 10 seconds.
- **Error every second on a new account:** `~/.config/dconf/user` exists only
  after the first settings write. The vendored gsettings client threw on the
  missing file, and the icon service's poll logged an uncaught error each
  second. A missing database now reads as empty, as in dconf, and the poll
  catches its errors (`packages/VENDORED.md`).
- **Taskbar:** the status icons and the clock were hard-coded blue; they use
  the theme's text colour.
- **Greeter:** the password screen shows the account's real name, as the
  user list does, with the login name below it.
- **25-second black screen after login:** on a machine without a Bluetooth
  adapter, the shell asked D-Bus to start bluetoothd and waited for the bus's
  activation timeout before showing anything. It now checks whether
  `org.bluez` is running (`Bus.hasOwner`) and never asks the bus to start it;
  systemd starts bluetoothd when an adapter is present.
- **No application icons:** SVG icons (most of Debian's application icons, in
  hicolor) were never drawn; their renderer was a stub left from upstream.
  They are now drawn with `flutter_svg` (new dependency, MIT; it brings
  `vector_graphics`, BSD-3, and `path_parsing`, MIT). Files are capped at
  4 MiB, also after `.svgz` decompression, because icon themes are also read
  from the user's own `~/.local/share/icons`.
- **Language packs:** a missing `/usr/share/locale-langpack` (Ubuntu only)
  no longer makes the service fail at startup.
- **The shell ignored text size, reduce motion and high contrast:** the window
  layout gave the taskbar, the panels and every window a fresh `MediaQuery`
  holding only a size, which dropped the accessibility settings applied above
  it. It now changes only the size (`lib/utils/wm/layout.dart`).
- **Icons that Adwaita 47+ keeps only as symbolic** (`preferences-system`,
  `dialog-information`…) were blank in the taskbar, in notifications and in
  labwc's title bars. The icon lookup falls back to `<name>-symbolic`, as GTK
  does. The package and the live image also install
  `adwaita-icon-theme-legacy` (Recommends), which has the full-colour icons.
- **No icon came from the selected icon theme itself.** The icon service
  loaded only the themes it inherits (and hicolor), never the root theme, so
  every Adwaita icon was missed. It now loads the root theme first.
- **labwc title bars** showed labwc's own logo instead of the app icon: labwc
  now uses the Adwaita icon theme, with `application-x-executable` as the
  fallback (`system/labwc/rc.xml`).
- **Settings › Users dialogs:** the stacked password fields touched each
  other; they have a 12 px gap.

**Checked on the VM, working:** quick settings (real volume and battery,
keyboard focus, do not disturb with its taskbar icon), notifications
(popup and count), Settings (network status, Accessibility, Users, a password
dialog), accessibility settings changed with `gsettings` applying live,
Super+Alt+S starting and stopping Orca, Super+L locking with swaylock (wrong
password rejected, right one unlocks), Super+A and Super+I, app icons in the taskbar and title bars, the shell
scaling its text with the text-size setting, 8 px dialog corners and 6 px
button corners.

**Changed**
- **Text fields are filled boxes** everywhere (shell, greeter, Settings and
  the bundled apps): no underline or resting border, and the label sits
  inside the box as a placeholder instead of floating above it. Focus draws a
  2 px accent outline so the keyboard focus stays visible; high contrast also
  outlines the resting box. `ZenitTextField` follows the same theme. The
  greeter's fields have a person or lock icon.
  - Flutter hides a never-floating label while the field has focus, which
    left the autofocused login field blank. Every labelled field therefore
    also gives the same text as `hintText`, which stays until the user types.
    The label remains the field's name for screen readers.
  - A dropdown always shows its value, so its label would never be seen. The
    Wi-Fi dialog's dropdowns get a fixed caption above the box instead
    (`FieldCaption`).
  - The Server domain and Wallpaper URL fields show the field name at rest and
    an example once focused.
- **Corners:** dialogs have the windows' 8 px corner radius (labwc's
  `cornerRadius`) instead of Material's 28 px, and buttons (filled, elevated,
  outlined, text and segmented) have 6 px corners instead of a pill shape.
  Set once in `tarsierTheme()`; the shell's informational dialog no longer
  overrides it.

**Tests:** `test/vendored/gvariant_database_test.dart`,
`test/widgets/text_field_style_test.dart`, `test/widgets/svg_icon_test.dart`,
`test/widgets/wm_layout_media_query_test.dart`,
`test/widgets/theme_shapes_test.dart`, new cases in
`test/core/bluetooth/bluez_client_test.dart`.

### Project links and name (branch `feature/repo-links`)

- Every project link points to https://github.com/TarsierLabs/pangolin_desktop,
  and the project is called Tarsier OS:
  - CONTRIBUTING and the Code of Conduct are rewritten for Tarsier OS: issues,
    pull requests and private security advisories on the TarsierLabs
    repository, instead of the dahliaOS Discord, Telegram, Crowdin, donation
    page and integrity address;
  - the issue template links to the docs and to private security reports;
  - FUNDING.yml (dahliaOS's Open Collective) is removed;
  - the web workflow no longer publishes to `web.dahliaos.io`;
  - the locale workflow commits as `github-actions[bot]`, not as dahliaOS's bot;
  - `crowdin.yml` points at the real locale sources.
- The notification server identifies itself as `Tarsier` by `Tarsier OS`.
- Upstream attribution is unchanged: NOTICE, `debian/copyright`, copyright
  headers, the README and Settings › About still credit the dahliaOS authors.

### M8.2 — Accessibility (branch `feature/m8.2-accessibility`)

**Implemented**
- **Settings › Accessibility:** text size (100–200 %), high contrast, reduce
  motion and screen reader. The values are the desktop's standard GSettings
  keys, so GTK apps, Orca and the portal follow them too. A change made
  anywhere (Settings, `gsettings`, another control panel) applies at once to
  the shell, the greeter and every bundled app. See `docs/ACCESSIBILITY.md`.
- **Contrast-checked theme:** `tarsierTheme()` adjusts the accent's
  lightness until accent text and text on accent buttons reach 4.5:1 (WCAG
  AA), or 7:1 in high contrast, which also uses pure black or white
  surfaces. It also fixes zenit's dark theme, which put light text on light
  accents. The brand green becomes slightly darker in light mode and lighter
  in dark mode.
- **Reduced motion:** overlays, window docking, notifications, taskbar
  indicators, the tray arrow, quick settings and the greeter card appear
  without animation.
- **Labels and keyboard:**
  - taskbar buttons take keyboard focus (with a focus ring), open with
    Enter or Space, and are announced with their name and whether their
    panel is open;
  - icon-only buttons in quick settings, the launcher and window title bars
    have names;
  - sliders are named, and toggles are announced as switches;
  - Escape closes the open panels while the shell has focus.
- **Screen reader:** `tarsier-screen-reader.service` runs Orca while the
  setting is on, and Super+Alt+S toggles it.
- **Desktop portal:** `tarsier-portals.conf` uses the GTK backend for
  Settings and file choosers, and wlroots for screen capture.
- **Large text:** Settings' sidebar widens with the text size, and list
  descriptions wrap instead of being cut off with an ellipsis.

**Removed:** four buttons that did nothing: Settings and "more" on launcher
tiles, and the help icons on two quick-settings pages.

**Fixed:** the notification queue called `super.didChangeDependencies()`
only the first time.

**Files**
- New:
  - `lib/core/accessibility/accessibility_prefs.dart`
  - `lib/widgets/accessibility_scope.dart`
  - `lib/widgets/branding/tarsier_theme.dart`
  - `lib/settings/pages/accessibility_page.dart`
  - `system/libexec/tarsier-screen-reader`
  - `system/systemd/user/tarsier-screen-reader.service`
  - `system/portals/tarsier-portals.conf`
  - `docs/ACCESSIBILITY.md`
  - `test/core/accessibility/accessibility_prefs_test.dart`
  - `test/widgets/accessibility_test.dart`
- Changed:
  - `lib/main.dart`, the five app entry points, and `greeter_app.dart` and
    `greeter_view.dart`;
  - the shell: `services/shell.dart`, `components/shell/{shell,effects}.dart`,
    `utils/wm/layout.dart`, the taskbar, quick settings, notifications,
    launcher, window toolbar and keyboard overlay;
  - `widgets/quick_button.dart`, `settings/{backends,settings_app}.dart`;
  - `system/labwc/rc.xml`, `tarsier-session.target`, `Makefile`,
    `debian/control`, the live ISO package list;
  - `tool/screenshots/render_screens_test.dart`;
  - the roadmap, gap analysis and security audit (S-27).

**Dependencies**
- Depends: `gsettings-desktop-schemas`, and
  `dconf-gsettings-backend | gsettings-backend`.
- Recommends: `xdg-desktop-portal-gtk`, `orca`, `at-spi2-core`.
- All of them are in the live ISO.

**Tests:** 568 passed, 5 skipped (50 new). The new tests cover:
- the GSettings store: keys, changed-only writes, missing schemas and change
  events;
- contrast for every built-in accent, in light and dark, normal and high
  contrast;
- the scope, applied live;
- the Settings page, including Flutter's text-contrast and
  labelled-tap-target guidelines in light, dark, high contrast and 200 %
  text;
- the same guidelines on both greeter screens.

`flutter analyze` shows only the 5 known warnings. The web build succeeds.

**Known issues**
- **Not checked on a VM yet:** Orca with labwc, the portal, and live
  changes in GTK apps. The exit checks are in the roadmap.
- **English only:** the new labels are not in the vendored locale files.
- **Login screen:** it follows the system's dconf defaults but has no
  toggles, and no screen reader (cage has no key bindings).
- **Bundled apps:** their own icon buttons have not had an Orca walkthrough.
### Branding — the Tarsier visual identity, in green (branch `feature/branding-green`)

**Implemented**
- **Logo:** a tarsier face (ears, large amber eyes, small nose) on a green
  rounded square. It is defined once in
  `lib/widgets/branding/tarsier_logo.dart`, which provides:
  - `TarsierLogo`, a vector widget;
  - `TarsierLockup`, the logo with the wordmark;
  - a PNG painter;
  - an SVG writer;
  - `TarsierColors`, the palette.
- **Icon theme:** `tarsier` in hicolor (16–512 px and scalable), installed by
  `make install-session`. The installer's launcher uses it.
- **Wallpapers:** four new 4K wallpapers: Canopy (the default), Canopy
  Light, Leaves, and Bohol. Bohol shows the Chocolate Hills of Bohol, home of
  the Philippine tarsier: haystack hills with chocolate-brown tops in the
  morning mist.
  - The dahliaOS wallpapers (`lucerne.png`, `modern.png`) are removed. A
    saved setting that names one falls back to the default, and the
    picker's history leaves them out.
  - `tarsier-wallpaper` falls back to the default inside the shell bundle,
    so a missing user choice no longer leaves a plain colour. Before, it
    named a file that nothing installed.
- **Green theme:**
  - new accounts get the green accent (`#078D48`) by default, instead of
    orange;
  - forest green (`#0B2A1C`) is the dark background of the login screen
    (which now shows the default wallpaper and the lockup), the boot splash
    (which now shows the logo, and has a green progress bar), the
    installer's sidebar and slideshow, and the lock screen (which has green
    rings);
  - labwc window decorations are tinted green, with a green active border
    and menu highlight.
- **Shell:**
  - the welcome screen shows the Tarsier lockup, a leaf image and Tarsier
    text, instead of the dahliaOS logo and the orange Pangolin code image;
  - the Flutter logo placeholders are replaced: by the Tarsier logo in the
    compact launcher, and by an account icon in quick settings.
- **Web demo:** Tarsier icons, favicon, manifest and page metadata (green
  theme colour; no dahliaOS links).
- **README** rewritten for Tarsier, with the upstream credit kept.
  **`docs/BRANDING.md`** documents the logo rules, the palette, the
  wallpapers and how to regenerate them.
- **Visual check without a VM:** `tool/screenshots/render_screens_test.dart`
  renders the login screen, the welcome card and Settings to PNG files. It
  found three problems, now fixed:
  - the welcome paragraph was cut off after one line, because the zenit
    theme ellipsizes text by default;
  - the welcome card asked for Roboto, which is not bundled; it now uses the
    theme's Inter;
  - the apps fell back to zenit's brighter green (`#00B26E`) until they
    reached the shell; they now fall back to the brand green.
- **Generator:** `tool/branding/render_branding_test.dart` renders every
  image with fixed seeds; two runs give byte-identical files. Run it with
  `flutter test tool/branding/render_branding_test.dart`.

**Files**
- Added:
  - `lib/widgets/branding/tarsier_logo.dart`;
  - `tool/branding/render_branding_test.dart`;
  - `test/widgets/branding_test.dart`;
  - `docs/BRANDING.md`;
  - `assets/images/logos/tarsier.png`;
  - `assets/images/wallpapers/tarsier-{canopy,canopy-light,leaves,bohol}.png`;
  - `system/icons/hicolor/**/tarsier.{png,svg}`;
  - `system/plymouth/tarsier/logo.png`.
- Modified:
  - `lib/core/wallpaper/local_wallpapers.dart`;
  - `lib/components/desktop/{wallpaper,wallpaper_picker}.dart`;
  - `lib/components/overlays/welcome_overlay.dart`;
  - `lib/components/overlays/launcher/compact_launcher_overlay.dart`;
  - `lib/components/overlays/quick_settings/quick_settings_overlay.dart`;
  - `lib/greeter/{greeter_view,greeter_app}.dart`;
  - `packages/dahlia/shared/lib/services/customization.dart` (the default
    accent and wallpaper; recorded in `packages/VENDORED.md`);
  - `system/libexec/tarsier-wallpaper`, `system/plymouth/tarsier/*`,
    `system/swaylock/config`, `system/themes/Tarsier/labwc/themerc`;
  - the Calamares branding and `tarsier-install.desktop`;
  - `web/*`, `Makefile`, `README.md`, `test/greeter/greeter_test.dart`;
  - the roadmap and the feature gap analysis.
- Removed:
  - `assets/images/logos/{dahliaOS-modern,dahliaOS-white,pangolin}.png`;
  - `assets/images/wallpapers/{lucerne,modern}.png`;
  - `assets/images/other/developer-{dark,white}.png`.

  The images in the bundle total about 3 MB less than before.

**Dependencies:** none new. The generator uses Roboto from the Flutter
SDK.

**Tests:**
- `flutter test`: 518 passed, 5 skipped. The new tests check:
  - the logo widget renders and is labelled;
  - the committed SVG matches the logo code;
  - every icon size exists;
  - the bundled wallpapers exist, and the defaults are Tarsier's;
  - every asset path in `lib/` exists.
- `flutter analyze`: only the 5 known warnings.
- `flutter build web` succeeds.

**Known issues**
- Not yet seen on the VM: the boot splash, the greeter, the installer, the
  lock screen and the window decorations.
- The internal `pangolin` package and binary names, the opt-in dahliaOS
  online wallpaper source, and upstream locale strings that name dahliaOS
  remain.
- Accounts that already saved an accent keep it.

### M8.1 — Security hardening and robustness (branch `feature/m8.1-hardening`)

**Implemented**
- **Images from D-Bus peers are validated** (S-26). Any session-bus client
  can send a notification `image-data` hint or a tray `IconPixmap`.
  - Before, sizes were not checked: wrong dimensions could freeze the shell
    in huge loops, or pass a too-short buffer to the image decoder. An empty
    pixmap list crashed the tray.
  - Now `rawImageFromNotification` and `parseTrayPixmap` (in
    `lib/services/dbus/image.dart`) check:
    - 8 bits per sample;
    - channels match the alpha flag;
    - each side is 1–1024 pixels;
    - the row stride is at least one row and at most 64 bytes of padding;
    - there is enough data.
  - Valid images are converted once to packed RGBA. Invalid ones are dropped,
    and the named or generic icon is shown instead.
  - A PNG icon that fails to decode shows the generic icon.
- **wlr-randr JSON:** fields of the wrong type, or non-finite numbers, count
  as missing instead of throwing a TypeError.
- **Uncaught errors are logged.** `installErrorHandlers()` (called from
  `setupLogger`) logs framework errors and uncaught asynchronous errors at
  SEVERE, as `[Unhandled]`. Before, release builds lost them. Debug builds
  still show Flutter's error output.
- **Fuzz tests** (`test/fuzz/untrusted_input_fuzz_test.dart`):
  - inputs are seeded mutations of valid samples, plus random text and bytes;
  - targets:
    - 32 parsers of files, command output and D-Bus data;
    - the greetd frame decoder;
    - the image checks;
  - a parser may refuse input, but it must not crash.
    `TARSIER_FUZZ_ITERATIONS` sets the run length; the default is 400 per
    parser.
  - `shell_dbus_test` sends 2,000 random calls, property reads and writes to
    `io.tarsier.Shell`.
- **Vendored packages reviewed** (S-10 resolved):
  - `packages/VENDORED.md` records each package's upstream, version and
    licence, and the local changes;
  - `tool/audit-vendored` (`make check-vendored`, and a CI step) fails when
    an unreviewed vendored file uses processes, FFI, sockets or HTTP.
- **Fix in the vendored dbus.dart:** when `DBUS_SESSION_BUS_ADDRESS` is
  unset, the session bus is found through `XDG_RUNTIME_DIR`. Upstream read
  `XDG_USER_DIR`, which is never set.

**Files**
- Added:
  - `test/fuzz/untrusted_input_fuzz_test.dart`;
  - `test/utils/error_handlers_test.dart`;
  - `packages/VENDORED.md`;
  - `tool/audit-vendored`.
- Modified:
  - `lib/services/dbus/{image,status_item}.dart`,
    `lib/services/notifications.dart`;
  - `lib/widgets/dbus/image.dart`, `lib/core/display/outputs.dart`,
    `lib/utils/other/logging.dart`;
  - `packages/dbus.dart/lib/src/dbus_client.dart`;
  - `test/services/shell_dbus_test.dart`;
  - `Makefile`, `.github/workflows/dart.yml`;
  - the roadmap (M8 is now M8.1–M8.3, with exit checks), the feature gap
    analysis and the security audit (S-10, S-26).
- Removed: none (two copies of an unchecked image converter were removed
  from the code).

**Dependencies:** none new.

**Tests:**
- `flutter test`: 512 passed, 5 skipped;
- the fuzz suite also passes with `TARSIER_FUZZ_ITERATIONS=5000`;
- `flutter analyze`: only the 5 known warnings;
- `flutter build web` succeeds;
- `tool/audit-vendored` passes, and was checked to fail on a file that
  calls `Process.run`.

**Known issues**
- The fuzzing is seeded random mutation, not coverage-guided.
- The `yatl_flutter` licence file is an unfilled template. Upstream must
  confirm it before a stable release.
- Upstream security fixes to vendored packages are tracked by hand.
- Nothing has been verified on the VM yet (see the M8.1 exit checks).

### M7.3 — Installer, signed APT repository and release signing (branch `feature/m7.3-installer-repo`)

This completes M7. The installer and the repository are checked in CI
only; installing needs a VM.

**Implemented**
- **Installer** in the live ISO: **Install Tarsier** starts Calamares
  with Tarsier branding (logo, colours, a slideshow, the version filled in
  by `build-iso`):
  - pages: welcome, language and time zone, keyboard, disk, user, summary.
    Disk can be erased (ext4, btrfs or xfs, optional encryption), shared
    alongside another system, or partitioned manually;
  - the first user is an administrator (`sudo`); root stays locked; there
    is no automatic login;
  - the live image is copied to the disk, and the live packages (live-boot,
    live-config, Calamares) are removed;
  - GRUB gets `quiet splash`. `finish-install`, run in the new system:
    - installs the GRUB package for the machine (`grub-efi-amd64` or
      `grub-pc`, stored in the image by a build hook), so kernel and GRUB
      updates keep the boot loader current;
    - adds Debian's signed shim and the removable `\EFI\BOOT\BOOTX64.EFI`
      for Secure Boot;
    - sets the login screen and removes the installer;
  - nothing is downloaded and no network request is made (no GeoIP).
- **Keyboard layout from the system.** `tarsier-labwc-config` and
  `tarsier-greeter` use `/etc/default/keyboard` (written by the installer)
  until the user picks a layout in Settings. The file is parsed and
  checked, never sourced.
- **Signed APT repository:**
  - `distro/publish-repo` adds packages with reprepro (trixie/main, amd64
    and arm64), signs the index and checks the signature with only the
    exported key, and writes `tarsier-archive-keyring.gpg`;
  - `distro/repo-sources` prints the deb822 source, with `Signed-By` and
    https only;
  - `build-iso` puts the repository into the image when given
    `TARSIER_REPO_URL` and `TARSIER_REPO_KEYRING`.
- **Release signing:**
  - `distro/sign-release` writes and signs `SHA256SUMS` (a detached,
    armoured signature, `SHA256SUMS.gpg`);
  - `tool/tarsier-version --tag` names the git tag (`2027.01~rc1` →
    `v2027.01-rc1`);
  - the **Release** workflow (`release.yml`) runs on `v*` tags. It refuses
    a tag that does not match the changelog, builds the packages and the
    ISO, and creates a draft GitHub release with an unsigned `SHA256SUMS`.
    Maintainers sign offline; no key is ever stored in CI.
- **CI:**
  - the package workflow builds a repository with a throw-away key and
    checks that APT accepts it, offers the packages from it, and refuses
    it once its index is changed. It also checks that signed checksums
    verify;
  - the ISO workflow checks the installer files, both stored GRUB
    packages, the signed shim, that the version is filled in, and that
    every Calamares file is valid YAML;
  - `make check-session` also syntax-checks the `distro/` scripts and runs
    the new keyboard tests.

**Files**
- Added:
  - `distro/{publish-repo,repo-sources,sign-release}`;
  - `distro/live/config/hooks/normal/9100-installer-grub.hook.chroot`;
  - `distro/live/config/includes.chroot/etc/calamares/`: `settings.conf`,
    15 module configurations, and the branding (`branding.desc`,
    `show.qml`, `logo.png`, `welcome.png`);
  - `distro/live/config/includes.chroot/usr/local/bin/tarsier-install`;
  - `distro/live/config/includes.chroot/usr/local/lib/tarsier-installer/finish-install`;
  - `distro/live/config/includes.chroot/usr/share/applications/tarsier-install.desktop`;
  - `.github/workflows/release.yml`;
  - `tool/test-labwc-config`.
- Modified:
  - `distro/build-iso`, `distro/live/config/package-lists/tarsier.list.chroot`;
  - `system/libexec/{tarsier-labwc-config,tarsier-greeter}`;
  - `tool/{tarsier-version,test-tarsier-version}`, `Makefile`;
  - `.github/workflows/{package,iso}.yml`;
  - `distro/README.md`, `system/README.md`, `docs/RELEASING.md`, the
    roadmap, the feature gap analysis and the security audit (S-25).
- Removed: none.

**Dependencies:** no new Dart packages. The image adds calamares, GRUB
for BIOS and UEFI (signed), shim-signed, efibootmgr, cryptsetup, and the
btrfs and xfs tools. Publishing needs reprepro and gnupg.

**Tests:** the keyboard tests (7 cases) and the version tool's tag tests
pass locally with `sh`. The Calamares and workflow YAML parses. The
repository and signing checks run in CI only, because there is no `gpg`
on the development machine.

**Known issues**
- There is no project signing key or repository host yet: the repository
  is not published and the ISO is built without it.
- The installer logo is a placeholder monogram.
- There is no recovery mode, OEM install or arm64 image.
- The ISO may pass GitHub's 2 GiB release file limit; then it must be
  hosted elsewhere.

### M7.2 — Live ISO, login screen and boot splash (branch `feature/m7.2-live-iso`)

The ISO build is checked in CI only; booting it needs a VM.

**Implemented**
- **Tarsier greeter** (`pangolin_desktop --greeter`), a Flutter login
  screen for greetd:
  - `lib/core/greetd/greetd.dart`: the greetd IPC protocol (length-prefixed
    JSON over `GREETD_SOCK`), with frame reassembly, a 64 KB message limit
    and `create_session` / `post_auth_message_response` / `start_session` /
    `cancel_session`;
  - `lib/core/greetd/login_sessions.dart`: Wayland sessions from
    `/usr/local/share/wayland-sessions` and `/usr/share/wayland-sessions`
    (Hidden entries respected, Exec parsed into an argv list, Tarsier
    first);
  - `lib/greeter/`: the user list from accountsservice (or a user name
    field). PAM's prompts are shown as asked (secret or visible); info
    and error messages are shown and acknowledged. A wrong password asks
    again for the same user. Then the session choice, Restart and Shut
    Down through logind, and a clock. Once greetd accepts the session,
    the greeter exits so greetd can start it;
  - native: a `--greeter` mode (`io.tarsier.Greeter`, full screen) in the
    app table;
  - `system/libexec/tarsier-greeter` runs it in cage;
    `system/greetd/config.toml` (installed to `/usr/share/tarsier/greetd/`)
    configures greetd for it, as `_greetd`.
- **Boot splash** `plymouth-theme-tarsier` (new binary package, arch all):
  a Plymouth script theme with the name, a progress bar, password and
  question prompts for encrypted disks, and boot messages.
  `make install-plymouth`.
- **Live ISO** (`distro/`): a live-build configuration for Debian 13,
  amd64:
  - BIOS boot through isolinux, UEFI boot through Debian's signed shim and
    GRUB (Secure Boot);
  - `quiet splash` with the Tarsier theme;
  - greetd enabled; the live user is logged in once, and the greeter
    appears after logging out;
  - the session services, common firmware and Firefox.
  `distro/build-iso DEB_DIR [OUT_DIR]` builds it and writes `SHA256SUMS`.
- **CI:**
  - the package job is now the reusable workflow `package.yml`. It builds,
    lints, installs and removes both packages, and checks the greeter
    files and that the theme is listed;
  - a new workflow, **Live ISO** (`iso.yml`), runs when `distro/`,
    `debian/` or `system/` change, or on demand. It builds the ISO in a
    privileged Debian 13 container and checks:
    - that `bootx64.efi` is shim signed by Microsoft's UEFI CA;
    - the GRUB, isolinux, kernel, initramfs and image files;
    - the shell, greeter, theme, greetd configuration and enabled
      greetd in the image.
    It uploads the ISO for 7 days.
- `tarsier-desktop` suggests greetd, cage and the theme. They are not
  recommended, because greetd would compete with an installed display
  manager.

**Files**
- Added:
  - `lib/core/greetd/{greetd,login_sessions}.dart`;
  - `lib/greeter/{greeter_controller,greeter_view,greeter_app}.dart`;
  - `system/libexec/tarsier-greeter`, `system/greetd/config.toml`;
  - `system/plymouth/tarsier/` (`tarsier.plymouth`, `tarsier.script`, two
    PNGs);
  - `distro/` (`build-iso`, `README.md`, `live/auto/{config,clean}`,
    `live/config/package-lists/tarsier.list.chroot`,
    `live/config/includes.chroot/etc/greetd/config.toml`,
    `live/config/hooks/normal/9000-tarsier.hook.chroot`);
  - `.github/workflows/{package,iso}.yml`;
  - `test/core/greetd/greetd_test.dart`, `test/greeter/greeter_test.dart`.
- Modified:
  - `lib/main.dart`, `linux/my_application.{h,cc}`, `linux/main.cc`;
  - `debian/{control,rules,changelog,README.source}`, `Makefile`,
    `.gitattributes` (PNG is binary), `.github/workflows/dart.yml`;
  - `system/README.md`, `docs/RELEASING.md`, the roadmap, the feature gap
    analysis and the security audit (S-24).
- Removed: none.

**Dependencies:** no new Dart packages. At runtime: greetd and cage for
the greeter; plymouth and plymouth-label for the theme; live-build to
build the ISO.

**Tests:** 20 new tests for the protocol, session files, controller flows
and greeter screens. The UNIX socket test runs on Linux only, so it is
skipped on Windows.

**Known issues**
- The greeter does not remember the last user or session, and has no
  avatars, keyboard layout switch or accessibility options.
- The Plymouth script is not tested locally; it is checked only by
  booting.
- The ISO is amd64 only; it has no installer (M7.3) and no rescue mode.
- The live user has passwordless sudo, as on Debian's own live images.

### M7.1 — Debian package and versioning (branch `feature/m7.1-packaging`)

First part of M7 (distribution). The package build is checked in CI only;
it still needs verification on a Debian 13 VM.

**Implemented**
- **`tarsier-desktop` Debian package** (`debian/`, debhelper 13,
  Debian-native, amd64 and arm64):
  - `debian/rules` builds the Linux bundle with
    `TARSIER_REQUIRE_LAYER_SHELL=1` (or packages one built beforehand) and
    installs it with `make install-session`, so the package and a
    development install are the same;
  - library dependencies come from the bundle (`dh_shlibdeps` with the
    bundle's private `lib/`). The package also depends on labwc, swaybg,
    swayidle, swaylock, wlopm, wlr-randr, `dbus-user-session` and a polkit
    agent, and recommends PipeWire, NetworkManager, BlueZ, accountsservice,
    PackageKit, firewalld, Flatpak and foot;
  - no maintainer scripts, setuid files or system services;
  - `debian/copyright` (DEP-5) covers the dahliaOS and Tarsier code and the
    vendored packages; `debian/README.source` explains the build.
- **Versions `YYYY.MM`** (`docs/RELEASING.md`): fix releases `YYYY.MM.N`,
  candidates `~rcN`, snapshots `~devN`. `tool/tarsier-version` checks and
  prints the version from `debian/changelog`; `--release` refuses
  snapshots and `UNRELEASED`. The first version is `2026.12~dev1`.
- `make version`, `make check-version`, `make deb`.
- **CI job "Debian package (Debian 13)"** in a `debian:trixie` container:
  it builds the package, runs lintian (fails on errors), installs it with
  its Depends only, checks that the shell has no missing libraries and
  links gtk-layer-shell, validates the desktop files, then removes the
  package and checks that its files are gone. The `.deb` is uploaded as a
  build artifact.
- `NOTICE` credits the dahliaOS authors and lists the vendored packages'
  licences. `make install-session` installs it.
- Settings › About › **Open-source licences** shows the licences of
  everything the shell is built from.

**Files**
- Added:
  - `debian/`: `control`, `rules`, `changelog`, `copyright`,
    `source/format`, `README.source`, `tarsier-desktop.lintian-overrides`;
  - `tool/tarsier-version`, `tool/test-tarsier-version`;
  - `NOTICE`, `docs/RELEASING.md`.
- Modified:
  - `Makefile`, `.github/workflows/dart.yml`, `.gitattributes`,
    `.gitignore`;
  - `lib/settings/pages/about_page.dart`,
    `test/settings/settings_app_test.dart`;
  - `system/README.md`, the roadmap, the feature gap analysis and the
    security audit (S-23).
- Removed: none.

**Dependencies:** none for the app. Building the package needs
`debhelper`, `dpkg-dev` and the Flutter SDK.

**Tests:** the version tool's 17 checks pass (run with `sh`). A widget test
covers the licence page. The package itself is built and tested only in
CI, because there is no Debian build machine locally.

**Known issues**
- The maintainer address is a placeholder (`maintainers@tarsier.invalid`);
  CI suppresses lintian's `bogus-mail-host` for it. Set a real address
  before publishing packages.
- The package cannot be built in a clean chroot (sbuild), because Flutter
  is not in Debian.
- No man pages yet: lintian warns `no-manual-page`.
- The shell binary is still called `pangolin_desktop`.

### M6.3 — Update notifications (branch `feature/m6.3-update-notifications`)

This completes M6. All three parts still need verification on Debian 13 +
labwc.

**Implemented**
- **Update notifier in the shell** (`lib/core/updates/update_notifier.dart`,
  `lib/services/update_notifier.dart`):
  - the first check runs 5 minutes after login, then one every 6 hours,
    plus one 30 seconds after PackageKit's `UpdatesChanged` signal;
  - the package lists are refreshed at most once a day. The refresh is
    **non-interactive**, so a background check never shows a password
    prompt;
  - the notice says "Software updates available" or "Security updates
    available", with the number of updates and of security fixes. Clicking
    it, or **View Updates**, opens Settings › Updates and closes the
    notice;
  - the user is told once per set of updates: only updates not shown
    before cause a new notice, also across sessions. The state is kept in
    `$XDG_STATE_HOME/tarsier/update-notifier` and written atomically.
    Nothing is shown while updates already wait for the next restart;
  - without PackageKit the notifier stays off. Failures are logged, never
    shown.
- **Second launch of a unique app hands over its arguments.**
  `tarsier-settings --page=updates` with Settings already open now switches
  the open window to Updates. Before, it only raised the window. This uses
  a native `arguments` GAction, `tarsier_window_guard_send_arguments`, and
  `AppWindow.onArguments`.
- `ApplicationService.startApp(id, arguments:)` and
  `AppLauncher.launch(..., arguments:)`: arguments are appended to the
  `Exec` command as they are.
- `ShellNotification.closeOnAction`.
- PackageKit `refresh` and `getUpdates` take `interactive`, which sets the
  hint and the D-Bus interactive-authorization flag.

**Files**
- New:
  - `lib/core/updates/update_notifier.dart`, `lib/services/update_notifier.dart`;
  - tests: `test/core/updates/update_notifier_test.dart`.
- Modified:
  - `lib/core/updates/packagekit.dart`, `lib/core/launcher/app_launcher.dart`;
  - `lib/services/{application,app_window,notifications}.dart`;
  - `lib/settings/settings_app.dart`, `lib/main.dart`;
  - `linux/{my_application.cc,window_guard.cc,window_guard.h}`;
  - tests: `test/core/launcher/app_launcher_test.dart`,
    `test/settings/settings_app_test.dart`;
  - `system/README.md`;
  - docs.
- Removed: none.

**Dependencies**
- None new.

**Tests**
- 456 passed, 4 skipped (the earlier skips). The new tests cover:
  - the notice texts;
  - the first check: a non-interactive refresh (hints and flags), one
    notice, the saved state;
  - no repeat for the same updates, a refresh again after a day, a new
    notice for new updates, and the state forgotten once updates are
    installed;
  - nothing while an offline update is prepared;
  - a failed refresh still checks, and is not retried for a day;
  - no PackageKit;
  - the schedule (delay, then `UpdatesChanged` without refresh, nothing
    after stop);
  - the state file: round trip, broken lines, XDG path;
  - the notification's actions open Updates and close it;
  - `pageFromArgs`;
  - `AppWindow` arguments, and Settings switching page on a second
    launch;
  - launcher arguments that are not expanded.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK.
- Not verified: the native GAction path (CI compiles it) and the
  notifications on Debian 13.

**Known issues**
- Flatpak updates are not part of the notice; Software shows them.
- No setting to turn the notices off or change how often they come.

**Remaining:**
- The M5–M6 exit checks on Debian 13 + labwc; then M7 (distribution).

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
 `feature/m6.2-software`)

**Implemented**
- **Software** (`tarsier-software`, `pangolin_desktop --software`, app id
  `io.tarsier.Software`, one window): one search over Debian packages
  (PackageKit) and Flatpak apps (the `flatpak` command):
  - results from both sources together (2 or more characters, at most 50
    per source). Debian names rank exact, then prefix matches first; an
    installed Flatpak app shows where it is installed. If one source
    fails, its error is shown and the other's results stay;
  - details: description, homepage, licence and size (PackageKit
    `GetDetails`, both signal forms), or the Flatpak app id and source;
  - **Debian install and remove are simulated first**: a dialog lists what
    would be installed, updated and removed, and only Confirm runs the
    real transaction (trusted packages only; removal takes dependent
    packages, never auto-removes). A removal that would take away a
    package the system needs (apt, dpkg, libc6, systemd, dbus, sudo,
    polkitd, PackageKit, NetworkManager, labwc, `linux-image-*`, `grub-*`,
    `tarsier-*`, …) is refused, both in the dialog and in the client;
  - **Flatpak**: install into the user installation when the remote is
    configured there (no password), else system-wide (polkit); remove from
    the installation the app is in; Installed tab with update marks and
    Update All; **Add Flathub** for the user when no remote exists;
  - one change at a time, with progress (PackageKit status, package and
    percent; flatpak's progress lines) and Cancel; the lists refresh
    afterwards.
- `ProcessStarter` (`lib/core/process/process_starter.dart`): processes with
  streamed output, split at `\n`, `\r\n` and `\r`, and terminate. Like
  `ProcessRunner`, never a shell.

**Files**
- New:
  - `lib/core/process/process_starter.dart`, `lib/core/software/flatpak.dart`;
  - `lib/software/{software_app,software_controller,software_view}.dart`;
  - `system/bin/tarsier-software`, `system/applications/io.tarsier.Software.desktop`;
  - tests: `test/core/software/flatpak_test.dart`, `test/software/software_test.dart`.
- Modified:
  - `lib/core/updates/packagekit.dart` (search, details, simulate, install,
    remove, protected packages), `test/core/updates/packagekit_test.dart`;
  - `lib/main.dart`, `linux/{main.cc,my_application.cc,my_application.h}`;
  - `Makefile`, `system/README.md`;
  - docs.
- Removed: none.

**Dependencies**
- None new in Dart.
- Runtime, recommended: `flatpak` (and `packagekit`, from M6.1). Both are
  optional; with neither, Software says what to install.

**Tests**
- 441 passed, 4 skipped (the earlier skips). The new tests cover:
  - Flatpak: id and remote validation, progress parsing, column parsing,
    not installed, `--` before the search text, installations of apps and
    remotes, updates, stderr errors, install/uninstall/update argv,
    invalid input refused before anything runs, a failed install's
    message, cancel terminating the process, Add Flathub;
  - line splitting across chunks;
  - PackageKit: SearchNames filter and de-duplication, both Details
    forms, simulate-then-install flags, remove simulating first with
    allow-deps and no autoremove, protected-package refusal (the real
    removal never runs), the protected list;
  - controller: start, merged and ranked search, a failing source, user
    vs system installation, plan then install, protected item refused,
    failures, Add Flathub;
  - view: nothing available, search and install through the plan dialog
    (bash's Remove disabled), Installed tab and Update All, Flathub banner.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK. `sh -n system/bin/tarsier-software`: OK.
- Not verified: against real PackageKit (aptcc) and flatpak 1.16 on
  Debian 13. The flatpak `--columns` output and PackageKit's simulate
  `Package` infos need that check.

**Known issues**
- No app icons, screenshots, ratings or categories (no AppStream reader
  yet); Debian results are packages, not apps.
- The Installed tab lists Flatpak apps only; installed Debian packages
  appear, marked, in search.
- Flatpak installs are not simulated (flatpak has no dry run); they need
  no password when installed for the user.
- Searching Debian takes a few seconds on a cold PackageKit cache.

**Remaining:**
- M6.3 update notifications.
- The M5–M6 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`, then
  `sudo apt install packagekit flatpak`.
 `feature/m6.1-updates-firewall`)

Scope: M6 is split into M6.1 (updates and firewall), M6.2 (Software
Center) and M6.3 (update notifications). M6.1 also settles
`tarsier-helper`: it is not needed, because every operation has a stock
daemon that checks polkit (see the roadmap).

**Implemented**
- **Settings › Updates**, through PackageKit (`lib/core/updates/packagekit.dart`):
  - at start, lists the updates PackageKit already knows of. Security
    updates come first and are counted; tapping one shows its description,
    changelog and CVEs;
  - Check for Updates refreshes the software sources, with progress
    (status, package, percent) and Cancel;
  - Restart & Install (recommended) downloads the updates, prepares an
    offline update and restarts; `pk-offline-update` installs it during the
    restart. Ready updates are offered on later visits, with Not Now;
  - Install Now installs while the system runs, then says whether a
    restart or sign-out is needed;
  - transactions are created with `interactive=true` and the locale, and
    only trusted (signed) packages are accepted;
  - without PackageKit, the page says how to install it.
- **Settings › Firewall**, through firewalld (`lib/core/firewall/firewalld.dart`):
  - not installed / off / on. Turning it on enables and starts
    `firewalld.service` (systemd, polkit) and waits for it. Turning it off
    asks first;
  - the zone for new connections, and the zones in use with their
    interfaces;
  - allowed services in the default zone. Each one is blocked with one
    click, or allowed from a searchable list with explanations of common
    services. Every change is made in the permanent and runtime
    configuration, so it applies now and after a reload;
  - "Block all network traffic" (panic mode), confirmed;
  - the page follows firewalld's signals.
- **Bus layer:** `BusObject.signal(interface, name)`, a stream of a signal's
  arguments, implemented in `DBusBus` and `FakeBus`. `FakeBus` also records
  structured calls and can simulate an uninstalled service.

**Files**
- New:
  - `lib/core/updates/packagekit.dart`, `lib/core/firewall/firewalld.dart`;
  - `lib/settings/updates_controller.dart`;
  - `lib/settings/pages/{updates_page,firewall_page}.dart`;
  - tests: `test/core/updates/packagekit_test.dart`,
    `test/core/firewall/firewalld_test.dart`,
    `test/settings/updates_firewall_pages_test.dart`.
- Modified:
  - `lib/core/dbus/bus.dart`, `test/core/fakes/fake_bus.dart`;
  - `lib/settings/{backends,settings_app}.dart`;
  - `test/settings/settings_app_test.dart`;
  - `system/README.md`;
  - docs.
- Removed: none.

**Dependencies**
- None new in Dart.
- Runtime, recommended: `packagekit` (includes offline updates) and
  `firewalld`. Both are optional: the pages explain what is missing.

**Tests**
- 410 passed, 4 skipped (the earlier skips). The new tests cover:
  - PackageKit:
    - package ids, the version and a missing daemon;
    - hints (`interactive=true`, locale) and the filter;
    - sorting by urgency;
    - update flags (only-trusted, only-download) and the strongest restart;
    - error text, cancellation, a transaction destroyed without
      `Finished`;
    - progress (with 101 as unknown) and `Cancel` on the running
      transaction;
    - update details and offline `Trigger`;
  - the Updates controller: unavailable, listing, check, install on
    restart (download, then trigger, then reboot), install now, failures;
  - firewalld:
    - name validation;
    - not installed, stopped and running;
    - reading zones, interfaces, services and panic mode;
    - allowing and blocking in permanent and runtime configuration,
      interactively;
    - "already enabled" tolerated, other errors not;
    - invalid names never reach the bus;
    - unit enable/start and stop/disable order;
    - zone and panic mode, and signals;
  - pages: the update list and counts, Restart & Install (confirm, then
    UpdatePackages, Trigger, restart), up to date, missing PackageKit, a
    failed check, blocking and allowing a service, turning off asks, no
    firewall installed. Every page still explains what is missing without
    backends.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK.
- Not verified: against real PackageKit (aptcc backend) and firewalld on
  Debian 13. The PackageKit enum values (info, restart, exit, status,
  transaction flags, filter) follow PackageKit's `pk-enum.h` and need
  that check.

**Known issues**
- No automatic checks or notifications yet (M6.3). Debian's apt timers
  refresh the lists daily, and the page shows what they found.
- Updates are installed all together; there is no per-package choice.
- No distribution upgrades (13 → 14).
- Firewall: no ports, rich rules, sources or per-connection zones.
- "Restart & Install" restarts after the download without waiting for
  other applications to close.

**Remaining:**
- M6.2 Software Center, M6.3 update notifications.
- The M5–M6 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`, then
  `sudo apt install packagekit firewalld`.
### M5.6 — Text Editor (branch `feature/m5.6-text-editor`)

**Implemented**
- **Text Editor**, a separate process from the same bundle:
  - `pangolin_desktop --text-editor [FILE...]`;
  - `/usr/bin/tarsier-text-editor`;
  - app id `io.tarsier.TextEditor`. It is not unique: every launch opens a
    window, with the files given (paths, relative paths or `file://` URIs)
    as tabs. A path that does not exist opens empty and is created on the
    first save;
  - a launcher entry for `text/plain` and common text types, so it can be
    the "Text editor" default in Settings › Default Apps and open from
    Files.
- **Editing:**
  - tabs (Ctrl+N, Ctrl+W, Ctrl+Tab), with • for unsaved changes;
  - a monospace text area; Tab inserts a tab;
  - undo and redo (Ctrl+Z, Ctrl+Shift+Z);
  - zoom (Ctrl+=, Ctrl+-, Ctrl+0);
  - a status bar with line, column and selection, the line ending and the
    encoding (both can be changed for the next save).
- **Find and replace** (Ctrl+F, Ctrl+H, F3, Shift+F3):
  - match case, whole words and regular expressions;
  - `$1`…`$9` in regex replacements;
  - "n of m" counts; an invalid pattern is shown, not thrown;
  - Replace and Replace All, each one undo step.
- **Go to line** (Ctrl+G), validated against the line count.
- **Files on disk** (`lib/core/text/`):
  - UTF-8 with or without BOM, UTF-16 LE/BE with BOM, and ISO-8859-1 for
    anything that is not UTF-8. Latin-1 round-trips every byte, so such a
    file saves back unchanged;
  - LF, CRLF or CR is detected and kept;
  - binary files (NUL bytes) and files over 16 MB are refused with a
    message;
  - saves are atomic: a temporary copy next to the file keeps its
    permissions, is written and flushed, then renamed over it. A symlink
    stays a symlink (its target is saved). If the folder is not writable,
    the file is rewritten in place;
  - read-only files can be edited; saving asks for a new name.
- **Unsaved changes and other programs:**
  - closing a tab or the window with unsaved changes offers Save, Close
    Without Saving or Cancel;
  - when the window gets focus again, a tab without edits reloads if its
    file changed on disk; a tab with edits shows a banner (Reload / Keep
    Mine);
  - saving over a file changed by another program asks first.
- **File chooser** (`lib/files/file_chooser.dart`), in-app and reusable,
  built on the Files core: places, breadcrumbs, up, hidden files, Open or
  Save As with a name field. Replacing an existing file asks first.
- **Native window channel** (`linux/window_guard.cc`, `io.tarsier/window`),
  registered for every bundled app: `setTitle` (the editor shows
  "• name — Text Editor"), `setCloseGuard` and `close`. While the guard is
  on, a close from the compositor asks Dart first (`closeRequested`).
- **Native mode table:** a fourth mode, `kTextEditor` (non-unique).

**Files**
- New:
  - `lib/core/text/{text_file,text_search}.dart`;
  - `lib/text_editor/{text_editor_app,editor_document,editor_view}.dart`;
  - `lib/files/file_chooser.dart`, `lib/services/app_window.dart`;
  - `linux/window_guard.{h,cc}`;
  - `system/bin/tarsier-text-editor`,
    `system/applications/io.tarsier.TextEditor.desktop`;
  - tests: `test/core/text/{text_file_test,text_search_test}.dart`,
    `test/text_editor/{editor_document_test,editor_view_test}.dart`.
- Modified:
  - `linux/{CMakeLists.txt,main.cc,my_application.cc,my_application.h}`;
  - `lib/main.dart`;
  - `lib/files/files_app.dart` (`platformPlaces`, shared with the editor);
  - `Makefile`, `system/README.md`;
  - docs.
- Removed: none.

**Dependencies**
- None new, in Dart or at runtime.

**Tests**
- 379 passed, 4 skipped. The new skip is the permissions and symlink save
  test, which needs POSIX and runs in CI. The new tests cover:
  - decoding and encoding:
    - UTF-8, UTF-8 with BOM and CRLF, byte for byte;
    - Latin-1 round trip, and refusing characters it cannot store;
    - UTF-16 in both byte orders, and truncated UTF-16;
    - binary detection and line ending detection;
  - loading: folders, missing files and the size limit are refused;
  - saving: atomic, with no leftover temporary file; refused after a change
    on disk; keeps permissions and symlinks (Linux only);
  - search:
    - case, whole words, literal regex characters;
    - multi-line regex, invalid patterns, empty matches;
    - replacements with groups and `$$`;
    - wrap-around, line and column, go to line;
  - documents and tabs:
    - tracking unsaved changes, including encoding and line-ending changes;
    - keeping encoding and endings on save, conflict and overwrite;
    - untitled Save As and reload;
    - a tab already open is switched to; an empty first tab is replaced;
  - argument parsing; the window channel (deduplicated calls, close
    requests, no native side);
  - widgets:
    - tabs from arguments, the unsaved marker and close guard, Ctrl+S;
    - find counts and Replace All;
    - closing a tab or the window with unsaved changes;
    - Save As through the chooser, and the replace prompt;
    - Tab inserts a tab;
    - binary files refused;
    - go to line, with validation.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK. `sh -n` on the launcher: OK.
- Not verified: the native window channel and the app on Debian 13 + labwc.
  CI compiles the native code.

**Known issues**
- No syntax highlighting, line numbers, current-line highlight or bracket
  matching. Lines always wrap.
- Settings (zoom) are not remembered, and open tabs are not restored.
- The file chooser is in-app; there is no xdg-desktop-portal FileChooser
  yet, for this editor or for other applications.
- An atomic save gives the file a new inode, which breaks hard links and
  makes a file owned by someone else (but writable by you) yours.
- Very large files (approaching 16 MB) are slow to edit; Flutter's text
  field lays out the whole text.

**Remaining:**
- M5 is complete. Next is M6 (see the roadmap).
- The M5.1–M5.6 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
### M5.5 — Files (branch `feature/m5.5-files`)

**Implemented**
- **Files**, a separate process from the same bundle:
  - `pangolin_desktop --files [PATH|file://URI]`;
  - `/usr/bin/tarsier-files`;
  - app id `io.tarsier.Files`. It is not unique: every launch opens a new
    window at the folder given (a file opens its folder), else at home;
  - Super+E and a launcher entry. The entry declares `inode/directory`, so
    it can be chosen as the folder handler in Settings › Default Apps.
- **Browsing:**
  - a sidebar with Home, the XDG folders that exist (`user-dirs.dirs`),
    Computer (`/`), Trash, and volumes mounted under `/media`,
    `/run/media` or `/mnt`;
  - back, forward and up; up selects the folder you came from;
  - breadcrumbs, and an editable path (Ctrl+L or double-click; `~` works);
  - a list view (name, size, date) and a grid view;
  - a filter field;
  - sort by name (natural order, folders first), size, date or type;
  - hidden files toggle (Ctrl+H);
  - the folder reloads when it changes (inotify, coalesced over 300 ms).
- **Selection:** click, Ctrl+click and Shift+click (range), Ctrl+A, Esc.
  Selection happens on press, without waiting out the double-click delay.
- **Opening:**
  - double-click or Enter opens a folder, or a file with its default
    application (`gio open`);
  - Open With lists the installed applications for the file's MIME type
    (`gio info`) and launches the chosen desktop file (`gio launch`);
  - Open in Terminal starts `x-terminal-emulator` (or `foot`) in the
    folder.
- **File operations:**
  - Cut, Copy and Paste (Ctrl+X/C/V), Paste Into Folder;
  - a clash gets a free name ("a (2).txt"), never an overwrite;
  - a move is a rename, or across file systems a copy and then a delete;
  - copy and move show a progress bar with Cancel;
  - New Folder (Ctrl+Shift+N) and Rename (F2), with name validation;
  - Move to Trash (Delete), through `gio trash`, which picks the right
    trash on other volumes;
  - Delete Permanently (Shift+Delete), confirmed;
  - Properties: location, type, size (counted for folders), date and
    permissions.
- **Trash view** for the home trash (`$XDG_DATA_HOME/Trash`):
  - items newest first, with original folder and deletion date;
  - Restore, which refuses to overwrite something new at the original
    place;
  - Delete Permanently and Empty Trash, each confirmed.
- **Safety rules in the core** (`lib/core/files/`):
  - symlinks are copied as links and never followed when copying, deleting
    or measuring;
  - a folder cannot be copied or moved into itself;
  - sockets, pipes and devices are not copied.
- **Native:** a third app mode in `my_application` (`kFiles`). The mode
  table gained a `unique` flag; Files is the first non-unique app.

**Files**
- New:
  - `lib/core/files/{file_ops,places,trash,file_actions}.dart`;
  - `lib/files/{files_app,browser_controller,browser_view}.dart`;
  - `system/bin/tarsier-files`, `system/applications/io.tarsier.Files.desktop`;
  - tests: `test/core/files/{file_ops_test,places_trash_actions_test}.dart`,
    `test/files/{browser_controller_test,browser_view_test}.dart`.
- Modified:
  - `linux/{main.cc,my_application.cc,my_application.h}`;
  - `lib/main.dart`;
  - `lib/core/apps/mime_apps.dart` (a handler remembers its desktop file);
  - `test/core/fakes/fake_runner.dart` (records detached starts);
  - `system/labwc/rc.xml` (Super+E), `system/README.md`, `Makefile`;
  - docs.
- Removed: none.

**Dependencies**
- None new in Dart.
- Runtime: `gio` from `libglib2.0-bin` (already a dependency); `foot` for
  Open in Terminal.

**Tests**
- 347 passed, 3 skipped (2 symlink tests and the earlier one; symlinks need
  privileges on Windows, so they run only in CI). The new tests cover:
  - core, on real temporary folders:
    - natural sort, extensions, name validation, free names, `isWithin`,
      permissions text, folders-first sorting;
    - listing with and without hidden files;
    - copying trees with clashes, into itself (refused), cancelled, and
      symlinks copied as links;
    - moving, and moving into itself (refused);
    - renaming without overwriting, creating folders, deleting trees, and
      deleting a link without its target;
    - measuring;
  - `user-dirs.dirs`, places, `/proc/mounts` (escaped spaces, duplicates),
    breadcrumbs;
  - trash: `.trashinfo` parsing (percent-encoding, relative paths, bad
    escapes), listing newest first without stale entries, restoring under
    the original name, refusing to overwrite, delete and empty;
  - `gio` argv: `--` before every file, relative paths and non-desktop
    launchers refused, stderr reported, missing `gio`, content type,
    terminal in the folder;
  - the controller: listing, filter, sort, history including the trash,
    errors, selection, copy/cut/paste, new folder, rename, delete, trash,
    and the trash view;
  - widgets: listing, selecting, double-click into a folder and back,
    filter, New Folder with validation, permanent delete asks first, an
    unreadable folder.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK. `sh -n` on the launcher and an XML check of
  `rc.xml`: OK.
- Not verified: the native change and the app on Debian 13 + labwc.

**Known issues**
- Each window is its own process, so cut, copy and paste work only inside
  one window. There is no system clipboard (`text/uri-list`) and no drag and
  drop.
- No thumbnails: icons come from the file extension.
- Only the home trash is listed; items trashed on other volumes
  (`.Trash-<uid>`) can be trashed but not restored from Files.
- Volumes must already be mounted (no udisks mount or eject), and there are
  no network locations, bookmarks, search below the folder or undo.
- A clash always gets a new name; there is no Replace or Skip choice.
  Progress is a busy bar with the current file, not a percentage.
- Permissions and owner are shown, not edited.

**Remaining:**
- M5.6 Text Editor.
- The M5.1–M5.5 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
### M5.4 — System Monitor (branch `feature/m5.4-system-monitor`)

Scope: M5 was "core apps". M5.4 delivers the System Monitor and decides the
terminal. Files moves to M5.5 and the Text Editor to M5.6. No dahliaOS app
is vendored in this repository, so nothing was reused.

**Implemented**
- **System Monitor**, a separate process from the same bundle:
  - `pangolin_desktop --system-monitor`;
  - `/usr/bin/tarsier-system-monitor`;
  - app id `io.tarsier.SystemMonitor`, unique (a second launch raises the
    window);
  - Ctrl+Shift+Esc and a launcher entry.
- **Processes tab:**
  - name, user, CPU, memory and PID columns, sortable;
  - search by name, command or PID;
  - your own processes by default, all users on request;
  - End (TERM), Kill (KILL), Stop and Continue, each confirmed;
  - session-critical processes (labwc, the shell, PipeWire, D-Bus, …) get
    an extra warning;
  - only your own processes can be signalled. Others, init, kernel threads
    and the monitor itself are refused, with the reason shown.
- **Resources tab:**
  - CPU in total and per core, with a 2-minute history;
  - memory ("used" is total minus `MemAvailable`, as `free` shows it) and
    swap, with history;
  - receive and send rate per network interface.
- **File Systems tab:** `df` without pseudo file systems; a device mounted
  twice is listed once.
- **How it reads the system** (`lib/core/monitor/`):
  - `/proc/stat`, `/proc/meminfo`, `/proc/net/dev`, `/proc/<pid>/{stat,status,cmdline}`
    and `/etc/passwd`, sampled every 2 s;
  - CPU per process is a share of the whole machine, so one busy core of
    eight shows 12.5 %;
  - a reused pid is told apart by its start time;
  - a process that exits mid-sample is skipped;
  - invalid UTF-8 in command lines is replaced.
- **Native:** `my_application` now has a mode table (shell, Settings, System
  Monitor) instead of a Settings flag. Each app sets its id, title, icon
  and size, so adding the next app (Files) is one table entry.
- **Terminal decision:** a Flutter terminal would need a PTY bridge and a
  VT emulator. The session uses `foot`, a Wayland-native terminal, as
  `x-terminal-emulator` (Super+Enter).

**Files**
- New:
  - `lib/core/monitor/{procfs,system_monitor}.dart`;
  - `lib/system_monitor/{system_monitor_app,pages}.dart`;
  - `system/bin/tarsier-system-monitor`;
  - `system/applications/io.tarsier.SystemMonitor.desktop`;
  - tests: `test/core/monitor/system_monitor_test.dart`,
    `test/system_monitor/system_monitor_app_test.dart`.
- Modified:
  - `linux/{main.cc,my_application.cc,my_application.h}`;
  - `lib/main.dart`;
  - `system/labwc/rc.xml` (Ctrl+Shift+Esc), `system/README.md`,
    `Makefile`;
  - docs.

**Dependencies**
- None new in Dart.
- Runtime: `foot` (terminal); `df` from coreutils.

**Tests**
- 296 passed, 1 skipped (Windows symlink). The new tests cover:
  - parsers:
    - `/proc/stat` usage from deltas;
    - `MemAvailable`-based memory;
    - `stat` with spaces and `)` in the name;
    - `status`, `cmdline` and `passwd`;
    - `net/dev` without loopback;
    - `df` with spaces in mount points and duplicate devices;
  - the sampler: first sample at zero, CPU and network rates from deltas,
    pid reuse, a process exiting mid-sample;
  - process control: only your own processes are signalled; init, kernel
    threads, the monitor itself and other users' processes are refused
    with nothing sent; a vanished process is reported;
  - `df` with fixed arguments, partial output with exit 1, missing `df`;
  - widgets: no `/proc` message; own processes by default; End after
    confirming sends TERM; a root process cannot be ended.
- `flutter analyze`: 0 errors (the 5 earlier warnings remain).
  `flutter build web`: OK.
- Not verified: the native change and the app on Debian 13 (see the VM
  run below, if any).

**Known issues**
- No process tree view, per-process disk or network I/O, priority (nice)
  changes or open-files list.
- Disk activity (I/O rate) is not shown; File Systems refreshes on demand.
- GPU use is not shown.

**Remaining:**
- M5.5 Files, M5.6 Text Editor.
- The M5.1–M5.4 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`, then
  `sudo apt install foot`.

### M5.3 — Input, Bluetooth pairing, Wi-Fi Enterprise/hidden, display hotplug (branch `feature/m5.3-settings`)

**Implemented**
- **Keyboard & Mouse page** (`lib/core/input/input_config.dart`).
  - Keyboard: layout (searchable list from xkb-data's `evdev.lst`) and
    variant, what Caps Lock does, a Compose key, and repeat delay and rate.
  - Touchpad: tap to click, natural scrolling, disable while typing,
    pointer speed.
  - Mouse: left-handed buttons (touchpads too), natural scrolling, pointer
    speed.
  - Settings are saved to `~/.config/tarsier/input.conf` and applied at
    once.
- **How labwc's configuration is written** (the design M5.2 deferred). labwc
  reads a single directory, so the new `tarsier-labwc-config` builds one per
  session:
  - it copies `/usr/share/tarsier/labwc` to `$XDG_RUNTIME_DIR/tarsier/labwc`;
  - in `rc.xml` it rewrites only the blocks between the
    `<!-- tarsier:keyboard-* -->` and `<!-- tarsier:libinput-* -->`
    markers;
  - it appends `XKB_DEFAULT_LAYOUT/VARIANT/OPTIONS` to `environment`.

  `tarsier-session` starts labwc on that directory and falls back to the
  system one if generating fails. Settings runs the fixed path
  `/usr/lib/tarsier/tarsier-labwc-config --reconfigure` to apply changes.

  A complete user override (`~/.config/tarsier/labwc/rc.xml`) is still used
  as it is. The page then says its settings have no effect.
- **`input.conf` is data.** The script never sources it. Every value must
  match a strict pattern, and a bad line is ignored, so nothing reaches the
  XML or the environment unvalidated. The Dart side applies the same
  patterns and refuses to write anything the script would drop.
- **Bluetooth pairing** (`lib/core/bluetooth/pairing_agent.dart`).
  - While the Bluetooth page is open, Settings is BlueZ's `org.bluez.Agent1`
    (`KeyboardDisplay`, also the default agent) and scans for devices.
  - Nearby devices that announce a name are listed, strongest signal first,
    each with a Pair button.
  - Pairing runs `Pair`, then sets `Trusted`, then connects. A device that
    pairs but does not connect is reported as paired.
  - Prompts: PIN entry, 6-digit passkey entry, "do both screens show this
    code?", just-works confirmation, service authorization, and showing a
    PIN or passkey (with digits typed so far) for keyboards.
  - BlueZ's `Cancel`, or a newer request, closes the open prompt.
  - The agent answers only calls from the current owner of `org.bluez`.
    Other system-bus clients get `AccessDenied`.
  - Pair and the agent share one bus connection, so BlueZ sends Pair's
    prompts to this agent.
- **Wi-Fi Enterprise (802.1X)** on the Network page.
  - Methods: PEAP/MSCHAPv2 and TTLS/MSCHAPv2 or PAP, with user name,
    password and an optional anonymous identity.
  - The server certificate is always checked against the system CAs
    (`system-ca-certs`).
  - A server domain (`domain-suffix-match`) is required. There is no "skip
    validation" option.
  - Like other new profiles, one that fails to connect is deleted.
- **Hidden networks:** "Connect to a hidden network…" takes the SSID
  (≤ 32 bytes) and security (WPA/WPA2, WPA3, Enterprise or open). It creates
  a `hidden` profile without an access point.
- **Display hotplug.** The shell re-applies the saved layout
  (`tarsier-outputs`) when monitors are connected or disconnected. The
  native side now sends `outputsChanged` on every monitor change, including
  in single-panel mode.
  - Events are debounced (1.5 s).
  - The layout is applied only when the set of connected outputs (from
    wlr-randr) changes. The events that applying causes therefore do not
    loop.
  - It needs wlr-randr and `tarsier-outputs`; without them it logs and does
    nothing.

**Files**
- New:
  - `lib/core/input/input_config.dart`;
  - `lib/core/bluetooth/pairing_agent.dart`;
  - `lib/core/display/hotplug.dart`;
  - `lib/settings/pages/input_page.dart`;
  - `lib/settings/{wifi_connect_dialog,bluetooth_pairing_ui}.dart`;
  - `system/libexec/tarsier-labwc-config`;
  - tests: `test/core/input/input_config_test.dart`,
    `test/core/bluetooth/pairing_agent_test.dart`,
    `test/core/display/hotplug_test.dart`,
    `test/settings/wifi_connect_dialog_test.dart`.
- Modified:
  - `lib/core/network/network_manager_client.dart`,
    `lib/core/bluetooth/bluez_client.dart`,
    `lib/core/shell_surface/shell_surface.dart`;
  - `lib/services/{network,bluetooth,shell_surface}.dart`;
  - `lib/settings/{settings_app,backends}.dart`,
    `lib/settings/pages/{network,bluetooth}_page.dart`;
  - `linux/shell_surface.cc`;
  - `system/labwc/{rc.xml,environment}`,
    `system/session/tarsier-session`, `system/README.md`, `Makefile`;
  - `test/core/network/network_manager_client_test.dart`,
    `test/core/bluetooth/bluez_client_test.dart`;
  - docs.

**Dependencies**
- None new in Dart.
- Runtime: `xkb-data` (layout list; already a dependency of labwc via
  libxkbcommon) and `bluez`.

**Tests**
- 277 passed, 1 skipped (Windows symlink). The new tests cover:
  - Enterprise settings: always `system-ca-certs`, `domain-suffix-match`
    required, PAP only inside TTLS, control characters refused, nothing
    built from invalid input;
  - hidden settings: SSID bytes, `hidden`, specific object `/`, and the
    32-byte limit with multi-byte characters;
  - connect paths: an Enterprise failure deletes the profile;
  - the agent:
    - only bluetoothd may call it;
    - arguments are type-checked;
    - PIN, passkey and confirmation replies, and `Rejected` for a refusal
      or an invalid reply;
    - `Cancel` and a newer request end the open one with `Canceled`;
    - display calls return at once;
  - BlueZ: nearby devices (unnamed hidden, sorted by RSSI), `Discovering`,
    and the discovery/pair/trust calls;
  - `input.conf`:
    - defaults equal the script's;
    - a format/parse round trip;
    - injection lines ignored;
    - a delay clamped like the script;
    - `validate` refusing what the script drops;
    - `==` never throwing;
  - `evdev.lst` parsing; the store running the fixed generator path, and
    reporting a missing or failing generator;
  - hotplug: a burst gives one apply, replugging applies again, the events
    applying causes do not loop, a failing query skips the check;
  - widgets: the hidden-network and Enterprise dialogs validate before
    popping, `--page=input`.
- `tarsier-labwc-config` with Git's sh and a stub `labwc`:
  - valid values reach `rc.xml` and `environment`;
  - lines with `</repeatRate>`, `;rm -rf /`, `maybe` or an out-of-range
    rate are ignored;
  - defaults apply without a file;
  - a user override is used as it is;
  - `--reconfigure` without `LABWC_PID` exits 1, and a bad argument
    exits 2;
  - no temporary directory is left behind;
  - the generated `rc.xml` is well-formed XML.
- `sh -n` passes for all session scripts. `flutter analyze`: 0 errors (the
  5 earlier warnings remain). `flutter build web`: OK.
- Not verified:
  - the native change, which only CI's `-Werror` Linux build compiles;
  - anything against the real labwc, BlueZ, NetworkManager/wpa_supplicant
    or a RADIUS server on Debian 13.

**Known issues**
- Input:
  - only the first layout can be chosen in Settings (extra layouts already
    in `input.conf` are kept);
  - layout switching (`grp:`) is not offered;
  - whether labwc re-reads `XKB_DEFAULT_*` on `--reconfigure` must be
    confirmed on the VM; if not, a layout change applies at next login;
  - per-device settings (several mice) are not supported.
- Bluetooth:
  - Settings is the agent only while its Bluetooth page is open. A device
    that starts pairing at another time gets no prompt and the request
    fails; start pairing from Settings instead;
  - `RequestDefaultAgent` replaces another default agent (e.g. blueman's)
    until Settings closes the page.
- Wi-Fi:
  - no EAP-TLS (certificates), no custom CA file;
  - an Enterprise profile is saved with its password in NetworkManager's
    system connection (root-only file), like other profiles;
  - hidden WEP is not offered.
- Display hotplug:
  - the layout is still keyed by connector name;
  - the first layout after login comes from autostart, and the shell only
    reacts to later changes.

**Remaining:**
- M5.4: core apps.
- Run the M5.1–M5.3 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
- Install the runtime packages:
  `sudo apt install wlr-randr accountsservice polkit-gnome bluez xkb-data`.

### M5.2 — Display, Users, Privacy, Default Apps (branch `feature/m5.2-settings`)

Scope change: keyboard/mouse/touchpad, Bluetooth pairing and Wi-Fi
Enterprise/hidden networks move to M5.3, and core apps to M5.4 (see the
roadmap). Input settings need a design for writing labwc's configuration,
which is read from a single directory.

**Implemented**
- **Display page** (`lib/core/display/outputs.dart`). Displays are read
  with `wlr-randr --json`, or its text output on older versions, through
  labwc's `wlr-output-management`.
  - Per display: on/off, resolution and refresh, scale (100–300 %) and
    rotation. With several displays, Move left/right sets the order and
    displays are placed left to right without gaps.
  - Apply sends all displays in one `wlr-randr` call (an argv list of
    validated values, no shell). An all-off layout is refused.
  - "Keep these display settings?" counts down 15 s, then restores the
    previous layout.
  - A kept layout is saved to `~/.config/tarsier/outputs.conf`. The new
    `tarsier-outputs` script applies it from the labwc autostart, before
    the shell starts. It parses the file strictly (it is never sourced),
    drops any line with an invalid field, skips disconnected outputs and
    never applies all-off.
  - Brightness stays on the page.
- **Users page** (`lib/core/accounts/`), through accountsservice.
  - Your account: change your name; change your password.
  - Other users: make administrator/standard, set password, delete
    (optionally with their files).
  - Add user: full name, a suggested login name (Debian `NAME_REGEX`),
    account type and password.
  - Passwords go to `SetPassword` only as SHA-512 `crypt(3)` hashes
    (`Sha512Crypt`: 100 000 rounds, random 16-character salt), computed
    off the UI thread. polkit authorizes each change.
- **Privacy page and online-wallpaper opt-in (S-06).** New shell
  `PrivacyService` (default off) and a typed `OnlineWallpapers` property on
  `io.tarsier.Shell`.
  - The picker shows bundled wallpapers and those in
    `/usr/share/backgrounds` and `~/.local/share/backgrounds`.
  - The GitHub list, Bing and URL entry appear only once online sources
    are allowed, from Settings or the picker's own switch.
  - While off: online history entries stay unloaded, the background
    service fetches nothing new (a cached file is still used), and the
    in-process wallpaper falls back to a bundled image.
  - URL wallpapers must be `https`. The dahliaOS-branded picker texts are
    gone.
- **Default Apps page** (`lib/core/apps/mime_apps.dart`).
  - Categories: web browser, email, files, text editor, PDF, images,
    music and video.
  - Defaults are read in the spec's lookup order and must be installed and
    support the type.
  - A choice is written into `[Default Applications]` of
    `~/.config/mimeapps.list`, keeping other content; xdg-open, GIO and Qt
    honour it. Candidates come from the desktop entries' `MimeType`.
- **Fix:** the desktop's right-click "Settings" item launched the old
  `io.dahlia.settings` and was always shown. It now opens Tarsier
  Settings, and only when it is installed.

**Files**
- New:
  - `lib/core/accounts/{sha512_crypt,accounts_client}.dart`;
  - `lib/core/apps/mime_apps.dart`;
  - `lib/core/display/outputs.dart`;
  - `lib/core/wallpaper/local_wallpapers.dart`;
  - `lib/services/privacy.dart`;
  - `lib/settings/pages/{users,default_apps,privacy}_page.dart`;
  - `system/libexec/tarsier-outputs`;
  - tests: `test/core/accounts/{sha512_crypt,accounts_client}_test.dart`,
    `test/core/apps/mime_apps_test.dart`,
    `test/core/display/outputs_test.dart`,
    `test/core/wallpaper/local_wallpapers_test.dart`.
- Modified:
  - `lib/settings/{settings_app,backends,appearance_controller}.dart`;
  - `lib/settings/pages/display_page.dart`;
  - `lib/core/appearance/appearance.dart`;
  - `lib/services/{shell_dbus,shell_surface}.dart`;
  - `lib/components/desktop/{wallpaper,wallpaper_picker}.dart`;
  - `lib/main.dart`, `pubspec.yaml`/`pubspec.lock`;
  - `system/labwc/autostart`, `system/README.md`, `Makefile`;
  - `test/services/shell_dbus_test.dart`,
    `test/settings/settings_app_test.dart`;
  - docs.

**Dependencies**
- Dart: `crypto` ^3.0.3, now declared directly (it was already in the
  lock file as a transitive dependency; no new download).
- Runtime: `wlr-randr` and `accountsservice` (Debian packages).

**Tests**
- 236 passed, 1 skipped (Windows symlink). The new tests cover:
  - SHA-512 crypt against Drepper's reference vectors (default rounds,
    `rounds=10000`, salt truncation, minimum rounds) and salt generation;
  - accountsservice: uid parsing, name rules and suggestions, filtering
    and sorting the user list, the arguments of create/rename/type/
    password/delete, and refusal of invalid input before any call
    (including a clear-text password);
  - wlr-randr JSON and text parsing, invalid names dropped, logical size
    with rotation/scale, the left-to-right layout, argv building
    (all-off and bad transform refused), `outputs.conf` lines matching the
    script's patterns, the JSON→text fallback, apply failure, an atomic
    save, and the unavailable case;
  - `mimeapps.list` parse and in-place update (duplicates, other groups,
    a new group), lookup order, desktop-entry filtering, nested desktop
    ids, an installed-only default, a write round trip, and refusal of a
    bad id;
  - local wallpaper discovery;
  - the `OnlineWallpapers` property (typed, refused with a wrong type,
    introspected);
  - Settings widgets: every page with nothing available, the display
    confirmation reverting by itself, the password rules, and the Privacy
    page writing the shell property.
- `tarsier-outputs` with a stub `wlr-randr` (Git's sh):
  - valid lines become one `wlr-randr` call;
  - a disconnected output is skipped;
  - lines with `;`, `$(…)`, a bad position, transform or scale, or an
    unknown key are dropped whole;
  - an all-off file applies nothing.
- `sh -n` passes. `flutter analyze`: 0 errors. `flutter build web`: OK.
- Not verified: anything against the real labwc, wlr-randr,
  accountsservice and polkit on Debian 13.

**Known issues**
- Display: the layout is keyed by connector name (`HDMI-A-1`), not by
  monitor, and is applied only at login; a monitor plugged in later gets
  the compositor's defaults. There is no free positioning, vertical
  stacking or mirroring. If wlr-randr's text output changes format, the
  fallback parser may miss values (JSON is preferred).
- Users: no avatars, auto-login, language or password hint. If the password
  step of "Add user" fails, the account exists without a password (locked)
  until one is set. PAM password-quality rules are not checked before
  submitting (only ≥ 8 characters).
- Default apps: a choice in a higher-priority file, such as
  `~/.config/tarsier-mimeapps.list`, overrides what Settings writes. The
  terminal is not configurable (it is a Debian system alternative).
- Privacy: wallpapers already cached locally are still shown while online
  sources are off; that is intended, since no request is made.

**Remaining:**
- M5.3: input settings, Bluetooth pairing, Wi-Fi Enterprise/hidden
  networks, display hotplug reapply.
- M5.4: core apps.
- Run the M5.1/M5.2 exit checks on Debian 13 + labwc.

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
- Install the runtime packages:
  `sudo apt install wlr-randr accountsservice polkit-gnome`.

### M5.1 — Tarsier Settings (branch `feature/m5.1-settings`)

**Implemented**
- **Settings app, its own process.** `pangolin_desktop --settings`
  (`/usr/bin/tarsier-settings`, `io.tarsier.Settings.desktop`) runs the
  same bundle as an ordinary window.
  - `linux/main.cc`, `my_application.cc`: app id and Wayland app_id are
    `io.tarsier.Settings`. It does not use layer shell or the toplevel
    protocol.
  - It is a unique GApplication, so a second launch raises the open
    window.
  - Dart `main(args)` hands off to `runSettings`, which starts only
    Network, Bluetooth, Audio, Brightness and Session.
  - Errors appear inline in a snack bar (`describeError`), not as shell
    notifications.
  - Optional `--page=<id>` picks the first page.
- **Pages.** Every control is backed by a real interface. When the backend
  is missing, the page says so instead of showing dead controls.
  - **Network:** status and connectivity, Wi-Fi on/off (respects the
    hardware switch), airplane mode (Wi-Fi + WWAN + Bluetooth), network
    list with connect and the password dialog. Through NetworkManager.
  - **Bluetooth:** power, paired devices with Connect/Disconnect, and
    Forget with confirmation. New BlueZ calls: `Device1.Connect`/
    `Disconnect`, `Adapter1.RemoveDevice`.
  - **Sound:** output volume and mute (PipeWire via wpctl).
  - **Display:** panel brightness (sysfs read, logind `SetBrightness`
    write).
  - **Appearance:** dark mode, accent color, and "Change the wallpaper…",
    which opens the shell's picker.
  - **Power & Lock:** lock and screen-off timeouts, saved to `idle.conf`
    and applied by restarting `tarsier-idle`; "Lock the screen now" only
    while a locker runs.
  - **Date & Time:** network time, time zone (searchable; falls back to
    `zone1970.tab` when `ListTimezones` is missing) and manual date/time
    while NTP is off. Through systemd-timedated; every write is
    interactive (polkit).
  - **About:** device name (rename via hostnamed: pretty name plus a
    derived RFC 1123 static name), hardware vendor/model, CPU, memory, OS,
    version, kernel and website. Read from `os-release`, `/proc` and
    hostnamed; nothing is hard-coded.
- **Shell appearance over D-Bus.** `io.tarsier.Shell` gains two typed,
  read-write properties: `DarkMode` (b) and `AccentColor` (s, built-in
  names only).
  - Anything else is refused: wrong type, unknown name, other properties.
  - The shell emits `PropertiesChanged` when its preferences change, so
    Settings themes itself from the shell and follows it.
  - Settings never writes the shell's preference store, because writes
    are not visible across processes.
- **polkit agent** (`tarsier-polkit-agent`, `tarsier-polkit-agent.service`,
  in `tarsier-session.target`). Starts the first installed agent
  (polkit-gnome, mate-polkit, polkit-kde, lxpolkit), so timedated and
  hostnamed can ask for a password. Exits 3 without restarting when none
  is installed.
- **Shell integration:**
  - `ActionManager.settingsAppId` is now `io.tarsier.Settings`, so the
    account/quick-settings Settings buttons appear once it is installed.
  - Super+I and the desktop menu open Settings.
- **Fix — `OnlyShowIn`/`NotShowIn`** (`lib/core/launcher/show_in.dart`).
  These now use `$XDG_CURRENT_DESKTOP` (plus `Tarsier` and `Pangolin`)
  instead of only `Pangolin`. Before, `OnlyShowIn=Tarsier` entries were
  hidden in the Tarsier session.
- Refactor:
  - the Wi-Fi password dialog is shared (`lib/widgets/wifi_password_dialog.dart`);
  - `ActionManager.reportFailure` uses `describeError`, which now tells
    "no polkit agent" apart from "not allowed";
  - quick settings no longer tell users to "use Settings" for 802.1X.

**Files**
- New:
  - `lib/settings/{settings_app,backends,widgets,appearance_controller}.dart`;
  - `lib/settings/pages/{network,bluetooth,sound,display,appearance,power,datetime,about}_page.dart`;
  - `lib/core/appearance/appearance.dart`;
  - `lib/core/system/system_info.dart`;
  - `lib/core/time/timedate_client.dart`;
  - `lib/core/dbus/errors.dart`;
  - `lib/core/launcher/show_in.dart`;
  - `lib/widgets/wifi_password_dialog.dart`;
  - `system/bin/tarsier-settings`;
  - `system/applications/io.tarsier.Settings.desktop`;
  - `system/libexec/tarsier-polkit-agent`;
  - `system/systemd/user/tarsier-polkit-agent.service`;
  - tests: `test/settings/settings_app_test.dart` and
    `test/core/{system/system_info,time/timedate_client,appearance/appearance,launcher/show_in,dbus/errors}_test.dart`.
- Modified:
  - `linux/main.cc`, `linux/my_application.{h,cc}`;
  - `lib/main.dart`;
  - `lib/services/{shell_dbus,bluetooth,application}.dart`;
  - `lib/core/bluetooth/bluez_client.dart`, `lib/core/dbus/bus.dart`
    (`DBusBus.session`);
  - `lib/utils/action_manager/action_manager.dart`;
  - `lib/components/overlays/quick_settings/pages/qs_network_page.dart`;
  - `system/labwc/{rc,menu}.xml`;
  - `system/systemd/user/tarsier-session.target`;
  - `Makefile`, `system/README.md`;
  - `test/services/shell_dbus_test.dart`;
  - docs.

**Dependencies**
- Build: none new.
- Runtime, recommended: a polkit agent package (`polkit-gnome` or
  `mate-polkit`). systemd-timedated and systemd-hostnamed ship with
  systemd (D-Bus activated).

**Tests**
- 206 passed, 1 skipped (Windows symlink). The new tests cover:
  - parsing of os-release, cpuinfo (x86/ARM) and meminfo; byte formatting;
    `SystemInfoReader` with fake files;
  - hostname validation and derivation; hostnamed read and interactive
    rename calls;
  - timedated read, the interactive `SetTimezone`/`SetNTP`/`SetTime`
    arguments, `ListTimezones` and the `zone1970.tab` fallback;
  - accent names in step with the shell's colors; the appearance client
    read/write;
  - the shell bus object: typed properties, refusal of wrong
    types/names/interfaces, introspection, change notification without a
    client;
  - `OnlyShowIn`/`NotShowIn`;
  - `describeError`;
  - `--page` parsing and idle choice labels;
  - a widget test where every page, with no system services, shows its
    explanation and no switches;
  - the Appearance page writing the shell properties through a fake bus.
- `sh -n` passes for the new scripts. `tarsier-polkit-agent` with no
  agent installed exits 3 with its message.
- `flutter analyze`: 0 errors. `flutter build web`: OK.
- Not verified: the native settings mode (compiled only by CI,
  `-Werror`), and every page against the real daemons on Debian 13 +
  labwc.

**Known issues**
- Bluetooth: no discovery or pairing of new devices yet (that needs a
  BlueZ `Agent1` for PIN/passkey).
- Wi-Fi: 802.1X/Enterprise and hidden networks are not supported. There
  is no editor for saved connections.
- Sound: default output only; no device selection or input volume.
- Display: brightness only; output layout and scale come in M5.2
  (`wlr-output-management`).
- Date & Time: Dart caches the time zone when the process starts, so
  after a time-zone change the clock and manual time entry in the open
  Settings window use the old zone until it is reopened.
- If the shell starts after Settings, Appearance shows "not running" until
  the page is opened again.
- A second `tarsier-settings --page=…` raises the open window but does not
  switch its page.

**Remaining:**
- M5.2: displays, users (accountsservice), privacy, default apps, input.
- M5.3: core apps.
- Run the Settings exit checks on Debian 13 + labwc along with the
  M2–M4.4 checks.

**Build**
- `flutter build linux --release`, then `sudo make install-session`.
  Install a polkit agent: `sudo apt install polkit-gnome` (or
  `mate-polkit`).
- Open Settings with Super+I, the desktop menu, the account/quick-settings
  buttons, or `tarsier-settings [--page=about]`.

### M4.4 — One panel per output (branch `feature/m4.4-multi-panel`)

**Implemented**
- **Native panel manager** (`linux/shell_surface.cc`, restructured).
  - The primary panel is the runner window and the implicit view.
  - Every other monitor gets a secondary panel: a transparent full-output
    top-layer surface with an extra Flutter view of the same engine
    (`fl_view_new_for_engine`) and its own exclusive-zone reserver.
  - Panels are reconciled on monitor add/remove and when the compositor
    closes a surface. A secondary panel is dropped when its output goes or
    the primary panel moves onto it.
  - New `getPanels` method and `panelsChanged` event: view id, primary,
    wl_output id, model.
  - `setInputRegion`/`setKeyboardMode` accept `{view, …}`; the old
    format still means the primary panel.
  - `setExclusiveZone` applies to every panel.
  - `TARSIER_MULTI_PANEL=0` keeps one panel; it is exported by the
    autostart.
- **Window outputs** (`linux/toplevels.cc`): `output_enter`/`output_leave`
  are tracked and sent as `outputs` (the same wl_output ids as the panels).
- **Dart core**:
  - `ShellPanel` with wire parsing;
  - `computePanelPolicies`: per-view input regions, overlays modal only
    on the primary panel, menus/dialogs modal on their own view, one
    keyboard owner;
  - `ShellModality` per view and `ShellModalityObserver(viewId)`;
  - `viewIdOf`;
  - `ShellWindow.outputs`;
  - `windowsForPanel`: each output's windows; unknown outputs go to the
    primary panel.
- **App**: `runWidget` + `ShellViews` (`ViewCollection` over the engine's
  views, rebuilt as views come and go).
  - The implicit view renders the full shell.
  - Other views render `SecondaryPanel`: a taskbar with that output's
    windows and a read-only clock. There are no buttons that would open
    UI on another screen, and a click on it closes open overlays.
- **Services**:
  - `ShellSurfaceService` tracks panels and sends per-view policies,
    releasing the keyboard before granting it elsewhere.
  - `WindowListService.clickGroup` decides among one panel's windows.
  - The taskbar shows pinned apps on the primary panel only.
- **Fix:** context menus now record which view they are on, so a menu on
  a secondary taskbar takes input on that output.

**Files**
- New:
  - `lib/components/shell/{shell_views,secondary_panel}.dart`;
  - `lib/core/windows/panel_windows.dart`;
  - `test/core/shell_surface/panels_test.dart`.
- Modified:
  - `linux/shell_surface.cc`, `linux/toplevels.cc`;
  - `lib/main.dart`;
  - `lib/core/shell_surface/shell_surface.dart`;
  - `lib/core/windows/shell_window.dart`;
  - `lib/services/{shell_surface,window_list}.dart`;
  - `lib/widgets/shell/input_region.dart`, `lib/widgets/context_menu.dart`;
  - `lib/components/taskbar/{app_list,taskbar_item}.dart`;
  - `system/labwc/autostart`, `system/README.md`;
  - docs (roadmap, feature gap, system architecture).

**Dependencies:** none new.

**Tests:**
- 180 passed, 1 skipped (Windows symlink). The new tests cover:
  - panel wire parsing;
  - per-view policies: regions per view, overlay vs menu modality,
    keyboard ownership, single-view parity;
  - `windowsForPanel`: single panel, own output, spanning windows,
    unknown outputs;
  - the per-view channel format and the `panelsChanged` stream;
  - per-view modality and the observer;
  - `ShellViews` rendering into the implicit view;
  - `viewIdOf`;
  - window outputs parsing.
- `flutter analyze`: 0 errors. `flutter build web`: OK.
- Not verified: multiple real views (tests run in one view), the native
  code (compiled only by CI, `-Werror`), and behaviour on labwc.

**Known issues**
- Secondary panels have no launcher, quick settings or notifications; the
  overlays only open on the primary output.
- Pinned apps are only on the primary panel.
- If a native view exists briefly before its panel is announced (or
  after), it gets no policy and takes no input until the next update.
- A window's output is unknown until the compositor reports it; until
  then it shows on the primary panel.

**Remaining:** run the M4.4 exit checks (two monitors) on Debian 13 +
labwc, together with the M2–M4.3 checks; then M5 (Settings, including
Display via `wlr-output-management`).

**Build:** unchanged.

### M4.3 — Lock, idle, outputs (branch `feature/m4.3-lock-idle-outputs`)

**Implemented**
- **Screen lock** (`system/libexec/tarsier-lock`, `system/swaylock/config`).
  swaylock, an `ext-session-lock-v1` client with Tarsier colours and the
  user's wallpaper, starts in its own systemd scope. That means:
  - restarting the shell or the idle daemon cannot end the lock;
  - a crash leaves the session locked (compositor-enforced);
  - the script is idempotent and returns once locked.
- **Idle** (`system/libexec/tarsier-idle`, `tarsier-idle.service`, added to
  `tarsier-session.target`). swayidle (`ext-idle-notify-v1`; apps' idle
  inhibitors are respected):
  - locks after `lock_after` seconds;
  - turns screens off after `screen_off_after` seconds with wlopm, and
    back on with input;
  - locks before sleep;
  - answers logind's `Lock` signal.

  There is deliberately no unlock handler. Settings live in
  `~/.config/tarsier/idle.conf`, which is parsed and never sourced: only
  `key=digits` lines, `0` = never, and 1–29 is raised to 30.
- **Every lock path goes through logind:** Super+L (`loginctl
  lock-session`, new keybind), the account menu's new **Lock** button and
  idle.
  - `SessionService` gained `canLock`, `refreshLock` and `lock`.
  - Lock is offered only while `tarsier-idle.service` is active, checked
    with `systemctl --user is-active` when the account menu opens. The
    shell never starts the locker itself.
- **Core** (`lib/core/session/`):
  - `ScreenLockerProbe`;
  - `IdleConfig`: parse/format, the same rules as the script;
  - `IdleConfigStore`: atomic save plus `systemctl --user try-restart
    tarsier-idle.service`. It is ready for Settings › Power (M5).
- **Outputs** (`linux/shell_surface.cc`):
  - The shell surface and its reserver sit on one output: `TARSIER_OUTPUT`
    (model or "manufacturer model"), else the primary, else the first
    monitor.
  - They move on monitor hotplug.
  - The compositor's `closed` event, which used to quit the shell when its
    output disappeared, is caught and the surfaces are remapped.
  - `getInfo` reports the output.
  - `TARSIER_OUTPUT` is exported to systemd by the labwc autostart.
- **Install:** `make install-session` installs the new scripts, unit and
  swaylock config; `check-session` checks the new scripts.

**Files**
- New:
  - `system/libexec/tarsier-idle`, `system/libexec/tarsier-lock`;
  - `system/systemd/user/tarsier-idle.service`;
  - `system/swaylock/config`;
  - `lib/core/session/{screen_locker,idle_config}.dart`;
  - `test/core/session/lock_idle_test.dart`.
- Modified:
  - `linux/shell_surface.cc`;
  - `lib/services/session.dart`;
  - `lib/utils/action_manager/action_manager.dart`;
  - `lib/components/overlays/account_overlay.dart`;
  - `system/labwc/{rc.xml,autostart}`;
  - `system/systemd/user/tarsier-session.target`;
  - `system/README.md`, `Makefile`;
  - docs (roadmap, feature gap, system architecture, security audit S-13).

**Dependencies:** runtime `swayidle`, `swaylock`, `wlopm` (optional;
without it, screens stay on). No new build or Dart dependencies.

**Tests:**
- 162 passed, 1 skipped (Windows symlink). The new tests cover:
  - idle-config parsing: CRLF, last line wins, injection attempts ignored,
    clamping, round trip;
  - the store's atomic save and restart;
  - the locker probe;
  - `SessionService.lock`, which refuses without a locker and notifies on
    change.
- `flutter analyze`: 0 errors. `sh -n` passes for the new scripts.
- `tarsier-idle` was run against stub `swayidle`/`wlopm`. The generated
  arguments are correct for the defaults and for a hostile
  `idle.conf`.
- Not yet run on labwc:
  - real locking and idle;
  - hotplug;
  - the native code, which is compiled only by CI.

**Known issues**
- The lock screen is swaylock, not Flutter-drawn: GTK 3 cannot create
  `ext-session-lock` surfaces.
- One panel only: per-output panels need a multi-view shell (M4.4).
- `TARSIER_OUTPUT` matches model names, not connectors (GTK 3 limitation).
- No idle-settings UI yet (M5).
- After a locker crash, recovering needs `loginctl lock-session` from a
  text console (documented in `system/README.md`).

**Remaining:** run the M4.3 exit checks on Debian 13 + labwc; M4.4 (one
panel per output); M5 Settings (Display via `wlr-output-management`, and
Power using `IdleConfigStore`).

**Build:** unchanged. Runtime packages: `sudo apt install swayidle swaylock
wlopm`, then `sudo make install-session`.

### M4.2 — Real windows (branch `feature/m4.2-real-windows`)

**Implemented**
- **Native foreign-toplevel client** (`linux/toplevels.cc`). It binds
  `zwlr_foreign_toplevel_manager_v1` (up to v3) on GDK's Wayland
  connection. The `io.tarsier/toplevels` channel carries:
  - from native: `changed` (id, title, appId, maximized, minimized,
    activated, fullscreen, parent), `closed` and `finished`;
  - to native: `start`, `activate`, `close`, `setMinimized`,
    `setMaximized` and `setFullscreen`.

  Windows are addressed by opaque integer ids. Unknown ids are refused.
  Without Wayland, or without the protocol, `start` returns false.
- **Build:** the protocol XML is vendored
  (`linux/protocols/wlr-foreign-toplevel-management-unstable-v1.xml`, MIT)
  and `wayland-scanner` generates the client code. `wayland-client` and
  `wayland-scanner` are optional for development but required with
  `TARSIER_REQUIRE_LAYER_SHELL`. CI installs `libwayland-dev`.
- **Core** (`lib/core/windows/`):
  - `ShellWindow` and its wire parsing;
  - `ToplevelChannel` / `MethodChannelToplevels`;
  - `WindowRegistry`: opening order and focus (MRU) order;
  - `matchDesktopEntry`: exact id → id ignoring case → `StartupWMClass` →
    reverse-DNS last segment → `Exec` basename, skipping
    `env`/`flatpak`/`sh` wrappers;
  - `decideTaskbarClick`: launch / focus / minimize / cycle.
- **`WindowListService`** (critical) uses the compositor in layer-shell
  mode. Otherwise it adapts the in-process `utopia_wm` windows. It offers:
  - activate, which restores first if minimized;
  - close, minimize and maximize;
  - `clickApp`;
  - `toggleShowDesktop`, which restores only the windows it hid.
- **Taskbar** (`app_list.dart`, `taskbar_item.dart`, rewritten):
  - pinned apps plus running apps, grouped, with the drag order kept;
  - running and focused indicators, and a tooltip with the title or
    window count;
  - context menu: New window / Open, Pin/Unpin, a window list (2+
    windows), Minimize/Restore, Maximize/Unmaximize, Close window / Close
    all.

  The no-op "info" menu entry is gone. Pins of uninstalled apps are kept
  on reorder.
- **Overview** lists real windows (icon, title, app, minimized) with focus
  on click and a × close button. The wallpaper tile now opens the
  wallpaper picker. The dead "New desktop" button was removed.
- **Show Desktop** works on compositor windows.
- **Fix (M3/M4.1 startup race):** Network, Bluetooth, Audio, Brightness and
  ShellSurface services are now critical. The taskbar and desktop read
  them in the first frame, before non-critical services were guaranteed to
  be registered.

**Files**
- New:
  - `linux/toplevels.h`, `linux/toplevels.cc`;
  - `linux/protocols/wlr-foreign-toplevel-management-unstable-v1.xml`;
  - `lib/core/windows/{shell_window,toplevel_channel,window_registry,app_matching}.dart`;
  - `lib/services/window_list.dart`;
  - `test/core/windows/{window_model,app_matching,toplevel_channel}_test.dart`;
  - `test/services/window_list_test.dart`.
- Modified:
  - `linux/CMakeLists.txt`, `linux/my_application.cc`;
  - `.github/workflows/dart.yml`;
  - `lib/main.dart`;
  - `lib/components/taskbar/{app_list,taskbar_item,show_desktop}.dart`;
  - `lib/components/overlays/overview_overlay.dart`;
  - docs (roadmap, feature gap, system architecture).

**Dependencies:** build-time `libwayland-dev` (wayland-client and
wayland-scanner). No new Dart packages.

**Tests:** 148 passed, 1 skipped (the symlink test on Windows). The new
tests cover:
- wire parsing and the channel's request format, using a mock messenger;
- registry ordering;
- every matching stage;
- every click rule;
- the service against a fake compositor: grouping, launch, minimize,
  restore, cycle, close/maximize, Show Desktop, error handling.

`flutter analyze`: 0 errors. `flutter build web`: OK. The native code is
compiled only by CI (Linux). It has not been run against labwc yet.

**Known issues**
- No window thumbnails: they need a screencopy protocol.
- Windows are not filtered per output (M4.3).
- Child dialogs are listed like normal windows.
- Match results are cached per app_id until the app list changes.

**Remaining:** run the M4.2 exit checks in
`docs/IMPLEMENTATION_ROADMAP.md` on Debian 13 + labwc, then M4.3 (lock
screen, idle, multi-monitor).

**Build:** `sudo apt install libgtk-layer-shell-dev libwayland-dev`, then
`TARSIER_REQUIRE_LAYER_SHELL=1 flutter build linux --release`.

### M4.1 — Tarsier session on labwc, shell as a layer surface (branch `feature/m4-compositor`)

**Implemented**
- **Native runner** (`linux/shell_surface.cc`). With `TARSIER_BACKEND=labwc`
  and a layer-shell compositor, the shell becomes one transparent
  gtk-layer-shell surface on the top layer. Otherwise it stays a normal
  window: development on any desktop is unchanged, and it logs why. The
  `io.tarsier/shell_surface` method channel provides:
  - `getInfo`;
  - `setInputRegion` (null or rectangles; validated, rounded outwards);
  - `setKeyboardMode` (`none` / `on_demand` / `exclusive`);
  - `setExclusiveZone`, applied through an empty bottom-layer surface,
    because the spec ignores exclusive zones on surfaces anchored to all
    four edges.

  The application ID is now `io.tarsier.Shell`.
- **Build:** CMake detects `gtk-layer-shell-0 >= 0.6`. It is optional for
  development; `TARSIER_REQUIRE_LAYER_SHELL=1` (env or `-D`) makes it
  mandatory. CI installs it and builds with it required, then runs
  `make check-session`.
- **Dart side** (`lib/core/shell_surface/`, `lib/services/shell_surface.dart`):
  - After each frame the service computes a policy and sends it only when
    it changes:
    - while an overlay, dialog (`ShellModalityObserver`) or context menu
      is open: full input region and exclusive keyboard;
    - otherwise: only the `InputRegion` widgets (the taskbar and the
      notification pop-ups) take input, and the keyboard stays with apps.
  - The taskbar height is reserved on the output.
  - In this mode the desktop draws no wallpaper.
- **Wallpaper sync** (`lib/core/wallpaper/wallpaper_sync.dart`). It
  resolves the chosen wallpaper to a local file: an asset in the bundle, a
  local file, or an HTTPS download. Downloads are cached, capped at 50 MB,
  and written atomically; plain HTTP is refused. It then repoints
  `$XDG_STATE_HOME/tarsier/wallpaper` atomically and restarts
  `tarsier-wallpaper.service` (swaybg).
- **`io.tarsier.Shell` D-Bus interface** (`lib/services/shell_dbus.dart`):
  `ToggleOverlay(s)`, `ShowOverlay(s)`, `DismissAll`,
  `ShowWallpaperPicker`, `ListActions`, with introspection. It accepts only
  whitelisted action names (S-12).
- **Session** (`system/`):
  - `tarsier.desktop` (Wayland session) and `tarsier-session`, which sets
    the environment and runs `labwc --config-dir`.
  - labwc `rc.xml`:
    - Super opens the launcher; Super+S/A/N/Tab/Esc control the other
      shell surfaces.
    - Super+arrows snap and maximise; Super+Enter opens a terminal.
    - Media keys use `wpctl`.
    - Touchpad tap and natural scrolling are on.
  - `menu.xml`: desktop right-click with Change wallpaper, Terminal and
    Power.
  - `autostart` and `shutdown`, which start and stop
    `tarsier-session.target`.
  - `environment` (Wayland-first toolkits) and the Tarsier `themerc`.
  - systemd user units:
    - `tarsier-session.target` (bound to `graphical-session.target`);
    - `tarsier-shell.service` (`Restart=on-failure`, 5 starts / 60 s);
    - `tarsier-wallpaper.service`.
  - `tarsierctl` (gdbus client, input checked) and `tarsier-wallpaper`
    (swaybg with the user's file, a future default image, or a solid
    colour).
  - `make install-session` / `make check-session` and `system/README.md`.
    `.gitattributes` keeps Linux files LF.

**Files created:** `linux/shell_surface.h`, `linux/shell_surface.cc`,
`lib/core/shell_surface/shell_surface.dart`,
`lib/core/wallpaper/wallpaper_sync.dart`, `lib/services/shell_surface.dart`,
`lib/services/shell_dbus.dart`, `lib/widgets/shell/input_region.dart`,
`system/**` (14 files), `.gitattributes`,
`test/core/shell_surface/shell_surface_test.dart`,
`test/core/wallpaper/wallpaper_sync_test.dart`,
`test/services/shell_dbus_test.dart`, `test/core/fakes/fake_runner.dart`.
**Files modified:** `linux/my_application.cc`, `linux/CMakeLists.txt`,
`.github/workflows/dart.yml`, `Makefile`, `lib/main.dart`,
`lib/services/shell.dart` (`anyOverlayShown`, `showWallpaperPicker`),
`lib/components/shell/shell.dart`, `lib/components/shell/desktop.dart`,
`lib/components/taskbar/taskbar.dart`, `lib/widgets/context_menu.dart`,
`test/core/audio/wpctl_audio_test.dart`, docs.
**Dependencies introduced:**
- Build: `libgtk-layer-shell-dev` (optional; required for distribution
  builds).
- Runtime, in the Tarsier session only: `labwc`, `swaybg`,
  `libgtk-layer-shell0`, `gdbus` (`libglib2.0-bin`).
- No new Dart packages.

**Tests performed (Windows 11, Flutter 3.47.5):** `flutter test`: 112
pass, 1 skipped (symlink replacement; Windows needs extra privileges, CI on
Linux runs it). New tests cover:
- the input/keyboard policy (modal, regions, clipping, equality);
- the channel wire format against a mock native side, and the fallback
  when there is none;
- the modality counter and dialog observer;
- `InputRegion` bounds;
- the D-Bus object (whitelist, bad args, unknown methods and interfaces,
  introspection);
- wallpaper resolution, caching, HTTPS-only, unit restart and the symlink.

`flutter analyze lib test`: 0 errors, no new warnings.
`flutter build web --release`: passes.

**Not tested — needs Linux:**
- Compiling `shell_surface.cc` (CI does it with layer-shell required).
- Everything at runtime under labwc: layer placement, transparency, input
  region and keyboard handover, exclusive zone, systemd units, keybinds,
  the root menu, swaybg restarts.
- The exit checklist is in the roadmap (M4.1).

**Known issues**
- The taskbar still lists only in-process windows, and the overview shows
  nothing for real apps until foreign-toplevel lands (M4.2). Alt-Tab works
  through labwc's own switcher.
- One output only: the surface goes to the compositor's default output.
  Multi-monitor and lock screen are M4.3. There is no screen locker yet,
  so no Super+L.
- If the shell exceeds its restart limit, no fallback panel starts.
- Brightness keys aren't bound (no backend-independent CLI); the
  quick-settings slider works.
- No default Tarsier wallpaper image (branding, M7); swaybg shows a solid
  colour until the user picks one.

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
