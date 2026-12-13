// Detection of the theme of the desktop and lookup of the icons of the
// freedesktop icon theme specification.
//
// Only the standard library is used, the same rule as the rest of the helper.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

/// The size an icon is looked up for, it decides which of the sizes of a
/// theme is used.
const REFERENCE_SIZE: u32 = 22;

// ------------------------------------------------------------------ ini files

/// A small ini reader. Sections keep their keys in the order in which they
/// were read, values are trimmed.
pub struct Ini {
    sections: Vec<(String, Vec<(String, String)>)>,
}

impl Ini {
    fn new() -> Self {
        Ini {
            sections: Vec::new(),
        }
    }

    /// Read an ini file. A missing or broken file yields an empty ini.
    fn read(path: &Path) -> Ini {
        let mut ini = Ini::new();
        let text = match fs::read_to_string(path) {
            Ok(text) => text,
            Err(_) => return ini,
        };
        let mut current = String::new();
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') || line.starts_with(';') {
                continue;
            }
            if line.starts_with('[') {
                if let Some(end) = line.find(']') {
                    current = line[1..end].trim().to_string();
                    if !ini.has_section(&current) {
                        ini.sections.push((current.clone(), Vec::new()));
                    }
                    continue;
                }
            }
            let (key, value) = match line.split_once('=') {
                Some((key, value)) => (key.trim().to_string(), value.trim().to_string()),
                None => continue,
            };
            if !ini.has_section(&current) {
                ini.sections.push((current.clone(), Vec::new()));
            }
            if let Some(section) = ini.sections.iter_mut().find(|(name, _)| name == &current) {
                section.1.push((key, value));
            }
        }
        ini
    }

    fn has_section(&self, name: &str) -> bool {
        self.sections.iter().any(|(section, _)| section == name)
    }

    /// The value of a key of a section.
    pub fn get(&self, section: &str, key: &str) -> Option<&str> {
        self.sections
            .iter()
            .find(|(name, _)| name == section)
            .and_then(|(_, entries)| entries.iter().find(|(k, _)| k == key))
            .map(|(_, value)| value.as_str())
    }
}

// --------------------------------------------------------------- directories

fn home_dir() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/".into()))
}

fn config_home() -> PathBuf {
    match env::var("XDG_CONFIG_HOME") {
        Ok(value) if !value.is_empty() => PathBuf::from(value),
        _ => home_dir().join(".config"),
    }
}

fn data_home() -> PathBuf {
    match env::var("XDG_DATA_HOME") {
        Ok(value) if !value.is_empty() => PathBuf::from(value),
        _ => home_dir().join(".local").join("share"),
    }
}

fn data_dirs() -> Vec<PathBuf> {
    match env::var("XDG_DATA_DIRS") {
        Ok(value) if !value.is_empty() => value
            .split(':')
            .filter(|part| !part.is_empty())
            .map(PathBuf::from)
            .collect(),
        _ => vec![PathBuf::from("/usr/local/share"), PathBuf::from("/usr/share")],
    }
}

/// The directories that hold the icon themes.
pub fn icon_dirs() -> Vec<PathBuf> {
    let mut dirs = vec![data_home().join("icons"), home_dir().join(".icons")];
    for dir in data_dirs() {
        dirs.push(dir.join("icons"));
    }
    dirs
}

fn kdeglobals() -> Ini {
    Ini::read(&config_home().join("kdeglobals"))
}

fn gtk_settings() -> Vec<Ini> {
    vec![
        Ini::read(&config_home().join("gtk-4.0").join("settings.ini")),
        Ini::read(&config_home().join("gtk-3.0").join("settings.ini")),
    ]
}

// ------------------------------------------------------------------ gsettings

