<p align="center">
  <img width="128" src="assets/images/logos/tarsier.png" alt="Tarsier logo" />
</p>

# Tarsier Desktop

Tarsier Desktop is a Linux desktop environment and Debian-based operating
system, written in Dart and Flutter. The shell (panel, launcher, quick
settings, notifications, and so on) runs as a Wayland layer-shell client of
the [labwc](https://labwc.github.io/) compositor. It talks to the system
through its standard services (NetworkManager, BlueZ, logind, PackageKit,
accountsservice and others), with polkit deciding every privileged action.

It ships with its own apps: Settings, Files, Text Editor, System Monitor and
Software. It also has a greetd login screen, a Plymouth boot splash, a live
ISO and a Calamares installer.

Tarsier is pre-release software.

## Screenshots

Taken from a real Tarsier session on Debian 13 (labwc, 1280×800) in VirtualBox.

| | |
|---|---|
| ![Desktop with icons and the taskbar](docs/screenshots/desktop.png) | ![Welcome screen on first login](docs/screenshots/welcome.png) |
| **Desktop:** icons, workspaces and the taskbar | **Welcome** on first login |
| ![Launcher with categories and favourites](docs/screenshots/launcher.png) | ![Launcher search results](docs/screenshots/launcher-search.png) |
| **Launcher:** categories, favourites, recents | **Launcher search** |
| ![Quick settings panel](docs/screenshots/quick-settings.png) | ![Settings, Appearance page](docs/screenshots/settings.png) |
| **Quick settings** | **Settings › Appearance:** accent, taskbar, themes |
| ![Settings in dark mode](docs/screenshots/settings-dark.png) | ![Files app](docs/screenshots/files.png) |
| **Dark mode** | **Files** |
| ![greetd login screen](docs/screenshots/login.png) | ![LibreOffice Writer on the Tarsier desktop](docs/screenshots/libreoffice.png) |
| **Login screen** (greetd) | **LibreOffice Writer** in the session |

## Documentation

| Document | Contents |
|---|---|
| [docs/IMPLEMENTATION_ROADMAP.md](docs/IMPLEMENTATION_ROADMAP.md) | Milestones and their exit checks |
| [docs/SYSTEM_ARCHITECTURE.md](docs/SYSTEM_ARCHITECTURE.md) | How the shell, the apps and the system services fit together |
| [docs/SECURITY_AUDIT.md](docs/SECURITY_AUDIT.md) | Security findings and the rules for new code |
| [docs/BRANDING.md](docs/BRANDING.md) | Logo, palette, wallpapers, and how to regenerate them |
| [docs/RELEASING.md](docs/RELEASING.md) | Versions, packages, signing and releases |
| [system/README.md](system/README.md) | Session files and where they are installed |
| [distro/README.md](distro/README.md) | Building the live ISO and the APT repository |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each milestone |

## Development

You need [Flutter](https://docs.flutter.dev/get-started/install) (stable).
Linux is the real target; other platforms run the shell only partly.

```sh
flutter pub get
flutter test                      # unit, widget and fuzz tests
make run target=linux             # run the shell in a window
flutter build linux --release     # the bundle that `make install-session` installs
make deb                          # Debian packages (on Debian 13)
```

## Install from a USB flash drive

Tarsier installs from a bootable **ISO image**. The ISO is a *hybrid*
image, so the same file works as a USB drive, a DVD or a virtual machine
disc; you do not need a separate `.img` file. It boots on BIOS and UEFI
PCs, also with Secure Boot on. It starts a live Tarsier session with an
**Install Tarsier** launcher entry (the Calamares installer). Only amd64
(64-bit x86) is built for now.

### 1. Get the ISO

**From CI (no build needed).** On GitHub, open *Actions › Live ISO*, choose
*Run workflow*, and when it finishes download the `tarsier-desktop-iso`
artifact (kept 7 days). Releases also attach the ISO.

**Or build it yourself** on Debian 13 (trixie), amd64: a PC or a virtual
machine with Flutter installed, about 10 GB free in `/var/tmp`, and an
Internet connection (the build downloads Debian packages). It takes about
half an hour.

```sh
# Debian packages of Tarsier (tarsier-desktop, plymouth-theme-tarsier)
make deb
mkdir -p debs && mv ../tarsier-desktop_*.deb ../plymouth-theme-tarsier_*.deb debs/

# The ISO, with live-build, as root
sudo apt install live-build
sudo distro/build-iso debs out

# Check it
cd out && sha256sum -c SHA256SUMS
```

The result is `out/tarsier-desktop-<version>-amd64.iso`. CI runs the same
build in a privileged `debian:trixie` container
([.github/workflows/iso.yml](.github/workflows/iso.yml)), which you can
also use on any Linux host with Docker or Podman:

```sh
docker run --rm --privileged -v "$PWD:/src" -w /src debian:trixie sh -c '
  apt-get update &&
  apt-get install -y --no-install-recommends live-build debootstrap xorriso squashfs-tools ca-certificates &&
  sh distro/build-iso debs out'
```

To try the ISO before writing a drive, start it in a virtual machine
(VirtualBox: a "Debian (64-bit)" VM with 4 GB of memory; QEMU commands are
in [distro/README.md](distro/README.md#try-it)).

### 2. Write it to a USB drive

Use a drive of at least 2 GB (the ISO is about 1.5 GB). **Everything on it is erased.**

**Linux.** Find the drive, then write with the guarded helper. It writes
only to an unmounted removable or USB disk, asks you to type the device
name again, and reads the drive back to check it:

```sh
lsblk -d -o NAME,SIZE,TRAN,RM,MODEL       # e.g. sdb  14.9G usb 1 SanDisk
sudo distro/write-usb out/tarsier-desktop-<version>-amd64.iso /dev/sdb
```

Without the repository: `sudo dd if=tarsier-desktop-<version>-amd64.iso
of=/dev/sdX bs=4M conv=fsync oflag=direct status=progress` (double-check
`sdX`: dd does not ask). GNOME Disks (*Restore Disk Image*) also works.

**Windows.** Use [Rufus](https://rufus.ie): select the drive and the ISO,
press *Start*, and when Rufus asks how to write the image, choose
**DD Image mode**. [balenaEtcher](https://etcher.balena.io) works too
(*Flash from file*).

**macOS.**

```sh
diskutil list                              # find the drive, e.g. /dev/disk4
diskutil unmountDisk /dev/disk4
sudo dd if=tarsier-desktop-<version>-amd64.iso of=/dev/rdisk4 bs=4m
diskutil eject /dev/disk4
```

### 3. Boot and install

1. Plug the drive in and start the PC. Open the boot menu (often F12, F11,
   F10, Esc or F8, depending on the maker) and choose the USB drive; its
   UEFI entry if there are two.
2. The live session logs in by itself (user `user`, password `live`).
3. Open the launcher and start **Install Tarsier**. Choose the language,
   time zone, keyboard, disk (erase, alongside another system, or manual;
   encryption optional) and your account.
4. Restart and remove the drive when asked.

Secure Boot can stay on. The installer downloads nothing. See
[distro/README.md](distro/README.md) for what the installer does and for
the APT repository that keeps installed systems updated.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence and credits

Tarsier Desktop is licensed under the [Apache License 2.0](LICENSE).

It started as a fork of [Pangolin Desktop](https://github.com/dahliaOS/pangolin_desktop),
copyright 2019–2023 the dahliaOS Authors, also under Apache-2.0. Upstream
copyright notices are kept in the files derived from it. [NOTICE](NOTICE)
credits the dahliaOS authors and the bundled third-party packages, and
[packages/VENDORED.md](packages/VENDORED.md) lists each vendored package's
origin and licence. Tarsier is not affiliated with dahliaOS.
