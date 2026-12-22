# Releasing Tarsier Desktop

## Versions

Tarsier versions name the month of the release: `YYYY.MM`.

| Version | Meaning |
|---|---|
| `2027.01` | The release of January 2027 |
| `2027.01.1`, `2027.01.2` | Fix releases of it (no new features) |
| `2027.01~rc1` | A release candidate before `2027.01` |
| `2027.01~dev3` | A development snapshot towards `2027.01` |

The version lives in one place: the first entry of `debian/changelog`.
Debian sorts `~` before everything, so a snapshot or a candidate always
upgrades to the release (`2027.01~dev3 < 2027.01~rc1 < 2027.01 < 2027.01.1`).
The package is Debian-native: there is no `-1` revision.

`tool/tarsier-version` prints the version after checking it follows the
scheme; `make check-version` runs it and its tests. CI runs both on every
push.

## Making a release

On Debian 13, with the Flutter SDK on PATH:

1. Add a `debian/changelog` entry with the version and `trixie` as the
   distribution (`dch -v 2027.01 -D trixie`), and move the CHANGELOG's
   "Unreleased" notes under the version.
2. `tool/tarsier-version --release` must print the version. It refuses a
   `~dev` snapshot and an `UNRELEASED` entry.
3. `make deb`, then `lintian ../tarsier-desktop_*.deb ../plymouth-theme-tarsier_*.deb`,
   then build the ISO (`distro/README.md`) and publish it with its
   `SHA256SUMS`.
4. Install the package on a clean Debian 13 VM and run the exit checks in
   `docs/IMPLEMENTATION_ROADMAP.md`.
5. Tag the commit `v2027.01` and push the tag.

After the release, start the next snapshot with
`dch -v 2027.02~dev1 -D UNRELEASED`.

Signed tags, signed checksums and the signed APT repository come in M7.3
(see the roadmap).
