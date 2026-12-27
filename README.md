# ST Reset — wipe Screen Time data on iPhone 11 / iOS 27.0.1 (24A446)

A tiny iOS app that resets the Screen Time data store on a device that already runs
the ANE F2 kernel R/W exploit. Built for a Screen Time bug where the UI only shows
web activity (domains) and no app usage at all — resetting the store puts Screen Time
back to a clean, fresh state.

This repository is a fork of [g4nbi/lara-f2](https://github.com/g4nbi/lara-f2) (itself a
fork of [Ping-2o/lara-f2](https://github.com/Ping-2o/lara-f2)). The whole lara toolbox is
still in here; the fork adds a **ST Reset** tab as the first screen.

| | |
|---|---|
| **Device** | iPhone 11 (`iPhone12,1`, arm64e, A13/H12) |
| **OS** | iOS 27.0.1 `24A446` |
| **Profile** | `iphone12,1-24a446.json` (68/68 offsets, 4 slide-pin candidates, Ed25519-signed) |
| **Exploit** | ANE F2 plane-ID kernel R/W + H12 compiler-clone transport (ported from Terminus) |
| **IPA** | [Releases → nightly → `screentime-reset.ipa`](https://github.com/g4nbi/screentime-reset/releases/tag/nightly) |

> **Destructive.** The reset permanently deletes all Screen Time history, app limits,
> downtime schedules and Screen Time settings on the device. There is no backup.

## What the bug is

Screen Time keeps its history in a Core Data store owned by `remotemanagementd`:

```
/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/
    RMAdminStore-Local.sqlite      (+ -wal / -shm / -journal)
    RMAdminStore-Cloud.sqlite      (+ -wal / -shm / -journal)
```

The UI reads `ZUSAGETIMEDITEM` (bundle id / web domain + seconds), `ZUSAGEBLOCK`
(usage blocks), plus limits and settings from the same store. When that store gets into
a bad state (for example after changing the date, restarting in airplane mode, or a
broken sync), Screen Time can end up showing only web activity and no apps. Deleting the
store and rebooting makes `ScreenTimeAgent` / `UsageTrackingAgent` create an empty store
from scratch, which is the same state a fresh device has.

## How the app works

1. **Kernel R/W** — the same exploit chain as lara-f2: ANE F2 plane-ID primitive on
   `AppleH11ANEInterface`, A13 profile `iphone12,1-24a446`, and the H12 compiler-clone
   transport (`_ANEClient` compile → load → hydrate) so the benign model loads on A13.
   See [docs/H12_CLONE_TRANSPORT.md](docs/H12_CLONE_TRANSPORT.md) and
   [docs/EXPLOITATION.md](docs/EXPLOITATION.md).
2. **Sandbox escape** — `sbx_escape()` (Option B, single-node relink in
   `pe/sbx.m`) gives the app a read-write sandbox extension for `/`, so it can delete
   the mobile-owned Screen Time files. See [docs/POST_EXPLOIT_SBX_VFS.md](docs/POST_EXPLOIT_SBX_VFS.md).
3. **Reset** — `streset_run()` in `lara/kexploit/screentime.m`:
   * kills `ScreenTimeAgent`, `UsageTrackingAgent`, `remotemanagementd` (best effort;
     `kill()` only works if the daemon runs as mobile, otherwise the reboot stops them),
   * re-enables the two Screen Time daemons in launchd's `disabled.plist` if a previous
     "Disable Screen Time" tweak left them off,
   * `unlink()`s `RMAdminStore-Local.sqlite*`, `RMAdminStore-Cloud.sqlite*`,
     `com.apple.ScreenTimeAgent.plist` (+ `.bak`), `com.apple.UsageTrackingAgent.plist`,
     with a `vfs_zerofile` fallback if unlink is denied,
   * removes the Screen Time caches,
   * verifies every target is gone and logs `[ST-RESET]` lines.
4. **Reboot** — required. Until the reboot the old store lives on as an unlinked inode;
   after the reboot the agents create a fresh empty store.

Details: [docs/SCREENTIME_RESET.md](docs/SCREENTIME_RESET.md).

## Usage

1. Install `screentime-reset.ipa` (same sideload method you used for lara-f2; it is a
   separate bundle id, `com.g4nbi.screentimereset`, so it installs next to lara).
2. **Settings → Screen Time → Share Across Devices → OFF** (otherwise the history can
   come back from iCloud after the reset).
3. Open **ST Reset** and tap **Reset Screen Time Data**. The app runs the exploit,
   escapes the sandbox and deletes the store in one go; progress is shown on screen and
   in the Logs tab (`[ST-RESET]` lines).
4. When it says **Reset done**, reboot the iPhone (power off → on).
5. Open **Settings → Screen Time** and turn **App & Website Activity** on if it is off.
   Screen Time starts from zero.

If the reset reports **Reset incomplete**, reboot and run it once more.

## Build

GitHub Actions builds on every push to `main` (macOS runner, `xcodebuild` + `ldid`,
same pipeline as lara-f2):

```bash
./scripts/build_ipa.sh          # produces build/lara.ipa locally on macOS with Xcode
```

The workflow uploads `build/screentime-reset.ipa` to the `nightly` release.

## Repository layout

```
lara/kexploit/screentime.m               Screen Time disable/enable + streset_run() (reset)
lara/views/tweaks/ScreenTimeView.swift   STResetView (first tab) + Screen Time screen
lara/kexploit/pe/sbx.m                   sandbox escape (Option B)
lara/kexploit/libkrw.m                   kernel R/W + H12 compiler-clone transport
docs/SCREENTIME_RESET.md                 what the reset touches and why
docs/H12_CLONE_TRANSPORT.md              A13/H12 transport notes
docs/EXPLOITATION.md                     exploit chain
docs/POST_EXPLOIT_SBX_VFS.md             post-exploit primitives (SBX, VFS, APFS, namecache)
```

## Credits

* [Ping-2o/lara-f2](https://github.com/Ping-2o/lara-f2) — lara ANE F2 port, profiles,
  post-exploit SBX/VFS work.
* [g4nbi/lara-f2](https://github.com/g4nbi/lara-f2) — A13/H12 compiler-clone transport.
* [g4nbi/Terminus](https://github.com/g4nbi/Terminus) — original compiler-clone transport
  (`sources/krw/transport.m`).
* `Ping-2o/ios-offsets-db` — signed `iphone12,1-24a446` profile.
* Screen Time store layout: iLEAPP `screenTimeStore.py`, plaso `ios_screentime.py`,
  RealityNet `ios_triage.sh` (path `.../com.apple.remotemanagementd/RMAdminStore-*.sqlite*`).

## Disclaimer

AI-generated security research for the owner's own device (iPhone 11, iOS 27.0.1
`24A446`) and Apple's publicly shipped firmware. Use it only on hardware you own.
