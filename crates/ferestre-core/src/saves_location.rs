//! Where Xbox titles keep their saved games.
//!
//! By default the runtime keeps them where Windows does, inside the prefix:
//! `%LOCALAPPDATA%\Packages\<PFN>\SystemAppData\wgs`. Removing or recreating
//! the prefix then takes the saves with it. `[saves] location` in
//! `settings.toml` can name a folder instead; each title then keeps them in
//! its own folder under it, handed to the runtime as `XGR_WGS_ROOT`:
//!
//!   <folder>/<prefix, relative to the games directory>
//!
//! so `~/Saves/dune-proton`, and a Player with a prefix of their own gets
//! `~/Saves/players/<namespace>/dune-proton`, never somebody else's. A prefix
//! outside the games directory (`install.prefix-env`) uses its own name.
//! Cloud save backups and sync records sit beside it, `<root>-backups` and
//! `<root>-sync`, as they sit beside `wgs` in a prefix.
//!
//! Saves already in the prefix are moved over before the title next starts,
//! unless the folder already holds saves for it: nothing is merged or
//! overwritten.

use anyhow::{anyhow, bail, Context, Result};
use std::path::{Component, Path, PathBuf};

/// The runtime's override for the save root, a Windows path.
pub const ENV: &str = "XGR_WGS_ROOT";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Location {
    /// Inside each title's prefix, where Windows keeps them.
    Prefix,
    /// One folder for every title.
    Folder(PathBuf),
}

/// A folder the setting can name: absolute, UTF-8, nothing Wine would read
/// differently, and not the root of the file system.
pub fn check_folder(folder: &Path) -> Result<()> {
    let text = folder
        .to_str()
        .ok_or_else(|| anyhow!("{} is not UTF-8", folder.display()))?;
    if !folder.is_absolute() {
        bail!("{text:?} is not an absolute path");
    }
    if text.contains('\\') || text.chars().any(char::is_control) {
        bail!("{text:?} has characters a Windows path cannot hold");
    }
    if folder
        .components()
        .any(|c| matches!(c, Component::ParentDir | Component::CurDir))
    {
        bail!("{text:?} has . or .. in it");
    }
    if folder.parent().is_none() {
        bail!("the root of the file system cannot hold saves");
    }
    Ok(())
}

/// The save root for a title whose prefix is `prefix`, when the settings put
/// saves in a folder; `None` keeps them in the prefix, also while nothing has
/// been chosen yet.
pub fn root_for(paths: &crate::paths::Paths, prefix: &Path) -> Result<Option<PathBuf>> {
    Ok(match crate::settings::saves_location(paths.config_dir())? {
        Some(Location::Folder(folder)) => Some(title_root(&folder, paths.games_dir(), prefix)),
        Some(Location::Prefix) | None => None,
    })
}

/// Where one title's saves go under `folder`.
pub fn title_root(folder: &Path, games_dir: &Path, prefix: &Path) -> PathBuf {
    let relative = prefix
        .strip_prefix(games_dir)
        .ok()
        .filter(|r| r.components().all(|c| matches!(c, Component::Normal(_))))
        .filter(|r| r.components().next().is_some())
        .map(Path::to_path_buf)
        .or_else(|| prefix.file_name().map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from("title"));
    folder.join(relative)
}

/// A Unix path as Wine sees it through the Z: drive, which a Proton prefix
/// maps to `/`.
pub fn wine_path(path: &Path) -> String {
    format!("Z:{}", path.to_string_lossy().replace('/', "\\"))
}

/// The prefix's own save roots that hold anything:
/// `Packages/*/SystemAppData/wgs`.
pub fn prefix_roots(prefix: &Path) -> Vec<PathBuf> {
    let packages = prefix.join("pfx/drive_c/users/steamuser/AppData/Local/Packages");
    let mut found = Vec::new();
    for entry in std::fs::read_dir(&packages).into_iter().flatten().flatten() {
        let wgs = entry.path().join("SystemAppData/wgs");
        if has_entries(&wgs) {
            found.push(wgs);
        }
    }
    found.sort();
    found
}

fn has_entries(dir: &Path) -> bool {
    std::fs::read_dir(dir)
        .map(|mut entries| entries.next().is_some())
        .unwrap_or(false)
}

fn sibling(root: &Path, suffix: &str) -> PathBuf {
    let name = root
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    root.with_file_name(format!("{name}{suffix}"))
}

/// What [`adopt`] did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Adopted {
    /// No saves in the prefix.
    Nothing,
    /// Moved from this save root in the prefix.
    Moved(PathBuf),
    /// Left where they are, and why.
    Kept(String),
}

