//! Restoring a title's Xbox cloud saves into its prefix, and uploading them
//! back.
//!
//! The runtime keeps saves on disk only; it never reads the cloud. After a
//! fresh install the prefix is empty and the game starts over, although
//! everything it saved on Windows is still in the account's connected storage.
//! A restore has the client read that storage (only read: nothing is uploaded
//! or deleted) and write it in the layout the runtime opens, under the package's
//! `SystemAppData\wgs`, or in the title's saves folder when the settings name
//! one (see [`crate::saves_location`]). Any save folder already there for the
//! title is moved, whole, to `wgs-backups/<time>` beside it rather than
//! overwritten.
//!
//! An upload sends the save folder back, the way the client decides it (see
//! xodus-cli `saves --from`): only containers that changed here since the last
//! restore or upload, nothing in the cloud deleted, a container changed on
//! both sides left alone unless the local copy is preferred, and every cloud
//! copy that is replaced first downloaded to `<save root>-backups`.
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
/// The client's `saves --from/--prefer-local/--dry-run/--json`.
pub const UPLOAD_CAPABILITY: &str = "cloud-saves-upload-v1";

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

/// What the client is asked to do.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    /// List what is in the cloud; nothing is written anywhere.
    List,
    /// Write the cloud's saves into the save folder.
    Restore,
    /// Send the save folder to the cloud. A dry run only says what would go.
    Upload { prefer_local: bool, dry_run: bool },
}

/// What a restore or an upload needs to know.
pub struct Request<'a> {
    /// The client profile whose saves these are: the Player's.
    pub player: Option<&'a str>,
    pub game_dir: &'a Path,
    /// The prefix the title runs in, the Player's own when roles chose one.
    pub prefix: &'a Path,
    /// `XGR_XUID` when the launch sets it; the runtime names the folder after
    /// it, and after zero otherwise.
    pub local_xuid: Option<&'a str>,
    pub mode: Mode,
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
    let root = match request.saves_root {
        Some(root) => root.to_path_buf(),
        None => wgs_template(request.prefix),
    };
    match request.mode {
        Mode::List => {
            command.arg("--dry-run");
        }
        Mode::Restore => {
            command.arg("--to").arg(root);
        }
        Mode::Upload {
            prefer_local,
            dry_run,
        } => {
            command.arg("--from").arg(root);
            if prefer_local {
                command.arg("--prefer-local");
            }
            if dry_run {
                command.arg("--dry-run");
            }
        }
    }
    command
}

/// One container of an upload, as the client decided it.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, serde::Serialize)]
pub struct Planned {
    pub name: String,
    /// new, changed, in-sync, cloud-newer, conflict or gone-from-cloud.
    pub decision: String,
    /// Whether it is (or, in a dry run, would be) uploaded.
    pub upload: bool,
    pub bytes: u64,
    pub uploaded: bool,
}

impl Planned {
    /// Changed on both sides, or gone from the cloud: kept as it is unless
    /// the local copy is preferred.
    pub fn conflicted(&self) -> bool {
        matches!(self.decision.as_str(), "conflict" | "gone-from-cloud")
    }
}

/// What an upload found and did.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UploadReport {
    pub layout: String,
    pub dry_run: bool,
    /// Where the cloud copies that were replaced are kept.
    #[serde(default)]
    pub backup: Option<PathBuf>,
    pub containers: Vec<Planned>,
}

impl UploadReport {
    pub fn to_upload(&self) -> usize {
        self.containers.iter().filter(|c| c.upload).count()
    }
    pub fn uploaded(&self) -> usize {
        self.containers.iter().filter(|c| c.uploaded).count()
    }
    pub fn conflicts(&self) -> usize {
        self.containers.iter().filter(|c| c.conflicted()).count()
    }
    pub fn cloud_newer(&self) -> usize {
        self.containers
            .iter()
            .filter(|c| c.decision == "cloud-newer")
            .count()
    }
}

fn last_json_line(stdout: &str) -> Result<&str> {
    stdout
        .lines()
        .rev()
        .find(|l| l.trim_start().starts_with('{'))
        .ok_or_else(|| anyhow!("the client printed no report"))
}

/// Parse the client's last line of output.
pub fn parse(stdout: &str) -> Result<Report> {
    serde_json::from_str(last_json_line(stdout)?)
        .map_err(|e| anyhow!("not a cloud save report: {e}"))
}

/// Parse the last line of an upload's output.
pub fn parse_upload(stdout: &str) -> Result<UploadReport> {
    serde_json::from_str(last_json_line(stdout)?)
        .map_err(|e| anyhow!("not a cloud save upload report: {e}"))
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
                mode: Mode::Restore,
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
                mode: Mode::List,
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
                mode: Mode::Restore,
                saves_root: Some(Path::new("/s/x")),
            },
        );
        let args = args(&command);
        assert_eq!(args[args.len() - 2..], ["--to", "/s/x"]);
    }

    #[test]
    fn an_upload_reads_the_save_folder() {
        let request = |prefer_local, dry_run, saves_root| Request {
            player: None,
            game_dir: Path::new("/games/x"),
            prefix: Path::new("/g/x"),
            local_xuid: None,
            mode: Mode::Upload {
                prefer_local,
                dry_run,
            },
            saves_root,
        };
        let plain = args(&command("xodus-cli", &request(false, false, None)));
        assert_eq!(
            plain[plain.len() - 2..],
            [
                "--from",
                "/g/x/pfx/drive_c/users/steamuser/AppData/Local/Packages/{PFN}/SystemAppData/wgs"
            ]
        );
        assert!(!plain.contains(&"--to".to_string()));
        assert!(!plain.contains(&"--dry-run".to_string()));
        assert!(!plain.contains(&"--prefer-local".to_string()));
        let both = args(&command(
            "xodus-cli",
            &request(true, true, Some(Path::new("/s/x"))),
        ));
        assert_eq!(
            both[both.len() - 4..],
            ["--from", "/s/x", "--prefer-local", "--dry-run"]
        );
    }

    #[test]
    fn an_upload_report_counts_what_goes() {
        let report = parse_upload(
            "3 local containers\n{\"backup\":null,\"containers\":[\
             {\"bytes\":5,\"decision\":\"changed\",\"name\":\"a\",\"upload\":true,\"uploaded\":false},\
             {\"bytes\":6,\"decision\":\"conflict\",\"name\":\"b\",\"upload\":false,\"uploaded\":false},\
             {\"bytes\":7,\"decision\":\"cloud-newer\",\"name\":\"c\",\"upload\":false,\"uploaded\":false}],\
             \"dryRun\":true,\"layout\":\"files\"}\n",
        )
        .unwrap();
        assert!(report.dry_run);
        assert_eq!(report.to_upload(), 1);
        assert_eq!(report.uploaded(), 0);
        assert_eq!(report.conflicts(), 1);
        assert_eq!(report.cloud_newer(), 1);
        assert!(parse_upload(r#"{"containers":2}"#).is_err());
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
