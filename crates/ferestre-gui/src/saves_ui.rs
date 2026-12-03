//! Settings › Saved games: where Xbox titles keep their saves (see
//! `ferestre_core::saves_location`), and the question the window asks at
//! start until that has been chosen.
use super::*;
use ferestre_core::saves_location::{self, Location};
use ferestre_core::settings;

const PICKER_TITLE: &str = "Choose saved games folder";
/// Set by `tests/run_gui_ci.py`.
const SKIP_QUESTION_ENV: &str = "FERESTRE_TEST_SKIP_SAVES_QUESTION";

thread_local! {
    /// A folder typed but not applied, kept across the redraws that rebuild
    /// the settings page.
    static DRAFT: RefCell<Option<String>> = const { RefCell::new(None) };
}

/// What the start-up question offers when nothing is typed.
fn suggestion() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/"))
        .join("Saved Games")
}

fn holds_anything(folder: &Path) -> bool {
    std::fs::read_dir(folder)
        .map(|mut entries| entries.next().is_some())
        .unwrap_or(false)
}

fn describe(location: Option<&Location>) -> String {
    match location {
        None => "Not chosen yet: each game keeps them in its prefix".into(),
        Some(Location::Prefix) => "Inside each game’s prefix".into(),
        Some(Location::Folder(folder)) => folder.display().to_string(),
    }
}

/// An entry for a folder, with a button that opens the folder browser.
fn folder_entry(ui: &Ui, title: &str, text: &str) -> adw::EntryRow {
    let entry = adw::EntryRow::builder().title(title).text(text).build();
    let browse = gtk::Button::builder()
        .icon_name("folder-open-symbolic")
        .tooltip_text(PICKER_TITLE)
        .valign(gtk::Align::Center)
        .build();
    browse.update_property(&[gtk::accessible::Property::Label(PICKER_TITLE)]);
    entry.add_suffix(&browse);
    let (ui, target) = (ui.clone(), entry.clone());
    browse.connect_clicked(move |_| {
        folder_picker::open_titled(&ui, target.upcast_ref(), PICKER_TITLE)
    });
    entry
}

pub(crate) fn settings_group(
    ui: &Ui,
    paths: &ferestre_core::paths::Paths,
) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder()
        .title("Saved games")
        .description(
            "Where Xbox games keep their saved games. In a folder of their own they stay \
             when a game’s prefix is removed or rebuilt, and are easy to back up. Saves \
             already in a prefix move there before the game next starts.",
        )
        .build();
    let config_dir = paths.config_dir().to_path_buf();
    let current = match settings::saves_location(&config_dir) {
        Ok(current) => current,
        Err(error) => {
            let row = plain_row("Could not read settings", Some(&format!("{error:#}")));
            row.add_css_class("error");
            group.add(&row);
            return group;
        }
    };
    let status = plain_row("Saved games are kept", Some(&describe(current.as_ref())));
    status.set_subtitle_lines(2);
    group.add(&status);

    let saved = match &current {
        Some(Location::Folder(folder)) => folder.display().to_string(),
        _ => String::new(),
    };
    let draft = DRAFT.with_borrow(Clone::clone);
    let entry = folder_entry(ui, "Folder", draft.as_deref().unwrap_or(&saved));
    entry.set_show_apply_button(true);
    {
        let saved = saved.clone();
        entry.connect_changed(move |entry| {
            let text = entry.text().to_string();
            DRAFT.set((text != saved).then_some(text));
        });
    }
    {
        let ui = ui.clone();
        entry.connect_apply(move |entry| {
            let text = entry.text();
            let text = text.trim();
            if text.is_empty() {
                choose(&ui, Location::Prefix);
            } else {
                choose(&ui, Location::Folder(PathBuf::from(text)));
            }
        });
    }
    group.add(&entry);

    if current != Some(Location::Prefix) {
        let row = plain_row(
            "Keep them in each game’s prefix",
            Some("Where Windows keeps them; removing a prefix removes its saves"),
        );
        row.set_subtitle_lines(2);
        let button = gtk::Button::builder()
            .label("Use Prefixes")
            .valign(gtk::Align::Center)
            .build();
        let ui = ui.clone();
        button.connect_clicked(move |_| choose(&ui, Location::Prefix));
        row.add_suffix(&button);
        group.add(&row);
    }
    group
}

/// Record a new location, first moving the saves out of an old folder into
/// a new one, or asking before leaving an old folder's saves behind.
fn choose(ui: &Ui, new: Location) {
    let Some(paths) = ui.model.borrow().paths.clone() else {
        return;
    };
    let config_dir = paths.config_dir().to_path_buf();
    let old = match settings::saves_location(&config_dir) {
        Ok(old) => old,
        Err(error) => {
            ui.toasts.add_toast(toast(format!("{error:#}")));
            return;
        }
    };
    if let Location::Folder(folder) = &new {
        if let Err(error) = saves_location::check_folder(folder) {
            ui.toasts.add_toast(toast(format!("{error:#}")));
            return;
        }
    }
    if old.as_ref() == Some(&new) {
        DRAFT.set(None);
        render(ui);
        return;
    }
    match (&old, &new) {
        (Some(Location::Folder(from)), _) if holds_anything(from) => {
            let running = ferestre_core::running::using_saves_folder(from);
            if !running.is_empty() {
                ui.toasts.add_toast(toast(format!(
                    "Close the running game first ({}): it keeps its saves in {}",
                    running.join(", "),
                    from.display()
                )));
                return;
            }
            match &new {
                Location::Folder(to) => move_and_record(ui, &config_dir, from, to),
                Location::Prefix => confirm_leaving(ui, &config_dir, from),
            }
        }
        _ => record(ui, &config_dir, &new, None),
    }
}

