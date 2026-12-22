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
