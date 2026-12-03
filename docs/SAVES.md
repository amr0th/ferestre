# Saved games

Xbox games save through the Windows Gaming Services format (XGameSave or
XGameSaveFiles). This page explains where those saves are kept and how to
bring them back from the cloud.

## Where saves are kept

A game keeps its saves where Windows does, inside its prefix:

```
<prefix>/pfx/drive_c/users/steamuser/AppData/Local/Packages/<package family>/SystemAppData/wgs
```

Removing or recreating the prefix also removes these saves. Restore cloud saves
brings back what the Xbox account keeps in the cloud.

## Cloud saves

`ferestre cloud-saves TITLE --restore` (Restore cloud saves, in a game's menu)
puts the account's Xbox cloud saves in the game's prefix. Saves already there
are moved to `wgs-backups/<time>`, beside `wgs`, and the restore is recorded in
`wgs-sync` for later uploads. The
restore only reads from the cloud.

`ferestre cloud-saves TITLE --upload` (Upload saves to the cloud, in a game's
menu) sends the saves in the game's prefix back to the account. For each save it
compares the prefix, the cloud and the record in `wgs-sync`:

- **Changed here only, or not in the cloud yet:** uploaded.
- **The same on both sides:** left alone.
- **Changed in the cloud only:** left alone. Restore to bring it here.
- **Changed on both sides, or never synced and different:** a conflict. It is
  kept as it is unless you pass `--prefer-local` (Replace Cloud Copies, in the
  window).

Nothing in the cloud is deleted. Before a cloud save is replaced, it is
downloaded to `wgs-backups/<time>-cloud`. `--dry-run` only says what
would be sent, and the window always checks that first. The upload is refused
while the game runs, and needs an Xodus client with `cloud-saves-upload-v1`.
