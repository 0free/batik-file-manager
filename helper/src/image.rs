//! Changing the pictures of the folder: turning them, mirroring them and
//! cutting a part out of them.
//!
//! The work is done by ffmpeg, the same tool that shows the videos. The
//! original is never touched until the user saves: the preview is written to
//! the cache, and the save is written beside the original and moved over it
//! only when it is complete.

use std::fs;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::{entry_exists, ffmpeg, jstr, last_line, media};

static NEXT: AtomicU64 = AtomicU64::new(0);
static LAST_STALE_CHECK: AtomicU64 = AtomicU64::new(0);

#[derive(Clone, Copy, Debug, PartialEq)]
enum Op {
    RotateRight,
    RotateLeft,
    FlipHorizontal,
    FlipVertical,
    Crop {
        x: f64,
        y: f64,
        width: f64,
        height: f64,
    },
}

/// The formats the editor can write without asking another program. Other
/// pictures are opened in the editor of the desktop instead.
pub fn can_edit(path: &str) -> bool {
    matches!(
        extension(path).as_str(),
        "png" | "jpg" | "jpeg" | "webp" | "bmp"
    )
}

fn extension(path: &str) -> String {
    Path::new(path)
        .extension()
        .map(|ext| ext.to_string_lossy().to_lowercase())
        .unwrap_or_default()
}

fn number(text: &str, what: &str) -> Result<f64, String> {
    let value = text
        .trim()
        .parse::<f64>()
        .map_err(|_| format!("the {} of the cut is not a number", what))?;
    if !value.is_finite() {
        return Err(format!("the {} of the cut is not a number", what));
    }
    Ok(value)
}

fn parse(spec: &str) -> Result<Vec<Op>, String> {
    let mut ops = Vec::new();
    for token in spec.split(';') {
        let token = token.trim();
        if token.is_empty() {
            continue;
        }
        let op = match token {
            "r1" => Op::RotateRight,
            "r2" => Op::RotateLeft,
            "fh" => Op::FlipHorizontal,
            "fv" => Op::FlipVertical,
            _ if token.starts_with('c') => {
                let parts: Vec<&str> = token[1..].split(',').collect();
                if parts.len() != 4 {
                    return Err("a cut needs a place and a size".into());
                }
                let x = number(parts[0], "place across")?;
                let y = number(parts[1], "place down")?;
                let width = number(parts[2], "width")?;
                let height = number(parts[3], "height")?;
                if x < -0.0001 || y < -0.0001 || width <= 0.0 || height <= 0.0 {
                    return Err("the cut lies outside the picture".into());
                }
                let x = x.max(0.0);
                let y = y.max(0.0);
                let width = width.min(1.0 - x);
                let height = height.min(1.0 - y);
                if width < 0.001 || height < 0.001 {
                    return Err("the cut is too small".into());
                }
                Op::Crop {
                    x,
                    y,
                    width,
                    height,
                }
            }
            _ => return Err(format!("unknown change: {}", token)),
        };
        ops.push(op);
    }
    if ops.is_empty() {
        return Err("there is no change to make".into());
    }
    Ok(ops)
}

fn filter_chain(ops: &[Op]) -> String {
    let mut parts = Vec::new();
    for op in ops {
        match op {
            Op::RotateRight => parts.push("transpose=1".to_string()),
            Op::RotateLeft => parts.push("transpose=2".to_string()),
            Op::FlipHorizontal => parts.push("hflip".to_string()),
            Op::FlipVertical => parts.push("vflip".to_string()),
            Op::Crop {
                x,
                y,
                width,
                height,
            } => {
                // The sides are made even, so that every encoder is content
                // with the picture. The place is rounded down for the same
                // reason, and the width never reaches beyond the frame.
                parts.push(format!(
                    "crop=max(2\\,trunc(iw*{w}/2)*2):max(2\\,trunc(ih*{h}/2)*2):trunc(iw*{x}/2)*2:trunc(ih*{y}/2)*2",
                    x = x,
                    y = y,
                    w = width,
                    h = height,
                ));
            }
        }
    }
    parts.join(",")
}

fn cache_dir() -> PathBuf {
    if let Ok(dir) = std::env::var("XDG_CACHE_HOME") {
        if !dir.is_empty() {
            return PathBuf::from(dir).join("batik");
        }
    }
    let home = std::env::var("HOME").unwrap_or_default();
    if home.is_empty() {
        return PathBuf::from(".cache").join("batik");
    }
    PathBuf::from(home).join(".cache").join("batik")
}

fn our_prefix() -> String {
    "image-edit-".to_string()
}

/// A picture must be a plain file. A link to one is followed, but a folder or
/// a pipe is refused: the writer would wait on a pipe for ever and the helper
/// would not answer again.
fn plain_file(path: &Path) -> Result<(), String> {
    let meta = fs::metadata(path).map_err(|error| format!("{}: {}", path.display(), error))?;
    if !meta.is_file() {
        return Err("this is not a picture file".into());
    }
    Ok(())
}

