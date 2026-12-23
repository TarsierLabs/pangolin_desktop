# Tarsier branding

Tarsier's identity is a green forest and the tarsier's large amber eyes.
Every branded image is generated from code, so the logo, the icons, the
wallpapers and the boot and installer art stay consistent and can be
regenerated after any change.

## Logo

<img width="96" src="../assets/images/logos/tarsier.png" alt="Tarsier logo">

The logo is a rounded green square holding a tarsier's face: two ears, two
large amber eyes and a small nose. Its source is
`lib/widgets/branding/tarsier_logo.dart`. Shapes and colours are defined
once, on a 256 × 256 grid, and three outputs are drawn from that one
definition:

- `TarsierLogo`, the vector widget used in the shell, the greeter and the
  welcome screen. `TarsierLockup` adds the "Tarsier" wordmark next to it.
- `paintTarsierLogo()`, which renders the PNGs.
- `tarsierLogoSvg()`, which writes the scalable icon. A test fails if the
  committed SVG no longer matches the code.

Usage rules:

- Keep the logo square, with clear space of at least a quarter of its size.
- On a green background, use the badge-less face (`badge: false`).
- Don't recolour the eyes. Amber is the only warm colour in the identity.

## Palette

| Name | Hex | Use |
|---|---|---|
| Green | `#078D48` | Brand colour and the default accent (`BuiltinColor.green`); window borders, menu highlight, lock-screen ring |
| Green light | `#34C27A` | Top of gradients, the progress bar |
| Green pale | `#BDEFD0` | Text on dark green; the "clear" ring of the lock screen |
| Green dark | `#05592F` | Bottom of gradients, ears |
| Forest | `#0B2A1C` | Dark backgrounds: greeter, boot splash, installer sidebar, lock screen |
| Forest deep | `#04120B` | Bottom of dark gradients |
| Amber | `#F6B93B` → `#E08E1B` | The eyes only |

Window decorations (`system/themes/Tarsier/labwc/themerc`) use dark surfaces
tinted toward forest green (`#1D2A23` active, `#19211D` inactive), with the
brand green for highlights.

## Wallpapers

There are four. Each one is 3840 × 2160 and rendered from code with fixed seeds.

| File | Description |
|---|---|
| `tarsier-canopy.png` | Default. Night canopy: layered green hills, a soft moon glow, fireflies |
| `tarsier-canopy-light.png` | The same scene by day, in pale mint and greens |
| `tarsier-leaves.png` | Large leaves reaching in from both edges, with a calm middle |
| `tarsier-bohol.png` | The Chocolate Hills of Bohol, home of the Philippine tarsier: rows of rounded haystack hills with chocolate-brown tops in the morning mist, under a dawn sky, framed by jungle leaves |

They ship in the shell bundle (`assets/images/wallpapers/`). When nothing
else is set, `tarsier-wallpaper` draws the default straight from the bundle,
so there is no second copy under `/usr/share/backgrounds`. Settings saved by
older versions that name the removed dahliaOS wallpapers fall back to the
default.

## Where the branding appears

| Place | Files |
|---|---|
| Shell: welcome screen, compact launcher, default accent and wallpaper | `lib/components/overlays/welcome_overlay.dart`, `.../launcher/compact_launcher_overlay.dart`, `packages/dahlia/shared/lib/services/customization.dart` (local change, see `packages/VENDORED.md`) |
| Login screen | `lib/greeter/greeter_view.dart`, `greeter_app.dart` |
| Icon theme (`tarsier`, 16–512 px and scalable) | `system/icons/hicolor/`, installed by `make install-session` |
| Boot splash | `system/plymouth/tarsier/` (logo, progress bar, forest background) |
| Installer | `distro/live/config/includes.chroot/etc/calamares/branding/tarsier/`, `tarsier-install.desktop` (`Icon=tarsier`) |
| Lock screen | `system/swaylock/config` |
| Window decorations | `system/themes/Tarsier/labwc/themerc` |
| Web demo | `web/` icons, favicon, manifest and page metadata |

## Regenerating the images

```sh
flutter test tool/branding/render_branding_test.dart
```

This rewrites every PNG listed above, the SVG and `web/favicon.ico`.
Rendering is deterministic: running it twice gives identical files. The
installer's wordmark uses the Roboto font that ships with the Flutter SDK
(Apache-2.0). If `FLUTTER_ROOT` is not set, the tool works out the SDK path
from the test runner. Commit the regenerated files together with the code
change.

## Checking the screens without a VM

```sh
flutter test tool/screenshots/render_screens_test.dart
```

This renders the login screen (the user list and the password prompt), the
welcome card (light and dark) and Settings to `build/screenshots/`, with the
real fonts, assets and theme. The panel, the compositor, the boot splash and
the lock screen need a running system.
