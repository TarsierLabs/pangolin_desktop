# Tarsier Desktop — Security Audit (Phase 1)

Scope: the Flutter shell in `lib/` on branch `feature/initial`. The vendored
code in `packages/` was **not** reviewed line by line. It needs a separate
dependency review (finding S-10). Severity uses: Critical / High / Medium /
Low.

| ID | Severity | Finding | Location | Status |
|---|---|---|---|---|
| S-01 | **High** | Wi-Fi password passed as a command-line argument to `nmcli`. On Linux, argv is world-readable via `/proc/<pid>/cmdline` and `ps`, so any local user or process can read the PSK while the command runs. | `lib/services/network_manager.dart` (`networkTile`) | **Fixed in M3**: `nmcli` removed; `lib/core/network/network_manager_client.dart` sends the PSK inside the `AddAndActivateConnection` settings dict over D-Bus. A profile created for a failed attempt is deleted. |
| S-02 | **High** | After every Wi-Fi connect, the shell `curl`s `https://packages.dahliaos.io/validation.get`. This sends a beacon to a third-party server the user doesn't control and identifies the device as a dahliaOS/Pangolin install. The result also drives UI ("no internet") from an external server's response. | same | **Fixed in M2.** Beacon removed; connectivity comes from NetworkManager's own `Connectivity` property in M3. |
| S-03 | Medium | `.desktop` `Exec` is split on spaces and run directly. Quoted arguments are mangled, and unknown field codes are passed through. This isn't shell injection (no shell is involved), but argument confusion can turn a quoted path into several arguments, for example `--option=value` coming from a file name. | `lib/services/application.dart` | **Fixed in M2.** Spec-compliant parser (quoting, escapes, field codes, `%%`); file/URL codes dropped unless the caller supplies them; launched without a shell. |
| S-04 | Medium | Power off and reboot call the `poweroff`/`reboot` binaries. This bypasses logind inhibitors (unsaved work, ongoing updates), can't work without privileges unless binaries are setuid or wrapped, and failures are silent. | `lib/utils/action_manager/action_manager.dart` | **Fixed in M2.** logind D-Bus `PowerOff`/`Reboot`/`Suspend` with `interactive=true` so polkit decides; errors surfaced to the user. |
| S-05 | Medium | Wallpaper fetch from Bing over **plain HTTP** (`http://www.bing.com/...`). A MITM can serve an arbitrary image to the image decoders. | `lib/utils/data/globals.dart` | **Fixed in M3**: HTTPS; bogus CORS request headers removed. |
| S-06 | Medium | Online wallpaper sources (GitHub API, Bing) are contacted without consent. Privacy leak. | same | **Mitigated (M5.2):** online sources are opt-in (Settings › Privacy or the picker's switch; default off). While off, the picker shows bundled and `/usr/share/backgrounds` wallpapers, no URL field or Bing button, and online history entries stay unloaded. The background service does not download new wallpapers, and the in-process wallpaper falls back to a bundled image. Downloads are HTTPS only. |
| S-07 | Medium | Release builds log nothing (`if (kDebugMode)` wraps all handling). There is no audit trail and no crash diagnostics. | `lib/utils/other/logging.dart` | **Fixed in M2.** Release logs at INFO+ to stderr, which journald captures once the shell runs as a systemd user unit. |
| S-08 | Low | The notification server accepts unlimited notifications from any session-bus peer. A misbehaving app can grow shell memory without bound. | `lib/services/notifications.dart` | **Fixed in M3**: at most 50 per app and 200 in total; the oldest are closed with reason *expired*. |
| S-09 | Low | The tray watcher evicts an existing item when **either** name **or** path matches. Any client can unregister another app's tray icon by registering the same object path. | `lib/services/tray.dart` | **Fixed in M2** (match on name **and** path). |
| S-10 | Medium | ~1,000 vendored third-party files in `packages/` have no recorded origin, commit or licence. Upstream security fixes aren't tracked. | `packages/` | Open → M1 follow-up (`packages/VENDORED.md` + periodic diff against upstream) |
| S-11 | Low | `NotificationAction ==` returns `true` for **any** non-`NotificationAction` object. This is a correctness bug in action de-duplication, with no direct security impact. | `lib/services/notifications.dart` | **Fixed in M2** |
| S-13 | Info | New in M4.3: screen locking and the idle configuration file. | `system/libexec/tarsier-{idle,lock}`, `lib/core/session/` | **By design, constrained:** the locker runs in its own systemd scope, outside the shell's and the idle daemon's cgroups, so neither can kill it. There is no logind `Unlock` handler, so nothing unlocks without the password. ext-session-lock keeps the session locked if the locker crashes. `idle.conf` is parsed, never sourced: only `key=digits` lines, and 1–29 is raised to 30, so a hostile value cannot cause an endless lock loop. The Lock button is shown only while a locker is running, so it never silently fails to lock. |
| S-15 | Info | New in M5.2: Settings manages user accounts, writes `outputs.conf` and `mimeapps.list`, and runs `wlr-randr`. | `lib/core/{accounts,display,apps}/`, `system/libexec/tarsier-outputs` | **By design, constrained:** passwords are hashed in-process (SHA-512 crypt, 100 000 rounds, 16-character `Random.secure` salt) and only the hash goes to accountsservice. Clear text never goes on a command line or a bus. User and real names are validated before any call, and polkit authorizes every account change. `wlr-randr` gets an argv list (no shell) of validated values and refuses an all-off layout. `tarsier-outputs` parses `outputs.conf` with strict per-field patterns and `set -f`; it drops any line with an invalid field, skips unknown outputs and never applies all-off. Desktop ids written to `mimeapps.list` must match `[A-Za-z0-9_.-]+.desktop`. |
| S-14 | Info | New in M5.1: Settings, a second process, changes shell appearance over `io.tarsier.Shell` and system state over the system bus. | `lib/services/shell_dbus.dart`, `lib/settings/`, `system/libexec/tarsier-polkit-agent` | **By design, constrained:** the bus object exposes exactly two writable properties. `DarkMode` must be a boolean; `AccentColor` must be one of the nine built-in names. Wrong types, unknown names and every other property are refused, so there are no paths, URLs or commands. Settings runs unprivileged. Time zone, NTP, clock and hostname changes are authorized per call by polkit through the owning systemd daemon (interactive auth; no helper, no setuid). The agent wrapper only executes fixed absolute paths of distribution agents. The hostname is validated (RFC 1123) before it is sent. |
| S-12 | Info | New in M4.1: the shell exports `io.tarsier.Shell` on the session bus (for keybinds). Any process of the same user can open the launcher, power menu, etc. | `lib/services/shell_dbus.dart`, `system/bin/tarsierctl` | **By design, constrained:** only a fixed list of action names is accepted (unknown names → `UnknownAction`). No command execution, no arbitrary state. Arguments are type-checked, and `tarsierctl` rejects any name with characters other than `a-z`. The name is taken with `DoNotQueue` and never stolen from another instance. The power overlay still asks before acting, and logind/polkit decides. |

## Policies adopted for all future work

1. **No privileged Flutter.** The shell and apps run as the session user. The
   only privileged component is `tarsier-helper`. It is D-Bus-activated, each
   method has its own polkit action ID (`io.tarsier.*`), and arguments are
   typed and validated. There is no "run command" method, ever.
2. **No secrets in argv or environment.** Secrets travel over D-Bus to
   NetworkManager/accountsservice, or through a pipe on stdin.
3. **No shell.** `Process.start(..., runInShell: false)` always.
   Arguments come from structured data, never from string concatenation.
4. **No silent network calls.** Every outbound request is user-initiated or
   behind an opt-in setting, and is HTTPS only.
5. **Prefer stock, polkit-aware daemons** (NetworkManager, accountsservice,
   UDisks2, PackageKit, timedated, firewalld) over new privileged code.
6. **D-Bus names we own** (`org.freedesktop.Notifications`,
   `org.kde.StatusNotifierWatcher`, later `io.tarsier.Shell`) are on the
   **session** bus only.
7. Dependency review: new dependencies are recorded in `CHANGELOG.md` with
   their purpose and maintainer. Vendored code records its upstream commit.
