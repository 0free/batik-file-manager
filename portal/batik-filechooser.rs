//! Batik's xdg-desktop-portal FileChooser backend.
//!
//! Implements org.freedesktop.impl.portal.FileChooser (OpenFile, SaveFile
//! and SaveFiles) so that applications asking the portal for a file dialog
//! — web browsers saving a download, for example — get a Batik dialog.
//!
//! The dialog itself is drawn by Quickshell (ChooserWindow.qml next to
//! this file, in Batik's own look): this program only answers the D-Bus
//! call and opens that window with the ask in its environment. The
//! window's answer comes back on its stdout.
//!
//! In the save dialog the file name is two boxes, a name box and an
//! extension box, so each can be edited on its own. The extension box
//! starts with the extension of the suggested name.
//!
//! Run directly, this program only serves the session bus; it is normally
//! started by D-Bus activation (see the .service file next to it).
//!
//! Testing hook: with BATIK_PORTAL_AUTO set in the environment the dialog
//! is skipped and a fixed answer is given ("cancel", "save:/path/file" or
//! "open:/path/file"). Nothing in a normal session sets this.

use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::io::Read;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use zvariant::{Str, Value};

const BUS_NAME: &str = "org.freedesktop.impl.portal.desktop.batik";
const OBJECT_PATH: &str = "/org/freedesktop/portal/desktop";

type Options<'a> = HashMap<String, Value<'a>>;
type Answer<'a> = (u32, HashMap<String, Value<'a>>);

// The folder that holds ChooserWindow.qml: this binary stands in the
// portal folder (or in the build output below it), so the folder is
// found by walking up from the program itself.
fn portal_dir() -> PathBuf {
    let exe = env::current_exe().unwrap_or_default();
    let mut dir = exe.parent().map(|p| p.to_path_buf());
    while let Some(d) = dir {
        if d.join("ChooserWindow.qml").is_file() {
            return d;
        }
        let nested = d.join("portal");
        if nested.join("ChooserWindow.qml").is_file() {
            return nested;
        }
        dir = d.parent().map(|p| p.to_path_buf());
    }
    exe.parent()
        .map(|p| p.to_path_buf())
        .unwrap_or_else(|| PathBuf::from("."))
}

fn repo_dir() -> PathBuf {
    let portal = portal_dir();
    match portal.parent() {
        Some(parent) => parent.to_path_buf(),
        None => portal,
    }
}

// A portal option path: a byte array, or a string. Byte arrays are
// NUL-terminated on the wire, so trailing NULs are trimmed: keeping
// one made every caller folder look like it was not a folder.
fn as_path(value: Option<&Value>) -> Option<String> {
    let text = match value {
        Some(Value::Str(s)) => s.as_str().to_string(),
        Some(Value::Array(a)) => {
            let bytes: Vec<u8> = a
                .inner()
                .iter()
                .filter_map(|v| match v {
                    Value::U8(b) => Some(*b),
                    _ => None,
                })
                .collect();
            if bytes.len() != a.inner().len() {
                return None;
            }
            String::from_utf8(bytes).ok()?
        }
        Some(Value::Value(inner)) => return as_path(Some(inner)),
        _ => return None,
    };
    // A path is bytes on the wire and ends with NUL padding. A NUL inside
    // is not padding: it would silently cut the path short, so refuse it.
    let trimmed = text.trim_end_matches('\0');
    if trimmed.contains('\0') {
        return None;
    }
    Some(trimmed.to_string())
}

// One path segment, percent-encoded for a file URI.
fn percent_encode_segment(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for b in text.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{:02X}", b)),
        }
    }
    out
}

fn as_bool(value: Option<&Value>) -> bool {
    matches!(value, Some(Value::Bool(true)))
}

fn as_index(value: Option<&Value>) -> usize {
    match value {
        Some(Value::U32(n)) => *n as usize,
        Some(Value::I32(n)) if *n > 0 => *n as usize,
        Some(Value::U64(n)) => *n as usize,
        Some(Value::I64(n)) if *n > 0 => *n as usize,
        _ => 0,
    }
}

fn state_dir() -> PathBuf {
    env::var_os("XDG_STATE_HOME")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/"))
                .join(".local")
                .join("state")
        })
        .join("batik")
}

// Where the folder last used in a dialog is remembered.
fn last_folder_file() -> PathBuf {
    state_dir().join("portal-last-folder")
}

// Where the view and the sort last used in a dialog are remembered:
// three short lines, view, sort column, direction ("1" backwards).
fn last_viewsort_file() -> PathBuf {
    state_dir().join("portal-last-viewsort")
}

fn valid_view(view: &str) -> bool {
    matches!(view, "list" | "grid" | "details")
}

