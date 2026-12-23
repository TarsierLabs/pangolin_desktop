# Tarsier Desktop — Target System Architecture

Status: **proposal**, written after the Phase 1 audit. Decisions marked
**[Decision]** are recommendations with the rejected alternatives listed.
They can be revisited until the milestone that depends on them starts.

## 1. Layers

```
┌──────────────────────────────────────────────────────────────────────┐
│ D. Tarsier Apps (Flutter, one process each): Settings, Files, …      │
├──────────────────────────────────────────────────────────────────────┤
│ C. Tarsier Shell (Flutter, unprivileged, restartable)                │
│    panel · dock · launcher · notifications · quick settings · lock UI│
│    talks only to: compositor protocols + Tarsier Core D-Bus + std    │
│    freedesktop D-Bus services                                        │
├───────────────────────────────┬──────────────────────────────────────┤
│ Compositor (labwc, wlroots)   │ B/E. Tarsier Core (system services)  │
│ windows, input, outputs,      │ tarsier-sessiond   (user, D-Bus)     │
│ layer-shell, session-lock,    │ tarsier-helper     (system, polkit)  │
│ foreign-toplevel, workspaces  │ + stock services: NetworkManager,    │
│                               │   PipeWire/WirePlumber, BlueZ,       │
│                               │   UPower, logind, accountsservice,   │
│                               │   UDisks2, PackageKit, timedated,    │
│                               │   firewalld, power-profiles-daemon   │
├───────────────────────────────┴──────────────────────────────────────┤
│ A. Linux foundation: kernel + drivers, systemd, udev, D-Bus, polkit  │
└──────────────────────────────────────────────────────────────────────┘
```

Rules:

1. Nothing above layer A runs as root, except `tarsier-helper`, which is
   D-Bus-activated, polkit-gated, and exposes only typed, allow-listed
   operations. It never takes a shell command string.
2. The shell never shells out for system state. It uses D-Bus or Wayland
   protocols. `Process.start` is used only to **launch applications**, through
   one audited launcher (`lib/core/launcher/`).
3. Every shell feature that has a stock freedesktop service uses that service
   directly. Tarsier Core adds only what has no standard owner.
4. Killing the shell must not break networking, audio, Bluetooth,
   notifications to other apps, or the session. Those live in services
   supervised by systemd.

## 2. Tarsier Core inside the Flutter shell (`lib/core/`)

The Flutter side of Tarsier Core is a set of **pure-Dart client libraries**,
one per domain. Each has:

* an abstract interface (`PowerController`, `AppLauncher`, …),
* a Linux implementation that talks D-Bus/Wayland,
* an injectable transport (`ProcessRunner`, a D-Bus object factory) so unit
  tests can verify the exact calls without a Linux host,
* no Flutter widget imports, so the code is reusable by the Tarsier apps.

The existing `lib/services/*` `ServiceFactory` classes stay as the shell's
lifecycle and listenable wrapper around these clients. That keeps
`ServiceBuilderWidget` and its fallback semantics.

| Domain | Backend | First milestone |
|---|---|---|
| Session & power actions | `org.freedesktop.login1` | M2 |
| App launching | XDG Desktop Entry spec, `systemd-run --user --scope` | M2 |
| Notifications | own `org.freedesktop.Notifications` server (existing) | M2 fixes |
| Tray | own `org.kde.StatusNotifierWatcher` (existing) | M2 fixes |
| Network | NetworkManager D-Bus | M3 |
| Audio | PipeWire via WirePlumber (`wpctl` JSON at first, libpipewire FFI later) | M3 |
| Bluetooth | BlueZ D-Bus | M3 |
| Brightness | logind `Session.SetBrightness` + `/sys/class/backlight` read | M3 |
| Displays | `wlr-output-management-unstable-v1` | M4 |
| Users | accountsservice | M5 |
| Storage | UDisks2 | M5 |
| Software | PackageKit + Flatpak (libflatpak via `flatpak` CLI JSON) | M6 |
| Date & time | `org.freedesktop.timedate1` | M5 |
| Firewall | firewalld | M6 |

## 3. Window management

**[Decision] Use an existing wlroots compositor, `labwc`, and make the
Flutter shell a layer-shell client.**

Alternatives considered:

