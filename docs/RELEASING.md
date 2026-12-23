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

## Keys

One OpenPGP key signs the APT repository, the release checksums and the
release tags. It is kept offline by the maintainers and is never stored in
CI. Create it once:

```sh
gpg --quick-gen-key "Tarsier Desktop Release Signing Key" ed25519 sign 2y
gpg --armor --export <fingerprint> > tarsier-release-key.asc   # publish this
```

Publish the public key and its full fingerprint in two independent places
(the project website and the repository README) so users can check it.
Extend the expiry before it runs out (`gpg --quick-set-expire`); if the key
is ever compromised, revoke it and announce a new one in the same places.

## Making a release

On Debian 13, with the Flutter SDK on PATH:

1. Add a `debian/changelog` entry with the version and `trixie` as the
   distribution (`dch -v 2027.01 -D trixie`), and move the CHANGELOG's
   "Unreleased" notes under the version.
2. `tool/tarsier-version --release` must print the version. It refuses a
   `~dev` snapshot and an `UNRELEASED` entry.
3. Install the packages and the ISO built by CI on clean Debian 13 VMs and
   run the exit checks in `docs/IMPLEMENTATION_ROADMAP.md`.
4. Create a **signed** tag named by `tool/tarsier-version --release --tag`
   (git refs cannot hold `~`, so `2027.01~rc1` is tagged `v2027.01-rc1`)
   and push it:

   ```sh
   git tag -s "$(tool/tarsier-version --release --tag)" -m "Tarsier Desktop 2027.01"
   git push origin v2027.01
   ```

5. The **Release** workflow checks that the tag matches the changelog,
   builds the packages and the ISO, and creates a *draft* GitHub release
   with them and an unsigned `SHA256SUMS` (release candidates are marked
   as pre-releases).
6. Download the draft's files, check them against your own build if you
   can, and sign:

   ```sh
   TARSIER_SIGNING_KEY=<fingerprint> distro/sign-release <download-dir>
   ```

   Upload the new `SHA256SUMS` and `SHA256SUMS.gpg` to the draft
   (replacing the unsigned `SHA256SUMS`), then publish it.
7. Add the packages to the APT repository and upload it
   (`distro/README.md`):

   ```sh
   TARSIER_SIGNING_KEY=<fingerprint> distro/publish-repo <download-dir> repo
   ```

After the release, start the next snapshot with
`dch -v 2027.02~dev1 -D UNRELEASED`.

## Checking a download

```sh
gpg --import tarsier-release-key.asc        # once; check the fingerprint
gpg --verify SHA256SUMS.gpg SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
git verify-tag v2027.01                     # for the source
```

GitHub limits release files to 2 GiB; an ISO larger than that must be
published elsewhere, with the same signed `SHA256SUMS`.