fn valid_sort_key(key: &str) -> bool {
    matches!(key, "name" | "size" | "type" | "mtime")
}

fn parse_last_viewsort(text: &str) -> Option<(String, String, bool)> {
    let mut lines = text.lines();
    let view = lines.next()?.trim().to_string();
    let key = lines.next()?.trim().to_string();
    let desc = lines.next()?.trim().to_string();
    if !valid_view(&view) || !valid_sort_key(&key) {
        return None;
    }
    match desc.as_str() {
        "1" => Some((view, key, true)),
        "0" => Some((view, key, false)),
        _ => None,
    }
}

fn read_last_viewsort() -> Option<(String, String, bool)> {
    // Capped read, as with the remembered folder above.
    let mut file = fs::File::open(last_viewsort_file()).ok()?;
    let mut buf = [0u8; 4096];
    let n = file.read(&mut buf).ok()?;
    parse_last_viewsort(&String::from_utf8_lossy(&buf[..n]))
}

fn remember_viewsort(view: Option<String>, key: Option<String>, desc: Option<bool>) {
    let (view, key, desc) = match (view, key, desc) {
        (Some(v), Some(k), Some(d)) if valid_view(&v) && valid_sort_key(&k) => (v, k, d),
        _ => return,
    };
    let _ = write_private_file(
        &last_viewsort_file(),
        &format!("{}\n{}\n{}\n", view, key, if desc { 1 } else { 0 }),
    );
}

fn read_last_folder() -> Option<String> {
    // Capped read: the file is one short line we wrote ourselves, but a
    // planted huge file must not be slurped whole into memory.
    let mut file = fs::File::open(last_folder_file()).ok()?;
    let mut buf = [0u8; 4096];
    let n = file.read(&mut buf).ok()?;
    let saved = String::from_utf8_lossy(&buf[..n]);
    // Only the newline we wrote is taken off: a folder name may begin or
    // end with spaces.
    let saved = saved.trim_end_matches('\n');
    if !saved.is_empty() && !saved.contains('\n') && Path::new(saved).is_dir() {
        Some(saved.to_string())
    } else {
        None
    }
}

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

// Private atomic write beside the target: a planted link at the
// target is replaced by the rename, never followed; the temporary
// file itself is made fresh with create_new and 0600, so a planted
// name or link there fails the write instead of being followed.
fn write_private_file(target: &Path, text: &str) -> std::io::Result<()> {
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent)?;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    let mut last_err = None;
    for _ in 0..16 {
        let n = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let tmp = target.with_extension(format!("tmp{}-{}", std::process::id(), n));
        let mut file = match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp)
        {
            Ok(f) => f,
            Err(e) => {
                last_err = Some(e);
                continue;
            }
        };
        use std::io::Write as _;
        let written = (|| -> std::io::Result<()> {
            file.write_all(text.as_bytes())?;
            file.sync_all().ok();
            fs::rename(&tmp, target)
        })();
        if written.is_ok() {
            return Ok(());
        }
        let _ = fs::remove_file(&tmp);
        return written;
    }
    Err(last_err.unwrap_or_else(|| std::io::Error::new(std::io::ErrorKind::AlreadyExists, "no free temporary file")))
}

// A small file read with a cap, for settings and remembered state.
fn read_capped(path: &Path, limit: usize) -> Option<String> {
    let file = fs::File::open(path).ok()?;
    let mut buf = Vec::new();
    file.take(limit as u64).read_to_end(&mut buf).ok()?;
    Some(String::from_utf8_lossy(&buf).into_owned())
}

fn remember_folder(folder: Option<String>) {
    let folder = match folder {
        Some(f) if Path::new(&f).is_dir() => f,
        _ => return,
    };
    let _ = write_private_file(&last_folder_file(), &format!("{}\n", folder));
}

/// A value handed to the dialog in its environment. Nothing past the
/// first NUL may go in: `Command::env` panics on an interior NUL, and a
/// caller-supplied path (current_folder is a byte array on the wire,
/// only trailing NULs trimmed in as_path) could carry one — that panic
/// would take the whole backend down for every later caller.
fn env_safe(value: &str) -> String {
    match value.find('\0') {
        Some(at) => value[..at].to_string(),
        None => value.to_string(),
    }
}

// The user's Batik settings, as far as the dialog follows them. The
// main window reads the same file through lib/Config.qml; the dialog
// stands on its own, so the few values it uses are picked out here
// and handed over in the environment (BATIK_CHOOSER_UI, one JSON
// object). Anything missing or unreadable falls back to the defaults
// the portal has always used.
fn settings_path() -> PathBuf {
    let cfg = env::var_os("XDG_CONFIG_HOME")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/"))
                .join(".config")
        });
    cfg.join("batik").join("settings.json")
}

