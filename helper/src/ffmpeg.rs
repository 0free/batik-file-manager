//! The ffmpeg tools that read the videos, tell their length and make their
//! pictures.
//!
//! The tools of the system are used when they run, and preferred: they
//! come from the user's own system, with its own updates. When the
//! system's copy is broken (its libraries are missing) or it is not there
//! at all, the app keeps a private copy in `~/.local/share/batik/ffmpeg`,
//! which it can download itself, and that copy is used only as a fallback.
//! The private build's checksum is checked against the publisher's site
//! before it is kept, but that check comes from the same origin as the
//! build, so a downloaded copy must never shadow a working system tool.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::Command;

/// The address of the portable build that the app downloads. The build holds
/// `ffmpeg`, `ffprobe` and more, needs no libraries and runs everywhere.
pub const DOWNLOAD_URL: &str =
    "https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz";

/// The folder of the private copy.
pub fn dir() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_default();
    if home.is_empty() {
        return PathBuf::from(".local/share/batik/ffmpeg");
    }
    PathBuf::from(home)
        .join(".local")
        .join("share")
        .join("batik")
        .join("ffmpeg")
}

/// Test that a tool really runs. A copy whose libraries are missing only
/// looks like a program until it is started: it is started, cannot be
/// loaded and leaves at once with a failure. So both the start and the
/// answer of the program have to be good.
fn runs(program: &str) -> bool {
    matches!(
        Command::new(program).arg("-version").output(),
        Ok(result) if result.status.success()
    )
}

/// Find a tool. The system's copy comes first, the private copy only when
/// the system's does not run. The answer holds the program to run and
/// whether it is the private copy. When neither runs, the error says what
/// is wrong with the system's copy.
pub fn resolve(name: &str) -> Result<(String, bool), String> {
    if runs(name) {
        return Ok((name.to_string(), false));
    }
    // A private copy is only a fallback: it is used when the system's
    // tool cannot be started or is not there at all.
    let local = dir().join(name);
    if local.exists() && runs(&local.to_string_lossy()) {
        return Ok((local.to_string_lossy().to_string(), true));
    }
    // The program could not be started: it is either not there or its
    // libraries are missing. The two are told apart for the message.
    match Command::new(name).arg("-version").output() {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            Err(format!("no {} was found on this system", name))
        }
        Err(error) => Err(format!("the system's {} does not run: {}", name, error)),
        Ok(result) => {
            // It was started but left at once: the reason stands in its
            // error output (a library that is missing, most of the time).
            let reason = crate::last_line(&String::from_utf8_lossy(&result.stderr));
            if reason.is_empty() {
                Err(format!("the system's {} does not run", name))
            } else {
                Err(format!("the system's {} does not run: {}", name, reason))
            }
        }
    }
}

/// What the state of the tools is. The interface asks for it before it
/// opens a video, so that it can offer the download of a private copy when
/// the system's tools do not work.
pub fn status_json() -> String {
    let local = dir().join("ffmpeg");
    let local_ok = local.exists() && runs(&local.to_string_lossy());
    let (state, error) = match Command::new("ffmpeg").arg("-version").output() {
        Ok(result) if result.status.success() => ("ok", String::new()),
        Ok(result) => (
            "broken",
            crate::last_line(&String::from_utf8_lossy(&result.stderr)),
        ),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            ("missing", String::new())
        }
        Err(error) => ("broken", format!("{}", error)),
    };
    let error_json = crate::jstr(&error);
    format!(
        "{{\"ok\":true,\"system\":\"{}\",\"error\":{},\"local\":{},\"dir\":{}}}",
        state,
        error_json,
        local_ok,
        crate::jstr(&dir().to_string_lossy())
    )
}

/// Download the portable build with the tools of the system (curl, the
/// program that also brings the packages of the system). The file is big,
/// so the interface runs this command in a process of its own.
pub fn download(dest: &str) -> Result<String, String> {
    let destination = PathBuf::from(dest);
    let parent = destination.parent().unwrap_or_else(|| std::path::Path::new("."));
    fs::create_dir_all(parent).map_err(|e| format!("{}: {}", parent.display(), e))?;
    let temp = crate::sibling_temp(&destination, "download")?;
    let md5_temp = crate::sibling_temp(&destination.with_extension("md5"), "download")?;
    let result = (|| -> Result<(), String> {
        let fetched = Command::new("curl")
            .args([
                "-fL",
                "--retry",
                "2",
                "--proto",
                "=https",
                "--proto-redir",
                "=https",
                "-o",
            ])
            .arg(&temp)
            .arg(DOWNLOAD_URL)
            .output()
            .map_err(|e| format!("curl error: {}", e))?;
        if !fetched.status.success() || fs::metadata(&temp).is_err() {
            let why = crate::last_line(&String::from_utf8_lossy(&fetched.stderr));
            return Err(if why.is_empty() {
                "the download did not come through".to_string()
            } else {
                why
            });
        }
        // The address of the build is HTTPS, but the file that comes over it
        // must still be the one that was published. The site gives an MD5
        // for its builds; it is fetched over the same connection and the
        // downloaded file is checked against it before it is kept.
        let md5_url = format!("{}.md5", DOWNLOAD_URL);
        let sums = Command::new("curl")
            .args([
                "-fL",
                "--retry",
                "2",
                "--proto",
                "=https",
                "--proto-redir",
                "=https",
                "-o",
            ])
            .arg(&md5_temp)
            .arg(&md5_url)
            .output()
            .map_err(|e| format!("curl error: {}", e))?;
        if !sums.status.success() {
            let why = crate::last_line(&String::from_utf8_lossy(&sums.stderr));
            return Err(if why.is_empty() {
                "the checksum of the build did not come through".to_string()
            } else {
                why
            });
        }
        let expected = fs::read_to_string(&md5_temp)
            .map_err(|e| format!("{}: {}", md5_temp.display(), e))?
            .split_whitespace()
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();
        if expected.len() != 32 || !expected.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("the published checksum of the build cannot be read".into());
        }
        let checked = Command::new("md5sum")
            .arg(&temp)
            .output()
            .map_err(|e| format!("md5sum error: {}", e))?;
        if !checked.status.success() {
            return Err("the checksum of the build cannot be made".into());
        }
        let actual = String::from_utf8_lossy(&checked.stdout)
            .split_whitespace()
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();
        if actual != expected {
            return Err("the downloaded build does not have the published checksum".into());
        }
        fs::rename(&temp, &destination).map_err(|e| format!("{}: {}", destination.display(), e))
    })();
    let _ = fs::remove_file(&temp);
    let _ = fs::remove_file(&md5_temp);
    result?;
    Ok(format!("{{\"ok\":true,\"path\":{}}}", crate::jstr(dest)))
}

