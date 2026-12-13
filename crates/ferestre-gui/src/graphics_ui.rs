//! Settings' graphics for all games: the display and upscaling launch options,
//! chosen once and written to `settings.toml`'s `[graphics]`.
//!
//! They follow the graphics card and the screen rather than the game, so they
//! are not in each game's editor. A game whose recipe sets one of them keeps
//! its own value (see `ferestre_core::launch::plan`).
use super::*;
use ferestre_core::launch_options::{self, Kind, GLOBAL_SECTIONS};

/// One group per section, each control saving as soon as it changes.
pub(crate) fn settings_groups(
    ui: &Ui,
    paths: &ferestre_core::paths::Paths,
    runtime: Option<&Path>,
) -> Vec<adw::PreferencesGroup> {
    let config_dir = paths.config_dir().to_path_buf();
    let chosen = ferestre_core::settings::graphics(&config_dir).unwrap_or_else(|e| {
        ui.toasts.add_toast(toast(format!(
            "Could not read the graphics settings: {e:#}"
        )));
        Default::default()
    });
    let mut groups = Vec::new();
    for (index, section) in GLOBAL_SECTIONS.into_iter().enumerate() {
        let group = adw::PreferencesGroup::builder()
            .title(format!("{} for all games", section.title()))
            .build();
        if index == 0 {
            group.set_description(Some(
                "Used by every game from its next launch. A game can still choose \
                 otherwise in its own launch settings, and a game known to need another \
                 value keeps it.",
            ));
        }
        for option in launch_options::OPTIONS
            .iter()
            .filter(|o| o.section == section)
        {
            let value = chosen.get(option.key).map(String::as_str);
            let subtitle = editor::option_subtitle(option, runtime);
            let save = {
                let (ui, config_dir) = (ui.clone(), config_dir.clone());
                move |value: Option<&str>| {
                    if let Err(e) =
                        ferestre_core::settings::set_graphics(&config_dir, option.key, value)
                    {
                        ui.toasts
                            .add_toast(toast(format!("Could not save the setting: {e:#}")));
                    }
                }
            };
            match option.kind {
                Kind::Switch { on, off } => {
                    let row = adw::SwitchRow::builder()
                        .title(option.title)
                        .use_markup(false)
                        .subtitle(&subtitle)
                        .active(value == on)
                        .build();
                    row.set_tooltip_text(Some(option.key));
                    row.connect_active_notify(move |row| {
                        save(if row.is_active() { on } else { off })
                    });
                    group.add(&row);
                }
                Kind::Choice(choices) => {
                    let labels: Vec<&str> = choices.iter().map(|(_, label)| *label).collect();
                    let row = adw::ComboRow::builder()
                        .title(option.title)
                        .use_markup(false)
                        .subtitle(&subtitle)
                        .model(&gtk::StringList::new(&labels))
                        .selected(choices.iter().position(|(v, _)| *v == value).unwrap_or(0) as u32)
                        .build();
                    row.set_tooltip_text(Some(option.key));
                    row.connect_selected_notify(move |row| {
                        save(
                            choices
                                .get(row.selected() as usize)
                                .and_then(|(value, _)| *value),
                        )
                    });
                    group.add(&row);
                }
            }
        }
        groups.push(group);
    }
    groups
}