| Option | Pros | Cons |
|---|---|---|
| **A. labwc + layer-shell shell** (chosen) | Mature, small, stacking (floating) WM like the current UX; implements `wlr-layer-shell`, `wlr-foreign-toplevel-management`, `ext-session-lock`, `ext-idle-notify`, `wlr-output-management`, `ext-workspace` (0.8+). Packaged in Debian. | Window decorations and snapping are drawn by labwc, not Flutter. They need a Tarsier labwc theme to match. |
| B. Flutter *is* the compositor (custom embedder, as the zenith project does) | Pixel-perfect control; windows are Flutter textures. | A Wayland compositor plus a custom Flutter embedder is a multi-year project. Any shell crash takes down every app. Violates requirement §4.E. |
| C. Keep `utopia_wm`, X11, run apps nested | No new components. | Cannot manage real apps (see audit §3). X11 is in maintenance mode. |
| D. Wayfire / Hyprland / Mutter | Feature-rich. | Wayfire's plugin ABI is unstable. Hyprland is a tiling-first WM with a heavy dependency set. Mutter cannot host a third-party shell. |

How the shell maps onto labwc:

* The GTK runner uses **gtk-layer-shell** (`linux/shell_surface.cc`,
  enabled by `TARSIER_BACKEND=labwc`). **[Revised in M4.1]** The plan was
  one surface per role (panel/dock/background/overlay). The Flutter GTK
  embedder renders one `FlView` per engine, and running several engines
  would duplicate every service. So the shell is **one transparent
  surface** on the `top` layer, anchored to all edges:
  * The **input region** follows the UI. With nothing modal open, only the
    taskbar and notification pop-ups take pointer input (widgets wrapped
    in `InputRegion`). While an overlay, dialog or menu is open, the whole
    surface does, so clicking outside dismisses it.
  * **Keyboard interactivity** is `exclusive` while something modal is
    open and `none` otherwise, so typing reaches the focused app.
  * A second, empty, input-less surface on the `bottom` layer holds the
    taskbar's **exclusive zone** (the spec ignores exclusive zones on
    surfaces anchored to all four edges).
  * The **wallpaper** is drawn by `swaybg` on the `background` layer
    (`tarsier-wallpaper.service`); the shell keeps its input symlink
    pointing at the user's choice.
  * Policy lives in Dart (`lib/core/shell_surface/`) and the native side
    only applies it, so it is unit-tested.
* Real windows (M4.2). `linux/toplevels.cc` binds
  `zwlr_foreign_toplevel_manager_v1` (v3; the protocol XML is vendored in
  `linux/protocols/` and compiled with `wayland-scanner`).
  - It runs on GDK's own `wl_display`: the registry round trip uses a
    private queue, then the manager moves to the default queue that GDK
    dispatches.
  - On the `io.tarsier/toplevels` method channel it sends `changed` (the
    full state after each `done`), `closed` and `finished`.
  - It accepts `start`, `activate`, `close`, `setMinimized`,
    `setMaximized` and `setFullscreen`, addressed by opaque integer ids.
    Only those, on windows the compositor announced.

  `WindowListService` (`lib/services/window_list.dart`) is the single source
  of windows for the taskbar, the overview and Show Desktop:
  - it uses the compositor in layer-shell mode;
  - otherwise it adapts the in-process `utopia_wm` windows, so development
    on other hosts keeps working.

  Pure logic lives in `lib/core/windows/`:
  - the registry: opening and focus order;
  - app_id → desktop-entry matching;
  - the taskbar click rules.

  Window outputs (`output_enter`/`output_leave`) are reported for
  per-panel taskbars (M4.4).
* Panels (M4.4). Each output has a *panel*: a transparent top-layer
  surface plus a reserver.
  - The primary panel is the runner's window and the engine's implicit
    view, with the whole shell.
  - Every other output gets a secondary panel: an extra `FlView` of the
    same engine (`fl_view_new_for_engine`), created and destroyed with
    the output.
  - The Dart app runs with `runWidget` + `ViewCollection`
    (`ShellViews`). The implicit view renders `Desktop`; the other
    views render `SecondaryPanel`. Services are shared because they
    live in one isolate.
  - `setInputRegion`/`setKeyboardMode` take a view id.
    `computePanelPolicies` gives each view its own input region. Only
    the primary panel goes modal for overlays; menus and dialogs go modal
    on their own view. At most one view holds the keyboard.
  - foreign-toplevel `output_enter`/`leave` give each window its
    wl_output ids. The native side reports the same ids per panel, and
    `windowsForPanel` assigns windows to taskbars.
* Outputs (M4.3). The primary panel sits on one output:
  `TARSIER_OUTPUT` (model or `manufacturer model`; GTK 3 has no
  connector names), else the primary, else the first monitor. GDK monitor
  hotplug moves them. The compositor's `closed` event is caught and the
  surfaces are remapped on another output. Without that, gtk-layer-shell
  would close the window and quit the shell.
