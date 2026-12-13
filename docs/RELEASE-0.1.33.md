# Ferestre 0.1.33

Includes everything in [0.1.29](RELEASE-0.1.29.md) to [0.1.32](RELEASE-0.1.32.md), and the changes below. Runtime downloads and update checks still use the original repository until it moves to github.com/amr0th.

- **FSR 4 upgrade** now works with any runtime, on Radeon RX 9000 cards. Ferestre downloads AMD's FSR 4 library (4.1.1) the first time, keeps it only if its SHA-256 matches, and puts it in the game's prefix before each launch. A game with no prefix yet gets it from its second launch. If the download fails, the game uses its own FSR. See [Launch options](LAUNCH-OPTIONS.md#upscaling).
- **Performance overlay**, in a game's launch settings: a MangoHud overlay with the frame rate, a standard set (frame time, GPU and CPU load and temperature, VRAM, RAM) or everything, in a chosen corner. Right Shift+F12 hides and shows it. It needs MangoHud; without it the game starts without the overlay.
- **Display and upscaling settings for all games**, in **Settings**. A game's launch settings start at **Default (…)**, the value for all games, and a value chosen there applies to that game only.
- On CachyOS, `./install-cachyos.sh` installs the packages and builds and installs Ferestre into `~/.local`. The Xbox client now builds next to CachyOS's AWS-LC package, the menu entry appears even when `~/.local/bin` is not on the desktop's PATH, and the window started from the menu finds the Xbox client installed beside it.
- **Restore cloud saves**, in a game's menu, puts the account's Xbox cloud saves where the game reads them. Saves already there are kept in a backup folder. The cloud is only read.
- **Upload saves to the cloud**, in a game's menu, sends the game's saves back to your Xbox account (`ferestre cloud-saves TITLE --upload`). It first checks what would be sent and asks before uploading. Only saves that changed on this computer since the last restore or upload are sent. Nothing in the cloud is deleted. A save that changed both here and in the cloud stays as it is unless you choose **Replace Cloud Copies**, and every cloud copy that is replaced is downloaded to a backup folder first. The upload is refused while the game runs. See `docs/SAVES.md`.
- Both use the saves in the game's prefix, where Windows keeps them. A `[saves]` entry in `settings.toml`, from a development build that kept saves in a separate folder, is ignored.
- The device ticket fix in 0.1.29 sends the ticket bare, as Windows does, rather than in the Store's compact form.
- Downloads keep up to sixteen range requests in flight across file boundaries.
- The project, its forks and the app id `io.github.amr0th.ferestre` now live at github.com/amr0th. Signed RPMs are published through a dnf repository.
- From a checkout, `setup-dev.sh`, `build-release.sh`, `build-install.sh`, `run-tests.sh` and `run-debug.sh` set up, build, install, test and run Ferestre.
