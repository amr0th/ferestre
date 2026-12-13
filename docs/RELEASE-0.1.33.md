# Ferestre 0.1.33

Includes everything in [0.1.29](RELEASE-0.1.29.md) to [0.1.32](RELEASE-0.1.32.md), and the changes below. Runtime downloads and update checks still use the original repository until it moves to github.com/amr0th.

- **Restore cloud saves**, in a game's menu, puts the account's Xbox cloud saves where the game reads them. Saves already there are kept in a backup folder. The cloud is only read.
- **Upload saves to the cloud**, in a game's menu, sends the game's saves back to your Xbox account (`ferestre cloud-saves TITLE --upload`). It first checks what would be sent and asks before uploading. Only saves that changed on this computer since the last restore or upload are sent. Nothing in the cloud is deleted. A save that changed both here and in the cloud stays as it is unless you choose **Replace Cloud Copies**, and every cloud copy that is replaced is downloaded to a backup folder first. The upload is refused while the game runs. See `docs/SAVES.md`.
- Both use the saves in the game's prefix, where Windows keeps them. A `[saves]` entry in `settings.toml`, from a development build that kept saves in a separate folder, is ignored.
- The device ticket fix in 0.1.29 sends the ticket bare, as Windows does, rather than in the Store's compact form.
- Downloads keep up to sixteen range requests in flight across file boundaries.
- The project, its forks and the app id `io.github.amr0th.ferestre` now live at github.com/amr0th. Signed RPMs are published through a dnf repository.
- From a checkout, `setup-dev.sh`, `build-release.sh`, `build-install.sh`, `run-tests.sh` and `run-debug.sh` set up, build, install, test and run Ferestre.