/// The value of a gsettings key without the quotes gsettings puts around it.
fn gsettings(schema: &str, key: &str) -> Option<String> {
    let output = Command::new("gsettings")
        .args(["get", schema, key])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let text = text.trim_matches('\'').trim().to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

// -------------------------------------------------------------- colour scheme

/// True when the desktop is a GNOME one, there the preference of the
/// settings of GNOME is the one that counts.
fn prefers_gnome() -> bool {
    let desktop = env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase();
    desktop.contains("gnome")
        || desktop.contains("unity")
        || desktop.contains("cinnamon")
        || desktop.contains("budgie")
}

/// The colour scheme of the desktop, "dark" or "light". None when the
/// desktop does not tell.
pub fn color_scheme() -> Option<String> {
    // The preference of GNOME is explicit, it wins over the configuration
    // files of the other desktops. It is also the most expensive source, it
    // starts a process, so it is only asked for when the desktop is a GNOME
    // one or when nothing else knows.
    if prefers_gnome() {
        if let Some(scheme) = gnome_color_scheme() {
            return Some(scheme);
        }
    }
    if let Some(scheme) = desktop_color_scheme() {
        return Some(scheme);
    }
    if !prefers_gnome() {
        if let Some(scheme) = gnome_color_scheme() {
            return Some(scheme);
        }
    }
    None
}

fn gnome_color_scheme() -> Option<String> {
    let value = gsettings("org.gnome.desktop.interface", "color-scheme")?;
    match value.as_str() {
        "prefer-dark" => Some("dark".into()),
        "prefer-light" => Some("light".into()),
        _ => None,
    }
}

/// The colour scheme of the configuration files of the desktops.
fn desktop_color_scheme() -> Option<String> {
    // Plasma names its dark look and feel like this.
    let kde = kdeglobals();
    if let Some(package) = kde.get("KDE", "LookAndFeelPackage") {
        let package = package.to_lowercase();
        if package.contains("dark") {
            return Some("dark".into());
        }
        if package.contains("light") {
            return Some("light".into());
        }
    }
    for ini in gtk_settings() {
        if let Some(value) = ini.get("Settings", "gtk-application-prefer-dark-theme") {
            if value.eq_ignore_ascii_case("true") || value == "1" {
                return Some("dark".into());
            }
            if value.eq_ignore_ascii_case("false") || value == "0" {
                return Some("light".into());
            }
        }
    }
    None
}

// ----------------------------------------------------------------- accent

/// The colours gsettings can name, used by the accent of GNOME.
fn named_color(name: &str) -> Option<&'static str> {
    match name {
        "blue" => Some("#3584e4"),
        "teal" => Some("#2190a4"),
        "green" => Some("#3a944a"),
        "yellow" => Some("#c88800"),
        "orange" => Some("#ed5b00"),
        "red" => Some("#e62d42"),
        "pink" => Some("#d56199"),
        "purple" => Some("#9141ac"),
        "slate" => Some("#6f8396"),
        _ => None,
    }
}

/// "12,34,56" or "rgb(12,34,56)" as "#0c2238".
fn parse_rgb(text: &str) -> Option<String> {
    let cleaned = text.trim().trim_matches('\'').trim();
    let body = cleaned
        .strip_prefix("rgb(")
        .and_then(|rest| rest.strip_suffix(')'))
        .unwrap_or(cleaned);
    let parts: Vec<&str> = body.split(',').map(|part| part.trim()).collect();
    if parts.len() < 3 {
        return None;
    }
    let mut out = String::from("#");
    for part in parts.iter().take(3) {
        let value: u32 = part.parse().ok()?;
        if value > 255 {
            return None;
        }
        out.push_str(&format!("{:02x}", value));
    }
    Some(out)
}

/// The accent colour of the desktop as "#rrggbb".
pub fn accent_color() -> Option<String> {
    // Plasma writes the accent the user picked into its configuration.
    let kde = kdeglobals();
    if let Some(value) = kde.get("General", "AccentColor") {
        if let Some(color) = parse_rgb(value) {
            return Some(color);
        }
    }
    // GNOME 47 names its accent colours.
    if let Some(value) = gsettings("org.gnome.desktop.interface", "accent-color") {
        if let Some(color) = named_color(&value.to_lowercase()) {
            return Some(color.to_string());
        }
        if let Some(color) = parse_rgb(&value) {
            return Some(color);
        }
    }
    // GTK 4.16 knows an accent colour as well.
    for ini in gtk_settings() {
        if let Some(value) = ini.get("Settings", "accent-color") {
            let value = value.trim();
            if let Some(color) = named_color(&value.to_lowercase()) {
                return Some(color.to_string());
            }
            if value.starts_with('#')
                && (value.len() == 7 || value.len() == 4)
                && value[1..].chars().all(|c| c.is_ascii_hexdigit())
            {
                return Some(value.to_lowercase());
            }
        }
    }
    None
}

// ---------------------------------------------------------------- icon theme

/// The name of the icon theme of the desktop.
pub fn icon_theme() -> String {
    let kde = kdeglobals();
    if let Some(name) = kde.get("Icons", "Theme") {
        let name = name.trim();
        if !name.is_empty() {
            return name.to_string();
        }
    }
    for ini in gtk_settings() {
        if let Some(name) = ini.get("Settings", "gtk-icon-theme-name") {
            let name = name.trim();
            if !name.is_empty() {
                return name.to_string();
            }
        }
    }
    "hicolor".to_string()
}

/// The name of the icon theme without the dark part.
fn base_theme(name: &str) -> String {
    let lower = name.to_lowercase();
    if lower.ends_with("-dark") && name.len() > 5 {
        name[..name.len() - 5].to_string()
    } else {
        name.to_string()
    }
}

