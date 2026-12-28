# ERP recovery copies

`purva-backups` uses the private `purva-backups-private` R2 bucket. Every data endpoint verifies an active Super Admin login against the current staff record. Backup data, including staff records, is never publicly served.

## Automatic copies

- Cron `17 * * * *`: hourly snapshots of `routes`, `shops`, `pending_bills`, `collections`, and `app_users` (the latter also holds ERP configuration, sales, purchases, stock, dispatch, and other application entities).
- Each successful snapshot includes manifests and independent copies of all objects in `purva-photos`, `purva-fuel-private` (including private metadata and tombstones), and legacy Supabase `product-images` storage.
- Media is copied once per source object version. The latest pointer is published only after all reads and copies succeed. Failed runs retain the last complete snapshot.
- Super Admin's open app additionally uploads the complete committed typed local preference vault hourly. Unsynced data on another device cannot be backed up until that device syncs.
- All previous snapshots and media copies are retained. There is no deletion endpoint and no automatic cleanup, as requested by the owner.

## User recovery

ERP toolbar and Super Admin mobile Home expose **Backup & Restore**. A complete `.zip` export embeds the local vault, uploaded photos and SHA-256 checksums. Typed `.json` vaults from previous exports remain supported. Older five-list partial snapshots are rejected rather than replacing a full database.

After clearing the software, sign in as Super Admin and upload the downloaded file or choose a saved device copy. Upload restore first validates every member and saves a current-device safety copy. It restores missing media without overwriting newer cloud objects or resurrecting deleted fuel entries, then replaces local preferences and reloads the provider. Sync and transaction editing pause until the user reviews the data and resumes cloud sync.

This is device recovery, not a destructive rollback of the live Supabase database. Existing cloud records remain current. The raw `server/*.json` snapshots also preserve database rows and archived-media references for administrator-assisted disaster recovery; they are not accepted as device-vault files.

## Limits and verification

Browser/mobile ZIP exports are held in memory and currently limited to 300 MB of uncompressed data; restore limits are 350 MB / 30,000 members. An incomplete media download never produces a “complete backup” file. Automatic server copies are not subject to this client ZIP limit. Native JSON/ZIP saves use the platform file picker with the correct MIME type.

Database tables are read with ordered pagination; they are not a transactional PostgreSQL point-in-time snapshot. For database-wide disaster rollback, reconcile concurrent changes before applying archived rows. No live restore is performed during deployment verification.

Tests: `node --test workers/backups/worker.test.mjs`; Flutter `portable_backup_test.dart`, `desktop_offline_vault_test.dart`, and `sync_engine_test.dart`.
