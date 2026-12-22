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
  PackageKit, firewalld, Flatpak), common firmware, Firefox.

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

## Layout

| Path | Purpose |
|---|---|
| `build-iso` | Copies the configuration and packages, runs `lb config` and `lb build` |
| `live/auto/config` | `lb config` options (distribution, boot loaders, Secure Boot, boot parameters) |
| `live/config/package-lists/tarsier.list.chroot` | Packages in the image |
| `live/config/includes.chroot/etc/greetd/config.toml` | Login configuration of the live system |
| `live/config/hooks/normal/9000-tarsier.hook.chroot` | Selects the boot splash, enables greetd, gives the greeter GPU access |
