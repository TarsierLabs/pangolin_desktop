# Tarsier session

These files turn the Flutter shell into a desktop session on the
[labwc](https://labwc.github.io) Wayland compositor. labwc manages real
application windows (decorations, moving, snapping, Alt-Tab). The shell
runs as a **layer-shell client**: one transparent surface on the top layer
that draws the taskbar, launcher, quick settings and notifications.

```
greeter (GDM/SDDM/greetd) → tarsier.desktop → tarsier-session → labwc
  labwc autostart → systemctl --user start tarsier-session.target
    ├─ tarsier-shell.service      the Flutter shell (Restart=on-failure)
    ├─ tarsier-wallpaper.service  swaybg on the background layer
    ├─ tarsier-desktop.service    desktop icons (the Desktop folder) on the bottom layer
    ├─ tarsier-idle.service       swayidle: lock, screen off, lock before sleep
    └─ tarsier-night-light.service wlsunset: warmer colours in the evening (when on)
```

## Files

| Source | Installed to | Purpose |
|---|---|---|
| `session/tarsier.desktop` | `/usr/share/wayland-sessions/` | Session entry for display managers |
| `session/tarsier-session` | `/usr/bin/` | Sets `XDG_CURRENT_DESKTOP`, `TARSIER_BACKEND=labwc`, starts labwc |
| `labwc/*` | `/usr/share/tarsier/labwc/` | labwc config: `rc.xml` (keybinds, theme), `menu.xml`, `autostart`, `shutdown`, `environment` |
| `themes/Tarsier/labwc/themerc` | `/usr/share/themes/Tarsier/labwc/` | Window decoration colours |
| `systemd/user/*` | `/usr/lib/systemd/user/` | Session target; shell, wallpaper, desktop icons, idle, night light and polkit-agent services |
| `bin/tarsierctl` | `/usr/bin/` | Calls the shell's `io.tarsier.Shell` D-Bus interface |
| `bin/tarsier-settings` | `/usr/bin/` | Starts Tarsier Settings (`--page=<id>` optional) |
| `applications/io.tarsier.Settings.desktop` | `/usr/share/applications/` | Settings launcher entry |
| `bin/tarsier-system-monitor` | `/usr/bin/` | Starts the System Monitor |
| `applications/io.tarsier.SystemMonitor.desktop` | `/usr/share/applications/` | System Monitor launcher entry |
| `bin/tarsier-files` | `/usr/bin/` | Starts Files (a new window; an optional folder or `file://` URI) |
| `applications/io.tarsier.Files.desktop` | `/usr/share/applications/` | Files launcher entry; handles `inode/directory` |
| `bin/tarsier-text-editor` | `/usr/bin/` | Starts the Text Editor (a new window; files or `file://` URIs as tabs) |
| `applications/io.tarsier.TextEditor.desktop` | `/usr/share/applications/` | Text Editor launcher entry; handles `text/plain` and common text types |
| `bin/tarsier-software` | `/usr/bin/` | Starts Software (unique: a second launch raises the window) |
| `applications/io.tarsier.Software.desktop` | `/usr/share/applications/` | Software launcher entry |
| `libexec/tarsier-polkit-agent` | `/usr/lib/tarsier/` | Runs the installed polkit authentication agent |
| `libexec/tarsier-outputs` | `/usr/lib/tarsier/` | Applies the display layout saved by Settings (`outputs.conf`) at login and on hotplug |
| `libexec/tarsier-labwc-config` | `/usr/lib/tarsier/` | Builds the session's labwc directory with the input settings (`input.conf`) |
| `libexec/tarsier-wallpaper` | `/usr/lib/tarsier/` | Starts swaybg with the user's wallpaper |
| `libexec/tarsier-idle` | `/usr/lib/tarsier/` | Starts swayidle with the user's idle settings (lock, screen off, suspend) |
| `libexec/tarsier-night-light` | `/usr/lib/tarsier/` | Starts wlsunset with the night light settings (`night-light.conf`); exits when off |
| `libexec/tarsier-set-locale` | `/usr/lib/tarsier/` | Run as root through pkexec (polkit action `io.tarsier.set-locale`): writes the system language and formats to `/etc/default/locale` for Settings | `/usr/lib/tarsier/` | Starts swaylock in its own scope |
| `swaylock/config` | `/usr/share/tarsier/swaylock/` | Lock screen colours |
| `libexec/tarsier-greeter` | `/usr/lib/tarsier/` | The login screen: the greeter in cage, run by greetd |
| `greetd/config.toml` | `/usr/share/tarsier/greetd/` | greetd configuration for the login screen (copy to `/etc/greetd/`) |
| `plymouth/tarsier/*` | `/usr/share/plymouth/themes/tarsier/` | Boot splash (package `plymouth-theme-tarsier`, `make install-plymouth`) |

The Linux bundle (`flutter build linux --release`) goes to
`/usr/lib/tarsier/shell/`.

## Install the package

On Debian 13, the `tarsier-desktop` package installs everything below
and pulls in the session's dependencies. Build it with `make deb` (see
`debian/README.source`), or take the `.deb` from the CI run's
`tarsier-desktop-deb` artifact:

