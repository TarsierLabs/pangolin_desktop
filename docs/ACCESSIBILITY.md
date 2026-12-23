# Accessibility in Tarsier Desktop

This page explains how Tarsier handles text size, contrast, motion and the
screen reader, and how to check them. It is written for users,
administrators and contributors.

## Where the settings live

Tarsier keeps no accessibility settings of its own. It uses the desktop's
standard GSettings keys, so GTK and Qt apps, Orca, Flutter apps and
`xdg-desktop-portal` all follow the same choices.

| Setting (Settings › Accessibility) | Schema | Key |
|---|---|---|
| Text size: 100 %, 125 %, 150 %, 200 % | `org.gnome.desktop.interface` | `text-scaling-factor` |
| High contrast | `org.gnome.desktop.a11y.interface` | `high-contrast` |
| Reduce motion | `org.gnome.desktop.interface` | `enable-animations` (inverted) |
| Screen reader | `org.gnome.desktop.a11y.applications` | `screen-reader-enabled` |

Turning on the screen reader also sets
`org.gnome.desktop.interface toolkit-accessibility`, which makes GTK
applications expose their accessibility tree.

The `tarsier-desktop` package depends on `gsettings-desktop-schemas` and a
GSettings backend (`dconf-gsettings-backend`). If they are missing, the
Settings page says so, and every Tarsier app uses the defaults.

A change made anywhere applies at once to the shell, the greeter and every
bundled app. That includes changes from Settings, from `gsettings set`, or
from another desktop's control panel.

### Text size

Text size is applied as an exact scale, from 0.5 to 3.0. A value set outside
Settings, such as 110 %, is kept and shown as it is. Layouts that would clip
at 200 % give the text its own row; Settings › Accessibility has a test for
this.

### High contrast

High contrast switches every Tarsier surface to pure black or pure white,
uses strong outlines, and raises the accent to 7:1 contrast (WCAG AAA). It
also turns on when the platform requests it, for example through the
desktop portal.

### Accent colours and contrast

Every theme goes through `tarsierTheme()` in
`lib/widgets/branding/tarsier_theme.dart`. It keeps the hue of the chosen
accent and moves its lightness only as far as needed for two things:

- accent text and controls must have at least 4.5:1 contrast with the
  theme's surfaces (WCAG AA);
- text on accent buttons, black or white, must reach the same ratio.

The brand green `#078D48` becomes slightly darker in the light theme and
lighter in the dark theme. Tests check every built-in accent, in light and
dark, normal and high contrast.

### Reduce motion

With reduce motion on, the following open and close without animation:

- overlays: launcher, quick settings, notifications, power and account
  menus;
- window docking;
- taskbar indicators;
- the tray arrow;
- the greeter card.

GTK applications that honour `enable-animations` stop animating too. In code,
use `motionDuration(context, duration)` from
`lib/widgets/accessibility_scope.dart` for every new animation.

## Screen reader (Orca)

- **Turning it on:** use Settings › Accessibility › Screen reader, or press
  **Super+Alt+S** anywhere in the session.
- **Running it:** `tarsier-screen-reader.service`, a systemd user unit
  started with the session, watches the key. It runs `orca --replace` while
  the key is on and stops Orca when it is turned off.
- **Packages:** Orca and `at-spi2-core` are recommended packages and are
  part of the live ISO. Without Orca, Settings says to install the `orca`
  package.

From a terminal:

```sh
/usr/lib/tarsier/tarsier-screen-reader status   # on | off
/usr/lib/tarsier/tarsier-screen-reader toggle
journalctl --user -u tarsier-screen-reader
```

Flutter's Linux engine publishes the semantics tree to AT-SPI through ATK,
so Orca reads Tarsier's own widgets.

## Keyboard and labels

**Taskbar buttons** are reached with Tab and opened with Enter or Space:

- applications;
- search;
- overview;
- system tray;
- notifications;
- quick settings.

Each shows a focus ring and is announced with its name and whether its
panel is open.

**Icon-only buttons** have a name, which is shown on hover and read aloud:

- the quick-settings buttons;
- the launcher's Settings, Account and Power buttons;
- the window buttons (Minimize, Maximize or Restore, Close).

The volume and brightness sliders are named, and quick-settings toggles are
announced as switches with their state.

The keyboard also opens and closes panels:

- the Super key on its own opens the launcher;
- **Super+Escape** closes every Tarsier panel, wherever the focus is;
- **Escape** closes them while a panel or the taskbar has keyboard focus.

**Text fields** are filled boxes (`tarsierInputDecorationTheme`). There is no
underline, and the label does not float above the box. Keyboard focus draws
a 2 px accent outline around the box. In high contrast, the box also has an
outline when it does not have focus. When you add a field:

- give it a `labelText`. Screen readers read it as the field's name;
- give it the same text as `hintText`, unless an example is more useful.
  Flutter hides a never-floating label while the field has focus, so without
  a hint a focused, empty field shows nothing;
- do not use a `labelText` on a dropdown: a dropdown always shows a value, so
  its label would never appear. Wrap it in `FieldCaption`, a fixed caption
  above the box.

## The login screen

The greeter runs as greetd's `_greetd` user, so it reads that user's
GSettings. In practice these are the system defaults. An administrator can
turn on large text or high contrast for the login screen with a dconf
system profile, for example `/etc/dconf/db/local.d/00-a11y`:

```ini
[org/gnome/desktop/interface]
text-scaling-factor=1.5

[org/gnome/desktop/a11y/interface]
high-contrast=true
```

Then run `dconf update`. Users cannot yet toggle these on the login screen
itself, and Orca does not run there yet: see Known gaps.

## Desktop portal

`/usr/share/xdg-desktop-portal/tarsier-portals.conf` makes the GTK backend
answer the Settings portal, file choosers and the other portals.
`xdg-desktop-portal-wlr` handles screen capture. With this in place,
Flutter, GTK and Electron apps read text size, contrast, reduced motion and
the colour scheme through the portal.

## Testing

Automated tests:

- `test/core/accessibility/`: the GSettings store. It reads the right keys,
  writes only changed keys, handles missing schemas and reports changes.
- `test/widgets/accessibility_test.dart`:
  - the contrast matrix for every accent;
  - the scope: text size, motion, contrast and live changes;
  - the Settings page, including Flutter's `textContrastGuideline` and
    `labeledTapTargetGuideline` in light, dark, high contrast and 200 %
    text.
- `test/greeter/greeter_test.dart`: the same two guidelines on both greeter
  screens.

Manual checks, on a VM or real hardware:

1. **Screen reader:** press Super+Alt+S; Orca says "Screen reader on". Tab
   through the taskbar; Orca reads each button's name, and "expanded" when
   its panel is open. Press Super+Alt+S again; Orca stops.
2. **Text size and contrast:** in Settings › Accessibility, set the text
   size to 200 % and turn on high contrast. The shell, Settings and a GTK
   app (for example `gnome-text-editor` or `foot`'s GTK dialogs) follow
   without a restart.
3. **Reduce motion:** with reduce motion on, the launcher and quick
   settings appear at once.

## Known gaps

- **Labels:** the new names are in English. The shell's other strings come
  from the vendored, generated locale package, which has no entries for
  them yet.
- **Login screen:** it has no accessibility toggles and no screen reader:
  cage has no key bindings, and `_greetd` has no audio session.
- **Bundled apps:** Files, Software, System Monitor and Text Editor follow
  text size, contrast and motion. Their icon-only buttons are standard
  `IconButton`s with tooltips, but they have not had an Orca walkthrough
  yet.
- **Welcome card:** its contrast is covered by the theme tests, not by its
  own guideline test.