/// The themes the icons are looked up in. The icons of a theme are drawn for
/// one colour scheme, the dark ones are in a theme of their own whose name
/// ends in "-dark".
pub fn theme_variants(name: &str, dark: bool) -> Vec<String> {
    let base = base_theme(name);
    let mut out = Vec::new();
    if dark {
        out.push(format!("{}-dark", base));
    }
    out.push(base.clone());
    if !dark {
        out.push(format!("{}-dark", base));
    }
    out
}

/// The directory of an icon theme, the first one that has an index file.
fn theme_dir(name: &str) -> Option<PathBuf> {
    // Reject theme names that could escape the icon directories via path
    // separators or ".." components (e.g. a manipulated KDE/GTK config file).
    if name.is_empty()
        || name.contains('/')
        || name.contains('\\')
        || name == "."
        || name == ".."
        || name.split('/').any(|c| c == "..")
        || name.split('\\').any(|c| c == "..")
    {
        return None;
    }
    for root in icon_dirs() {
        let candidate = root.join(name);
        if candidate.join("index.theme").is_file() {
            return Some(candidate);
        }
    }
    None
}

/// The names of the icon themes that are installed, in the order of their
/// names. A theme is installed when a directory of that name with an index
/// file lies in one of the icon directories.
pub fn icon_themes() -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for root in icon_dirs() {
        let entries = match fs::read_dir(&root) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_dir() || !path.join("index.theme").is_file() {
                continue;
            }
            let name = match path.file_name().and_then(|name| name.to_str()) {
                Some(name) => name.to_string(),
                None => continue,
            };
            // A theme of cursors or a directory that holds nothing but an
            // index file is no theme of icons.
            let mut has_icons = false;
            if let Ok(sub) = fs::read_dir(&path) {
                for entry in sub.flatten() {
                    let sub_name = entry.file_name().to_string_lossy().to_string();
                    if entry.path().is_dir() && !sub_name.starts_with("cursor") {
                        has_icons = true;
                        break;
                    }
                }
            }
            if !has_icons {
                continue;
            }
            if !out.iter().any(|theme| theme == &name) {
                out.push(name);
            }
        }
    }
    out.sort_by_key(|name| name.to_lowercase());
    out
}

/// Look up an icon of an icon theme. The theme that fits the colour scheme
/// of the interface is used first, the inherits chain of the theme is
/// followed, hicolor is the last resort.
pub fn lookup_icon(name: &str, theme: &str, dark: bool) -> Option<PathBuf> {
    for variant in theme_variants(theme, dark) {
        let mut visited = Vec::new();
        if let Some(path) = lookup_in_theme(name, &variant, &mut visited) {
            return Some(path);
        }
    }
    if !theme_variants(theme, dark).iter().any(|t| t == "hicolor") {
        let mut visited = Vec::new();
        return lookup_in_theme(name, "hicolor", &mut visited);
    }
    None
}

/// Look up an icon of a theme that was chosen by name. The theme is used as
/// it is: the dark look of a theme is a theme of its own, and a user who
/// picks "breeze" wants the icons of breeze and not the ones of the dark
/// look of it.
pub fn lookup_icon_exact(name: &str, theme: &str) -> Option<PathBuf> {
    let mut visited = Vec::new();
    if let Some(path) = lookup_in_theme(name, theme, &mut visited) {
        return Some(path);
    }
    lookup_in_theme(name, "hicolor", &mut visited)
}

/// Is the directory of a theme safe to look into? The entry is a directory
/// of the theme ("places/16"), it may not leave the directory of the theme.
fn safe_entry(entry: &str) -> bool {
    if entry.is_empty() {
        return false;
    }
    for part in entry.split(['/', '\\']) {
        if part.is_empty() || part == "." || part == ".." {
            return false;
        }
    }
    true
}

/// Is the name of an icon a plain name? A name that is asked for by the
/// program may come from a settings file or from the command line, it may
/// not be a way into another place.
pub(crate) fn safe_icon_name(name: &str) -> bool {
    !name.is_empty()
        && !name.contains('/')
        && !name.contains('\\')
        && name != "."
        && name != ".."
        && !name.contains('\0')
}

