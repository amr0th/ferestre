# Ferestre 0.1.29

This launcher update continues to use runtime 11.0.20261124.1.

- **Saved games can live in a folder of their own.** Choose one in **Settings → Saved games**. Until you choose, the window asks at start. Each Xbox game gets its own folder there, so its saves survive when its prefix is removed or rebuilt. Saves already in a prefix move to the folder before the game next starts, unless the folder already has saves for it. See `docs/SAVES.md`.
- **Restore cloud saves**, in a game's menu, puts the account's Xbox cloud saves where the game reads them. Saves already there are kept in a backup folder. The cloud is only read.
- The library loads again and installs get their licence. Since this month Microsoft returns Store device tickets in a new form, and the client now sends them as Windows does.
- Downloads keep up to sixteen range requests in flight across file boundaries.
- The bundled Xbox client can also upload a save folder to the cloud (`xodus-cli saves --from`). It sends only what changed locally, never deletes anything in the cloud, and backs up every cloud copy it replaces. The window does not offer this yet.
- The project, its forks and the app id `io.github.amr0th.ferestre` now live at github.com/amr0th. Runtime downloads and update checks still use the original repository until it moves.
- From a checkout, `setup-dev.sh`, `build-release.sh`, `build-install.sh`, `run-tests.sh` and `run-debug.sh` set up, build, install, test and run Ferestre.
