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

use std::collections::HashMap;
use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::Duration;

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

// A portal option path: a byte array, or a string.
fn as_path(value: Option<&Value>) -> Option<String> {
    match value {
        Some(Value::Str(s)) => Some(s.as_str().to_string()),
        Some(Value::Array(a)) => {
            let bytes: Vec<u8> = a
                .inner()
                .iter()
                .filter_map(|v| match v {
                    Value::U8(b) => Some(*b),
                    _ => None,
                })
                .collect();
            if bytes.len() == a.inner().len() {
                Some(String::from_utf8_lossy(&bytes).into_owned())
            } else {
                None
            }
        }
        Some(Value::Value(inner)) => as_path(Some(inner)),
        _ => None,
    }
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

// Where the folder last used in a dialog is remembered.
fn last_folder_file() -> PathBuf {
    let state = env::var_os("XDG_STATE_HOME")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/"))
                .join(".local")
                .join("state")
        });
    state.join("batik").join("portal-last-folder")
}

fn read_last_folder() -> Option<String> {
    let saved = fs::read_to_string(last_folder_file()).ok()?;
    let saved = saved.trim();
    if !saved.is_empty() && Path::new(saved).is_dir() {
        Some(saved.to_string())
    } else {
        None
    }
}

fn remember_folder(folder: Option<String>) {
    let folder = match folder {
        Some(f) if Path::new(&f).is_dir() => f,
        _ => return,
    };
    let target = last_folder_file();
    if let Some(parent) = target.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let _ = fs::write(target, folder + "\n");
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
    if vendored.is_file() {
        Some(vendored)
    } else {
        None
    }
}

fn current_filter_patterns(options: &Options) -> Vec<String> {
    // The glob patterns of the filter the caller asked to start with.
    let filters = match options.get("filters") {
        Some(Value::Array(a)) if !a.is_empty() => a,
        _ => return Vec::new(),
    };
    let index = as_index(options.get("current_filter"));
    let chosen = &filters.inner()[index.min(filters.inner().len() - 1)];
    // A filter is (description, [patterns]); only its patterns matter.
    let fields = match chosen {
        Value::Structure(s) => s.fields(),
        _ => return Vec::new(),
    };
    match fields.get(1) {
        Some(Value::Array(patterns)) => patterns
            .inner()
            .iter()
            .filter_map(|p| match p {
                Value::Str(s) => Some(s.as_str().to_string()),
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    }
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

fn run_chooser(mode: &str, title: &str, options: &Options) -> Answer<'static> {
    if let Some(answer) = auto_answer() {
        return answer;
    }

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
    let mut start = as_path(options.get("current_folder"));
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
    let suggested = match options.get("current_name") {
        Some(Value::Str(s)) => s.as_str().to_string(),
        _ => String::new(),
    };

    let binary = match quickshell_binary() {
        Some(b) => b,
        None => return (2, HashMap::new()),
    };

    let filters = serde_json::to_string(&current_filter_patterns(options))
        .unwrap_or_else(|_| "[]".to_string());
    let multiple = mode == "open" && as_bool(options.get("multiple"));

    let (tx, rx) = mpsc::channel();
    let qml = portal_dir().join("ChooserWindow.qml");
    let helper = repo_dir().join("bin").join("batik-helper");
    let mut command = Command::new(&binary);
    command
        .arg("-p")
        .arg(&qml)
        .env("BATIK_CHOOSER_MODE", mode)
        .env("BATIK_CHOOSER_TITLE", title)
        .env("BATIK_CHOOSER_DIR", &start)
        .env("BATIK_CHOOSER_NAME", &suggested)
        .env("BATIK_CHOOSER_MULTI", if multiple { "1" } else { "0" })
        .env("BATIK_CHOOSER_FILTERS", &filters)
        .env("BATIK_CHOOSER_HELPER", &helper)
        .stdout(Stdio::piped())
        // Quickshell's log may ride on stderr: both streams are read.
        .stderr(Stdio::piped());
    // The child runs on its own thread so the wait can be bounded.
    std::thread::spawn(move || {
        let _ = tx.send(command.output());
    });
    let output = match rx.recv_timeout(Duration::from_secs(600)) {
        Ok(Ok(out)) => out,
        _ => return (2, HashMap::new()),
    };

    let mut combined = output.stdout.clone();
    combined.extend_from_slice(&output.stderr);
    let (response, uris) = parse_answer(&combined);
    if response != 0 || uris.is_empty() {
        return (response, HashMap::new());
    }

    let uris = if mode == "savefiles" {
        // The dialog answered with the folder; the files to save are
        // the basenames the caller handed over.
        let mut names = Vec::new();
        if let Some(Value::Array(files)) = options.get("files") {
            for item in files.inner() {
                if let Some(name) = as_path(Some(item)) {
                    if let Some(base) = Path::new(&name).file_name() {
                        names.push(base.to_string_lossy().into_owned());
                    }
                }
            }
        }
        let folder = uris[0].trim_end_matches('/');
        names
            .iter()
            .map(|n| format!("{}/{}", folder, n))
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

fn parse_answer(stdout: &[u8]) -> (u32, Vec<String>) {
    let (mut response, mut uris) = (1u32, Vec::new());
    for line in String::from_utf8_lossy(stdout).lines() {
        // Quickshell does not print console.log() bare: the line
        // arrives coloured and prefixed ("DEBUG qml: CHOOSERRESULT
        // {...}"), so look for the marker inside the cleaned line.
        // Matching only at the very start missed every answer and
        // every save looked like a cancel.
        let clean = strip_ansi(line);
        let at = match clean.find("CHOOSERRESULT ") {
            Some(at) => at,
            None => continue,
        };
        let answer: serde_json::Value =
            match serde_json::from_str(&clean[at + "CHOOSERRESULT ".len()..]) {
                Ok(a) => a,
                Err(_) => continue,
            };
        response = answer
            .get("response")
            .and_then(|r| r.as_u64())
            .unwrap_or(1) as u32;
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