/// Look up an icon in the directories of a theme. The size of the directory
/// decides which of the sizes of a theme is used, the one that is closest to
/// the size of the interface wins.
fn find_icon_in(dir: &Path, index: &Ini, name: &str) -> Option<PathBuf> {
    if !safe_icon_name(name) {
        return None;
    }
    let directories = index.get("Icon Theme", "Directories").unwrap_or("");
    let mut best: Option<(u32, PathBuf)> = None;
    for entry in directories.split(',') {
        let entry = entry.trim();
        if !safe_entry(entry) {
            continue;
        }
        let extensions = index.get(entry, "Extensions").unwrap_or("png,svg,xpm");
        let size = index
            .get(entry, "Size")
            .and_then(|value| value.parse::<u32>().ok())
            .unwrap_or(REFERENCE_SIZE);
        for extension in extensions.split(',') {
            let extension = extension.trim();
            // The ending comes from the file of the theme, which may be any
            // file below the icon folders of the user. It may only be the
            // ending of a name, never a way that leads somewhere else.
            if extension.is_empty()
                || extension.len() > 8
                || !extension
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric())
            {
                continue;
            }
            let candidate = dir.join(entry).join(format!("{}.{}", name, extension));
            if !candidate.is_file() {
                continue;
            }
            let distance = size.abs_diff(REFERENCE_SIZE);
            let better = match &best {
                None => true,
                Some((best_distance, _)) => distance < *best_distance,
            };
            if better {
                best = Some((distance, candidate));
            }
        }
    }
    best.map(|(_, path)| path)
}

fn lookup_in_theme(name: &str, theme: &str, visited: &mut Vec<String>) -> Option<PathBuf> {
    if theme.is_empty() || visited.iter().any(|seen| seen == theme) {
        return None;
    }
    visited.push(theme.to_string());
    let dir = theme_dir(theme)?;
    let index = Ini::read(&dir.join("index.theme"));
    if let Some(path) = find_icon_in(&dir, &index, name) {
        return Some(path);
    }
    if let Some(inherits) = index.get("Icon Theme", "Inherits") {
        for parent in inherits.split(',') {
            let parent = parent.trim();
            if parent.is_empty() {
                continue;
            }
            if let Some(path) = lookup_in_theme(name, parent, visited) {
                return Some(path);
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ini_is_read_section_by_section() {
        let path = env::temp_dir().join(format!("batik-ini-{}.ini", std::process::id()));
        fs::write(&path, "[General]\nAccentColor=1,2,3\n\n[Icons]\nTheme=breeze\n").unwrap();
        let ini = Ini::read(&path);
        assert_eq!(ini.get("General", "AccentColor"), Some("1,2,3"));
        assert_eq!(ini.get("Icons", "Theme"), Some("breeze"));
        assert_eq!(ini.get("Icons", "Missing"), None);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn rgb_values_become_hex() {
        assert_eq!(parse_rgb("99,0,77").as_deref(), Some("#63004d"));
        assert_eq!(parse_rgb("rgb(255,0,0)").as_deref(), Some("#ff0000"));
        assert_eq!(parse_rgb("nonsense"), None);
        assert_eq!(parse_rgb("300,0,0"), None);
    }

    #[test]
    fn a_missing_theme_is_not_found() {
        assert!(lookup_icon("folder", "batik-theme-that-does-not-exist", true).is_none());
    }

    #[test]
    fn an_icon_of_a_subdirectory_is_found() {
        // The directories of a theme are named "places/16" and the like, they
        // must not be skipped.
        let root = env::temp_dir().join(format!("batik-theme-{}", std::process::id()));
        let theme = root.join("batik-test-theme");
        fs::create_dir_all(theme.join("places/16")).unwrap();
        fs::write(
            theme.join("index.theme"),
            "[Icon Theme]\nDirectories=actions/16,places/16\n\n[places/16]\nSize=16\nExtensions=svg\n",
        )
        .unwrap();
        fs::write(theme.join("places/16/folder.svg"), "<svg/>").unwrap();
        let index = Ini::read(&theme.join("index.theme"));
        let found = find_icon_in(&theme, &index, "folder");
        assert_eq!(found, Some(theme.join("places/16/folder.svg")));
        // An icon that is not in the theme is not found.
        assert_eq!(find_icon_in(&theme, &index, "document"), None);
        fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn a_directory_that_leaves_the_theme_is_ignored() {
        assert!(safe_entry("places/16"));
        assert!(safe_entry("16"));
        assert!(!safe_entry(""));
        assert!(!safe_entry(".."));
        assert!(!safe_entry("../etc"));
        assert!(!safe_entry("places/../../etc"));
        assert!(!safe_entry("places//16"));
        assert!(!safe_entry("places/./16"));
    }

    #[test]
    fn the_dark_theme_is_used_first_for_a_dark_interface() {
        assert_eq!(
            theme_variants("breeze", true),
            vec!["breeze-dark".to_string(), "breeze".to_string()]
        );
        assert_eq!(
            theme_variants("breeze", false),
            vec!["breeze".to_string(), "breeze-dark".to_string()]
        );
        // A theme that is already the dark one is not doubled.
        assert_eq!(
            theme_variants("breeze-dark", true),
            vec!["breeze-dark".to_string(), "breeze".to_string()]
        );
        assert_eq!(
            theme_variants("breeze-dark", false),
            vec!["breeze".to_string(), "breeze-dark".to_string()]
        );
    }
}
