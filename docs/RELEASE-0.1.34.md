# Ferestre 0.1.34

Includes everything in [0.1.33](RELEASE-0.1.33.md), and the changes below.

- **Update checks** look for the launcher in this project's releases (github.com/amr0th/ferestre) and for the runtime in the original project's, where it is still released and signed. 0.1.33 and earlier looked for both in the original project, so its launcher releases were offered as updates. A release published without a signed AppImage, such as this one, is not offered as an in-app update: the window says to update with pacman or dnf instead.
- `./uninstall.sh` removes a Ferestre installed from a checkout into `~/.local`, with its menu entry and caches; `--purge` also removes settings, accounts and runtimes, and `--package` the package. A source install's menu entry hides the package's, so remove it before switching to the `[ferestre]` package.
- For maintainers: `packaging/release-local.sh` builds and publishes a release, both package repositories included, without GitHub Actions; `packaging/verify-repos.sh` installs from both repositories in clean containers; `packaging/backup-signing-key.sh` backs up the packages key.

This release is signed with the "Ferestre packages" key only (`283E 3BF4 0BB4 A345 54DA 7CBD 6F44 9853 1E72 261E`). It has no AppImage and no minisign signatures. Install it from the `[ferestre]` pacman repository or the dnf repository.
