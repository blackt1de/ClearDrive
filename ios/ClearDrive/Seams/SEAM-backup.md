# Seam: Your data (backup, restore, export, delete) and the optional account

New files only. `Features/Backup/`, `Features/Account/`, `BackupTests.swift`, `AccountTests.swift`, `accounts_api.py`, `test_accounts_api.py`. Nothing existing was edited.

## Xcode
- This file sits in a synchronized folder, so Xcode copies `SEAM.md` into the app, and two files with that name stop the build ("Multiple commands produce"). Move every SEAM.md out of `Features/` at the join.
- `Features/Backup/BackupDemo.swift` and `BackupDemoLaunch.m` are DEBUG picture hooks (`-backupDemo`). Keep both or delete both. Deleting them also lets `dataDemo` go (three `#if DEBUG` blocks and one `@Entry`).
- `AccountFakes.swift` is DEBUG only and the tests use it.

## Lines to add
1. Settings, where "Clear all data" is now. Take that row and its alert out: Delete everything does more.
   `RowLink("Your data", detail: "Back up, restore, export or delete") { YourDataScreen() }`
2. App root, once, on ContentView: `.accountUpkeep()`. It does nothing while accounts are off.
3. `YourDataScreen` needs `VehicleStore` in the environment, as Settings has.

## Stores
- `VehicleRecordStore` reads and sets `savedVehicles` and `scanHistory` and saves under `savedVehicles`, `scanHistory` and `carsNotMine` (`VehicleStore`'s own names: if they change, change these three constants). It works unchanged with app-screens' store: the records go through as JSON, so `isMine` and `codeClears` are carried.
- A scan store that keeps scans elsewhere: write one `GarageRecordStore` and pass it to `AppData`.
- Restoring does not trim. `VehicleStore` trims at its next scan.
- Other features' files: pass sections, each with a `key` that never changes, for example
  `YourDataScreen(sections: [JSONFileSection(key: "advanced", name: "Advanced readings", folder: AdvancedStore.shared.folder), JSONFileSection(key: "logbook", name: "Logbook", folder: <its folder>, didChange: <reload>)])`
  They are then backed up, restored and deleted. Records with an `id` are joined one by one; anything else keeps what is on the phone. A section not registered is kept in the next backup untouched, but is not deleted: register every feature that keeps files. Recalls keeps a cache in Caches? Delete everything already empties Caches and tmp.
- Delete everything clears every key in the app's own UserDefaults except units, notifications, `feedback...` and the system's. A new setting that should stay goes in `EraseStep.isSetting`.
- Reminders are not backed up. All pending and delivered notifications are removed on delete.

## iCloud (off)
Owner: add the iCloud capability with CloudKit and a container to the target, create the record type in the CloudKit dashboard and deploy its schema, then add `CLOUDKIT_BACKUP` to SWIFT_ACTIVE_COMPILATION_CONDITIONS in both configurations. Until then the row says "Not set up" and no CloudKit code is in the build.

## Account (off)
1. developer.apple.com: App ID `com.cleardriveapp.ClearDrive`, turn on Sign in with Apple. Xcode: add the Sign in with Apple capability (makes the entitlements file).
2. Server: `pip install cryptography pyjwt` and replace `verify_rs256` (recommended). In main.py, after the CORS lines:
   ```python
   from accounts_api import router as accounts_router
   app.include_router(accounts_router)
   ```
   Environment in `cleardrive.service`:
   `ACCOUNTS_APPLE_ISSUER=https://appleid.apple.com`, `ACCOUNTS_APPLE_JWKS_URL=https://appleid.apple.com/auth/keys`, `ACCOUNTS_APPLE_AUDIENCE=com.cleardriveapp.ClearDrive`, `ACCOUNTS_SECRET=<32+ random characters, kept for good>`, `ACCOUNTS_DB=/home/abrennan/cleardrive-accounts/accounts.db` (folder mode 700). Any one missing: every account route answers 503. Changing the secret orphans every account.
   uvicorn's access log has addresses and paths: run it with `--no-access-log` or accept that, and say so in the privacy policy. One worker process only: rate limits are in memory.
3. ClearDrive-Info.plist: `AccountsBaseURL` = `https://api.cleardriveapp.com`.
4. `AccountFeature.isConfigured` returns true.
5. Apple token revocation. App Review expects deleting an account to also revoke Apple's tokens. That needs a Sign in with Apple key (.p8), its Key ID and the Team ID on the server, an ES256 client secret (a library), a fresh authorization code sent by the app when deleting, and a call to `https://appleid.apple.com/auth/token` then `/auth/revoke`. Not built: it cannot be made or tested without the key. Until then the delete page tells people to remove ClearDrive under Sign in with Apple in iPhone Settings. Do this before submitting with accounts on.
6. Privacy answers and policy: an Apple user id (kept as a keyed hash) and an encrypted file.
7. Turning accounts on later than a release: guideline 4.8 does not apply (Apple is the only sign-in); 5.1.1(v) does (deletion is in the app).