fn ui_settings_from(text: &str) -> serde_json::Value {
    let parsed: serde_json::Value = serde_json::from_str(text).unwrap_or(serde_json::Value::Null);
    // The file keeps the settings under "settings"; a bare object of
    // settings is taken as it is.
    let root = parsed
        .get("settings")
        .filter(|s| s.is_object())
        .unwrap_or(&parsed);
    let get = |key: &str| root.get(key);
    let text_of = |key: &str, fallback: &str| -> String {
        get(key)
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
            .unwrap_or_else(|| fallback.to_string())
    };
    let int_of = |key: &str, fallback: i64| -> i64 {
        get(key)
            .and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64)))
            .unwrap_or(fallback)
    };
    let bool_of = |key: &str, fallback: bool| -> bool {
        get(key).and_then(|v| v.as_bool()).unwrap_or(fallback)
    };
    serde_json::json!({
        "theme": text_of("theme", "dark"),
        "accentName": text_of("accentName", "blue"),
        "fontSize": int_of("fontSize", 16),
        "radius": int_of("radius", 0),
        "iconTheme": text_of("iconTheme", "batik"),
        "defaultViewMode": text_of("defaultViewMode", "details"),
        "defaultSortKey": text_of("defaultSortKey", "mtime"),
        "defaultSortOrder": text_of("defaultSortOrder", "asc"),
        "showHidden": bool_of("showHidden", false),
        "foldersFirst": bool_of("foldersFirst", true),
        "rowHeight": int_of("rowHeight", 32),
    })
}

fn settings_text_from(primary: Option<String>, backup: Option<String>) -> String {
    let valid = |text: &str| serde_json::from_str::<serde_json::Value>(text).is_ok();
    if let Some(text) = primary {
        if valid(&text) {
            return text;
        }
    }
    match backup {
        Some(text) if valid(&text) => text,
        _ => String::new(),
    }
}

fn ui_settings() -> String {
    let path = settings_path();
    let bak = path.with_extension("json.bak");
    let text = settings_text_from(
        read_capped(&path, 1 << 20),
        read_capped(&bak, 1 << 20),
    );
    let mut value = ui_settings_from(&text);
    // The view and the sort the last dialog was left with ride along in
    // the same object; the dialog falls back to details, oldest first
    // when there are none.
    if let Some((view, key, desc)) = read_last_viewsort() {
        if let Some(obj) = value.as_object_mut() {
            obj.insert("lastView".to_string(), serde_json::Value::String(view));
            obj.insert("lastSortKey".to_string(), serde_json::Value::String(key));
            obj.insert("lastSortDesc".to_string(), serde_json::Value::Bool(desc));
        }
    }
    value.to_string()
}

fn uri_for(path: &str) -> String {
    let absolute: PathBuf = if Path::new(path).is_absolute() {
        PathBuf::from(path)
    } else {
        env::current_dir()
            .unwrap_or_else(|_| PathBuf::from("/"))
            .join(path)
    };
    let mut uri = String::from("file://");
    let text = absolute.to_string_lossy();
    for b in text.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'/' | b'-' | b'.' | b'_' | b'~' => {
                uri.push(b as char)
            }
            _ => uri.push_str(&format!("%{:02X}", b)),
        }
    }
    uri
}

fn auto_answer() -> Option<Answer<'static>> {
    let spec = env::var("BATIK_PORTAL_AUTO").unwrap_or_default();
    if spec.is_empty() {
        return None;
    }
    if spec == "cancel" {
        return Some((1, HashMap::new()));
    }
    let (kind, path) = spec.split_once(':')?;
    if (kind == "save" || kind == "open") && !path.is_empty() {
        let mut result: HashMap<String, Value> = HashMap::new();
        result.insert(
            "uris".to_string(),
            Value::Array(zvariant::Array::from(vec![uri_for(path)])),
        );
        return Some((0, result));
    }
    None
}

// A path the caller sent for the dialog to start at: absolute, with no
// NUL and no "."/".." pieces, so the dialog never has to guess.
fn clean_abs_path(value: Option<String>) -> Option<String> {
    let text = value?;
    if !text.starts_with('/') || text.contains('\0') {
        return None;
    }
    let path = Path::new(&text);
    let mut parts = Vec::new();
    for component in path.components() {
        match component {
            std::path::Component::RootDir => {}
            std::path::Component::Normal(piece) => parts.push(piece.to_string_lossy().into_owned()),
            _ => return None,
        }
    }
    Some(if parts.is_empty() {
        "/".to_string()
    } else {
        format!("/{}", parts.join("/"))
    })
}

static TOKEN_COUNTER: AtomicU64 = AtomicU64::new(0);

