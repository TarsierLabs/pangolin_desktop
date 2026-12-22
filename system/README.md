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
    └─ tarsier-wallpaper.service  swaybg on the background layer
```

## Files

| Source | Installed to | Purpose |
|---|---|---|
| `session/tarsier.desktop` | `/usr/share/wayland-sessions/` | Session entry for display managers |
| `session/tarsier-session` | `/usr/bin/` | Sets `XDG_CURRENT_DESKTOP`, `TARSIER_BACKEND=labwc`, starts labwc |
| `labwc/*` | `/usr/share/tarsier/labwc/` | labwc config: `rc.xml` (keybinds, theme), `menu.xml`, `autostart`, `shutdown`, `environment` |
| `themes/Tarsier/labwc/themerc` | `/usr/share/themes/Tarsier/labwc/` | Window decoration colours |
| `systemd/user/*` | `/usr/lib/systemd/user/` | Session target, shell and wallpaper services |
| `bin/tarsierctl` | `/usr/bin/` | Calls the shell's `io.tarsier.Shell` D-Bus interface |
| `libexec/tarsier-wallpaper` | `/usr/lib/tarsier/` | Starts swaybg with the user's wallpaper |

The Linux bundle (`flutter build linux --release`) goes to
`/usr/lib/tarsier/shell/`.

## Install (development machine)

Debian 13 / Ubuntu 24.04 packages:

```sh
sudo apt install labwc swaybg libgtk-layer-shell0 libglib2.0-bin \
    pipewire wireplumber network-manager bluez
# build dependencies
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev \
    libgtk-layer-shell-dev libxml2-utils
TARSIER_REQUIRE_LAYER_SHELL=1 flutter build linux --release
sudo make install-session
```

Log out and pick **Tarsier** in the display manager. Without a display
manager, run `tarsier-session` from a text console.

## Debugging

```sh
journalctl --user -u tarsier-shell -f      # shell log
systemctl --user restart tarsier-shell     # restart only the shell
tarsierctl list                            # is the shell on the bus?
tarsierctl toggle launcher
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
| Super+Up / Down / Left / Right | Maximise / minimise / snap left / snap right |
| Super+Enter | Terminal (`x-terminal-emulator`) |
| Alt+Tab, Alt+F4, … | labwc defaults |

User overrides: copy `/usr/share/tarsier/labwc` to
`~/.config/tarsier/labwc` and edit. labwc reads only one configuration
directory.
