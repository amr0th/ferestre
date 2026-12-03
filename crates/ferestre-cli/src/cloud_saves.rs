//! `ferestre cloud-saves`: list a title's Xbox cloud saves, restore them into
//! the save folder the title runs with, or upload that folder.
//!
//! The prefix is chosen the way a launch chooses it, the Player's own when
//! account roles name one, so the saves land where the game will look, and
//! are read from there. A restore only reads the cloud, and local saves
//! already there are moved aside, not overwritten. An upload sends only what
//! changed here since the last sync, deletes nothing in the cloud, and keeps
//! a copy of each cloud save it replaces (see `ferestre_core::cloud_saves`).

use std::process::{ExitCode, Stdio};

use anyhow::{anyhow, bail, Context, Result};
use ferestre_core::accounts;
use ferestre_core::cloud_saves::{self, Mode, Request, CLIENT_CAPABILITY, UPLOAD_CAPABILITY};
use ferestre_core::paths::Paths;
use ferestre_core::presence;
use ferestre_core::running;
use serde_json::json;

use crate::Cli;

pub fn run(cli: &Cli, title: &str, mode: Mode) -> Result<ExitCode> {
    let paths = Paths::from_env()?;
    let (dir, recipes) = crate::recipes_from(cli, &paths)?;
    let recipe = recipes.iter().find(|r| r.matches(title)).ok_or_else(|| {
        anyhow!(
            "no recipe for '{title}' in {} (see: ferestre titles)",
            dir.display()
        )
    })?;
    if recipe.is_local() {
        bail!(
            "{} is a local game: it has no Xbox cloud saves.",
            recipe.title.name
        );
    }
    let client = paths
        .xodus_cli()
        .ok_or_else(|| anyhow!("no xodus-cli found; set XODUS_CLI_DIR (see: ferestre doctor)"))?;
    let profiles = accounts::fetch(&client)?;
    if !profiles.supports(CLIENT_CAPABILITY) {
        bail!("This Xodus client cannot read cloud saves. Update it first.");
    }
    let upload = matches!(mode, Mode::Upload { .. });
    if upload && !profiles.supports(UPLOAD_CAPABILITY) {
        bail!("This Xodus client cannot upload cloud saves. Update it first.");
    }

    let roles = accounts::launch_selection(paths.config_dir())?;
    let mut prefix = paths.prefix_dir(recipe)?;
    let mut own_xuid = true;
    if let Some(roles) = &roles {
        let (_, player) = roles.selected(&profiles)?;
        prefix = accounts::player_prefix(&prefix, player)?;
        own_xuid = player.legacy_saves;
    }
    let player = presence::player(&profiles, roles.as_ref()).map(|p| p.id.clone());

    let saves_root = ferestre_core::saves_location::root_for(&paths, &prefix)?;
    let writes = match mode {
        Mode::List => false,
        Mode::Restore => true,
        Mode::Upload { dry_run, .. } => !dry_run,
    };
    if mode == Mode::Restore
        && saves_root.is_none()
        && !prefix.join("pfx/drive_c/users/steamuser").is_dir()
    {
        // Wine sets a prefix up on first start; saves written before that
        // would make a half-made prefix look like a finished one. Saves kept
        // outside the prefix do not have that problem.
        bail!(
            "Start {} once first, so its prefix exists, then restore its cloud saves.",
            recipe.title.name
        );
    }
    if writes {
        // A running game writes the very folder being replaced, or sent: an
        // upload could catch a save half-written.
        let images = running::running_in(&prefix.join("pfx"));
        if !images.is_empty() {
            bail!("{}", running::refusal(&recipe.title.name, &images));
        }
        // Saves still in the prefix go to the folder first, as a launch would
        // move them: a restore then moves them aside there as it would in the
        // prefix, and an upload sends what the game will read next.
        if let Some(root) = &saves_root {
            crate::report_adopted(&prefix, root)?;
        }
    }

    let game_dir = paths.install_dir(recipe)?;
    let local_xuid = paths.var("XGR_XUID").filter(|_| own_xuid);
    let mut command = cloud_saves::command(
        &client,
        &Request {
            player: player.as_deref(),
            game_dir: &game_dir,
            prefix: &prefix,
            local_xuid,
            mode,
            saves_root: saves_root.as_deref(),
        },
    );
    let output = command
        .stdin(Stdio::null())
        .stderr(Stdio::inherit())
        .output()
        .with_context(|| format!("running {}", client.display()))?;
    let stdout = String::from_utf8_lossy(&output.stdout);
    if upload {
        if !output.status.success() {
            bail!("Could not upload the saves of {}.", recipe.title.name);
        }
        return report_upload(cli, recipe, &cloud_saves::parse_upload(&stdout)?);
    }
    if !output.status.success() {
        bail!("Could not read the cloud saves of {}.", recipe.title.name);
    }
    let report = cloud_saves::parse(&stdout)?;

    if cli.json {
        crate::print_json(&json!({
            "schema": 1,
            "title": recipe.title.product_id,
            "containers": report.containers,
            "bytes": report.bytes,
            "latest": report.latest,
            "layout": report.layout,
            "restored": report.restored,
            "backup": report.backup,
        }));
        return Ok(ExitCode::SUCCESS);
    }
    if report.containers == 0 {
        println!("{} has no cloud saves on this account.", recipe.title.name);
        return Ok(ExitCode::SUCCESS);
    }
    println!(
        "{}: {} cloud save container(s), {} bytes, last written {}.",
        recipe.title.name,
        report.containers,
        report.bytes,
        report.latest.as_deref().unwrap_or("at an unknown time")
    );
    if report.restored {
        println!(
            "Restored into {}.",
            saves_root.as_deref().unwrap_or(&prefix).display()
        );
        if let Some(backup) = &report.backup {
            println!(
                "The saves that were there are kept in {}.",
                backup.display()
            );
        }
    } else if mode == Mode::List {
        println!("Nothing was written. Pass --restore to put them in the game's save folder.");
    }
    Ok(ExitCode::SUCCESS)
}