// A fresh token per dialog: the answer line must carry it, so words the
// caller's paths echo into the log cannot be taken for an answer.
fn dialog_token() -> String {
    let n = TOKEN_COUNTER.fetch_add(1, Ordering::Relaxed);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0);
    format!("{:x}-{:x}-{:x}", std::process::id(), n, nanos)
}

fn is_executable(path: &Path) -> bool {
    fs::metadata(path)
        .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        .unwrap_or(false)
}

fn quickshell_binary() -> Option<PathBuf> {
    // The quickshell to draw the dialog with: the system's own when
    // there is one, else the copy vendored with Batik.
    if let Some(paths) = env::var_os("PATH") {
        for dir in env::split_paths(&paths) {
            let candidate = dir.join("quickshell");
            if is_executable(&candidate) {
                return Some(candidate);
            }
        }
    }
    let vendored = repo_dir()
        .join(".vendor")
        .join("root")
        .join("usr")
        .join("bin")
        .join("quickshell");
    if is_executable(&vendored) {
        Some(vendored)
    } else {
        None
    }
}

fn prefixed_path_env(var: &str, extra: &Path) -> std::ffi::OsString {
    let mut paths = vec![extra.to_path_buf()];
    if let Some(old) = env::var_os(var) {
        if !old.is_empty() {
            paths.extend(env::split_paths(&old));
        }
    }
    env::join_paths(paths).unwrap_or_else(|_| extra.as_os_str().to_os_string())
}

// A MIME type turned into the globs that match its usual endings.
fn mime_globs(mime: &str) -> Vec<String> {
    let known: &[(&str, &[&str])] = &[
        ("image/jpeg", &["*.jpg", "*.jpeg"]),
        ("image/png", &["*.png"]),
        ("image/gif", &["*.gif"]),
        ("image/svg+xml", &["*.svg"]),
        ("image/webp", &["*.webp"]),
        ("image/bmp", &["*.bmp"]),
        ("image/x-icon", &["*.ico"]),
        ("text/plain", &["*.txt", "*.text"]),
        ("text/html", &["*.html", "*.htm"]),
        ("text/css", &["*.css"]),
        ("text/csv", &["*.csv"]),
        ("application/pdf", &["*.pdf"]),
        ("application/zip", &["*.zip"]),
        ("application/json", &["*.json"]),
        ("audio/mpeg", &["*.mp3"]),
        ("audio/ogg", &["*.ogg", "*.oga"]),
        ("audio/wav", &["*.wav"]),
        ("video/mp4", &["*.mp4"]),
        ("video/webm", &["*.webm"]),
        ("video/x-matroska", &["*.mkv"]),
        ("application/vnd.oasis.opendocument.text", &["*.odt"]),
        ("application/vnd.oasis.opendocument.spreadsheet", &["*.ods"]),
        ("application/vnd.oasis.opendocument.presentation", &["*.odp"]),
        ("application/msword", &["*.doc"]),
        ("application/vnd.ms-excel", &["*.xls"]),
        ("application/vnd.ms-powerpoint", &["*.ppt"]),
        ("application/vnd.openxmlformats-officedocument.wordprocessingml.document", &["*.docx"]),
        ("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", &["*.xlsx"]),
        ("application/vnd.openxmlformats-officedocument.presentationml.presentation", &["*.pptx"]),
        ("application/rtf", &["*.rtf"]),
        ("application/epub+zip", &["*.epub"]),
        ("application/x-tar", &["*.tar"]),
        ("application/gzip", &["*.gz", "*.tgz"]),
        ("application/x-7z-compressed", &["*.7z"]),
        ("application/vnd.rar", &["*.rar"]),
    ];
    if let Some((_, globs)) = known.iter().find(|(m, _)| *m == mime) {
        return globs.iter().map(|g| g.to_string()).collect();
    }
    // Otherwise the subtype itself is usually the ending ("ogg" in
    // "application/ogg"); a structured suffix ("svg+xml") names it too.
    let subtype = mime.rsplit('/').next().unwrap_or("");
    let ending = subtype.rsplit('+').next().unwrap_or(subtype);
    for candidate in [ending, ending.rsplit('.').next().unwrap_or(ending)] {
        if !candidate.is_empty()
            && candidate.len() <= 12
            && candidate.bytes().all(|b| b.is_ascii_alphanumeric())
        {
            return vec![format!("*.{}", candidate.to_lowercase())];
        }
    }
    Vec::new()
}

