//! `ferestre cloud-saves`: list a title's Xbox cloud saves, or restore them
//! into the prefix the title runs in.
//!
//! The prefix is chosen the way a launch chooses it, the Player's own when
//! account roles name one, so the saves land where the game will look. The
//! client only reads the cloud; local saves already there are moved aside,
//! not overwritten (see `ferestre_core::cloud_saves`).

use std::process::{ExitCode, Stdio};

use anyhow::{anyhow, bail, Context, Result};
use ferestre_core::accounts;
use ferestre_core::cloud_saves::{self, Request, CLIENT_CAPABILITY};
use ferestre_core::paths::Paths;
use ferestre_core::presence;
use ferestre_core::running;
use serde_json::json;

use crate::Cli;

pub fn run(cli: &Cli, title: &str, restore: bool) -> Result<ExitCode> {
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
    if restore {
        // Wine sets a prefix up on first start; saves written before that
        // would make a half-made prefix look like a finished one. Saves kept
        // outside the prefix do not have that problem.
        if saves_root.is_none() && !prefix.join("pfx/drive_c/users/steamuser").is_dir() {
            bail!(
                "Start {} once first, so its prefix exists, then restore its cloud saves.",
                recipe.title.name
            );
        }
        let images = running::running_in(&prefix.join("pfx"));
        if !images.is_empty() {
            bail!("{}", running::refusal(&recipe.title.name, &images));
        }
        // Saves still in the prefix go to the folder first: the restore then
        // moves them aside there as it would in the prefix, and nothing is
        // left behind that the game no longer reads.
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
            restore,
            saves_root: saves_root.as_deref(),
        },
    );
    let output = command
        .stdin(Stdio::null())
        .stderr(Stdio::inherit())
        .output()
        .with_context(|| format!("running {}", client.display()))?;
    if !output.status.success() {
        bail!("Could not read the cloud saves of {}.", recipe.title.name);
    }
    let report = cloud_saves::parse(&String::from_utf8_lossy(&output.stdout))?;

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
    } else if !restore {
        println!("Nothing was written. Pass --restore to put them in the game's prefix.");
    }
    Ok(ExitCode::SUCCESS)
}
