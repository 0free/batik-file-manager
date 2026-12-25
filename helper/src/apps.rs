// The applications of the desktop and the file type associations.
//
// The chooser of "open with" lists the desktop entries of the session. The
// application that the user picks can be used for this file only, or it can
// become the default of the kind of file. The default is written to the file
// of the desktop (~/.config/mimeapps.list), so that the other programs of
// the session use it too, and to the file of batik
// (~/.config/batik/associations.list), which batik reads when it opens a
// file.

use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::{jbool, jstr};

// ------------------------------------------------------------------ desktop

/// A desktop entry of the session.
pub struct AppEntry {
    /// The name of the file of the entry, "firefox.desktop".
    pub id: String,
    /// The name that is shown to the user.
    pub name: String,
    /// The command line of the entry.
    pub exec: String,
    /// The name of the icon of the entry.
    pub icon: String,
    /// The mime types the entry can open.
    pub mime: Vec<String>,
}

fn home() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/".into()))
}

fn xdg_data_home() -> PathBuf {
    match env::var("XDG_DATA_HOME") {
        Ok(v) if !v.is_empty() => PathBuf::from(v),
        _ => home().join(".local/share"),
    }
}

fn xdg_config_home() -> PathBuf {
    match env::var("XDG_CONFIG_HOME") {
        Ok(v) if !v.is_empty() => PathBuf::from(v),
        _ => home().join(".config"),
    }
}

/// The directories that hold the desktop entries, the ones of the user come
/// first, they win over the ones of the system.
fn desktop_dirs() -> Vec<PathBuf> {
    let mut dirs = vec![xdg_data_home().join("applications")];
    let data_dirs = env::var("XDG_DATA_DIRS").unwrap_or_default();
    if data_dirs.trim().is_empty() {
        dirs.push(PathBuf::from("/usr/local/share/applications"));
        dirs.push(PathBuf::from("/usr/share/applications"));
    } else {
        for dir in data_dirs.split(':') {
            if dir.is_empty() {
                continue;
            }
            dirs.push(PathBuf::from(dir).join("applications"));
        }
    }
    dirs
}

/// The entries of a desktop file. None when the entry is hidden, has no
/// name, has no command or is only a link.
fn parse_desktop(path: &Path) -> Option<AppEntry> {
    let text = fs::read_to_string(path).ok()?;
    let mut name = String::new();
    let mut exec = String::new();
    let mut icon = String::new();
    let mut mime: Vec<String> = Vec::new();
    let mut kind = String::new();
    let mut hidden = false;
    let mut no_display = false;
    let mut in_entry = false;

    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') {
            if in_entry {
                break;
            }
            in_entry = trimmed == "[Desktop Entry]";
            continue;
        }
        if !in_entry || trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let (key, value) = match trimmed.split_once('=') {
            Some(pair) => pair,
            None => continue,
        };
        match key {
            "Name" => {
                if name.is_empty() {
                    name = value.to_string();
                }
            }
            "Exec" => {
                if exec.is_empty() {
                    exec = value.to_string();
                }
            }
            "Icon" => {
                if icon.is_empty() {
                    icon = value.to_string();
                }
            }
            "Type" => kind = value.trim().to_string(),
            "Hidden" => hidden = value.trim() == "true",
            "NoDisplay" => no_display = value.trim() == "true",
            "MimeType" => {
                for part in value.split(';') {
                    let part = part.trim();
                    if !part.is_empty() {
                        mime.push(part.to_string());
                    }
                }
            }
            _ => {}
        }
    }

    if hidden || no_display {
        return None;
    }
    // A link has a url instead of a command, it cannot open a file.
    if kind == "Link" {
        return None;
    }
    if name.is_empty() || exec.is_empty() {
        return None;
    }
    let id = path.file_name()?.to_string_lossy().to_string();
    Some(AppEntry {
        id,
        name,
        exec,
        icon,
        mime,
    })
}

/// Every application of the session, by name and without duplicates.
pub fn collect_apps() -> Vec<AppEntry> {
    let mut apps: Vec<AppEntry> = Vec::new();
    let mut seen: BTreeMap<String, ()> = BTreeMap::new();
    for dir in desktop_dirs() {
        let entries = match fs::read_dir(&dir) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path
                .extension()
                .map(|ext| ext != "desktop")
                .unwrap_or(true)
            {
                continue;
            }
            let app = match parse_desktop(&path) {
                Some(app) => app,
                None => continue,
            };
            if seen.insert(app.name.to_lowercase(), ()).is_some() {
                continue;
            }
            apps.push(app);
        }
    }
    apps.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    apps
}

