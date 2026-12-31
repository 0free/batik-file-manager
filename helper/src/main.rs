// batik-helper: filesystem backend for the batik file manager.
//
// Every invocation prints exactly one line of JSON on stdout.
//   success: {"ok":true, ...}
//   failure: {"ok":false,"error":"..."}
//
// Uses only the Rust standard library. Media metadata is read from file
// headers; no external decoding library is linked in.

use std::collections::{BTreeMap, HashSet};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, IsTerminal, Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::FileTypeExt;
use std::os::unix::fs::MetadataExt;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::io::AsRawFd;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

mod apps;
mod editor;
mod media;
mod theme;
mod video;
mod ffmpeg;
mod image;
mod archive;
mod disks;
mod portal;

// Opening the private temporary file we just made without following a link
// that may have been put in its place afterwards. (Linux O_NOFOLLOW.)
#[cfg(target_os = "linux")]
pub(crate) const O_NOFOLLOW_FLAG: i32 = 0x20000;
#[cfg(not(target_os = "linux"))]
pub(crate) const O_NOFOLLOW_FLAG: i32 = 0;

// ---------------------------------------------------------------- json utils

pub(crate) fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

pub(crate) fn jstr(s: &str) -> String {
    format!("\"{}\"", json_escape(s))
}

pub(crate) fn jbool(b: bool) -> String {
    if b {
        "true".into()
    } else {
        "false".into()
    }
}

/// Minimal JSON value writer used for config persistence.
#[derive(Clone)]
enum J {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<J>),
    Obj(Vec<(String, J)>),
}

impl J {
    fn render(&self) -> String {
        match self {
            J::Null => "null".into(),
            J::Bool(b) => jbool(*b),
            J::Num(n) => {
                if !n.is_finite() {
                    // inf/NaN are not valid JSON, never emit them.
                    "null".into()
                } else if n.fract() == 0.0 && n.abs() < 9.0e15 {
                    format!("{}", *n as i64)
                } else {
                    format!("{}", n)
                }
            }
            J::Str(s) => jstr(s),
            J::Arr(items) => {
                let body: Vec<String> = items.iter().map(|i| i.render()).collect();
                format!("[{}]", body.join(","))
            }
            J::Obj(fields) => {
                let body: Vec<String> = fields
                    .iter()
                    .map(|(k, v)| format!("{}:{}", jstr(k), v.render()))
                    .collect();
                format!("{{{}}}", body.join(","))
            }
        }
    }
}

// --------------------------------------------------------------- json reader

/// Very small JSON parser, sufficient for the config file we own.
/// The recursion depth is capped so that a crafted config file with
/// thousands of nested brackets cannot overflow the stack.
fn json_parse(src: &str) -> Option<J> {
    let b: Vec<char> = src.chars().collect();
    let mut i = 0usize;
    let v = parse_value(&b, &mut i, 0)?;
    skip_ws(&b, &mut i);
    (i == b.len()).then_some(v)
}

fn parse_hex4(b: &[char], i: &mut usize) -> Option<u16> {
    if *i + 4 > b.len() {
        return None;
    }
    let value = b[*i..*i + 4].iter().collect::<String>();
    *i += 4;
    u16::from_str_radix(&value, 16).ok()
}

fn skip_ws(b: &[char], i: &mut usize) {
    while *i < b.len() && b[*i].is_whitespace() {
        *i += 1;
    }
}

/// Maximum nesting depth for [...] and {...}.
const JSON_MAX_DEPTH: usize = 64;

fn parse_value(b: &[char], i: &mut usize, depth: usize) -> Option<J> {
    if depth > JSON_MAX_DEPTH {
        return None;
    }
    skip_ws(b, i);
    if *i >= b.len() {
        return None;
    }
    match b[*i] {
        '{' => {
            *i += 1;
            let mut fields = Vec::new();
            skip_ws(b, i);
            if *i < b.len() && b[*i] == '}' {
                *i += 1;
                return Some(J::Obj(fields));
            }
            loop {
                skip_ws(b, i);
                let key = match parse_value(b, i, depth + 1)? {
                    J::Str(s) => s,
                    _ => return None,
                };
                skip_ws(b, i);
                if *i >= b.len() || b[*i] != ':' {
                    return None;
                }
                *i += 1;
                let val = parse_value(b, i, depth + 1)?;
                fields.push((key, val));
                skip_ws(b, i);
                if *i >= b.len() {
                    return None;
                }
                match b[*i] {
                    ',' => {
                        *i += 1;
                    }
                    '}' => {
                        *i += 1;
                        break;
                    }
                    _ => return None,
                }
            }
            Some(J::Obj(fields))
        }
        '[' => {
            *i += 1;
            let mut items = Vec::new();
            skip_ws(b, i);
            if *i < b.len() && b[*i] == ']' {
                *i += 1;
                return Some(J::Arr(items));
            }
            loop {
                let val = parse_value(b, i, depth + 1)?;
                items.push(val);
                skip_ws(b, i);
                if *i >= b.len() {
                    return None;
                }
                match b[*i] {
                    ',' => {
                        *i += 1;
                    }
                    ']' => {
                        *i += 1;
                        break;
                    }
                    _ => return None,
                }
            }
            Some(J::Arr(items))
        }
        '"' => {
            *i += 1;
            let mut s = String::new();
            while *i < b.len() {
                let c = b[*i];
                *i += 1;
                match c {
                    '"' => return Some(J::Str(s)),
                    '\\' => {
                        if *i >= b.len() {
                            return None;
                        }
                        let e = b[*i];
                        *i += 1;
                        match e {
                            'n' => s.push('\n'),
                            't' => s.push('\t'),
                            'r' => s.push('\r'),
                            'b' => s.push('\u{08}'),
                            'f' => s.push('\u{0c}'),
                            'u' => {
                                let first = parse_hex4(b, i)?;
                                let scalar = if (0xd800..=0xdbff).contains(&first) {
                                    if *i + 2 > b.len() || b[*i] != '\\' || b[*i + 1] != 'u' {
                                        return None;
                                    }
                                    *i += 2;
                                    let second = parse_hex4(b, i)?;
                                    if !(0xdc00..=0xdfff).contains(&second) {
                                        return None;
                                    }
                                    0x10000
                                        + (((first as u32 - 0xd800) << 10)
                                            | (second as u32 - 0xdc00))
                                } else if (0xdc00..=0xdfff).contains(&first) {
                                    return None;
                                } else {
                                    first as u32
                                };
                                s.push(char::from_u32(scalar)?);
                            }
                            '"' | '\\' | '/' => s.push(e),
                            _ => return None,
                        }
                    }
                    c => s.push(c),
                }
            }
            None
        }
        't' => {
            if b[*i..].starts_with(&['t', 'r', 'u', 'e']) {
                *i += 4;
                Some(J::Bool(true))
            } else {
                None
            }
        }
        'f' => {
            if b[*i..].starts_with(&['f', 'a', 'l', 's', 'e']) {
                *i += 5;
                Some(J::Bool(false))
            } else {
                None
            }
        }
        'n' => {
            if b[*i..].starts_with(&['n', 'u', 'l', 'l']) {
                *i += 4;
                Some(J::Null)
            } else {
                None
            }
        }
        _ => {
            let start = *i;
            while *i < b.len()
                && (b[*i].is_ascii_digit()
                    || b[*i] == '-'
                    || b[*i] == '+'
                    || b[*i] == '.'
                    || b[*i] == 'e'
                    || b[*i] == 'E')
            {
                *i += 1;
            }
            let text: String = b[start..*i].iter().collect();
            text.parse::<f64>().ok().map(J::Num)
        }
    }
}

fn jget<'a>(v: &'a J, key: &str) -> Option<&'a J> {
    if let J::Obj(fields) = v {
        fields.iter().find(|(k, _)| k == key).map(|(_, v)| v)
    } else {
        None
    }
}

// ------------------------------------------------------------------- entries

struct Entry {
    name: String,
    path: String,
    is_dir: bool,
    is_link: bool,
    link_target: String,
    size: u64,
    mtime: i64,
    ctime: i64,
    mode: u32,
    ext: String,
    hidden: bool,
    category: String,
    broken_link: bool,
    width: u32,
    height: u32,
    bitrate: u64,
    duration: u64,
}

impl Entry {
    fn to_json(&self) -> String {
        format!(
            "{{\"name\":{},\"path\":{},\"dir\":{},\"link\":{},\"target\":{},\"size\":{},\
             \"mtime\":{},\"ctime\":{},\"mode\":{},\"ext\":{},\"hidden\":{},\"cat\":{},\"broken\":{},\
             \"width\":{},\"height\":{},\"bitrate\":{},\"duration\":{}}}",
            jstr(&self.name),
            jstr(&self.path),
            jbool(self.is_dir),
            jbool(self.is_link),
            jstr(&self.link_target),
            self.size,
            self.mtime,
            self.ctime,
            jstr(&perm_string(self.mode)),
            jstr(&self.ext),
            jbool(self.hidden),
            jstr(&self.category),
            jbool(self.broken_link),
            self.width,
            self.height,
            self.bitrate,
            self.duration,
        )
    }
}

fn perm_string(mode: u32) -> String {
    let mut s = String::with_capacity(9);
    s.push(if mode & 0o400 != 0 { 'r' } else { '-' });
    s.push(if mode & 0o200 != 0 { 'w' } else { '-' });
    s.push(if mode & 0o100 != 0 { 'x' } else { '-' });
    s.push(if mode & 0o040 != 0 { 'r' } else { '-' });
    s.push(if mode & 0o020 != 0 { 'w' } else { '-' });
    s.push(if mode & 0o010 != 0 { 'x' } else { '-' });
    s.push(if mode & 0o004 != 0 { 'r' } else { '-' });
    s.push(if mode & 0o002 != 0 { 'w' } else { '-' });
    s.push(if mode & 0o001 != 0 { 'x' } else { '-' });
    s
}

fn extension_of(name: &str) -> String {
    let p = Path::new(name);
    match p.extension() {
        Some(e) => e.to_string_lossy().to_lowercase(),
        None => String::new(),
    }
}

/// Broad file categories used for colouring, icons and filtering.
fn categorize(name: &str, ext: &str, is_dir: bool) -> &'static str {
    if is_dir {
        return "folder".into();
    }
    // A numbered volume of a split archive: photos.zip.001 to .999.
    if crate::archive::is_split_volume(name) {
        return "archive".into();
    }
    // The later volumes of a split rar: movie.r00 to movie.r99.
    let ext_bytes = ext.as_bytes();
    if ext_bytes.len() == 3
        && ext_bytes[0] == b'r'
        && ext_bytes[1].is_ascii_digit()
        && ext_bytes[2].is_ascii_digit()
    {
        return "archive".into();
    }
    match ext {
        "jpg" | "jpeg" | "png" | "gif" | "bmp" | "webp" | "svg" | "tif" | "tiff" | "avif"
        | "heic" | "heif" | "ico" | "jxl" | "raw" | "cr2" | "cr3" | "nef" | "arw" | "dng"
        | "orf" | "rw2" | "psd" | "xcf" => "image",
        "mp4" | "mkv" | "avi" | "mov" | "wmv" | "flv" | "webm" | "m4v" | "mpg" | "mpeg" | "3gp"
        | "ogv" | "m2ts" | "mts" | "vob" | "rm" | "rmvb" | "divx" | "asf" | "mxf" => "video",
        "mp3" | "flac" | "wav" | "ogg" | "oga" | "m4a" | "aac" | "opus" | "wma" | "aiff"
        | "aif" | "ape" | "mka" | "mid" | "midi" | "amr" | "alac" => "audio",
        "pdf" => "pdf",
        "doc" | "docx" | "docm" | "odt" | "rtf" | "txt" | "md" | "markdown" | "tex" | "pages"
        | "wpd" | "abw" | "log" | "me" | "1st" => "document",
        "xls" | "xlsx" | "xlsm" | "ods" | "csv" | "tsv" | "numbers" => "spreadsheet",
        "ppt" | "pptx" | "pptm" | "odp" | "key" => "presentation",
        "epub" | "mobi" | "azw" | "azw3" | "djvu" | "fb2" | "cbz" | "cbr" => "ebook",
        "zip" | "tar" | "gz" | "tgz" | "bz2" | "xz" | "7z" | "rar" | "zst" | "lz4" | "cab"
        | "deb" | "rpm" | "apk" | "pkg" | "jar" | "war" | "dmg" | "img" | "squashfs" => "archive",
        "js" | "mjs" | "cjs" | "ts" | "tsx" | "jsx" | "py" | "rb" | "rs" | "go" | "java" | "c"
        | "h" | "cpp" | "hpp" | "cc" | "cs" | "php" | "pl" | "lua" | "kt" | "kts" | "swift"
        | "m" | "mm" | "scala" | "clj" | "ex" | "exs" | "erl" | "hs" | "dart" | "vue"
        | "svelte" | "sh" | "bash" | "zsh" | "fish" | "ps1" | "bat" | "cmd" | "asm" | "s" => "code",
        "html" | "htm" | "xhtml" | "css" | "scss" | "sass" | "less" | "json" | "yaml" | "yml"
        | "toml" | "ini" | "cfg" | "conf" | "xml" | "sql" | "env" | "properties" | "po"
        | "proto" | "gradle" | "make" | "mk" | "cmake" => "config",
        "ttf" | "otf" | "woff" | "woff2" | "eot" | "fon" | "pfb" => "font",
        "exe" | "msi" | "appimage" | "app" | "bin" | "run" => "app",
        "iso" => "disk",
        _ => {
            if name.starts_with('.') {
                "hidden".into()
            } else {
                "file".into()
            }
        }
    }
}

fn make_entry(path: &Path) -> std::io::Result<Entry> {
    let lmeta = fs::symlink_metadata(path)?;
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| path.to_string_lossy().to_string());

    let is_link = lmeta.file_type().is_symlink();
    let mut is_dir = lmeta.is_dir();
    // FIFOs, sockets and devices must never be opened by the media probe,
    // reading them can block forever.
    let mut special = lmeta.file_type().is_fifo()
        || lmeta.file_type().is_socket()
        || lmeta.file_type().is_char_device()
        || lmeta.file_type().is_block_device();
    let mut broken_link = false;
    let mut link_target = String::new();
    let mut size = lmeta.len();
    let mut mtime = lmeta
        .modified()
        .ok()
        .and_then(system_time_secs)
        .unwrap_or(0);
    // Creation time. The birth time of the file when the file system keeps
    // it, the change time of the inode otherwise.
    let ctime = birth_time(path).unwrap_or_else(|| lmeta.ctime());
    let mut mode = lmeta.mode();

    if is_link {
        link_target = fs::read_link(path)
            .map(|p| p.to_string_lossy().to_string())
            .unwrap_or_default();
        match fs::metadata(path) {
            Ok(meta) => {
                is_dir = meta.is_dir();
                special = meta.file_type().is_fifo()
                    || meta.file_type().is_socket()
                    || meta.file_type().is_char_device()
                    || meta.file_type().is_block_device();
                size = meta.len();
                mtime = meta
                    .modified()
                    .ok()
                    .and_then(system_time_secs)
                    .unwrap_or(mtime);
                mode = meta.mode();
            }
            Err(_) => broken_link = true,
        }
    }

    let ext = extension_of(&name);
    let category = categorize(&name, &ext, is_dir).to_string();
    let hidden = name.starts_with('.');
    // The size of the picture and the bitrate of the media files.
    let info = if is_dir || special {
        media::MediaInfo::default()
    } else {
        media::probe(path, &ext, size).unwrap_or_default()
    };

    Ok(Entry {
        name,
        path: path.to_string_lossy().to_string(),
        is_dir,
        is_link,
        link_target,
        size,
        mtime,
        ctime,
        mode,
        ext,
        hidden,
        category,
        broken_link,
        width: info.width,
        height: info.height,
        bitrate: info.bitrate,
        duration: info.duration,
    })
}

fn system_time_secs(t: SystemTime) -> Option<i64> {
    let d = t.duration_since(UNIX_EPOCH).ok()?;
    Some(d.as_secs() as i64)
}

// --------------------------------------------------------------- birth time
// The creation time of a file is not part of the usual file system metadata.
// The statx system call reports it on the file systems that keep it, so it is
// asked for directly. Symlinks are followed, the birth time of the target is
// used for them.

#[repr(C)]
struct StatxTimestamp {
    tv_sec: i64,
    tv_nsec: u32,
    reserved: i32,
}

#[repr(C)]
struct Statx {
    stx_mask: u32,
    stx_blksize: u32,
    stx_attributes: u64,
    stx_nlink: u32,
    stx_uid: u32,
    stx_gid: u32,
    stx_mode: u16,
    spare0: [u16; 1],
    stx_ino: u64,
    stx_size: u64,
    stx_blocks: u64,
    stx_attributes_mask: u64,
    stx_atime: StatxTimestamp,
    stx_btime: StatxTimestamp,
    stx_ctime: StatxTimestamp,
    stx_mtime: StatxTimestamp,
    stx_rdev_major: u32,
    stx_rdev_minor: u32,
    stx_dev_major: u32,
    stx_dev_minor: u32,
    stx_mnt_id: u64,
    stx_dio_mem_align: u32,
    stx_dio_offset_align: u32,
    spare3: [u64; 14],
}

extern "C" {
    fn syscall(number: std::ffi::c_long, ...) -> std::ffi::c_long;
}

const AT_FDCWD: std::ffi::c_long = -100;
const AT_STATX_SYNC_AS_STAT: std::ffi::c_long = 0;
const STATX_BTIME: u32 = 0x0000_0800;

// The number of the statx system call, it is not the same everywhere.
#[cfg(target_arch = "x86_64")]
const SYS_STATX: std::ffi::c_long = 332;
#[cfg(target_arch = "aarch64")]
const SYS_STATX: std::ffi::c_long = 383;
#[cfg(target_arch = "arm")]
const SYS_STATX: std::ffi::c_long = 397;
#[cfg(target_arch = "riscv64")]
const SYS_STATX: std::ffi::c_long = 291;
#[cfg(target_arch = "x86")]
const SYS_STATX: std::ffi::c_long = 383;
#[cfg(target_arch = "s390x")]
const SYS_STATX: std::ffi::c_long = 379;
#[cfg(target_arch = "powerpc64")]
const SYS_STATX: std::ffi::c_long = 383;
#[cfg(not(any(
    target_arch = "x86_64",
    target_arch = "aarch64",
    target_arch = "arm",
    target_arch = "riscv64",
    target_arch = "x86",
    target_arch = "s390x",
    target_arch = "powerpc64"
)))]
const SYS_STATX: std::ffi::c_long = -1;

// The birth time of a path in unix seconds, None when the file system does
// not report one.
fn birth_time(path: &Path) -> Option<i64> {
    if SYS_STATX < 0 {
        return None;
    }
    let c = std::ffi::CString::new(path.as_os_str().as_bytes()).ok()?;
    let mut buf: Statx = unsafe { std::mem::zeroed() };
    let rc = unsafe {
        syscall(
            SYS_STATX,
            AT_FDCWD,
            c.as_ptr(),
            AT_STATX_SYNC_AS_STAT,
            STATX_BTIME as std::ffi::c_long,
            &mut buf as *mut Statx,
        )
    };
    if rc != 0 || (buf.stx_mask & STATX_BTIME) == 0 {
        return None;
    }
    Some(buf.stx_btime.tv_sec)
}

// ------------------------------------------------------------- fs operations

/// The time a folder was changed the last time. It changes when a file is
/// added, removed or renamed in it. It is much cheaper to read than the mark
/// of all the files in it.
fn stamp_of(md: &fs::Metadata) -> String {
    match md
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
    {
        Some(d) => format!("{}.{:09}", d.as_secs(), d.subsec_nanos()),
        None => "0".to_string(),
    }
}

/// The time of the last change of a folder.
fn cmd_stamp(dir: &str) -> Result<String, String> {
    let path = PathBuf::from(dir);
    let md = fs::metadata(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if !md.is_dir() {
        return Err(format!("{} is not a directory", path.display()));
    }
    Ok(format!(
        "{{\"ok\":true,\"stamp\":{}}}",
        jstr(&stamp_of(&md))
    ))
}

/// Read the entries of a directory.
fn read_entries(path: &Path) -> Result<Vec<Entry>, String> {
    let mut entries: Vec<Entry> = Vec::new();
    let rd = fs::read_dir(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    for item in rd {
        let item = match item {
            Ok(i) => i,
            Err(_) => continue,
        };
        if let Ok(entry) = make_entry(&item.path()) {
            entries.push(entry);
        }
    }
    Ok(entries)
}

/// The mark of the entries of a folder. It is built from the same things
/// the program looks at, so that every change of the folder is seen.
fn fingerprint_of(entries: &[Entry]) -> u64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    let mut mix = |text: &str| {
        for byte in text.as_bytes() {
            hash ^= *byte as u64;
            hash = hash.wrapping_mul(0x100000001b3);
        }
        hash ^= 0x1f;
        hash = hash.wrapping_mul(0x100000001b3);
    };
    for entry in entries {
        mix(&entry.path);
        mix(&entry.name);
        mix(if entry.is_dir { "d" } else { "f" });
        mix(if entry.is_link { "l" } else { "-" });
        mix(&entry.link_target);
        mix(&entry.size.to_string());
        mix(&entry.mtime.to_string());
        mix(&entry.ctime.to_string());
        mix(&entry.mode.to_string());
        mix(if entry.hidden { "h" } else { "-" });
        mix(if entry.broken_link { "b" } else { "-" });
        mix(&entry.ext);
        mix(&entry.category);
        mix(&entry.width.to_string());
        mix(&entry.height.to_string());
        mix(&entry.bitrate.to_string());
        mix(&entry.duration.to_string());
    }
    hash
}

/// The entries of a folder with the mark of them. The order of the reading
/// is not the same every time, the entries are put in order of their path so
/// that the mark stays the same.
fn marked_entries(path: &Path) -> Result<(Vec<Entry>, u64), String> {
    let mut entries = read_entries(path)?;
    entries.sort_by(|a, b| a.path.cmp(&b.path));
    let mark = fingerprint_of(&entries);
    Ok((entries, mark))
}

/// Complete the folder path that is written at a location bar. Only
/// folders that can be entered are offered: hidden folders appear after a
/// dot is typed, the comparison ignores case, and the text after the last
/// slash is the beginning of the folder name. A relative text is read from
/// the folder that is shown, and `~` stands for the home folder.
fn cmd_complete_path(text: &str, cwd: &str, limit: usize) -> Result<String, String> {
    if text.is_empty() {
        return Ok("{\"ok\":true,\"suggestions\":[]}".into());
    }
    let displayed = text;
    let expanded = if displayed == "~" {
        home_dir().to_string_lossy().into_owned()
    } else if let Some(rest) = displayed.strip_prefix("~/") {
        format!("{}/{}", home_dir().to_string_lossy(), rest)
    } else {
        displayed.to_string()
    };

    let (directory, prefix) = match expanded.rfind('/') {
        Some(cut) => {
            let dir = if cut == 0 { "/" } else { &expanded[..cut] };
            (dir.to_string(), &expanded[cut + 1..])
        }
        None => (cwd.to_string(), expanded.as_str()),
    };
    if directory.is_empty() {
        return Ok("{\"ok\":true,\"suggestions\":[]}".into());
    }
    let looked_up = if Path::new(&directory).is_absolute() {
        directory.clone()
    } else {
        let base = if cwd.is_empty() {
            match env::current_dir() {
                Ok(dir) => dir.to_string_lossy().into_owned(),
                Err(_) => return Ok("{\"ok\":true,\"suggestions\":[]}".into()),
            }
        } else {
            cwd.to_string()
        };
        format!("{}/{}", base.trim_end_matches('/'), directory)
    };
    let dir_path = match clean_path(&looked_up) {
        Some(path) => path,
        None => return Ok("{\"ok\":true,\"suggestions\":[]}".into()),
    };
    let lower_prefix = prefix.to_lowercase();
    let show_hidden = prefix.starts_with('.');
    let mut found: Vec<String> = Vec::new();
    let entries = match fs::read_dir(&dir_path) {
        Ok(entries) => entries,
        Err(_) => return Ok("{\"ok\":true,\"suggestions\":[]}".into()),
    };
    for item in entries.flatten() {
        let name = match item.file_name().into_string() {
            Ok(name) => name,
            Err(_) => continue,
        };
        if name.starts_with('.') && !show_hidden {
            continue;
        }
        if !name.to_lowercase().starts_with(&lower_prefix) {
            continue;
        }
        let child = dir_path.join(&name);
        if !fs::metadata(&child).map(|m| m.is_dir()).unwrap_or(false) {
            continue;
        }
        let shown = clean_path(&child.to_string_lossy())
            .unwrap_or(child)
            .to_string_lossy()
            .into_owned();
        if !found.contains(&shown) {
            found.push(shown);
        }
    }
    found.sort_by(|a, b| {
        a.to_lowercase()
            .cmp(&b.to_lowercase())
            .then_with(|| a.cmp(b))
    });
    let limit = limit.clamp(1, 100);
    found.truncate(limit);
    let suggestions: Vec<String> = found.iter().map(|p| jstr(p)).collect();
    Ok(format!(
        "{{\"ok\":true,\"suggestions\":[{}]}}",
        suggestions.join(",")
    ))
}

fn cmd_list(dir: &str) -> Result<String, String> {
    let path = PathBuf::from(dir);
    let md = fs::metadata(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if !md.is_dir() {
        return Err(format!("{} is not a directory", path.display()));
    }
    let (entries, mark) = marked_entries(&path)?;
    let body: Vec<String> = entries.iter().map(|e| e.to_json()).collect();
    Ok(format!(
        "{{\"ok\":true,\"dir\":{},\"count\":{},\"fingerprint\":\"{:016x}\",\"stamp\":{},\"entries\":[{}]}}",
        jstr(&path.to_string_lossy()),
        entries.len(),
        mark,
        jstr(&stamp_of(&md)),
        body.join(",")
    ))
}

/// A short mark of the contents of a directory. The program watches the
/// folder with it: the mark stays the same as long as nothing in the folder
/// changes, so the whole listing is only read when it really changed.
fn cmd_fingerprint(dir: &str) -> Result<String, String> {
    let path = PathBuf::from(dir);
    let md = fs::metadata(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if !md.is_dir() {
        return Err(format!("{} is not a directory", path.display()));
    }
    let (entries, mark) = marked_entries(&path)?;
    Ok(format!(
        "{{\"ok\":true,\"count\":{},\"fingerprint\":\"{:016x}\"}}",
        entries.len(),
        mark
    ))
}

/// Keep the cache of the thumbnails from growing without end. The oldest
/// pictures are removed until the cache is smaller than the given number of
/// bytes.
fn cmd_thumb_clean(args: &[String]) -> Result<String, String> {
    let dir = args.get(0).map(|s| s.as_str()).unwrap_or("");
    if dir.is_empty() {
        return Err("thumb-clean requires <dir> [max bytes]".into());
    }
    let max: u64 = args
        .get(1)
        .and_then(|s| s.parse::<u64>().ok())
        .unwrap_or(512 * 1024 * 1024);
    let path = PathBuf::from(dir);
    let rd = match fs::read_dir(&path) {
        Ok(rd) => rd,
        // A cache that is not there needs no cleaning.
        Err(_) => return Ok("{\"ok\":true,\"removed\":0,\"freed\":0}".into()),
    };
    let mut files: Vec<(i64, u64, PathBuf)> = Vec::new();
    let mut total: u64 = 0;
    for item in rd.flatten() {
        let file = item.path();
        let info = match fs::metadata(&file) {
            Ok(info) => info,
            Err(_) => continue,
        };
        if !info.is_file() {
            continue;
        }
        let when = info
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0);
        total = total.saturating_add(info.len());
        files.push((when, info.len(), file));
    }
    if total <= max {
        return Ok(format!(
            "{{\"ok\":true,\"removed\":0,\"freed\":0,\"total\":{}}}",
            total
        ));
    }
    // The oldest pictures go first.
    files.sort_by(|a, b| a.0.cmp(&b.0));
    let mut removed: u64 = 0;
    let mut freed: u64 = 0;
    for (_, size, file) in &files {
        if total - freed <= max {
            break;
        }
        if fs::remove_file(file).is_ok() {
            removed += 1;
            freed += *size;
        }
    }
    Ok(format!(
        "{{\"ok\":true,\"removed\":{},\"freed\":{},\"total\":{}}}",
        removed,
        freed,
        total - freed
    ))
}

/// Search a directory tree for entries whose path, relative to the searched
/// directory, contains the given text (compared without case). Only matches
/// are collected, so a search stays small however big the tree is: the walk
/// goes on until it has found `limit` matches or has seen every folder.
/// Unreadable folders are skipped, symlinks are not followed.
fn cmd_search(
    dir: &str,
    needle: &str,
    limit: usize,
    want_folders: bool,
    want_files: bool,
) -> Result<String, String> {
    let root = PathBuf::from(dir);
    let md = fs::metadata(&root).map_err(|e| format!("{}: {}", root.display(), e))?;
    if !md.is_dir() {
        return Err(format!("{} is not a directory", root.display()));
    }
    let lower = needle.to_lowercase();
    let mut entries: Vec<Entry> = Vec::new();
    let truncated = collect_matches(
        &root,
        &root,
        &lower,
        want_folders,
        want_files,
        &mut entries,
        0,
        limit,
    );
    let body: Vec<String> = entries.iter().map(|e| e.to_json()).collect();
    Ok(format!(
        "{{\"ok\":true,\"dir\":{},\"count\":{},\"truncated\":{},\"entries\":[{}]}}",
        jstr(&root.to_string_lossy()),
        entries.len(),
        jbool(truncated),
        body.join(",")
    ))
}

/// Walk a directory tree and push every entry whose relative path contains
/// `lower` into `entries`. Returns true when the walk had to stop because
/// `limit` matches were reached. Symlinks are not followed (a link to an
/// ancestor folder would walk in circles) and folders that cannot be read
/// are left out instead of ending the whole search.
fn collect_matches(
    root: &Path,
    dir: &Path,
    lower: &str,
    want_folders: bool,
    want_files: bool,
    entries: &mut Vec<Entry>,
    depth: u32,
    limit: usize,
) -> bool {
    if depth > 256 || entries.len() >= limit {
        return entries.len() >= limit;
    }
    let rd = match fs::read_dir(dir) {
        Ok(rd) => rd,
        Err(_) => return false,
    };
    for item in rd {
        if entries.len() >= limit {
            return true;
        }
        let item = match item {
            Ok(i) => i,
            Err(_) => continue,
        };
        let path = item.path();
        // The entry itself is inspected without following symlinks, so a
        // link to a folder is listed but not walked into.
        let is_real_dir = item
            .file_type()
            .map(|ft| ft.is_dir() && !ft.is_symlink())
            .unwrap_or(false);
        if let Ok(entry) = make_entry(&path) {
            let relative = path
                .strip_prefix(root)
                .unwrap_or(&path)
                .to_string_lossy()
                .to_lowercase();
            let wanted = if entry.is_dir { want_folders } else { want_files };
            if wanted && relative.contains(lower) {
                entries.push(entry);
            }
        }
        if is_real_dir && entries.len() < limit {
            if collect_matches(
                root,
                &path,
                lower,
                want_folders,
                want_files,
                entries,
                depth + 1,
                limit,
            ) {
                return true;
            }
        }
    }
    false
}

/// List a directory recursively, returning entries under the given directory.
/// Each subdirectory is descended into, so the result contains every file and
/// folder nested at any depth. Used for recursive search. `limit` bounds the
/// number of collected entries so a huge tree cannot exhaust memory or hang
/// the UI; the walk stops as soon as the limit is reached.
fn cmd_list_recursive(dir: &str, limit: usize) -> Result<String, String> {
    let root = PathBuf::from(dir);
    let md = fs::metadata(&root).map_err(|e| format!("{}: {}", root.display(), e))?;
    if !md.is_dir() {
        return Err(format!("{} is not a directory", root.display()));
    }
    let mut entries: Vec<Entry> = Vec::new();
    collect_recursive(&root, &mut entries, 0, limit)?;
    let body: Vec<String> = entries.iter().map(|e| e.to_json()).collect();
    Ok(format!(
        "{{\"ok\":true,\"dir\":{},\"count\":{},\"entries\":[{}]}}",
        jstr(&root.to_string_lossy()),
        entries.len(),
        body.join(",")
    ))
}

/// Walk a directory tree and push every entry into `entries`.
/// Symlinks are not followed to prevent infinite recursion through
/// circular symlinks (e.g. a symlink pointing to an ancestor directory).
/// The walk stops as soon as `entries.len()` reaches `limit`.
fn collect_recursive(dir: &Path, entries: &mut Vec<Entry>, depth: u32, limit: usize) -> Result<(), String> {
    if depth > 256 || entries.len() >= limit {
        return Ok(());
    }
    let rd = fs::read_dir(dir).map_err(|e| format!("{}: {}", dir.display(), e))?;
    for item in rd {
        if entries.len() >= limit {
            return Ok(());
        }
        let item = match item {
            Ok(i) => i,
            Err(_) => continue,
        };
        let path = item.path();
        // Inspect the directory entry itself. `metadata()` follows symlinks,
        // which made a link to a directory look like a real directory and
        // allowed recursive search to walk symlink cycles.
        let is_real_dir = item
            .file_type()
            .map(|ft| ft.is_dir() && !ft.is_symlink())
            .unwrap_or(false);
        if let Ok(entry) = make_entry(&path) {
            entries.push(entry);
        }
        if is_real_dir && entries.len() < limit {
            if let Err(_) = collect_recursive(&path, entries, depth + 1, limit) {
                // Skip directories we cannot read.
            }
        }
    }
    Ok(())
}

fn cmd_stat(target: &str) -> Result<String, String> {
    let path = PathBuf::from(target);
    let entry = make_entry(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    Ok(format!("{{\"ok\":true,\"entry\":{}}}", entry.to_json()))
}

/// The totals of what a selection holds: how many files, how many
/// folders and how big they are together.
struct Usage {
    files: u64,
    folders: u64,
    size: u64,
}

/// Count the files and the folders that a selection holds. A file that
/// is picked out is counted itself, with its size. A folder that is
/// picked out is not counted itself, only what is in it: the files
/// inside are counted with their sizes, the folders inside are counted
/// as folders. The size of the folders themselves is not added, that is
/// the size of the names in them, not of the things they hold.
/// Links are not followed, a link to a folder cannot make the walk go
/// in circles. A folder that cannot be read is passed over, a file that
/// is gone is passed over too.
fn count_usage(path: &Path, depth: u32, usage: &mut Usage) {
    if depth > 256 {
        return;
    }
    let lmeta = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(_) => return,
    };
    let is_real_dir = lmeta.is_dir() && !lmeta.file_type().is_symlink();
    if !is_real_dir {
        usage.files += 1;
        // The size of a link is the size of the thing it points at, the
        // same the views of the files show.
        let size = fs::metadata(path).map(|m| m.len()).unwrap_or(lmeta.len());
        usage.size += size;
        return;
    }
    let rd = match fs::read_dir(path) {
        Ok(rd) => rd,
        Err(_) => return,
    };
    for item in rd.flatten() {
        let child = item.path();
        let child_type = match item.file_type() {
            Ok(ft) => ft,
            Err(_) => continue,
        };
        if child_type.is_dir() && !child_type.is_symlink() {
            usage.folders += 1;
            count_usage(&child, depth + 1, usage);
        } else {
            usage.files += 1;
            let size = fs::metadata(&child).map(|m| m.len()).unwrap_or(0);
            usage.size += size;
        }
    }
}

/// The totals of what the picked out files and folders hold.
fn cmd_usage(paths: &[String]) -> Result<String, String> {
    let mut usage = Usage {
        files: 0,
        folders: 0,
        size: 0,
    };
    for p in paths {
        count_usage(Path::new(p), 0, &mut usage);
    }
    Ok(format!(
        "{{\"ok\":true,\"files\":{},\"folders\":{},\"size\":{}}}",
        usage.files, usage.folders, usage.size
    ))
}

fn cmd_mkdir(target: &str) -> Result<String, String> {
    if target.trim().is_empty() {
        return Err("no folder was named".into());
    }
    let path = PathBuf::from(target);
    // A folder that is already there is not made again; the one that is
    // there stays as it is.
    if fs::symlink_metadata(&path).is_ok() {
        return Err(format!("{} already exists", path.display()));
    }
    fs::create_dir_all(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    Ok(format!(
        "{{\"ok\":true,\"path\":{}}}",
        jstr(&path.to_string_lossy())
    ))
}

fn cmd_newfile(target: &str) -> Result<String, String> {
    let path = PathBuf::from(target);
    if fs::symlink_metadata(&path).is_ok() {
        return Err(format!("{} already exists", path.display()));
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .map_err(|e| format!("{}: {}", path.display(), e))?;
    Ok(format!(
        "{{\"ok\":true,\"path\":{}}}",
        jstr(&path.to_string_lossy())
    ))
}

fn cmd_rename(src: &str, dst: &str) -> Result<String, String> {
    let from = PathBuf::from(src);
    let to = PathBuf::from(dst);
    // A symlink that points nowhere is still an entry that can be renamed.
    // It must not be taken for a free place either, or renaming over it
    // would replace the link without a word.
    if !entry_exists(&from) {
        return Err(missing_message(&from));
    }
    if entry_exists(&to) {
        return Err(format!("{} already exists", to.display()));
    }
    if from == to {
        return Err(format!("cannot rename {} onto itself", from.display()));
    }
    ensure_not_inside_source(&from, &to)?;
    if let Some(parent) = to.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    fs::rename(&from, &to).map_err(|e| format!("{}: {}", from.display(), e))?;
    Ok(format!(
        "{{\"ok\":true,\"from\":{},\"to\":{}}}",
        jstr(&from.to_string_lossy()),
        jstr(&to.to_string_lossy())
    ))
}


/// Reports how far a copy or removal has come, in bytes. A line of its own
/// is written to the standard output, ahead of the answer that ends the
/// command, so the file manager can show the work while it happens. An
/// empty phase reports nothing, for work that nobody waits on.
struct ProgressReporter {
    total: u64,
    done: u64,
    phase: &'static str,
    current: String,
    last_emit: std::time::Instant,
}

impl ProgressReporter {
    fn new(total: u64, phase: &'static str, current: &Path) -> Self {
        let reporter = ProgressReporter {
            total,
            done: 0,
            phase,
            current: current.to_string_lossy().to_string(),
            last_emit: std::time::Instant::now(),
        };
        reporter.emit();
        reporter
    }

    fn set_phase(&mut self, phase: &'static str, total: u64, current: &Path) {
        self.phase = phase;
        self.total = total;
        self.done = 0;
        self.current = current.to_string_lossy().to_string();
        self.emit();
    }

    fn add(&mut self, amount: u64, current: &Path) {
        self.done += amount;
        self.current = current.to_string_lossy().to_string();
        if self.phase.is_empty() {
            return;
        }
        if self.last_emit.elapsed() >= std::time::Duration::from_millis(100) {
            self.emit();
        }
    }

    fn emit(&self) {
        if self.phase.is_empty() {
            return;
        }
        // writeln!, not println!: a reader that went away (the queue
        // runner, say) must not panic the work over a progress line.
        let mut out = std::io::stdout().lock();
        let _ = writeln!(
            out,
            "PROGRESS {{\"done\":{},\"total\":{},\"phase\":{},\"current\":{}}}",
            self.done,
            self.total,
            jstr(self.phase),
            jstr(&self.current)
        );
        let _ = out.flush();
    }

    fn finish(&mut self) {
        self.emit();
    }
}

/// The answer of an unpacking tool that was run while its work was
/// watched. It holds the same three things as a finished process, so that
/// the words of a failure can be read the same way.
struct ToolRun {
    status: std::process::ExitStatus,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
}

/// The bytes and the files that an unpacking has written under a folder so
/// far. Links count as nothing, a link is written as a link.
fn written_so_far(dir: &Path) -> (u64, usize) {
    let mut bytes: u64 = 0;
    let mut files = 0;
    let read = match fs::read_dir(dir) {
        Ok(read) => read,
        Err(_) => return (0, 0),
    };
    for entry in read.flatten() {
        let path = entry.path();
        let meta = match fs::symlink_metadata(&path) {
            Ok(meta) => meta,
            Err(_) => continue,
        };
        if meta.file_type().is_symlink() {
            continue;
        }
        if meta.is_dir() {
            let (inside, count) = written_so_far(&path);
            bytes = bytes.saturating_add(inside);
            files += count;
        } else if meta.is_file() {
            bytes = bytes.saturating_add(meta.len());
            files += 1;
        }
    }
    (bytes, files)
}

/// The file that the unpacking tool is writing, as its own output tells it.
/// Every tool says it in its own way: 7z with "-bb1" behind the percentage,
/// unzip behind "inflating:", tar with "-v" as the name alone.
fn current_extract_name(text: &str, kind: &str) -> Option<String> {
    for raw in text.split(['\n', '\r']).rev() {
        // 7z redraws its percentage line with backspaces.
        let clean = raw.replace('\u{8}', " ");
        let line = clean.trim();
        if line.is_empty() {
            continue;
        }
        let name = if kind == "zip" {
            line.strip_prefix("inflating: ")
                .or_else(|| line.strip_prefix("extracting: "))
                .or_else(|| line.strip_prefix("creating: "))
        } else if kind == "tar" || kind.starts_with("tar.") {
            if line.starts_with("tar:") {
                None
            } else {
                Some(line)
            }
        } else if let Some(rest) = line.strip_prefix("- ") {
            Some(rest)
        } else {
            // The percentage and the name stand on one line.
            line.find(" - ").map(|at| &line[at + 3..])
        };
        if let Some(name) = name {
            let name = name.trim();
            if !name.is_empty() {
                return Some(name.to_string());
            }
        }
    }
    None
}

/// The name of a file in hand without the private folder the unpacking
/// writes into. unzip names the whole path, 7z and tar only the name in the
/// archive.
fn shown_name(name: &str, dest_dir: &Path) -> String {
    let folder = dest_dir.to_string_lossy();
    let folder = folder.trim_end_matches('/');
    let name = name.strip_prefix(folder).unwrap_or(name);
    name.trim_start_matches('/').to_string()
}

/// Tell how far an unpacking has come: the bytes written, the files written
/// and the file in hand. The line is printed ahead of the answer that ends
/// the command, as the lines of a copy are.
fn emit_extract_progress(
    done: u64,
    total: u64,
    files_done: usize,
    files_total: usize,
    current: &str,
) {
    emit_progress("extract", done, total, files_done, files_total, current);
}

/// One progress line for the window, whatever the work is called.
fn emit_progress(
    phase: &str,
    done: u64,
    total: u64,
    files_done: usize,
    files_total: usize,
    current: &str,
) {
    // writeln!, not println!: a reader that went away (the queue
    // runner, say) must not panic the extraction over this line.
    let mut out = std::io::stdout().lock();
    let _ = writeln!(
        out,
        "PROGRESS {{\"done\":{},\"total\":{},\"phase\":{},\"current\":{},\"files_done\":{},\"files_total\":{}}}",
        done,
        total,
        jstr(phase),
        jstr(current),
        files_done,
        files_total
    );
    let _ = out.flush();
}

/// The bytes and the number of files that an unpacking of `names` will
/// write. An empty list of names means every file of the archive. When the
/// listing cannot be read, the work goes on without a total.
fn extraction_totals(
    archive: &Path,
    kind: &str,
    names: &[String],
    password: Option<&str>,
) -> (u64, usize) {
    let entries = match archive::entries_with_password(archive, kind, password) {
        Ok(entries) => entries,
        Err(_) => return (0, names.len()),
    };
    let mut bytes = 0u64;
    let mut files = 0usize;
    for entry in &entries {
        if entry.dir {
            continue;
        }
        if !names.is_empty() && !names.iter().any(|name| name == &entry.name) {
            continue;
        }
        bytes = bytes.saturating_add(entry.size);
        files += 1;
    }
    if files == 0 {
        files = names.len();
    }
    (bytes, files)
}

/// Run an unpacking tool while telling how far its work has come. The
/// output of the tool is read as it comes, so that the file in hand can be
/// named, and the folder it writes into is looked at for the bytes.
fn run_extract_tool(
    command: &mut Command,
    dest_dir: &Path,
    total_bytes: u64,
    files_total: usize,
    kind: &str,
    what: &str,
) -> Result<ToolRun, String> {
    run_extract_tool_with_input(command, dest_dir, total_bytes, files_total, kind, what, None)
}

fn run_extract_tool_with_input(
    command: &mut Command,
    dest_dir: &Path,
    total_bytes: u64,
    files_total: usize,
    kind: &str,
    what: &str,
    input: Option<Vec<u8>>,
) -> Result<ToolRun, String> {
    run_tool_polling_with_input(command, what, "extract", total_bytes, files_total, &|text| {
        let name = current_extract_name(text, kind);
        let (done, files_done) = written_so_far(dest_dir);
        (done, files_done, shown_name(&name.unwrap_or_default(), dest_dir))
    }, input)
}

/// Runs a tool while its output is watched, telling the window how far
/// the work has come. `report` reads the words gathered so far and says
/// the bytes done, the files done and the name in hand. With words for
/// the tool's standard input, a 7z password is fed that way (where 7z
/// asks for one), so it never stands in the process list.
#[allow(clippy::too_many_arguments)]
fn run_tool_polling_with_input(
    command: &mut Command,
    what: &str,
    phase: &str,
    total_bytes: u64,
    files_total: usize,
    report: &dyn Fn(&str) -> (u64, usize, String),
    input: Option<Vec<u8>>,
) -> Result<ToolRun, String> {
    use std::io::Write as _;
    command
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let mut child = command
        .spawn()
        .map_err(|e| format!("{} is not available: {}", what, e))?;
    if let Some(bytes) = input {
        if let Some(mut stdin) = child.stdin.take() {
            std::thread::spawn(move || {
                let _ = stdin.write_all(&bytes);
            });
        }
    }
    let out = Arc::new(Mutex::new(Vec::<u8>::new()));
    let err = Arc::new(Mutex::new(Vec::<u8>::new()));
    let read_into = |pipe: Option<std::process::ChildStdout>,
                     into: Arc<Mutex<Vec<u8>>>|
     -> Option<std::thread::JoinHandle<()>> {
        pipe.map(|mut pipe| {
            std::thread::spawn(move || {
                let mut buf = [0u8; 8192];
                loop {
                    match pipe.read(&mut buf) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => {
                            let mut text = into.lock().unwrap();
                            text.extend_from_slice(&buf[..n]);
                            // A very long list of names would grow without
                            // an end; the last words are the ones a failure
                            // is told in.
                            if text.len() > 512 * 1024 {
                                let cut = text.len() - 512 * 1024;
                                text.drain(..cut);
                            }
                        }
                    }
                }
            })
        })
    };
    let out_thread = read_into(child.stdout.take(), out.clone());
    // The error pipe has a type of its own; the same reader is written
    // out for it with a small bridge.
    let err_thread = child.stderr.take().map(|mut pipe| {
        let into = err.clone();
        std::thread::spawn(move || {
            let mut buf = [0u8; 8192];
            loop {
                match pipe.read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        let mut text = into.lock().unwrap();
                        text.extend_from_slice(&buf[..n]);
                        if text.len() > 512 * 1024 {
                            let cut = text.len() - 512 * 1024;
                            text.drain(..cut);
                        }
                    }
                }
            }
        })
    });
    let mut last_emit = std::time::Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {}
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!("{}: {}", what, e));
            }
        }
        std::thread::sleep(std::time::Duration::from_millis(80));
        if last_emit.elapsed() >= std::time::Duration::from_millis(250) {
            last_emit = std::time::Instant::now();
            let (done, files_done, name) = {
                let text = out.lock().unwrap();
                report(&String::from_utf8_lossy(&text))
            };
            emit_progress(phase, done, total_bytes, files_done, files_total, &name);
        }
    }
    let status = child
        .wait()
        .map_err(|e| format!("{}: {}", what, e))?;
    if let Some(thread) = out_thread {
        let _ = thread.join();
    }
    if let Some(thread) = err_thread {
        let _ = thread.join();
    }
    let stdout = out.lock().unwrap().clone();
    let stderr = err.lock().unwrap().clone();
    let (done, files_done, name) = report(&String::from_utf8_lossy(&stdout));
    emit_progress(phase, done, total_bytes, files_done, files_total, &name);
    Ok(ToolRun {
        status,
        stdout,
        stderr,
    })
}

/// One thing that goes into an archive: its name in the archive, the
/// bytes it holds and whether it is a folder.
#[derive(Clone)]
struct PackEntry {
    name: String,
    size: u64,
    dir: bool,
}

/// Every file and folder of a thing that is packed, under the name it
/// will have in the archive.
fn collect_pack_entries(path: &Path, member: &str, out: &mut Vec<PackEntry>) {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(_) => return,
    };
    let kind = meta.file_type();
    if kind.is_dir() {
        out.push(PackEntry {
            name: format!("{}/", member),
            size: 0,
            dir: true,
        });
        if let Ok(read) = fs::read_dir(path) {
            let mut children: Vec<PathBuf> =
                read.flatten().map(|entry| entry.path()).collect();
            children.sort();
            for child in children {
                let name = child
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_default();
                if !name.is_empty() {
                    collect_pack_entries(&child, &format!("{}/{}", member, name), out);
                }
            }
        }
    } else if kind.is_file() {
        out.push(PackEntry {
            name: member.to_string(),
            size: meta.len(),
            dir: false,
        });
    } else {
        // A link or something else is stored as it is, with no bytes.
        out.push(PackEntry {
            name: member.to_string(),
            size: 0,
            dir: false,
        });
    }
}

/// What a packing tool said, read as the work in hand for one run: the
/// bytes this run has proved, its files, and the name now being packed.
/// The naming of the entries is the archive's own, so the words of the
/// tool can be matched against them.
fn compress_report(
    text: &str,
    entries: &[PackEntry],
    group_total: u64,
    base_done: u64,
    base_files: usize,
) -> (u64, usize, String) {
    // The 7z percent lines overwrite and erase themselves with
    // backspaces, so each piece between backspaces is read as it was
    // written. The other tools put one name per line.
    let mut seen = vec![false; entries.len()];
    let mut current = String::new();
    let mut percent: u64 = 0;
    for raw_line in text.split('\n') {
        for piece in raw_line.split('\u{8}') {
            let line = piece.trim();
            if line.is_empty() {
                continue;
            }
            let mut candidate: Option<String> = None;
            // The 7z form: "39% 1 + sub/big.bin".
            if let Some(pos) = line.rfind("+ ") {
                let before = &line[..pos];
                if let Some(ppos) = before.rfind('%') {
                    let digits: String = before[..ppos]
                        .chars()
                        .rev()
                        .take_while(|c| c.is_ascii_digit())
                        .collect::<String>()
                        .chars()
                        .rev()
                        .collect();
                    if let Ok(p) = digits.parse::<u64>() {
                        percent = percent.max(p);
                    }
                    candidate = Some(line[pos + 2..].trim().to_string());
                }
            }
            if candidate.is_none() {
                if let Some(rest) = line.strip_prefix("adding: ") {
                    candidate = Some(rest.split(" (").next().unwrap_or(rest).trim().to_string());
                } else if let Some(rest) = line.strip_prefix("Adding ") {
                    candidate = Some(rest.trim().trim_end_matches(" OK").to_string());
                } else {
                    candidate = Some(line.to_string());
                }
            }
            let cand = candidate.unwrap();
            for (index, entry) in entries.iter().enumerate() {
                if entry.name == cand
                    || entry.name == format!("{}/", cand)
                    || cand == entry.name.trim_end_matches('/')
                {
                    seen[index] = true;
                    current = entry.name.trim_end_matches('/').to_string();
                }
            }
        }
    }
    let mut done = base_done;
    let mut files = base_files;
    for (index, entry) in entries.iter().enumerate() {
        if seen[index] {
            done += entry.size;
            if !entry.dir {
                files += 1;
            }
        }
    }
    if percent > 0 && group_total > 0 {
        let by_percent = base_done + group_total * percent / 100;
        if by_percent > done {
            done = by_percent;
        }
    }
    (done, files, current)
}

/// Packs with one tool run, telling the window how far it has come.
fn run_pack_tool(
    command: &mut Command,
    entries: &[PackEntry],
    base_done: u64,
    base_files: usize,
    total: u64,
    files_total: usize,
    what: &str,
) -> Result<(), String> {
    run_pack_tool_with_input(
        command, entries, base_done, base_files, total, files_total, what, None,
    )
}

/// As `run_pack_tool`, with words for the tool's standard input (a 7z
/// password, fed instead of standing in the process list).
#[allow(clippy::too_many_arguments)]
fn run_pack_tool_with_input(
    command: &mut Command,
    entries: &[PackEntry],
    base_done: u64,
    base_files: usize,
    total: u64,
    files_total: usize,
    what: &str,
    input: Option<Vec<u8>>,
) -> Result<(), String> {
    let group_total: u64 = entries.iter().map(|entry| entry.size).sum();
    let run = run_tool_polling_with_input(
        command,
        what,
        "compress",
        total,
        files_total,
        &|text| compress_report(text, entries, group_total, base_done, base_files),
        input,
    )?;
    if !run.status.success() {
        return Err(tool_error_message(&run.stdout, &run.stderr, what));
    }
    Ok(())
}

/// The entries of the things packed in one run of a tool.
fn pack_entries_of(by_base: &[(String, Vec<PackEntry>)], names: &[String]) -> Vec<PackEntry> {
    let mut out = Vec::new();
    for (base, entries) in by_base {
        if names.iter().any(|name| name == base) {
            out.extend(entries.iter().cloned());
        }
    }
    out
}

/// The bytes of every file inside an entry, links counted as nothing: a
/// link is copied as a link, not by the bytes it points at.
fn tree_bytes(path: &Path) -> u64 {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(_) => return 0,
    };
    if meta.file_type().is_symlink() {
        return 0;
    }
    if meta.is_dir() {
        let mut bytes: u64 = 0;
        if let Ok(entries) = fs::read_dir(path) {
            for entry in entries.flatten() {
                bytes = bytes.saturating_add(tree_bytes(&entry.path()));
            }
        }
        bytes
    } else if meta.is_file() {
        meta.len()
    } else {
        0
    }
}

fn copy_file_counted(from: &Path, to: &Path, reporter: &mut ProgressReporter) -> Result<(), String> {
    use std::io::{Read, Write};
    // A sparse file is copied with its holes kept: reading it byte by
    // byte would write the zeros out in full.
    if let Ok(meta) = fs::metadata(from) {
        use std::os::unix::fs::MetadataExt;
        if meta.is_file() && meta.len() > 0 && meta.blocks() * 512 < meta.len() {
            let copied = Command::new("cp")
                .arg("--sparse=always")
                .arg(from)
                .arg(to)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|status| status.success())
                .unwrap_or(false);
            if copied {
                let perms = meta.permissions().mode() & 0o7777;
                let _ = fs::set_permissions(to, fs::Permissions::from_mode(perms));
                reporter.add(meta.len(), from);
                return Ok(());
            }
        }
    }
    let mut input = fs::File::open(from).map_err(|e| format!("{}: {}", from.display(), e))?;
    let mut output = fs::File::create(to).map_err(|e| format!("{}: {}", to.display(), e))?;
    let mut buffer = [0u8; 262144];
    loop {
        let read = input
            .read(&mut buffer)
            .map_err(|e| format!("{}: {}", from.display(), e))?;
        if read == 0 {
            break;
        }
        output
            .write_all(&buffer[..read])
            .map_err(|e| format!("{}: {}", to.display(), e))?;
        reporter.add(read as u64, from);
    }
    let perms = fs::symlink_metadata(from)
        .map(|m| m.permissions().mode() & 0o7777)
        .unwrap_or(0o644);
    let _ = fs::set_permissions(to, fs::Permissions::from_mode(perms));
    Ok(())
}

fn copy_recursive(from: &Path, to: &Path, reporter: &mut ProgressReporter) -> Result<(), String> {
    let meta = fs::symlink_metadata(from).map_err(|e| format!("{}: {}", from.display(), e))?;
    if meta.file_type().is_symlink() {
        let target = fs::read_link(from).map_err(|e| format!("{}: {}", from.display(), e))?;
        std::os::unix::fs::symlink(target, to).map_err(|e| format!("{}: {}", to.display(), e))?;
        return Ok(());
    }
    if meta.is_dir() {
        fs::create_dir_all(to).map_err(|e| format!("{}: {}", to.display(), e))?;
        let rd = fs::read_dir(from).map_err(|e| format!("{}: {}", from.display(), e))?;
        for item in rd {
            let item = item.map_err(|e| format!("{}: {}", from.display(), e))?;
            copy_recursive(&item.path(), &to.join(item.file_name()), reporter)?;
        }
        let perms = meta.permissions().mode() & 0o7777;
        let _ = fs::set_permissions(to, fs::Permissions::from_mode(perms));
        Ok(())
    } else if meta.is_file() {
        copy_file_counted(from, to, reporter)
    } else if meta.file_type().is_fifo() {
        // A FIFO holds no bytes of its own: reading one would wait for a
        // writer forever. The pipe itself is made again instead.
        let status = Command::new("mkfifo")
            .arg(to)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map_err(|e| format!("{}: {}", to.display(), e))?;
        if !status.success() {
            return Err(format!("{} could not be made as a pipe", to.display()));
        }
        let perms = meta.permissions().mode() & 0o7777;
        let _ = fs::set_permissions(to, fs::Permissions::from_mode(perms));
        Ok(())
    } else {
        Err(format!(
            "{} is a special file and cannot be copied",
            from.display()
        ))
    }
}

pub(crate) fn entry_exists(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok()
}

/// Tools that read a file would wait forever on a pipe or a device, so the
/// special files are turned away before a tool is started on them.
pub(crate) fn require_regular_file(path: &Path) -> Result<(), String> {
    let meta = fs::metadata(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if !meta.is_file() {
        return Err(format!("{} is not a regular file", path.display()));
    }
    Ok(())
}

fn remove_entry(path: &Path) -> Result<(), String> {
    let meta = fs::symlink_metadata(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        fs::remove_dir_all(path).map_err(|e| format!("{}: {}", path.display(), e))
    } else {
        fs::remove_file(path).map_err(|e| format!("{}: {}", path.display(), e))
    }
}


/// Takes an entry away piece by piece, so the bytes that were there can
/// be counted while it happens.
fn remove_recursive(path: &Path, reporter: &mut ProgressReporter) -> Result<(), String> {
    let meta = fs::symlink_metadata(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        // A folder that cannot be written to cannot be emptied either.
        if meta.permissions().mode() & 0o200 == 0 {
            let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o700));
        }
        let entries = fs::read_dir(path).map_err(|e| format!("{}: {}", path.display(), e))?;
        for item in entries {
            let item = item.map_err(|e| format!("{}: {}", path.display(), e))?;
            remove_recursive(&item.path(), reporter)?;
        }
        fs::remove_dir(path).map_err(|e| format!("{}: {}", path.display(), e))
    } else {
        let length = if meta.is_file() { meta.len() } else { 0 };
        fs::remove_file(path).map_err(|e| format!("{}: {}", path.display(), e))?;
        reporter.add(length, path);
        Ok(())
    }
}

fn canonical_candidate(path: &Path) -> Result<PathBuf, String> {
    if let Ok(path) = fs::canonicalize(path) {
        return Ok(path);
    }
    let mut missing = Vec::new();
    let mut ancestor = path;
    while !ancestor.exists() {
        let name = ancestor
            .file_name()
            .ok_or_else(|| format!("cannot resolve {}", path.display()))?;
        missing.push(name.to_os_string());
        ancestor = ancestor
            .parent()
            .ok_or_else(|| format!("cannot resolve {}", path.display()))?;
    }
    let mut resolved =
        fs::canonicalize(ancestor).map_err(|e| format!("{}: {}", ancestor.display(), e))?;
    for component in missing.iter().rev() {
        resolved.push(component);
    }
    Ok(resolved)
}

fn ensure_not_inside_source(from: &Path, target: &Path) -> Result<(), String> {
    let source_meta =
        fs::symlink_metadata(from).map_err(|e| format!("{}: {}", from.display(), e))?;
    if !source_meta.is_dir() || source_meta.file_type().is_symlink() {
        return Ok(());
    }
    let source = fs::canonicalize(from).map_err(|e| format!("{}: {}", from.display(), e))?;
    let target = canonical_candidate(target)?;
    if target.starts_with(&source) {
        return Err(format!(
            "cannot transfer a directory into itself or one of its subdirectories: {}",
            target.display()
        ));
    }
    Ok(())
}

static TEMP_SEQUENCE: AtomicU64 = AtomicU64::new(0);

/// A temporary path beside `target`, made right away and privately, so
/// that no other process can put its own file (or a link) where the work
/// that follows expects empty ground. Callers that pass the path to a
/// tool write through the file that is already there; callers that need
/// the path itself empty take it away first (see `reserve_temp_dir`).
pub(crate) fn sibling_temp(target: &Path, label: &str) -> Result<PathBuf, String> {
    let parent = target.parent().unwrap_or_else(|| Path::new("."));
    let name = target
        .file_name()
        .ok_or_else(|| format!("{} has no file name", target.display()))?
        .to_string_lossy();
    for _ in 0..100 {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let candidate = parent.join(format!(
            ".{}.batik-{}-{}-{}",
            name,
            label,
            std::process::id(),
            sequence
        ));
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&candidate)
        {
            Ok(_) => return Ok(candidate),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(format!(
                    "could not create a temporary file beside {}: {}",
                    target.display(),
                    e
                ))
            }
        }
    }
    Err(format!(
        "could not create a temporary path beside {}",
        target.display()
    ))
}

/// A fresh private folder beside `target`, made atomically with mkdir.
fn sibling_temp_dir(target: &Path, label: &str) -> Result<PathBuf, String> {
    let parent = target.parent().unwrap_or_else(|| Path::new("."));
    let name = target
        .file_name()
        .ok_or_else(|| format!("{} has no file name", target.display()))?
        .to_string_lossy();
    for _ in 0..100 {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let candidate = parent.join(format!(
            ".{}.batik-{}-{}-{}",
            name,
            label,
            std::process::id(),
            sequence
        ));
        match fs::create_dir(&candidate) {
            Ok(()) => {
                let _ = fs::set_permissions(&candidate, fs::Permissions::from_mode(0o700));
                return Ok(candidate);
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(format!(
                    "could not create a temporary folder beside {}: {}",
                    target.display(),
                    e
                ))
            }
        }
    }
    Err(format!(
        "could not create a temporary folder beside {}",
        target.display()
    ))
}

/// A place beside the archive that keeps the ending of the archive. The
/// tools of the archives know the format from that ending, and the finished
/// archive is moved over the place the user chose.
/// Remove temporary archives that a process that is no longer there left
/// behind. A process that was killed cannot take its own half-made archive
/// away, and the hidden file would otherwise stay in the folder forever.
fn clean_stale_archive_temps(parent: &Path) {
    let items = match fs::read_dir(parent) {
        Ok(items) => items,
        Err(_) => return,
    };
    for item in items.flatten() {
        let name = item.file_name();
        let name = name.to_string_lossy();
        let rest = match name.strip_prefix(".batik-archive-") {
            Some(rest) => rest,
            None => continue,
        };
        let pid = match rest.split_once('-') {
            Some((pid, _)) => match pid.parse::<u32>() {
                Ok(pid) => pid,
                Err(_) => continue,
            },
            None => continue,
        };
        // The process that made the file is still there, the file may be
        // its archive in the making. Only the dead are cleaned up.
        if Path::new("/proc").join(pid.to_string()).exists() {
            continue;
        }
        let _ = fs::remove_file(item.path());
    }
}

fn archive_temp(target: &Path, format: &str) -> Result<PathBuf, String> {
    let parent = target.parent().unwrap_or_else(|| Path::new("."));
    clean_stale_archive_temps(parent);
    // The ending follows the chosen format, not the name the user typed.
    // The tools add their own ending to a name that has none, and then the
    // finished archive would not be at the place this work expects.
    let suffix = match format {
        "tar" => ".tar",
        "tar.gz" => ".tar.gz",
        "tar.bz2" => ".tar.bz2",
        "tar.xz" => ".tar.xz",
        "zip" => ".zip",
        "7z" => ".7z",
        "rar" => ".rar",
        _ => "",
    };
    for _ in 0..100 {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let candidate = parent.join(format!(
            ".batik-archive-{}-{}{}",
            std::process::id(),
            sequence,
            suffix
        ));
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&candidate)
        {
            Ok(_) => return Ok(candidate),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(format!(
                    "could not create a temporary archive beside {}: {}",
                    target.display(),
                    e
                ))
            }
        }
    }
    Err(format!(
        "could not create a temporary archive beside {}",
        target.display()
    ))
}

/// A temporary archive that is taken away when the work ends, whether the
/// tool failed or the function returned early. After a successful rename
/// the temporary name no longer exists, so this stays quiet then.
struct TemporaryArchive(PathBuf);

impl Drop for TemporaryArchive {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// One change made by a queued transfer, kept so that the work can be
/// taken back until the user presses Finish.
#[derive(Clone)]
enum UndoOp {
    Remove(PathBuf),
    Restore(PathBuf, PathBuf),
}

fn undo_manifest_path(root: &Path, job_id: &str, index: usize) -> PathBuf {
    root.join("undo").join(job_id).join(format!("{}.json", index))
}

fn render_undo_ops(ops: &[UndoOp]) -> String {
    let items: Vec<String> = ops
        .iter()
        .map(|op| match op {
            UndoOp::Remove(path) => format!(
                "{{\"op\":\"remove\",\"path\":{}}}",
                jstr(&path.to_string_lossy())
            ),
            UndoOp::Restore(path, backup) => format!(
                "{{\"op\":\"restore\",\"path\":{},\"backup\":{}}}",
                jstr(&path.to_string_lossy()),
                jstr(&backup.to_string_lossy())
            ),
        })
        .collect();
    format!("[{}]", items.join(","))
}

fn write_undo_manifest(path: &Path, ops: &[UndoOp]) -> Result<(), String> {
    write_private_file(path, &render_undo_ops(ops))
}

fn read_undo_manifest(path: &Path) -> Result<Vec<UndoOp>, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    let value = json_parse(&text).ok_or_else(|| format!("{}: bad undo record", path.display()))?;
    let J::Arr(items) = value else {
        return Err(format!("{}: bad undo record", path.display()));
    };
    let mut ops = Vec::new();
    for item in items {
        let op = jget_text(&item, "op");
        let path = PathBuf::from(jget_text(&item, "path"));
        if path.as_os_str().is_empty() {
            return Err(format!("{}: bad undo record", path.display()));
        }
        match op.as_str() {
            "remove" => ops.push(UndoOp::Remove(path)),
            "restore" => {
                let backup = PathBuf::from(jget_text(&item, "backup"));
                if backup.as_os_str().is_empty() {
                    return Err(format!("{}: bad undo record", path.display()));
                }
                ops.push(UndoOp::Restore(path, backup));
            }
            _ => return Err(format!("{}: bad undo record", path.display())),
        }
    }
    Ok(ops)
}

fn remove_undo_entry(path: &Path) -> Result<(), String> {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(format!("{}: {}", path.display(), e)),
    };
    if meta.is_dir() && !meta.file_type().is_symlink() {
        if meta.permissions().mode() & 0o700 != 0o700 {
            let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o700));
        }
        let entries = fs::read_dir(path).map_err(|e| format!("{}: {}", path.display(), e))?;
        for item in entries {
            let item = item.map_err(|e| format!("{}: {}", path.display(), e))?;
            remove_undo_entry(&item.path())?;
        }
        fs::remove_dir(path).map_err(|e| format!("{}: {}", path.display(), e))
    } else {
        fs::remove_file(path).map_err(|e| format!("{}: {}", path.display(), e))
    }
}

/// Put the places back the way they were before the transfers of one job.
fn apply_undo_ops(ops: &[UndoOp]) -> Result<(), String> {
    for op in ops.iter().rev() {
        match op {
            UndoOp::Remove(path) => remove_undo_entry(path)?,
            UndoOp::Restore(path, backup) => {
                if entry_exists(backup) {
                    if entry_exists(path) {
                        remove_undo_entry(path)?;
                    }
                    if let Some(parent) = path.parent() {
                        fs::create_dir_all(parent)
                            .map_err(|e| format!("{}: {}", parent.display(), e))?;
                    }
                    fs::rename(backup, path)
                        .map_err(|e| format!("{}: {}", path.display(), e))?;
                } else if !entry_exists(path) {
                    return Err(format!(
                        "{} cannot be restored: its saved copy is gone",
                        path.display()
                    ));
                }
            }
        }
    }
    Ok(())
}

fn undo_job(root: &Path, job_id: &str) -> Result<(), String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let dir = root.join("undo").join(job_id);
    if !entry_exists(&dir) {
        return Ok(());
    }
    let mut manifests: Vec<PathBuf> = fs::read_dir(&dir)
        .map_err(|e| format!("{}: {}", dir.display(), e))?
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().map(|e| e == "json").unwrap_or(false))
        .collect();
    manifests.sort();
    let mut all = Vec::new();
    for manifest in manifests {
        all.extend(read_undo_manifest(&manifest)?);
    }
    apply_undo_ops(&all)?;
    fs::remove_dir_all(&dir).map_err(|e| format!("{}: {}", dir.display(), e))?;
    let _ = fs::remove_dir(root.join("undo"));
    Ok(())
}

fn finish_job_undo(root: &Path, job_id: &str) -> Result<(), String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let dir = root.join("undo").join(job_id);
    if !entry_exists(&dir) {
        return Ok(());
    }
    for entry in fs::read_dir(&dir)
        .map_err(|e| format!("{}: {}", dir.display(), e))?
        .flatten()
    {
        let manifest = entry.path();
        if manifest.extension().map(|e| e == "json").unwrap_or(false) {
            for op in read_undo_manifest(&manifest)? {
                if let UndoOp::Restore(_, backup) = op {
                    remove_undo_entry(&backup)?;
                }
            }
            let _ = fs::remove_file(&manifest);
        }
    }
    let _ = fs::remove_dir_all(&dir);
    let _ = fs::remove_dir(root.join("undo"));
    Ok(())
}

fn install_staged(
    staged: &Path,
    target: &Path,
    overwrite: bool,
) -> Result<Option<PathBuf>, String> {
    let backup = if entry_exists(target) {
        if !overwrite {
            return Err(format!("{} already exists", target.display()));
        }
        let backup = sibling_temp(target, "backup")?;
        // The name is reserved; the file that is replaced takes it.
        fs::remove_file(&backup).map_err(|e| format!("{}: {}", backup.display(), e))?;
        fs::rename(target, &backup).map_err(|e| format!("{}: {}", target.display(), e))?;
        Some(backup)
    } else {
        None
    };
    if let Err(error) = fs::rename(staged, target) {
        if let Some(backup_path) = backup.as_ref() {
            let _ = fs::rename(backup_path, target);
        }
        return Err(format!("{}: {}", target.display(), error));
    }
    Ok(backup)
}

/// Put the contents of a folder into a folder that is already there. Files
/// with the same name are replaced one by one; the files that only the
/// destination holds stay.
fn merge_directory(
    from: &Path,
    target: &Path,
    reporter: &mut ProgressReporter,
    mut undo: Option<&mut Vec<UndoOp>>,
) -> Result<(), String> {
    let entries = fs::read_dir(from).map_err(|e| format!("{}: {}", from.display(), e))?;
    for item in entries {
        let item = item.map_err(|e| format!("{}: {}", from.display(), e))?;
        let src = item.path();
        let dst = target.join(item.file_name());
        let src_is_dir = fs::symlink_metadata(&src)
            .map(|m| m.is_dir())
            .unwrap_or(false);
        let dst_is_dir = fs::symlink_metadata(&dst)
            .map(|m| m.is_dir())
            .unwrap_or(false);
        if src_is_dir && dst_is_dir {
            merge_directory(&src, &dst, reporter, undo.as_deref_mut())?;
            continue;
        }
        let keep = undo.is_some();
        let backup = copy_to_target(&src, &dst, true, reporter, undo.as_deref_mut())?;
        if let Some(backup) = backup {
            if !keep {
                // The file is in its place. A backup that cannot be removed is
                // a leftover only, it must not stop the merge.
                let _ = remove_entry(&backup);
            }
        }
    }
    Ok(())
}

fn copy_to_target(
    from: &Path,
    target: &Path,
    overwrite: bool,
    reporter: &mut ProgressReporter,
    mut undo: Option<&mut Vec<UndoOp>>,
) -> Result<Option<PathBuf>, String> {
    ensure_not_inside_source(from, target)?;
    if entry_exists(target) && !overwrite {
        return Err(format!("{} already exists", target.display()));
    }
    // Two real folders with the same name are merged, not replaced as a
    // whole. A link that points at a folder is not a folder here: it is
    // replaced as before, so that it cannot lead the merge elsewhere.
    let from_is_dir = fs::symlink_metadata(from)
        .map(|m| m.is_dir())
        .unwrap_or(false);
    let target_is_dir = fs::symlink_metadata(target)
        .map(|m| m.is_dir())
        .unwrap_or(false);
    if entry_exists(target) && overwrite && from_is_dir && target_is_dir {
        merge_directory(from, target, reporter, undo.as_deref_mut())?;
        return Ok(None);
    }
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    // An item that is not there yet is copied straight to its name, so
    // that it is seen in the destination while it is still arriving and
    // fills up in the open. The place did not exist before, so a failure
    // may take the half-made item away again. An item that replaces what
    // is there still goes through the staged copy below, whose backup can
    // be put back when the replacing copy fails.
    if !entry_exists(target) {
        return match copy_recursive(from, target, reporter) {
            Ok(()) => {
                if let Some(ops) = undo.as_deref_mut() {
                    ops.push(UndoOp::Remove(target.to_path_buf()));
                }
                Ok(None)
            }
            Err(error) => {
                if entry_exists(target) {
                    let _ = remove_entry(target);
                }
                Err(error)
            }
        };
    }
    let staged = sibling_temp(target, "copy")?;
    // The name is reserved by the empty file; the copy makes its own
    // place there (a folder, a link), free of what was beside the target.
    fs::remove_file(&staged).map_err(|e| format!("{}: {}", staged.display(), e))?;
    if let Err(error) = copy_recursive(from, &staged, reporter) {
        if entry_exists(&staged) {
            let _ = remove_entry(&staged);
        }
        return Err(error);
    }
    match install_staged(&staged, target, overwrite) {
        Ok(backup) => {
            if let (Some(ops), Some(saved)) = (undo.as_deref_mut(), backup.as_ref()) {
                ops.push(UndoOp::Restore(target.to_path_buf(), saved.clone()));
            }
            Ok(backup)
        }
        Err(error) => {
            if entry_exists(&staged) {
                let _ = remove_entry(&staged);
            }
            Err(error)
        }
    }
}

/// The file a transfer ends up in. The destination is a directory, the file
/// keeps its name, a destination that is a file is the target itself.
fn transfer_target(src: &str, dst: &str) -> Result<(PathBuf, PathBuf), String> {
    let from = PathBuf::from(src);
    let to = PathBuf::from(dst);
    if !entry_exists(&from) {
        return Err(format!("{} does not exist", from.display()));
    }
    let target = match fs::metadata(&to) {
        Ok(meta) if meta.is_dir() => to.join(from.file_name().unwrap_or_default()),
        Ok(_) => to.clone(),
        Err(_) => {
            // A destination that is not there is not a directory, every file
            // would end up in the same place and overwrite the one before.
            return Err(format!(
                "{} does not exist, it has to be a directory",
                to.display()
            ));
        }
    };
    Ok((from, target))
}

fn cmd_transfer_check(sources: &[String], dst: &str) -> Result<String, String> {
    let mut conflicts = Vec::new();
    let mut targets = Vec::new();
    // Two sources landing on the same target would silently overwrite
    // each other when the work runs with --overwrite: a duplicate is
    // a conflict, not its own success.
    let mut seen: std::collections::HashSet<std::path::PathBuf> =
        std::collections::HashSet::new();
    for source in sources {
        let (from, target) = transfer_target(source, dst)?;
        if from != target {
            ensure_not_inside_source(&from, &target)?;
        }
        targets.push(jstr(&target.to_string_lossy()));
        if !seen.insert(target.clone()) || entry_exists(&target) {
            conflicts.push(jstr(&target.to_string_lossy()));
        }
    }
    Ok(format!(
        "{{\"ok\":true,\"conflicts\":[{}],\"targets\":[{}]}}",
        conflicts.join(","),
        targets.join(",")
    ))
}

fn cmd_copy_impl(
    src: &str,
    dst: &str,
    overwrite: bool,
    undo_manifest: Option<&Path>,
) -> Result<String, String> {
    let (from, target) = transfer_target(src, dst)?;
    if from == target {
        return Err(format!("cannot copy {} onto itself", from.display()));
    }
    ensure_not_inside_source(&from, &target)?;
    if entry_exists(&target) && !overwrite {
        return Err(format!("{} already exists", target.display()));
    }
    let mut reporter = ProgressReporter::new(tree_bytes(&from), "copy", &from);
    let mut undo = Vec::new();
    let undo_arg = if undo_manifest.is_some() { Some(&mut undo) } else { None };
    let backup = match copy_to_target(&from, &target, overwrite, &mut reporter, undo_arg) {
        Ok(backup) => backup,
        Err(error) => {
            if undo_manifest.is_some() {
                let _ = apply_undo_ops(&undo);
            }
            return Err(error);
        }
    };
    reporter.finish();
    if let Some(manifest) = undo_manifest {
        if let Err(error) = write_undo_manifest(manifest, &undo) {
            let _ = apply_undo_ops(&undo);
            return Err(error);
        }
    } else if let Some(backup) = backup {
        // The copy is done. A backup that cannot be removed is a leftover
        // only, it must not turn a good copy into a failure.
        let _ = remove_entry(&backup);
    }
    Ok(format!(
        "{{\"ok\":true,\"from\":{},\"to\":{}}}",
        jstr(&from.to_string_lossy()),
        jstr(&target.to_string_lossy())
    ))
}

fn cmd_copy(src: &str, dst: &str, overwrite: bool) -> Result<String, String> {
    cmd_copy_impl(src, dst, overwrite, None)
}

fn cmd_move_impl(
    src: &str,
    dst: &str,
    overwrite: bool,
    undo_manifest: Option<&Path>,
) -> Result<String, String> {
    let (from, target) = transfer_target(src, dst)?;
    if from == target {
        if let Some(manifest) = undo_manifest {
            write_undo_manifest(manifest, &[])?;
        }
        return Ok(format!(
            "{{\"ok\":true,\"from\":{},\"to\":{}}}",
            jstr(&from.to_string_lossy()),
            jstr(&target.to_string_lossy())
        ));
    }
    ensure_not_inside_source(&from, &target)?;
    if entry_exists(&target) && !overwrite {
        return Err(format!("{} already exists", target.display()));
    }
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    // A move is a copy that has finished completely before the source is
    // taken away. There is no shortcut: while the copy runs the source is
    // still whole, and only a finished copy at the destination earns the
    // right to remove it.
    let total = tree_bytes(&from);
    let mut reporter = ProgressReporter::new(total, "copy", &from);
    let mut undo = Vec::new();
    let undo_arg = if undo_manifest.is_some() { Some(&mut undo) } else { None };
    let backup = match copy_to_target(&from, &target, overwrite, &mut reporter, undo_arg) {
        Ok(backup) => backup,
        Err(error) => {
            if undo_manifest.is_some() {
                let _ = apply_undo_ops(&undo);
            }
            return Err(error);
        }
    };
    reporter.finish();
    if undo_manifest.is_none() {
        reporter.set_phase("remove", total, &from);
        if let Err(remove_error) = remove_recursive(&from, &mut reporter) {
            // Part of the source may already be gone. Taking the finished
            // destination away now would destroy the only complete copy, so
            // it is kept even though the move reports the removal failure.
            return Err(format!(
                "could not remove moved source {}: {}",
                from.display(),
                remove_error
            ));
        }
        reporter.finish();
        if let Some(backup) = backup {
            // The move is done. A backup that cannot be removed is a leftover
            // only, it must not turn a good move into a failure.
            let _ = remove_entry(&backup);
        }
        return Ok(format!(
            "{{\"ok\":true,\"from\":{},\"to\":{}}}",
            jstr(&from.to_string_lossy()),
            jstr(&target.to_string_lossy())
        ));
    }
    // With an undo record the source is kept beside itself under a hidden
    // name instead of being destroyed. A second move puts it back at once;
    // Finish lets the hidden copy go.
    let holding = match sibling_temp(&from, "undo") {
        Ok(path) => path,
        Err(error) => {
            let _ = apply_undo_ops(&undo);
            return Err(error);
        }
    };
    if let Err(error) = fs::remove_file(&holding) {
        let _ = apply_undo_ops(&undo);
        return Err(format!("{}: {}", holding.display(), error));
    }
    if let Err(error) = fs::rename(&from, &holding) {
        let _ = apply_undo_ops(&undo);
        return Err(format!("{}: {}", from.display(), error));
    }
    undo.push(UndoOp::Restore(from.clone(), holding));
    if let Some(manifest) = undo_manifest {
        if let Err(error) = write_undo_manifest(manifest, &undo) {
            let _ = apply_undo_ops(&undo);
            return Err(error);
        }
    }
    Ok(format!(
        "{{\"ok\":true,\"from\":{},\"to\":{}}}",
        jstr(&from.to_string_lossy()),
        jstr(&target.to_string_lossy())
    ))
}

fn cmd_move(src: &str, dst: &str, overwrite: bool) -> Result<String, String> {
    cmd_move_impl(src, dst, overwrite, None)
}

/// The place as the system sees it: a relative place is put under the
/// folder the helper was started in, and the parts that only stand for a
/// step of the way (".", "..") are taken out. None is returned when the
/// place cannot be worked out.
fn clean_path(target: &str) -> Option<PathBuf> {
    if target.is_empty() {
        return None;
    }
    let raw = PathBuf::from(target);
    let absolute = if raw.is_absolute() {
        raw
    } else {
        env::current_dir().ok()?.join(raw)
    };
    let mut out = PathBuf::from("/");
    for part in absolute.components() {
        match part {
            Component::RootDir | Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            Component::Normal(name) => out.push(name),
            Component::Prefix(_) => {}
        }
    }
    Some(out)
}

/// Is the place one where a drive is put on the tree? Emptying such a
/// place empties the drive that is put there, not a folder of the drive
/// that holds it.
fn is_mount_point(path: &Path) -> bool {
    if let Ok(text) = fs::read_to_string("/proc/self/mountinfo") {
        for line in text.lines() {
            let mut words = line.split(' ');
            if let Some(place) = words.nth(4) {
                if Path::new(&unescape_mount(place)) == path {
                    return true;
                }
            }
        }
        return false;
    }
    // Without the records of the system, a folder is a mount point when it
    // stands on another device than the folder that holds it.
    let meta = match fs::metadata(path) {
        Ok(meta) => meta,
        Err(_) => return false,
    };
    if !meta.is_dir() {
        return false;
    }
    match path.parent() {
        Some(parent) => match fs::metadata(parent) {
            Ok(parent_meta) => meta.dev() != parent_meta.dev(),
            Err(_) => false,
        },
        None => true,
    }
}

/// Why a place must never be taken away, whatever the program says. None
/// means that it is an ordinary place.
fn special_reason(target: &str) -> Option<&'static str> {
    let path = clean_path(target)?;
    if path == Path::new("/") {
        return Some("it is the root of the computer");
    }
    let home = env::var("HOME").unwrap_or_default();
    if !home.is_empty() {
        if let Some(home_path) = clean_path(&home) {
            if path == home_path {
                return Some("it is the home folder");
            }
        }
    }
    if is_mount_point(&path) {
        return Some("a drive is mounted there");
    }
    // A link can lead to one of these places. A link itself is only a mark
    // in the folder that holds it, it is judged by its own place. The
    // place is asked of the kernel as it was written: a ".." behind a
    // link steps out of the folder the link points at, not out of the
    // folder the link stands in, so cleaning the writing first would
    // judge a different place than the one that would be taken away.
    let raw = PathBuf::from(target);
    let written = if raw.is_absolute() {
        raw
    } else {
        match env::current_dir() {
            Ok(dir) => dir.join(raw),
            Err(_) => raw,
        }
    };
    let is_link = fs::symlink_metadata(&written)
        .map(|m| m.file_type().is_symlink())
        .unwrap_or(false);
    if !is_link {
        if let Ok(real) = fs::canonicalize(&written) {
            if real == Path::new("/") {
                return Some("it is the root of the computer");
            }
            if !home.is_empty() {
                let home_real =
                    fs::canonicalize(&home).unwrap_or_else(|_| PathBuf::from(&home));
                if real == home_real {
                    return Some("it is the home folder");
                }
            }
            if is_mount_point(&real) {
                return Some("a drive is mounted there");
            }
        }
    }
    None
}

fn cmd_delete_impl(target: &str, undo_manifest: Option<&Path>) -> Result<String, String> {
    if let Some(why) = special_reason(target) {
        return Err(format!("{} cannot be deleted: {}", target, why));
    }
    let path = PathBuf::from(target);
    let _meta = fs::symlink_metadata(&path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if let Some(manifest) = undo_manifest {
        let holding = sibling_temp(&path, "undo")?;
        fs::remove_file(&holding).map_err(|e| format!("{}: {}", holding.display(), e))?;
        if entry_exists(&holding) {
            return Err(format!("{} already exists", holding.display()));
        }
        fs::rename(&path, &holding).map_err(|e| format!("{}: {}", path.display(), e))?;
        let ops = vec![UndoOp::Restore(path.clone(), holding.clone())];
        if let Err(error) = write_undo_manifest(manifest, &ops) {
            let _ = fs::rename(&holding, &path);
            return Err(error);
        }
        return Ok(format!(
            "{{\"ok\":true,\"path\":{}}}",
            jstr(&path.to_string_lossy())
        ));
    }
    let mut reporter = ProgressReporter::new(tree_bytes(&path), "remove", &path);
    remove_recursive(&path, &mut reporter)?;
    reporter.finish();
    Ok(format!(
        "{{\"ok\":true,\"path\":{}}}",
        jstr(&path.to_string_lossy())
    ))
}

fn url_encode_path(path: &str) -> String {
    let mut out = String::new();
    for b in path.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' | b'/' => {
                out.push(b as char)
            }
            other => out.push_str(&format!("%{:02X}", other)),
        }
    }
    out
}

fn trash_root() -> PathBuf {
    let data = env::var("XDG_DATA_HOME").unwrap_or_else(|_| {
        format!(
            "{}/.local/share",
            env::var("HOME").unwrap_or_else(|_| "/".to_string())
        )
    });
    PathBuf::from(data).join("Trash")
}

fn cmd_trash(target: &str) -> Result<String, String> {
    if let Some(why) = special_reason(target) {
        return Err(format!("{} cannot be put in the trash: {}", target, why));
    }
    let path = PathBuf::from(target);
    if !entry_exists(&path) {
        return Err(format!("{} does not exist", path.display()));
    }
    let root = trash_root();
    let files = root.join("files");
    let info = root.join("info");
    fs::create_dir_all(&files).map_err(|e| format!("{}: {}", files.display(), e))?;
    fs::create_dir_all(&info).map_err(|e| format!("{}: {}", info.display(), e))?;
    // What is put in the trash is private, nobody else may look into it.
    for dir in [&root, &files, &info] {
        let _ = fs::set_permissions(dir, fs::Permissions::from_mode(0o700));
    }

    let base = path
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "item".into());
    let mut unique = base.clone();
    let mut counter = 1;
    while entry_exists(&files.join(&unique))
        || entry_exists(&info.join(format!("{}.trashinfo", unique)))
    {
        unique = format!("{}.{}", base, counter);
        counter += 1;
    }
    let dest = files.join(&unique);
    let info_file = info.join(format!("{}.trashinfo", unique));

    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let deletion = local_time_string(stamp).unwrap_or_else(|| {
        let (y, mo, d, h, mi, s) = civil_from_epoch(stamp);
        format!("{:04}-{:02}-{:02}T{:02}:{:02}:{:02}", y, mo, d, h, mi, s)
    });

    // The freedesktop trash spec stores the original location in Path=. Always
    // URL-encode it (the encoder leaves '/', alnum and -_.~ intact) so paths
    // with spaces, quotes or non-ASCII characters round-trip correctly.
    let original = url_encode_path(&path.to_string_lossy().to_string());
    let info_body = format!(
        "[Trash Info]\nPath={}\nDeletionDate={}\n",
        original, deletion
    );

    // The .trashinfo is written before the item is moved. When writing it
    // fails, the item stays where it was instead of landing in the trash
    // without the entry that belongs to it; when the move fails, the info
    // entry is taken away again.
    {
        use std::io::Write;
        let mut info_handle = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&info_file)
            .map_err(|e| format!("{}: {}", info_file.display(), e))?;
        info_handle
            .write_all(info_body.as_bytes())
            .map_err(|e| format!("{}: {}", info_file.display(), e))?;
    }

    // The item is moved into the trash. When the trash stands on another
    // device, the item is copied first, and the copy is never thrown away
    // when only the removal of the source failed: it is then the only one
    // that is left.
    let mut source_left = None;
    match fs::rename(&path, &dest) {
        Ok(()) => {}
        Err(_) => {
            let mut reporter = ProgressReporter::new(tree_bytes(&path), "copy", &path);
            if let Err(copy_error) = copy_recursive(&path, &dest, &mut reporter) {
                // Nothing was taken, and the half copy is removed so that a
                // second try does not find it in the way.
                let _ = fs::remove_file(&dest);
                let _ = fs::remove_dir_all(&dest);
                let _ = fs::remove_file(&info_file);
                return Err(copy_error);
            }
            reporter.finish();
            reporter.set_phase("remove", tree_bytes(&path), &path);
            let removed = remove_recursive(&path, &mut reporter);
            reporter.finish();
            if let Err(remove_error) = removed {
                source_left = Some(remove_error);
            }
        }
    }

    if let Some(remove_error) = source_left {
        return Err(format!(
            "{} is in the trash, but the source could not be removed: {}",
            dest.display(),
            remove_error
        ));
    }

    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"trashed\":{}}}",
        jstr(&path.to_string_lossy()),
        jstr(&dest.to_string_lossy())
    ))
}

// ---------------------------------------------------------- archives

/// The name of a file without the folder that holds it.
pub(crate) fn base_name(path: &Path) -> String {
    path.file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| path.to_string_lossy().to_string())
}

/// The folder that holds a file. The root of the computer is "." then.
pub(crate) fn parent_dir(path: &Path) -> PathBuf {
    match path.parent() {
        Some(p) if !p.as_os_str().is_empty() => p.to_path_buf(),
        _ => PathBuf::from("."),
    }
}

/// The name a file has in an archive. A name that begins with a dash is
/// hidden behind "./", so that the tool does not read it as an order.
fn member_name(name: &str) -> String {
    if name.starts_with('-') {
        format!("./{}", name)
    } else {
        name.to_string()
    }
}

/// The name of a file for a tool of the system. A name that begins with a
/// dash is hidden behind "./", so that the tool does not read it as an
/// order.
pub(crate) fn tool_path(path: &Path) -> String {
    let name = path.to_string_lossy().to_string();
    if name.starts_with('-') {
        format!("./{}", name)
    } else {
        name
    }
}

/// Is a tool of the system installed?
pub(crate) fn tool_exists(name: &str) -> bool {
    Command::new(name)
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .is_ok()
}

/// The answer of a tool run with a cap on what it may say.
pub(crate) struct CappedOutput {
    pub(crate) output: std::process::Output,
    /// The tool said more than the cap allowed and was killed. The words
    /// kept are the beginning of its answer, which a listing can still
    /// use; a caller that needs the whole answer must say so itself.
    pub(crate) overflow: bool,
}

/// Run a tool and keep at most `cap` bytes of its normal output (and a
/// small end of its errors), instead of the unbounded memory that
/// `Command::output` would hold for a hostile archive with millions of
/// entries. The tool is killed when it passes the cap, so it also cannot
/// burn processor making an answer nobody keeps. `input`, when there,
/// goes to its standard input: a 7z password is fed that way, so the
/// password never stands in the process list where any program of the
/// same user could read it while the work runs.
// The cap is on what is kept, the draining goes on either way.
#[allow(clippy::too_many_lines)]
pub(crate) fn output_capped(
    command: &mut Command,
    input: Option<&[u8]>,
    cap: usize,
) -> Result<CappedOutput, String> {
    use std::io::{Read as _, Write as _};
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    command
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let mut child = command.spawn().map_err(|e| format!("{}", e))?;
    if let Some(bytes) = input {
        if let Some(mut stdin) = child.stdin.take() {
            let bytes = bytes.to_vec();
            std::thread::spawn(move || {
                let _ = stdin.write_all(&bytes);
            });
        }
    }
    let overflow = Arc::new(AtomicBool::new(false));
    let drain = |reading: Option<std::process::ChildStdout>,
                 limit: usize,
                 mark: Arc<AtomicBool>|
     -> Option<std::thread::JoinHandle<Vec<u8>>> {
        reading.map(|mut pipe| {
            std::thread::spawn(move || {
                let mut kept: Vec<u8> = Vec::new();
                let mut buf = [0u8; 8192];
                loop {
                    match pipe.read(&mut buf) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => {
                            if kept.len() < limit {
                                let room = limit - kept.len();
                                kept.extend_from_slice(&buf[..n.min(room)]);
                                if n > room {
                                    mark.store(true, Ordering::Relaxed);
                                }
                            } else {
                                mark.store(true, Ordering::Relaxed);
                            }
                        }
                    }
                }
                kept
            })
        })
    };
    // stderr is drained with its own small cap and its own flag, which
    // nobody reads: the overflow that matters is the answer's.
    let err_overflow = Arc::new(AtomicBool::new(false));
    let out_thread = drain(child.stdout.take(), cap, overflow.clone());
    let err_thread = child.stderr.take().map(|mut pipe| {
        let mark = err_overflow;
        std::thread::spawn(move || {
            let mut kept: Vec<u8> = Vec::new();
            let mut buf = [0u8; 8192];
            loop {
                match pipe.read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        if kept.len() < 65536 {
                            let room = 65536 - kept.len();
                            kept.extend_from_slice(&buf[..n.min(room)]);
                        } else {
                            mark.store(true, Ordering::Relaxed);
                        }
                    }
                }
            }
            kept
        })
    });
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) => {
                if overflow.load(Ordering::Relaxed) {
                    let _ = child.kill();
                }
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
            Err(e) => return Err(format!("{}", e)),
        }
    };
    let _ = err_overflow;
    let stdout = out_thread.map(|t| t.join().unwrap_or_default()).unwrap_or_default();
    let stderr = err_thread.map(|t| t.join().unwrap_or_default()).unwrap_or_default();
    Ok(CappedOutput {
        overflow: overflow.load(Ordering::Relaxed),
        output: std::process::Output {
            status,
            stdout,
            stderr,
        },
    })
}

/// How much of a listing is kept. A hundred thousand entries (the cap in
/// the archive reading) need a few megabytes of words; sixteen times
/// that is room for every honest listing and a wall for a hostile one.
pub(crate) const LISTING_CAP: usize = 16 * 1024 * 1024;

/// Run a tool of the system and tell what it said when it fails.
fn run_tool(command: &mut Command, what: &str) -> Result<(), String> {
    let output = command
        .output()
        .map_err(|e| format!("{} is not available: {}", what, e))?;
    if output.status.success() {
        return Ok(());
    }
    Err(tool_error_message(&output.stdout, &output.stderr, what))
}

/// The words of a failed tool run: the last line of its error output, or
/// an "ERROR ..." line of its normal output when the errors went there
/// (7z tells a missing volume of a split rar in its listing output).
fn tool_error_message(stdout: &[u8], stderr: &[u8], what: &str) -> String {
    let mut message = last_line(&String::from_utf8_lossy(stderr));
    if message.is_empty() {
        let text = String::from_utf8_lossy(stdout);
        for line in text.lines().rev() {
            let line = line.trim();
            if line.starts_with("ERROR") {
                message = line.to_string();
                break;
            }
        }
    }
    if message.is_empty() {
        format!("{} failed", what)
    } else {
        format!("{} failed: {}", what, message)
    }
}

/// The kind of an archive, told by the name of the file.
fn archive_kind(path: &Path) -> &'static str {
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    if crate::archive::is_split_volume(&name) {
        // One archive cut into numbered pieces, "photos.zip.001" and
        // on. No single tool of zip reads the first piece alone, so the
        // work goes to 7z, which chains the pieces beside it.
        "split"
    } else if name.ends_with(".tar.gz") || name.ends_with(".tgz") {
        "tar.gz"
    } else if name.ends_with(".tar.bz2") || name.ends_with(".tbz2") {
        "tar.bz2"
    } else if name.ends_with(".tar.xz") || name.ends_with(".txz") {
        "tar.xz"
    } else if name.ends_with(".tar") {
        "tar"
    } else if name.ends_with(".zip") {
        "zip"
    } else if name.ends_with(".gz") {
        "gz"
    } else if name.ends_with(".bz2") {
        "bz2"
    } else if name.ends_with(".xz") {
        "xz"
    } else if name.ends_with(".7z") {
        "7z"
    } else if name.ends_with(".rar") || crate::archive::is_old_rar_volume(&name) {
        "rar"
    } else {
        "other"
    }
}

/// Walk a file that is packed and note the places of the special files in
/// it that an archive cannot hold: sockets, pipes and devices. They are
/// runtime things of the system, not files the user wants in an archive.
fn collect_special_members(path: &Path, relative: &Path, out: &mut Vec<String>) {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(_) => return,
    };
    let kind = meta.file_type();
    if kind.is_socket() || kind.is_fifo() || kind.is_char_device() || kind.is_block_device() {
        out.push(relative.to_string_lossy().to_string());
        return;
    }
    if kind.is_dir() {
        if let Ok(items) = fs::read_dir(path) {
            for item in items.flatten() {
                collect_special_members(
                    &item.path(),
                    &relative.join(item.file_name()),
                    out,
                );
            }
        }
    }
}

/// The names, relative to the folder the tool stands in, of the special
/// files that are to be left out of the archive.
fn special_members_in(dir: &Path, names: &[String]) -> Vec<String> {
    let mut out = Vec::new();
    for name in names {
        collect_special_members(
            &dir.join(name),
            Path::new(name),
            &mut out,
        );
    }
    out
}

/// The files that are packed, gathered by the folder that holds them.
fn group_by_parent(sources: &[(PathBuf, PathBuf, String)]) -> Vec<(PathBuf, Vec<String>)> {
    let mut groups: Vec<(PathBuf, Vec<String>)> = Vec::new();
    for (_, dir, base) in sources {
        let mut found = false;
        for (d, names) in groups.iter_mut() {
            if d == dir {
                names.push(base.clone());
                found = true;
                break;
            }
        }
        if !found {
            groups.push((dir.clone(), vec![base.clone()]));
        }
    }
    groups
}

/// The password that the file manager gives to the helper through its pipe.
/// An empty pipe means that the archive is not locked.
fn password_from_stdin() -> Option<String> {
    // A helper that is run by hand must not wait for a password that no
    // pipe will bring. In the file manager the pipe is always there.
    if std::io::stdin().is_terminal() {
        return None;
    }
    let mut text = String::new();
    if std::io::stdin().read_to_string(&mut text).is_err() {
        return None;
    }
    let text = text.trim_end_matches(['\r', '\n']).to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

/// The password and the files to replace, for an unpacking. The first
/// line of the pipe is the password, as before; every line after it holds
/// one path the user said may be replaced, parted by a NUL byte (a path
/// may itself hold a newline). With no lines after the password nothing
/// is replaced, which is how the pipe was always read.
fn password_and_replace_from_stdin() -> (Option<String>, Vec<String>) {
    if std::io::stdin().is_terminal() {
        return (None, Vec::new());
    }
    let mut text = String::new();
    if std::io::stdin().read_to_string(&mut text).is_err() {
        return (None, Vec::new());
    }
    let (first, rest) = match text.find('\n') {
        Some(at) => (&text[..at], &text[at + 1..]),
        None => (&text[..], ""),
    };
    let password = first.trim_end_matches('\r');
    let password = if password.is_empty() {
        None
    } else {
        Some(password.to_string())
    };
    let replace = rest
        .split('\0')
        .filter(|path| !path.is_empty())
        .map(|path| path.to_string())
        .collect();
    (password, replace)
}

/// Pack the given files into an archive, without a password.
#[cfg(test)]
fn cmd_compress(paths: &[String], format: &str, dest: &str) -> Result<String, String> {
    cmd_compress_with_password(paths, format, dest, None)
}

/// Pack the given files into an archive.
/// Format: zip|tar|tar.gz|tar.bz2|tar.xz|7z|rar.
/// The files keep their names in the archive, not the whole path of the
/// place where they live.
fn cmd_compress_with_password(
    paths: &[String],
    format: &str,
    dest: &str,
    password: Option<&str>,
) -> Result<String, String> {
    if paths.is_empty() {
        return Err("compress requires at least one path".into());
    }
    if !matches!(
        format,
        "zip" | "tar" | "tar.gz" | "tar.bz2" | "tar.xz" | "7z" | "rar"
    ) {
        return Err(format!("unsupported format: {}", format));
    }
    // The tar tools of the system have no password of their own.
    if password.is_some()
        && matches!(format, "tar" | "tar.gz" | "tar.bz2" | "tar.xz")
    {
        return Err("tar archives cannot be locked, choose zip, 7z or rar".into());
    }
    // The files that are packed, with the name they have in the archive.
    let mut sources: Vec<(PathBuf, PathBuf, String)> = Vec::new();
    // Two files from different folders can have the same name. An archive
    // holds only one of them under that name, and unpacking would write
    // both to the same place, so the second one would be lost.
    let mut names: BTreeMap<String, String> = BTreeMap::new();
    for path in paths {
        let full = PathBuf::from(path);
        if !entry_exists(&full) {
            return Err(format!("{} does not exist", path));
        }
        let base = base_name(&full);
        if base.is_empty() {
            return Err(format!("{} has no name", path));
        }
        if let Some(first) = names.get(&base) {
            return Err(format!(
                "two files are both named {}: {} and {}",
                base, first, path
            ));
        }
        names.insert(base.clone(), path.to_string());
        sources.push((full.clone(), parent_dir(&full), base));
    }
    // The place of the archive is worked out first: a place that is written
    // relative to the folder the helper stands in is a place of its own.
    let out = PathBuf::from(dest);
    let out_path = if out.is_absolute() {
        out.clone()
    } else {
        std::env::current_dir()
            .unwrap_or_else(|_| PathBuf::from("."))
            .join(&out)
    };
    let parent = parent_dir(&out_path);
    fs::create_dir_all(&parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    // The archive may not lie inside a folder that is packed, it would pack
    // itself. Both places are compared as the system sees them, so that a
    // way with ".." in it cannot slip past the guard.
    let out_place = fs::canonicalize(&out_path).unwrap_or_else(|_| {
        fs::canonicalize(&parent)
            .map(|place| place.join(base_name(&out_path)))
            .unwrap_or_else(|_| out_path.clone())
    });
    for (full, _, _) in &sources {
        let source_place = fs::canonicalize(full).unwrap_or_else(|_| {
            clean_path(&full.to_string_lossy()).unwrap_or_else(|| full.clone())
        });
        // The archive is written beside the destination first and moved
        // over it only when it is whole. It may not take the place of a
        // file that it is packing, or that file would be gone before the
        // packing begins.
        if out_place == source_place {
            return Err("the archive cannot replace a file that is packed".into());
        }
        if !fs::symlink_metadata(full).map(|m| m.is_dir()).unwrap_or(false) {
            continue;
        }
        if out_place.starts_with(&source_place) {
            return Err("the archive cannot be written inside the folder that is packed".into());
        }
    }
    // The tools write the new archive beside the old one, so a failure does
    // not take an archive that is already there away with it.
    let work_path = archive_temp(&out_path, format)?;
    // The name is reserved now, but the file itself must not be there
    // when the packing begins: 7z opens an existing file first and
    // refuses an empty one outright ("Is not archive"), while zip and
    // tar happily overwrite. The tools create it themselves; the
    // reserved name (with our pid in it) is the protection that stays.
    let _ = fs::remove_file(&work_path);
    let _temporary = TemporaryArchive(work_path.clone());
    let out_name = work_path.to_string_lossy().to_string();
    // The tools are looked for before an archive that is there is removed,
    // so that a missing tool does not take an old archive away.
    if format == "rar" && !tool_exists("rar") {
        return Err("the rar program is not installed, a rar archive cannot be made".into());
    }
    if format == "zip" && !tool_exists("zip") && !tool_exists("7z") {
        return Err("neither zip nor 7z is installed, the archive cannot be made".into());
    }
    // The work is counted before it begins, so that the window can say
    // how far the packing has come, as it does for a copy.
    let mut by_base: Vec<(String, Vec<PackEntry>)> = Vec::new();
    for (full, _, base) in &sources {
        let mut entries = Vec::new();
        collect_pack_entries(full, base, &mut entries);
        by_base.push((base.clone(), entries));
    }
    let pack_total: u64 = by_base
        .iter()
        .flat_map(|(_, entries)| entries.iter())
        .map(|entry| entry.size)
        .sum();
    let pack_files: usize = by_base
        .iter()
        .flat_map(|(_, entries)| entries.iter())
        .filter(|entry| !entry.dir)
        .count();
    let first_name = sources.first().map(|(_, _, base)| base.clone()).unwrap_or_default();
    emit_progress("compress", 0, pack_total, 0, pack_files, &first_name);
    match format {
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => {
            let flag = match format {
                "tar" => "-cvf",
                "tar.gz" => "-czvf",
                "tar.bz2" => "-cjvf",
                _ => "-cJvf",
            };
            // Every file is packed from the folder that holds it, so that
            // the archive holds the name of the file and not the whole path
            // of the place where it lives.
            let mut args: Vec<String> = vec![flag.to_string(), out_name.clone()];
            for (_, dir, base) in &sources {
                args.push("-C".to_string());
                args.push(dir.to_string_lossy().to_string());
                args.push(member_name(base));
            }
            let entries = pack_entries_of(&by_base, &sources.iter().map(|(_, _, b)| b.clone()).collect::<Vec<_>>());
            run_pack_tool(
                &mut Command::new("tar").args(&args),
                &entries,
                0,
                0,
                pack_total,
                pack_files,
                "tar",
            )?;
        }
        "zip" => {
            let groups = group_by_parent(&sources);
            let mut base_done = 0u64;
            let mut base_files = 0usize;
            if tool_exists("zip") {
                for (dir, names) in groups {
                    let entries = pack_entries_of(&by_base, &names);
                    let group_total: u64 = entries.iter().map(|e| e.size).sum();
                    let group_files = entries.iter().filter(|e| !e.dir).count();
                    let mut command = Command::new("zip");
                    command.arg("-r");
                    if let Some(password) = password {
                        command.arg("-P").arg(password);
                    }
                    command.arg(&out_name);
                    for name in &names {
                        command.arg(member_name(name));
                    }
                    for relative in special_members_in(&dir, &names) {
                        command.arg("-x").arg(relative);
                    }
                    command.current_dir(&dir);
                    run_pack_tool(&mut command, &entries, base_done, base_files, pack_total, pack_files, "zip")?;
                    base_done += group_total;
                    base_files += group_files;
                }
            } else if tool_exists("7z") {
                // The tool that makes the archives of zip is not installed,
                // the other tool of the system can make them too.
                for (dir, names) in groups {
                    let entries = pack_entries_of(&by_base, &names);
                    let group_total: u64 = entries.iter().map(|e| e.size).sum();
                    let group_files = entries.iter().filter(|e| !e.dir).count();
                    let mut command = Command::new("7z");
                    // Links are stored as links. Following them would walk
                    // into the same folder again and find the socket under
                    // another name, past the name that was left out.
                    command.arg("a").arg("-tzip").arg("-snl").arg("-bsp1");
                    // The password is asked for on the pipe, twice (enter
                    // it and re-enter it), never in the process list. At
                    // the making, a bare "-p" is what asks; with no "-p"
                    // at all 7z would quietly pack without a password.
                    // (At reading it is the other way round: a bare "-p"
                    // means an empty password there and never asks.)
                    let pw_input = password.map(|pw| format!("{0}\n{0}\n", pw).into_bytes());
                    if password.is_some() {
                        command.arg("-p");
                    }
                    command.arg(&out_name);
                    for name in &names {
                        command.arg(member_name(name));
                    }
                    for relative in special_members_in(&dir, &names) {
                        command.arg(format!("-x!{}", relative));
                    }
                    command.current_dir(&dir);
                    run_pack_tool_with_input(&mut command, &entries, base_done, base_files, pack_total, pack_files, "7z", pw_input)?;
                    base_done += group_total;
                    base_files += group_files;
                }
            } else {
                return Err(
                    "neither zip nor 7z is installed, the archive cannot be made".into(),
                );
            }
        }
        "7z" => {
            let mut base_done = 0u64;
            let mut base_files = 0usize;
            for (dir, names) in group_by_parent(&sources) {
                let entries = pack_entries_of(&by_base, &names);
                let group_total: u64 = entries.iter().map(|e| e.size).sum();
                let group_files = entries.iter().filter(|e| !e.dir).count();
                let mut command = Command::new("7z");
                command.arg("a").arg("-t7z").arg("-snl").arg("-bsp1");
                // Bare "-p" asks twice on the pipe here; no flag at all
                // would pack unencrypted without a word.
                let pw_input = password.map(|pw| format!("{0}\n{0}\n", pw).into_bytes());
                if password.is_some() {
                    command.arg("-p");
                }
                command.arg(&out_name);
                for name in &names {
                    command.arg(member_name(name));
                }
                for relative in special_members_in(&dir, &names) {
                    command.arg(format!("-x!{}", relative));
                }
                command.current_dir(&dir);
                run_pack_tool_with_input(&mut command, &entries, base_done, base_files, pack_total, pack_files, "7z", pw_input)?;
                base_done += group_total;
                base_files += group_files;
            }
        }
        "rar" => {
            // Only the tool of the rar archives can make them, the other
            // tools of the system can read them but not write them.
            for (dir, names) in group_by_parent(&sources) {
                let mut command = Command::new("rar");
                command.arg("a").arg("-r");
                if let Some(password) = password {
                    command.arg(format!("-p{}", password));
                }
                command.arg(&out_name);
                for name in &names {
                    command.arg(member_name(name));
                }
                command.current_dir(&dir);
                run_tool(&mut command, "rar")?;
            }
        }
        _ => unreachable!(),
    }

    if !entry_exists(&work_path) {
        return Err(format!("the archive {} was not made", out_path.display()));
    }
    fs::rename(&work_path, &out_path).map_err(|e| {
        let _ = fs::remove_file(&work_path);
        format!("{}: {}", out_path.display(), e)
    })?;
    // The tools do not name every last file they packed; the finished
    // archive itself is the whole of the work.
    emit_progress("compress", pack_total, pack_total, pack_files, pack_files, &first_name);
    Ok(format!(
        "{{\"ok\":true,\"archive\":{},\"files\":{}}}",
        jstr(&out_path.to_string_lossy()),
        sources.len()
    ))
}

/// The names of the files that are in an archive.
fn list_archive(
    archive: &Path,
    kind: &str,
    password: Option<&str>,
) -> Result<Vec<String>, String> {
    let normalized;
    let archive = if kind == "rar" || kind == "split" {
        normalized = crate::archive::first_volume(archive);
        &normalized
    } else {
        archive
    };
    require_regular_file(archive)?;
    let capped = match kind {
        "zip" => {
            // The names of a zip are not locked, the password is only
            // needed when the files themselves are unpacked.
            let mut command = Command::new("unzip");
            command.arg("-Z1").arg(tool_path(archive));
            output_capped(&mut command, None, LISTING_CAP)
                .map_err(|e| format!("unzip is not available: {}", e))?
        }
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => {
            let flag = match kind {
                "tar" => "-tf",
                "tar.gz" => "-tzf",
                "tar.bz2" => "-tjf",
                _ => "-tJf",
            };
            let mut command = Command::new("tar");
            command.arg(flag).arg(tool_path(archive));
            output_capped(&mut command, None, LISTING_CAP)
                .map_err(|e| format!("tar is not available: {}", e))?
        }
        _ => {
            if !tool_exists("7z") {
                return Err(format!("unsupported archive format: {}", kind));
            }
            let mut command = Command::new("7z");
            command.arg("l").arg("-slt");
            // With no "-p" 7z asks on its pipe (a bare "-p" would mean
            // an empty password and no ask); the password (empty
            // when there is none, so a locked archive is told as a wrong
            // password instead of a hung ask) is fed on that pipe.
            command.arg(tool_path(archive));
            let input = format!("{}\n", password.unwrap_or("")).into_bytes();
            output_capped(&mut command, Some(&input), LISTING_CAP)
                .map_err(|e| format!("7z is not available: {}", e))?
        }
    };
    if capped.overflow {
        return Err("the archive listing is too large to read safely".into());
    }
    let output = &capped.output;
    let text = String::from_utf8_lossy(&output.stdout);
    let mut entries: Vec<String> = Vec::new();
    if kind == "zip" || kind.starts_with("tar") {
        for line in text.lines() {
            let line = line.trim();
            if !line.is_empty() {
                entries.push(line.to_string());
            }
        }
    } else {
        // The tool of the system tells the name of the archive itself
        // first, the files come after the line of dashes.
        let mut in_files = false;
        for line in text.lines() {
            if line.starts_with("----------") {
                in_files = true;
                continue;
            }
            if !in_files {
                continue;
            }
            if let Some(rest) = line.strip_prefix("Path = ") {
                let name = rest.trim();
                if !name.is_empty() {
                    entries.push(name.to_string());
                }
            }
        }
    }
    // As in the listing for the archive window: a missing volume of a
    // split rar makes the tool leave with an error although the names
    // came through. An error stands only when nothing was read at all.
    if !output.status.success() && entries.is_empty() {
        let message = last_line(&String::from_utf8_lossy(&output.stderr));
        if message.is_empty() {
            return Err("the archive cannot be read".into());
        }
        return Err(format!("the archive cannot be read: {}", message));
    }
    Ok(entries)
}

/// Does the name of a file in an archive leave the place it is unpacked in?
fn entry_leaves_place(entry: &str) -> bool {
    // A name that begins with a slash is a path of the whole computer.
    if entry.starts_with('/') {
        return true;
    }
    // A name that climbs up leaves the place as well.
    if entry.split('/').any(|part| part == "..") {
        return true;
    }
    entry.trim_start_matches("./").starts_with('/')
}

/// Is the place a folder of its own, not a link that leads to one? A
/// link is replaced (or kept) as a link, never merged through.
fn is_real_dir(path: &Path) -> bool {
    fs::symlink_metadata(path)
        .map(|meta| meta.is_dir() && !meta.file_type().is_symlink())
        .unwrap_or(false)
}

/// The name a single compressed file gets when it is unpacked: the
/// archive name without its ending, or "extracted" when nothing is left.
pub(crate) fn single_file_name(archive: &Path) -> String {
    let mut name = base_name(archive);
    if let Some((head, _)) = name.rsplit_once('.') {
        name = head.to_string();
    }
    if name.is_empty() {
        name = "extracted".to_string();
    }
    name
}

/// Unpack a file that is only compressed, and not an archive of many files.
/// `replace` holds the places the user said may be replaced; a file that
/// is there and is not in it is never written over.
fn extract_one_file(
    archive: &Path,
    kind: &str,
    dest: &Path,
    replace: &HashSet<PathBuf>,
) -> Result<String, String> {
    let tool = match kind {
        "gz" => "gzip",
        "bz2" => "bzip2",
        _ => "xz",
    };
    // The name of the file is the name of the archive without its ending.
    let name = single_file_name(archive);
    let target = dest.join(&name);
    // An unpacked file does not take the place of a file that is already
    // there, unless the user said this file may be replaced.
    let replacing = replace.contains(&target);
    if entry_exists(&target) && !replacing {
        return Err(format!("{} already exists", target.display()));
    }
    emit_extract_progress(0, 0, 0, 1, &name);
    // The file is written as it comes, not held in memory first: a
    // compressed file can hold more than the memory of the computer. The
    // temporary file is opened anew and private, so a link that was put in
    // its place cannot lead the unpacked data somewhere else.
    let part = sibling_temp(&target, "extract")?;
    // The half-written file is taken away when the work ends, even when the
    // tool cannot be started and the function returns before the rename.
    let _temporary = TemporaryArchive(part.clone());
    // sibling_temp already made the file privately; it is opened again
    // for writing (truncating nothing, the file is empty).
    let file = fs::OpenOptions::new()
        .write(true)
        .truncate(true)
        .mode(0o600)
        .custom_flags(O_NOFOLLOW_FLAG)
        .open(&part)
        .map_err(|e| format!("{}: {}", part.display(), e))?;
    let output = Command::new(tool)
        .arg("-dc")
        .arg(tool_path(archive))
        .stdin(Stdio::null())
        .stdout(Stdio::from(file))
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("{} is not available: {}", tool, e))?;
    if !output.status.success() {
        let _ = fs::remove_file(&part);
        let message = last_line(&String::from_utf8_lossy(&output.stderr));
        if message.is_empty() {
            return Err(format!("{} failed", tool));
        }
        return Err(format!("{} failed: {}", tool, message));
    }
    // The file is put in its place only when it is whole, so that a file
    // that is already there is never left half written. A folder that is
    // to be replaced by the file goes first, when the user said so.
    if let Err(error) = install_file_over(&part, &target) {
        let _ = fs::remove_file(&part);
        return Err(error);
    }
    emit_extract_progress(0, 0, 1, 1, &name);
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"files\":1}}",
        jstr(&archive.to_string_lossy()),
        jstr(&target.to_string_lossy())
    ))
}

/// Unpack the files of an archive that are named. Without a name every file
/// of the archive is unpacked.
/// A name that begins with a dash would be read as a switch of the unpacking
/// tool; "-o/etc" for example would unpack the files somewhere else. Such a
/// name cannot be given to the tool, so an archive that holds one is refused
/// for the chosen unpacking.
fn check_names_can_be_given(names: &[String]) -> Result<(), String> {
    for name in names {
        if name.starts_with('-') {
            return Err(format!(
                "cannot unpack {}: the name begins with a dash",
                name
            ));
        }
    }
    Ok(())
}

/// Does the archive hold a link? A link can lead out of the place where the
/// files are unpacked, so an archive with one is not unpacked without a word.
pub(crate) fn archive_has_links(archive: &Path, kind: &str) -> Result<bool, String> {
    archive_has_links_with_password(archive, kind, None)
}

/// Does the archive hold a link? A password is passed to the tool when the
/// names themselves are locked.
pub(crate) fn archive_has_links_with_password(
    archive: &Path,
    kind: &str,
    password: Option<&str>,
) -> Result<bool, String> {
    let normalized;
    let archive = if kind == "rar" || kind == "split" {
        normalized = crate::archive::first_volume(archive);
        &normalized
    } else {
        archive
    };
    let argument = match kind {
        "tar" => "-tvf",
        "tar.gz" => "-tzvf",
        "tar.bz2" => "-tjvf",
        "tar.xz" => "-tJvf",
        _ => "",
    };
    if !argument.is_empty() {
        let mut command = Command::new("tar");
        command.arg(argument).arg(tool_path(archive));
        let capped = output_capped(&mut command, None, LISTING_CAP)
            .map_err(|e| format!("tar is not available: {}", e))?;
        if capped.overflow {
            return Err("the archive listing is too large to check safely".into());
        }
        let output = &capped.output;
        if !output.status.success() {
            let why = last_line(&String::from_utf8_lossy(&output.stderr));
            return Err(if why.is_empty() {
                "tar failed".into()
            } else {
                why
            });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        for line in text.lines() {
            let mode = line.trim_start().as_bytes().first().copied();
            if mode == Some(b'l') || mode == Some(b'h') {
                return Ok(true);
            }
        }
        return Ok(false);
    }
    if tool_exists("7z") {
        let mut command = Command::new("7z");
        command.arg("l").arg("-slt");
        // With no "-p" 7z asks on its stdin pipe (a bare "-p" would
        // mean an empty password and no ask) and the password (empty
        // when there is none, so a locked archive fails as a wrong
        // password instead of hanging) is fed there, never in argv.
        command.arg(tool_path(archive));
        let input = format!("{}\n", password.unwrap_or("")).into_bytes();
        let capped = output_capped(&mut command, Some(&input), LISTING_CAP)
            .map_err(|e| format!("7z is not available: {}", e))?;
        let output = &capped.output;
        let text = String::from_utf8_lossy(&output.stdout);
        // As in the listing: a missing volume of a split rar makes 7z
        // leave with an error although the listing itself came through.
        // The scan below only needs that text; an error stands when the
        // listing brought nothing readable (no entry lines at all: a rar
        // listing has "Path =" lines but no "Mode =" ones).
        let readable = text.contains("Mode =")
            || text.lines().filter(|l| l.trim_start().starts_with("Path = ")).count() >= 2;
        if !output.status.success() && !readable {
            let why = last_line(&String::from_utf8_lossy(&output.stderr));
            return Err(if why.is_empty() {
                "7z failed".into()
            } else {
                why
            });
        }
        for line in text.lines() {
            let line = line.trim();
            if let Some(mode) = line.strip_prefix("Mode = ") {
                if mode.trim_start().starts_with('l') {
                    return Ok(true);
                }
            }
            // A zip is listed by 7z with an "Attributes =" line that holds
            // the Unix mode after a letter of its own, e.g.
            // "Attributes =  lrwxrwxrwx". Without this, a zip symlink
            // would slip past the check and be unpacked as a link.
            if let Some(attributes) = line.strip_prefix("Attributes =") {
                let mode = attributes.trim_start();
                if mode.starts_with('l') || mode.starts_with('h') {
                    return Ok(true);
                }
            }
            for field in ["Symbolic Link =", "Hard Link ="] {
                if let Some(target) = line.strip_prefix(field) {
                    if !target.trim().is_empty() {
                        return Ok(true);
                    }
                }
            }
        }
        return Ok(false);
    }
    if kind == "zip" {
        // The table of a zip can be read without the password: the names
        // and the link marks stand in the index of the archive.
        let mut command = Command::new("unzip");
        command.arg("-Z").arg("-l").arg(tool_path(archive));
        let capped = output_capped(&mut command, None, LISTING_CAP)
            .map_err(|e| format!("unzip is not available: {}", e))?;
        let output = &capped.output;
        if !output.status.success() && !capped.overflow {
            let why = last_line(&String::from_utf8_lossy(&output.stderr));
            return Err(if why.is_empty() {
                "unzip failed".into()
            } else {
                why
            });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        for line in text.lines() {
            let bytes = line.trim_start().as_bytes();
            if bytes.first() == Some(&b'l')
                && bytes.len() > 10
                && bytes[10] == b' '
                && bytes[1..10]
                    .iter()
                    .all(|b| matches!(*b, b'r' | b'w' | b'x' | b's' | b't' | b'-'))
            {
                return Ok(true);
            }
        }
    }
    Ok(false)
}

/// Does a link of this name, pointing at this target, stay inside the
/// folder it is unpacked into? The name and the target are taken as the
/// archive tells them, and the way of the target is walked step by step
/// from the folder the link stands in: a step up past the root of the
/// unpacking, or an absolute target, leaves the place and is not safe.
/// A hard link names another file of the archive itself, so it never
/// leaves; only a symbolic link is judged here.
fn link_stays_inside(link_name: &str, target: &str) -> bool {
    let target = target.trim();
    if target.is_empty() || target.starts_with('/') {
        return false;
    }
    // The steps from the root of the unpacking to the folder of the link.
    let mut depth: i64 = link_name
        .rsplit_once('/')
        .map(|(dir, _)| dir.split('/').filter(|part| !part.is_empty() && *part != ".").count() as i64)
        .unwrap_or(0);
    for part in target.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                depth -= 1;
                if depth < 0 {
                    return false;
                }
            }
            _ => depth += 1,
        }
    }
    true
}

/// The words of a zip symlink: its target is the content of the entry
/// itself, so it is read out of the archive. None when it cannot be read,
/// and then the link is treated as one that leaves the destination.
fn zip_link_target(archive: &Path, password: Option<&str>, name: &str) -> Option<String> {
    let mut command = Command::new("7z");
    command.arg("e").arg("-so");
    command.arg(tool_path(archive)).arg(name);
    let input = format!("{}\n", password.unwrap_or("")).into_bytes();
    let capped = output_capped(&mut command, Some(&input), 1024 * 1024).ok()?;
    let output = &capped.output;
    if !output.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&output.stdout).trim_end_matches(['\r', '\n']).to_string())
}

/// The first link of the archive that points outside the destination, as
/// "name -> target", or None when every link stays inside (or there are
/// none). Links inside the destination are unpacked as the tools make
/// them; a link out of it could let a later file of the archive write
/// outside the place, so the unpacking is refused and told by name.
fn unsafe_archive_link(
    archive: &Path,
    kind: &str,
    password: Option<&str>,
) -> Result<Option<String>, String> {
    let normalized;
    let archive = if kind == "rar" || kind == "split" {
        normalized = crate::archive::first_volume(archive);
        &normalized
    } else {
        archive
    };
    let argument = match kind {
        "tar" => "-tvf",
        "tar.gz" => "-tzvf",
        "tar.bz2" => "-tjvf",
        "tar.xz" => "-tJvf",
        _ => "",
    };
    if !argument.is_empty() {
        let mut command = Command::new("tar");
        command.arg(argument).arg(tool_path(archive));
        let capped = output_capped(&mut command, None, LISTING_CAP)
            .map_err(|e| format!("tar is not available: {}", e))?;
        let output = &capped.output;
        if !output.status.success() && !capped.overflow {
            let why = last_line(&String::from_utf8_lossy(&output.stderr));
            return Err(if why.is_empty() {
                "tar failed".into()
            } else {
                why
            });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        for line in text.lines() {
            let line = line.trim_start();
            let mode = line.as_bytes().first().copied();
            // A hard link ("name link to target") points at another file
            // of this same archive, so it cannot leave the destination.
            // Only a symbolic link ("name -> target") is judged.
            if mode != Some(b'l') {
                continue;
            }
            let Some((named, target)) = line.split_once(" -> ") else {
                continue;
            };
            // The name stands after mode, owner, size, date and time.
            let name = named.split_whitespace().skip(5).collect::<Vec<_>>().join(" ");
            if !link_stays_inside(&name, target) {
                return Ok(Some(format!("{} -> {}", name, target.trim())));
            }
        }
        return Ok(None);
    }
    if tool_exists("7z") {
        let mut command = Command::new("7z");
        command.arg("l").arg("-slt");
        command.arg(tool_path(archive));
        let input = format!("{}\n", password.unwrap_or("")).into_bytes();
        let capped = output_capped(&mut command, Some(&input), LISTING_CAP)
            .map_err(|e| format!("7z is not available: {}", e))?;
        if capped.overflow {
            return Err("the archive listing is too large to check safely".into());
        }
        let output = &capped.output;
        let text = String::from_utf8_lossy(&output.stdout);
        let readable = text.contains("Mode =")
            || text.lines().filter(|l| l.trim_start().starts_with("Path = ")).count() >= 2;
        if !output.status.success() && !readable {
            let why = last_line(&String::from_utf8_lossy(&output.stderr));
            return Err(if why.is_empty() {
                "7z failed".into()
            } else {
                why
            });
        }
        // One entry at a time: its path with the link fields of its block.
        // A split zip is read by 7z, but its entries are zip entries, with
        // the same link marks and the same hidden targets.
        let zip_like = kind == "zip"
            || (kind == "split" && crate::archive::split_is_zip(&archive.to_string_lossy()));
        let mut path = String::new();
        let mut symbolic = String::new();
        let mut zip_link = false;
        let judge = |path: &str,
                     symbolic: &str,
                     zip_link: bool|
         -> Result<Option<String>, String> {
            if path.is_empty() {
                return Ok(None);
            }
            if !symbolic.is_empty() {
                if link_stays_inside(path, symbolic) {
                    return Ok(None);
                }
                return Ok(Some(format!("{} -> {}", path, symbolic)));
            }
            // A zip shows no target in its listing; the target is the
            // content of the entry, and it is read to be judged.
            if zip_link {
                match zip_link_target(archive, password, path) {
                    Some(target) if link_stays_inside(path, &target) => Ok(None),
                    Some(target) => Ok(Some(format!("{} -> {}", path, target))),
                    None => Ok(Some(path.to_string())),
                }
            } else {
                Ok(None)
            }
        };
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() {
                if let Some(bad) = judge(&path, &symbolic, zip_link)? {
                    return Ok(Some(bad));
                }
                path.clear();
                symbolic.clear();
                zip_link = false;
                continue;
            }
            if let Some(value) = line.strip_prefix("Path = ") {
                path = value.trim().to_string();
            } else if let Some(value) = line.strip_prefix("Symbolic Link =") {
                symbolic = value.trim().to_string();
            } else if let Some(attributes) = line.strip_prefix("Attributes =") {
                // The mode of a zip entry stands after its DOS letters:
                // "lrwxrwxrwx" is a symbolic link whose target the
                // listing does not tell.
                if zip_like && attributes.trim_start().starts_with('l') {
                    zip_link = true;
                }
            } else if let Some(mode) = line.strip_prefix("Mode = ") {
                if zip_like && mode.trim_start().starts_with('l') {
                    zip_link = true;
                }
            }
        }
        if let Some(bad) = judge(&path, &symbolic, zip_link)? {
            return Ok(Some(bad));
        }
        return Ok(None);
    }
    // Without 7z a zip is read by unzip, which tells the links but not
    // where they point, so any link of it is refused by name.
    if archive_has_links_with_password(archive, kind, password)? {
        return Ok(Some("a link".to_string()));
    }
    Ok(None)
}

/// Put the unpacked files of one folder in their place. A folder that is
/// already there is merged into, file by file; a file (or a folder where a
/// file stands, or the other way round) that is already there is replaced
/// only when its place is in `replace`, and is left alone otherwise.
fn merge_staged(staged: &Path, dest: &Path, replace: &HashSet<PathBuf>) -> Result<(), String> {
    let read = fs::read_dir(staged).map_err(|e| format!("{}: {}", staged.display(), e))?;
    for entry in read {
        let entry = entry.map_err(|e| format!("{}: {}", staged.display(), e))?;
        let from = entry.path();
        let target = dest.join(entry.file_name());
        if !entry_exists(&target) {
            fs::rename(&from, &target)
                .map_err(|e| format!("{}: {}", target.display(), e))?;
        } else if is_real_dir(&from) && is_real_dir(&target) {
            // Both are folders of their own: the contents are merged,
            // and each file inside is judged on its own place.
            merge_staged(&from, &target, replace)?;
        } else if replace.contains(&target) {
            install_file_over(&from, &target)?;
        }
        // Otherwise the place is kept as it is, and the unpacked copy is
        // taken away with the staging folder.
    }
    Ok(())
}

/// Put a staged file in place. An existing real folder is moved aside
/// first so that it can be put back when the final rename fails; a file
/// or link is replaced atomically by rename itself.
fn install_file_over(from: &Path, target: &Path) -> Result<(), String> {
    if is_real_dir(target) {
        let backup = sibling_temp(target, "backup")?;
        fs::remove_file(&backup).map_err(|e| format!("{}: {}", backup.display(), e))?;
        if entry_exists(&backup) {
            return Err(format!("{} already exists", backup.display()));
        }
        fs::rename(target, &backup).map_err(|e| format!("{}: {}", target.display(), e))?;
        return match fs::rename(from, target) {
            Ok(()) => {
                let _ = remove_entry(&backup);
                Ok(())
            }
            Err(error) => {
                let _ = fs::rename(&backup, target);
                Err(format!("{}: {}", target.display(), error))
            }
        };
    }
    fs::rename(from, target).map_err(|e| format!("{}: {}", target.display(), e))
}

/// Unpack into a private folder beside the destination and put the files in
/// their place, replacing only the places the user said may be replaced.
fn extract_safely(
    archive: &Path,
    kind: &str,
    dest_dir: &Path,
    names: &[String],
    password: Option<&str>,
    replace: &HashSet<PathBuf>,
) -> Result<(), String> {
    // A link that stays inside the destination is unpacked with the rest;
    // one that points out of it is refused by name, so that a later file
    // of the archive cannot write through it to the outside.
    if let Some(link) = unsafe_archive_link(archive, kind, password)? {
        return Err(format!(
            "the archive holds a link that points outside the destination: {}",
            link
        ));
    }
    for entry in list_archive(archive, kind, password)? {
        if entry_leaves_place(&entry) {
            return Err(format!(
                "the archive holds a name that leaves the place: {}",
                entry
            ));
        }
    }
    let seed = dest_dir.join(".batik-extract");
    // The temporary folder is made directly with create_dir: mkdir is
    // atomic, so no other file or link can take the name between making
    // it and using it.
    let staging = sibling_temp_dir(&seed, "dir")?;
    let _ = fs::set_permissions(&staging, fs::Permissions::from_mode(0o700));
    let result = (|| -> Result<(), String> {
        extract_entries(archive, kind, &staging, names, password)?;
        merge_staged(&staging, dest_dir, replace)
    })();
    let _ = fs::remove_dir_all(&staging);
    result
}

/// The names of the files are given to the unpacking tools as patterns,
/// so the signs that mean "anything" in them are escaped: a file that is
/// really called a*b.txt must not be unpacked by a name like axb.txt too.
fn glob_escape(name: &str) -> String {
    let mut out = String::with_capacity(name.len() + 4);
    for ch in name.chars() {
        if matches!(ch, '*' | '?' | '[' | ']' | '\\') {
            out.push('\\');
        }
        out.push(ch);
    }
    out
}

fn extract_entries(
    archive: &Path,
    kind: &str,
    dest_dir: &Path,
    names: &[String],
    password: Option<&str>,
) -> Result<(), String> {
    let normalized;
    let archive = if kind == "rar" || kind == "split" {
        normalized = crate::archive::first_volume(archive);
        &normalized
    } else {
        archive
    };
    require_regular_file(archive)?;
    check_names_can_be_given(names)?;
    // The bytes and the number of files tell how far the unpacking has
    // come. A listing that cannot be read leaves them unknown, the work
    // goes on with the names it was given.
    let (total_bytes, files_total) = extraction_totals(archive, kind, names, password);
    match kind {
        "zip" => {
            // unzip treats a valid empty zip as an error. There is
            // nothing to extract from it, so leave the folder empty.
            if names.is_empty()
                && archive::entries_with_password(archive, "zip", password)
                    .map(|entries| entries.is_empty())
                    .unwrap_or(false)
            {
                return Ok(());
            }
            let mut command = Command::new("unzip");
            command.arg("-o");
            if let Some(password) = password {
                command.arg("-P").arg(password);
            }
            command
                .arg(tool_path(archive))
                .arg("-d")
                .arg(dest_dir);
            for name in names {
                command.arg(glob_escape(name));
            }
            let run = run_extract_tool(
                &mut command,
                dest_dir,
                total_bytes,
                files_total,
                kind,
                "unzip",
            )?;
            if !run.status.success() {
                return Err(tool_error_message(&run.stdout, &run.stderr, "unzip"));
            }
        }
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => {
            let flag = match kind {
                "tar" => "-xf",
                "tar.gz" => "-xzf",
                "tar.bz2" => "-xjf",
                _ => "-xJf",
            };
            // The files belong to the one who unpacks them, not to the one
            // that is written in the archive.
            let mut command = Command::new("tar");
            command
                .arg(flag)
                .arg(tool_path(archive))
                .arg("-C")
                .arg(dest_dir)
                .arg("-v")
                .arg("--no-same-owner")
                .arg("--no-same-permissions")
                .arg("--no-wildcards");
            for name in names {
                command.arg(name);
            }
            let run = run_extract_tool(
                &mut command,
                dest_dir,
                total_bytes,
                files_total,
                kind,
                "tar",
            )?;
            if !run.status.success() {
                return Err(tool_error_message(&run.stdout, &run.stderr, "tar"));
            }
        }
        _ => {
            if !tool_exists("7z") {
                return Err(format!("unsupported archive format: {}", kind));
            }
            let mut command = Command::new("7z");
            command.arg("x").arg("-y");
            // The log level makes 7z name each file it writes, so that the
            // file in hand can be shown while the unpacking runs.
            command.arg("-bb1");
            // With no "-p" 7z asks on its stdin pipe (a bare "-p" would
            // mean an empty password and no ask); the password (empty
            // when there is none, so a locked archive fails with a
            // password message instead of hanging) is fed there, never
            // in argv where any same-user process could read it.
            command
                .arg(format!("-o{}", dest_dir.to_string_lossy()))
                .arg(tool_path(archive));
            for name in names {
                command.arg(glob_escape(name));
            }
            let pw_input = format!("{}\n", password.unwrap_or("")).into_bytes();
            let run = run_extract_tool_with_input(
                &mut command,
                dest_dir,
                total_bytes,
                files_total,
                kind,
                "7z",
                Some(pw_input),
            )?;
            if !run.status.success() {
                // A wrong password makes 7z leave empty placeholder
                // files behind, which the check below would take for a
                // good unpacking. Say so plainly instead.
                let report = format!(
                    "{}{}",
                    String::from_utf8_lossy(&run.stdout),
                    String::from_utf8_lossy(&run.stderr)
                );
                if report.contains("Wrong password") {
                    return Err(tool_error_message(&run.stdout, &run.stderr, "7z"));
                }
                // 7z leaves with an error over a volume the chosen files
                // do not need (a missing part of a split rar, say) even
                // when it unpacked them all. The chosen ones are what
                // counts; a run that unpacks everything must be whole.
                let all_there = !names.is_empty()
                    && names
                        .iter()
                        .all(|name| entry_exists(&dest_dir.join(name)));
                if !all_there {
                    return Err(tool_error_message(&run.stdout, &run.stderr, "7z"));
                }
            }
        }
    }
    Ok(())
}

/// The first volume of a split archive: part 2 alone cannot be opened, so
/// every later part is turned into the part 1 beside it (when it is there).
fn archive_first_volume(path: &Path) -> PathBuf {
    let kind = archive_kind(path);
    if kind == "rar" || kind == "split" {
        crate::archive::first_volume(path)
    } else {
        path.to_path_buf()
    }
}

/// The places an unpacking may replace, as paths in the destination: a
/// relative place is read from the folder that is unpacked into.
fn replace_set(dest_dir: &Path, replace: &[String]) -> HashSet<PathBuf> {
    replace
        .iter()
        .map(|place| {
            let place = PathBuf::from(place);
            if place.is_absolute() {
                place
            } else {
                dest_dir.join(place)
            }
        })
        .collect()
}

/// Unpack an archive into a folder.
fn cmd_extract_to_inner(
    path: &str,
    dest: &str,
    password: Option<&str>,
    replace: &[String],
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(format!("{} does not exist", path));
    }
    let kind = archive_kind(&archive);
    let dest_dir = PathBuf::from(dest);
    fs::create_dir_all(&dest_dir).map_err(|e| format!("{}: {}", dest_dir.display(), e))?;
    let replace = replace_set(&dest_dir, replace);

    // A file that is only compressed and not an archive of many files.
    if matches!(kind, "gz" | "bz2" | "xz") {
        return extract_one_file(&archive, kind, &dest_dir, &replace);
    }

    // The names of the files are read before anything is written, a file
    // that leaves the place must not be unpacked.
    let entries = list_archive(&archive, kind, password)?;
    for entry in &entries {
        if entry_leaves_place(entry) {
            return Err(format!(
                "the archive holds a name that leaves the place: {}",
                entry
            ));
        }
    }

    extract_safely(&archive, kind, &dest_dir, &[], password, &replace)?;

    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"files\":{}}}",
        jstr(path),
        jstr(&dest_dir.to_string_lossy()),
        entries.len()
    ))
}

/// Unpack an archive in the folder that holds it, without a password.
#[cfg(test)]
fn cmd_extract_here(path: &str) -> Result<String, String> {
    cmd_extract_here_with_password(path, None, &[])
}

/// Unpack an archive in the folder that holds it.
fn cmd_extract_here_with_password(
    path: &str,
    password: Option<&str>,
    replace: &[String],
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(format!("{} does not exist", path));
    }
    let dest = parent_dir(&archive);
    cmd_extract_to_inner(path, &dest.to_string_lossy(), password, replace)
}

/// Unpack an archive in a folder of the user's choice, without a password.
#[cfg(test)]
fn cmd_extract_to(path: &str, dest: &str) -> Result<String, String> {
    cmd_extract_to_with_password(path, dest, None, &[])
}

/// Unpack an archive in a folder of the user's choice.
fn cmd_extract_to_with_password(
    path: &str,
    dest: &str,
    password: Option<&str>,
    replace: &[String],
) -> Result<String, String> {
    cmd_extract_to_inner(path, dest, password, replace)
}

/// The entries of an archive that belong to the chosen names. A chosen
/// folder stands for everything inside it, the same way it does when the
/// chosen files are unpacked into a folder of their own.
fn chosen_archive_entries<'a>(
    entries: &'a [crate::archive::ArchiveEntry],
    names: &[String],
) -> Result<Vec<&'a crate::archive::ArchiveEntry>, String> {
    if names.is_empty() {
        return Err("no files were chosen".into());
    }
    let mut chosen: Vec<&crate::archive::ArchiveEntry> = Vec::new();
    for entry in entries {
        let path = entry.name.trim_end_matches('/');
        let asked = names.iter().any(|name| {
            let name = name.trim_end_matches('/');
            if name.is_empty() {
                return false;
            }
            path == name || path.starts_with(&format!("{}/", name))
        });
        if asked && !chosen.iter().any(|other| other.name == entry.name) {
            chosen.push(entry);
        }
    }
    if chosen.is_empty() {
        return Err("none of the chosen files are in the archive".into());
    }
    Ok(chosen)
}

/// The single file of an archive with this name. A folder is refused: a
/// file is saved to one place, not a tree of files.
fn find_archive_file<'a>(
    entries: &'a [crate::archive::ArchiveEntry],
    entry: &str,
) -> Result<&'a crate::archive::ArchiveEntry, String> {
    let wanted = entry.trim_end_matches('/');
    entries
        .iter()
        .find(|item| !item.dir && item.name.trim_end_matches('/') == wanted)
        .ok_or_else(|| format!("{} is not a file in the archive", entry))
}

/// The names that are given to the unpacking tool. A folder entry that
/// has chosen files below it is left out: tar and unzip copy those files
/// anyway, and naming both makes tar look for them a second time. A
/// folder that holds nothing stays named, so that it is made as well.
fn names_for_extraction(entries: &[&crate::archive::ArchiveEntry]) -> Vec<String> {
    let all: Vec<String> = entries.iter().map(|entry| entry.name.clone()).collect();
    all.iter()
        .filter(|entry| {
            if !entry.ends_with('/') {
                return true;
            }
            !all.iter()
                .any(|other| other != *entry && other.starts_with(entry.as_str()))
        })
        .cloned()
        .collect()
}

fn validate_archive_entries(entries: &[crate::archive::ArchiveEntry]) -> Result<(), String> {
    for entry in entries {
        if entry_leaves_place(&entry.name) {
            return Err(format!(
                "the archive holds a name that leaves the place: {}",
                entry.name
            ));
        }
    }
    Ok(())
}

/// Note the places in `dest_dir` that the chosen entries would replace.
fn note_archive_conflicts(
    dest_dir: &Path,
    entries: &[&crate::archive::ArchiveEntry],
    conflicts: &mut Vec<PathBuf>,
) {
    let mut seen: HashSet<PathBuf> = HashSet::new();
    let mut note = |target: PathBuf| {
        if seen.insert(target.clone()) {
            conflicts.push(target);
        }
    };
    for entry in entries {
        let rel = entry.name.trim_end_matches('/');
        if rel.is_empty() {
            continue;
        }
        let mut place = dest_dir.to_path_buf();
        for part in rel.split('/') {
            if part.is_empty() || part == "." {
                continue;
            }
            place.push(part);
            if entry_exists(&place) && !is_real_dir(&place) {
                note(place);
                break;
            }
        }
    }
}

/// The places an unpacking of the chosen files into a chosen folder would
/// have to replace. Nothing is written.
fn cmd_archive_save_conflicts(
    path: &str,
    dest: &str,
    names: &[String],
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    if names.is_empty() {
        return Err("archive-save-conflicts requires chosen files".into());
    }
    let kind = archive_kind(&archive);
    let entries = crate::archive::entries_with_password(&archive, kind, password)?;
    validate_archive_entries(&entries)?;
    let chosen = chosen_archive_entries(&entries, names)?;
    let dest_dir = PathBuf::from(dest);
    let mut conflicts: Vec<PathBuf> = Vec::new();
    note_archive_conflicts(&dest_dir, &chosen, &mut conflicts);
    let mut listed = String::new();
    for (index, place) in conflicts.iter().enumerate() {
        if index > 0 {
            listed.push(',');
        }
        listed.push_str(&jstr(&place.to_string_lossy()));
    }
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"conflicts\":[{}]}}",
        jstr(path),
        jstr(dest),
        listed
    ))
}

fn archive_file_target(
    dest_file: &str,
) -> Result<(PathBuf, PathBuf), String> {
    let target = PathBuf::from(dest_file);
    if !target.is_absolute() {
        return Err("the place to save the file must be a whole path".into());
    }
    if target.file_name().is_none() {
        return Err("the place to save the file has no name".into());
    }
    let parent = parent_dir(&target);
    if !is_real_dir(&parent) {
        return Err(format!("{} is not an existing folder", parent.display()));
    }
    Ok((target, parent))
}

/// The chosen single file written under an exact name. Nothing is written.
fn cmd_archive_save_file_conflicts(
    path: &str,
    entry: &str,
    dest_file: &str,
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    let (target, _parent) = archive_file_target(dest_file)?;
    let kind = archive_kind(&archive);
    let entries = crate::archive::entries_with_password(&archive, kind, password)?;
    validate_archive_entries(&entries)?;
    let file = find_archive_file(&entries, entry)?;
    let mut listed = String::new();
    if entry_exists(&target) {
        listed = jstr(&target.to_string_lossy());
    }
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"entry\":{},\"dest\":{},\"conflicts\":[{}]}}",
        jstr(path),
        jstr(&file.name),
        jstr(&target.to_string_lossy()),
        listed
    ))
}

/// Save chosen files of an archive into a chosen folder.
fn cmd_archive_save(
    path: &str,
    dest: &str,
    names: &[String],
    password: Option<&str>,
    replace: &[String],
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    if names.is_empty() {
        return Err("archive-save requires chosen files".into());
    }
    let kind = archive_kind(&archive);
    let entries = crate::archive::entries_with_password(&archive, kind, password)?;
    validate_archive_entries(&entries)?;
    let chosen = chosen_archive_entries(&entries, names)?;
    let dest_dir = PathBuf::from(dest);
    let replace = replace_set(&dest_dir, replace);
    let created = !entry_exists(&dest_dir);
    if let Err(message) = fs::create_dir_all(&dest_dir) {
        return Err(format!("{}: {}", dest_dir.display(), message));
    }
    let result = (|| -> Result<String, String> {
        let files = if matches!(kind, "gz" | "bz2" | "xz") {
            let target = dest_dir.join(&chosen[0].name);
            if entry_exists(&target) && !replace.contains(&target) {
                return Ok(format!(
                    "{{\"ok\":true,\"path\":{},\"dest\":{},\"files\":0,\"skipped\":true}}",
                    jstr(path),
                    jstr(&dest_dir.to_string_lossy())
                ));
            }
            extract_one_file(&archive, kind, &dest_dir, &replace)?;
            1
        } else {
            let extract_names = names_for_extraction(&chosen);
            extract_safely(
                &archive,
                kind,
                &dest_dir,
                &extract_names,
                password,
                &replace,
            )?;
            let files = chosen.iter().filter(|entry| !entry.dir).count();
            if files == 0 { chosen.len() } else { files }
        };
        Ok(format!(
            "{{\"ok\":true,\"path\":{},\"dest\":{},\"files\":{}}}",
            jstr(path),
            jstr(&dest_dir.to_string_lossy()),
            files
        ))
    })();
    if result.is_err() && created {
        let _ = fs::remove_dir_all(&dest_dir);
    }
    result
}

/// Save one chosen file of an archive under the exact name the user chose.
fn cmd_archive_save_file(
    path: &str,
    entry: &str,
    dest_file: &str,
    password: Option<&str>,
    replace: &[String],
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    let (target, parent) = archive_file_target(dest_file)?;
    let kind = archive_kind(&archive);
    let entries = crate::archive::entries_with_password(&archive, kind, password)?;
    validate_archive_entries(&entries)?;
    let file = find_archive_file(&entries, entry)?;
    let replace = replace_set(&parent, replace);
    if entry_exists(&target) && !replace.contains(&target) {
        return Ok(format!(
            "{{\"ok\":true,\"path\":{},\"entry\":{},\"dest\":{},\"files\":0,\"skipped\":true}}",
            jstr(path),
            jstr(&file.name),
            jstr(&target.to_string_lossy())
        ));
    }
    let staging = sibling_temp_dir(&target, "save")?;
    let result = (|| -> Result<(), String> {
        let staged = if matches!(kind, "gz" | "bz2" | "xz") {
            extract_one_file(&archive, kind, &staging, &HashSet::new())?;
            let item = fs::read_dir(&staging)
                .map_err(|e| format!("{}: {}", staging.display(), e))?
                .next()
                .ok_or_else(|| "the unpacked file was not found".to_string())?
                .map_err(|e| format!("{}: {}", staging.display(), e))?;
            item.path()
        } else {
            extract_safely(
                &archive,
                kind,
                &staging,
                &[file.name.clone()],
                password,
                &HashSet::new(),
            )?;
            staging.join(&file.name)
        };
        if !entry_exists(&staged) {
            return Err(format!("{} could not be unpacked", file.name));
        }
        // A folder is moved aside first and put back if the rename fails;
        // a file or symlink is replaced atomically by rename itself.
        install_file_over(&staged, &target)
    })();
    let _ = fs::remove_dir_all(&staging);
    result?;
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"entry\":{},\"dest\":{},\"files\":1}}",
        jstr(path),
        jstr(&file.name),
        jstr(&target.to_string_lossy())
    ))
}

/// The places an unpacking into a folder would have to replace: a file
/// that is there, or a folder where a file stands (or the other way
/// round). A folder standing where the archive has a folder is merged
/// into, not replaced, so it is no conflict. Nothing is written.
fn cmd_archive_extract_conflicts(
    path: &str,
    dest: &str,
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(format!("{} does not exist", path));
    }
    let kind = archive_kind(&archive);
    let dest_dir = PathBuf::from(dest);
    let mut conflicts: Vec<PathBuf> = Vec::new();
    let mut seen: HashSet<PathBuf> = HashSet::new();
    let mut note = |target: PathBuf, conflicts: &mut Vec<PathBuf>| {
        if seen.insert(target.clone()) {
            conflicts.push(target);
        }
    };
    if matches!(kind, "gz" | "bz2" | "xz") {
        // A file that is only compressed unpacks to the archive's name
        // without its ending, the one place it can collide with.
        let mut name = base_name(&archive);
        if let Some((head, _)) = name.rsplit_once('.') {
            name = head.to_string();
        }
        if name.is_empty() {
            name = "extracted".to_string();
        }
        let target = dest_dir.join(&name);
        if entry_exists(&target) {
            note(target, &mut conflicts);
        }
    } else {
        // The structured listing knows which entries are folders, so a
        // folder that is there already (its contents merge into it) is
        // not told as a conflict the way a plain name list would tell it.
        let entries = crate::archive::entries_with_password(&archive, kind, password)?;
        for entry in &entries {
            if entry_leaves_place(&entry.name) {
                return Err(format!(
                    "the archive holds a name that leaves the place: {}",
                    entry.name
                ));
            }
            let rel = entry.name.trim_end_matches('/');
            if rel.is_empty() {
                continue;
            }
            // Walk the folders the entry stands in: a file that stands
            // where a folder of the entry should be blocks the whole
            // entry below it, and the blocking file is the conflict.
            let mut place = dest_dir.clone();
            let mut blocked = false;
            for part in rel.split('/') {
                if part.is_empty() || part == "." {
                    continue;
                }
                place.push(part);
                if entry_exists(&place) && !is_real_dir(&place) {
                    // Only the last step may be a file that the entry
                    // itself replaces; higher up, anything that is not
                    // a folder blocks every entry below it.
                    let last = place == dest_dir.join(rel);
                    if !last || !(entry.dir && is_real_dir(&place)) {
                        note(place.clone(), &mut conflicts);
                        blocked = true;
                    }
                    break;
                }
            }
            let _ = blocked;
        }
    }
    let mut listed = String::new();
    for (index, place) in conflicts.iter().enumerate() {
        if index > 0 {
            listed.push(',');
        }
        listed.push_str(&jstr(&place.to_string_lossy()));
    }
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"conflicts\":[{}]}}",
        jstr(path),
        jstr(dest),
        listed
    ))
}

/// The files that are in an archive, with their size and their date.
fn cmd_archive_list_with_password(
    path: &str,
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    let kind = archive_kind(&archive);
    let entries = archive::with_parent_folders(archive::entries_with_password(
        &archive,
        &kind,
        password,
    )?);
    let files = entries.iter().filter(|e| !e.dir).count();
    let size: u64 = entries.iter().filter(|e| !e.dir).map(|e| e.size).sum();
    let body: Vec<String> = entries.iter().map(|e| e.to_json()).collect();
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"kind\":{},\"count\":{},\"files\":{},\"size\":{},\"entries\":[{}]}}",
        jstr(path),
        jstr(&kind),
        entries.len(),
        files,
        size,
        body.join(",")
    ))
}

/// A temporary folder that is removed when the work ends.
struct TemporaryDir(PathBuf);

impl Drop for TemporaryDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn safe_archive_entry(name: &str) -> Result<PathBuf, String> {
    let trimmed = name.trim_end_matches('/');
    if trimmed.is_empty() {
        return Err("invalid archive entry name".into());
    }
    let mut rel = PathBuf::new();
    for part in trimmed.split('/') {
        if part.is_empty() || part == "." || part == ".." {
            return Err(format!("invalid archive entry name: {}", name));
        }
        rel.push(part);
    }
    Ok(rel)
}

fn make_tree_writable(path: &Path) -> Result<(), String> {
    let meta = fs::symlink_metadata(path).map_err(|e| format!("{}: {}", path.display(), e))?;
    if meta.file_type().is_symlink() {
        return Ok(());
    }
    if meta.is_dir() {
        let mode = meta.permissions().mode() | 0o700;
        let _ = fs::set_permissions(path, fs::Permissions::from_mode(mode));
        let items = fs::read_dir(path).map_err(|e| format!("{}: {}", path.display(), e))?;
        for item in items {
            let item = item.map_err(|e| format!("{}: {}", path.display(), e))?;
            make_tree_writable(&item.path())?;
        }
    }
    Ok(())
}

fn rar_is_multipart(path: &Path) -> bool {
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    if crate::archive::is_old_rar_volume(&name) {
        return true;
    }
    let stem = match name.strip_suffix(".rar") {
        Some(stem) => stem,
        None => return false,
    };
    if let Some(at) = stem.rfind(".part") {
        let tail = &stem[at + 5..];
        return !tail.is_empty() && tail.chars().all(|c| c.is_ascii_digit());
    }
    false
}

/// Check that an archive can be changed in place. Single compressed files,
/// split archives and multi-volume rar archives have no single file that
/// can hold the changed contents.
fn archive_for_change(path: &str) -> Result<(PathBuf, &'static str), String> {
    let original = PathBuf::from(path);
    let archive = archive_first_volume(&original);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    require_regular_file(&archive)?;
    if original != archive {
        return Err("multi-volume archives cannot be changed".into());
    }
    if fs::symlink_metadata(&archive)
        .map(|m| m.file_type().is_symlink())
        .unwrap_or(false)
    {
        return Err("a linked archive cannot be changed".into());
    }
    let kind = archive_kind(&archive);
    match kind {
        "zip" => {
            if !tool_exists("zip") && !tool_exists("7z") {
                return Err("neither zip nor 7z is installed, the archive cannot be changed".into());
            }
        }
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => {
            if !tool_exists("tar") {
                return Err("tar is not installed, the archive cannot be changed".into());
            }
        }
        "7z" => {
            if !tool_exists("7z") {
                return Err("7z is not installed, the archive cannot be changed".into());
            }
        }
        "rar" => {
            if !tool_exists("rar") {
                return Err("the rar program is not installed, a rar archive cannot be changed".into());
            }
            if rar_is_multipart(&archive) {
                return Err("multi-volume rar archives cannot be changed".into());
            }
        }
        "split" => return Err("split archives cannot be changed".into()),
        _ => return Err("this archive format cannot be changed".into()),
    }
    Ok((archive, kind))
}

fn create_empty_archive(archive: &Path, kind: &str) -> Result<String, String> {
    let work = archive_temp(archive, kind)?;
    let _temporary = TemporaryArchive(work.clone());
    let _ = fs::remove_file(&work);
    match kind {
        "zip" => {
            let eocd: [u8; 22] = [
                0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            ];
            fs::write(&work, eocd).map_err(|e| format!("{}: {}", work.display(), e))?;
        }
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => {
            let flag = match kind {
                "tar" => "-cf",
                "tar.gz" => "-czf",
                "tar.bz2" => "-cjf",
                _ => "-cJf",
            };
            let mut command = Command::new("tar");
            command.arg(flag).arg(&work).arg("-T").arg("/dev/null");
            run_tool(&mut command, "tar")?;
        }
        _ => return Err("cannot remove the last item from this archive".into()),
    }
    fs::rename(&work, archive).map_err(|e| format!("{}: {}", archive.display(), e))?;
    Ok(format!(
        "{{\"ok\":true,\"archive\":{},\"files\":0}}",
        jstr(&archive.to_string_lossy())
    ))
}

fn mutate_archive<F>(
    archive: &Path,
    kind: &str,
    password: Option<&str>,
    action: F,
) -> Result<String, String>
where
    F: FnOnce(&Path) -> Result<(), String>,
{
    let mode = fs::symlink_metadata(archive)
        .map(|m| m.permissions().mode() & 0o7777)
        .ok();
    let staging = sibling_temp_dir(archive, "mutate")?;
    let _staging_guard = TemporaryDir(staging.clone());
    extract_safely(archive, kind, &staging, &[], password, &HashSet::new())?;
    make_tree_writable(&staging)?;
    action(&staging)?;
    let mut entries: Vec<PathBuf> = fs::read_dir(&staging)
        .map_err(|e| format!("{}: {}", staging.display(), e))?
        .filter_map(|item| item.ok().map(|i| i.path()))
        .collect();
    entries.sort_by_key(|path| base_name(path));
    let result = if entries.is_empty() {
        create_empty_archive(archive, kind)?
    } else {
        let sources: Vec<String> = entries
            .iter()
            .map(|path| path.to_string_lossy().to_string())
            .collect();
        cmd_compress_with_password(
            &sources,
            kind,
            &archive.to_string_lossy(),
            password,
        )?
    };
    if let Some(mode) = mode {
        let _ = fs::set_permissions(archive, fs::Permissions::from_mode(mode));
    }
    Ok(result)
}

fn cmd_archive_add_with_password(
    path: &str,
    paths: &[String],
    password: Option<&str>,
) -> Result<String, String> {
    if paths.is_empty() {
        return Err("archive-add requires at least one path".into());
    }
    let (archive, kind) = archive_for_change(path)?;
    let archive_place = fs::canonicalize(&archive)
        .unwrap_or_else(|_| clean_path(&archive.to_string_lossy()).unwrap_or_else(|| archive.clone()));
    let mut sources: Vec<(PathBuf, String)> = Vec::new();
    let mut seen: BTreeMap<String, String> = BTreeMap::new();
    for path in paths {
        let full = PathBuf::from(path);
        let meta = fs::symlink_metadata(&full)
            .map_err(|e| format!("{}: {}", full.display(), e))?;
        let base = base_name(&full);
        if base.is_empty() || base == "." || base == ".." {
            return Err(format!("{} has no name", path));
        }
        if let Some(first) = seen.get(&base) {
            return Err(format!(
                "two items are both named {}: {} and {}",
                base, first, path
            ));
        }
        seen.insert(base.clone(), path.clone());
        let source_place = fs::canonicalize(&full).unwrap_or_else(|_| {
            clean_path(&full.to_string_lossy()).unwrap_or_else(|| full.clone())
        });
        if source_place == archive_place {
            return Err("the archive cannot be added to itself".into());
        }
        if meta.is_dir() && archive_place.starts_with(&source_place) {
            return Err("the archive cannot be added from inside a folder that contains it".into());
        }
        sources.push((full, base));
    }
    mutate_archive(&archive, kind, password, |staging| {
        for (full, base) in &sources {
            let target = staging.join(base);
            if entry_exists(&target) {
                remove_entry(&target)?;
            }
            let mut reporter = ProgressReporter::new(tree_bytes(full), "compress", full);
            copy_recursive(full, &target, &mut reporter)?;
            reporter.finish();
        }
        Ok(())
    })
}

fn cmd_archive_rename_with_password(
    path: &str,
    old: &str,
    new: &str,
    password: Option<&str>,
) -> Result<String, String> {
    let (archive, kind) = archive_for_change(path)?;
    let old_rel = safe_archive_entry(old)?;
    let new_rel = safe_archive_entry(new)?;
    if old_rel.parent() != new_rel.parent() {
        return Err("an archive item can only be renamed in its own folder".into());
    }
    if old_rel == new_rel {
        return Err("the new name is the same as the old name".into());
    }
    mutate_archive(&archive, kind, password, |staging| {
        let old_path = staging.join(&old_rel);
        if !entry_exists(&old_path) {
            return Err(format!("{} is not in the archive", old));
        }
        let new_path = staging.join(&new_rel);
        if entry_exists(&new_path) {
            return Err(format!("{} already exists in the archive", new));
        }
        fs::rename(&old_path, &new_path)
            .map_err(|e| format!("{}: {}", new_path.display(), e))
    })
}

fn prune_empty_parents(staging: &Path, target: &Path) {
    let mut current = target.parent();
    while let Some(parent) = current {
        if parent == staging || !parent.starts_with(staging) {
            break;
        }
        if fs::remove_dir(parent).is_err() {
            break;
        }
        current = parent.parent();
    }
}

fn cmd_archive_delete_with_password(
    path: &str,
    names: &[String],
    password: Option<&str>,
) -> Result<String, String> {
    if names.is_empty() {
        return Err("archive-delete requires at least one name".into());
    }
    let (archive, kind) = archive_for_change(path)?;
    let rels: Vec<PathBuf> = names
        .iter()
        .map(|name| safe_archive_entry(name))
        .collect::<Result<Vec<_>, _>>()?;
    mutate_archive(&archive, kind, password, |staging| {
        let mut removed = 0usize;
        for rel in &rels {
            let target = staging.join(rel);
            if !entry_exists(&target) {
                continue;
            }
            remove_entry(&target)?;
            removed += 1;
            prune_empty_parents(staging, &target);
        }
        if removed == 0 {
            return Err("the selected items are not in the archive".into());
        }
        Ok(())
    })
}

/// Unpack an archive in a new folder that has the name of the archive. When
/// a folder of that name is there already, the new one gets a number behind
/// its name, so that nothing is written over.
fn cmd_extract_to_folder_with_password(
    path: &str,
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    let parent = parent_dir(&archive);
    let name = archive::folder_name(&archive);
    let dest = archive::unique_folder(&parent, &name)?;
    // The folder is made here and only a folder that was made here is taken
    // away again when the unpacking fails.
    fs::create_dir(&dest).map_err(|e| format!("{}: {}", dest.display(), e))?;
    // A folder that stays empty because the unpacking failed is a mess.
    if let Err(message) = cmd_extract_to_inner(path, &dest.to_string_lossy(), password, &[]) {
        let _ = fs::remove_dir_all(&dest);
        return Err(message);
    }
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"folder\":{}}}",
        jstr(path),
        jstr(&dest.to_string_lossy()),
        jstr(&base_name(&dest))
    ))
}

/// Unpack the files of an archive that are chosen into a new folder that has
/// the name of the archive.
fn cmd_archive_extract(
    path: &str,
    names: &[String],
    password: Option<&str>,
) -> Result<String, String> {
    let archive = PathBuf::from(path);
    let archive = archive_first_volume(&archive);
    if !entry_exists(&archive) {
        return Err(missing_message(&archive));
    }
    let kind = archive_kind(&archive);
    let parent = parent_dir(&archive);
    let name = archive::folder_name(&archive);
    let dest = archive::unique_folder(&parent, &name)?;
    // Only a folder that was made here is taken away again on a failure.
    fs::create_dir(&dest).map_err(|e| format!("{}: {}", dest.display(), e))?;

    // A file that is only compressed and not an archive of many files.
    if matches!(kind, "gz" | "bz2" | "xz") {
        if let Err(message) = extract_one_file(&archive, kind, &dest, &HashSet::new()) {
            let _ = fs::remove_dir_all(&dest);
            return Err(message);
        }
        return Ok(format!(
            "{{\"ok\":true,\"path\":{},\"dest\":{},\"folder\":{},\"files\":1}}",
            jstr(path),
            jstr(&dest.to_string_lossy()),
            jstr(&base_name(&dest))
        ));
    }
    // The names are read before anything is written, a file that leaves the
    // place must not be unpacked.
    let entries = match list_archive(&archive, kind, password) {
        Ok(list) => list,
        Err(message) => {
            let _ = fs::remove_dir_all(&dest);
            return Err(message);
        }
    };
    for entry in &entries {
        if entry_leaves_place(entry) {
            let _ = fs::remove_dir_all(&dest);
            return Err(format!(
                "the archive holds a name that leaves the place: {}",
                entry
            ));
        }
    }
    // A chosen folder stands for everything inside it: the tools copy a
    // named folder entry itself, which holds no file, so the files below it
    // are named as well.
    let mut chosen: Vec<String> = Vec::new();
    if !names.is_empty() {
        for entry in &entries {
            let path = entry.trim_end_matches('/');
            for name in names {
                let asked = name.trim_end_matches('/');
                if !asked.is_empty()
                    && (path == asked || path.starts_with(&format!("{}/", asked)))
                {
                    if !chosen.contains(entry) {
                        chosen.push(entry.clone());
                    }
                    break;
                }
            }
        }
    }
    // A folder entry that has files below it is left out: tar and unzip
    // copy the files below it anyway, and naming both the folder and the
    // files makes tar look for the files a second time. A folder that holds
    // nothing stays named, so that it is made as well.
    if !chosen.is_empty() {
        let all = chosen.clone();
        chosen.retain(|entry| {
            if !entry.ends_with('/') {
                return true;
            }
            !all.iter().any(|other| {
                other != entry && other.starts_with(entry.as_str())
            })
        });
    }
    if !names.is_empty() && chosen.is_empty() {
        let _ = fs::remove_dir_all(&dest);
        return Err("none of the chosen files are in the archive".into());
    }
    let extract_names: &[String] = if chosen.is_empty() { names } else { &chosen };
    if let Err(message) =
        extract_safely(&archive, kind, &dest, extract_names, password, &HashSet::new())
    {
        let _ = fs::remove_dir_all(&dest);
        return Err(message);
    }
    let files = if extract_names.is_empty() {
        entries.len()
    } else {
        let mut count = 0;
        for entry in &entries {
            if !entry.ends_with('/') && extract_names.contains(entry) {
                count += 1;
            }
        }
        if count == 0 { extract_names.len() } else { count }
    };
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"dest\":{},\"folder\":{},\"files\":{}}}",
        jstr(path),
        jstr(&dest.to_string_lossy()),
        jstr(&base_name(&dest)),
        files
    ))
}

/// The local time of a moment as "YYYY-MM-DDTHH:MM:SS".
pub(crate) fn local_time_string(epoch: i64) -> Option<String> {
    let output = Command::new("date")
        .arg("-d")
        .arg(format!("@{}", epoch))
        .arg("+%Y-%m-%dT%H:%M:%S")
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

/// Days-from-civil algorithm (Howard Hinnant), used for trashinfo timestamps.
pub(crate) fn civil_from_epoch(secs: i64) -> (i64, u32, u32, u32, u32, u32) {
    let days = secs.div_euclid(86_400);
    let rem = secs.rem_euclid(86_400);
    let (h, mi, s) = (
        (rem / 3600) as u32,
        ((rem % 3600) / 60) as u32,
        (rem % 60) as u32,
    );
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let y = if m <= 2 { y + 1 } else { y };
    (y, m, d, h, mi, s)
}

/// The place a broken link points at, when the path is a link that leads
/// nowhere. A relative target is resolved against the folder of the link.
pub(crate) fn broken_link_target(path: &Path) -> Option<String> {
    let meta = fs::symlink_metadata(path).ok()?;
    if !meta.file_type().is_symlink() {
        return None;
    }
    let target = fs::read_link(path).ok()?;
    let place: PathBuf = if target.is_absolute() {
        target
    } else {
        match path.parent() {
            Some(parent) => parent.join(&target),
            None => target,
        }
    };
    // The place is there when the link leads to something that exists.
    if place.exists() {
        return None;
    }
    Some(place.to_string_lossy().to_string())
}

/// The words for a path that is not there. A link that leads nowhere says
/// where it wanted to go.
pub(crate) fn missing_message(path: &Path) -> String {
    match broken_link_target(path) {
        Some(target) => format!("{} is a broken link to {}", path.display(), target),
        None => format!("{} does not exist", path.display()),
    }
}

fn cmd_open(target: &str) -> Result<String, String> {
    let path = PathBuf::from(target);
    if !path.exists() {
        return Err(missing_message(&path));
    }

    // An application that the user set as the default for this kind of file
    // opens it, the desktop is only asked when there is no such default.
    if let Some(entry) = apps::default_entry_for(&path) {
        let paths = vec![path.to_string_lossy().to_string()];
        match apps::run_exec_with_icon(&entry.exec, &paths, &entry.icon) {
            Ok(()) => {
                return Ok(format!(
                    "{{\"ok\":true,\"opened\":{}}}",
                    jstr(&path.to_string_lossy())
                ));
            }
            Err(_) => {
                // The default application is gone or broken, the desktop
                // takes over.
            }
        }
    }

    // Executable files are run directly instead of being handed to xdg-open,
    // which would offer to "open with" or save them.
    if let Ok(md) = fs::metadata(&path) {
        let mode = md.permissions().mode();
        if mode & 0o111 != 0 && md.is_file() {
            Command::new(&path)
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .stdin(std::process::Stdio::null())
                .spawn()
                .map_err(|e| format!("could not execute {}: {}", path.display(), e))?;
            return Ok(format!(
                "{{\"ok\":true,\"opened\":{}}}",
                jstr(&path.to_string_lossy())
            ));
        }
    }

    Command::new("xdg-open")
        .arg(&path)
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .map_err(|e| format!("xdg-open: {}", e))?;
    Ok(format!(
        "{{\"ok\":true,\"opened\":{}}}",
        jstr(&path.to_string_lossy())
    ))
}

/// Open a file in an editor. The application that the desktop uses for this
/// kind of file opens it, the editor of the user ($EDITOR / $VISUAL) comes
/// next when the desktop has no application for it.
fn cmd_edit(target: &str) -> Result<String, String> {
    let path = PathBuf::from(target);
    if !path.exists() {
        return Err(missing_message(&path));
    }

    // The application of the desktop for this kind of file.
    if let Some(entry) = apps::default_entry_for(&path) {
        let paths = vec![path.to_string_lossy().to_string()];
        if apps::run_exec_with_icon(&entry.exec, &paths, &entry.icon).is_ok() {
            return Ok(format!(
                "{{\"ok\":true,\"editing\":{},\"editor\":{}}}",
                jstr(&path.to_string_lossy()),
                jstr(&entry.exec)
            ));
        }
    }

    let editor = env::var("EDITOR")
        .or_else(|_| env::var("VISUAL"))
        .unwrap_or_else(|_| "nano".to_string());
    let mut parts = editor.split_whitespace();
    let program = parts.next().unwrap_or("nano");
    let mut command = Command::new(program);
    for arg in parts {
        command.arg(arg);
    }
    command.arg(&path);
    // The editor inherits the terminal: it is only started when this
    // helper itself runs in one (below), and its output must reach the
    // screen or a full-screen editor like vim would leave at once.
    // A terminal editor started without a terminal could never be typed
    // in or read: it is only used when this helper itself runs in one.
    let spawned = if std::io::stdin().is_terminal() {
        command.spawn()
    } else {
        Err(std::io::Error::new(
            std::io::ErrorKind::NotFound,
            "no terminal",
        ))
    };
    match spawned {
        Ok(_) => {}
        Err(_) => {
            // Terminal editor not available: fall back to the desktop
            // handler so the file can still be opened from a GUI file manager.
            Command::new("xdg-open")
                .arg(&path)
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .spawn()
                .map_err(|e| format!("{}: {}", program, e))?;
        }
    }
    Ok(format!(
        "{{\"ok\":true,\"editing\":{},\"editor\":{}}}",
        jstr(&path.to_string_lossy()),
        jstr(&editor)
    ))
}

/// Open paths with an application of the user's choice. The command is the
/// Exec line of a .desktop file. Field codes (%f %F %u %U %%) are expanded
/// into explicit arguments and the process is spawned directly — the string
/// is never handed to `sh -c`, so a malicious Exec line cannot inject shell
/// commands.
fn cmd_openwith(template: &str, paths: &[String]) -> Result<String, String> {
    if paths.is_empty() {
        return Err("openwith requires a path".into());
    }
    for path in paths {
        if !Path::new(path).exists() {
            return Err(missing_message(Path::new(path)));
        }
    }

    // The command line of the desktop entry is split into words, the quotes
    // only group them, and the field codes are replaced by the paths.
    // Nothing is ever interpreted by a shell.
    apps::run_exec(template, paths)?;

    Ok(format!(
        "{{\"ok\":true,\"command\":{}}}",
        jstr(&template)
    ))
}

// ------------------------------------------------------------------- config

fn config_path() -> PathBuf {
    let cfg = env::var("XDG_CONFIG_HOME").unwrap_or_else(|_| {
        format!(
            "{}/.config",
            env::var("HOME").unwrap_or_else(|_| "/".to_string())
        )
    });
    PathBuf::from(cfg).join("batik").join("settings.json")
}

/// The file with the view settings of the folders. Every folder that has a
/// setting of its own is in this one file, nothing is written into the
/// folders themselves.
fn folders_path() -> PathBuf {
    config_path().with_file_name("folders.json")
}

fn read_config() -> J {
    read_config_from(&config_path())
}

/// Read the settings. A file that cannot be read or is cut short is not
/// thrown away: the copy of the last good settings is used instead.
fn read_config_from(path: &Path) -> J {
    fn read_one(path: &Path) -> Option<J> {
        fs::read_to_string(path)
            .ok()
            .and_then(|text| json_parse(&text))
    }
    read_one(path)
        .or_else(|| read_one(&path.with_extension("json.bak")))
        .unwrap_or(J::Obj(Vec::new()))
}

fn write_config(value: &J) -> Result<(), String> {
    write_config_to(&config_path(), value)
}

/// Write a file beside the given one and move it into place only when it
/// is whole. The temporary file is newly made and private, so it can be
/// neither an old file that is still there nor a link that leads elsewhere.
fn write_private_file(path: &Path, text: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    let tmp = sibling_temp(path, "write")?;
    let result = (|| -> Result<(), String> {
        // The file is already made by sibling_temp, privately; write in it.
        let mut file = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .mode(0o600)
            .custom_flags(O_NOFOLLOW_FLAG)
            .open(&tmp)
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        file.write_all(text.as_bytes())
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        file.sync_all()
            .map_err(|e| format!("{}: {}", tmp.display(), e))?;
        drop(file);
        fs::rename(&tmp, path).map_err(|e| format!("{}: {}", path.display(), e))
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}

fn write_config_to(path: &Path, value: &J) -> Result<(), String> {
    // The settings that are there now are kept as a copy before the new
    // ones replace them, so that one bad write can be undone. A file that
    // cannot be read is not copied over the last good copy.
    let existing = fs::read_to_string(path)
        .ok()
        .filter(|text| json_parse(text).is_some());
    if let Some(text) = existing {
        // Through the same safe writing as the settings themselves: a
        // link at the backup place must not lead the copy astray.
        let backup = path.with_extension("json.bak");
        let _ = write_private_file(&backup, &text);
        let _ = fs::set_permissions(&backup, fs::Permissions::from_mode(0o600));
    }
    write_private_file(path, &value.render())
}

/// Read the view settings of the folders from the given file. A file that
/// is not there yet holds no settings. A file that is there but cannot be
/// parsed is an error: it is not taken for an empty one, or writing the
/// empty settings back would drop every setting of the user.
fn read_folders_file(path: &Path) -> Result<J, String> {
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => "{}".into(),
        Err(e) => return Err(format!("{}: {}", path.display(), e)),
    };
    json_parse(text.trim()).ok_or_else(|| format!("{} cannot be read", path.display()))
}

/// Write the view settings of the folders to the given file. The old file
/// is kept until the new one is complete.
fn write_folders_file(path: &Path, text: &str) -> Result<(), String> {
    write_private_file(path, text)
}

// The lock of the one instance. The standard library has no file lock, so
// the call of the system is used directly. LOCK_EX | LOCK_NB.
extern "C" {
    fn flock(fd: i32, operation: i32) -> i32;
}

/// Hold the lock of the one running instance. The first instance keeps the
/// answer and lives on until its input is closed; a second one is told that
/// the place is taken and leaves.
fn cmd_instance_lock(path: &str) -> Result<String, String> {
    let path = PathBuf::from(path);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    }
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .mode(0o600)
        .open(&path)
        .map_err(|e| format!("{}: {}", path.display(), e))?;
    let locked = unsafe { flock(file.as_raw_fd(), 2 | 4) };
    if locked != 0 {
        let error = std::io::Error::last_os_error();
        if error.kind() == std::io::ErrorKind::WouldBlock {
            return Ok("{\"ok\":true,\"locked\":false}".into());
        }
        return Err(format!("{}: {}", path.display(), error));
    }
    // The answer is written before the wait, the interface needs it to show
    // the window. The lock is held as long as this process lives; the input
    // is closed when the app leaves.
    {
        let mut out = std::io::stdout();
        let _ = out.write_all(b"{\"ok\":true,\"locked\":true}\n");
        let _ = out.flush();
    }
    let mut input = std::io::stdin();
    let mut byte = [0u8; 1];
    loop {
        match input.read(&mut byte) {
            Ok(0) => break,
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
    }
    std::process::exit(0);
}

/// The view settings of the folders, as they are stored in the file of the
/// folders.
fn cmd_folders_get() -> Result<String, String> {
    let value = read_folders_file(&folders_path())?;
    Ok(format!(
        "{{\"ok\":true,\"folders\":{}}}",
        value.render()
    ))
}

/// Write the view settings of the folders.
fn cmd_folders_set(raw: &str) -> Result<String, String> {
    let value = json_parse(raw).ok_or_else(|| "invalid json value".to_string())?;
    let text = value.render();
    write_folders_file(&folders_path(), &text)?;
    Ok(format!(
        "{{\"ok\":true,\"folders\":{}}}",
        text
    ))
}

/// The keys a settings file of an older version of the helper holds. Such a
/// file keeps the settings directly instead of a "settings" entry.
const LEGACY_SETTING_KEYS: &[&str] = &[
    "fontSize",
    "compactFontSize",
    "gridFontSize",
    "listFontSize",
    "iconSize",
    "spacing",
    "toolbarSize",
    "rowHeight",
    "radius",
    "statusBarHeight",
    "statusBarFontSize",
    "theme",
    "accentName",
    "defaultViewMode",
    "defaultShowTree",
    "defaultSortKey",
    "defaultSortOrder",
    "folderSettings",
    "openTabs",
    "activeTabIndex",
    "startupTabs",
    "foldersFirst",
    "showHidden",
    "showExtensions",
    "showSidebar",
    "showStatusBar",
    "previewImages",
    "flowColumns",
    "filter",
    "filters",
    "categories",
    "detailColumns",
    "detailColumnsByType",
    "dateFiltersByType",
    "activeDateFilters",
    "dateFilterScope",
    "toolbarOrder",
    "toolbarHidden",
    "lastPath",
    "language",
    "viewScale",
    "scrollDirection",
];

/// The settings of a file that was written before the settings were wrapped
/// into their own entry.
fn legacy_settings(cfg: &J) -> Option<J> {
    let fields = match cfg {
        J::Obj(fields) => fields,
        _ => return None,
    };
    if !fields
        .iter()
        .any(|(key, _)| LEGACY_SETTING_KEYS.contains(&key.as_str()))
    {
        return None;
    }
    let clean: Vec<(String, J)> = fields
        .iter()
        .filter(|(key, _)| LEGACY_SETTING_KEYS.contains(&key.as_str()))
        .cloned()
        .collect();
    Some(J::Obj(clean))
}

/// Whether the settings file is there, and whether it can be understood.
///
/// A file that is not there at all is not a fault: the defaults may be
/// written. A file that is there but cannot be read must not be written
/// over, for the values of the user may still be in it.
fn settings_file_state() -> (bool, bool) {
    settings_file_state_at(&config_path())
}

fn settings_file_state_at(path: &Path) -> (bool, bool) {
    let backup = path.with_extension("json.bak");
    if !path.exists() && !backup.exists() {
        return (false, true);
    }
    let readable = fs::read_to_string(path)
        .ok()
        .and_then(|text| json_parse(&text))
        .is_some()
        || fs::read_to_string(&backup)
            .ok()
            .and_then(|text| json_parse(&text))
            .is_some();
    (true, readable)
}

fn cmd_config_get(key: Option<&str>) -> Result<String, String> {
    let cfg = read_config();
    match key {
        None => Ok(format!("{{\"ok\":true,\"config\":{}}}", cfg.render())),
        Some(k) => {
            let value = match jget(&cfg, k).cloned() {
                Some(J::Null) | None => {
                    // A file of an older version keeps the settings directly.
                    if k == "settings" {
                        legacy_settings(&cfg).unwrap_or(J::Null)
                    } else {
                        J::Null
                    }
                }
                Some(value) => value,
            };
            if k == "settings" {
                // The program is told whether there is a settings file and
                // whether it can be read, so that it writes the defaults
                // only when nothing of the user can be lost.
                let (exists, readable) = settings_file_state();
                return Ok(format!(
                    "{{\"ok\":true,\"value\":{},\"exists\":{},\"readable\":{}}}",
                    value.render(),
                    exists,
                    readable
                ));
            }
            Ok(format!("{{\"ok\":true,\"value\":{}}}", value.render()))
        }
    }
}

fn cmd_config_set(key: &str, raw: &str) -> Result<String, String> {
    let value = json_parse(raw).ok_or_else(|| format!("invalid json value: {}", raw))?;
    let cfg = read_config();
    let mut fields = match cfg {
        J::Obj(f) => f,
        _ => Vec::new(),
    };
    if key == "settings" {
        // The settings are written as a whole, the entries of a file that
        // was written by an older version are dropped.
        fields = Vec::new();
    } else {
        fields.retain(|(k, _)| k != key);
    }
    fields.push((key.to_string(), value));
    let new_cfg = J::Obj(fields);
    write_config(&new_cfg)?;
    Ok(format!("{{\"ok\":true,\"config\":{}}}", new_cfg.render()))
}

// ------------------------------------------------------- places and volumes

fn home_dir() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/".into()))
}

fn xdg_dir(env_key: &str, fallback: &str) -> PathBuf {
    if let Ok(v) = env::var(env_key) {
        if !v.is_empty() {
            return PathBuf::from(v);
        }
    }
    home_dir().join(fallback)
}

fn cmd_places() -> Result<String, String> {
    let home = home_dir();
    let mut places: Vec<String> = Vec::new();
    let mut push = |label: &str, path: PathBuf, icon: &str| {
        let exists = path.is_dir();
        if !exists {
            return;
        }
        places.push(format!(
            "{{\"label\":{},\"path\":{},\"icon\":{}}}",
            jstr(label),
            jstr(&path.to_string_lossy()),
            jstr(icon)
        ));
    };
    push("Home", home.clone(), "home");
    push("Desktop", xdg_dir("XDG_DESKTOP_DIR", "Desktop"), "desktop");
    push(
        "Documents",
        xdg_dir("XDG_DOCUMENTS_DIR", "Documents"),
        "document",
    );
    push(
        "Downloads",
        xdg_dir("XDG_DOWNLOADS_DIR", "Downloads"),
        "download",
    );
    push("Music", xdg_dir("XDG_MUSIC_DIR", "Music"), "audio");
    push("Pictures", xdg_dir("XDG_PICTURES_DIR", "Pictures"), "image");
    push("Videos", xdg_dir("XDG_VIDEOS_DIR", "Videos"), "video");
    push("Trash", trash_root().join("files"), "trash");
    Ok(format!("{{\"ok\":true,\"places\":[{}]}}", places.join(",")))
}

// The layout of struct statvfs of glibc. It has to be exactly the size of
// the structure of the system: a structure that is too small is written
// past and breaks the program.
#[repr(C)]
struct StatVfs {
    f_bsize: u64,
    f_frsize: u64,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: u64,
    f_flag: u64,
    f_namemax: u64,
    f_type: u32,
    f_spare: [i32; 5],
}

#[cfg(target_pointer_width = "64")]
extern "C" {
    fn statvfs(path: *const std::ffi::c_char, buf: *mut StatVfs) -> i32;
}

// The counters of statvfs are 32 bit wide on a 32 bit system, statvfs64
// has the counters of the structure above.
#[cfg(not(target_pointer_width = "64"))]
extern "C" {
    fn statvfs64(path: *const std::ffi::c_char, buf: *mut StatVfs) -> i32;
}

fn disk_info(path: &Path) -> Option<(u64, u64)> {
    let c = std::ffi::CString::new(path.to_string_lossy().as_bytes()).ok()?;
    let mut st = StatVfs {
        f_bsize: 0,
        f_frsize: 0,
        f_blocks: 0,
        f_bfree: 0,
        f_bavail: 0,
        f_files: 0,
        f_ffree: 0,
        f_favail: 0,
        f_fsid: 0,
        f_flag: 0,
        f_namemax: 0,
        f_type: 0,
        f_spare: [0; 5],
    };
    #[cfg(target_pointer_width = "64")]
    let rc = unsafe { statvfs(c.as_ptr(), &mut st) };
    #[cfg(not(target_pointer_width = "64"))]
    let rc = unsafe { statvfs64(c.as_ptr(), &mut st) };
    if rc != 0 {
        return None;
    }
    let total = st.f_blocks.saturating_mul(st.f_frsize);
    let free = st.f_bavail.saturating_mul(st.f_frsize);
    Some((total, free))
}

fn cmd_disk(path: &str) -> Result<String, String> {
    let target = Path::new(path);
    let (total, free) =
        disk_info(target).ok_or_else(|| format!("could not read filesystem space for {}", path))?;
    Ok(format!(
        "{{\"ok\":true,\"total\":{},\"free\":{}}}",
        total, free
    ))
}

/// The mount table writes a space as \040, a tab as \011 and a backslash
/// as \134.
fn unescape_mount(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\' && i + 4 <= bytes.len() {
            let octal = &text[i + 1..i + 4];
            if octal.bytes().all(|b| (b'0'..=b'7').contains(&b)) {
                if let Ok(value) = u8::from_str_radix(octal, 8) {
                    out.push(value);
                    i += 4;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The kind of the device behind a mount, so that the view can draw an
/// icon of its own for each of them: a network share, a stick on the usb
/// bus, a drive of the nvme bus, a solid state or a turning plate, a sata
/// device whose media is not known, or a plain disk.
fn device_kind(device: &str, fstype: &str) -> &'static str {
    // The filesystems that live on other machines.
    match fstype {
        "nfs" | "nfs4" | "cifs" | "smb" | "smb2" | "sshfs" | "ncpfs" | "afs" | "9p"
        | "davfs2" | "fuse.sshfs" | "fuse.rclone" | "fuse.gvfsd-ftp"
        | "fuse.gvfsd-fuse" => return "network",
        _ => {}
    }
    // A device written like "//server/share" or "host:/export" holds no
    // local disk, it comes over the network. The pseudo filesystems of
    // the kernel (proc, sys, devpts) are not disks, but they are not
    // network either, they stay plain.
    if !device.starts_with("/dev/") {
        if device.starts_with("//") || device.contains(":/") || device.contains("://") {
            return "network";
        }
        return "disk";
    }
    let name = device.rsplit('/').next().unwrap_or("");
    if name.is_empty() {
        return "disk";
    }
    // The bus of the device shows in the path it has in sysfs, the path
    // goes over the controllers it hangs on.
    let syspath = fs::canonicalize(format!("/sys/class/block/{}", name))
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default();
    if syspath.contains("/usb") {
        return "usb";
    }
    if syspath.contains("/nvme") {
        return "nvme";
    }
    // A turning plate answers "1", a solid state answers "0". A partition
    // does not carry the flag, the disk it belongs to lies in the folder
    // above it in sysfs.
    if let Some(plate) = rotational(name).or_else(|| {
        let disk = std::path::Path::new(&syspath)
            .parent()
            .and_then(|d| d.file_name())
            .map(|d| d.to_string_lossy().to_string());
        match disk {
            Some(d) if d != name => rotational(&d),
            _ => None,
        }
    }) {
        return if plate { "hdd" } else { "ssd" };
    }
    if syspath.contains("/ata") || syspath.contains("/sata") {
        return "sata";
    }
    "disk"
}

/// Whether the plate of a disk turns. None when the kernel says nothing.
fn rotational(name: &str) -> Option<bool> {
    let text = fs::read_to_string(format!("/sys/class/block/{}/queue/rotational", name)).ok()?;
    match text.trim() {
        "1" => Some(true),
        "0" => Some(false),
        _ => None,
    }
}

fn cmd_mounts() -> Result<String, String> {
    let mut mounts: Vec<String> = Vec::new();
    let mut seen: BTreeMap<String, ()> = BTreeMap::new();
    if let Ok(text) = fs::read_to_string("/proc/mounts") {
        for line in text.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() < 3 {
                continue;
            }
            let device = unescape_mount(parts[0]);
            let mount = unescape_mount(parts[1]);
            let fstype = parts[2];
            // Only drop clearly virtual / kernel filesystems; real block
            // device mounts (including /, /tmp, /run when they are real
            // partitions) are shown so every mounted disk appears.
            if fstype == "squashfs"
                || fstype == "autofs"
                || fstype == "tmpfs"
                || fstype == "cgroup2"
                || fstype == "efivarfs"
                || fstype == "debugfs"
                || fstype == "tracefs"
                || fstype == "configfs"
                || fstype == "fusectl"
                || fstype == "bpf"
                || fstype == "securityfs"
                || fstype == "pstore"
                || fstype == "mqueue"
                || fstype == "hugetlbfs"
                || fstype == "binfmt_misc"
            {
                continue;
            }
            if seen.insert(mount.clone(), ()).is_some() {
                continue;
            }
            // Prefer the filesystem volume label over the device name
            // (e.g. "MyData" instead of "sda1").
            let label = fs_label(&device)
                .filter(|l| !l.is_empty())
                .unwrap_or_else(|| {
                    // The name of the folder where the disk is mounted.
                    let name = mount.rsplit('/').next().unwrap_or(&mount);
                    if !name.is_empty() {
                        return name.to_string();
                    }
                    // The root has no folder of its own, the device names it.
                    device
                        .rsplit('/')
                        .next()
                        .filter(|d| !d.is_empty())
                        .unwrap_or(&mount)
                        .to_string()
                });
            let (total, free) = disk_info(Path::new(&mount)).unwrap_or((0, 0));
            let kind = device_kind(&device, fstype);
            mounts.push(format!(
                "{{\"label\":{},\"path\":{},\"device\":{},\"kind\":{},\"total\":{},\"free\":{}}}",
                jstr(&label),
                jstr(&mount),
                jstr(&device),
                jstr(kind),
                total,
                free
            ));
        }
    }
    Ok(format!("{{\"ok\":true,\"mounts\":[{}]}}", mounts.join(",")))
}

// Can the device be taken out of the machine? The kernel says it with a
// flag of its own.
fn removable_flag(name: &str) -> bool {
    fs::read_to_string(format!("/sys/class/block/{}/removable", name))
        .map(|t| t.trim() == "1")
        .unwrap_or(false)
}

// Does the device hang on the usb bus? The path of the device in sysfs
// runs over the controllers it is plugged into.
fn is_usb_device(name: &str) -> bool {
    fs::canonicalize(format!("/sys/class/block/{}", name))
        .map(|p| p.to_string_lossy().contains("/usb"))
        .unwrap_or(false)
}

// The size of a block device in bytes. The kernel counts it in blocks of
// 512 bytes.
fn block_size(name: &str) -> u64 {
    let sectors: u64 = fs::read_to_string(format!("/sys/class/block/{}/size", name))
        .ok()
        .and_then(|t| t.trim().parse().ok())
        .unwrap_or(0);
    sectors * 512
}

// The partitions of a disk. They lie in the folder of the disk in sysfs,
// and each of them tells its own number in a file of its own.
fn block_partitions(name: &str) -> Vec<String> {
    let mut parts: Vec<String> = Vec::new();
    if let Ok(entries) = fs::read_dir(format!("/sys/class/block/{}", name)) {
        for entry in entries.flatten() {
            let part = entry.file_name().to_string_lossy().to_string();
            if !part.starts_with(name) || part.len() <= name.len() {
                continue;
            }
            if Path::new(&format!("/sys/class/block/{}/partition", part)).exists() {
                parts.push(part);
            }
        }
    }
    parts.sort();
    parts
}

// The folder where the device is mounted, when it is mounted at all.
fn mount_point_of(device: &str) -> Option<String> {
    let text = fs::read_to_string("/proc/mounts").ok()?;
    for line in text.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() < 3 {
            continue;
        }
        if unescape_mount(parts[0]) == device {
            return Some(unescape_mount(parts[1]));
        }
    }
    None
}

// What the disk manager of the desktop tells about a device: the name it
// has, the place it is mounted, the filesystem on it, and whether it keeps
// the device to itself.
struct DeviceInfo {
    label: String,
    mount: String,
    fstype: String,
    usage: String,
    ignore: bool,
}

impl DeviceInfo {
    /// Does the device carry a filesystem that can be shown and mounted?
    fn has_filesystem(&self) -> bool {
        if !self.usage.is_empty() {
            return self.usage == "filesystem";
        }
        !self.fstype.is_empty() && self.fstype != "swap"
    }
}

fn parse_udisks_info(text: &str) -> DeviceInfo {
    let mut info = DeviceInfo {
        label: String::new(),
        mount: String::new(),
        fstype: String::new(),
        usage: String::new(),
        ignore: false,
    };
    for line in text.lines() {
        let line = line.trim();
        if let Some(rest) = line.strip_prefix("HintIgnore:") {
            info.ignore = rest.trim() == "true";
        } else if let Some(rest) = line.strip_prefix("IdLabel:") {
            info.label = rest.trim().to_string();
        } else if let Some(rest) = line.strip_prefix("IdType:") {
            info.fstype = rest.trim().to_string();
        } else if let Some(rest) = line.strip_prefix("IdUsage:") {
            info.usage = rest.trim().to_string();
        } else if let Some(rest) = line.strip_prefix("MountPoints:") {
            // A device that is mounted in more than one place is told with
            // all its places, the first one is enough here.
            info.mount = rest.trim().split_whitespace().next().unwrap_or("").to_string();
        }
    }
    info
}

// Ask the disk manager of the desktop about a device.
fn udisks_info(device: &str) -> Option<DeviceInfo> {
    let output = Command::new("udisksctl")
        .arg("info")
        .arg("-b")
        .arg(device)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout);
    Some(parse_udisks_info(&text))
}

// Without the disk manager of the desktop, the filesystem type is asked
// from lsblk. A swap signature or an empty device carries no filesystem
// that the device list should show.
fn volume_has_filesystem(device: &str) -> bool {
    let output = match Command::new("lsblk")
        .args(["-dn", "-o", "FSTYPE", "--", device])
        .output()
    {
        Ok(output) if output.status.success() => output,
        _ => return fs_label(device).is_some(),
    };
    let fstype = String::from_utf8_lossy(&output.stdout).trim().to_string();
    !fstype.is_empty() && fstype != "swap"
}

// The devices that can be plugged in and out, and the internal disks and
// partitions that carry a filesystem. Every volume of them is named: the
// partitions of a disk, or the disk itself when it has no partitions. A
// device that is mounted says where it is mounted, a device that is not
// mounted can be mounted.
fn cmd_devices() -> Result<String, String> {
    let mut disks: Vec<String> = Vec::new();
    if let Ok(entries) = fs::read_dir("/sys/class/block") {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            // The partitions are told apart by a file of their own.
            if Path::new(&format!("/sys/class/block/{}/partition", name)).exists() {
                continue;
            }
            // The made up devices are of no interest here.
            if name.starts_with("loop")
                || name.starts_with("ram")
                || name.starts_with("zram")
                || name.starts_with("dm-")
                || name.starts_with("md")
                || name.starts_with("sr")
            {
                continue;
            }
            disks.push(name);
        }
    }
    disks.sort();
    let mut devices: Vec<String> = Vec::new();
    for disk in &disks {
        let parts = block_partitions(disk);
        let volumes = if parts.is_empty() {
            vec![disk.clone()]
        } else {
            parts
        };
        let removable = removable_flag(disk);
        let usb = is_usb_device(disk);
        for volume in volumes {
            let device = format!("/dev/{}", volume);
            let size = block_size(&volume);
            // A device that holds nothing cannot be mounted.
            if size == 0 {
                continue;
            }
            // The disk manager of the desktop knows the device best: it
            // says where the device is mounted, which filesystem it holds
            // and which partitions it keeps for itself.
            let info = udisks_info(&device);
            if let Some(ref i) = info {
                if i.ignore {
                    continue;
                }
            }
            let has_fs = match &info {
                Some(i) if i.has_filesystem() => true,
                Some(i) if !i.fstype.is_empty() || !i.usage.is_empty() => false,
                _ => volume_has_filesystem(&device),
            };
            // A stick or a drive on the USB bus is shown even when it is
            // not formatted yet. An internal disk or partition is shown
            // when it carries a filesystem, so a newly formatted volume
            // appears in the devices panel and the sidebar.
            if !removable && !usb && !has_fs {
                continue;
            }
            let path = match info {
                Some(ref i) if !i.mount.is_empty() => Some(i.mount.clone()),
                _ => mount_point_of(&device),
            };
            let label = match info {
                Some(ref i) if !i.label.is_empty() => i.label.clone(),
                _ => fs_label(&device).unwrap_or_default(),
            };
            let fstype = info
                .as_ref()
                .map(|i| i.fstype.as_str())
                .unwrap_or("");
            let kind = device_kind(&device, fstype);
            // The room of the device is only known when it is mounted.
            let (total, free) = match path {
                Some(ref mount) => disk_info(Path::new(mount)).unwrap_or((0, 0)),
                None => (0, 0),
            };
            devices.push(format!(
                "{{\"device\":{},\"disk\":{},\"label\":{},\"size\":{},\"mounted\":{},\"path\":{},\"kind\":{},\"removable\":{},\"total\":{},\"free\":{}}}",
                jstr(&device),
                jstr(&format!("/dev/{}", disk)),
                jstr(&label),
                size,
                jbool(path.is_some()),
                jstr(path.as_deref().unwrap_or("")),
                jstr(kind),
                jbool(removable),
                total,
                free
            ));
        }
    }
    Ok(format!("{{\"ok\":true,\"devices\":[{}]}}", devices.join(",")))
}

// Mount, unmount or take out a device. The disk manager of the desktop
// does the work, so that the rules of the system are kept.
fn cmd_udisks(action: &str, device: &str) -> Result<String, String> {
    let mut command = Command::new("udisksctl");
    command.arg(action).arg("-b").arg(device);
    let output = command
        .output()
        .map_err(|e| format!("{}: {}", action, e))?;
    let said = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if !output.status.success() {
        let text = String::from_utf8_lossy(&output.stderr).trim().to_string();
        let text = if text.is_empty() { said.clone() } else { text };
        // The program writes the name of the error in front of the text.
        let mut wrong = String::new();
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line == "Usage:" || line.starts_with("Use \"udisksctl") {
                continue;
            }
            if let Some(rest) = line.strip_prefix("GError: ") {
                wrong = rest.trim().to_string();
            } else if wrong.is_empty() {
                wrong = line.to_string();
            }
            if !wrong.is_empty() {
                break;
            }
        }
        // The name of the error of the disk manager is of no use here.
        let wrong = wrong.replace("GDBus.Error:org.freedesktop.UDisks2.Error.", "");
        return Err(if wrong.is_empty() {
            format!("{} failed", action)
        } else {
            wrong
        });
    }
    Ok(format!(
        "{{\"ok\":true,\"message\":{},\"path\":{}}}",
        jstr(&said),
        jstr(&mount_point_of(device).unwrap_or_default())
    ))
}

/// Read the filesystem volume label from sysfs for a block device.
/// Returns the label if found, otherwise None.
fn fs_label(device: &str) -> Option<String> {
    if !device.starts_with("/dev/") {
        return None;
    }
    // The labels live in /dev/disk/by-label as links that point at the
    // device they belong to. That is where the name of the volume of a
    // disk is kept.
    if let Ok(target) = fs::canonicalize(device) {
        if let Ok(entries) = fs::read_dir("/dev/disk/by-label") {
            for entry in entries.flatten() {
                let link = entry.path();
                if fs::canonicalize(&link).ok().as_deref() == Some(target.as_path()) {
                    let name = entry.file_name().to_string_lossy().to_string();
                    if !name.is_empty() {
                        return Some(name);
                    }
                }
            }
        }
    }
    // Some systems write the label in the uevent of the device.
    let devname = &device[5..];
    let uevent = format!("/sys/class/block/{}/uevent", devname);
    let text = fs::read_to_string(&uevent).ok()?;
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("ID_FS_LABEL=") {
            if !rest.is_empty() {
                return Some(rest.to_string());
            }
        }
    }
    None
}

fn cmd_home() -> Result<String, String> {
    Ok(format!(
        "{{\"ok\":true,\"home\":{}}}",
        jstr(&home_dir().to_string_lossy())
    ))
}

// -------------------------------------------------------- thumbnails

/// The last line that is not empty. The tools of the system say a lot, the
/// last line is the one that tells what went wrong.
pub fn last_line(text: &str) -> String {
    let mut out = String::new();
    for line in text.lines() {
        let line = line.trim();
        if !line.is_empty() {
            out = line.to_string();
        }
    }
    out
}

/// Generate a thumbnail for a file: ffmpegthumbnailer for videos,
/// pdftoppm for PDFs. Returns {"ok":true,"thumb":"<path>"} on success.
fn cmd_thumbnail(args: &[String]) -> Result<String, String> {
    if args.len() < 2 {
        return Err("thumbnail requires <file> <output>".into());
    }
    let file = Path::new(args[0].as_str());
    let output = Path::new(args[1].as_str());
    let size = args.get(2).and_then(|s| s.parse::<u32>().ok()).unwrap_or(256);
    require_regular_file(file)?;

    let ext = file.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();

    // A thumbnail that is already there and is not older than the file is
    // used as it is. Without this every start of the program would decode
    // every video of the page again, even though the picture is in the
    // cache already.
    if let Ok(info) = fs::metadata(output) {
        if info.len() > 0 {
            let old = info.modified().ok();
            let fresh = fs::metadata(file).ok().and_then(|m| m.modified().ok());
            let usable = match (old, fresh) {
                (Some(old), Some(fresh)) => old >= fresh,
                (Some(_), None) => true,
                _ => false,
            };
            if usable {
                return Ok(format!(
                    "{{\"ok\":true,\"thumb\":{},\"cached\":true}}",
                    jstr(&output.to_string_lossy())
                ));
            }
        }
    }

    // The kind of the file is the one that the file manager knows it by, so
    // that every video and every book of pages gets a picture.
    let name = file
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_default();
    let category = categorize(&name, &ext, false);

    if category == "video" {
        // ffmpegthumbnailer writes directly to the output path. When the
        // tool does not run, one frame is taken with ffmpeg instead.
        let tool = crate::ffmpeg::resolve("ffmpegthumbnailer");
        let result = match tool {
            Ok((program, _)) => Command::new(&program)
                .arg("-i").arg(file)
                .arg("-o").arg(output)
                .arg("-s").arg(size.to_string())
                .arg("-q").arg("10")
                .arg("-c").arg("png")
                .output()
                .map_err(|e| format!("ffmpegthumbnailer error: {}", e))?,
            Err(_) => {
                let (program, _) = crate::ffmpeg::resolve("ffmpeg")?;
                let take = |seek: &str| {
                    Command::new(&program)
                        .arg("-y")
                        .arg("-ss").arg(seek)
                        .arg("-i").arg(file)
                        .arg("-frames:v").arg("1")
                        .arg("-vf").arg(format!("scale={}:-1", size))
                        .arg("-c:v").arg("png")
                        .arg(output)
                        .output()
                };
                let mut result =
                    take("5").map_err(|e| format!("ffmpeg error: {}", e))?;
                // A short clip has no picture at five seconds, and ffmpeg
                // can say yes without writing one: then the start is tried.
                let made = |r: &std::process::Output| {
                    r.status.success()
                        && fs::metadata(output).map(|m| m.len() > 0).unwrap_or(false)
                };
                if !made(&result) {
                    if let Ok(fallback) = take("0") {
                        if made(&fallback) || !result.status.success() {
                            result = fallback;
                        }
                    }
                }
                if !result.status.success() {
                    return Err(format!(
                        "thumbnail generation failed for {}: {}",
                        file.display(),
                        last_line(&String::from_utf8_lossy(&result.stderr))
                    ));
                }
                result
            }
        };
        if !result.status.success() {
            return Err(format!(
                "thumbnail generation failed for {}: {}",
                file.display(),
                last_line(&String::from_utf8_lossy(&result.stderr))
            ));
        }
    } else if category == "pdf" {
        // pdftoppm writes to <prefix>.png when it is told to write only the
        // first page, the file is moved to the output path afterwards.
        let parent = output.parent().unwrap_or(Path::new("."));
        let stem = output.file_stem().unwrap_or_default().to_string_lossy();
        // A fresh private prefix: two thumbnails of files with the same
        // name must not write over each other.
        let prefix = sibling_temp(&parent.join(format!("{}_thumb", stem)), "pdf")?;
        let _ = fs::remove_file(&prefix);
        let generated = PathBuf::from(format!("{}.png", prefix.to_string_lossy()));
        let result = Command::new("pdftoppm")
            .arg("-f").arg("1")
            .arg("-l").arg("1")
            .arg("-singlefile")
            .arg("-scale-to").arg(size.to_string())
            .arg("-png").arg(file)
            .arg(&prefix)
            .output()
            .map_err(|e| format!("pdftoppm error: {}", e))?;
        if !result.status.success() || !generated.exists() {
            // The page could not be read, the picture is not there.
            let _ = fs::remove_file(&generated);
            let _ = fs::remove_file(&prefix);
            return Err(format!(
                "no picture could be read from {}: {}",
                file.display(),
                last_line(&String::from_utf8_lossy(&result.stderr))
            ));
        }
        let moved = fs::rename(&generated, output)
            .map_err(|e| format!("failed to move thumbnail: {}", e));
        let _ = fs::remove_file(&prefix);
        moved?;
    } else {
        return Err(format!("thumbnail not supported for .{}", ext));
    }

    // The picture must be there, otherwise the tile of the file would wait
    // for a picture that will never come.
    if !output.exists() {
        return Err(format!("no picture was made for {}", file.display()));
    }

    Ok(format!(
        "{{\"ok\":true,\"thumb\":{}}}",
        jstr(&output.to_string_lossy())
    ))
}

// ------------------------------------------------------------------ theming

/// The theme of the desktop: the colour scheme, the accent colour and the
/// name of the icon theme.
fn cmd_system() -> Result<String, String> {
    let scheme = theme::color_scheme().unwrap_or_default();
    let accent = theme::accent_color().unwrap_or_default();
    let icons = theme::icon_theme();
    Ok(format!(
        "{{\"ok\":true,\"colorScheme\":{},\"accent\":{},\"iconTheme\":{}}}",
        jstr(&scheme),
        jstr(&accent),
        jstr(&icons)
    ))
}

/// Copy text to the system clipboard using wl-copy or xclip.
fn cmd_clipboard(text: &str) -> Result<String, String> {
    use std::io::Write;
    use std::process::Stdio;
    // The tools of the clipboard serve the text to the other programs. The
    // text is handed over through the pipe, and the end of the pipe tells
    // the tool that it has all of it. The tool of Wayland gives up soon
    // after that, so its end is waited for a moment: it tells whether the
    // text was really taken. The tool of X11 stays alive and is not waited
    // for, a wait would never end.
    let tools = clipboard_tools(vec!["wl-copy"], vec!["xclip", "-selection", "clipboard"]);
    for tool in &tools {
        let mut command = Command::new(tool[0]);
        command.args(&tool[1..]);
        command.stdin(Stdio::piped());
        command.stdout(Stdio::null());
        command.stderr(Stdio::null());
        if let Ok(mut child) = command.spawn() {
            if let Some(mut stdin) = child.stdin.take() {
                if stdin.write_all(text.as_bytes()).is_err() {
                    // The tool did not take the text: it is given up, and
                    // the next tool of the list is tried.
                    let _ = child.kill();
                    let _ = child.wait();
                    continue;
                }
            }
            // The pipe is gone with the writing end, the tool serves the
            // text out of its own memory from now on.
            if tool[0] == "wl-copy" {
                match ended_in_time(child, 3000) {
                    Some(true) => return Ok("{\"ok\":true}".into()),
                    // It has failed, the next tool of the list is tried.
                    Some(false) => continue,
                    // It does not end, it serves the clipboard itself.
                    None => return Ok("{\"ok\":true}".into()),
                }
            }
            // The tool of X11 serves the clipboard itself and stays behind
            // as a child of no one.
            return Ok("{\"ok\":true}".into());
        }
    }
    Err("clipboard tool not available".into())
}

/// The kind of a picture, so that the program that receives it knows what
/// it gets. A file of another kind has no picture in it.
fn image_mime_for(path: &Path) -> Option<&'static str> {
    let name = path.file_name()?.to_string_lossy().to_lowercase();
    let ext = name.rsplit('.').next().unwrap_or("");
    match ext {
        "png" => Some("image/png"),
        "jpg" | "jpeg" | "jpe" => Some("image/jpeg"),
        "webp" => Some("image/webp"),
        "gif" => Some("image/gif"),
        "bmp" => Some("image/bmp"),
        "svg" => Some("image/svg+xml"),
        "avif" => Some("image/avif"),
        "tif" | "tiff" => Some("image/tiff"),
        "heic" => Some("image/heic"),
        _ => None,
    }
}

/// Put a picture itself on the clipboard of the desktop, so that it can be
/// pasted into a text, a chat or a drawing program. The tool of X11 serves
/// the clipboard and stays alive, it must not be waited for.
fn cmd_clipboard_image(path: &str) -> Result<String, String> {
    let file = PathBuf::from(path);
    if !entry_exists(&file) {
        return Err(missing_message(&file));
    }
    match fs::metadata(&file) {
        Ok(meta) if meta.is_file() => {}
        _ => return Err("the file does not hold a picture".into()),
    }
    let mime = image_mime_for(&file).ok_or("the file does not hold a picture")?;
    // The picture itself is handed over through the pipe: wl-copy takes a
    // file that is named on the command line for the text to copy. It is
    // streamed, not held in memory, so a very large picture cannot take the
    // memory of the computer.
    let tools = clipboard_tools(
        vec!["wl-copy", "--type", mime],
        vec!["xclip", "-selection", "clipboard", "-t", mime],
    );
    for tool in &tools {
        let mut command = Command::new(tool[0]);
        command.args(&tool[1..]);
        command.stdin(Stdio::piped());
        command.stdout(Stdio::null());
        command.stderr(Stdio::null());
        let mut child = match command.spawn() {
            Ok(child) => child,
            Err(_) => continue,
        };
        {
            let mut stdin = match child.stdin.take() {
                Some(stdin) => stdin,
                None => {
                    let _ = child.kill();
                    let _ = child.wait();
                    continue;
                }
            };
            let copied = fs::File::open(&file)
                .map_err(|_| "the file could not be read".to_string())
                .and_then(|mut source| {
                    std::io::copy(&mut source, &mut stdin)
                        .map(|_| ())
                        .map_err(|_| "the file could not be read".to_string())
                });
            if copied.is_err() {
                // The tool did not take the picture: it is given up, and
                // the next tool of the list is tried.
                let _ = child.kill();
                let _ = child.wait();
                continue;
            }
        }
        if tool[0] == "wl-copy" {
            match ended_in_time(child, 3000) {
                Some(true) => return Ok(format!("{{\"ok\":true,\"mime\":{}}}", jstr(mime))),
                Some(false) => continue,
                None => return Ok(format!("{{\"ok\":true,\"mime\":{}}}", jstr(mime))),
            }
        }
        return Ok(format!("{{\"ok\":true,\"mime\":{}}}", jstr(mime)));
    }
    Err("clipboard tool not available".into())
}

/// The URI that names a file, as the clipboard of the desktop wants it:
/// "file:///home/user/a%20file.txt". Only the letters, the digits and the
/// few marks that may stand in a name are left as they are, everything else
/// is written as the number of its byte.
fn file_uri(path: &Path) -> String {
    let mut out = String::from("file://");
    for byte in path.as_os_str().as_bytes() {
        let c = *byte as char;
        if c.is_ascii_alphanumeric() || matches!(c, '/' | '-' | '.' | '_' | '~') {
            out.push(c);
        } else {
            out.push_str(&format!("%{:02X}", byte));
        }
    }
    out
}

/// The path that a URI of the clipboard names, when it names a file of this
/// computer. A URI of another kind names nothing here.
pub(crate) fn uri_path(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    // The name of the computer is not a part of the way. Only a computer
    // that is not named, or the one of this computer, is of account.
    let (host, rest) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, ""),
    };
    if !host.is_empty() && host != "localhost" {
        return None;
    }
    if rest.is_empty() {
        return None;
    }
    let raw = rest.as_bytes();
    let mut bytes: Vec<u8> = Vec::with_capacity(raw.len());
    let mut i = 0;
    while i < raw.len() {
        if raw[i] == b'%' && i + 2 < raw.len() {
            let hex = std::str::from_utf8(&raw[i + 1..i + 3]).ok()?;
            match u8::from_str_radix(hex, 16) {
                Ok(value) => {
                    bytes.push(value);
                    i += 3;
                    continue;
                }
                Err(_) => {}
            }
        }
        bytes.push(raw[i]);
        i += 1;
    }
    let text = String::from_utf8(bytes).ok()?;
    Some(PathBuf::from(text))
}

/// The tool of the clipboard that is given the files, and the tool that
/// takes them back. The tool of the session that runs comes first: the
/// Wayland one when the desktop speaks Wayland, the X11 one when it speaks
/// X11. The other one is tried when the first is not there or does not
/// work.
fn clipboard_tools<'a>(wayland: Vec<&'a str>, x11: Vec<&'a str>) -> Vec<Vec<&'a str>> {
    clipboard_tools_for(env::var_os("WAYLAND_DISPLAY").is_some(), wayland, x11)
}

/// The tools of the clipboard for a session that speaks Wayland or for one
/// that speaks X11.
fn clipboard_tools_for<'a>(
    wayland_session: bool,
    wayland: Vec<&'a str>,
    x11: Vec<&'a str>,
) -> Vec<Vec<&'a str>> {
    let mut tools: Vec<Vec<&'a str>> = Vec::new();
    if wayland_session {
        tools.push(wayland);
        tools.push(x11);
    } else {
        tools.push(x11);
        tools.push(wayland);
    }
    tools
}

/// Wait for a tool to end, but not longer than the given number of
/// milliseconds. It says whether the tool ended in time, and whether it
/// ended well.
fn ended_in_time(mut child: std::process::Child, millis: u64) -> Option<bool> {
    // The tool is waited for in a thread of its own, so that a tool that
    // does not end does not hold up the program.
    let (sender, receiver) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let ended = child.wait().map(|status| status.success()).unwrap_or(false);
        let _ = sender.send(ended);
    });
    match receiver.recv_timeout(std::time::Duration::from_millis(millis)) {
        Ok(ended) => Some(ended),
        Err(_) => None,
    }
}

/// The ends of the names in the words that are given to the helper. The
/// names of the files are told apart by the byte that may never stand in a
/// name; a text that has no such byte is taken line by line, so that a
/// person may hand over a list as well.
fn split_paths(text: &str) -> Vec<String> {
    let sep = if text.contains('\0') { '\0' } else { '\n' };
    text.split(sep)
        .filter(|part| !part.is_empty())
        .map(|part| part.to_string())
        .collect()
}

/// The names that are written to the helper while it runs. A long list of
/// files does not fit in a command line, the pipe holds it.
fn paths_from_stdin() -> Vec<String> {
    // The words that come through the pipe are read up to a limit, so that
    // a pipe that never ends cannot take the memory of the computer.
    let mut text = String::new();
    if std::io::stdin()
        .take(16 * 1024 * 1024 + 1)
        .read_to_string(&mut text)
        .is_err()
        || text.len() > 16 * 1024 * 1024
    {
        // Too much (or unreadable): no paths at all, so the caller says
        // so instead of quietly working on half of the list.
        return Vec::new();
    }
    split_paths(&text)
}

/// The files of a job in the background come as a JSON list through the
/// pipe: a name may hold a newline, and a selection of thousands does not
/// fit in a command line.
fn json_paths_from_stdin() -> Vec<String> {
    if std::io::stdin().is_terminal() {
        return Vec::new();
    }
    let mut text = String::new();
    if std::io::stdin()
        .take(16 * 1024 * 1024 + 1)
        .read_to_string(&mut text)
        .is_err()
        || text.len() > 16 * 1024 * 1024
    {
        return Vec::new();
    }
    match json_parse(&text) {
        Some(J::Arr(items)) => items
            .iter()
            .filter_map(|item| match item {
                J::Str(path) => Some(path.clone()),
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    }
}

/// The files that are put on the clipboard come from the command line or,
/// when it is empty, from the words that are written to the helper.
fn cmd_clipboard_files(args: &[String]) -> Result<String, String> {
    let paths = if args.is_empty() {
        paths_from_stdin()
    } else {
        args.to_vec()
    };
    cmd_clipboard_files_paths(&paths)
}

/// Put a list of files on the clipboard of the desktop, so that they can be
/// pasted into other programs. The files are named by their URIs, the way
/// the clipboard of the desktop wants it. The tool of X11 serves the
/// clipboard and stays alive, it must not be waited for.
fn cmd_clipboard_files_paths(paths: &[String]) -> Result<String, String> {
    if paths.is_empty() {
        return Err("clipboard-files requires a file".into());
    }
    let mut payload = String::new();
    for path in paths {
        payload.push_str(&file_uri(Path::new(path)));
        payload.push('\n');
    }
    let tools = clipboard_tools(
        vec!["wl-copy", "--type", "text/uri-list"],
        vec!["xclip", "-selection", "clipboard", "-t", "text/uri-list"],
    );
    for tool in &tools {
        let mut command = Command::new(tool[0]);
        command.args(&tool[1..]);
        command.stdin(Stdio::piped());
        command.stdout(Stdio::null());
        command.stderr(Stdio::null());
        let mut child = match command.spawn() {
            Ok(child) => child,
            // The tool is not there, the next one of the list is tried.
            Err(_) => continue,
        };
        {
            let mut stdin = match child.stdin.take() {
                Some(stdin) => stdin,
                None => {
                    let _ = child.kill();
                    let _ = child.wait();
                    continue;
                }
            };
            if stdin.write_all(payload.as_bytes()).is_err() {
                // The tool did not take the files: it is given up, and the
                // next tool of the list is tried.
                let _ = child.kill();
                let _ = child.wait();
                continue;
            }
            // The pipe is closed here, so that the tool knows that the
            // list of the files is complete.
        }
        if tool[0] == "wl-copy" {
            // The tool of Wayland gives up as soon as it has put the files
            // on the clipboard, and its end tells whether it has done it.
            match ended_in_time(child, 3000) {
                Some(true) => {
                    return Ok(format!("{{\"ok\":true,\"count\":{}}}", paths.len()));
                }
                Some(false) => {
                    // It has failed, the next tool of the list is tried.
                    continue;
                }
                None => {
                    // It does not end, it serves the clipboard itself. The
                    // files are most likely on it.
                    return Ok(format!("{{\"ok\":true,\"count\":{}}}", paths.len()));
                }
            }
        }
        return Ok(format!("{{\"ok\":true,\"count\":{}}}", paths.len()));
    }
    Err("clipboard tool not available".into())
}

/// The files that are on the clipboard of the desktop. The clipboard holds
/// nothing of that kind most of the time, then nothing is found.
fn cmd_clipboard_files_read() -> Result<String, String> {
    let tools = clipboard_tools(
        vec!["wl-paste", "--type", "text/uri-list"],
        vec!["xclip", "-o", "-selection", "clipboard", "-t", "text/uri-list"],
    );
    let mut had_tool = false;
    for tool in &tools {
        let mut command = Command::new(tool[0]);
        command.args(&tool[1..]);
        let run = match output_capped(&mut command, None, 1024 * 1024) {
            Ok(r) => r,
            Err(_) => continue,
        };
        had_tool = true;
        let out = &run.output;
        // The tool says with its exit that the clipboard holds nothing
        // of the kind that is asked for. A hostile clipboard owner that
        // never ends its list is cut off at the cap and skipped.
        if !out.status.success() || run.overflow {
            continue;
        }
        let text = String::from_utf8_lossy(&out.stdout);
        let mut paths: Vec<String> = Vec::new();
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() {
                continue;
            }
            if let Some(path) = uri_path(line) {
                // A file that is no longer there cannot be pasted. It is
                // left out here instead of failing the whole paste when
                // the place is checked.
                if entry_exists(&path) {
                    paths.push(path.to_string_lossy().to_string());
                }
            }
        }
        let listed = paths
            .iter()
            .map(|p| jstr(p))
            .collect::<Vec<String>>()
            .join(",");
        return Ok(format!("{{\"ok\":true,\"paths\":[{}]}}", listed));
    }
    if had_tool {
        // A tool of the clipboard is there, the clipboard simply holds no
        // files. That is not a failure, there is nothing to paste.
        return Ok("{\"ok\":true,\"paths\":[]}".into());
    }
    Err("clipboard tool not available".into())
}

/// The picture editors that are looked for, the first one that is installed
/// is used.
const IMAGE_EDITORS: [&str; 8] = [
    "gimp",
    "krita",
    "pinta",
    "photogimp",
    "mypaint",
    "darktable",
    "paint.net",
    "affinity",
];

/// Open a picture in a program that can change it. When no editor is
/// installed the program of the desktop that opens this kind of picture is
/// used.
fn cmd_image_editor(path: &str) -> Result<String, String> {
    let file = PathBuf::from(path);
    if !entry_exists(&file) {
        return Err(missing_message(&file));
    }
    let apps = apps::collect_apps();
    let mut exec = String::new();
    let mut name = String::new();
    let mut icon = String::new();
    for hint in IMAGE_EDITORS.iter() {
        for app in &apps {
            let id = app.id.to_lowercase();
            let label = app.name.to_lowercase();
            if id.contains(hint) || label.contains(hint) {
                exec = app.exec.clone();
                name = app.name.clone();
                icon = app.icon.clone();
                break;
            }
        }
        if !exec.is_empty() {
            break;
        }
    }
    if exec.is_empty() {
        // No editor is installed, a program that can show the picture is
        // used, but only one that is really there.
        let ext = file
            .extension()
            .map(|e| e.to_string_lossy().to_lowercase())
            .unwrap_or_default();
        if let Some(mime) = apps::mime_type_for(&ext) {
            for app in apps::apps_for_mime(&mime) {
                let program = app.exec.split_whitespace().next().unwrap_or("");
                if !program.is_empty() && tool_exists(program) {
                    exec = app.exec.clone();
                    name = app.name.clone();
                    icon = app.icon.clone();
                    break;
                }
            }
        }
    }
    if exec.is_empty() {
        let entry = apps::default_entry_for(&file)
            .ok_or("no program that can change a picture is installed")?;
        exec = entry.exec;
        icon = entry.icon;
    }
    let paths = vec![file.to_string_lossy().to_string()];
    apps::run_exec_with_icon(&exec, &paths, &icon)?;
    Ok(format!("{{\"ok\":true,\"app\":{}}}", jstr(&name)))
}

/// Look up icons of an icon theme. The first argument may be "dark" or
/// "light", it tells which of the two themes is used, the icons of a theme
/// are drawn for one colour scheme. An argument that begins with "--theme="
/// names the theme; without it the theme of the desktop is taken. Every name
/// that is not part of the theme is reported with an empty path.
fn cmd_icons(args: &[String]) -> Result<String, String> {
    let mut dark = true;
    let mut exact = false;
    let mut names: Vec<String> = Vec::new();
    let mut chosen: Option<String> = None;
    for (index, arg) in args.iter().enumerate() {
        if index == 0 && (arg == "dark" || arg == "light") {
            dark = arg == "dark";
            continue;
        }
        if let Some(theme) = arg.strip_prefix("--theme=") {
            chosen = Some(theme.to_string());
            continue;
        }
        if arg == "--exact" {
            // The theme was chosen by name: it is used as it is, the dark
            // look of it is a theme of its own.
            exact = true;
            continue;
        }
        names.push(arg.clone());
    }
    let icons = chosen
        .filter(|theme| !theme.is_empty())
        .unwrap_or_else(theme::icon_theme);
    let mut entries: Vec<(String, String)> = Vec::new();
    for name in &names {
        let path = if exact {
            theme::lookup_icon_exact(name, &icons)
        } else {
            theme::lookup_icon(name, &icons, dark)
        }
        .map(|path| path.to_string_lossy().to_string())
        .unwrap_or_default();
        entries.push((name.clone(), path));
    }
    let body: Vec<String> = entries
        .iter()
        .map(|(name, path)| format!("{}:{}", jstr(name), jstr(path)))
        .collect();
    Ok(format!(
        "{{\"ok\":true,\"theme\":{},\"dark\":{},\"icons\":{{{}}}}}",
        jstr(&icons),
        dark,
        body.join(",")
    ))
}

/// The icon themes that are installed and the one of the desktop.
fn cmd_icon_themes() -> Result<String, String> {
    let themes = theme::icon_themes();
    let body: Vec<String> = themes.iter().map(|theme| jstr(theme)).collect();
    Ok(format!(
        "{{\"ok\":true,\"current\":{},\"themes\":[{}]}}",
        jstr(&theme::icon_theme()),
        body.join(",")
    ))
}

// ------------------------------------------------ work in the background

// Copying, moving, deleting and trashing outlive the window. The files
// wait in a queue of their own on the disk, and a runner that was taken
// out of the session of the window works through it. The window only
// watches the state the runner writes, so closing it stops nothing.

/// The values of the language file that are edited in the settings,
/// given as one JSON object through the pipe.
fn json_object_from_stdin() -> Vec<(String, String)> {
    if std::io::stdin().is_terminal() {
        return Vec::new();
    }
    let mut text = String::new();
    if std::io::stdin()
        .take(16 * 1024 * 1024 + 1)
        .read_to_string(&mut text)
        .is_err()
        || text.len() > 16 * 1024 * 1024
    {
        return Vec::new();
    }
    match json_parse(&text) {
        Some(J::Obj(pairs)) => pairs
            .into_iter()
            .filter_map(|(key, value)| match value {
                J::Str(s) => Some((key, s)),
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    }
}

/// The key of a translation line ("key": "value",), taken from the part
/// before the colon. None for every other kind of line.
fn translation_key(line: &str) -> Option<String> {
    let trimmed = line.trim_start();
    if !trimmed.starts_with('"') {
        return None;
    }
    let rest = &trimmed[1..];
    let end = rest.find('"')?;
    let key = &rest[..end];
    if rest[end + 1..].trim_start().starts_with(':') {
        Some(key.to_string())
    } else {
        None
    }
}

/// Save every string of a language: the file of the language keeps its
/// lines and their order, the values of the lines that are edited are
/// replaced, and strings the file does not have yet are lines at the end
/// of the list. The file is written beside itself and moved over, so a
/// reader never sees half of it.
fn cmd_lang_save(path: &str, values: &[(String, String)]) -> Result<String, String> {
    let place = Path::new(path);
    let text = fs::read_to_string(place).map_err(|e| format!("{}: {}", path, e))?;
    let mut wanted: std::collections::HashMap<&str, &str> = std::collections::HashMap::new();
    for (key, value) in values {
        // An empty text is the English showing through, not a string to
        // write: it must not empty a line that is there, nor add an empty
        // entry for a key the file does not have.
        if !value.is_empty() {
            wanted.insert(key, value);
        }
    }
    let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();
    let mut lines: Vec<String> = Vec::new();
    for line in text.lines() {
        match translation_key(line) {
            Some(key) if wanted.contains_key(key.as_str()) => {
                seen.insert(key.clone());
                // The colon after the closing quote of the key; a colon
                // inside the key itself must not be taken for it.
                let trimmed = line.trim_start();
                let leading = line.len() - trimmed.len();
                let after = leading + 1 + key.len() + 1;
                let colon = line[after.min(line.len())..]
                    .find(':')
                    .map(|at| (after.min(line.len()) + at).min(line.len().saturating_sub(1)))
                    .unwrap_or(0);
                let comma = if line.trim_end().ends_with(',') {
                    ","
                } else {
                    ""
                };
                lines.push(format!(
                    "{} {}",
                    &line[..=colon],
                    format!("{}{}", jstr(wanted[key.as_str()]), comma)
                ));
            }
            _ => lines.push(line.to_string()),
        }
    }
    // Strings the file does not have yet go at the end of the list. The
    // last entry of the list has no comma after it; it gains one. A key
    // sent twice is written once, with the last text it was sent with.
    let mut missing: Vec<&(String, String)> = Vec::new();
    let mut missing_seen: std::collections::HashSet<&str> = std::collections::HashSet::new();
    for pair in values.iter().rev() {
        let (key, value) = pair;
        if !value.is_empty()
            && !seen.contains(key.as_str())
            && missing_seen.insert(key.as_str())
        {
            missing.push(pair);
        }
    }
    missing.reverse();
    if !missing.is_empty() {
        // The strings stand in one object: they end at the closing
        // brace that follows the last string line, whatever the rest of
        // the file does after it. A file that has no strings at all has
        // no place for new ones.
        let last_string = lines
            .iter()
            .rposition(|line| translation_key(line).is_some());
        let last_string = match last_string {
            Some(at) => at,
            None => {
                return Err(format!(
                    "{}: the file holds no strings, nothing was saved",
                    path
                ))
            }
        };
        let close = lines[last_string + 1..]
            .iter()
            .position(|line| line.trim_start().starts_with('}'))
            .map(|at| last_string + 1 + at)
            .unwrap_or(lines.len());
        if close > 0 {
            let last = close - 1;
            if !lines[last].trim_end().ends_with(',') {
                lines[last] = format!("{},", lines[last].trim_end());
            }
        }
        let mut added: Vec<String> = missing
            .iter()
            .map(|(key, value)| format!("        {}: {},", jstr(key), jstr(value)))
            .collect();
        if let Some(last) = added.last_mut() {
            if last.ends_with(',') {
                last.pop();
            }
        }
        for (offset, line) in added.into_iter().enumerate() {
            lines.insert(close + offset, line);
        }
    }
    let body = format!("{}\n", lines.join("\n"));
    write_private_file(place, &body)?;
    Ok(format!(
        "{{\"ok\":true,\"saved\":{}}}",
        values.len()
    ))
}

/// The folder of the queue and the state: the cache of the user, beside
/// the pictures of the editor.
fn jobs_root() -> PathBuf {
    let cache = match env::var("XDG_CACHE_HOME") {
        Ok(dir) if !dir.trim().is_empty() => PathBuf::from(dir),
        _ => PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/".to_string())).join(".cache"),
    };
    cache.join("batik").join("jobs")
}

fn jobs_queue(root: &Path) -> PathBuf {
    root.join("queue")
}

fn queue_order_path(root: &Path) -> PathBuf {
    root.join("queue-order")
}

fn cancel_marker_path(root: &Path, job_id: &str) -> PathBuf {
    root.join(format!("cancel-{}", job_id))
}

fn perform_marker_path(root: &Path, job_id: &str) -> PathBuf {
    root.join(format!("perform-{}", job_id))
}

fn pause_marker_path(root: &Path) -> PathBuf {
    root.join("paused")
}

fn has_current_jobs(root: &Path) -> bool {
    fs::read_dir(root)
        .map(|read| {
            read.flatten().any(|entry| {
                entry
                    .file_name()
                    .to_string_lossy()
                    .starts_with("current-")
            })
        })
        .unwrap_or(false)
}

fn signal_process_group(signal: &str, pid: u32) -> bool {
    let mut sent = false;
    for target in [format!("-{}", pid), pid.to_string()] {
        if Command::new("kill")
            .arg(signal)
            .arg(target)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|status| status.success())
            .unwrap_or(false)
        {
            sent = true;
        }
    }
    sent
}

fn with_paused_flag(text: &str, paused: bool) -> String {
    if let Some(at) = text.find('{') {
        let mut out = String::from(&text[..=at]);
        out.push_str("\"paused\":");
        out.push_str(if paused { "true" } else { "false" });
        out.push(',');
        out.push_str(&text[at + 1..]);
        out
    } else {
        text.to_string()
    }
}

fn valid_job_id(job_id: &str) -> bool {
    !job_id.is_empty()
        && job_id.len() <= 128
        && job_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

fn read_queue_order(root: &Path) -> Vec<String> {
    let Ok(text) = fs::read_to_string(queue_order_path(root)) else {
        return Vec::new();
    };
    text.lines()
        .map(str::trim)
        .filter(|line| valid_job_id(line))
        .map(str::to_string)
        .collect()
}

fn write_queue_order(root: &Path, ids: &[String]) -> Result<(), String> {
    let mut seen: std::collections::HashSet<&str> = std::collections::HashSet::new();
    let kept: Vec<&str> = ids
        .iter()
        .map(String::as_str)
        .filter(|id| valid_job_id(id) && seen.insert(*id))
        .collect();
    let text = if kept.is_empty() {
        String::new()
    } else {
        format!("{}\n", kept.join("\n"))
    };
    write_private_file(&queue_order_path(root), &text)
}

fn append_queue_order(root: &Path, id: &str) -> Result<(), String> {
    let path = queue_order_path(root);
    if !path.exists() {
        return Ok(());
    }
    let mut ids = read_queue_order(root);
    if !ids.iter().any(|existing| existing == id) {
        ids.push(id.to_string());
        write_queue_order(root, &ids)?;
    }
    Ok(())
}

/// A job the user moved ahead of the others comes before the jobs that
/// were not in the order at all. Jobs the runner has already taken are
/// not named there; they stay ahead of the waiting ones.
fn queue_order_cmp(order: &[String], a: &str, b: &str) -> std::cmp::Ordering {
    let a_pos = order.iter().position(|id| id == a);
    let b_pos = order.iter().position(|id| id == b);
    match (a_pos, b_pos) {
        (None, None) => a.cmp(b),
        (None, Some(_)) => std::cmp::Ordering::Less,
        (Some(_), None) => std::cmp::Ordering::Greater,
        (Some(pa), Some(pb)) => pa.cmp(&pb).then_with(|| a.cmp(b)),
    }
}

fn pid_is_alive(pid: u32) -> bool {
    pid > 0 && Path::new("/proc").join(pid.to_string()).exists()
}

/// The runner that holds the queue, when it is still alive. The pid in
/// the lock file is not believed on its own: the process at that pid
/// must really be a queue runner, or a reused pid would keep the queue
/// from ever starting again.
fn runner_lock_held(root: &Path) -> bool {
    let path = root.join("runner.lock");
    let file = match fs::OpenOptions::new().read(true).write(true).open(&path) {
        Ok(f) => f,
        Err(_) => return false,
    };
    // LOCK_EX | LOCK_NB, then LOCK_UN when this probe got it.
    if unsafe { flock(file.as_raw_fd(), 2 | 4) } == 0 {
        unsafe { flock(file.as_raw_fd(), 8) };
        false
    } else {
        std::io::Error::last_os_error().kind() == std::io::ErrorKind::WouldBlock
    }
}

fn runner_pid(root: &Path) -> Option<u32> {
    // A pid alive in the file of a runner that has already let the lock
    // go (it is just leaving) is not a runner any more.
    if !runner_lock_held(root) {
        return None;
    }
    let text = fs::read_to_string(root.join("runner.lock")).ok()?;
    let pid = text.trim().parse::<u32>().ok()?;
    if !pid_is_alive(pid) {
        return None;
    }
    let cmdline = fs::read(Path::new("/proc").join(pid.to_string()).join("cmdline")).ok()?;
    let is_runner = cmdline
        .split(|b| *b == 0)
        .any(|arg| arg == b"queue-runner");
    is_runner.then_some(pid)
}

/// Take the runner out of the session of the window, so that the work goes
/// on when the window is closed (setsid is the tool of the system for it).
fn ensure_runner(root: &Path) -> Result<(), String> {
    if runner_pid(root).is_some() {
        return Ok(());
    }
    // A pause flag left by a runner that is gone is stale; the work
    // should not inherit a pause from a process that no longer exists.
    let _ = fs::remove_file(pause_marker_path(root));
    fs::create_dir_all(jobs_queue(root))
        .map_err(|e| format!("{}: {}", jobs_queue(root).display(), e))?;
    let exe = env::current_exe()
        .map_err(|e| format!("the helper cannot find itself: {}", e))?;
    let log_path = root.join("runner.log");
    let log = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&log_path)
        .map_err(|e| format!("{}: {}", log_path.display(), e))?;
    let errors = log
        .try_clone()
        .map_err(|e| format!("{}: {}", log_path.display(), e))?;
    let started = Command::new("setsid")
        .arg(&exe)
        .arg("queue-runner")
        .stdin(Stdio::null())
        .stdout(Stdio::from(log))
        .stderr(Stdio::from(errors))
        .spawn();
    match started {
        Ok(mut child) => {
            // The runner is no child of the window, it is on its own now.
            let _ = child.try_wait();
            Ok(())
        }
        Err(_) => {
            // A system without setsid: the work is done as well, it only
            // stays in the session of the window.
            Command::new(&exe)
                .arg("queue-runner")
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .map_err(|e| format!("cannot start the background work: {}", e))?;
            Ok(())
        }
    }
}

struct QueueJob {
    id: String,
    kind: String,
    destination: String,
    paths: Vec<String>,
}

fn read_queue_job(dir: &Path) -> Option<QueueJob> {
    let id = dir.file_name()?.to_string_lossy().to_string();
    let kind = fs::read_to_string(dir.join("kind")).ok()?.trim().to_string();
    if !matches!(kind.as_str(), "copy" | "move" | "delete" | "trash") {
        return None;
    }
    let destination = fs::read_to_string(dir.join("destination")).unwrap_or_default();
    let raw = fs::read(dir.join("paths")).ok()?;
    let paths: Vec<String> = raw
        .split(|b| *b == 0)
        .filter(|part| !part.is_empty())
        .map(|part| String::from_utf8_lossy(part).into_owned())
        .collect();
    if paths.is_empty() {
        return None;
    }
    Some(QueueJob {
        id,
        kind,
        destination,
        paths,
    })
}

/// The jobs that wait, oldest first. Their names are the time they were
/// put in, so the order of copying them is the order they were asked for.
fn queued_jobs(root: &Path) -> Vec<QueueJob> {
    let mut jobs = Vec::new();
    if let Ok(read) = fs::read_dir(jobs_queue(root)) {
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') {
                continue;
            }
            if entry.path().is_dir() {
                if let Some(job) = read_queue_job(&entry.path()) {
                    jobs.push(job);
                }
            }
        }
    }
    let order = read_queue_order(root);
    jobs.sort_by(|a, b| queue_order_cmp(&order, &a.id, &b.id));
    jobs
}

struct WaitingJob {
    id: String,
    kind: String,
    count: usize,
}

#[derive(Clone)]
struct FinishedJob {
    id: String,
    kind: String,
    paths: Vec<String>,
    failed_paths: Vec<String>,
    destination: String,
    failed: usize,
    error: String,
}

/// One item of a job that is done, told while the job itself goes on, so
/// that the window shows the item gone or arrived as soon as it happens
/// and not only when the last item of the job is done.
#[derive(Clone)]
struct CompletedItem {
    job_id: String,
    index: usize,
    path: String,
    kind: String,
    destination: String,
}

struct JobStatus {
    pid: u32,
    running: bool,
    job_id: String,
    kind: String,
    destination: String,
    path_count: usize,
    files_done: usize,
    files_total: usize,
    bytes_done: u64,
    bytes_total: u64,
    phase: String,
    current: String,
    queue: Vec<WaitingJob>,
    finished: Vec<FinishedJob>,
    completed: Vec<CompletedItem>,
    active: Vec<ActiveJobStatus>,
}

impl JobStatus {
    fn idle(pid: u32) -> Self {
        JobStatus {
            pid,
            running: false,
            job_id: String::new(),
            kind: String::new(),
            destination: String::new(),
            path_count: 0,
            files_done: 0,
            files_total: 0,
            bytes_done: 0,
            bytes_total: 0,
            phase: String::new(),
            current: String::new(),
            queue: Vec::new(),
            finished: Vec::new(),
            completed: Vec::new(),
            active: Vec::new(),
        }
    }

    fn render(&self) -> String {
        let queue: Vec<String> = self
            .queue
            .iter()
            .map(|job| {
                format!(
                    "{{\"id\":{},\"kind\":{},\"count\":{}}}",
                    jstr(&job.id),
                    jstr(&job.kind),
                    job.count
                )
            })
            .collect();
        let finished: Vec<String> = self
            .finished
            .iter()
            .map(|job| {
                let paths: Vec<String> = job.paths.iter().map(|p| jstr(p)).collect();
                let failed_paths: Vec<String> =
                    job.failed_paths.iter().map(|p| jstr(p)).collect();
                format!(
                    "{{\"id\":{},\"kind\":{},\"paths\":[{}],\"failedPaths\":[{}],\"destination\":{},\"failed\":{},\"error\":{}}}",
                    jstr(&job.id),
                    jstr(&job.kind),
                    paths.join(","),
                    failed_paths.join(","),
                    jstr(&job.destination),
                    job.failed,
                    jstr(&job.error)
                )
            })
            .collect();
        let active: Vec<String> = self
            .active
            .iter()
            .map(|job| {
                format!(
                    "{{\"jobId\":{},\"kind\":{},\"destination\":{},\"pathCount\":{},\"filesDone\":{},\"filesTotal\":{},\"bytesDone\":{},\"bytesTotal\":{},\"phase\":{},\"current\":{}}}",
                    jstr(&job.job_id),
                    jstr(&job.kind),
                    jstr(&job.destination),
                    job.path_count,
                    job.files_done,
                    job.files_total,
                    job.bytes_done,
                    job.bytes_total,
                    jstr(&job.phase),
                    jstr(&job.current)
                )
            })
            .collect();
        let completed: Vec<String> = self
            .completed
            .iter()
            .map(|item| {
                format!(
                    "{{\"jobId\":{},\"index\":{},\"path\":{},\"kind\":{},\"destination\":{}}}",
                    jstr(&item.job_id),
                    item.index,
                    jstr(&item.path),
                    jstr(&item.kind),
                    jstr(&item.destination)
                )
            })
            .collect();
        format!(
            "{{\"pid\":{},\"running\":{},\"jobId\":{},\"kind\":{},\"destination\":{},\"pathCount\":{},\"filesDone\":{},\"filesTotal\":{},\"bytesDone\":{},\"bytesTotal\":{},\"phase\":{},\"current\":{},\"queue\":[{}],\"finished\":[{}],\"completed\":[{}],\"active\":[{}]}}",
            self.pid,
            jbool(self.running),
            jstr(&self.job_id),
            jstr(&self.kind),
            jstr(&self.destination),
            self.path_count,
            self.files_done,
            self.files_total,
            self.bytes_done,
            self.bytes_total,
            jstr(&self.phase),
            jstr(&self.current),
            queue.join(","),
            finished.join(","),
            completed.join(","),
            active.join(",")
        )
    }
}

/// The state is written beside it and moved over the old one, so that a
/// reader never sees half a line.
fn write_job_status(root: &Path, status: &JobStatus) {
    let _ = write_private_file(&root.join("status.json"), &status.render());
}

fn waiting_jobs(root: &Path) -> Vec<WaitingJob> {
    queued_jobs(root)
        .iter()
        .map(|job| WaitingJob {
            id: job.id.clone(),
            kind: job.kind.clone(),
            count: job.paths.len(),
        })
        .collect()
}

fn jget_number(v: &J, key: &str) -> u64 {
    match jget(v, key) {
        Some(J::Num(n)) if n.is_finite() && *n > 0.0 => *n as u64,
        _ => 0,
    }
}

fn jget_text(v: &J, key: &str) -> String {
    match jget(v, key) {
        Some(J::Str(s)) => s.clone(),
        _ => String::new(),
    }
}

fn jget_true(v: &J, key: &str) -> bool {
    matches!(jget(v, key), Some(J::Bool(true)))
}

/// A job is put in the queue and the runner is woken. The paths come as a
/// JSON list through the pipe: a selection of thousands of files does not
/// fit in a command line, and a name may hold every byte.
fn cmd_queue_add(kind: &str, destination: &str, paths: &[String]) -> Result<String, String> {
    if !matches!(kind, "copy" | "move" | "delete" | "trash") {
        return Err(format!("unknown kind of work: {}", kind));
    }
    if paths.is_empty() {
        return Err("nothing to work on".into());
    }
    if (kind == "copy" || kind == "move") && destination.is_empty() {
        return Err("the place to work on is missing".into());
    }
    // The same safety the transfer-check gives the window: two
    // sources becoming one target would overwrite each other.
    if kind == "copy" || kind == "move" {
        let mut seen: std::collections::HashSet<String> = std::collections::HashSet::new();
        for path in paths {
            let (_, target) = transfer_target(path, destination)?;
            if !seen.insert(target.to_string_lossy().to_string()) {
                return Err(format!(
                    "two of the files would become {}",
                    target.display()
                ));
            }
        }
    }
    let root = jobs_root();
    let queue = jobs_queue(&root);
    fs::create_dir_all(&queue).map_err(|e| format!("{}: {}", queue.display(), e))?;
    let id = format!(
        "{:020}-{}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos(),
        std::process::id()
    );
    // The job is written out of the way first, so that the runner never
    // reads half of it.
    let temp = queue.join(format!(".new-{}", id));
    let place = queue.join(&id);
    fs::create_dir_all(&temp).map_err(|e| format!("{}: {}", temp.display(), e))?;
    let _ = fs::set_permissions(&temp, fs::Permissions::from_mode(0o700));
    let write_job_file = |name: &str, bytes: &[u8]| -> Result<(), String> {
        let path = temp.join(name);
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&path)
            .map_err(|e| format!("{}: {}", path.display(), e))?;
        file.write_all(bytes)
            .map_err(|e| format!("{}: {}", path.display(), e))
    };
    write_job_file("kind", format!("{}\n", kind).as_bytes())?;
    write_job_file("destination", destination.as_bytes())?;
    let mut list = Vec::new();
    for path in paths {
        list.extend_from_slice(path.as_bytes());
        list.push(0);
    }
    write_job_file("paths", &list)?;
    fs::rename(&temp, &place).map_err(|e| format!("{}: {}", place.display(), e))?;
    let _ = append_queue_order(&root, &id);
    ensure_runner(&root)?;
    let count = queued_jobs(&root).len();
    Ok(format!(
        "{{\"ok\":true,\"id\":{},\"queued\":{}}}",
        jstr(&id),
        count
    ))
}

/// Keep the queue alive when the window opens, without undoing a pause
/// that the user asked for. A pause flag with no runner behind it is stale.
fn cmd_queue_ensure() -> Result<String, String> {
    let root = jobs_root();
    let marker = pause_marker_path(&root);
    if marker.is_file() {
        if runner_pid(&root).is_some() {
            return Ok("{\"ok\":true,\"paused\":true}".into());
        }
        let _ = fs::remove_file(&marker);
    }
    if !queued_jobs(&root).is_empty() || has_current_jobs(&root) {
        ensure_runner(&root)?;
    }
    Ok("{\"ok\":true,\"paused\":false}".into())
}

/// Pause the runner and all of the work in its session. The marker is
/// written first so that status reports the pause even while a process is
/// still on its way into the stopped state.
fn cmd_queue_pause() -> Result<String, String> {
    let root = jobs_root();
    let Some(pid) = runner_pid(&root) else {
        return Ok("{\"ok\":true,\"paused\":false}".into());
    };
    write_private_file(&pause_marker_path(&root), &format!("{}\n", pid))?;
    if !signal_process_group("-STOP", pid) {
        let _ = fs::remove_file(pause_marker_path(&root));
        return Err("could not pause the background work".into());
    }
    Ok("{\"ok\":true,\"paused\":true}".into())
}

/// Continue a paused runner, or start one for work left waiting by a
/// window that closed before it began.
fn cmd_queue_resume() -> Result<String, String> {
    let root = jobs_root();
    let _ = fs::remove_file(pause_marker_path(&root));
    if let Some(pid) = runner_pid(&root) {
        signal_process_group("-CONT", pid);
    }
    if !queued_jobs(&root).is_empty() || has_current_jobs(&root) {
        ensure_runner(&root)?;
    }
    Ok("{\"ok\":true,\"paused\":false}".into())
}

/// Cancel one job that is still waiting. The marker is seen by the runner
/// before it begins the job; the queue folder is removed at once so that
/// a runner that has not looked yet will not take it either.
fn cmd_queue_cancel_job(job_id: &str) -> Result<String, String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let root = jobs_root();
    write_private_file(&cancel_marker_path(&root, job_id), "")?;
    let _ = fs::remove_file(perform_marker_path(&root, job_id));
    let queued = jobs_queue(&root).join(job_id);
    if queued.is_dir() {
        let _ = fs::remove_dir_all(&queued);
    }
    Ok("{\"ok\":true}".into())
}

/// Ask the runner to take a waiting job up beside the work in hand,
/// even when both touch the same drive. The marker is read by the
/// runner, which still keeps files that would collide apart.
fn cmd_queue_perform(job_id: &str) -> Result<String, String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let root = jobs_root();
    let waiting = jobs_queue(&root).join(job_id).is_dir();
    let active = root.join(format!("current-{}", job_id)).is_dir();
    if !waiting && !active {
        return Err("the operation is not waiting".into());
    }
    write_private_file(&perform_marker_path(&root, job_id), "")?;
    ensure_runner(&root)?;
    Ok("{\"ok\":true}".into())
}

/// Put the waiting jobs in the order the user dragged them to. Only the
/// waiting jobs are named; jobs already in hand keep their place first.
fn cmd_queue_reorder(ids: &[String]) -> Result<String, String> {
    if ids.is_empty() {
        return Err("queue-reorder requires job ids".into());
    }
    for id in ids {
        if !valid_job_id(id) {
            return Err(format!("invalid job id: {}", id));
        }
    }
    let root = jobs_root();
    write_queue_order(&root, ids)?;
    Ok("{\"ok\":true}".into())
}

/// What the window reads: the state of the runner, or an empty state when
/// no work has begun yet. A state that claims to run while its runner is
/// gone is not believed.
fn cmd_queue_status() -> Result<String, String> {
    let root = jobs_root();
    let paused = runner_pid(&root).is_some() && pause_marker_path(&root).is_file();
    if let Ok(text) = fs::read_to_string(root.join("status.json")) {
        if let Some(v) = json_parse(&text) {
            if !jget_true(&v, "running") || runner_pid(&root).is_some() {
                return Ok(with_paused_flag(&text, paused));
            }
        }
    }
    let mut status = JobStatus::idle(0);
    status.queue = waiting_jobs(&root);
    Ok(with_paused_flag(&status.render(), false))
}

/// Take back the completed changes of one finished job. The hidden copies
/// stand beside the files they belong to; both are moved back here.
fn cmd_queue_undo(job_id: &str) -> Result<String, String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let root = jobs_root();
    if root.join(format!("current-{}", job_id)).is_dir() {
        return Err("the operation is still running".into());
    }
    undo_job(&root, job_id)?;
    Ok("{\"ok\":true}".into())
}

/// Keep the result of a job and let go of the hidden copies that made the
/// undo possible.
fn cmd_queue_finish(job_id: &str) -> Result<String, String> {
    if !valid_job_id(job_id) {
        return Err("invalid job id".into());
    }
    let root = jobs_root();
    if root.join(format!("current-{}", job_id)).is_dir() {
        return Err("the operation is still running".into());
    }
    finish_job_undo(&root, job_id)?;
    Ok("{\"ok\":true}".into())
}

/// Stop the whole work: the runner and the files it is working on are one
/// session of their own, so the signal reaches them all.
fn process_group_alive(pgid: u32) -> bool {
    let Ok(entries) = fs::read_dir("/proc") else {
        return false;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if !name.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let Ok(stat) = fs::read_to_string(entry.path().join("stat")) else {
            continue;
        };
        let Some(close) = stat.rfind(')') else { continue };
        let rest = &stat[close + 1..];
        let mut fields = rest.split_whitespace();
        let _state = fields.next();
        let _ppid = fields.next();
        if fields
            .next()
            .and_then(|value| value.parse::<u32>().ok())
            == Some(pgid)
        {
            return true;
        }
    }
    false
}

fn cmd_queue_cancel() -> Result<String, String> {
    let root = jobs_root();
    fn wait_dead(root: &Path, pgid: Option<u32>, ticks: u32) -> bool {
        let gone = |root: &Path| {
            runner_pid(root).is_none()
                && pgid.map(|id| !process_group_alive(id)).unwrap_or(true)
        };
        for _ in 0..ticks {
            if gone(root) {
                return true;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        gone(root)
    }
    let _ = fs::remove_file(pause_marker_path(&root));
    if let Some(pid) = runner_pid(&root) {
        signal_process_group("-TERM", pid);
        // A stopped runner does not act on TERM until it is continued.
        signal_process_group("-CONT", pid);
        if !wait_dead(&root, Some(pid), 20) {
            // A runner stuck in uninterruptible work gets no second
            // chance: KILL cannot be caught, and deleting its job
            // folders underneath it would corrupt the files it writes.
            signal_process_group("-KILL", pid);
            if !wait_dead(&root, Some(pid), 20) {
                return Err(
                    "the background work is still running and could not be stopped, nothing was cleared"
                        .into(),
                );
            }
        }
    }
    if let Ok(read) = fs::read_dir(jobs_queue(&root)) {
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') || entry.path().is_dir() {
                let _ = fs::remove_dir_all(entry.path());
            }
        }
    }
    if let Ok(read) = fs::read_dir(&root) {
        let current: Vec<_> = read.flatten().collect();
        // The files of a job that was running are put back before its
        // records disappear, so that stopping a move or a delete does not
        // leave the source under a hidden name.
        for entry in &current {
            let name = entry.file_name().to_string_lossy().to_string();
            if let Some(id) = name.strip_prefix("current-") {
                let _ = undo_job(&root, id);
            }
        }
        for entry in current {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with("current-") {
                let _ = fs::remove_dir_all(entry.path());
            } else if name.starts_with("cancel-") || name.starts_with("perform-") {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
    if let Ok(read) = fs::read_dir(&root) {
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with("cancel-") || name.starts_with("perform-") {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
    let _ = fs::remove_file(queue_order_path(&root));
    // The lock file itself stays: it is never unlinked, so a runner that
    // starts right after this cannot end up locking a second file beside
    // a still-live holder of the old one.
    let status = JobStatus::idle(0);
    write_job_status(&root, &status);
    Ok("{\"ok\":true}".into())
}

/// The most files that may be worked on at the same time. A single drive
/// cannot use more than one stream well, so the number of streams is in
/// practice the number of drives the work touches.
const MAX_PARALLEL_UNITS: usize = 4;

/// One job that is being worked on, as the state tells it: the counts of
/// the whole job and the place of the files of it that are in hand.
#[derive(Clone)]
struct ActiveJobStatus {
    job_id: String,
    kind: String,
    destination: String,
    path_count: usize,
    files_done: usize,
    files_total: usize,
    bytes_done: u64,
    bytes_total: u64,
    phase: String,
    current: String,
}

/// The place of one file that is being worked on.
#[derive(Clone)]
struct UnitProgress {
    bytes_done: u64,
    bytes_total: u64,
    phase: String,
    current: String,
}

/// A job the runner has taken from the queue, with the state of its files.
struct RunningJob {
    job: QueueJob,
    done: usize,
    failed: usize,
    failed_paths: Vec<String>,
    last_error: String,
    started: Vec<bool>,
    forced: bool,
    units: std::collections::HashMap<usize, UnitProgress>,
}

/// What a worker thread says about the file it works on.
enum UnitEvent {
    Progress {
        job_id: String,
        index: usize,
        bytes_done: u64,
        bytes_total: u64,
        phase: String,
        current: String,
    },
    Done {
        job_id: String,
        index: usize,
        ok: bool,
        error: String,
    },
}

/// The device a path lives on, taken from the closest part of the path
/// that exists (the destination of a copy usually does not exist yet).
fn device_key(path: &str) -> Option<u64> {
    let mut place = Path::new(path);
    loop {
        if let Ok(meta) = fs::metadata(place) {
            return Some(meta.dev());
        }
        match place.parent() {
            Some(parent) => place = parent,
            None => return None,
        }
    }
}

/// The devices a piece of work touches: where the file comes from and,
/// for a copy or a move, where it goes. A delete or a move to the trash
/// touches only the device of the file itself.
fn unit_devices(kind: &str, destination: &str, path: &str) -> Vec<u64> {
    let mut devices = Vec::new();
    if let Some(dev) = device_key(path) {
        devices.push(dev);
    }
    if kind == "copy" || kind == "move" {
        if let Some(dev) = device_key(destination) {
            if !devices.contains(&dev) {
                devices.push(dev);
            }
        }
    }
    devices
}

/// Do two pieces of work touch a device in common? Work on the same
/// drive is done one file after the other; work on different drives
/// goes ahead at the same time.
fn devices_conflict(a: &[u64], b: &[u64]) -> bool {
    a.iter().any(|dev| b.contains(dev))
}

/// Is `child` the same place as `parent` or inside it?
fn path_within(child: &str, parent: &str) -> bool {
    let child_path = Path::new(child);
    let parent_path = Path::new(parent);
    child_path == parent_path || child_path.starts_with(parent_path)
}

/// Do two places overlap, so that work on one can change what the other
/// sees? A folder and a file inside it are such a pair.
fn paths_overlap(a: &str, b: &str) -> bool {
    path_within(a, b) || path_within(b, a)
}

/// Where a copy or a move puts a file: the destination folder and the
/// name of the file.
fn unit_target(kind: &str, destination: &str, path: &str) -> Option<String> {
    if kind != "copy" && kind != "move" {
        return None;
    }
    let name = Path::new(path).file_name()?;
    Some(
        Path::new(destination)
            .join(name)
            .to_string_lossy()
            .into_owned(),
    )
}

/// One file that is being worked on, kept so that the next file can be
/// kept away from the same drive and the same places.
struct UnitWork {
    path: String,
    target: Option<String>,
    devices: Vec<u64>,
}

/// Can a file join the work that is going on? It must touch no drive
/// that a running file touches, and neither its own place nor the place
/// it goes to may overlap a running file's.
fn unit_can_run(
    kind: &str,
    destination: &str,
    path: &str,
    active: &std::collections::HashMap<(String, usize), UnitWork>,
    force: bool,
) -> bool {
    let devices = unit_devices(kind, destination, path);
    let target = unit_target(kind, destination, path);
    for work in active.values() {
        if !force && devices_conflict(&devices, &work.devices) {
            return false;
        }
        if paths_overlap(path, &work.path) {
            return false;
        }
        // Nor may one file read from inside the tree another is still
        // writing to (or write into the tree another is still reading).
        if let Some(other) = &work.target {
            if paths_overlap(path, other) {
                return false;
            }
        }
        if let Some(mine) = &target {
            if paths_overlap(mine, &work.path) {
                return false;
            }
        }
        if let (Some(mine), Some(other)) = (&target, &work.target) {
            if paths_overlap(mine, other) {
                return false;
            }
        }
    }
    true
}

/// Work one file in a worker thread and say what happens through the
/// channel. Every file is its own command of the helper, so that the
/// reports of the work and the words of a failure are the ones the file
/// manager already knows.
fn spawn_unit(
    exe: &Path,
    root: &Path,
    job_id: &str,
    kind: &str,
    destination: &str,
    index: usize,
    path: &str,
    sender: &mpsc::Sender<UnitEvent>,
) {
    let exe = exe.to_path_buf();
    let manifest = undo_manifest_path(root, job_id, index);
    let job_id = job_id.to_string();
    let kind = kind.to_string();
    let destination = destination.to_string();
    let path = path.to_string();
    let sender = sender.clone();
    thread::spawn(move || {
        let mut command = Command::new(&exe);
        command.arg(&kind).arg(&path);
        if kind == "copy" || kind == "move" {
            command.arg(&destination).arg("--overwrite");
            command.arg("--undo").arg(&manifest);
        } else if kind == "delete" {
            command.arg("--undo").arg(&manifest);
        }
        command
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let mut child = match command.spawn() {
            Ok(child) => child,
            Err(e) => {
                let _ = sender.send(UnitEvent::Done {
                    job_id,
                    index,
                    ok: false,
                    error: format!("cannot start the work: {}", e),
                });
                return;
            }
        };
        let mut answer: Option<String> = None;
        if let Some(stdout) = child.stdout.take() {
            let reader = BufReader::new(stdout);
            for line in reader.lines().map_while(Result::ok) {
                if let Some(rest) = line.strip_prefix("PROGRESS ") {
                    if let Some(v) = json_parse(rest) {
                        let phase = jget_text(&v, "phase");
                        let current = jget_text(&v, "current");
                        let _ = sender.send(UnitEvent::Progress {
                            job_id: job_id.clone(),
                            index,
                            bytes_done: jget_number(&v, "done"),
                            bytes_total: jget_number(&v, "total"),
                            phase: if phase.is_empty() {
                                if kind == "copy" || kind == "move" {
                                    "copy".into()
                                } else {
                                    "remove".into()
                                }
                            } else {
                                phase
                            },
                            current: if current.is_empty() {
                                path.clone()
                            } else {
                                current
                            },
                        });
                    }
                } else if line.trim_start().starts_with('{') {
                    answer = Some(line);
                }
            }
        }
        let _ = child.wait();
        let parsed = answer.as_deref().and_then(json_parse);
        let ok = parsed.as_ref().map(|v| jget_true(v, "ok")).unwrap_or(false);
        let error = if ok {
            String::new()
        } else {
            parsed
                .as_ref()
                .and_then(|v| jget(v, "error"))
                .and_then(|v| match v {
                    J::Str(s) => Some(s.clone()),
                    _ => None,
                })
                .unwrap_or_else(|| "the work failed".into())
        };
        let _ = sender.send(UnitEvent::Done {
            job_id,
            index,
            ok,
            error,
        });
    });
}

/// The state that describes the jobs in hand: the first of them in the
/// fields of the whole state (which older readers show), and every one
/// of them in `active`, with the counts of the whole work added up.
fn build_status(
    root: &Path,
    me: u32,
    pending: &[RunningJob],
    finished: &[FinishedJob],
    completed: &[CompletedItem],
) -> JobStatus {
    let mut active: Vec<ActiveJobStatus> = Vec::new();
    for running in pending {
        let mut bytes_done = 0u64;
        let mut bytes_total = 0u64;
        let mut phase = if running.job.kind == "copy" || running.job.kind == "move" {
            "copy".to_string()
        } else {
            "remove".to_string()
        };
        let mut current = running.job.paths.first().cloned().unwrap_or_default();
        // The file in hand is the one with the smallest number.
        let mut indices: Vec<usize> = running.units.keys().copied().collect();
        indices.sort_unstable();
        for index in &indices {
            if let Some(unit) = running.units.get(index) {
                bytes_done = bytes_done.saturating_add(unit.bytes_done);
                bytes_total = bytes_total.saturating_add(unit.bytes_total);
            }
        }
        if let Some(first) = indices.first().and_then(|i| running.units.get(i)) {
            phase = first.phase.clone();
            current = first.current.clone();
        }
        active.push(ActiveJobStatus {
            job_id: running.job.id.clone(),
            kind: running.job.kind.clone(),
            destination: running.job.destination.clone(),
            path_count: running.job.paths.len(),
            files_done: running.done,
            files_total: running.job.paths.len(),
            bytes_done,
            bytes_total,
            phase,
            current,
        });
    }

    // The work that waits: jobs not taken yet, and taken jobs whose
    // first file has not begun (they wait behind the ones in hand).
    let mut waiting: Vec<WaitingJob> = queued_jobs(root)
        .iter()
        .map(|job| WaitingJob {
            id: job.id.clone(),
            kind: job.kind.clone(),
            count: job.paths.len(),
        })
        .collect();
    for running in pending {
        // A forced job is one the user asked to run beside the others. Once
        // the runner has taken it, it belongs to the active work even while
        // its first file waits for a path or slot to become free.
        if !running.forced && running.done == 0 && running.units.is_empty() {
            waiting.push(WaitingJob {
                id: running.job.id.clone(),
                kind: running.job.kind.clone(),
                count: running.job.paths.len(),
            });
        }
    }
    let order = read_queue_order(root);
    waiting.sort_by(|a, b| queue_order_cmp(&order, &a.id, &b.id));

    let mut status = JobStatus::idle(me);
    status.finished = finished.to_vec();
    status.completed = completed.to_vec();
    status.queue = waiting;
    if let Some(first) = active.first() {
        status.running = true;
        status.job_id = first.job_id.clone();
        status.kind = first.kind.clone();
        status.destination = first.destination.clone();
        status.path_count = active.iter().map(|job| job.path_count).sum();
        status.files_done = active.iter().map(|job| job.files_done).sum();
        status.files_total = active.iter().map(|job| job.files_total).sum();
        status.bytes_done = active.iter().map(|job| job.bytes_done).sum();
        status.bytes_total = active.iter().map(|job| job.bytes_total).sum();
        status.phase = first.phase.clone();
        status.current = first.current.clone();
    }
    status.active = active;
    status
}

/// Work through the queue. Files on different drives are worked on at
/// the same time (see `unit_can_run`); files on one drive go one after
/// the other, as they did when there was only one stream of work.
fn cmd_queue_runner() -> Result<String, String> {
    let root = jobs_root();
    let queue = jobs_queue(&root);
    fs::create_dir_all(&queue).map_err(|e| format!("{}: {}", queue.display(), e))?;

    // One runner per queue: an flock on the lock file, held for the
    // runner's whole life — the same lock the one instance uses. The
    // pid inside is only a sign for `runner_pid`; the lock itself is
    // what keeps a second runner out, and it is released by the
    // kernel when this process dies, however it dies. The file is
    // never unlinked, so nobody can slip between unlink and create.
    let lock_path = root.join("runner.lock");
    let mut lock_file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .mode(0o600)
        .open(&lock_path)
        .map_err(|e| format!("{}: {}", lock_path.display(), e))?;
    // LOCK_EX | LOCK_NB
    if unsafe { flock(lock_file.as_raw_fd(), 2 | 4) } != 0 {
        return Ok("{\"ok\":true,\"running\":true}".into());
    }
    let _ = lock_file.set_len(0);
    {
        use std::io::Seek;
        let _ = lock_file.seek(std::io::SeekFrom::Start(0));
    }
    let _ = write!(lock_file, "{}", std::process::id());
    let _ = lock_file.flush();
    let me = std::process::id();

    // A job that a runner was working on when it died is put back in the
    // line: the files that were already done are skipped or replaced by
    // the work itself.
    if let Ok(read) = fs::read_dir(&root) {
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if let Some(id) = name.strip_prefix("current-") {
                let target = queue.join(id);
                if !entry_exists(&target) {
                    let _ = fs::rename(entry.path(), &target);
                } else {
                    let _ = fs::remove_dir_all(entry.path());
                }
            }
        }
    }

    let exe = env::current_exe().map_err(|e| format!("the helper cannot find itself: {}", e))?;
    let mut finished: Vec<FinishedJob> = Vec::new();
    // The items that are done while their jobs go on. Kept to the newest
    // few hundred, which is far more than a window needs to catch up on.
    let mut completed: Vec<CompletedItem> = Vec::new();
    let mut pending: Vec<RunningJob> = Vec::new();
    let mut active: std::collections::HashMap<(String, usize), UnitWork> =
        std::collections::HashMap::new();
    let (sender, receiver) = mpsc::channel::<UnitEvent>();

    loop {
        // Take the jobs that can begin. While nothing is running the
        // oldest job begins; while work is going on, a job whose files
        // touch only other drives begins beside it, behind it in the
        // queue or not.
        for job in queued_jobs(&root) {
            let forced = perform_marker_path(&root, &job.id).is_file();
            let can_begin = active.is_empty()
                || forced
                || job
                    .paths
                    .iter()
                    .any(|path| unit_can_run(&job.kind, &job.destination, path, &active, false));
            if !can_begin {
                continue;
            }
            let from = queue.join(&job.id);
            let current = root.join(format!("current-{}", job.id));
            if fs::rename(&from, &current).is_err() {
                // Another runner took it between the reading and the taking.
                continue;
            }
            let count = job.paths.len();
            pending.push(RunningJob {
                job,
                done: 0,
                failed: 0,
                failed_paths: Vec::new(),
                last_error: String::new(),
                started: vec![false; count],
                forced,
                units: std::collections::HashMap::new(),
            });
        }
        // A job cancelled while it was still waiting is dropped before
        // any of its files begin. A job that has already begun keeps its
        // work; the marker is only a wish for the ones not started yet.
        pending.retain(|running| {
            let marker = cancel_marker_path(&root, &running.job.id);
            if !marker.exists() {
                return true;
            }
            let untouched = running.done == 0
                && running.units.is_empty()
                && running.started.iter().all(|started| !*started);
            let _ = fs::remove_file(&marker);
            if untouched {
                let _ = fs::remove_dir_all(root.join(format!("current-{}", running.job.id)));
                let _ = fs::remove_file(perform_marker_path(&root, &running.job.id));
                return false;
            }
            true
        });
        let pending_ids: std::collections::HashSet<String> =
            pending.iter().map(|running| running.job.id.clone()).collect();
        if let Ok(read) = fs::read_dir(&root) {
            for entry in read.flatten() {
                let name = entry.file_name().to_string_lossy().to_string();
                if let Some(id) = name.strip_prefix("cancel-") {
                    if !pending_ids.contains(id) && !queue.join(id).exists() {
                        let _ = fs::remove_file(entry.path());
                    }
                } else if let Some(id) = name.strip_prefix("perform-") {
                    if !pending_ids.contains(id) && !queue.join(id).exists() {
                        let _ = fs::remove_file(entry.path());
                    }
                }
            }
        }
        let order = read_queue_order(&root);
        pending.sort_by(|a, b| queue_order_cmp(&order, &a.job.id, &b.job.id));

        // Begin the files that can run beside the ones already running,
        // the oldest job and the oldest file first.
        for running in pending.iter_mut() {
            if active.len() >= MAX_PARALLEL_UNITS {
                break;
            }
            if perform_marker_path(&root, &running.job.id).is_file() {
                running.forced = true;
            }
            for index in 0..running.job.paths.len() {
                if active.len() >= MAX_PARALLEL_UNITS {
                    break;
                }
                if running.started[index] {
                    continue;
                }
                if running.started.iter().all(|started| !*started)
                    && cancel_marker_path(&root, &running.job.id).exists()
                {
                    break;
                }
                let path = running.job.paths[index].clone();
                if !unit_can_run(
                    &running.job.kind,
                    &running.job.destination,
                    &path,
                    &active,
                    running.forced,
                ) {
                    continue;
                }
                let devices = unit_devices(&running.job.kind, &running.job.destination, &path);
                let target = unit_target(&running.job.kind, &running.job.destination, &path);
                running.started[index] = true;
                spawn_unit(
                    &exe,
                    &root,
                    &running.job.id.clone(),
                    &running.job.kind.clone(),
                    &running.job.destination.clone(),
                    index,
                    &path,
                    &sender,
                );
                active.insert(
                    (running.job.id.clone(), index),
                    UnitWork {
                        path,
                        target,
                        devices,
                    },
                );
            }
        }

        write_job_status(
            &root,
            &build_status(&root, me, &pending, &finished, &completed),
        );

        if pending.is_empty() && active.is_empty() {
            // The runner leaves through here, so the check is made
            // twice: a job that arrived after the first look must not
            // be stranded behind a lock that is about to be dropped.
            // The flock is held until this function returns, so a
            // queue-add either sees this runner (and the runner sees
            // the job on its re-check) or starts a new one after.
            let mut empty = queued_jobs(&root).is_empty();
            if empty {
                std::thread::sleep(std::time::Duration::from_millis(25));
                empty = queued_jobs(&root).is_empty();
            }
            if empty {
                let mut status = JobStatus::idle(me);
                status.finished = finished.clone();
                status.completed = completed.clone();
                write_job_status(&root, &status);
                let _ = fs::remove_file(queue_order_path(&root));
                return Ok("{\"ok\":true,\"done\":true}".into());
            }
            // A job arrived between the taking and this look; the loop
            // takes it now.
            continue;
        }

        match receiver.recv_timeout(std::time::Duration::from_millis(100)) {
            Ok(UnitEvent::Progress {
                job_id,
                index,
                bytes_done,
                bytes_total,
                phase,
                current,
            }) => {
                if let Some(running) = pending.iter_mut().find(|job| job.job.id == job_id) {
                    running.units.insert(
                        index,
                        UnitProgress {
                            bytes_done,
                            bytes_total,
                            phase,
                            current,
                        },
                    );
                }
            }
            Ok(UnitEvent::Done {
                job_id,
                index,
                ok,
                error,
            }) => {
                active.remove(&(job_id.clone(), index));
                if let Some(running) = pending.iter_mut().find(|job| job.job.id == job_id) {
                    running.units.remove(&index);
                    running.done += 1;
                    if ok {
                        if let Some(path) = running.job.paths.get(index) {
                            completed.push(CompletedItem {
                                job_id: running.job.id.clone(),
                                index,
                                path: path.clone(),
                                kind: running.job.kind.clone(),
                                destination: running.job.destination.clone(),
                            });
                            if completed.len() > 200 {
                                let drop = completed.len() - 200;
                                completed.drain(0..drop);
                            }
                        }
                    }
                    if !ok {
                        running.failed += 1;
                        if let Some(p) = running.job.paths.get(index) {
                            running.failed_paths.push(p.clone());
                        }
                        if !error.is_empty() {
                            running.last_error = error;
                        }
                    }
                }
            }
            Err(_) => {}
        }

        // A job whose files are all done leaves the work in hand and goes
        // into the history the window reads.
        let mut remaining: Vec<RunningJob> = Vec::new();
        for running in pending {
            let has_active = active.keys().any(|(job_id, _)| job_id == &running.job.id);
            if running.done >= running.job.paths.len() && !has_active {
                finished.push(FinishedJob {
                    id: running.job.id.clone(),
                    kind: running.job.kind.clone(),
                    paths: running.job.paths.clone(),
                    failed_paths: running.failed_paths.clone(),
                    destination: running.job.destination.clone(),
                    failed: running.failed,
                    error: running.last_error.clone(),
                });
                if finished.len() > 20 {
                    finished.remove(0);
                }
                let _ = fs::remove_dir_all(root.join(format!("current-{}", running.job.id)));
                let _ = fs::remove_file(cancel_marker_path(&root, &running.job.id));
                let _ = fs::remove_file(perform_marker_path(&root, &running.job.id));
            } else {
                remaining.push(running);
            }
        }
        pending = remaining;
    }
}


/// Run one helper command again as the administrator: `sudo-run list /root`.
/// The first line of the pipe is the sudo password (empty when the sudo
/// timestamp is still valid or no password is needed); the rest of the
/// pipe is the command's own input, handed through sudo untouched. The
/// answer is the command's own JSON line, except that a refused password
/// is told apart with "sudoAuth":true so the caller can ask again.
fn cmd_sudo_run(args: &[String]) -> Result<String, String> {
    if args.is_empty() {
        return Err("sudo-run requires the command to run".into());
    }
    // The pipe is read whole: the editor can hold 64 MiB of text, so a
    // smaller cap here would silently cut the tail off a big file saved
    // as the administrator. What is bigger than the cap is refused
    // instead of being cut.
    const INPUT_LIMIT: u64 = 80 * 1024 * 1024;
    let mut text = String::new();
    std::io::stdin()
        .take(INPUT_LIMIT + 1)
        .read_to_string(&mut text)
        .map_err(|e| format!("sudo-run: could not read the input: {}", e))?;
    if text.len() as u64 > INPUT_LIMIT {
        return Err("sudo-run: the input is too large".into());
    }
    let (password, rest) = match text.find('\n') {
        Some(i) => (
            text[..i].trim_end_matches('\r').to_string(),
            text[i + 1..].to_string(),
        ),
        None => (text.clone(), String::new()),
    };
    let exe = env::current_exe().map_err(|e| format!("sudo-run: {}", e))?;
    // A sudo that asks for no password right now (its timestamp is still
    // valid, or the user needs none) is not fed one.
    let cached = Command::new("sudo")
        .args(["-n", "-p", "", "true"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    let mut cmd = Command::new("sudo");
    if cached {
        cmd.arg("-n");
    } else {
        cmd.arg("-S");
    }
    cmd.arg("-p")
        .arg("")
        .arg("--")
        .arg(&exe)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let mut child = cmd.spawn().map_err(|e| format!("sudo: {}", e))?;
    {
        let mut pipe = child.stdin.take().expect("sudo stdin");
        if !cached {
            let _ = writeln!(pipe, "{}", password);
        }
        let _ = pipe.write_all(rest.as_bytes());
        let _ = pipe.flush();
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("sudo: {}", e))?;
    let stdout = String::from_utf8_lossy(&out.stdout);
    // The command answers with one JSON line; take the last JSON line
    // standing in case sudo or the command said anything around it.
    if let Some(line) = stdout
        .lines()
        .rev()
        .find(|l| l.trim_start().starts_with('{'))
        .or_else(|| stdout.lines().rev().find(|l| !l.trim().is_empty()))
    {
        return Ok(line.to_string());
    }
    let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
    let low = err.to_lowercase();
    // Only a refusal that says it was the password counts as a wrong
    // password: with an empty password field the timestamp may simply
    // be valid, and a failure of the command itself must be shown as
    // itself, not hidden behind another password question.
    // "a password is required" counts either way: the timestamp can
    // lapse between the cache probe and the command, and then the
    // caller must be asked again instead of seeing a raw sudo error.
    if low.contains("a password is required")
        || (!cached
            && (low.contains("incorrect password")
                || low.contains("sorry, try again")
                || low.contains("no password was provided")))
    {
        return Ok(
            "{\"ok\":false,\"error\":\"sudo authentication failed\",\"sudoAuth\":true}".into(),
        );
    }
    Err(format!("sudo: {}", err))
}

// --------------------------------------------------------------------- main

fn main() {
    // Arguments that are not valid UTF-8 (a file name can be any bytes)
    // must not stop the helper before it says anything.
    let args: Vec<String> = env::args_os()
        .map(|arg| arg.to_string_lossy().into_owned())
        .collect();
    if args.len() < 2 {
        say("{\"ok\":false,\"error\":\"no command given\"}");
        std::process::exit(2);
    }
    let cmd = args[1].as_str();
    let rest = &args[2..];

    let result: Result<String, String> = match cmd {
        "list" => {
            if rest.is_empty() {
                Err("list requires a directory".into())
            } else {
                cmd_list(&rest[0])
            }
        }
        "complete" => {
            if rest.len() < 2 {
                Err("complete requires <text> <cwd> [limit]".into())
            } else {
                let limit = rest.get(2).and_then(|s| s.parse::<usize>().ok()).unwrap_or(12);
                cmd_complete_path(&rest[0], &rest[1], limit)
            }
        }
        "ffmpeg-status" => Ok(ffmpeg::status_json()),
        "ffmpeg-download" => {
            if rest.is_empty() {
                Err("ffmpeg-download requires a destination".into())
            } else {
                ffmpeg::download(&rest[0])
            }
        }
        "ffmpeg-install" => {
            if rest.is_empty() {
                Err("ffmpeg-install requires the downloaded file".into())
            } else {
                ffmpeg::install(&rest[0])
            }
        }
        "list-recursive" => {
            if rest.is_empty() {
                Err("list-recursive requires a directory".into())
            } else {
                let limit = rest.get(1).and_then(|s| s.parse::<usize>().ok()).unwrap_or(5000);
                cmd_list_recursive(&rest[0], limit)
            }
        }
        "search" => {
            if rest.len() < 2 {
                Err("search requires a directory and a text".into())
            } else {
                let limit = rest.get(2).and_then(|s| s.parse::<usize>().ok()).unwrap_or(5000);
                // Older callers pass no kinds, and then both are wanted.
                let want_folders = rest.get(3).map(|s| s != "0").unwrap_or(true);
                let want_files = rest.get(4).map(|s| s != "0").unwrap_or(true);
                cmd_search(&rest[0], &rest[1], limit, want_folders, want_files)
            }
        }
        "stat" => {
            if rest.is_empty() {
                Err("stat requires a path".into())
            } else {
                cmd_stat(&rest[0])
            }
        }
        "usage" => cmd_usage(&rest),
        "disk" => {
            if rest.is_empty() {
                Err("disk requires a path".into())
            } else {
                cmd_disk(&rest[0])
            }
        }
        "mkdir" => {
            if rest.is_empty() {
                Err("mkdir requires a path".into())
            } else {
                cmd_mkdir(&rest[0])
            }
        }
        "newfile" => {
            if rest.is_empty() {
                Err("newfile requires a path".into())
            } else {
                cmd_newfile(&rest[0])
            }
        }
        "rename" => {
            if rest.len() < 2 {
                Err("rename requires <src> <dst>".into())
            } else {
                cmd_rename(&rest[0], &rest[1])
            }
        }
        "transfer-check" => {
            // The names may come through the pipe: a list of thousands of
            // files does not fit in a command line.
            if rest.is_empty() {
                Err("transfer-check requires <dst> <src>...".into())
            } else {
                let sources = if rest.len() > 1 {
                    rest[1..].to_vec()
                } else {
                    paths_from_stdin()
                };
                if sources.is_empty() {
                    Err("transfer-check requires <dst> <src>...".into())
                } else {
                    cmd_transfer_check(&sources, &rest[0])
                }
            }
        }
        "copy" | "move" => {
            if rest.len() < 2 {
                Err(format!("{} requires <src> <dst>", cmd))
            } else {
                let mut overwrite = false;
                let mut undo: Option<&str> = None;
                let mut at = 2;
                while at < rest.len() {
                    if rest[at] == "--overwrite" {
                        overwrite = true;
                        at += 1;
                    } else if rest[at] == "--undo" && at + 1 < rest.len() {
                        undo = Some(&rest[at + 1]);
                        at += 2;
                    } else {
                        at += 1;
                    }
                }
                let manifest = undo.map(Path::new);
                if cmd == "copy" {
                    cmd_copy_impl(&rest[0], &rest[1], overwrite, manifest)
                } else {
                    cmd_move_impl(&rest[0], &rest[1], overwrite, manifest)
                }
            }
        }
        "lang-save" => {
            if rest.is_empty() {
                Err("lang-save requires the file of the language".into())
            } else {
                cmd_lang_save(&rest[0], &json_object_from_stdin())
            }
        }
        "queue-add" => {
            if rest.len() < 2 {
                Err("queue-add requires <kind> <destination>".into())
            } else {
                let destination = if rest[1] == "-" {
                    String::new()
                } else {
                    rest[1].clone()
                };
                cmd_queue_add(&rest[0], &destination, &json_paths_from_stdin())
            }
        }
        "queue-ensure" => cmd_queue_ensure(),
        "queue-pause" => cmd_queue_pause(),
        "queue-resume" => cmd_queue_resume(),
        "queue-status" => cmd_queue_status(),
        "queue-cancel" => cmd_queue_cancel(),
        "queue-cancel-job" => {
            if rest.is_empty() {
                Err("queue-cancel-job requires a job id".into())
            } else {
                cmd_queue_cancel_job(&rest[0])
            }
        }
        "queue-perform" => {
            if rest.is_empty() {
                Err("queue-perform requires a job id".into())
            } else {
                cmd_queue_perform(&rest[0])
            }
        }
        "queue-reorder" => {
            if rest.is_empty() {
                Err("queue-reorder requires job ids".into())
            } else {
                cmd_queue_reorder(rest)
            }
        }
        "queue-undo" => {
            if rest.is_empty() {
                Err("queue-undo requires a job id".into())
            } else {
                cmd_queue_undo(&rest[0])
            }
        }
        "queue-finish" => {
            if rest.is_empty() {
                Err("queue-finish requires a job id".into())
            } else {
                cmd_queue_finish(&rest[0])
            }
        }
        "queue-runner" => cmd_queue_runner(),
        "sudo-run" => cmd_sudo_run(rest),
        "delete" => {
            if rest.is_empty() {
                Err("delete requires a path".into())
            } else {
                let manifest = if rest.len() >= 3 && rest[1] == "--undo" {
                    Some(Path::new(&rest[2]))
                } else {
                    None
                };
                cmd_delete_impl(&rest[0], manifest)
            }
        }
        "trash" => {
            if rest.is_empty() {
                Err("trash requires a path".into())
            } else {
                cmd_trash(&rest[0])
            }
        }
        "open" => {
            if rest.is_empty() {
                Err("open requires a path".into())
            } else {
                cmd_open(&rest[0])
            }
        }
        "edit" => {
            if rest.is_empty() {
                Err("edit requires a path".into())
            } else {
                cmd_edit(&rest[0])
            }
        }
        "openwith" => {
            if rest.len() < 2 {
                Err("openwith requires <command> <path>".into())
            } else {
                cmd_openwith(&rest[0], &rest[1..])
            }
        }
        "apps" => apps::cmd_apps(rest.first().map(|s| s.as_str())),
        "text-read" => {
            if rest.is_empty() {
                Err("text-read requires a path".into())
            } else {
                editor::cmd_text_read(&rest[0])
            }
        }
        "text-write" => {
            if rest.is_empty() {
                Err("text-write requires a path".into())
            } else {
                editor::cmd_text_write(&rest[0])
            }
        }
        "text-tokens" => {
            if rest.len() < 2 {
                Err("text-tokens requires <language> <text>".into())
            } else {
                let state = rest.get(2).and_then(|s| s.parse::<u8>().ok()).unwrap_or(0);
                editor::cmd_text_tokens(&rest[0], &rest[1], state)
            }
        }
        "text-format" => {
            if rest.is_empty() {
                Err("text-format requires a path".into())
            } else {
                let lang = rest.get(1).map(|s| s.as_str()).unwrap_or("");
                editor::cmd_text_format(&rest[0], lang)
            }
        }
        "setdefault" => {
            if rest.len() < 2 {
                Err("setdefault requires <application> <path>".into())
            } else {
                apps::cmd_setdefault(&rest[0], &rest[1..])
            }
        }
        "setdefault-mimes" => {
            if rest.len() < 2 {
                Err("setdefault-mimes requires <application> <mime>...".into())
            } else {
                apps::cmd_setdefault_mimes(&rest)
            }
        }
        "config" => match rest.first().map(|s| s.as_str()) {
            Some("get") => cmd_config_get(rest.get(1).map(|s| s.as_str())),
            Some("set") => {
                if rest.len() < 3 {
                    Err("config set requires <key> <json>".into())
                } else {
                    cmd_config_set(&rest[1], &rest[2])
                }
            }
            _ => Err("config requires get|set".into()),
        },
        "instance-lock" => {
            if rest.is_empty() {
                Err("instance-lock requires a path".into())
            } else {
                cmd_instance_lock(&rest[0])
            }
        }
        "folders" => match rest.first().map(|s| s.as_str()) {
            Some("get") => cmd_folders_get(),
            Some("set") => {
                if rest.len() < 2 {
                    Err("folders set requires <json>".into())
                } else {
                    cmd_folders_set(&rest[1])
                }
            }
            _ => Err("folders requires get|set".into()),
        },
        "places" => cmd_places(),
        "mounts" => cmd_mounts(),
        "devices" => cmd_devices(),
        "disks" => disks::cmd_disks(),
        "disk-gpt" => disks::cmd_disk_gpt(rest),
        "disk-add" => disks::cmd_disk_add(rest),
        "disk-delete" => disks::cmd_disk_delete(rest),
        "disk-format" => disks::cmd_disk_format(rest),
        "mount" => {
            if rest.is_empty() {
                Err("mount requires a device".into())
            } else {
                cmd_udisks("mount", &rest[0])
            }
        }
        "unmount" => {
            if rest.is_empty() {
                Err("unmount requires a device".into())
            } else {
                cmd_udisks("unmount", &rest[0])
            }
        }
        "eject" => {
            if rest.is_empty() {
                Err("eject requires a device".into())
            } else {
                // The program of the disk manager has no eject command: the
                // drive is powered off, so that it can be taken out safely.
                cmd_udisks("power-off", &rest[0])
            }
        }
        "thumbnail" => {
            if rest.len() < 2 {
                Err("thumbnail requires <file> <output> [size]".into())
            } else {
                cmd_thumbnail(rest)
            }
        }
        "thumb-clean" => cmd_thumb_clean(rest),
        "video-info" => {
            if rest.is_empty() {
                Err("video-info requires a path".into())
            } else {
                video::cmd_video_info(rest)
            }
        }
        "video-frames" => {
            if rest.len() < 4 {
                Err("video-frames requires <path> <output> <start> <fps>".into())
            } else {
                video::cmd_video_frames(rest)
            }
        }
        "audio-info" => {
            if rest.is_empty() {
                Err("audio-info requires <path>".into())
            } else {
                video::cmd_audio_info(rest)
            }
        }
        "video-audio" | "audio-play" => {
            if rest.is_empty() {
                Err("video-audio requires <path> [start] [volume]".into())
            } else {
                video::cmd_video_audio(rest)
            }
        }
        "stamp" => {
            if rest.is_empty() {
                Err("stamp requires <dir>".into())
            } else {
                cmd_stamp(rest[0].as_str())
            }
        }
        "fingerprint" => {
            if rest.is_empty() {
                Err("fingerprint requires <dir>".into())
            } else {
                cmd_fingerprint(rest[0].as_str())
            }
        }
        "home" => cmd_home(),
        "system" => cmd_system(),
        "icons" => cmd_icons(rest),
        "icon-themes" => cmd_icon_themes(),
        "clipboard" => {
            if rest.is_empty() {
                Err("clipboard requires <text>".into())
            } else {
                cmd_clipboard(&rest[0])
            }
        }
        "clipboard-image" => {
            if rest.is_empty() {
                Err("clipboard-image requires <path>".into())
            } else {
                cmd_clipboard_image(&rest[0])
            }
        }
        "clipboard-files" => cmd_clipboard_files(rest),
        "clipboard-files-read" => cmd_clipboard_files_read(),
        "image-editor" => {
            if rest.is_empty() {
                Err("image-editor requires <path>".into())
            } else {
                cmd_image_editor(&rest[0])
            }
        }
        "image-edit-preview" => {
            if rest.len() < 2 {
                Err("image-edit-preview requires <path> <changes> [<old preview>]".into())
            } else {
                image::preview(&rest[0], &rest[1], rest.get(2).map(|s| s.as_str()).unwrap_or(""))
            }
        }
        "image-edit-save" => {
            if rest.len() < 2 {
                Err("image-edit-save requires <path> <changes>".into())
            } else {
                image::save(&rest[0], &rest[1])
            }
        }
        "image-edit-clean" => image::clean(rest.first().map(|s| s.as_str()).unwrap_or("")),
        "compress" => {
            if rest.len() < 3 {
                Err("compress requires <format> <dest> <path> [<path>...]".into())
            } else {
                let password = password_from_stdin();
                cmd_compress_with_password(
                    &rest[2..],
                    &rest[0],
                    &rest[1],
                    password.as_deref(),
                )
            }
        }
        "extract-here" => {
            if rest.is_empty() {
                Err("extract-here requires <path>".into())
            } else {
                let (password, replace) = password_and_replace_from_stdin();
                cmd_extract_here_with_password(&rest[0], password.as_deref(), &replace)
            }
        }
        "extract-to" => {
            if rest.len() < 2 {
                Err("extract-to requires <path> <dest>".into())
            } else {
                let (password, replace) = password_and_replace_from_stdin();
                cmd_extract_to_with_password(&rest[0], &rest[1], password.as_deref(), &replace)
            }
        }
        "extract-to-folder" => {
            if rest.is_empty() {
                Err("extract-to-folder requires <path>".into())
            } else {
                let password = password_from_stdin();
                cmd_extract_to_folder_with_password(&rest[0], password.as_deref())
            }
        }
        "archive-extract" => {
            if rest.is_empty() {
                Err("archive-extract requires <path>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_extract(&rest[0], &rest[1..], password.as_deref())
            }
        }
        "archive-extract-conflicts" => {
            if rest.len() < 2 {
                Err("archive-extract-conflicts requires <path> <dest>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_extract_conflicts(&rest[0], &rest[1], password.as_deref())
            }
        }
        "archive-list" => {
            if rest.is_empty() {
                Err("archive-list requires <path>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_list_with_password(&rest[0], password.as_deref())
            }
        }
        "archive-add" => {
            if rest.len() < 2 {
                Err("archive-add requires <archive> <paths...>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_add_with_password(&rest[0], &rest[1..], password.as_deref())
            }
        }
        "archive-rename" => {
            if rest.len() < 3 {
                Err("archive-rename requires <archive> <old> <new>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_rename_with_password(
                    &rest[0],
                    &rest[1],
                    &rest[2],
                    password.as_deref(),
                )
            }
        }
        "archive-delete" => {
            if rest.len() < 2 {
                Err("archive-delete requires <archive> <names...>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_delete_with_password(&rest[0], &rest[1..], password.as_deref())
            }
        }
        "archive-save-conflicts" => {
            if rest.len() < 2 {
                Err("archive-save-conflicts requires <path> <dest> [names...]".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_save_conflicts(
                    &rest[0],
                    &rest[1],
                    &rest[2..],
                    password.as_deref(),
                )
            }
        }
        "archive-save" => {
            if rest.len() < 2 {
                Err("archive-save requires <path> <dest> [names...]".into())
            } else {
                let (password, replace) = password_and_replace_from_stdin();
                cmd_archive_save(
                    &rest[0],
                    &rest[1],
                    &rest[2..],
                    password.as_deref(),
                    &replace,
                )
            }
        }
        "archive-save-file-conflicts" => {
            if rest.len() < 3 {
                Err("archive-save-file-conflicts requires <path> <entry> <dest>".into())
            } else {
                let password = password_from_stdin();
                cmd_archive_save_file_conflicts(
                    &rest[0],
                    &rest[1],
                    &rest[2],
                    password.as_deref(),
                )
            }
        }
        "archive-save-file" => {
            if rest.len() < 3 {
                Err("archive-save-file requires <path> <entry> <dest>".into())
            } else {
                let (password, replace) = password_and_replace_from_stdin();
                cmd_archive_save_file(
                    &rest[0],
                    &rest[1],
                    &rest[2],
                    password.as_deref(),
                    &replace,
                )
            }
        }
        "portal-save-file" => {
            if rest.len() < 2 {
                Err("portal-save-file requires <title> <current-name> [current-folder]".into())
            } else {
                portal_result(crate::portal::save_file(
                    &rest[0],
                    &rest[1],
                    rest.get(2).map(|s| s.as_str()),
                ))
            }
        }
        "portal-save-folder" => {
            if rest.is_empty() {
                Err("portal-save-folder requires <title> [current-folder]".into())
            } else {
                portal_result(crate::portal::save_folder(
                    &rest[0],
                    rest.get(1).map(|s| s.as_str()),
                ))
            }
        }
        "image-hash" | "find-similar" => {
            Err("image similarity search is no longer supported".into())
        }
        "version" => Ok("{\"ok\":true,\"version\":\"1.0.0\"}".into()),
        other => Err(format!("unknown command: {}", other)),
    };

    match result {
        Ok(body) => say(&body),
        Err(err) => {
            say(&format!("{{\"ok\":false,\"error\":{}}}", jstr(&err)));
            std::process::exit(1);
        }
    }
}

fn portal_result(answer: Result<Option<PathBuf>, String>) -> Result<String, String> {
    let chosen = answer?;
    Ok(match chosen {
        Some(path) => format!(
            "{{\"ok\":true,\"path\":{}}}",
            jstr(&path.to_string_lossy())
        ),
        None => "{\"ok\":true,\"canceled\":true}".to_string(),
    })
}

/// Write a line to the output. An output that is closed is no reason to
/// give up: the caller has gone away, the work is done.
fn say(line: &str) {
    let mut out = std::io::stdout();
    let _ = writeln!(out, "{}", line);
    let _ = out.flush();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_completion_lists_the_matching_folders() {
        let root = std::env::temp_dir().join(format!("batik-complete-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("Alpha")).unwrap();
        fs::create_dir_all(root.join("alpine")).unwrap();
        fs::create_dir_all(root.join(".hidden")).unwrap();
        fs::create_dir_all(root.join("other")).unwrap();
        fs::write(root.join("alphabet.txt"), "not a folder").unwrap();
        let base = root.to_string_lossy().into_owned();

        let out = cmd_complete_path(&format!("{}/alp", base), "/", 8).unwrap();
        assert!(out.contains(&jstr(&root.join("Alpha").to_string_lossy())), "{}", out);
        assert!(out.contains(&jstr(&root.join("alpine").to_string_lossy())), "{}", out);
        assert!(!out.contains("alphabet.txt"), "{}", out);
        assert!(!out.contains(".hidden"), "{}", out);

        let out = cmd_complete_path("alp", &base, 8).unwrap();
        assert!(out.contains(&jstr(&root.join("Alpha").to_string_lossy())), "{}", out);
        let out = cmd_complete_path("../.hi", &root.join("other").to_string_lossy(), 8).unwrap();
        assert!(out.contains(&jstr(&root.join(".hidden").to_string_lossy())), "{}", out);
        let out = cmd_complete_path(&format!("{}/missing/x", base), "/", 8).unwrap();
        assert_eq!(out, "{\"ok\":true,\"suggestions\":[]}");

        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn a_place_that_must_not_be_taken_away_is_told() {
        assert!(special_reason("/").is_some());
        let home = env::var("HOME").unwrap_or_default();
        if !home.is_empty() && home != "/" {
            assert!(special_reason(&home).is_some());
            assert!(special_reason(&format!("{}/.", home)).is_some());
        }
        let plain = std::env::temp_dir().join(format!("batik-plain-{}", std::process::id()));
        assert!(special_reason(&plain.to_string_lossy()).is_none());
        assert_eq!(clean_path("/a/./b/../c").unwrap(), PathBuf::from("/a/c"));
        assert!(clean_path("").is_none());
    }

    #[test]
    fn a_mounted_place_is_never_taken_away() {
        // The records of the system always hold the places of /proc, /sys
        // and the like, they are the proof that a mounted place is seen.
        let text = fs::read_to_string("/proc/self/mountinfo").unwrap_or_default();
        let home = env::var("HOME").unwrap_or_default();
        let mut found = false;
        for line in text.lines() {
            let place = line.split(' ').nth(4).map(unescape_mount).unwrap_or_default();
            if place.len() > 1 && place != home {
                found = true;
                assert!(is_mount_point(Path::new(&place)),
                    "{} is not seen as a mounted place", place);
            }
        }
        assert!(found, "the records of the mounted places were empty");
    }

    #[test]
    fn a_name_with_a_dash_at_the_front_is_not_given_to_the_tool() {
        assert!(check_names_can_be_given(&["a.txt".to_string(), "sub/b.txt".to_string()]).is_ok());
        assert!(check_names_can_be_given(&[]).is_ok());
        assert!(check_names_can_be_given(&["-o/etc".to_string()]).is_err());
        assert!(check_names_can_be_given(&["--".to_string()]).is_err());
    }

    #[test]
    fn a_file_is_named_by_its_uri_on_the_clipboard() {
        assert_eq!(file_uri(Path::new("/home/user/a.txt")), "file:///home/user/a.txt");
        assert_eq!(
            file_uri(Path::new("/home/user/a b&c.txt")),
            "file:///home/user/a%20b%26c.txt"
        );
        assert_eq!(
            uri_path("file:///home/user/a%20b.txt").unwrap(),
            PathBuf::from("/home/user/a b.txt")
        );
        assert_eq!(
            uri_path("file://localhost/home/user/a.txt").unwrap(),
            PathBuf::from("/home/user/a.txt")
        );
        // A URI of another kind, or of another computer, names no file here.
        assert!(uri_path("http://example.com/a.txt").is_none());
        assert!(uri_path("file://other/home/user/a.txt").is_none());
    }

    #[test]
    fn the_clipboard_of_the_files_needs_a_file() {
        assert!(cmd_clipboard_files_paths(&[]).is_err());
    }

    #[test]
    fn the_names_of_the_clipboard_are_told_apart_by_their_ends() {
        // The names of the files are told apart by the byte that may never
        // stand in a name.
        assert_eq!(
            split_paths("/a\0/b\nc\0"),
            vec!["/a".to_string(), "/b\nc".to_string()]
        );
        // A text without that byte is taken line by line.
        assert_eq!(
            split_paths("/a\n/b\n"),
            vec!["/a".to_string(), "/b".to_string()]
        );
        assert!(split_paths("").is_empty());
        assert_eq!(split_paths("/a"), vec!["/a".to_string()]);
    }

    #[test]
    fn the_tools_of_the_clipboard_follow_the_session() {
        // The tool of Wayland comes first when the desktop speaks Wayland,
        // the tool of X11 comes first otherwise.
        let tools = clipboard_tools_for(true, vec!["wl-copy"], vec!["xclip"]);
        assert_eq!(tools[0][0], "wl-copy");
        assert_eq!(tools[1][0], "xclip");
        let tools = clipboard_tools_for(false, vec!["wl-copy"], vec!["xclip"]);
        assert_eq!(tools[0][0], "xclip");
        assert_eq!(tools[1][0], "wl-copy");
    }

    #[test]
    fn the_kind_of_an_archive_is_told() {
        assert_eq!(archive_kind(Path::new("/tmp/a.zip")), "zip");
        assert_eq!(archive_kind(Path::new("/tmp/a.tar.gz")), "tar.gz");
        assert_eq!(archive_kind(Path::new("/tmp/a.tar.bz2")), "tar.bz2");
        assert_eq!(archive_kind(Path::new("/tmp/a.rar")), "rar");
        assert_eq!(archive_kind(Path::new("/tmp/a.part2.rar")), "rar");
        assert_eq!(archive_kind(Path::new("/tmp/a.r00")), "rar");
        assert_eq!(archive_kind(Path::new("/tmp/a.r99")), "rar");
        assert_eq!(archive_kind(Path::new("/tmp/a.r5")), "other");
        assert_eq!(archive_kind(Path::new("/tmp/a.7z")), "7z");
        assert_eq!(archive_kind(Path::new("/tmp/a.gz")), "gz");
        assert_eq!(archive_kind(Path::new("/tmp/a.txt")), "other");
        // Every numbered piece of a split archive is the one archive.
        assert_eq!(archive_kind(Path::new("/tmp/a.zip.001")), "split");
        assert_eq!(archive_kind(Path::new("/tmp/a.zip.002")), "split");
        assert_eq!(archive_kind(Path::new("/tmp/a.7z.003")), "split");
        assert_eq!(archive_kind(Path::new("/tmp/a.tar.gz.001")), "split");
        // A plain file that ends in digits is not an archive volume.
        assert_eq!(archive_kind(Path::new("/tmp/data.001")), "other");
        assert_eq!(categorize("a.zip.001", "001", false), "archive");
    }

    #[test]
    fn a_split_zip_is_listed_and_unpacked_from_any_piece() {
        if !tool_exists("7z") {
            return;
        }
        let root = env::temp_dir().join(format!("batik-split-zip-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("pack");
        fs::create_dir_all(source.join("sub")).unwrap();
        fs::write(source.join("sub/note.txt"), "split words").unwrap();
        let archive = root.join("photos.zip");
        let paths = vec![source.to_string_lossy().to_string()];
        cmd_compress(&paths, "zip", &archive.to_string_lossy()).unwrap();
        // Cut the zip in two pieces, the way a download split into
        // numbered volumes is cut: no piece alone is a zip any more.
        let bytes = fs::read(&archive).unwrap();
        let half = bytes.len() / 2;
        fs::write(root.join("photos.zip.001"), &bytes[..half]).unwrap();
        fs::write(root.join("photos.zip.002"), &bytes[half..]).unwrap();
        fs::remove_file(&archive).unwrap();
        // The listing of the second piece reads the one archive.
        let listed = cmd_archive_list_with_password(
            &root.join("photos.zip.002").to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(listed.contains("pack/sub/note.txt"), "listed: {}", listed);
        assert!(listed.contains("\"kind\":\"split\""), "listed: {}", listed);
        // And unpacking it lands in the folder of the archive itself.
        let result = cmd_extract_to_folder_with_password(
            &root.join("photos.zip.002").to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(result.contains("\"folder\":\"photos\""), "result: {}", result);
        assert_eq!(
            fs::read_to_string(root.join("photos/pack/sub/note.txt")).unwrap(),
            "split words"
        );
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn the_view_settings_of_the_folders_are_stored_in_one_file() {
        let dir = std::env::temp_dir().join("batik-folders-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("folders.json");
        // A file that is not there yet holds no settings.
        assert_eq!(read_folders_file(&file).unwrap().render(), "{}");
        // The settings of the folders are written to it and read back.
        write_folders_file(&file, "{\"/home/linux\":{\"viewMode\":\"list\"}}").unwrap();
        let value = read_folders_file(&file).unwrap();
        assert!(value.render().contains("/home/linux"));
        // Nothing is written beside it.
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        // A file that is there but cut short is not taken for an empty one.
        fs::write(&file, "{\"/home/linux\":{\"view").unwrap();
        assert!(read_folders_file(&file).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_previous_settings_are_kept_and_used_when_the_file_is_cut() {
        let dir = std::env::temp_dir().join("batik-settings-backup-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("settings.json");
        let old = json_parse("{\"settings\":{\"fontSize\":15}}").unwrap();
        let new = json_parse("{\"settings\":{\"fontSize\":16}}").unwrap();
        write_config_to(&file, &old).unwrap();
        write_config_to(&file, &new).unwrap();
        let backup = read_config_from(&file.with_extension("json.bak"));
        assert!(backup.render().contains("\"fontSize\":15"));
        // A file that was cut short is read from the copy.
        fs::write(&file, "{\"settings\":{\"font").unwrap();
        let value = read_config_from(&file);
        assert!(value.render().contains("\"fontSize\":15"));
        // A file that is gone is read from the copy as well.
        fs::remove_file(&file).unwrap();
        let value = read_config_from(&file);
        assert!(value.render().contains("\"fontSize\":15"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn settings_are_private_and_a_broken_file_keeps_the_backup() {
        let dir = std::env::temp_dir().join("batik-settings-private-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("settings.json");
        let old = json_parse("{\"settings\":{\"fontSize\":15}}").unwrap();
        let new = json_parse("{\"settings\":{\"fontSize\":16}}").unwrap();
        write_config_to(&file, &old).unwrap();
        write_config_to(&file, &new).unwrap();
        let backup = file.with_extension("json.bak");
        for path in [&file, &backup] {
            let mode = fs::symlink_metadata(path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600, "{} is not private", path.display());
        }
        // A file that cannot be read is not copied over the last good copy.
        fs::write(&file, "{\"settings\":{\"font").unwrap();
        let third = json_parse("{\"settings\":{\"fontSize\":17}}").unwrap();
        write_config_to(&file, &third).unwrap();
        assert!(read_config_from(&backup).render().contains("\"fontSize\":15"));
        assert!(read_config_from(&file).render().contains("\"fontSize\":17"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_state_of_the_settings_file_is_told() {
        let dir = std::env::temp_dir().join("batik-settings-state-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("settings.json");
        // No file at all: there is nothing of the user to lose, the
        // defaults may be written.
        let (exists, readable) = settings_file_state_at(&file);
        assert!(!exists);
        assert!(readable);
        // A file that can be read: it is there and it is understood.
        fs::write(&file, "{\"settings\":{\"fontSize\":15}}").unwrap();
        let (exists, readable) = settings_file_state_at(&file);
        assert!(exists);
        assert!(readable);
        // A file that is cut short and has no copy: it must not be written
        // over.
        fs::write(&file, "{\"settings\":{\"font").unwrap();
        let (exists, readable) = settings_file_state_at(&file);
        assert!(exists);
        assert!(!readable);
        // A file that is cut short but has a good copy: the copy is read, so
        // the settings may be written.
        fs::write(&file.with_extension("json.bak"), "{\"settings\":{}}").unwrap();
        let (exists, readable) = settings_file_state_at(&file);
        assert!(exists);
        assert!(readable);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_mark_of_a_folder_changes_when_a_file_changes() {
        let dir = std::env::temp_dir().join("batik-fingerprint-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("a.txt");
        fs::write(&file, "one").unwrap();
        let first = cmd_fingerprint(dir.to_str().unwrap()).unwrap();
        assert!(first.contains("\"ok\":true"));
        // The same folder gives the same mark.
        assert_eq!(first, cmd_fingerprint(dir.to_str().unwrap()).unwrap());
        // A changed file gives another mark.
        fs::write(&file, "three").unwrap();
        assert_ne!(first, cmd_fingerprint(dir.to_str().unwrap()).unwrap());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_thumbnail_that_is_there_is_used_again() {
        let dir = std::env::temp_dir().join("batik-thumbnail-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("a.mp4");
        let out = dir.join("a.png");
        fs::write(&file, "video").unwrap();
        fs::write(&out, "picture").unwrap();
        let answer = cmd_thumbnail(&[
            file.to_string_lossy().to_string(),
            out.to_string_lossy().to_string(),
        ])
        .unwrap();
        assert!(answer.contains("\"cached\":true"));
        // The picture is not made again.
        assert_eq!(fs::read_to_string(&out).unwrap(), "picture");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_statvfs_structure_has_the_size_of_the_system() {
        // The structure of glibc is 112 bytes on a 64 bit system. A smaller
        // one is written past by the system and breaks the program.
        assert_eq!(std::mem::size_of::<StatVfs>(), 112);
    }

    #[test]
    fn the_mount_table_is_unescaped() {
        assert_eq!(unescape_mount("/mnt/my\\040disk"), "/mnt/my disk");
        assert_eq!(unescape_mount("/mnt/plain"), "/mnt/plain");
        assert_eq!(unescape_mount("/mnt/tab\\011here"), "/mnt/tab\there");
        assert_eq!(unescape_mount("/mnt/\\134"), "/mnt/\\");
    }

    #[test]
    fn json_parser_rejects_trailing_data() {
        assert!(json_parse("{\"ok\":true} trailing").is_none());
        assert!(json_parse("{\"ok\":true}  ").is_some());
    }

    #[test]
    fn json_parser_decodes_surrogate_pairs() {
        assert!(matches!(json_parse("\"\\uD83D\\uDE00\""), Some(J::Str(value)) if value == "😀"));
        assert!(json_parse("\"\\uD83D\"").is_none());
        assert!(json_parse("\"\\uDE00\"").is_none());
    }

    #[test]
    fn directory_transfer_rejects_descendant_target() {
        let root = env::temp_dir().join(format!("batik-audit-{}", std::process::id()));
        let source = root.join("source");
        let child = source.join("nested");
        fs::create_dir_all(&child).unwrap();
        let result = ensure_not_inside_source(&source, &child.join("copy"));
        assert!(result.is_err());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn exclusive_file_create_does_not_follow_dangling_symlink() {
        let root = env::temp_dir().join(format!("batik-link-audit-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let target = root.join("outside");
        let link = root.join("new-file");
        std::os::unix::fs::symlink(&target, &link).unwrap();
        assert!(fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&link)
            .is_err());
        assert!(!target.exists());
        fs::remove_file(link).unwrap();
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn an_archive_holds_the_names_of_the_files_and_not_the_whole_path() {
        let root = env::temp_dir().join(format!("batik-archive-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(source.join("sub")).unwrap();
        fs::write(source.join("a.txt"), "hello").unwrap();
        fs::write(source.join("sub").join("b.txt"), "world").unwrap();
        let archive = root.join("out.tar.gz");
        let paths = vec![source.to_string_lossy().to_string()];
        cmd_compress(&paths, "tar.gz", &archive.to_string_lossy()).unwrap();
        // The archive holds the name of the folder and not the whole path
        // of the place where the folder lives.
        let listing = Command::new("tar")
            .arg("-tzf")
            .arg(&archive)
            .output()
            .unwrap();
        let text = String::from_utf8_lossy(&listing.stdout);
        assert!(text.contains("source/a.txt"), "the archive holds {}", text);
        assert!(!text.contains("batik-archive"), "the archive holds {}", text);
        // The files come back into the folder that is wanted.
        let dest = root.join("dest");
        cmd_extract_to(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
        )
        .unwrap();
        assert_eq!(
            fs::read_to_string(dest.join("source").join("a.txt")).unwrap(),
            "hello"
        );
        assert_eq!(
            fs::read_to_string(dest.join("source").join("sub").join("b.txt")).unwrap(),
            "world"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_archive_is_unpacked_where_it_is_told_to_be() {
        let root = env::temp_dir().join(format!("batik-unpack-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("a.txt"), "hello").unwrap();
        let archive = root.join("out.tar.gz");
        let paths = vec![source.to_string_lossy().to_string()];
        cmd_compress(&paths, "tar.gz", &archive.to_string_lossy()).unwrap();
        // The folder that was packed is still there: unpacking beside the
        // archive would replace it. It is taken away first.
        fs::remove_dir_all(&source).unwrap();
        // "Extract here" puts the files beside the archive.
        cmd_extract_here(&archive.to_string_lossy()).unwrap();
        assert_eq!(
            fs::read_to_string(root.join("source").join("a.txt")).unwrap(),
            "hello"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_chosen_folder_brings_the_files_inside_it() {
        let root = env::temp_dir().join(format!("batik-pick-folder-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(source.join("sub")).unwrap();
        fs::write(source.join("a.txt"), "hello").unwrap();
        fs::write(source.join("sub").join("b.txt"), "world").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[source.to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(&source).unwrap();
        cmd_archive_extract(
            &archive.to_string_lossy(),
            &["source/".to_string()],
            None,
        )
        .unwrap();
        let dest = root.join("out");
        assert_eq!(
            fs::read_to_string(dest.join("source").join("a.txt")).unwrap(),
            "hello"
        );
        assert_eq!(
            fs::read_to_string(dest.join("source").join("sub").join("b.txt")).unwrap(),
            "world"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_archive_merges_into_folders_that_are_there() {
        let root = env::temp_dir().join(format!("batik-merge-extract-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("a.txt"), "from archive").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[source.to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(&source).unwrap();
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("keep.txt"), "keep").unwrap();
        // The folder itself is no conflict: its contents merge into it.
        let conflicts = cmd_archive_extract_conflicts(
            &archive.to_string_lossy(),
            &root.to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(conflicts.contains("\"conflicts\":[]"), "conflicts: {}", conflicts);
        let result = cmd_extract_here(&archive.to_string_lossy());
        assert!(result.is_ok(), "result: {:?}", result);
        assert_eq!(fs::read_to_string(source.join("keep.txt")).unwrap(), "keep");
        assert_eq!(
            fs::read_to_string(source.join("a.txt")).unwrap(),
            "from archive"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn files_that_are_there_are_kept_unless_named_for_replacing() {
        let root = env::temp_dir().join(format!("batik-replace-extract-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("a.txt"), "from archive").unwrap();
        fs::write(source.join("b.txt"), "new b").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[source.to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(&source).unwrap();
        fs::create_dir_all(&source).unwrap();
        let existing = source.join("a.txt");
        fs::write(&existing, "old").unwrap();
        // Only the file that is there is told as a conflict, by the
        // absolute place it would be replaced at.
        let conflicts = cmd_archive_extract_conflicts(
            &archive.to_string_lossy(),
            &root.to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(
            conflicts.contains(&format!("\"{}\"", existing.to_string_lossy())),
            "conflicts: {}",
            conflicts
        );
        assert!(!conflicts.contains("b.txt"), "conflicts: {}", conflicts);
        // Without a choice to replace, it is kept and the rest still lands.
        cmd_extract_here(&archive.to_string_lossy()).unwrap();
        assert_eq!(fs::read_to_string(&existing).unwrap(), "old");
        assert_eq!(fs::read_to_string(source.join("b.txt")).unwrap(), "new b");
        // Named for replacing, it takes the archive's file.
        cmd_extract_here_with_password(
            &archive.to_string_lossy(),
            None,
            &[existing.to_string_lossy().to_string()],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&existing).unwrap(), "from archive");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_single_file_replaces_the_one_that_is_there_when_named() {
        let root = env::temp_dir().join(format!("batik-replace-one-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        let target = dest.join("keep.txt");
        fs::write(&target, "keep").unwrap();
        let plain = root.join("keep.txt");
        fs::write(&plain, "from archive").unwrap();
        let status = Command::new("gzip")
            .arg("-kf")
            .arg(&plain)
            .stdin(Stdio::null())
            .status()
            .unwrap();
        assert!(status.success());
        let archive = root.join("keep.txt.gz");
        fs::rename(root.join("keep.txt.gz"), &archive).unwrap();
        let _ = fs::remove_file(&plain);
        // The one file it would unpack to is the conflict.
        let conflicts =
            cmd_archive_extract_conflicts(&archive.to_string_lossy(), &dest.to_string_lossy(), None)
                .unwrap();
        assert!(
            conflicts.contains(&format!("\"{}\"", target.to_string_lossy())),
            "conflicts: {}",
            conflicts
        );
        let result = extract_one_file(&archive, "gz", &dest, &HashSet::new());
        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&target).unwrap(), "keep");
        let replace: HashSet<PathBuf> = [target.clone()].into_iter().collect();
        extract_one_file(&archive, "gz", &dest, &replace).unwrap();
        assert_eq!(fs::read_to_string(&target).unwrap(), "from archive");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn chosen_files_save_into_the_folder_the_portal_chose() {
        let root = env::temp_dir().join(format!("batik-save-folder-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("source/sub")).unwrap();
        fs::write(root.join("source/a.txt"), "hello").unwrap();
        fs::write(root.join("source/sub/b.txt"), "world").unwrap();
        fs::write(root.join("source/sub/c.txt"), "third").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[root.join("source").to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(root.join("source")).unwrap();

        let dest = root.join("picked");
        fs::create_dir_all(&dest).unwrap();
        let conflicts = cmd_archive_save_conflicts(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/".to_string()],
            None,
        )
        .unwrap();
        assert!(conflicts.contains("\"conflicts\":[]"), "{}", conflicts);
        let saved = cmd_archive_save(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/".to_string()],
            None,
            &[],
        )
        .unwrap();
        assert!(saved.contains("\"files\":3"), "{}", saved);
        assert_eq!(
            fs::read_to_string(dest.join("source/a.txt")).unwrap(),
            "hello"
        );
        assert_eq!(
            fs::read_to_string(dest.join("source/sub/b.txt")).unwrap(),
            "world"
        );
        assert_eq!(
            fs::read_to_string(dest.join("source/sub/c.txt")).unwrap(),
            "third"
        );

        // A single chosen file keeps its way too, and leaves the rest out.
        let one = root.join("one");
        fs::create_dir_all(&one).unwrap();
        let saved = cmd_archive_save(
            &archive.to_string_lossy(),
            &one.to_string_lossy(),
            &["source/sub/b.txt".to_string()],
            None,
            &[],
        )
        .unwrap();
        assert!(saved.contains("\"files\":1"), "{}", saved);
        assert_eq!(
            fs::read_to_string(one.join("source/sub/b.txt")).unwrap(),
            "world"
        );
        assert!(!one.join("source/a.txt").exists());
        assert!(!one.join("source/sub/c.txt").exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn saved_files_that_are_there_wait_for_the_answer() {
        let root = env::temp_dir().join(format!("batik-save-replace-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("a.txt"), "from archive").unwrap();
        fs::write(source.join("b.txt"), "new b").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[source.to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(&source).unwrap();
        let dest = root.join("dest");
        fs::create_dir_all(dest.join("source")).unwrap();
        let existing = dest.join("source/a.txt");
        fs::write(&existing, "old").unwrap();

        let conflicts = cmd_archive_save_conflicts(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/".to_string()],
            None,
        )
        .unwrap();
        assert!(
            conflicts.contains(&format!("\"{}\"", existing.to_string_lossy())),
            "conflicts: {}",
            conflicts
        );
        assert!(!conflicts.contains("b.txt"), "conflicts: {}", conflicts);

        // Without being named for replacing, the file that is there stays.
        cmd_archive_save(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/".to_string()],
            None,
            &[],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&existing).unwrap(), "old");
        assert_eq!(
            fs::read_to_string(dest.join("source/b.txt")).unwrap(),
            "new b"
        );
        // Named for replacing, it takes the file of the archive.
        cmd_archive_save(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/".to_string()],
            None,
            &[existing.to_string_lossy().to_string()],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&existing).unwrap(), "from archive");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_single_chosen_file_lands_under_the_exact_name_the_portal_gave() {
        let root = env::temp_dir().join(format!("batik-save-exact-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("source/sub")).unwrap();
        fs::write(root.join("source/sub/b.txt"), "portable").unwrap();
        let archive = root.join("out.tar.gz");
        cmd_compress(
            &[root.join("source").to_string_lossy().to_string()],
            "tar.gz",
            &archive.to_string_lossy(),
        )
        .unwrap();
        fs::remove_dir_all(root.join("source")).unwrap();
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        let target = dest.join("renamed.txt");
        let conflicts = cmd_archive_save_file_conflicts(
            &archive.to_string_lossy(),
            "source/sub/b.txt",
            &target.to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(conflicts.contains("\"conflicts\":[]"), "{}", conflicts);
        let saved = cmd_archive_save_file(
            &archive.to_string_lossy(),
            "source/sub/b.txt",
            &target.to_string_lossy(),
            None,
            &[],
        )
        .unwrap();
        assert!(saved.contains("\"files\":1"), "{}", saved);
        assert_eq!(fs::read_to_string(&target).unwrap(), "portable");
        assert!(!dest.join("source").exists());

        // The file that is there is a conflict, kept unless named for
        // replacing.
        fs::write(&target, "old").unwrap();
        let conflicts = cmd_archive_save_file_conflicts(
            &archive.to_string_lossy(),
            "source/sub/b.txt",
            &target.to_string_lossy(),
            None,
        )
        .unwrap();
        assert!(
            conflicts.contains(&format!("\"{}\"", target.to_string_lossy())),
            "conflicts: {}",
            conflicts
        );
        let skipped = cmd_archive_save_file(
            &archive.to_string_lossy(),
            "source/sub/b.txt",
            &target.to_string_lossy(),
            None,
            &[],
        )
        .unwrap();
        assert!(skipped.contains("\"skipped\":true"), "{}", skipped);
        assert_eq!(fs::read_to_string(&target).unwrap(), "old");
        cmd_archive_save_file(
            &archive.to_string_lossy(),
            "source/sub/b.txt",
            &target.to_string_lossy(),
            None,
            &[target.to_string_lossy().to_string()],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&target).unwrap(), "portable");

        // A folder is not a single file.
        assert!(cmd_archive_save_file(
            &archive.to_string_lossy(),
            "source/",
            &target.to_string_lossy(),
            None,
            &[],
        )
        .is_err());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_compressed_single_file_can_be_saved_under_another_name() {
        let root = env::temp_dir().join(format!("batik-save-gz-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let plain = root.join("note.txt");
        fs::write(&plain, "words").unwrap();
        let status = Command::new("gzip")
            .arg("-kf")
            .arg(&plain)
            .stdin(Stdio::null())
            .status()
            .unwrap();
        assert!(status.success());
        let archive = root.join("note.txt.gz");
        fs::remove_file(&plain).unwrap();
        let entries = archive::entries_with_password(&archive, "gz", None).unwrap();
        let entry = entries[0].name.clone();
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        let target = dest.join("other.txt");
        cmd_archive_save_file(
            &archive.to_string_lossy(),
            &entry,
            &target.to_string_lossy(),
            None,
            &[],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&target).unwrap(), "words");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn locked_archive_files_save_with_the_password() {
        if !tool_exists("7z") {
            return;
        }
        let root = env::temp_dir().join(format!("batik-save-locked-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("secret.txt"), "hidden words").unwrap();
        let archive = root.join("locked.7z");
        cmd_compress_with_password(
            &[source.to_string_lossy().to_string()],
            "7z",
            &archive.to_string_lossy(),
            Some("open sesame"),
        )
        .unwrap();
        fs::remove_dir_all(&source).unwrap();
        let dest = root.join("dest");
        cmd_archive_save(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            &["source/secret.txt".to_string()],
            Some("open sesame"),
            &[],
        )
        .unwrap();
        assert_eq!(
            fs::read_to_string(dest.join("source/secret.txt")).unwrap(),
            "hidden words"
        );
        let dest2 = root.join("dest2");
        fs::create_dir_all(&dest2).unwrap();
        let target = dest2.join("renamed.txt");
        cmd_archive_save_file(
            &archive.to_string_lossy(),
            "source/secret.txt",
            &target.to_string_lossy(),
            Some("open sesame"),
            &[],
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&target).unwrap(), "hidden words");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_archive_with_a_link_is_not_unpacked() {
        let root = env::temp_dir().join(format!("batik-link-archive-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        std::os::unix::fs::symlink("/etc/passwd", source.join("link")).unwrap();
        let archive = root.join("links.tar");
        let status = Command::new("tar")
            .arg("-cf")
            .arg(&archive)
            .arg("-C")
            .arg(&source)
            .arg("link")
            .status()
            .unwrap();
        assert!(status.success());
        let dest = root.join("dest");
        let result = cmd_extract_to(&archive.to_string_lossy(), &dest.to_string_lossy());
        assert!(result.is_err());
        assert!(!dest.join("link").exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_archive_may_not_be_written_inside_the_folder_that_is_packed() {
        let root = env::temp_dir().join(format!("batik-inside-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(&source).unwrap();
        let archive = source.join("inside.tar.gz");
        let paths = vec![source.to_string_lossy().to_string()];
        let result = cmd_compress(&paths, "tar.gz", &archive.to_string_lossy());
        assert!(result.is_err());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_archive_may_not_replace_a_file_that_it_packs() {
        let root = env::temp_dir().join(format!("batik-selfpack-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let file = root.join("keep.txt");
        fs::write(&file, "important").unwrap();
        let paths = vec![file.to_string_lossy().to_string()];
        let result = cmd_compress(&paths, "tar.gz", &file.to_string_lossy());
        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&file).unwrap(), "important");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn capped_output_stops_a_tool_that_talks_forever() {
        // `yes` never stops talking: the cap must kill it and keep only
        // the first bytes, not read without an end into memory.
        let mut command = Command::new("yes");
        let capped = output_capped(&mut command, None, 4096).unwrap();
        assert!(capped.overflow);
        assert!(capped.output.stdout.len() <= 4096);
    }

    #[test]
    fn a_password_given_on_the_pipe_opens_a_7z_archive() {
        if !tool_exists("7z") {
            return;
        }
        let root = env::temp_dir().join(format!("batik-pwpipe-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("note.txt");
        fs::create_dir_all(&root).unwrap();
        fs::write(&source, "secret words").unwrap();
        let archive = root.join("locked.7z");
        let paths = vec![source.to_string_lossy().to_string()];
        cmd_compress_with_password(&paths, "7z", &archive.to_string_lossy(), Some("open sesame"))
            .expect("compress with a password fed on stdin");
        // Listing and unpacking feed the password the same way (bare
        // -p, words on the pipe) and must open what was packed.
        let names = list_archive(&archive, "7z", Some("open sesame")).unwrap();
        assert!(names.iter().any(|n| n.ends_with("note.txt")), "{:?}", names);
        // Names are not encrypted in a plain 7z archive, so listing
        // with a wrong password may still show them; unpacking with
        // one must not produce the content.
        let wrong_dest = root.join("wrong-out");
        let _ = cmd_extract_to_with_password(
            &archive.to_string_lossy(),
            &wrong_dest.to_string_lossy(),
            Some("wrong"),
            &[],
        );
        assert_ne!(
            fs::read_to_string(wrong_dest.join("note.txt")).unwrap_or_default(),
            "secret words"
        );
        let dest = root.join("out");
        cmd_extract_to_with_password(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            Some("open sesame"),
            &[],
        )
        .expect("extract with a password fed on stdin");
        assert_eq!(fs::read_to_string(dest.join("note.txt")).unwrap(), "secret words");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn a_failed_archive_does_not_leave_its_temporary_behind() {
        let root = env::temp_dir().join(format!("batik-failed-pack-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("folder");
        fs::create_dir_all(&source).unwrap();
        let secret = source.join("secret.txt");
        fs::write(&secret, "secret").unwrap();
        fs::set_permissions(&secret, fs::Permissions::from_mode(0o000)).unwrap();
        // A test that runs as root can still read the file, so it cannot
        // make the tool fail.
        if fs::read(&secret).is_ok() {
            let _ = fs::remove_dir_all(root);
            return;
        }
        let archive = root.join("folder.zip");
        let paths = vec![source.to_string_lossy().to_string()];
        let result = cmd_compress(&paths, "zip", &archive.to_string_lossy());
        assert!(result.is_err());
        assert!(!entry_exists(&archive));
        let leftovers: Vec<_> = fs::read_dir(&root)
            .unwrap()
            .filter_map(|item| item.ok())
            .map(|item| item.file_name().to_string_lossy().to_string())
            .filter(|name| name.starts_with(".batik-archive-"))
            .collect();
        assert!(leftovers.is_empty(), "temporary files left: {:?}", leftovers);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn two_files_with_the_same_name_are_not_packed() {
        let root = env::temp_dir().join(format!("batik-same-name-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("a")).unwrap();
        fs::create_dir_all(root.join("b")).unwrap();
        fs::write(root.join("a/x.txt"), "a").unwrap();
        fs::write(root.join("b/x.txt"), "b").unwrap();
        let archive = root.join("out.tar.gz");
        let paths = vec![
            root.join("a/x.txt").to_string_lossy().to_string(),
            root.join("b/x.txt").to_string_lossy().to_string(),
        ];
        let result = cmd_compress(&paths, "tar.gz", &archive.to_string_lossy());
        assert!(result.is_err());
        assert!(!entry_exists(&archive));
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_zip_with_a_link_is_seen_before_it_is_unpacked() {
        if !tool_exists("7z") {
            return;
        }
        let root = env::temp_dir().join(format!("batik-zip-link-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("d")).unwrap();
        std::os::unix::fs::symlink("/etc/passwd", root.join("d/link")).unwrap();
        let archive = root.join("z.zip");
        let status = Command::new("7z")
            .arg("a")
            .arg("-tzip")
            .arg("-snl")
            .arg(&archive)
            .arg("d")
            .current_dir(&root)
            .status()
            .unwrap();
        assert!(status.success());
        assert!(archive_has_links(&archive, "zip").unwrap());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_link_staying_inside_is_safe_and_one_leaving_is_not() {
        // Beside its file, in a folder, and up but not out of the place.
        assert!(link_stays_inside("inner_link", "sub/file.txt"));
        assert!(link_stays_inside("sub/link", "../file.txt"));
        assert!(link_stays_inside("a/b/link", "../../file.txt"));
        assert!(link_stays_inside("a/link", "b/../file.txt"));
        // Out of the place: too many steps up, or an absolute target.
        assert!(!link_stays_inside("link", "../outside.txt"));
        assert!(!link_stays_inside("a/link", "../../outside.txt"));
        assert!(!link_stays_inside("a/b/link", "../../../outside.txt"));
        assert!(!link_stays_inside("link", "/etc/passwd"));
        assert!(!link_stays_inside("link", ""));
    }

    #[test]
    fn a_dangling_link_can_be_renamed_but_not_replaced() {
        let root = env::temp_dir().join(format!("batik-rename-link-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let source = root.join("source");
        let moved = root.join("moved");
        std::os::unix::fs::symlink(root.join("missing"), &source).unwrap();
        cmd_rename(&source.to_string_lossy(), &moved.to_string_lossy()).unwrap();
        assert!(fs::symlink_metadata(&moved).unwrap().file_type().is_symlink());
        let file = root.join("file.txt");
        fs::write(&file, "keep").unwrap();
        let result = cmd_rename(&file.to_string_lossy(), &moved.to_string_lossy());
        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&file).unwrap(), "keep");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn an_unpacked_file_does_not_replace_one_that_is_there() {
        let root = env::temp_dir().join(format!("batik-extract-existing-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        let target = dest.join("keep.txt");
        fs::write(&target, "keep").unwrap();
        let archive = root.join("keep.txt.gz");
        fs::write(&archive, "not a real archive").unwrap();
        let result = extract_one_file(&archive, "gz", &dest, &HashSet::new());
        assert!(result.is_err());
        assert_eq!(fs::read_to_string(&target).unwrap(), "keep");
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn copying_a_folder_into_the_same_name_merges_the_contents() {
        let root = env::temp_dir().join(format!("batik-merge-copy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let src = root.join("source").join("shared");
        let dest = root.join("dest");
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(dest.join("shared")).unwrap();
        fs::write(src.join("same.txt"), "new").unwrap();
        fs::write(src.join("only-source.txt"), "new").unwrap();
        fs::write(dest.join("shared").join("same.txt"), "old").unwrap();
        fs::write(dest.join("shared").join("only-dest.txt"), "keep").unwrap();
        cmd_copy(
            &src.to_string_lossy(),
            &dest.to_string_lossy(),
            true,
        )
        .unwrap();
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("same.txt")).unwrap(),
            "new"
        );
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("only-source.txt")).unwrap(),
            "new"
        );
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("only-dest.txt")).unwrap(),
            "keep"
        );
        assert!(src.exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn moving_a_folder_into_the_same_name_merges_and_removes_the_source() {
        let root = env::temp_dir().join(format!("batik-merge-move-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let src = root.join("source").join("shared");
        let dest = root.join("dest");
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(dest.join("shared")).unwrap();
        fs::write(src.join("same.txt"), "moved").unwrap();
        fs::write(dest.join("shared").join("same.txt"), "old").unwrap();
        fs::write(dest.join("shared").join("only-dest.txt"), "keep").unwrap();
        cmd_move(
            &src.to_string_lossy(),
            &dest.to_string_lossy(),
            true,
        )
        .unwrap();
        assert!(!src.exists());
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("same.txt")).unwrap(),
            "moved"
        );
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("only-dest.txt")).unwrap(),
            "keep"
        );
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_link_to_a_folder_is_replaced_and_not_merged_through() {
        let root = env::temp_dir().join(format!("batik-merge-link-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let src = root.join("source").join("shared");
        let dest = root.join("dest");
        let outside = root.join("outside");
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(&dest).unwrap();
        fs::create_dir_all(&outside).unwrap();
        fs::write(src.join("new.txt"), "new").unwrap();
        fs::write(outside.join("keep.txt"), "keep").unwrap();
        std::os::unix::fs::symlink(&outside, dest.join("shared")).unwrap();
        cmd_copy(
            &src.to_string_lossy(),
            &dest.to_string_lossy(),
            true,
        )
        .unwrap();
        assert!(fs::symlink_metadata(dest.join("shared"))
            .unwrap()
            .is_dir());
        assert!(!fs::symlink_metadata(dest.join("shared"))
            .unwrap()
            .file_type()
            .is_symlink());
        assert_eq!(
            fs::read_to_string(dest.join("shared").join("new.txt")).unwrap(),
            "new"
        );
        assert_eq!(
            fs::read_to_string(outside.join("keep.txt")).unwrap(),
            "keep"
        );
        assert!(!outside.join("new.txt").exists());
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_socket_in_a_folder_does_not_stop_the_archive() {
        if !tool_exists("7z") {
            return;
        }
        let root = env::temp_dir().join(format!("batik-socket-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("d");
        fs::create_dir_all(&source).unwrap();
        fs::write(source.join("keep.txt"), "keep").unwrap();
        let _listener = std::os::unix::net::UnixListener::bind(source.join("run.sock")).unwrap();
        let archive = root.join("out.zip");
        let paths = vec![source.to_string_lossy().to_string()];
        let result = cmd_compress(&paths, "zip", &archive.to_string_lossy());
        assert!(result.is_ok(), "{:?}", result.err());
        assert!(entry_exists(&archive));
        // The socket is a runtime thing of the system, it is left out and
        // does not stop the files beside it from being packed.
        let listing = Command::new("7z")
            .arg("l")
            .arg("-ba")
            .arg(&archive)
            .output()
            .unwrap();
        let text = String::from_utf8_lossy(&listing.stdout);
        assert!(text.contains("keep.txt"), "{}", text);
        assert!(!text.contains("run.sock"), "{}", text);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn a_dead_processes_temporary_archive_is_removed() {
        let root = env::temp_dir().join(format!("batik-stale-archive-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let dead = root.join(".batik-archive-999999-0.zip");
        let live = root.join(format!(".batik-archive-{}-0.zip", std::process::id()));
        fs::write(&dead, "half made").unwrap();
        fs::write(&live, "being made").unwrap();
        let _ = archive_temp(&root.join("out.zip"), "zip").unwrap();
        // A process that is gone cannot finish its archive: the file goes.
        assert!(!dead.exists());
        // The archive of a process that is still there is left alone.
        assert!(live.exists());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn a_name_that_leaves_the_place_is_not_unpacked() {
        assert!(entry_leaves_place("../escape.txt"));
        assert!(entry_leaves_place("sub/../../escape.txt"));
        assert!(entry_leaves_place("/etc/passwd"));
        assert!(!entry_leaves_place("sub/file.txt"));
        assert!(!entry_leaves_place("./sub/file.txt"));
        assert!(!entry_leaves_place("..hidden"));
    }

    #[test]
    fn the_totals_of_a_selection_are_counted_through_the_folders() {
        let root = env::temp_dir().join(format!("batik-usage-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("sub")).unwrap();
        fs::write(root.join("a.txt"), b"12345").unwrap();
        fs::write(root.join("sub/b.txt"), b"123").unwrap();
        // The folder that is picked out is not counted itself, only what
        // is in it.
        let json = cmd_usage(&[root.to_string_lossy().to_string()]).unwrap();
        assert!(json.contains("\"files\":2"), "{}", json);
        assert!(json.contains("\"folders\":1"), "{}", json);
        assert!(json.contains("\"size\":8"), "{}", json);
        // A file that is picked out is counted itself.
        let json = cmd_usage(&[root.join("a.txt").to_string_lossy().to_string()]).unwrap();
        assert!(json.contains("\"files\":1"), "{}", json);
        assert!(json.contains("\"folders\":0"), "{}", json);
        assert!(json.contains("\"size\":5"), "{}", json);
        // Nothing that is picked out, nothing to tell.
        let json = cmd_usage(&[]).unwrap();
        assert!(json.contains("\"files\":0"), "{}", json);
        assert!(json.contains("\"folders\":0"), "{}", json);
        assert!(json.contains("\"size\":0"), "{}", json);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn devices_of_different_drives_do_not_conflict() {
        assert!(devices_conflict(&[1, 2], &[2, 3]));
        assert!(devices_conflict(&[1], &[1]));
        assert!(!devices_conflict(&[1, 2], &[3, 4]));
        assert!(!devices_conflict(&[], &[1]));
    }

    #[test]
    fn overlapping_places_are_recognised_by_their_parts() {
        assert!(paths_overlap("/a/b/c.txt", "/a/b"));
        assert!(paths_overlap("/a/b", "/a/b"));
        assert!(!paths_overlap("/a/bc", "/a/b"));
        assert!(!paths_overlap("/a/b", "/a/c"));
    }

    #[test]
    fn a_forced_unit_may_share_a_drive_but_not_overlap_a_path() {
        let root = env::temp_dir().join(format!("batik-force-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        let first = root.join("first.txt");
        let second = root.join("second.txt");
        fs::write(&first, "a").unwrap();
        fs::write(&second, "b").unwrap();
        let first_text = first.to_string_lossy().into_owned();
        let second_text = second.to_string_lossy().into_owned();
        let dest_text = dest.to_string_lossy().into_owned();
        let mut active = std::collections::HashMap::new();
        active.insert(
            ("job".to_string(), 0),
            UnitWork {
                path: first_text.clone(),
                target: unit_target("copy", &dest_text, &first_text),
                devices: unit_devices("copy", &dest_text, &first_text),
            },
        );
        assert!(!unit_can_run(
            "copy",
            &dest_text,
            &second_text,
            &active,
            false
        ));
        assert!(unit_can_run(
            "copy",
            &dest_text,
            &second_text,
            &active,
            true
        ));
        let nested = first.join("child.txt");
        assert!(!unit_can_run(
            "delete",
            "",
            &nested.to_string_lossy(),
            &active,
            true
        ));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn the_key_of_a_translation_line_is_read() {
        assert_eq!(
            translation_key("        \"progress.queue\": \"{0} waiting\","),
            Some("progress.queue".to_string())
        );
        assert_eq!(translation_key("    }"), None);
        assert_eq!(translation_key("QtObject {"), None);
    }

    #[test]
    fn filesystem_devices_are_read_from_udisks() {
        let data = parse_udisks_info(
            "HintIgnore: false\nIdLabel: Data\nIdType: ntfs\nIdUsage: filesystem\nMountPoints:\n",
        );
        assert_eq!(data.label, "Data");
        assert_eq!(data.fstype, "ntfs");
        assert_eq!(data.usage, "filesystem");
        assert!(!data.ignore);
        assert!(data.has_filesystem());
        let swap = parse_udisks_info("IdType: swap\nIdUsage: other\n");
        assert!(!swap.has_filesystem());
        let old = parse_udisks_info("IdType: ext4\n");
        assert!(old.has_filesystem());
        let ignored = parse_udisks_info("HintIgnore: true\n");
        assert!(ignored.ignore);
        assert!(!ignored.has_filesystem());
    }

    #[test]
    fn a_saved_language_keeps_its_lines_and_gains_the_missing_ones() {
        let dir = env::temp_dir().join(format!("batik-lang-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("xx.qml");
        fs::write(
            &file,
            "import QtQuick\n\nQtObject {\n    readonly property var translations: {\n        \"a.one\": \"One\",\n        \"a.two\": \"Two\"\n    }\n}\n",
        )
        .unwrap();
        let values = vec![
            ("a.two".to_string(), "Zwei".to_string()),
            ("a.three".to_string(), "Drei".to_string()),
        ];
        let json = cmd_lang_save(&file.to_string_lossy(), &values).unwrap();
        assert!(json.contains("\"saved\":2"), "{}", json);
        let text = fs::read_to_string(&file).unwrap();
        assert!(text.contains("\"a.one\": \"One\","), "{}", text);
        assert!(text.contains("\"a.two\": \"Zwei\","), "{}", text);
        assert!(text.contains("\"a.three\": \"Drei\""), "{}", text);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn archive_add_creates_and_updates_entries() {
        for format in ["zip", "tar.gz"] {
            let root = env::temp_dir().join(format!(
                "batik-archive-add-{}-{}",
                format.replace('.', "-"),
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&root);
            let source = root.join("source");
            fs::create_dir_all(&source).unwrap();
            let a = source.join("a.txt");
            let b = source.join("b.txt");
            fs::write(&a, "old a").unwrap();
            fs::write(&b, "keep b").unwrap();
            let archive = root.join(format!("test.{}", format));
            cmd_compress(
                &[
                    a.to_string_lossy().to_string(),
                    b.to_string_lossy().to_string(),
                ],
                format,
                &archive.to_string_lossy(),
            )
            .unwrap();
            fs::write(&a, "new a").unwrap();
            let c = source.join("c.txt");
            fs::write(&c, "added c").unwrap();
            cmd_archive_add_with_password(
                &archive.to_string_lossy(),
                &[a.to_string_lossy().to_string(), c.to_string_lossy().to_string()],
                None,
            )
            .unwrap();
            let dest = root.join("dest");
            fs::create_dir_all(&dest).unwrap();
            cmd_extract_to_with_password(
                &archive.to_string_lossy(),
                &dest.to_string_lossy(),
                None,
                &[],
            )
            .unwrap();
            assert_eq!(fs::read_to_string(dest.join("a.txt")).unwrap(), "new a");
            assert_eq!(fs::read_to_string(dest.join("b.txt")).unwrap(), "keep b");
            assert_eq!(fs::read_to_string(dest.join("c.txt")).unwrap(), "added c");
            let _ = fs::remove_dir_all(&root);
        }
    }

    #[test]
    fn archive_rename_and_delete_change_only_what_was_named() {
        let root = env::temp_dir().join(format!("batik-archive-edit-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let source = root.join("source");
        fs::create_dir_all(source.join("dir")).unwrap();
        fs::write(source.join("dir/a.txt"), "a").unwrap();
        fs::write(source.join("dir/b.txt"), "b").unwrap();
        fs::write(source.join("top.txt"), "top").unwrap();
        let archive = root.join("test.zip");
        cmd_compress(
            &[
                source.join("dir").to_string_lossy().to_string(),
                source.join("top.txt").to_string_lossy().to_string(),
            ],
            "zip",
            &archive.to_string_lossy(),
        )
        .unwrap();
        cmd_archive_rename_with_password(
            &archive.to_string_lossy(),
            "dir/a.txt",
            "dir/c.txt",
            None,
        )
        .unwrap();
        assert!(cmd_archive_rename_with_password(
            &archive.to_string_lossy(),
            "dir/c.txt",
            "../escape.txt",
            None,
        )
        .is_err());
        cmd_archive_rename_with_password(
            &archive.to_string_lossy(),
            "dir/",
            "folder/",
            None,
        )
        .unwrap();
        cmd_archive_delete_with_password(
            &archive.to_string_lossy(),
            &[
                "folder/b.txt".to_string(),
                "top.txt".to_string(),
            ],
            None,
        )
        .unwrap();
        let dest = root.join("dest");
        fs::create_dir_all(&dest).unwrap();
        cmd_extract_to_with_password(
            &archive.to_string_lossy(),
            &dest.to_string_lossy(),
            None,
            &[],
        )
        .unwrap();
        assert!(!dest.join("top.txt").exists());
        assert!(!dest.join("dir").exists());
        assert_eq!(fs::read_to_string(dest.join("folder/c.txt")).unwrap(), "a");
        assert!(!dest.join("folder/b.txt").exists());
        cmd_archive_delete_with_password(
            &archive.to_string_lossy(),
            &["folder/c.txt".to_string()],
            None,
        )
        .unwrap();
        let empty = cmd_archive_list_with_password(&archive.to_string_lossy(), None).unwrap();
        assert!(empty.contains("\"count\":0"), "{}", empty);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn queue_copy_can_be_undone_and_finished() {
        let root = env::temp_dir().join(format!("batik-undo-copy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let work = root.join("work");
        fs::create_dir_all(work.join("dest")).unwrap();
        let src = work.join("src.txt");
        let dest = work.join("dest/src.txt");
        fs::write(&src, "new").unwrap();
        fs::write(&dest, "old").unwrap();
        let manifest = undo_manifest_path(&root, "copy1", 0);
        cmd_copy_impl(
            &src.to_string_lossy(),
            &work.join("dest").to_string_lossy(),
            true,
            Some(&manifest),
        )
        .unwrap();
        assert_eq!(fs::read_to_string(&dest).unwrap(), "new");
        undo_job(&root, "copy1").unwrap();
        assert_eq!(fs::read_to_string(&dest).unwrap(), "old");
        assert_eq!(fs::read_to_string(&src).unwrap(), "new");

        let manifest = undo_manifest_path(&root, "copy2", 0);
        cmd_copy_impl(
            &src.to_string_lossy(),
            &work.join("dest").to_string_lossy(),
            true,
            Some(&manifest),
        )
        .unwrap();
        finish_job_undo(&root, "copy2").unwrap();
        assert_eq!(fs::read_to_string(&dest).unwrap(), "new");
        let names: Vec<String> = fs::read_dir(work.join("dest"))
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().to_string())
            .collect();
        assert_eq!(names, vec!["src.txt"]);
        assert!(!root.join("undo").exists());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn queue_merged_copy_and_move_can_be_undone() {
        let root = env::temp_dir().join(format!("batik-undo-merge-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let work = root.join("work");
        let src = work.join("source");
        let dest = work.join("dest/source");
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(&dest).unwrap();
        fs::write(src.join("same.txt"), "new same").unwrap();
        fs::write(src.join("added.txt"), "added").unwrap();
        fs::write(dest.join("same.txt"), "old same").unwrap();
        fs::write(dest.join("kept.txt"), "kept").unwrap();

        let manifest = undo_manifest_path(&root, "merge-copy", 0);
        cmd_copy_impl(
            &src.to_string_lossy(),
            &work.join("dest").to_string_lossy(),
            true,
            Some(&manifest),
        )
        .unwrap();
        assert_eq!(fs::read_to_string(dest.join("same.txt")).unwrap(), "new same");
        assert_eq!(fs::read_to_string(dest.join("added.txt")).unwrap(), "added");
        undo_job(&root, "merge-copy").unwrap();
        assert_eq!(fs::read_to_string(dest.join("same.txt")).unwrap(), "old same");
        assert_eq!(fs::read_to_string(dest.join("kept.txt")).unwrap(), "kept");
        assert!(!dest.join("added.txt").exists());
        assert!(src.exists());

        let manifest = undo_manifest_path(&root, "merge-move", 0);
        cmd_move_impl(
            &src.to_string_lossy(),
            &work.join("dest").to_string_lossy(),
            true,
            Some(&manifest),
        )
        .unwrap();
        assert!(!src.exists());
        assert_eq!(fs::read_to_string(dest.join("same.txt")).unwrap(), "new same");
        undo_job(&root, "merge-move").unwrap();
        assert_eq!(fs::read_to_string(dest.join("same.txt")).unwrap(), "old same");
        assert!(!dest.join("added.txt").exists());
        assert_eq!(fs::read_to_string(src.join("same.txt")).unwrap(), "new same");
        assert_eq!(fs::read_to_string(src.join("added.txt")).unwrap(), "added");

        let manifest = undo_manifest_path(&root, "move-finish", 0);
        cmd_move_impl(
            &src.to_string_lossy(),
            &work.join("dest").to_string_lossy(),
            true,
            Some(&manifest),
        )
        .unwrap();
        finish_job_undo(&root, "move-finish").unwrap();
        assert!(!src.exists());
        assert_eq!(fs::read_to_string(dest.join("same.txt")).unwrap(), "new same");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn queue_delete_is_held_for_undo_or_finished() {
        let root = env::temp_dir().join(format!("batik-undo-delete-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let work = root.join("work");
        fs::create_dir_all(work.join("folder/sub")).unwrap();
        fs::write(work.join("folder/sub/a.txt"), "a").unwrap();
        let target = work.join("folder");

        let manifest = undo_manifest_path(&root, "del1", 0);
        cmd_delete_impl(&target.to_string_lossy(), Some(&manifest)).unwrap();
        assert!(!target.exists());
        undo_job(&root, "del1").unwrap();
        assert_eq!(fs::read_to_string(target.join("sub/a.txt")).unwrap(), "a");

        let manifest = undo_manifest_path(&root, "del2", 0);
        cmd_delete_impl(&target.to_string_lossy(), Some(&manifest)).unwrap();
        assert!(!target.exists());
        finish_job_undo(&root, "del2").unwrap();
        assert!(!target.exists());
        let names: Vec<String> = fs::read_dir(&work)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().to_string())
            .collect();
        assert!(names.is_empty(), "{:?}", names);
        assert!(!root.join("undo").exists());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn queue_order_keeps_dragged_jobs_ahead_and_appends_new_ones() {
        let root = env::temp_dir().join(format!("batik-order-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(jobs_queue(&root)).unwrap();
        for (id, name) in [
            ("0001-1", "a.txt"),
            ("0002-2", "b.txt"),
            ("0003-3", "c.txt"),
        ] {
            let dir = jobs_queue(&root).join(id);
            fs::create_dir_all(&dir).unwrap();
            fs::write(dir.join("kind"), "copy\n").unwrap();
            fs::write(dir.join("destination"), root.to_string_lossy().as_bytes()).unwrap();
            let mut paths = name.as_bytes().to_vec();
            paths.push(0);
            fs::write(dir.join("paths"), paths).unwrap();
        }
        let before: Vec<String> = queued_jobs(&root).into_iter().map(|job| job.id).collect();
        assert_eq!(before, vec!["0001-1", "0002-2", "0003-3"]);

        write_queue_order(
            &root,
            &[
                "0003-3".to_string(),
                "0001-1".to_string(),
                "0002-2".to_string(),
                "0003-3".to_string(),
                "../bad".to_string(),
            ],
        )
        .unwrap();
        let after: Vec<String> = queued_jobs(&root).into_iter().map(|job| job.id).collect();
        assert_eq!(after, vec!["0003-3", "0001-1", "0002-2"]);

        let extra = jobs_queue(&root).join("0004-4");
        fs::create_dir_all(&extra).unwrap();
        fs::write(extra.join("kind"), "delete\n").unwrap();
        fs::write(extra.join("paths"), "d.txt\0").unwrap();
        append_queue_order(&root, "0004-4").unwrap();
        let ids: Vec<String> = queued_jobs(&root).into_iter().map(|job| job.id).collect();
        assert_eq!(ids, vec!["0003-3", "0001-1", "0002-2", "0004-4"]);

        let order = read_queue_order(&root);
        assert_eq!(
            queue_order_cmp(&order, "active", "0003-3"),
            std::cmp::Ordering::Less
        );
        assert_eq!(
            queue_order_cmp(&order, "0004-4", "0003-3"),
            std::cmp::Ordering::Greater
        );

        let marker = cancel_marker_path(&root, "0002-2");
        write_private_file(&marker, "").unwrap();
        assert!(marker.exists());
        fs::remove_file(&marker).unwrap();
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn queue_status_carries_the_pause_flag() {
        let text = "{\"running\":true,\"queue\":[]}";
        let paused = with_paused_flag(text, true);
        assert!(paused.starts_with("{\"paused\":true,\"running\":true"));
        let running = with_paused_flag(text, false);
        assert!(running.starts_with("{\"paused\":false,\"running\":true"));
        assert_eq!(with_paused_flag("", true), "");
    }
}