/// Take the private copy out of the downloaded build: the archive is unpacked
/// into a folder of its own, `ffmpeg` and `ffprobe` are taken out, made
/// runnable and kept in the folder of the private copy. The rest is thrown
/// away.
pub fn install(tarball: &str) -> Result<String, String> {
    let archive = PathBuf::from(tarball);
    if !archive.exists() {
        return Err(format!("{} is not there", tarball));
    }
    let room = dir();
    fs::create_dir_all(&room).map_err(|e| format!("{}: {}", room.display(), e))?;
    // A planted link or file at "incoming" must not send the unpacking
    // anywhere: a link is unlinked itself (remove_file never follows
    // it), a real folder is emptied, then a fresh folder is made.
    let incoming = room.join("incoming");
    match fs::symlink_metadata(&incoming) {
        Ok(meta) if meta.file_type().is_symlink() || !meta.is_dir() => {
            let _ = fs::remove_file(&incoming);
        }
        Ok(_) => {
            let _ = fs::remove_dir_all(&incoming);
        }
        Err(_) => {}
    }
    fs::create_dir_all(&incoming).map_err(|e| format!("{}: {}", incoming.display(), e))?;
    if crate::archive_has_links(&archive, "tar.xz")? {
        let _ = fs::remove_dir_all(&incoming);
        return Err("the downloaded build holds a link, it is not unpacked".into());
    }
    let unpack = Command::new("tar")
        .args([
            "-xJf",
            tarball,
            "--no-same-owner",
            "--no-same-permissions",
            "-C",
        ])
        .arg(&incoming)
        .output()
        .map_err(|e| format!("tar error: {}", e))?;
    if !unpack.status.success() {
        let why = crate::last_line(&String::from_utf8_lossy(&unpack.stderr));
        let _ = fs::remove_dir_all(&incoming);
        return Err(if why.is_empty() {
            "the build could not be unpacked".to_string()
        } else {
            why
        });
    }
    // The build unpacks into a folder whose name holds the version, the
    // tools are found by walking what came out.
    let mut taken: Vec<PathBuf> = Vec::new();
    walk_for_tools(&incoming, &mut taken);
    let mut installed: Vec<String> = Vec::new();
    for tool in taken {
        let name = tool.file_name().unwrap_or_default().to_string_lossy();
        let target = room.join(&*name);
        // Never copy through a planted link at the target: unlink what
        // is there first (a link itself, not its target), then copy.
        if fs::symlink_metadata(&target).is_ok() {
            let _ = fs::remove_file(&target);
        }
        fs::copy(&tool, &target).map_err(|e| format!("{}: {}", tool.display(), e))?;
        // The program must be runnable for everyone.
        let _ = fs::set_permissions(
            &target,
            fs::Permissions::from_mode(0o755),
        );
        installed.push(target.to_string_lossy().to_string());
    }
    let _ = fs::remove_dir_all(&incoming);
    let _ = fs::remove_file(&archive);
    if !installed.is_empty() && runs(&room.join("ffmpeg").to_string_lossy()) {
        let list: Vec<String> = installed
            .iter()
            .map(|p| crate::jstr(p))
            .collect();
        Ok(format!(
            "{{\"ok\":true,\"tools\":[{}],\"dir\":{}}}",
            list.join(","),
            crate::jstr(&room.to_string_lossy())
        ))
    } else {
        Err("the private copy does not run after it was installed".to_string())
    }
}

/// Collect every `ffmpeg` and `ffprobe` under the folder. A link is not
/// followed: a link that leads back to a folder above would walk the same
/// tree for ever, and a tool is never reached through a link of somebody
/// else's folder.
fn walk_for_tools(dir: &PathBuf, out: &mut Vec<PathBuf>) {
    walk_for_tools_at(dir, out, 0);
}

fn walk_for_tools_at(dir: &PathBuf, out: &mut Vec<PathBuf>, depth: usize) {
    if depth > 32 {
        return;
    }
    if let Ok(entries) = fs::read_dir(dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            let kind = entry.file_type();
            let is_dir = kind.as_ref().map(|kind| kind.is_dir()).unwrap_or(false);
            let is_file = kind.as_ref().map(|kind| kind.is_file()).unwrap_or(false);
            if is_dir {
                walk_for_tools_at(&path, out, depth + 1);
            } else if is_file {
                let name = path.file_name().unwrap_or_default().to_string_lossy();
                if name == "ffmpeg" || name == "ffprobe" {
                    out.push(path);
                }
            }
        }
    }
}
