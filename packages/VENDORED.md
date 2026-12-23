# Vendored packages

Every directory under `packages/` is third-party Dart code that is copied
into this repository and used through `path:` dependencies in
`pubspec.yaml`. Each one is built into the shell, so it is part of what we
ship and what we have to keep secure. All of them were imported in commit
`c8ebf95e` (2026-07-26), at the versions below. Keep each package's own
`LICENSE` file; `NOTICE` and `debian/copyright` credit them.

| Directory | Package(s) and version | Upstream | Licence |
|---|---|---|---|
| `dahlia/dsettings` | dsettings 1.0.0 | dahliaOS (no repository recorded) | Apache-2.0 |
| `dahlia/shared` | dahlia_shared 0.0.1 | github.com/dahliaOS/shared, `main` | Apache-2.0 |
| `dahlia/utopia` | utopia_wm 2.2.0+5 | github.com/dahliaOS/utopia, branch `utopia` | Apache-2.0 |
| `dbus.dart` | dbus 0.7.14 | github.com/canonical/dbus.dart | MPL-2.0 |
| `flutter_cached_network_image` | cached_network_image 3.2.4, cached_network_image_platform_interface 2.0.1, cached_network_image_web 1.0.3 | github.com/gauravmehta13/flutter_cached_network_image (a fork of Baseflow's) | MIT |
| `gsettings.dart` | gsettings 0.2.8 | github.com/canonical/gsettings.dart | MPL-2.0 |
| `upower.dart` | upower 0.7.0 | github.com/canonical/upower.dart | MPL-2.0 |
| `xdg.dart` | xdg_desktop 1.0.0 | github.com/HrX03/xdg.dart | MIT |
| `yatl` | yatl 1.0.0, yatl_flutter 0.0.1, yatl_gen 1.0.0 | github.com/HrX03/yatl | MIT (see the open issue below) |
| `zenit_ui` | zenit_ui 0.0.10 | github.com/dahliaOS/zenit_ui, ref `Version-0.0.12` | Apache-2.0 |

MPL-2.0 is a file-level copyleft licence. If you change a file of
`dbus.dart`, `gsettings.dart` or `upower.dart`, the changed file stays
MPL-2.0 and its source must stay available. It is: the source package
contains it.

## Local modifications

Mark every change to vendored code with a `Tarsier:` comment and list it
here, so that an upgrade does not drop it silently.

| File | Change | Why | Since |
|---|---|---|---|
| `dbus.dart/lib/src/dbus_client.dart` (`DBusClient.session`) | When `DBUS_SESSION_BUS_ADDRESS` is unset, the fallback reads `XDG_RUNTIME_DIR` instead of `XDG_USER_DIR` | Upstream 0.7.14 reads a variable nobody sets, so it always guessed `/run/user/<uid>` and ignored the real runtime directory | M8.1 |
| `dahlia/shared/lib/services/customization.dart` (`Preference`) | The default accent is `green` (was `orange`), and the default wallpaper is `images/wallpapers/tarsier-canopy.png` (was dahliaOS's `lucerne.png`) | Tarsier branding. The dahliaOS wallpapers are no longer shipped | Branding |
| `gsettings.dart/lib/src/gvariant_database.dart` (`GVariantDatabase`) | A database file that does not exist reads as empty instead of throwing `PathNotFoundException` | dconf creates `~/.config/dconf/user` only on the first write. On a fresh account upstream made every read fail, and the icon service's one-second poll logged an uncaught error each tick (found on the Debian 13 VM) | VM verification |
| `zenit_ui/lib/src/components/textfield/text_flield.dart` (`ZenitTextField`) | Uses the app's `inputDecorationTheme` when one is set, and zenit's own only otherwise | Tarsier draws every text field as a filled box (`tarsierInputDecorationTheme`); zenit's outlined default made its fields look different from plain `TextField`s | VM verification |

## Open issues

- **yatl_flutter licence.** `yatl/yatl_flutter/LICENSE` is the template
  text "TODO: Add your license here." The other two packages from the same
  upstream repository are MIT, by the same author. Before a stable release,
  ask upstream to confirm the licence, or replace the package. It is
  about 260 lines that connect yatl to Flutter's localisation.
- **dsettings origin.** No upstream repository is recorded. It is dahliaOS
  code under Apache-2.0, according to its own `LICENSE`.
- **No upstream tracking.** Security fixes made upstream after July 2026 do
  not reach us on their own. For each release, check the upstream
  changelogs of `dbus.dart` (the shell's main parser of untrusted input)
  and `flutter_cached_network_image` (it does HTTP).

## Security review (M8.1)

Done by reading the code and searching it for risky APIs. `tool/audit-vendored`
(`make check-vendored`, also run in CI) repeats the search and fails if one
of these APIs appears in a file that is not on its reviewed list.

- **Processes:** no vendored package runs a process (`Process.run` or `Process.start`).
- **Native code (`dart:ffi`):** only `getuid()` from libc, in `dbus.dart`
  and `gsettings.dart`, plus a Windows-only `getsid` that is never loaded on
  Linux.
- **Sockets:**
  - only `dbus.dart`. Its client connects to the bus address taken from the
    environment;
  - its `DBusServer` (the server side) exists only for tests and is never
    started by the shell.
- **HTTP:** only `flutter_cached_network_image`, through
  `flutter_cache_manager`, for images given by URL, such as a wallpaper URL the user enters in the
  wallpaper picker.
- **Environment:** packages read `DBUS_SESSION_BUS_ADDRESS`,
  `DBUS_SYSTEM_BUS_ADDRESS`, `XDG_*`, `GSETTINGS_*`, `DCONF_PROFILE` and
  `HOME`. All of these come from the user's own session.
- **Untrusted input:** messages from any peer on the session bus.
  - `dbus.dart` decodes them. Its decoder checks lengths and signatures.
  - The shell then validates the decoded values before using them. For
    example, notification and tray images go through
    `lib/services/dbus/image.dart`; see `docs/SECURITY_AUDIT.md`, S-26.
  - `test/fuzz/` and `test/services/shell_dbus_test.dart` fuzz those
    entry points.