// The glob patterns of one filter, a (description, [patterns]) struct
// whose patterns are (type, text) pairs: 0 is a glob, 1 a MIME type.
fn filter_patterns(filter: &Value) -> Vec<String> {
    let fields = match filter {
        Value::Structure(s) => s.fields(),
        Value::Value(inner) => return filter_patterns(inner),
        _ => return Vec::new(),
    };
    let patterns = match fields.get(1) {
        Some(Value::Array(a)) => a,
        _ => return Vec::new(),
    };
    let mut out = Vec::new();
    let mut push = |text: String| {
        if out.len() < 64 && !text.is_empty() && text.len() <= 256 {
            out.push(text);
        }
    };
    for pattern in patterns.inner() {
        match pattern {
            Value::Str(s) => push(s.as_str().to_string()),
            Value::Structure(p) => {
                let kind = match p.fields().first() {
                    Some(Value::U32(n)) => *n,
                    _ => 0,
                };
                let text = match p.fields().get(1) {
                    Some(Value::Str(s)) => s.as_str().to_string(),
                    _ => continue,
                };
                if kind == 0 {
                    push(text);
                } else {
                    for glob in mime_globs(&text) {
                        push(glob);
                    }
                }
            }
            _ => {}
        }
    }
    out
}

fn current_filter_patterns(options: &Options) -> Vec<String> {
    // The filter the caller asked to start with. On the wire
    // `current_filter` is the filter struct itself, picked out of
    // `filters`; some callers may still send its index instead.
    if let Some(current) = options.get("current_filter") {
        if matches!(current, Value::Structure(_) | Value::Value(_)) {
            let patterns = filter_patterns(current);
            if !patterns.is_empty() {
                return patterns;
            }
        }
    }
    let filters = match options.get("filters") {
        Some(Value::Array(a)) if !a.is_empty() => a,
        _ => return Vec::new(),
    };
    let index = as_index(options.get("current_filter"));
    let chosen = &filters.inner()[index.min(filters.inner().len() - 1)];
    filter_patterns(chosen)
}

fn strip_ansi(line: &str) -> String {
    let mut clean = String::with_capacity(line.len());
    let mut chars = line.chars();
    while let Some(c) = chars.next() {
        if c == '\x1b' {
            // Skip to the end of the escape sequence (the final letter).
            for n in chars.by_ref() {
                if n.is_ascii_alphabetic() {
                    break;
                }
            }
        } else {
            clean.push(c);
        }
    }
    clean
}

// How much of the dialog's output is kept. The answer is one short
// line; past this the pipe is still drained (so the dialog cannot stall
// on a full pipe) but the words are thrown away.
const KEPT_OUTPUT: usize = 1 << 20;

// Drain one of the dialog's pipes on its own thread and hand the
// words over when the pipe ends.
fn drain_pipe<R: Read + Send + 'static>(pipe: Option<R>, tx: mpsc::Sender<Vec<u8>>) {
    std::thread::spawn(move || {
        if let Some(mut pipe) = pipe {
            let mut bytes: Vec<u8> = Vec::new();
            let mut chunk = [0u8; 8192];
            loop {
                match pipe.read(&mut chunk) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        // Keep the tail, not the head: the answer is
                        // printed last, after any noise a dialog made.
                        bytes.extend_from_slice(&chunk[..n]);
                        if bytes.len() > KEPT_OUTPUT {
                            let cut = bytes.len() - KEPT_OUTPUT;
                            bytes.drain(..cut);
                        }
                    }
                }
            }
            let _ = tx.send(bytes);
        }
    });
}

// Only one dialog at a time: two D-Bus calls asking at once would open
// two windows and the answer of one could satisfy the other. The lock is
// held for the whole of the dialog, from here to the end of run_chooser.
static CHOOSER_LOCK: Mutex<()> = Mutex::new(());