/// Move a title's saves from its prefix to `root`, with the backups and sync
/// records beside them. Only into a root that holds nothing yet, and only
/// from a prefix with one package holding saves: anything else would be a
/// guess about which saves are the real ones.
pub fn adopt(prefix: &Path, root: &Path) -> Result<Adopted> {
    let sources = prefix_roots(prefix);
    let source = match sources.as_slice() {
        [] => return Ok(Adopted::Nothing),
        [only] => only.clone(),
        several => {
            return Ok(Adopted::Kept(format!(
                "{} packages in the prefix hold saves; move the right one to {} by hand",
                several.len(),
                root.display()
            )));
        }
    };
    if has_entries(root) {
        return Ok(Adopted::Kept(format!(
            "{} already holds saves; the ones in {} were left there",
            root.display(),
            source.display()
        )));
    }
    move_tree(&source, root)?;
    for suffix in ["-backups", "-sync"] {
        let from = sibling(&source, suffix);
        let to = sibling(root, suffix);
        if from.is_dir() && !to.exists() {
            move_tree(&from, &to)?;
        }
    }
    Ok(Adopted::Moved(source))
}

/// What [`relocate`] did.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Relocated {
    pub moved: Vec<String>,
    /// Already in the new folder, so left in the old one.
    pub kept: Vec<String>,
}

/// Move everything in one saves folder to another, entry by entry, leaving
/// any entry the new folder already has where it was.
pub fn relocate(from: &Path, to: &Path) -> Result<Relocated> {
    let mut done = Relocated::default();
    if from == to || !from.is_dir() {
        return Ok(done);
    }
    if to.starts_with(from) || from.starts_with(to) {
        bail!(
            "{} and {} are inside each other",
            from.display(),
            to.display()
        );
    }
    let mut entries: Vec<_> = std::fs::read_dir(from)
        .with_context(|| format!("reading {}", from.display()))?
        .flatten()
        .collect();
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let name = entry.file_name().to_string_lossy().into_owned();
        let target = to.join(entry.file_name());
        if target.exists() {
            done.kept.push(name);
        } else {
            move_tree(&entry.path(), &target)?;
            done.moved.push(name);
        }
    }
    Ok(done)
}

/// Rename, or across file systems copy into a staging name, rename that into
/// place, and only then remove the source. A failure leaves the source whole.
pub fn move_tree(from: &Path, to: &Path) -> Result<()> {
    if to.exists() {
        bail!("{} already exists", to.display());
    }
    let parent = to.parent().context("target has no parent folder")?;
    std::fs::create_dir_all(parent).with_context(|| format!("creating {}", parent.display()))?;
    match std::fs::rename(from, to) {
        Ok(()) => return Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::CrossesDevices => {}
        Err(e) => {
            return Err(e).with_context(|| format!("moving {} to {}", from.display(), to.display()))
        }
    }
    let staging = sibling(to, ".moving");
    if staging.exists() {
        std::fs::remove_dir_all(&staging)
            .with_context(|| format!("clearing {}", staging.display()))?;
    }
    copy_tree(from, &staging)?;
    std::fs::rename(&staging, to)
        .with_context(|| format!("moving {} to {}", staging.display(), to.display()))?;
    if from.is_dir() {
        std::fs::remove_dir_all(from)
    } else {
        std::fs::remove_file(from)
    }
    .with_context(|| format!("removing {} after copying it", from.display()))
}