/// Make an empty file that only the user may read. A picture that is changed
/// holds what was in the original, so the working copy must not be open to
/// others for a moment, and a link that lies in the way must not lead the
/// writer to another file.
fn make_private(path: &Path) -> Result<(), String> {
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
        .map(|_| ())
        .map_err(|error| format!("the working copy could not be made: {}", error))
}

/// Remove a preview of this program, when it is really one of ours.
fn remove_preview(path: &str) {
    let file = Path::new(path);
    let in_cache = file
        .parent()
        .and_then(|parent| parent.to_str())
        .map(|parent| Path::new(parent) == cache_dir())
        .unwrap_or(false);
    let named = file
        .file_name()
        .map(|name| name.to_string_lossy().starts_with(&our_prefix()))
        .unwrap_or(false);
    if in_cache && named {
        let _ = fs::remove_file(file);
    }
}

/// Remove previews that were left behind by a program that ended without
/// closing its editor. They are of no use to anyone now. The folder is looked
/// at a few times an hour at most, so that a picture that is being changed
/// does not pay for it again and again.
fn remove_stale_previews() {
    let now = SystemTime::now();
    let now_ms = now
        .duration_since(UNIX_EPOCH)
        .map(|time| time.as_millis() as u64)
        .unwrap_or(0);
    let last = LAST_STALE_CHECK.swap(now_ms, Ordering::Relaxed);
    if now_ms.saturating_sub(last) < 15 * 60 * 1000 {
        return;
    }
    let dir = cache_dir();
    let Ok(list) = fs::read_dir(&dir) else {
        return;
    };
    for item in list.flatten() {
        let name = item.file_name().to_string_lossy().to_string();
        if !name.starts_with("image-edit-") {
            continue;
        }
        let old = item
            .metadata()
            .and_then(|meta| meta.modified())
            .ok()
            .and_then(|time| now.duration_since(time).ok())
            .map(|age| age.as_secs() > 6 * 60 * 60)
            .unwrap_or(false);
        if old {
            let _ = fs::remove_file(item.path());
        }
    }
}

fn preview_path() -> PathBuf {
    let count = NEXT.fetch_add(1, Ordering::Relaxed);
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|time| time.as_millis())
        .unwrap_or(0);
    cache_dir().join(format!(
        "{}{}-{}-{}.png",
        our_prefix(),
        std::process::id(),
        stamp,
        count
    ))
}

fn run_ffmpeg(
    source: &str,
    chain: &str,
    output: &Path,
    quality: &[&str],
    one_frame: bool,
) -> Result<(), String> {
    let (program, _) = ffmpeg::resolve("ffmpeg")?;
    let mut command = Command::new(&program);
    command
        .arg("-hide_banner")
        .arg("-loglevel")
        .arg("error")
        .arg("-nostdin")
        .arg("-y")
        .arg("-i")
        .arg(source)
        .arg("-vf")
        .arg(chain)
        // The old picture may carry a direction in its metadata. The change
        // is written into the pixels, so the direction would turn it twice.
        .arg("-map_metadata")
        .arg("-1")
        .arg("-an")
        .arg("-sn")
        .arg("-dn");
    if one_frame {
        command.arg("-frames:v").arg("1");
    }
    for option in quality {
        command.arg(option);
    }
    command.arg(output);
    let result = command
        .output()
        .map_err(|error| format!("ffmpeg could not be started: {}", error))?;
    if !result.status.success() {
        let reason = last_line(&String::from_utf8_lossy(&result.stderr));
        return Err(if reason.is_empty() {
            "the picture could not be changed".into()
        } else {
            reason
        });
    }
    Ok(())
}

/// Make a small copy of the picture with the changes, so that the editor can
/// show them at once. The preview of the change before it is thrown away, so
/// that a long editing session does not fill the cache.
pub fn preview(source: &str, spec: &str, before: &str) -> Result<String, String> {
    if !entry_exists(Path::new(source)) {
        return Err(crate::missing_message(Path::new(source)));
    }
    plain_file(Path::new(source))?;
    if !can_edit(source) {
        return Err("this kind of picture cannot be changed here".into());
    }
    let ops = if spec.trim().is_empty() {
        Vec::new()
    } else {
        parse(spec)?
    };
    let changes = filter_chain(&ops);
    let size = "scale=min(1920\\,iw):min(1920\\,ih):force_original_aspect_ratio=decrease";
    let chain = if changes.is_empty() {
        size.to_string()
    } else {
        format!("{},{}", changes, size)
    };
    let dir = cache_dir();
    fs::create_dir_all(&dir)
        .map_err(|error| format!("the cache folder could not be made: {}", error))?;
    // The preview holds what is in the picture, so only the user may read the
    // folder and the copies in it.
    let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
    remove_stale_previews();
    let output = preview_path();
    if let Err(error) = make_private(&output) {
        return Err(error);
    }
    if let Err(error) = run_ffmpeg(source, &chain, &output, &[], true) {
        let _ = fs::remove_file(&output);
        return Err(error);
    }
    if !before.is_empty() {
        remove_preview(before);
    }
    let size = fs::metadata(&output).map(|meta| meta.len()).unwrap_or(0);
    let info = media::probe(&output, "png", size).unwrap_or_default();
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"width\":{},\"height\":{}}}",
        jstr(&output.to_string_lossy()),
        info.width,
        info.height
    ))
}