```sh
sudo apt install ./tarsier-desktop_2026.12~dev1_amd64.deb
```

## Install (development machine)

Debian 13 / Ubuntu 24.04 packages:

```sh
sudo apt install labwc swaybg swayidle swaylock wlopm libgtk-layer-shell0 libglib2.0-bin \
    pipewire wireplumber network-manager bluez polkit-gnome wlr-randr accountsservice xkb-data foot \
    packagekit firewalld flatpak
# build dependencies
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev \
    libgtk-layer-shell-dev libwayland-dev libxml2-utils
TARSIER_REQUIRE_LAYER_SHELL=1 flutter build linux --release
sudo make install-session
```

Log out and pick **Tarsier** in the display manager. Without a display
manager, run `tarsier-session` from a text console.

### Updates and firewall

Settings › Updates uses PackageKit (`packagekit`, which also installs the
`packagekit-offline-update` service). "Restart & Install" downloads the
updates, then `pk-offline-update` installs them in `system-update.target`
during the restart, while no desktop application runs.

Settings › Firewall uses firewalld. Debian does not install a firewall by
default; with `firewalld` installed, the default zone (`public`) blocks
incoming connections except SSH and DHCPv6. Settings never enables it
silently: turning it on is a user action, authorized by polkit.

Both daemons ask polkit for every change, through the session's polkit
agent (`tarsier-polkit-agent`). No Tarsier helper runs as root.

### Update notifications

The shell looks for updates through PackageKit 5 minutes after login and
every 6 hours, refreshing the package lists at most once a day without
ever asking for a password. New updates cause one notice; **View Updates**
opens `tarsier-settings --page=updates`. What was announced is kept in
`~/.local/state/tarsier/update-notifier`; delete it to be told again.

### Software

Software (`tarsier-software`) searches Debian packages through PackageKit
and Flatpak apps through the `flatpak` command. Every Debian install or
removal is simulated first and shown for confirmation; a removal that
would take away a package the system needs (apt, dpkg, libc6, systemd,
labwc, the kernel, `tarsier-*`, …) is refused. Debian's `flatpak` package
adds no remote: **Add Flathub** in Software adds it for the current user,
so Flatpak apps install into `~/.local/share/flatpak` without a password.

## Login screen