fn copy_tree(from: &Path, to: &Path) -> Result<()> {
    let meta =
        std::fs::symlink_metadata(from).with_context(|| format!("reading {}", from.display()))?;
    if meta.file_type().is_symlink() {
        let link = std::fs::read_link(from)?;
        std::os::unix::fs::symlink(link, to)
            .with_context(|| format!("linking {}", to.display()))?;
    } else if meta.is_dir() {
        std::fs::create_dir_all(to).with_context(|| format!("creating {}", to.display()))?;
        for entry in std::fs::read_dir(from)? {
            let entry = entry?;
            copy_tree(&entry.path(), &to.join(entry.file_name()))?;
        }
    } else {
        std::fs::copy(from, to)
            .with_context(|| format!("copying {} to {}", from.display(), to.display()))?;
        let file = std::fs::File::open(to)?;
        file.sync_all()?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folders_must_be_plain_absolute_paths() {
        assert!(check_folder(Path::new("/home/me/Saves")).is_ok());
        assert!(check_folder(Path::new("Saves")).is_err());
        assert!(check_folder(Path::new("/")).is_err());
        assert!(check_folder(Path::new("/home/me/../x")).is_err());
        assert!(check_folder(Path::new("/home/me/a\\b")).is_err());
    }

    #[test]
    fn each_title_and_player_gets_its_own_root() {
        let games = Path::new("/g");
        let saves = Path::new("/s");
        assert_eq!(
            title_root(saves, games, Path::new("/g/dune-proton")),
            Path::new("/s/dune-proton")
        );
        assert_eq!(
            title_root(saves, games, Path::new("/g/players/ns/dune-proton")),
            Path::new("/s/players/ns/dune-proton")
        );
        assert_eq!(
            title_root(saves, games, Path::new("/elsewhere/fh5")),
            Path::new("/s/fh5")
        );
    }

    #[test]
    fn wine_reads_it_through_z() {
        assert_eq!(
            wine_path(Path::new("/home/me/Saves/dune-proton")),
            "Z:\\home\\me\\Saves\\dune-proton"
        );
    }

    fn prefix_with_saves(prefix: &Path, pfn: &str) -> PathBuf {
        let wgs = prefix
            .join("pfx/drive_c/users/steamuser/AppData/Local/Packages")
            .join(pfn)
            .join("SystemAppData/wgs");
        std::fs::create_dir_all(wgs.join("0000000000000000_ABC/files")).unwrap();
        std::fs::write(wgs.join("0000000000000000_ABC/files/save"), b"mine").unwrap();
        wgs
    }

    #[test]
    fn saves_move_out_of_the_prefix_with_their_backups() {
        let dir = tempfile::tempdir().unwrap();
        let prefix = dir.path().join("g/dune-proton");
        let wgs = prefix_with_saves(&prefix, "P_x");
        std::fs::create_dir_all(sibling(&wgs, "-backups").join("T")).unwrap();
        std::fs::create_dir_all(sibling(&wgs, "-sync")).unwrap();
        let root = dir.path().join("Saves/dune-proton");

        assert_eq!(adopt(&prefix, &root).unwrap(), Adopted::Moved(wgs.clone()));
        assert_eq!(
            std::fs::read(root.join("0000000000000000_ABC/files/save")).unwrap(),
            b"mine"
        );
        assert!(dir.path().join("Saves/dune-proton-backups/T").is_dir());
        assert!(dir.path().join("Saves/dune-proton-sync").is_dir());
        assert!(!wgs.exists());
        // Done once: nothing left to move.
        assert_eq!(adopt(&prefix, &root).unwrap(), Adopted::Nothing);
    }

    #[test]
    fn saves_already_in_the_folder_are_never_replaced() {
        let dir = tempfile::tempdir().unwrap();
        let prefix = dir.path().join("p");
        let wgs = prefix_with_saves(&prefix, "P_x");
        let root = dir.path().join("Saves/p");
        std::fs::create_dir_all(root.join("other")).unwrap();
        assert!(matches!(adopt(&prefix, &root).unwrap(), Adopted::Kept(_)));
        assert!(wgs.join("0000000000000000_ABC/files/save").is_file());
        assert!(root.join("other").is_dir());
    }

    #[test]
    fn two_packages_with_saves_are_not_guessed_between() {
        let dir = tempfile::tempdir().unwrap();
        let prefix = dir.path().join("p");
        prefix_with_saves(&prefix, "A_x");
        prefix_with_saves(&prefix, "B_x");
        let root = dir.path().join("Saves/p");
        assert!(matches!(adopt(&prefix, &root).unwrap(), Adopted::Kept(_)));
        assert!(!root.exists());
    }

    #[test]
    fn an_empty_wgs_is_nothing_to_move() {
        let dir = tempfile::tempdir().unwrap();
        let prefix = dir.path().join("p");
        std::fs::create_dir_all(
            prefix.join("pfx/drive_c/users/steamuser/AppData/Local/Packages/A_x/SystemAppData/wgs"),
        )
        .unwrap();
        assert_eq!(
            adopt(&prefix, &dir.path().join("s")).unwrap(),
            Adopted::Nothing
        );
    }

    #[test]
    fn relocating_keeps_what_the_new_folder_has() {
        let dir = tempfile::tempdir().unwrap();
        let old = dir.path().join("old");
        let new = dir.path().join("new");
        std::fs::create_dir_all(old.join("a")).unwrap();
        std::fs::write(old.join("a/s"), b"a").unwrap();
        std::fs::create_dir_all(old.join("b")).unwrap();
        std::fs::create_dir_all(new.join("b")).unwrap();
        let done = relocate(&old, &new).unwrap();
        assert_eq!(done.moved, ["a"]);
        assert_eq!(done.kept, ["b"]);
        assert_eq!(std::fs::read(new.join("a/s")).unwrap(), b"a");
        assert!(old.join("b").is_dir());
        assert!(relocate(&old, &old.join("inner")).is_err());
    }

    #[test]
    fn copying_across_file_systems_leaves_the_source_until_done() {
        let dir = tempfile::tempdir().unwrap();
        let from = dir.path().join("from");
        std::fs::create_dir_all(from.join("d")).unwrap();
        std::fs::write(from.join("d/f"), b"x").unwrap();
        let to = dir.path().join("to");
        copy_tree(&from, &to).unwrap();
        assert_eq!(std::fs::read(to.join("d/f")).unwrap(), b"x");
        assert!(from.join("d/f").is_file());
    }
}