/// The entry with this id, None when it is not installed.
pub fn find_app_by_id(id: &str) -> Option<AppEntry> {
    if id.is_empty() || id.contains('/') || id.contains("..") {
        return None;
    }
    for dir in desktop_dirs() {
        let path = dir.join(id);
        if path.is_file() {
            if let Some(app) = parse_desktop(&path) {
                return Some(app);
            }
        }
    }
    None
}

// ---------------------------------------------------------------- mime type

/// The extension of a path in lower case, without the dot.
fn extension_of(path: &str) -> String {
    Path::new(path)
        .extension()
        .map(|ext| ext.to_string_lossy().to_lowercase())
        .unwrap_or_default()
}

/// The files of the mime database of the session.
fn mime_db_files() -> Vec<PathBuf> {
    let mut files = Vec::new();
    let mut push = |dir: PathBuf| files.push(dir.join("mime").join("globs2"));
    push(xdg_data_home());
    let data_dirs = env::var("XDG_DATA_DIRS").unwrap_or_default();
    if data_dirs.trim().is_empty() {
        push(PathBuf::from("/usr/local/share"));
        push(PathBuf::from("/usr/share"));
    } else {
        for dir in data_dirs.split(':') {
            if !dir.is_empty() {
                push(PathBuf::from(dir));
            }
        }
    }
    files
}

/// The mime type of a file extension, None when the database does not know
/// it. The database holds lines of "weight:mime-type:glob", the weight
/// decides which of several types wins.
pub fn mime_type_for(ext: &str) -> Option<String> {
    if ext.is_empty() {
        return None;
    }
    let needle = format!("*.{}", ext);
    let mut best: Option<(u32, String)> = None;
    for file in mime_db_files() {
        let text = match fs::read_to_string(&file) {
            Ok(text) => text,
            Err(_) => continue,
        };
        for line in text.lines() {
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut parts = line.splitn(3, ':');
            let weight = match parts.next().and_then(|w| w.trim().parse::<u32>().ok()) {
                Some(weight) => weight,
                None => continue,
            };
            let mime = match parts.next() {
                Some(mime) => mime.trim().to_string(),
                None => continue,
            };
            let globs = match parts.next() {
                Some(globs) => globs,
                None => continue,
            };
            for pattern in globs.split(',') {
                if pattern.trim() != needle {
                    continue;
                }
                let better = match &best {
                    Some((weight_best, _)) => weight > *weight_best,
                    None => true,
                };
                if better {
                    best = Some((weight, mime.clone()));
                }
            }
        }
    }
    best.map(|(_, mime)| mime)
}

/// True when the application can open this kind of file.
fn app_matches_mime(app: &AppEntry, mime: &str) -> bool {
    if mime.is_empty() {
        return false;
    }
    let major = mime.split('/').next().unwrap_or("");
    app.mime.iter().any(|entry| {
        let entry = entry.trim();
        entry == mime || entry.strip_suffix("/*") == Some(major)
    })
}

// ------------------------------------------------------------- ini files

/// The keys of a section of an ini file.
fn read_ini(path: &Path, section: &str) -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(_) => return map,
    };
    let header = format!("[{}]", section);
    let mut in_section = false;
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') {
            in_section = trimmed == header;
            continue;
        }
        if !in_section || trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((key, value)) = trimmed.split_once('=') {
            map.insert(key.trim().to_string(), value.trim().to_string());
        }
    }
    map
}

