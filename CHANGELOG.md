# Changelog

All notable changes to Tarsier Desktop. Each milestone entry lists what was
implemented, the files touched, dependencies, tests and known issues, as
required by `docs/IMPLEMENTATION_ROADMAP.md`.

## [Unreleased]

### M1 — Build hygiene & test harness (branch `feature/m1-build-hygiene`)

**Implemented**
- `pubspec.lock` is now committed (it used to be git-ignored), so builds are
  reproducible. Lock files inside vendored `packages/` stay ignored.
- `/test` is no longer git-ignored. Tests could never be committed before.
- `analysis_options.yaml` excludes `packages/**` (3,593 false errors from
  vendored examples analysed outside their own package) and platform/build
  directories.
- `flutter_test` dev dependency; first widget test.
- `make test` and `make lint` (`flutter analyze lib test`). `make clean` no
  longer deletes the lock file.
- CI (`.github/workflows/dart.yml`): analyze → test → `flutter build linux`
  on `main` and `feature/**`.

**Files modified:** `.gitignore`, `analysis_options.yaml`, `pubspec.yaml`,
`Makefile`, `.github/workflows/dart.yml`.
**Files created:** `pubspec.lock`, `CHANGELOG.md`,
`test/widgets/power_account_button_test.dart`.
**Dependencies introduced:** `flutter_test` (Flutter SDK).

**Tests performed (Windows 11, Flutter 3.47.5):** `flutter analyze lib test`
(0 errors), `flutter test` (all pass), `flutter build web --release` (passes).
**Not performed:** `flutter build linux` (needs a Linux host; CI runs it).

**Known issues**
- `packages/VENDORED.md` (origin/commit/licence of each vendored package) is
  still to do.
- ~130 deprecation infos in `lib/` remain.

### Phase 1 — Audit & architecture (branch `feature/initial`)

- Added `docs/ARCHITECTURE_AUDIT.md`, `FEATURE_GAP_ANALYSIS.md`,
  `SYSTEM_ARCHITECTURE.md`, `IMPLEMENTATION_ROADMAP.md`, `SECURITY_AUDIT.md`.