fn run_chooser(mode: &str, title: &str, options: &Options) -> Answer<'static> {
    if let Some(answer) = auto_answer() {
        return answer;
    }
    let _dialog_guard = CHOOSER_LOCK.lock().unwrap_or_else(|e| e.into_inner());

    // An app asking to *pick a folder* calls OpenFile with the
    // "directory" option set; that needs its own dialog mode, or the
    // app gets a file picker it cannot finish with a folder.
    let mode: &str = if mode == "open" && as_bool(options.get("directory")) {
        "directory"
    } else {
        mode
    };

    // NB only current_folder is a path. "directory" above is a
    // boolean option, not a place.
    let current_file = clean_abs_path(as_path(options.get("current_file")));
    let mut start = clean_abs_path(as_path(options.get("current_folder")));
    if start
        .as_ref()
        .map(|s| !Path::new(s).is_dir())
        .unwrap_or(true)
    {
        // The folder of the file the caller starts with, if there is one.
        start = current_file.as_ref().and_then(|f| {
            Path::new(f)
                .parent()
                .filter(|p| p.is_dir())
                .map(|p| p.to_string_lossy().into_owned())
        });
    }
    if start
        .as_ref()
        .map(|s| !Path::new(s).is_dir())
        .unwrap_or(true)
    {
        // No usable folder from the caller: where the last dialog was,
        // else the home folder.
        start = read_last_folder().or_else(|| env::var("HOME").ok());
    }
    let start = start.unwrap_or_else(|| "/".to_string());
    let mut suggested = match options.get("current_name") {
        Some(Value::Str(s)) => s.as_str().to_string(),
        _ => String::new(),
    };
    if suggested.is_empty() {
        // The file the caller starts with names the save box too.
        if let Some(base) = current_file
            .as_ref()
            .and_then(|f| Path::new(f).file_name())
        {
            suggested = base.to_string_lossy().into_owned();
        }
    }

    let binary = match quickshell_binary() {
        Some(b) => b,
        None => return (2, HashMap::new()),
    };

    let filters = serde_json::to_string(&current_filter_patterns(options))
        .unwrap_or_else(|_| "[]".to_string());
    let multiple = mode == "open" && as_bool(options.get("multiple"));

    let qml = portal_dir().join("ChooserWindow.qml");
    let helper = repo_dir().join("bin").join("batik-helper");
    let token = dialog_token();
    let mut command = Command::new(&binary);
    command
        .arg("-p")
        .arg(&qml)
        // Its own process group, so a timeout takes any children it
        // started with it, and no inherited standard input.
        .process_group(0)
        .stdin(Stdio::null())
        // The dialog presents the batik app id, so a taskbar looks it
        // up as Batik instead of the generic Quickshell icon.
        .env(
            "QS_APP_ID",
            std::env::var("QS_APP_ID").unwrap_or_else(|_| "batik".to_string()),
        )
        .env("BATIK_CHOOSER_TOKEN", &token)
        .env("BATIK_CHOOSER_MODE", env_safe(mode))
        .env("BATIK_CHOOSER_TITLE", env_safe(title))
        .env("BATIK_CHOOSER_DIR", env_safe(&start))
        .env("BATIK_CHOOSER_NAME", env_safe(&suggested))
        .env("BATIK_CHOOSER_MULTI", if multiple { "1" } else { "0" })
        .env("BATIK_CHOOSER_FILTERS", env_safe(&filters))
        .env("BATIK_CHOOSER_UI", env_safe(&ui_settings()))
        .env("BATIK_CHOOSER_HELPER", &helper)
        .stdout(Stdio::piped())
        // Quickshell's log may ride on stderr: both streams are read.
        .stderr(Stdio::piped());
    // A vendored Quickshell needs the same library and QML paths as start.
    let vendor_root = repo_dir()
        .join(".vendor")
        .join("root")
        .join("usr");
    if binary == vendor_root.join("bin").join("quickshell") {
        command.env(
            "LD_LIBRARY_PATH",
            prefixed_path_env("LD_LIBRARY_PATH", &vendor_root.join("lib")),
        );
        command.env(
            "QML_IMPORT_PATH",
            prefixed_path_env("QML_IMPORT_PATH", &vendor_root.join("lib").join("qt6").join("qml")),
        );
    }
    let mut child = match command.spawn() {
        Ok(c) => c,
        Err(_) => return (2, HashMap::new()),
    };
    // Both streams are drained on their own threads, so neither pipe
    // can fill up and stall the dialog. The wait is bounded: when the
    // time runs out the child is killed, not left running behind.
    let (tx, rx) = mpsc::channel::<Vec<u8>>();
    drain_pipe(child.stdout.take(), tx.clone());
    drain_pipe(child.stderr.take(), tx);
    let deadline = Instant::now() + Duration::from_secs(600);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() >= deadline {
                    // Take the whole group: the dialog may have helper
                    // processes of its own holding the pipes open.
                    let pid = child.id();
                    let _ = Command::new("kill")
                        .arg("-KILL")
                        .arg(format!("-{}", pid))
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .status();
                    let _ = child.kill();
                    let _ = child.wait();
                    return (2, HashMap::new());
                }
                std::thread::sleep(Duration::from_millis(100));
            }
            Err(_) => return (2, HashMap::new()),
        }
    }
    // Both pipes end with the dialog; take both answers. A stream that
    // is slow to finish must not take the other stream's answer with it:
    // keep waiting until both have come. But the dialog has exited now,
    // so its pipes normally end at once — a grandchild holding a pipe
    // open must not keep this call (and every caller queued behind the
    // dialog lock) waiting out the full ten minutes. A short grace
    // after the exit is plenty for the last words to arrive.
    let drain_deadline = Instant::now() + Duration::from_secs(5);
    let mut combined = Vec::new();
    let mut received = 0usize;
    while received < 2 {
        let remaining = drain_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            break;
        }
        match rx.recv_timeout(remaining.min(Duration::from_secs(2))) {
            Ok(bytes) => {
                combined.extend_from_slice(&bytes);
                received += 1;
            }
            // A channel still open but silent: try again until the
            // deadline. A closed channel will never speak: stop.
            Err(mpsc::RecvTimeoutError::Timeout) => continue,
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }
    let (response, uris) = parse_answer(&combined, &token);
    if response != 0 {
        return (response, HashMap::new());
    }
    if uris.is_empty() {
        // Success with no URIs breaks the caller's contract.
        return (2, HashMap::new());
    }

    let uris = if mode == "savefiles" {
        // The dialog answered with the folder; the files to save are
        // the basenames the caller handed over.
        let mut names = Vec::new();
        let mut seen = HashSet::new();
        if let Some(Value::Array(files)) = options.get("files") {
            for item in files.inner() {
                let name = match as_path(Some(item)) {
                    Some(n) => n,
                    None => return (2, HashMap::new()),
                };
                let base = match Path::new(&name).file_name() {
                    Some(b) => b.to_string_lossy().into_owned(),
                    None => return (2, HashMap::new()),
                };
                if base.is_empty() || !seen.insert(base.clone()) {
                    // Two files of one name in one folder cannot both
                    // be saved; say no rather than give the caller the
                    // same path twice.
                    return (2, HashMap::new());
                }
                names.push(base);
            }
        }
        if names.is_empty() {
            return (2, HashMap::new());
        }
        let folder = uris[0].trim_end_matches('/');
        names
            .iter()
            .map(|n| {
                let encoded = percent_encode_segment(n);
                if folder.is_empty() || folder == "file:" {
                    format!("file:///{}", encoded)
                } else {
                    format!("{}/{}", folder, encoded)
                }
            })
            .collect()
    } else {
        uris
    };

    let mut result: HashMap<String, Value> = HashMap::new();
    result.insert(
        "uris".to_string(),
        Value::Array(zvariant::Array::from(uris)),
    );
    (0, result)
}

