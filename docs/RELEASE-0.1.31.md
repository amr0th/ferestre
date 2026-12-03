# Ferestre 0.1.31

This launcher update continues to use runtime 11.0.20261124.1.

- **Saved games are kept in each game's prefix again**, where Windows keeps them. The separate saves folder from 0.1.29 (**Settings → Saved games**, and the question at start) is removed. A `[saves]` entry left in `settings.toml` is ignored. If you chose a folder, the saves Ferestre moved there stay in it; put them back in the game's prefix, or use **Restore cloud saves**.
- **Restore cloud saves** and **Upload saves to the cloud** stay, and always use the saves in the game's prefix. See `docs/SAVES.md`.
- Runtime downloads and update checks still use the original repository until it moves to github.com/amr0th.
