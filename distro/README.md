# Tarsier live ISO

`distro/live/` is a [live-build](https://live-team.pages.debian.net/live-manual/)
configuration for a Debian 13 (trixie) live system with Tarsier Desktop:

- BIOS boot through isolinux, UEFI boot through Debian's signed shim and
  GRUB, so the ISO also boots with Secure Boot on;
- the Tarsier boot splash (`plymouth-theme-tarsier`);
- greetd with the Tarsier login screen. The live user (`user`, password
  `live`) is logged in once automatically; after logging out, the login
  screen appears;
- the session services Tarsier uses (PipeWire, NetworkManager, BlueZ,
  PackageKit, firewalld, Flatpak), common firmware, Firefox;
- the installer: **Install Tarsier** in the launcher (Calamares with
  Tarsier branding).

The image is amd64 only for now.

## Build

On Debian 13, as root, with the packages from `make deb` (or the CI
artifact `tarsier-desktop-deb`) in one directory:

```sh
sudo apt install live-build
make deb && mkdir -p debs && mv ../tarsier-desktop*_*.deb ../plymouth-theme-tarsier_*.deb debs/
sudo distro/build-iso debs out
```

The result is `out/tarsier-desktop-<version>-amd64.iso` with
`out/SHA256SUMS`. The build takes a copy of `distro/live` in
`/var/tmp/tarsier-iso.*` (removed after a successful build, kept after a
failure) and needs about 10 GB of free space there.

CI builds the ISO in the "Live ISO" workflow when `distro/`, `debian/` or
`system/` change, or on demand. It checks that the UEFI loader is signed
by Microsoft's UEFI CA (shim), that the BIOS loader, the kernel and the
image are present, and that the image has the shell, the greeter, the
theme and greetd enabled. The ISO is kept as an artifact for 7 days.

## Write a USB drive

```sh
sudo distro/write-usb out/tarsier-desktop-<version>-amd64.iso /dev/sdX
```

The target must be a whole disk that is removable or on USB, with nothing
mounted, not holding the running system, and at least as large as the ISO;
its name must be typed again (`-y` skips only that question). The drive is
read back and compared with the ISO. Windows and macOS: see the top-level
[README](../README.md#2-write-it-to-a-usb-drive).

## Try it

```sh
qemu-system-x86_64 -enable-kvm -m 4G -smp 2 -cdrom out/tarsier-desktop-*.iso
# UEFI with Secure Boot (Debian: apt install ovmf)
qemu-system-x86_64 -enable-kvm -m 4G -smp 2 -machine q35,smm=on \
  -global driver=cfi.pflash01,property=secure,value=on \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.ms.fd \
  -drive if=pflash,format=raw,file=OVMF_VARS_4M.ms.fd \
  -cdrom out/tarsier-desktop-*.iso
```

(copy `/usr/share/OVMF/OVMF_VARS_4M.ms.fd` to the current directory
first). In VirtualBox, create a "Debian (64-bit)" VM with 4 GB of memory,
enable EFI if wanted, and attach the ISO.

## Installer

**Install Tarsier** (`/usr/local/bin/tarsier-install`) starts Calamares as
root on the live session's display. It asks for the language, time zone,
keyboard, disk (erase, alongside or manual; ext4, btrfs or xfs; optional
encryption) and the first user, who is an administrator; root stays
locked. It then:

1. copies the live image to the disk and configures it for the machine
   (fstab and crypttab, locale, keyboard in `/etc/default/keyboard`, user,
   host name, network connections);
2. removes the live-only packages (live-boot, live-config, Calamares);
3. installs GRUB with `quiet splash`, then runs `finish-install` in the new
   system. That step installs the GRUB package for the machine
   (`grub-efi-amd64` or `grub-pc`, stored in the image so nothing is
   downloaded), adds Debian's signed shim for Secure Boot (UEFI) and the
   removable `\EFI\BOOT\BOOTX64.EFI`, sets the login screen without
   automatic login, and removes the installer.

Nothing is downloaded during the installation, and the installer makes no
network requests (no GeoIP lookup).

## APT repository

Installed systems get `tarsier-desktop` updates from a signed APT
repository, through PackageKit (Settings › Updates and the update
notices), like every other Debian package.

```sh
# Maintainer, with the archive key in the GnuPG keyring:
TARSIER_SIGNING_KEY=<fingerprint> distro/publish-repo debs repo
rsync -a repo/ <host>:/srv/tarsier/            # any static web server
```

`publish-repo` adds the packages with reprepro (suite `trixie`, component
`main`, amd64 and arm64), signs the index (`InRelease`, `Release.gpg`),
checks the signature with only the exported key, and writes the public key
to `repo/tarsier-archive-keyring.gpg`. A client needs that key and the
source from `distro/repo-sources`:

```sh
sudo install -m 644 tarsier-archive-keyring.gpg /usr/share/keyrings/
distro/repo-sources https://<host>/tarsier | sudo tee /etc/apt/sources.list.d/tarsier.sources
```

The source has `Signed-By`, so the Tarsier key is trusted for this
repository only, never for Debian's. To put the repository into the ISO,
build it with both `TARSIER_REPO_URL` (https) and `TARSIER_REPO_KEYRING`.

CI checks this with a throw-away key: APT must accept the repository,
offer the packages from it, and refuse it once its index is changed.

## Layout

| Path | Purpose |
|---|---|
| `build-iso` | Copies the configuration and packages, runs `lb config` and `lb build` |
| `live/auto/config` | `lb config` options (distribution, boot loaders, Secure Boot, boot parameters) |
| `live/config/package-lists/tarsier.list.chroot` | Packages in the image |
| `live/config/includes.chroot/etc/greetd/config.toml` | Login configuration of the live system |
| `live/config/hooks/normal/9000-tarsier.hook.chroot` | Selects the boot splash, enables greetd, gives the greeter GPU access |
| `live/config/hooks/normal/9100-installer-grub.hook.chroot` | Stores `grub-pc` and `grub-efi-amd64` in the image for the installer |
| `live/config/includes.chroot/etc/calamares/` | Installer: module sequence, module settings, branding and slideshow |
| `live/config/includes.chroot/usr/local/bin/tarsier-install` | Starts the installer from the live session |
| `live/config/includes.chroot/usr/local/lib/tarsier-installer/finish-install` | Last installer step, in the installed system |
| `publish-repo` | Adds packages to the signed APT repository |
| `repo-sources` | Prints the APT source (deb822, `Signed-By`) for the repository |
| `sign-release` | Writes and signs `SHA256SUMS` for a release |
| `write-usb` | Writes the ISO to a USB flash drive, with safety checks and read-back verification |
| `test-write-usb` | Tests `write-usb` against a loop device (root; run in CI) |