fn parse_answer(stdout: &[u8], token: &str) -> (u32, Vec<String>) {
    let (mut response, mut uris) = (1u32, Vec::new());
    let marker = format!("CHOOSERRESULT {} ", token);
    for line in String::from_utf8_lossy(stdout).lines() {
        // Quickshell does not print console.log() bare: the line
        // arrives coloured and prefixed ("DEBUG qml: CHOOSERRESULT
        // {...}"), so look for the marker inside the cleaned line.
        // The marker carries the token handed to this dialog only, so
        // no echoed caller path can pass for an answer.
        let clean = strip_ansi(line);
        let at = match clean.find(&marker) {
            Some(at) => at,
            None => continue,
        };
        let answer: serde_json::Value =
            match serde_json::from_str(&clean[at + marker.len()..]) {
                Ok(a) => a,
                Err(_) => continue,
            };
        response = match answer.get("response").and_then(|r| r.as_u64()) {
            Some(n) if n <= 2 => n as u32,
            _ => continue,
        };
        uris = answer
            .get("uris")
            .and_then(|u| u.as_array())
            .map(|list| {
                list.iter()
                    .filter_map(|u| u.as_str().map(|s| s.to_string()))
                    .collect()
            })
            .unwrap_or_default();
        let folder = answer
            .get("folder")
            .and_then(|f| f.as_str())
            .map(|s| s.to_string());
        remember_folder(folder);
        remember_viewsort(
            answer
                .get("view")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string()),
            answer
                .get("sortKey")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string()),
            answer.get("sortDesc").and_then(|v| v.as_bool()),
        );
    }
    (response, uris)
}

fn owned_options(options: HashMap<String, Value<'_>>) -> Options<'static> {
    options
        .into_iter()
        .map(|(k, v)| {
            let owned = v
                .try_to_owned()
                .map(Value::from)
                .unwrap_or(Value::U8(0));
            (k, owned)
        })
        .collect()
}

struct FileChooser;

#[zbus::interface(name = "org.freedesktop.impl.portal.FileChooser")]
impl FileChooser {
    fn open_file(
        &self,
        _handle: zvariant::ObjectPath<'_>,
        _app_id: Str<'_>,
        _parent: Str<'_>,
        title: Str<'_>,
        options: HashMap<String, Value<'_>>,
    ) -> Answer<'static> {
        let owned = owned_options(options);
        run_chooser("open", &title, &owned)
    }

    fn save_file(
        &self,
        _handle: zvariant::ObjectPath<'_>,
        _app_id: Str<'_>,
        _parent: Str<'_>,
        title: Str<'_>,
        options: HashMap<String, Value<'_>>,
    ) -> Answer<'static> {
        let owned = owned_options(options);
        run_chooser("save", &title, &owned)
    }

    fn save_files(
        &self,
        _handle: zvariant::ObjectPath<'_>,
        _app_id: Str<'_>,
        _parent: Str<'_>,
        title: Str<'_>,
        options: HashMap<String, Value<'_>>,
    ) -> Answer<'static> {
        let owned = owned_options(options);
        run_chooser("savefiles", &title, &owned)
    }
}