fn record(ui: &Ui, config_dir: &Path, location: &Location, note: Option<String>) {
    if let Location::Folder(folder) = location {
        if let Err(error) = std::fs::create_dir_all(folder) {
            ui.toasts.add_toast(toast(format!(
                "Could not create {}: {error}",
                folder.display()
            )));
            return;
        }
    }
    match settings::set_saves_location(config_dir, location) {
        Ok(()) => {
            DRAFT.set(None);
            ui.toasts
                .add_toast(toast(note.unwrap_or_else(|| match location {
                    Location::Prefix => "Saved games stay in each game’s prefix".into(),
                    Location::Folder(folder) => {
                        format!("Saved games go to {}", folder.display())
                    }
                })));
        }
        Err(error) => ui
            .toasts
            .add_toast(toast(format!("Could not save the setting: {error:#}"))),
    }
    render(ui);
}

fn move_and_record(ui: &Ui, config_dir: &Path, from: &Path, to: &Path) {
    match saves_location::relocate(from, to) {
        Ok(done) => {
            let note = if done.kept.is_empty() {
                format!("Saved games moved to {}", to.display())
            } else {
                format!(
                    "Saved games moved to {}; {} already there, so kept in {}: {}",
                    to.display(),
                    if done.kept.len() == 1 {
                        "one was"
                    } else {
                        "some were"
                    },
                    from.display(),
                    done.kept.join(", ")
                )
            };
            record(
                ui,
                config_dir,
                &Location::Folder(to.to_path_buf()),
                Some(note),
            );
        }
        Err(error) => ui
            .toasts
            .add_toast(toast(format!("Could not move the saved games: {error:#}"))),
    }
}

/// Going back to prefixes cannot put the saves back: the folder does not
/// say which package each came from. Say so before games stop seeing them.
fn confirm_leaving(ui: &Ui, config_dir: &Path, from: &Path) {
    let dialog = adw::AlertDialog::new(
        Some("Keep saved games in the prefixes?"),
        Some(&format!(
            "The saved games in {} are not moved back. Games will start from what is in \
             their prefixes, which may be older or nothing at all.\n\nThe folder is left \
             as it is, so you can choose it again later.",
            from.display()
        )),
    );
    dialog.add_response("cancel", "Cancel");
    dialog.add_response("prefix", "Use Prefixes");
    dialog.set_response_appearance("prefix", adw::ResponseAppearance::Destructive);
    dialog.set_default_response(Some("cancel"));
    dialog.set_close_response("cancel");
    let (owner, config_dir) = (ui.clone(), config_dir.to_path_buf());
    dialog.connect_response(None, move |_, response| {
        if response == "prefix" {
            record(&owner, &config_dir, &Location::Prefix, None);
        }
    });
    dialog.present(Some(&ui.window));
}

/// At start: ask where saved games go, once, until it has been answered.
/// "Ask Later" leaves it unset, and everything keeps working with the
/// prefixes meanwhile.
pub(crate) fn ask_if_unset(ui: &Ui) {
    // The GUI tests start with an empty configuration, every one of them; a
    // question over the window would stand in front of what they drive.
    if std::env::var_os(SKIP_QUESTION_ENV).is_some() {
        return;
    }
    let Some(paths) = ui.model.borrow().paths.clone() else {
        return;
    };
    // An unreadable file is said on the settings page, not at every start.
    if !matches!(settings::saves_location(paths.config_dir()), Ok(None)) {
        return;
    }
    let dialog = adw::AlertDialog::new(
        Some("Where should saved games be kept?"),
        Some(
            "Xbox games keep their saved games inside their prefixes unless you choose a \
             folder. A folder keeps them when a prefix is removed or rebuilt, and is one \
             place to back up. You can change this in Settings.",
        ),
    );
    let group = adw::PreferencesGroup::new();
    let entry = folder_entry(ui, "Folder", &suggestion().display().to_string());
    group.add(&entry);
    dialog.set_extra_child(Some(&group));
    dialog.add_response("later", "Ask Later");
    dialog.add_response("prefix", "Use Prefixes");
    dialog.add_response("folder", "Use This Folder");
    dialog.set_response_appearance("folder", adw::ResponseAppearance::Suggested);
    dialog.set_default_response(Some("folder"));
    dialog.set_close_response("later");
    let owner = ui.clone();
    dialog.connect_response(None, move |_, response| match response {
        "folder" => {
            let text = entry.text();
            let text = text.trim();
            if text.is_empty() {
                owner
                    .toasts
                    .add_toast(toast("No folder given; you can choose one in Settings"));
            } else {
                choose(&owner, Location::Folder(PathBuf::from(text)));
            }
        }
        "prefix" => choose(&owner, Location::Prefix),
        _ => {}
    });
    dialog.present(Some(&ui.window));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_state_is_described() {
        assert!(describe(None).starts_with("Not chosen yet"));
        assert_eq!(
            describe(Some(&Location::Prefix)),
            "Inside each game’s prefix"
        );
        assert_eq!(describe(Some(&Location::Folder("/s".into()))), "/s");
    }

    #[test]
    fn the_suggestion_is_an_acceptable_folder() {
        assert!(saves_location::check_folder(&suggestion()).is_ok());
    }
}
