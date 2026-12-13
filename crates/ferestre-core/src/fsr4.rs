//! FSR 4 for games that use FSR 3.1, on Radeon RX 9000 cards.
//!
//! The runtime already has the rest: its vkd3d-proton does the FP8 matrix
//! work and its Wine's `amdxc64.dll` hands an FSR 3.1 request to FSR 4 when
//! `FSR4_UPGRADE=1`. What Proton builds outside Steam lack is AMD's
//! `amdxcffx64.dll`, the FSR 4 implementation that `amdxc64` loads from the
//! prefix's `system32`. Ferestre downloads the copy other Proton builds use,
//! pinned by hash, and puts it there before the launch.
use anyhow::{bail, Context, Result};
use std::path::{Path, PathBuf};
use std::process::Command;

/// A pinned build of AMD's FSR 4 library.
pub struct Library {
    pub version: &'static str,
    /// The xz-compressed DLL.
    pub url: &'static str,
    pub xz_sha256: &'static str,
    pub xz_size: u64,
    /// The DLL itself.
    pub sha256: &'static str,
    pub size: u64,
}

/// The build GE-Proton and umu offer by default, from the same manifest
/// (`fsr_40_drv`); its MD5s there are 614F29C8… (xz) and 398EA93C… (DLL).
pub const LIBRARY: Library = Library {
    version: "4.1.1",
    url: "https://loathingkernel.github.io/proton-upscalers/amdxcffx64_v4.1.1_398EA93C15D554EFB7ECE1F4CD057554.xz",
    xz_sha256: "5de9b6d9f5475a0f2622e4cbce88cde46c68929d9bd0bbc353c70056997bb771",
    xz_size: 14_104_760,
    sha256: "4e7dc37aebea3a90e3d3cc43e24cb2b54176b2535315f20dbe63b3b7cfc56b1e",
    size: 65_657_608,
};

/// The launch option asking for FSR 4, and the one asking for its marker.
pub const UPGRADE_ENV: &str = "PROTON_FSR4_UPGRADE";
pub const INDICATOR_ENV: &str = "PROTON_FSR4_INDICATOR";

pub const DLL: &str = "amdxcffx64.dll";

/// Whether a launch option's value turns it on: set, and not `0`, as Proton
/// reads its own flags.
pub fn on(value: Option<&str>) -> bool {
    value.is_some_and(|v| !v.is_empty() && v != "0")
}

/// Where the downloaded library is kept, under the state directory.
pub fn dir(state_dir: &Path) -> PathBuf {
    state_dir.join("upscalers").join("fsr4")
}

fn library_path(root: &Path, library: &Library) -> PathBuf {
    root.join(library.version).join(DLL)
}

/// The library's path if a verified copy is there.
pub fn installed(root: &Path, library: &Library) -> Option<PathBuf> {
    let path = library_path(root, library);
    crate::updater::verify_checksum(&path, library.sha256)
        .is_ok()
        .then_some(path)
}

/// The library's path, downloading and unpacking it first if needed.
pub fn ensure(root: &Path, library: &Library) -> Result<PathBuf> {
    if let Some(path) = installed(root, library) {
        return Ok(path);
    }
    let path = library_path(root, library);
    let archive = path.with_extension("dll.xz");
    crate::http::download_pinned(library.url, &archive, library.xz_sha256, library.xz_size)?;
    unpack(&archive, &path, library)?;
    let _ = std::fs::remove_file(&archive);
    Ok(path)
}