/// Write the changed picture over the original. The new picture is written
/// beside the old one and only takes its place when it is complete, so a
/// failure in the middle leaves the old picture as it was.
pub fn save(source: &str, spec: &str) -> Result<String, String> {
    let original = Path::new(source);
    if !entry_exists(original) {
        return Err(crate::missing_message(original));
    }
    if !can_edit(source) {
        return Err("this kind of picture cannot be changed here".into());
    }
    let ops = parse(spec)?;
    let chain = filter_chain(&ops);
    // A link is followed: the picture it points at is the one that changes.
    let target = fs::canonicalize(original)
        .map_err(|error| format!("the picture could not be found: {}", error))?;
    plain_file(&target)?;
    // The kind of the real file decides the kind of the result: a link
    // may point at a picture of another kind than its own name says.
    let ext = extension(&target.to_string_lossy());
    let parent = target
        .parent()
        .ok_or_else(|| "the picture has no folder".to_string())?;
    let count = NEXT.fetch_add(1, Ordering::Relaxed);
    let name = target
        .file_name()
        .map(|name| name.to_string_lossy().to_string())
        .unwrap_or_else(|| "picture".into());
    let temp = parent.join(format!(
        ".{}.batik-{}-{}.{}",
        name,
        std::process::id(),
        count,
        ext
    ));
    let quality: Vec<&str> = match ext.as_str() {
        "jpg" | "jpeg" => vec!["-q:v", "2"],
        "webp" => vec!["-quality", "90"],
        "png" => vec!["-compression_level", "6"],
        _ => Vec::new(),
    };
    // The working copy is made by us, not by the writer, so that it is only
    // open to the user and so that a link in its place cannot lead the
    // writer to a file that must not be changed.
    if let Err(error) = make_private(&temp) {
        return Err(error);
    }
    let result = run_ffmpeg(&target.to_string_lossy(), &chain, &temp, &quality, false);
    if let Err(error) = result {
        let _ = fs::remove_file(&temp);
        return Err(error);
    }
    if !temp.exists() {
        return Err("the new picture was not made".into());
    }
    // The new picture takes the rights of the old one, so that a picture
    // that only the user may read stays that way.
    if let Ok(meta) = fs::metadata(&target) {
        let _ = fs::set_permissions(&temp, meta.permissions());
    }
    if let Err(error) = fs::rename(&temp, &target) {
        let _ = fs::remove_file(&temp);
        return Err(format!(
            "the picture could not take the place of the old one: {}",
            error
        ));
    }
    let size = fs::metadata(&target).map(|meta| meta.len()).unwrap_or(0);
    let info = media::probe(&target, &ext, size).unwrap_or_default();
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"width\":{},\"height\":{}}}",
        jstr(&target.to_string_lossy()),
        info.width,
        info.height
    ))
}

/// Throw a preview of this program away.
pub fn clean(before: &str) -> Result<String, String> {
    remove_preview(before);
    Ok("{\"ok\":true}".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn turns_and_mirrors() {
        assert_eq!(
            filter_chain(&parse("r1;r2;fh;fv").unwrap()),
            "transpose=1,transpose=2,hflip,vflip"
        );
    }

    #[test]
    fn a_cut_is_kept_inside_the_picture() {
        let ops = parse("c0.1,0.2,0.9,0.9").unwrap();
        match ops[0] {
            Op::Crop {
                x,
                y,
                width,
                height,
            } => {
                assert!((x - 0.1).abs() < 1e-9);
                assert!((y - 0.2).abs() < 1e-9);
                assert!((width - 0.9).abs() < 1e-9);
                assert!((height - 0.8).abs() < 1e-9);
            }
            _ => panic!("not a cut"),
        }
    }

    #[test]
    fn a_bad_change_is_refused() {
        assert!(parse("").is_err());
        assert!(parse("nope").is_err());
        assert!(parse("c0,0,0,1").is_err());
        assert!(parse("c0,0,1,1;bad").is_err());
        assert!(parse("c0.9,0,0.2,1").is_ok());
    }

    #[test]
    fn only_pictures_with_a_writer_are_edited() {
        assert!(can_edit("photo.JPG"));
        assert!(can_edit("/tmp/a.webp"));
        assert!(!can_edit("/tmp/a.svg"));
        assert!(!can_edit("/tmp/a.gif"));
        assert!(!can_edit("/tmp/noext"));
    }
}