#[cfg(test)]
mod tests {
    use super::{clean_abs_path, parse_answer, parse_last_viewsort, settings_text_from, ui_settings_from};

    #[test]
    fn ui_settings_reads_the_settings_block() {
        let ui = ui_settings_from(
            r#"{"settings":{"theme":"light","accentName":"teal","fontSize":20,"radius":6,"showHidden":true}}"#,
        );
        assert_eq!(ui["theme"], "light");
        assert_eq!(ui["accentName"], "teal");
        assert_eq!(ui["fontSize"], 20);
        assert_eq!(ui["radius"], 6);
        assert_eq!(ui["showHidden"], true);
        // Untouched values keep the portal defaults.
        assert_eq!(ui["iconTheme"], "batik");
        assert_eq!(ui["foldersFirst"], true);
    }

    #[test]
    fn ui_settings_bare_object_and_garbage() {
        let bare = ui_settings_from(r#"{"theme":"system"}"#);
        assert_eq!(bare["theme"], "system");
        assert_eq!(bare["fontSize"], 16);
        let junk = ui_settings_from("not json at all");
        assert_eq!(junk["theme"], "dark");
        assert_eq!(junk["accentName"], "blue");
    }

    #[test]
    fn settings_fall_back_to_backup_when_primary_is_invalid() {
        let good = r#"{"settings":{"theme":"light"}}"#.to_string();
        assert_eq!(settings_text_from(Some(good.clone()), None), good);
        assert_eq!(
            settings_text_from(Some("{broken".to_string()), Some(good.clone())),
            good
        );
        assert_eq!(
            settings_text_from(None, Some(good.clone())),
            good
        );
        assert_eq!(
            settings_text_from(Some("".to_string()), Some("{broken".to_string())),
            ""
        );
    }

    #[test]
    fn ui_settings_defaults_match_portal_fallback() {
        let empty = ui_settings_from("");
        assert_eq!(empty["defaultViewMode"], "details");
        assert_eq!(empty["defaultSortKey"], "mtime");
        assert_eq!(empty["defaultSortOrder"], "asc");
    }

    #[test]
    fn last_viewsort_round_trips_and_rejects_junk() {
        assert_eq!(
            parse_last_viewsort("grid\nsize\n0\n"),
            Some(("grid".to_string(), "size".to_string(), false))
        );
        assert_eq!(
            parse_last_viewsort("details\nmtime\n1\n"),
            Some(("details".to_string(), "mtime".to_string(), true))
        );
        assert_eq!(parse_last_viewsort("bogus\nsize\n0\n"), None);
        assert_eq!(parse_last_viewsort("grid\nbogus\n0\n"), None);
        assert_eq!(parse_last_viewsort("grid\nsize\nyes\n"), None);
        assert_eq!(parse_last_viewsort(""), None);
    }

    #[test]
    fn an_answer_needs_its_own_token_and_known_response() {
        let line = "DEBUG qml: CHOOSERRESULT tok-1 {\"response\":0,\"uris\":[\"file:///no/such/x\"]}\n";
        assert_eq!(
            parse_answer(line.as_bytes(), "tok-1"),
            (0, vec!["file:///no/such/x".to_string()])
        );
        assert_eq!(parse_answer(line.as_bytes(), "other"), (1, Vec::new()));
        let bad = "CHOOSERRESULT tok-1 {\"response\":99,\"uris\":[\"file:///x\"]}\n";
        assert_eq!(parse_answer(bad.as_bytes(), "tok-1"), (1, Vec::new()));
    }

    #[test]
    fn caller_paths_must_be_absolute_and_normal() {
        assert_eq!(
            clean_abs_path(Some("/tmp/a".to_string())),
            Some("/tmp/a".to_string())
        );
        assert_eq!(clean_abs_path(Some("tmp/a".to_string())), None);
        assert_eq!(clean_abs_path(Some("/tmp/../etc".to_string())), None);
        assert_eq!(clean_abs_path(Some("/".to_string())), Some("/".to_string()));
    }
}

fn main() {
    let connection = zbus::blocking::connection::Builder::session()
        .and_then(|b| b.serve_at(OBJECT_PATH, FileChooser))
        .and_then(|b| b.build())
        .expect("batik-filechooser: cannot serve the interface");
    connection
        .request_name(BUS_NAME)
        .expect("batik-filechooser: cannot take the bus name");
    loop {
        std::thread::park();
    }
}