fn report_upload(
    cli: &Cli,
    recipe: &ferestre_core::recipe::Recipe,
    report: &cloud_saves::UploadReport,
) -> Result<ExitCode> {
    if cli.json {
        crate::print_json(&json!({
            "schema": 1,
            "title": recipe.title.product_id,
            "layout": report.layout,
            "dryRun": report.dry_run,
            "backup": report.backup,
            "toUpload": report.to_upload(),
            "uploaded": report.uploaded(),
            "conflicts": report.conflicts(),
            "cloudNewer": report.cloud_newer(),
            "containers": report.containers,
        }));
        return Ok(ExitCode::SUCCESS);
    }
    let name = &recipe.title.name;
    if report.dry_run {
        println!(
            "{name}: {} of {} save container(s) would be uploaded. Nothing was sent.",
            report.to_upload(),
            report.containers.len()
        );
    } else if report.uploaded() == 0 {
        println!("{name}: nothing to upload.");
    } else {
        println!("{name}: uploaded {} save container(s).", report.uploaded());
    }
    if let Some(backup) = &report.backup {
        println!(
            "The cloud's copies that were replaced are kept in {}.",
            backup.display()
        );
    }
    if report.conflicts() > 0 && !report.containers.iter().any(|c| c.conflicted() && c.upload) {
        println!(
            "{} changed both here and in the cloud, and were kept as they are. \
             --prefer-local uploads them, after a backup of the cloud's copy.",
            report.conflicts()
        );
    }
    if report.cloud_newer() > 0 {
        println!(
            "{} are newer in the cloud; --restore brings them here.",
            report.cloud_newer()
        );
    }
    Ok(ExitCode::SUCCESS)
}