fn unpack(archive: &Path, path: &Path, library: &Library) -> Result<()> {
    let temporary = crate::cache::temporary_beside(path, "unpack");
    let result = (|| -> Result<()> {
        let out = std::fs::File::create(&temporary)?;
        let status = Command::new("xz")
            .arg("-dc")
            .arg(archive)
            .stdout(out)
            .status()
            .context("cannot run xz to unpack the FSR 4 library")?;
        if !status.success() {
            bail!("xz could not unpack {} ({status})", archive.display());
        }
        crate::updater::verify_checksum(&temporary, library.sha256).map_err(|_| {
            anyhow::anyhow!("the unpacked library does not match its pinned SHA-256")
        })?;
        std::fs::rename(&temporary, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&temporary);
    }
    result
}

/// The prefix's 64-bit system directory, under `STEAM_COMPAT_DATA_PATH`.
pub fn system32(compat_data: &Path) -> PathBuf {
    compat_data.join("pfx/drive_c/windows/system32")
}

/// What [`place`] did.
#[derive(Debug, PartialEq, Eq)]
pub enum Placed {
    /// The prefix had this copy already.
    Present,
    Copied,
    /// Proton has not made the prefix yet; it will on this launch.
    NoPrefix,
}

/// Put the library in the prefix, replacing any other copy there.
pub fn place(library_file: &Path, compat_data: &Path, library: &Library) -> Result<Placed> {
    let system32 = system32(compat_data);
    if !system32.is_dir() {
        return Ok(Placed::NoPrefix);
    }
    let dest = system32.join(DLL);
    if crate::updater::verify_checksum(&dest, library.sha256).is_ok() {
        return Ok(Placed::Present);
    }
    let temporary = crate::cache::temporary_beside(&dest, "part");
    let result = std::fs::copy(library_file, &temporary)
        .map_err(anyhow::Error::from)
        .and_then(|_| std::fs::rename(&temporary, &dest).map_err(Into::into));
    if let Err(e) = result {
        let _ = std::fs::remove_file(&temporary);
        return Err(e).with_context(|| format!("cannot write {}", dest.display()));
    }
    Ok(Placed::Copied)
}

/// The variables Wine's `amdxc64` and the library read: the upgrade itself,
/// and the on-screen marker when asked for. A value already set wins.
pub fn environment(indicator: bool) -> Vec<(&'static str, &'static str)> {
    let mut env = vec![("FSR4_UPGRADE", "1")];
    if indicator {
        env.push(("FSR_WATERMARK", "1"));
        env.push(("FSR_FG_WATERMARK", "1"));
    }
    env
}

#[cfg(test)]
mod tests {
    use super::*;

    // sha256("dll")
    const FAKE: Library = Library {
        version: "0",
        url: "",
        xz_sha256: "",
        xz_size: 0,
        sha256: "0343b13708cd52d33ecbb1043b5ae145e73a532bdccf7de6925db5cce6054fd3",
        size: 3,
    };

    #[test]
    fn a_flag_is_on_unless_empty_or_zero() {
        assert!(on(Some("1")));
        assert!(on(Some("4.1.1")));
        assert!(!on(Some("0")));
        assert!(!on(Some("")));
        assert!(!on(None));
    }

    #[test]
    fn the_library_goes_into_an_existing_prefix_once() {
        let root = tempfile::tempdir().unwrap();
        let file = root.path().join("lib.dll");
        std::fs::write(&file, "dll").unwrap();
        let compat = root.path().join("compat");
        assert_eq!(place(&file, &compat, &FAKE).unwrap(), Placed::NoPrefix);
        std::fs::create_dir_all(system32(&compat)).unwrap();
        std::fs::write(system32(&compat).join(DLL), "old").unwrap();
        assert_eq!(place(&file, &compat, &FAKE).unwrap(), Placed::Copied);
        assert_eq!(std::fs::read(system32(&compat).join(DLL)).unwrap(), b"dll");
        assert_eq!(place(&file, &compat, &FAKE).unwrap(), Placed::Present);
    }

    #[test]
    fn only_a_copy_matching_the_pin_is_installed() {
        let root = tempfile::tempdir().unwrap();
        let path = library_path(root.path(), &FAKE);
        assert_eq!(installed(root.path(), &FAKE), None);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, "other").unwrap();
        assert_eq!(installed(root.path(), &FAKE), None);
        std::fs::write(&path, "dll").unwrap();
        assert_eq!(installed(root.path(), &FAKE), Some(path));
    }

    #[test]
    fn the_indicator_adds_its_marker() {
        assert_eq!(environment(false), [("FSR4_UPGRADE", "1")]);
        assert!(environment(true).contains(&("FSR_WATERMARK", "1")));
    }

    #[test]
    #[ignore = "downloads 14 MB"]
    fn the_pinned_library_downloads_and_unpacks() {
        let root = tempfile::tempdir().unwrap();
        let path = ensure(root.path(), &LIBRARY).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), LIBRARY.size);
    }
}