/// Write a file, the old one is kept until the new one is complete.
fn write_file(path: &Path, text: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    // A fresh private temporary beside it, made with create_new and opened
    // without following links; moved over only once it is whole.
    let tmp = crate::sibling_temp(path, "ini")?;
    let result = (|| -> Result<(), String> {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut handle = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .mode(0o600)
            .custom_flags(crate::O_NOFOLLOW_FLAG)
            .open(&tmp)
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        handle
            .write_all(text.as_bytes())
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        handle
            .sync_all()
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        drop(handle);
        fs::rename(&tmp, path).map_err(|e| format!("{}: {}", path.display(), e))
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}

/// Set a key in a section of an ini file, the other lines are kept.
fn write_ini_entry(path: &Path, section: &str, key: &str, value: &str) -> Result<(), String> {
    let existing = fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = existing.lines().map(|line| line.to_string()).collect();
    let header = format!("[{}]", section);
    let mut in_section = false;
    let mut section_end = lines.len();
    let mut replaced = false;

    for i in 0..lines.len() {
        let trimmed = lines[i].trim();
        if trimmed.starts_with('[') {
            if in_section {
                section_end = i;
                break;
            }
            in_section = trimmed == header;
            continue;
        }
        if !in_section || trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some((name, _)) = trimmed.split_once('=') {
            if name.trim() == key {
                lines[i] = format!("{}={}", key, value);
                replaced = true;
            }
        }
    }

    if in_section {
        if !replaced {
            lines.insert(section_end, format!("{}={}", key, value));
        }
    } else {
        if let Some(last) = lines.last() {
            if !last.trim().is_empty() {
                lines.push(String::new());
            }
        }
        lines.push(header);
        lines.push(format!("{}={}", key, value));
    }

    write_file(path, &format!("{}\n", lines.join("\n")))
}

// ---------------------------------------------------------- associations

/// The file of batik with the default application of a kind of file.
fn associations_path() -> PathBuf {
    xdg_config_home().join("batik").join("associations.list")
}

/// The file of the desktop with the default application of a kind of file.
fn mimeapps_path() -> PathBuf {
    xdg_config_home().join("mimeapps.list")
}

/// The files of the mime information of the session. They hold the default
/// of the desktop for every kind of file.
fn mimeinfo_cache_files() -> Vec<PathBuf> {
    let mut files = Vec::new();
    let mut push = |dir: PathBuf| files.push(dir.join("applications").join("mimeinfo.cache"));
    push(xdg_data_home());
    let data_dirs = env::var("XDG_DATA_DIRS").unwrap_or_default();
    if data_dirs.trim().is_empty() {
        push(PathBuf::from("/usr/local/share"));
        push(PathBuf::from("/usr/share"));
    } else {
        for dir in data_dirs.split(':') {
            if !dir.is_empty() {
                push(PathBuf::from(dir));
            }
        }
    }
    files
}

/// The application of the desktop that opens this kind of file, None when
/// the desktop does not name one. The file of the mime information holds
/// the applications of a kind of file in one line, the first one is the
/// default of the desktop.
fn default_from_cache_file(file: &Path, mime: &str) -> Option<String> {
    let map = read_ini(file, "MIME Cache");
    let value = map.get(mime)?;
    let first = value.split(';').next().unwrap_or("").trim();
    if first.is_empty() {
        return None;
    }
    Some(first.to_string())
}

/// The application of the desktop that opens this kind of file, None when
/// the desktop does not name one.
fn default_from_cache(mime: &str) -> Option<String> {
    if mime.is_empty() {
        return None;
    }
    for file in mimeinfo_cache_files() {
        if let Some(id) = default_from_cache_file(&file, mime) {
            return Some(id);
        }
    }
    None
}

/// The application that opens this kind of file, None when the user did not
/// pick one.
pub fn default_app_for(ext: &str, mime: Option<&str>) -> Option<String> {
    if !ext.is_empty() {
        let map = read_ini(&associations_path(), "Default Applications");
        if let Some(id) = map.get(ext) {
            if !id.is_empty() {
                return Some(id.clone());
            }
        }
    }
    if let Some(mime) = mime {
        let map = read_ini(&mimeapps_path(), "Default Applications");
        if let Some(value) = map.get(mime) {
            let first = value.split(';').next().unwrap_or("").trim();
            if !first.is_empty() {
                return Some(first.to_string());
            }
        }
        // The default of the desktop is used when the user did not pick one.
        // Without it a file of a kind that was never set would open with a
        // program of the list of the chooser, and not with the program the
        // other programs of the session use.
        if let Some(id) = default_from_cache(mime) {
            return Some(id);
        }
    }
    None
}

/// The whole entry of the application that opens this file, so that its
/// command and its icon (for the `%i` code) are both known. None when the
/// user did not set a default for its kind.
pub fn default_entry_for(path: &Path) -> Option<AppEntry> {
    let ext = extension_of(&path.to_string_lossy());
    if ext.is_empty() {
        return None;
    }
    let mime = mime_type_for(&ext);
    let id = default_app_for(&ext, mime.as_deref())?;
    find_app_by_id(&id)
}

// ------------------------------------------------------------- the command

/// Split the command line of a desktop entry into the words of a command.
/// The quotes only group the words, they are not part of them. The field
/// codes are replaced by the paths, when the line has none the paths are
/// added at the end. `%i` stands for `--icon <icon>`, as the desktop
/// entry specification says.
pub fn split_exec_full(
    template: &str,
    paths: &[String],
    icon: &str,
) -> Result<Vec<String>, String> {
    let mut argv: Vec<String> = Vec::new();
    let mut cur = String::new();
    // A word has begun once anything that belongs to it was seen, even
    // an empty pair of quotes: "" is a word of nothing.
    let mut started = false;
    let mut chars = template.chars().peekable();
    let mut in_sq = false;
    let mut in_dq = false;
    let mut used_field = false;
    // Paths that a %F/%U embedded in a word could not hold: with
    // several paths only the first can stand inside the word, the
    // rest are put in as words of their own at the end.
    let mut extra_paths: Vec<String> = Vec::new();

    while let Some(c) = chars.next() {
        match c {
            '\'' if !in_dq => {
                in_sq = !in_sq;
                started = true;
            }
            '"' if !in_sq => {
                in_dq = !in_dq;
                started = true;
            }
            '\\' if !in_sq => {
                if let Some(next) = chars.next() {
                    started = true;
                    cur.push(next);
                }
            }
            ' ' | '\t' if !in_sq && !in_dq => {
                if started {
                    argv.push(std::mem::take(&mut cur));
                    started = false;
                }
            }
            // A field code is replaced inside double quotes as well:
            // the quotes only group the words.
            '%' if !in_sq => {
                // Two percent signs are one percent sign.
                if chars.peek() == Some(&'%') {
                    chars.next();
                    started = true;
                    cur.push('%');
                    continue;
                }
                // A field code stands for the files, it is put into the word
                // it stands in, the way the desktop does it.
                let code = chars
                    .next()
                    .ok_or_else(|| "the command ends with a %".to_string())?;
                match code {
                    'f' | 'u' => {
                        used_field = true;
                        if let Some(path) = paths.first() {
                            if !started && cur.is_empty() {
                                argv.push(path.clone());
                            } else {
                                started = true;
                                cur.push_str(path);
                            }
                        }
                    }
                    'F' | 'U' => {
                        used_field = true;
                        if !started && cur.is_empty() {
                            // The code has a word of its own: every
                            // path is a word of its own.
                            for path in paths {
                                argv.push(path.clone());
                            }
                        } else {
                            // The code stands inside a word, like
                            // --files=%F: only the first path goes
                            // into the word. Joining the others in
                            // with spaces would make one argument
                            // out of several files, which is wrong;
                            // they go in as words of their own.
                            started = true;
                            if let Some(first) = paths.first() {
                                cur.push_str(first);
                            }
                            extra_paths.extend(paths.iter().skip(1).cloned());
                        }
                    }
                    // %i is the icon of the entry: "--icon <icon>".
                    // When it stands alone it is two words of its own;
                    // inside a word only the icon name goes there.
                    'i' => {
                        if !icon.is_empty() {
                            if !started && cur.is_empty() {
                                argv.push("--icon".to_string());
                                argv.push(icon.to_string());
                            } else {
                                started = true;
                                cur.push_str(icon);
                            }
                        }
                    }
                    // The other codes stand for the name or the
                    // folder of the file, they are not paths and are
                    // left out.
                    'd' | 'D' | 'n' | 'N' | 'c' | 'k' | 'v' | 'm' => {}
                    _ => {}
                }
            }
            _ => {
                started = true;
                cur.push(c);
            }
        }
    }
    if started {
        argv.push(cur);
    }
    if argv.is_empty() {
        return Err("the command is empty".into());
    }
    if !used_field {
        // The entry does not ask for the file, it is passed anyway.
        for path in paths {
            argv.push(path.clone());
        }
    }
    // The paths a %F/%U inside a word could not hold go in at the
    // end, as words of their own.
    argv.append(&mut extra_paths);
    Ok(argv)
}

/// Run the command of a desktop entry with the paths.
pub fn run_exec(template: &str, paths: &[String]) -> Result<(), String> {
    run_exec_with_icon(template, paths, "")
}

/// Run the command of a desktop entry with the paths, expanding `%i`
/// with the icon of the entry.
pub fn run_exec_with_icon(
    template: &str,
    paths: &[String],
    icon: &str,
) -> Result<(), String> {
    let mut argv = split_exec_full(template, paths, icon)?;
    let program = argv.remove(0);
    let mut command = Command::new(program.as_str());
    for argument in argv {
        command.arg(argument);
    }
    command
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .stdin(Stdio::null())
        .spawn()
        .map(|_| ())
        .map_err(|e| format!("{}: {}", program, e))
}

// -------------------------------------------------------------- the command

/// The list of the applications of the session. When a path is given, the
/// applications that can open it come first and the default of its kind is
/// named.
/// The applications that can open a kind of file. The names are in order, so
/// that the same program is always the first one that is offered.
pub fn apps_for_mime(mime: &str) -> Vec<AppEntry> {
    let mut apps = collect_apps();
    apps.retain(|app| app_matches_mime(app, mime));
    apps.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    apps
}

pub fn cmd_apps(path: Option<&str>) -> Result<String, String> {
    let mut apps = collect_apps();
    let (ext, mime) = match path {
        Some(path) => {
            let ext = extension_of(path);
            let mime = mime_type_for(&ext);
            (ext, mime)
        }
        None => (String::new(), None),
    };

    if let Some(mime) = &mime {
        apps.sort_by(|a, b| {
            let first = app_matches_mime(b, mime) as i32;
            let second = app_matches_mime(a, mime) as i32;
            first
                .cmp(&second)
                .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
        });
    }

    let default = default_app_for(&ext, mime.as_deref()).unwrap_or_default();
    let items: Vec<String> = apps
        .iter()
        .map(|app| {
            format!(
                "{{\"id\":{},\"name\":{},\"exec\":{},\"icon\":{},\"match\":{}}}",
                jstr(&app.id),
                jstr(&app.name),
                jstr(&app.exec),
                jstr(&app.icon),
                jbool(app_matches_mime(app, mime.as_deref().unwrap_or("")))
            )
        })
        .collect();

    Ok(format!(
        "{{\"ok\":true,\"mime\":{},\"default\":{},\"apps\":[{}]}}",
        match &mime {
            Some(mime) => jstr(mime),
            None => "null".into(),
        },
        jstr(&default),
        items.join(",")
    ))
}

/// Make an application the default of the kind of the given file.
pub fn cmd_setdefault(id: &str, paths: &[String]) -> Result<String, String> {
    let id = id.trim();
    if id.is_empty() || id.contains('/') || id.contains("..") || !id.ends_with(".desktop") {
        return Err("the name of the application is not valid".into());
    }
    let path = paths
        .first()
        .ok_or_else(|| "setdefault requires a path".to_string())?;
    let ext = extension_of(path);
    if ext.is_empty() {
        return Err("the file has no extension, no default can be set for it".into());
    }
    if find_app_by_id(id).is_none() {
        return Err(format!("{} is not installed", id));
    }
    let mime = mime_type_for(&ext);

    // The file of batik, it is read when batik opens a file.
    write_ini_entry(&associations_path(), "Default Applications", &ext, id)?;
    if let Some(mime) = &mime {
        // The file of the desktop, the other programs of the session open
        // the files with the same application.
        write_ini_entry(&mimeapps_path(), "Default Applications", mime, id)?;
    }

    Ok(format!(
        "{{\"ok\":true,\"id\":{},\"mime\":{}}}",
        jstr(id),
        match &mime {
            Some(mime) => jstr(mime),
            None => "null".into(),
        }
    ))
}

/// Make an application the default for each of the given mime types.
pub fn cmd_setdefault_mimes(args: &[String]) -> Result<String, String> {
    let (id, mimes) = args
        .split_first()
        .ok_or_else(|| "setdefault-mimes requires an application and mime types".to_string())?;
    let id = id.trim();
    if id.is_empty() || id.contains('/') || id.contains("..") || !id.ends_with(".desktop") {
        return Err("the name of the application is not valid".into());
    }
    if mimes.is_empty() {
        return Err("setdefault-mimes requires at least one mime type".into());
    }
    for mime in mimes {
        let mime = mime.trim();
        let ok = !mime.is_empty()
            && mime.contains('/')
            && mime
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || "-.+_/".contains(c));
        if !ok {
            return Err(format!("{} is not a mime type", mime));
        }
    }
    if find_app_by_id(id).is_none() {
        return Err(format!("{} is not installed", id));
    }
    for mime in mimes {
        write_ini_entry(&mimeapps_path(), "Default Applications", mime.trim(), id)?;
    }
    Ok(format!(
        "{{\"ok\":true,\"id\":{},\"mimes\":{}}}",
        jstr(id),
        mimes.len()
    ))
}

#[cfg(test)]
mod tests {
    use super::split_exec_full;
    use super::default_from_cache_file;
    use std::fs;

    fn split(template: &str) -> Vec<String> {
        let paths = vec!["/tmp/a b.txt".to_string()];
        split_exec_full(template, &paths, "").unwrap()
    }

    #[test]
    fn the_default_of_the_desktop_is_taken_from_the_mime_cache() {
        let dir = std::env::temp_dir().join("batik-mime-cache-test");
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("mimeinfo.cache");
        fs::write(
            &file,
            "[MIME Cache]\ntext/plain=code.desktop;gedit.desktop;\nvideo/mp4=player.desktop;\n",
        )
        .unwrap();
        assert_eq!(
            default_from_cache_file(&file, "video/mp4"),
            Some("player.desktop".to_string())
        );
        assert_eq!(
            default_from_cache_file(&file, "text/plain"),
            Some("code.desktop".to_string())
        );
        assert_eq!(default_from_cache_file(&file, "image/png"), None);
        let _ = fs::remove_file(&file);
    }

    #[test]
    fn the_quotes_only_group_the_words() {
        assert_eq!(
            split("app --title=\"My File\""),
            vec!["app", "--title=My File", "/tmp/a b.txt"]
        );
        assert_eq!(split("app 'one two'"), vec!["app", "one two", "/tmp/a b.txt"]);
    }

    #[test]
    fn the_field_code_becomes_the_path() {
        assert_eq!(split("app %f"), vec!["app", "/tmp/a b.txt"]);
        assert_eq!(split("app %F"), vec!["app", "/tmp/a b.txt"]);
        assert_eq!(split("app --file=%u"), vec!["app", "--file=/tmp/a b.txt"]);
    }

    #[test]
    fn a_command_without_a_field_code_gets_the_path() {
        assert_eq!(split("app"), vec!["app", "/tmp/a b.txt"]);
    }

    #[test]
    fn the_percent_sign_is_kept() {
        assert_eq!(split("app 100%% %f"), vec!["app", "100%", "/tmp/a b.txt"]);
    }

    #[test]
    fn many_files_in_one_word_stay_separate_arguments() {
        // A field code inside a word may only carry the first file; the
        // rest follow as arguments of their own, never joined with spaces.
        let paths = vec!["/tmp/a.txt".to_string(), "/tmp/b.txt".to_string()];
        assert_eq!(
            split_exec_full("app --file=%F", &paths, "").unwrap(),
            vec!["app", "--file=/tmp/a.txt", "/tmp/b.txt"]
        );
        assert_eq!(
            split_exec_full("app %F", &paths, "").unwrap(),
            vec!["app", "/tmp/a.txt", "/tmp/b.txt"]
        );
    }

    #[test]
    fn the_icon_code_becomes_the_flag() {
        let paths = vec!["/tmp/a.txt".to_string()];
        assert_eq!(
            split_exec_full("app %i %f", &paths, "myicon").unwrap(),
            vec!["app", "--icon", "myicon", "/tmp/a.txt"]
        );
        // Without an icon the code leaves no argument behind.
        assert_eq!(
            split_exec_full("app %i %f", &paths, "").unwrap(),
            vec!["app", "/tmp/a.txt"]
        );
    }

    #[test]
    fn an_empty_command_is_refused() {
        let paths = vec!["/tmp/a".to_string()];
        assert!(split_exec_full("   ", &paths, "").is_err());
    }
}
