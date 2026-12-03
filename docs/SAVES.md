# Saved games

Xbox games save through the Windows Gaming Services format (XGameSave or
XGameSaveFiles). This page explains where those saves are kept and how to
bring them back from the cloud.

## Where saves are kept

By default a game keeps its saves where Windows does, inside its prefix:

```
<prefix>/pfx/drive_c/users/steamuser/AppData/Local/Packages/<package family>/SystemAppData/wgs
```

Removing or recreating the prefix also removes these saves.

You can choose a folder for saved games instead:

- **In the window:** go to Settings › Saved games. The window also asks once at
  start until you choose a folder or the prefixes. If you choose "Ask Later",
  saves stay in the prefixes.
- **In `~/.config/ferestre/settings.toml`:**

  ```toml
  [saves]
  location = "/home/me/Saved Games"   # or "prefix"
  ```

With a folder chosen, each game gets a folder of its own inside it, named after
its prefix's path in the games directory:

```
~/Saved Games/dune-proton
~/Saved Games/players/<namespace>/dune-proton    # a Player with their own prefix
```

The launcher tells the runtime about this folder through `XGR_WGS_ROOT` (as
`Z:\...`). Only Xbox games use it; local games are not affected.

### Saves that are already in a prefix

Before a game next starts, or before its cloud saves are restored, Ferestre
moves the saves in its prefix to its folder. The backups and sync records that
sit beside them (`wgs-backups`, `wgs-sync`) move too.

The saves are left where they are in two cases, and the launch log says why:

- the game's folder already holds saves;
- more than one package in the prefix holds saves.

Nothing is merged or overwritten.

### Changing the setting

- **From one folder to another:** Settings moves everything to the new folder.
  Anything the new folder already has is left in the old one. If a game is
  running from the old folder, close it first.
- **Back to the prefixes:** the saves in the folder are not moved back, and the
  window asks before making the change. The folder is left as it is, so you can
  choose it again later.

## Cloud saves

`ferestre cloud-saves TITLE --restore` (Restore cloud saves, in a game's menu)
puts the account's Xbox cloud saves in the game's save folder: the prefix, or
the chosen folder. Saves already there are moved to `<save root>-backups/<time>`,
and the restore is recorded in `<save root>-sync` for later uploads. The
restore only reads from the cloud.

`ferestre cloud-saves TITLE --upload` (Upload saves to the cloud, in a game's
menu) sends the game's save folder back to the account. For each save it
compares the folder, the cloud and the record in `<save root>-sync`:

- **Changed here only, or not in the cloud yet:** uploaded.
- **The same on both sides:** left alone.
- **Changed in the cloud only:** left alone. Restore to bring it here.
- **Changed on both sides, or never synced and different:** a conflict. It is
  kept as it is unless you pass `--prefer-local` (Replace Cloud Copies, in the
  window).

Nothing in the cloud is deleted. Before a cloud save is replaced, it is
downloaded to `<save root>-backups/<time>-cloud`. `--dry-run` only says what
would be sent, and the window always checks that first. The upload is refused
while the game runs, and needs an Xodus client with `cloud-saves-upload-v1`.