The Tarsier login screen is a greeter for [greetd](https://sr.ht/~kennylevinsen/greetd/).
greetd runs it as its own unprivileged user (`_greetd`) inside the `cage`
kiosk compositor. The greeter lists the accounts from accountsservice (or
asks for a user name), asks what PAM asks (password, one-time code), lets
you pick the Wayland session from `/usr/share/wayland-sessions` (Tarsier
first) and offers Restart and Shut Down through logind. Once PAM accepts,
it hands the session command to greetd and exits; greetd then starts the
session. The password goes only to greetd, over its socket; the greeter
never stores or logs it.

```sh
sudo apt install greetd cage
sudo cp /usr/share/tarsier/greetd/config.toml /etc/greetd/config.toml
sudo systemctl disable gdm3 sddm lightdm 2>/dev/null; sudo systemctl enable greetd
```

## Boot splash

```sh
sudo apt install ./plymouth-theme-tarsier_*.deb   # or: sudo make install-plymouth
sudo plymouth-set-default-theme -R tarsier        # rebuilds the initramfs
```

Add `quiet splash` to `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub`
and run `sudo update-grub` if the splash does not show.

## Debugging
```sh
journalctl --user -u tarsier-shell -f      # shell log
systemctl --user restart tarsier-shell     # restart only the shell
tarsierctl list                            # is the shell on the bus?
tarsierctl toggle launcher
tarsier-settings --page=about              # Settings on a page
journalctl --user -u tarsier-polkit-agent   # is an agent running?
busctl --user get-property io.tarsier.Shell /io/tarsier/Shell io.tarsier.Shell DarkMode
busctl --user set-property io.tarsier.Shell /io/tarsier/Shell io.tarsier.Shell TaskbarPosition s left
```

Run the shell as an ordinary window on any desktop (no layer-shell, draws
its own wallpaper) by leaving `TARSIER_BACKEND` unset.

## Keybindings

| Keys | Action |
|---|---|
| Super | Launcher |
| Super+S / Super+A / Super+N | Search / Quick settings / Notifications |
| Super+Tab | Overview |
| Super+Esc | Close shell surfaces |
| Super+L | Lock the screen (`loginctl lock-session`) |
| Super+I | Settings (`tarsier-settings`) |
| Ctrl+Shift+Esc | System Monitor (`tarsier-system-monitor`) |
| Super+E | Files (`tarsier-files`) |
| Super+Up / Down / Left / Right | Maximise / minimise / snap left / snap right |
| Super+Enter | Terminal (`x-terminal-emulator`; install `foot`) |
| Alt+Tab, Alt+F4, … | labwc defaults |

User overrides: copy `/usr/share/tarsier/labwc` to
`~/.config/tarsier/labwc` and edit. labwc reads only one configuration
directory, so with an override (`rc.xml` present) the Keyboard & Mouse
settings no longer apply.

## Keyboard, mouse and touchpad

Settings › Keyboard & Mouse writes `~/.config/tarsier/input.conf`. Until
the user picks a layout there, the system layout from
`/etc/default/keyboard` (set by the installer, or by `dpkg-reconfigure
keyboard-configuration`) is used; the login screen uses it too.
`tarsier-labwc-config` turns it into the labwc directory for the session:

1. it copies `/usr/share/tarsier/labwc` to `$XDG_RUNTIME_DIR/tarsier/labwc`;
2. it rewrites the `rc.xml` blocks between the `<!-- tarsier:keyboard-* -->`
   and `<!-- tarsier:libinput-* -->` markers;
3. it appends `XKB_DEFAULT_LAYOUT/VARIANT/OPTIONS` to `environment`.

`tarsier-session` starts labwc on that directory. Settings runs the script
with `--reconfigure` to apply changes. The file is parsed, never sourced, and
a line whose value does not match its pattern is ignored:

```
repeat_rate=25            # 1-100 per second
repeat_delay=600          # 150-2000 ms
layout=us,de              # XKB layouts, up to 4
variant=,nodeadkeys       # one per layout
options=caps:escape,compose:ralt
left_handed=no
touchpad_natural_scroll=yes
touchpad_tap=yes
touchpad_disable_while_typing=yes
touchpad_pointer_speed=0  # -1 to 1
mouse_natural_scroll=no
mouse_pointer_speed=0
```

To pair Bluetooth devices, open Settings › Bluetooth. Settings is BlueZ's
pairing agent only while that page is open.

## Locking and idle

Every lock request goes through logind: `loginctl lock-session`, Super+L
and the shell's Lock button. tarsier-idle (swayidle) handles logind's
`Lock` signal and runs tarsier-lock. That script starts swaylock, an
`ext-session-lock-v1` client, in its own systemd scope. As a result:

- restarting the shell or tarsier-idle never ends the lock;
- if swaylock crashes, labwc keeps the session locked. Recover from a text
  console with `loginctl lock-session`, which starts a new locker;
- nothing unlocks without the password: there is no unlock handler.

Idle settings live in `~/.config/tarsier/idle.conf`. Only `key=seconds`
lines are read, `0` means never, and values under 30 become 30.

```
lock_after=300
screen_off_after=600
```

Apply changes with `systemctl --user restart tarsier-idle`.

## Display layout

Settings › Display changes resolution, scale, rotation and the left-to-right
order through `wlr-randr` (labwc's `wlr-output-management`). A change must
be confirmed within 15 seconds or it is undone. Confirmed layouts are saved
to `~/.config/tarsier/outputs.conf` and applied by `tarsier-outputs` from
the autostart, before the shell starts. The file is parsed, not sourced:
a line with any invalid field is ignored, disconnected outputs are skipped,
and a layout with every display off is never applied. The shell runs
`tarsier-outputs` again when the set of connected monitors changes. Delete
the file to go back to the compositor's defaults.

## Outputs

Every output has a taskbar.

- **Primary panel** (the whole shell: launcher, quick settings,
  notifications, pinned apps). By default it is on the primary or first
  monitor. Set `TARSIER_OUTPUT` in `~/.config/tarsier/labwc/environment`
  to pick one by its model name (or `manufacturer model`), as listed by
  `wlr-randr`.
- **Secondary panels** on the other outputs: the windows on that output and
  a clock.

Each taskbar lists the windows on its output. Windows whose output is
unknown appear on the primary panel. When an output is unplugged, its
panel goes away. If it was the primary output, the primary panel moves to
another one.

`TARSIER_MULTI_PANEL=0` keeps a single panel.
