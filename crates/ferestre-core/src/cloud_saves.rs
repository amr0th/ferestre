//! Restoring a title's Xbox cloud saves into its prefix.
//!
//! The runtime keeps saves on disk only; it never reads the cloud. After a
//! fresh install the prefix is empty and the game starts over, although
//! everything it saved on Windows is still in the account's connected storage.
//! The client reads that storage (only reads: nothing is uploaded or deleted)
//! and writes it in the layout the runtime opens, under the package's
//! `SystemAppData\wgs`, or in the title's saves folder when the settings name
//! one (see [`crate::saves_location`]). Any save folder already there for the
//! title is moved, whole, to `wgs-backups/<time>` beside it rather than
//! overwritten.
//!
//! The launcher holds no token and does not know the package family name: it
//! hands the client the path with `{PFN}` in it, and Xbox fills that in.

use anyhow::{anyhow, Result};
use serde::Deserialize;
use std::ffi::OsStr;
use std::path::{Path, PathBuf};
use std::process::Command;

/// The client's `saves --to/--local-xuid/--json`.
pub const CLIENT_CAPABILITY: &str = "cloud-saves-v1";

/// What the client found and did.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Report {
    pub containers: u64,
    pub bytes: u64,
    /// When the newest container was last written, RFC 3339.
    #[serde(default)]
    pub latest: Option<String>,
    pub layout: String,
    pub restored: bool,
    /// Where earlier local saves were moved, when there were any.
    #[serde(default)]
    pub backup: Option<PathBuf>,
}

/// Where a prefix keeps WGS saves, with `{PFN}` for the client to fill in.
pub fn wgs_template(prefix: &Path) -> PathBuf {
    prefix.join("pfx/drive_c/users/steamuser/AppData/Local/Packages/{PFN}/SystemAppData/wgs")
}

/// What a restore needs to know.
pub struct Request<'a> {
    /// The client profile whose saves these are: the Player's.
    pub player: Option<&'a str>,
    pub game_dir: &'a Path,
    /// The prefix the title runs in, the Player's own when roles chose one.
    pub prefix: &'a Path,
    /// `XGR_XUID` when the launch sets it; the runtime names the folder after
    /// it, and after zero otherwise.
    pub local_xuid: Option<&'a str>,
    /// False only lists what is in the cloud.
    pub restore: bool,
    /// The title's saves folder outside the prefix, if it has one.
    pub saves_root: Option<&'a Path>,
}

pub fn command(client: impl AsRef<OsStr>, request: &Request) -> Command {
    let mut command = match request.player {
        Some(player) => crate::presence::for_player(client.as_ref(), player),
        None => Command::new(client),
    };
    command.arg("saves").arg(request.game_dir).arg("--json");
    command
        .arg("--local-xuid")
        .arg(request.local_xuid.filter(|x| !x.is_empty()).unwrap_or("0"));
    if request.restore {
        match request.saves_root {
            Some(root) => command.arg("--to").arg(root),
            None => command.arg("--to").arg(wgs_template(request.prefix)),
        };
    } else {
        command.arg("--dry-run");
    }
    command
}

/// Parse the client's last line of output.
pub fn parse(stdout: &str) -> Result<Report> {
    let line = stdout
        .lines()
        .rev()
        .find(|l| l.trim_start().starts_with('{'))
        .ok_or_else(|| anyhow!("the client printed no report"))?;
    serde_json::from_str(line).map_err(|e| anyhow!("not a cloud save report: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(command: &Command) -> Vec<String> {
        command
            .get_args()
            .map(|a| a.to_string_lossy().into_owned())
            .collect()
    }

    #[test]
    fn a_restore_names_the_players_prefix_and_folder() {
        let command = command(
            "xodus-cli",
            &Request {
                player: Some("P"),
                game_dir: Path::new("/games/dune"),
                prefix: Path::new("/g/players/ns/dune-proton"),
                local_xuid: None,
                restore: true,
                saves_root: None,
            },
        );
        assert_eq!(
            args(&command),
            [
                "--profile",
                "P",
                "saves",
                "/games/dune",
                "--json",
                "--local-xuid",
                "0",
                "--to",
                "/g/players/ns/dune-proton/pfx/drive_c/users/steamuser/AppData/Local/Packages/{PFN}/SystemAppData/wgs",
            ]
        );
        assert!(command
            .get_envs()
            .any(|(k, v)| k == "XODUS_ACCOUNT_PROFILE" && v.is_none()));
    }

    #[test]
    fn a_listing_writes_nothing_and_keeps_the_xuid() {
        let command = command(
            "xodus-cli",
            &Request {
                player: None,
                game_dir: Path::new("/games/x"),
                prefix: Path::new("/g/x"),
                local_xuid: Some("0009abcd12345678"),
                restore: false,
                saves_root: None,
            },
        );
        let args = args(&command);
        assert_eq!(args[0], "saves");
        assert!(args.contains(&"--dry-run".to_string()));
        assert!(!args.contains(&"--to".to_string()));
        assert!(args.contains(&"0009abcd12345678".to_string()));
    }

    #[test]
    fn a_saves_folder_is_where_a_restore_goes() {
        let command = command(
            "xodus-cli",
            &Request {
                player: None,
                game_dir: Path::new("/games/x"),
                prefix: Path::new("/g/x"),
                local_xuid: None,
                restore: true,
                saves_root: Some(Path::new("/s/x")),
            },
        );
        let args = args(&command);
        assert_eq!(args[args.len() - 2..], ["--to", "/s/x"]);
    }

    #[test]
    fn the_report_is_the_last_json_line() {
        let report = parse(
            "noise\n{\"backup\":\"/w-backups/T\",\"bytes\":10,\"containers\":2,\
             \"latest\":\"2026-10-25T00:52:03Z\",\"layout\":\"files\",\"restored\":true}\n",
        )
        .unwrap();
        assert_eq!(report.containers, 2);
        assert!(report.restored);
        assert_eq!(report.backup, Some(PathBuf::from("/w-backups/T")));
        let empty = parse(
            r#"{"backup":null,"bytes":0,"containers":0,"latest":null,"layout":"containers","restored":false}"#,
        )
        .unwrap();
        assert_eq!(empty.backup, None);
        assert!(parse("nothing").is_err());
    }
}
