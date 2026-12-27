# Screen Time reset — what gets deleted and why

> Owner device: iPhone 11 (`iPhone12,1`), iOS 27.0.1 `24A446`.

## The store

Screen Time history is a Core Data (SQLite) store under the mobile user's Library:

```
/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/
    RMAdminStore-Local.sqlite
    RMAdminStore-Local.sqlite-wal
    RMAdminStore-Local.sqlite-shm
    RMAdminStore-Local.sqlite-journal
    RMAdminStore-Cloud.sqlite
    RMAdminStore-Cloud.sqlite-wal
    RMAdminStore-Cloud.sqlite-shm
    RMAdminStore-Cloud.sqlite-journal
```

Tables that matter (from iLEAPP `screenTimeStore.py` / plaso `ios_screentime.py`):

| Table | Holds |
|---|---|
| `ZUSAGETIMEDITEM` | per-app / per-domain seconds (`ZBUNDLEIDENTIFIER`, `ZDOMAIN`, `ZTOTALTIMEINSECONDS`) |
| `ZUSAGEBLOCK` | usage blocks (start/end, screen time, pickups, longest session) |
| `ZUSAGECATEGORY` | category rollups per block |
| `ZUSAGE`, `ZCOREDEVICE`, `ZCOREUSER` | device / user linkage |
| `ZSCREENTIMESETTINGS`, `ZCOREORGANIZATIONSETTINGS` | Screen Time enabled / cloud sync / passcode / policies |
| `ZINSTALLEDAPP`, `ZUSAGE` etc. | app list and counters |

"Only web activity, no apps" means the per-app rows (`ZUSAGETIMEDITEM` with a bundle id)
are missing or not being written, while the web-domain rows still are. Wiping the store
and letting the agents rebuild it is the clean fix.

## Files the reset deletes

| Path | Why |
|---|---|
| `.../com.apple.remotemanagementd/RMAdminStore-Local.sqlite*` | local history + limits + settings |
| `.../com.apple.remotemanagementd/RMAdminStore-Cloud.sqlite*` | iCloud-synced copy of the same store |
| `/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist` (+ `.bak`) | Screen Time agent prefs |
| `/private/var/mobile/Library/Preferences/com.apple.UsageTrackingAgent.plist` | usage tracking agent prefs |
| `/private/var/mobile/Library/Caches/com.apple.ScreenTimeAgent` | cache |
| `/private/var/mobile/Library/Caches/com.apple.UsageTrackingAgent` | cache |
| `/private/var/mobile/Library/Caches/com.apple.remotemanagementd` | cache |

Also (not deleted): if launchd's `disabled.plist` marks `com.apple.ScreenTimeAgent` or
`com.apple.UsageTrackingAgent` as disabled (a previous "Disable Screen Time" tweak), the
reset removes those keys so the agents run again after the reboot.

## Sequence in `streset_run()` (`lara/kexploit/screentime.m`)

1. Requires kernel R/W (`ds_is_ready()`) and the sandbox escape (read-write extension
   for `/`); the app runs both automatically if needed.
2. Logs the store directory before, then `kill(SIGKILL)`s `ScreenTimeAgent`,
   `UsageTrackingAgent` and `remotemanagementd` if they run as mobile. If they are root
   daemons `kill()` returns `EPERM` and the reboot stops them instead.
3. Re-enables the Screen Time daemons in `disabled.plist` when needed (VFS overwrite,
   same writer as the lara Screen Time screen).
4. `unlink()`s every target. If unlink fails (`EACCES`/`EPERM`), falls back to
   `vfs_zerofile()` so Core Data has to rebuild the store on next open.
5. Removes the caches.
6. Verifies every target is gone, logs `[ST-RESET] RESET OK|INCOMPLETE (failed=N
   remaining=N)` and returns `true` only if nothing is left.

## Why unlinking while the agents are running is safe

SQLite keeps the file descriptor it opened. After `unlink()` the inode still exists
until the last fd is closed, so any write the agent does goes to the unlinked inode and
disappears at reboot. On the next boot `ScreenTimeAgent` / `UsageTrackingAgent` open the
path, find nothing and create a fresh empty store (Core Data migrates the schema).

## After the reset

* Reboot the iPhone. Until then the old store still exists as an unlinked inode.
* If **Share Across Devices** was on, turn it off *before* the reset — otherwise iCloud
  can sync the old history back into the new store.
* Turn **App & Website Activity** back on in Settings → Screen Time if it is off.

## Expected log

```
[ST-RESET] ===== SCREEN TIME RESET START =====
[ST-RESET] sandbox check: access(W_OK ...)=0 errno=0
[ST-RESET] before listdir(.../com.apple.remotemanagementd) count=4 [RMAdminStore-Local.sqlite, ...]
[ST-RESET] kill ScreenTimeAgent pid=... -> 0 errno=0
[ST-RESET] kill UsageTrackingAgent pid=... -> 0 errno=0
[ST-RESET] deleting .../RMAdminStore-Local.sqlite size=... uid=501 gid=501 mode=0644
[ST-RESET] unlinked .../RMAdminStore-Local.sqlite
...
[ST-RESET] after listdir(.../com.apple.remotemanagementd) count=0 []
[ST-RESET] ===== RESET OK (failed=0 remaining=0) — REBOOT REQUIRED =====
```

If `kill` returns `errno=1` (EPERM) that is expected for a root-owned daemon; the
reboot still stops it. If `after listdir` still shows files, the agents recreated them
before the reboot — reboot and run the reset once more.