* Workspaces come from `ext-workspace-v1`. Snapping, edge tiling, focus
  and decorations come from the labwc config Tarsier ships
  (`system/labwc/`).
* Global shortcuts are labwc keybinds that call `tarsierctl <action>`,
  which calls the shell's `io.tarsier.Shell` D-Bus interface. That interface
  accepts only a fixed list of action names: no commands, no arbitrary
  state. Window shortcuts (snap, maximise, Alt-Tab) are handled by labwc
  itself, so they keep working while the shell is restarting.
* `utopia_wm` stays for in-shell surfaces (overlay stacking and animations).

## 4. Session, boot and recovery

```
systemd → greetd → tarsier-greeter (Flutter, cage kiosk)
                 → user session: labwc
                     └─ systemd --user target: tarsier-session.target
                          ├─ tarsier-shell.service   (Restart=on-failure)
                          ├─ tarsier-sessiond.service
                          ├─ xdg-desktop-portal(-wlr)
                          └─ pipewire, wireplumber (socket-activated)
```

* The shell runs as a **systemd user service** with `Restart=on-failure` and
  `StartLimitBurst`. If it crashes, labwc and the apps keep running and the
  panel reappears. After repeated failures a fallback panel (`waybar`) and a
  user notification take over.
* Lock (M4.3): every request goes through logind (`loginctl lock-session`,
  Super+L, the shell's Lock button). `tarsier-idle.service` (swayidle)
  handles logind's `Lock` signal, idle timeouts and before-sleep. It runs
  `tarsier-lock`, which starts swaylock, an `ext-session-lock-v1` client,
  in its own systemd scope. As a result:
  - a shell or idle-daemon restart never ends the lock;
  - if the locker crashes, the compositor keeps the session locked, as the
    protocol requires;
  - there is no unlock hook: only the password unlocks.

  The shell offers Lock only while that service is active. A Flutter-drawn
  lock surface (the runner would need `ext-session-lock` surfaces, which
  GTK 3 does not provide) is a later option. Any replacement must keep
  these properties.
* Boot splash: Plymouth theme `tarsier`. Bootloader: GRUB on BIOS, systemd-boot
  or shim+GRUB on UEFI with Secure Boot.

## 5. Distribution

**[Decision] Debian 13 "trixie" base, built with `live-build`, installer
Calamares.**

| Option | Why not |
|---|---|
| Ubuntu | Snap coupling; heavier default stack. |
| Fedora | Faster cadence means more breakage for a small team; packaging is fine. |
| Arch | Rolling releases are a poor fit for "install and forget". |
| Buildroot/Yocto | No package ecosystem for end users. |

Calamares supports partitioning, LUKS, user creation, bootloader install and
both BIOS and UEFI. It can be themed with Tarsier branding. Updates go through
APT (PackageKit front-end) plus Flatpak (Flathub) for apps. Recovery uses a
separate live "Tarsier Rescue" boot entry built from the same live image.

## 6. Repository layout (incremental)

The current layout is kept. New top-level directories are added only when
their first real content lands:

```
lib/core/            ← Tarsier Core clients (pure Dart)      [M2]
lib/services/        ← existing shell service wrappers       [kept]
lib/components/      ← existing shell UI                     [kept]
test/                ← unit + widget tests                   [M1]
packages/            ← vendored deps (feature/initial)       [kept]
linux/plugins/       ← native Wayland/GTK plugins            [M4]
system/              ← systemd units, polkit rules, labwc cfg [M4]
distribution/        ← live-build config, Calamares branding [M7]
docs/                ← these documents
```

**M5.1:** Tarsier Settings lives in `lib/settings/` and ships in the shell's
bundle, but runs as its own process:
* `pangolin_desktop --settings` (wrapper `tarsier-settings`), with app id
  `io.tarsier.Settings`;
* an ordinary toplevel: no layer shell and no compositor protocols;
* a unique GApplication.

This shares `lib/core` and the service clients without extracting a
package, and adds no second engine to the install. Settings never writes
state the shell owns:
* shell appearance changes through the typed `DarkMode`/`AccentColor`
  properties of `io.tarsier.Shell`;
* system state goes to the owning daemon (NetworkManager, BlueZ,
  timedated, hostnamed, logind), which asks polkit.

A polkit agent (`tarsier-polkit-agent.service`) runs in the session for
the password prompts.

Extracting `packages/tarsier_core` and an `apps/` tree is reconsidered when
a second app (M5.3) needs its own release cycle.
