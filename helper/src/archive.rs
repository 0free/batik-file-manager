// The reading of the archives.
//
// The names of the files in an archive are read with the tools of the
// system: unzip for the archives of zip, tar for the archives of tar and
// 7z for the rest. The tools are told to list the archive and not to
// unpack it, so that nothing is written while an archive is read.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::UNIX_EPOCH;

use crate::{
    jbool, jstr, last_line, local_time_string, output_capped, tool_exists, tool_path, LISTING_CAP,
};

/// One file that is inside an archive.
pub(crate) struct ArchiveEntry {
    /// The name of the file in the archive. A folder is ended with a "/".
    pub(crate) name: String,
    /// The size of the file in bytes.
    pub(crate) size: u64,
    /// Is it a folder?
    pub(crate) dir: bool,
    /// The time of the last change, as "YYYY-MM-DD HH:MM".
    pub(crate) date: String,
}

impl ArchiveEntry {
    pub(crate) fn to_json(&self) -> String {
        format!(
            "{{\"name\":{},\"size\":{},\"dir\":{},\"date\":{}}}",
            jstr(&self.name),
            self.size,
            jbool(self.dir),
            jstr(&self.date)
        )
    }
}

/// Add the folders that are only known through the paths of the files in
/// them. Many zip writers leave out the rows of the folders themselves; the
/// viewer still needs them to show the folder icon and the name of the folder
/// above what it holds. Explicit folder rows are kept as they are.
pub(crate) fn with_parent_folders(entries: Vec<ArchiveEntry>) -> Vec<ArchiveEntry> {
    let mut known: HashSet<String> = entries
        .iter()
        .map(|e| e.name.trim_end_matches('/').to_string())
        .collect();
    let mut added: Vec<ArchiveEntry> = Vec::new();
    for entry in &entries {
        let name = entry.name.trim_end_matches('/');
        for (at, ch) in name.char_indices() {
            if ch != '/' || at == 0 {
                continue;
            }
            let parent = &name[..at];
            if known.insert(parent.to_string()) {
                added.push(ArchiveEntry {
                    name: format!("{}/", parent),
                    size: 0,
                    dir: true,
                    date: entry.date.clone(),
                });
            }
        }
    }
    let mut all = entries;
    all.extend(added);
    all.sort_by(|a, b| a.name.cmp(&b.name));
    all
}

/// The files that are in an archive. A password is needed when the names
/// themselves are locked, as with an archive whose header is encrypted.
pub(crate) fn entries_with_password(
    archive: &Path,
    kind: &str,
    password: Option<&str>,
) -> Result<Vec<ArchiveEntry>, String> {
    let normalized;
    let archive = if kind == "rar" || kind == "split" {
        normalized = first_volume(archive);
        &normalized
    } else {
        archive
    };
    crate::require_regular_file(archive)?;
    match kind {
        "zip" => zip_entries(archive, password),
        "tar" | "tar.gz" | "tar.bz2" | "tar.xz" => tar_entries(archive, kind),
        "gz" | "bz2" | "xz" => single_entries(archive),
        _ => seven_entries(archive, password),
    }
}

/// Is the tail of the name ".r" and two digits, as in "movie.r00" to
/// "movie.r99"? Those are the volumes of a split rar in the old naming.
pub(crate) fn is_old_rar_volume(name: &str) -> bool {
    let bytes = name.as_bytes();
    let n = bytes.len();
    n >= 5
        && bytes[n - 4] == b'.'
        && (bytes[n - 3] == b'r' || bytes[n - 3] == b'R')
        && bytes[n - 2].is_ascii_digit()
        && bytes[n - 1].is_ascii_digit()
}

/// The byte where a numbered split volume begins in a name like
/// "photos.zip.001" or "backup.tar.gz.002": the dot before the digits at
/// the end. Only a name whose stem is a known archive ending counts, so a
/// plain data file that happens to end in ".001" is not mistaken for one.
/// None when the name does not end that way.
pub(crate) fn numbered_volume_start(name: &str) -> Option<usize> {
    let bytes = name.as_bytes();
    let mut i = bytes.len();
    while i > 0 && bytes[i - 1].is_ascii_digit() {
        i -= 1;
    }
    let digits = &name[i..];
    if digits.is_empty() || digits.len() > 3 || i == 0 || bytes[i - 1] != b'.' {
        return None;
    }
    let stem = name[..i - 1].to_ascii_lowercase();
    const INNER: [&str; 10] = [
        ".zip", ".7z", ".rar", ".tar", ".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".txz",
    ];
    if INNER.iter().any(|ending| stem.ends_with(ending)) {
        Some(i - 1)
    } else {
        None
    }
}

/// Is the name a numbered volume of a split archive, like the ".001" of
/// "photos.zip.001"? The volumes are one archive cut into pieces of bytes:
/// 7z reads the first piece and chains the rest beside it by themselves.
pub(crate) fn is_split_volume(name: &str) -> bool {
    numbered_volume_start(name).is_some()
}

/// Is the name a numbered volume of a split zip, like "photos.zip.001"?
/// The entries of the zip inside are told by 7z the way a plain zip's are.
pub(crate) fn split_is_zip(name: &str) -> bool {
    match numbered_volume_start(name) {
        Some(start) => name[..start].to_ascii_lowercase().ends_with(".zip"),
        None => false,
    }
}

/// The place of ".part" and its digits in a name like "movie.part3",
/// counted back from the end of `lower` (the name, lowercased without
/// changing its length): the byte where ".part" starts. None when the
/// name does not end that way.
fn part_start(lower: &str) -> Option<usize> {
    let bytes = lower.as_bytes();
    let mut i = bytes.len();
    while i > 0 && bytes[i - 1].is_ascii_digit() {
        i -= 1;
    }
    if i == bytes.len() || i < 5 {
        return None;
    }
    if &lower[i - 5..i] == ".part" {
        Some(i - 5)
    } else {
        None
    }
}

/// The first volume of a split rar. The unpacking tools chain the
/// volumes by themselves when they are given the first one, but they
/// cannot do anything with a later volume on its own, so a name like
/// "movie.part2.rar" or "movie.r01" is turned into the name of the
/// first part when that file is there. A name that is not a later
/// volume, or whose first volume is not there, is given back as it is.
pub(crate) fn first_volume(archive: &Path) -> PathBuf {
    let name = match archive.file_name() {
        Some(name) => name.to_string_lossy().into_owned(),
        None => return archive.to_path_buf(),
    };
    let lower = name.to_ascii_lowercase();
    let parent = archive.parent().unwrap_or_else(|| Path::new(""));
    let mut candidates: Vec<String> = Vec::new();
    if lower.ends_with(".rar") {
        let stem_end = name.len() - 4;
        if let Some(start) = part_start(&lower[..stem_end]) {
            let digits = &name[start + 5..stem_end];
            if digits.parse::<u32>().unwrap_or(0) > 1 {
                // The same width first: part01 comes from part02 and
                // part001 from part002. Then the plain part1.
                let mut widths = vec![digits.len(), 1, 2];
                widths.dedup();
                for width in widths {
                    let mut cand = name[..start + 5].to_string();
                    cand.push_str(&format!("{:0width$}", 1, width = width));
                    cand.push_str(&name[stem_end..]);
                    if !candidates.contains(&cand) {
                        candidates.push(cand);
                    }
                }
            }
        }
    } else if is_old_rar_volume(&name) {
        let head_end = name.len() - 4;
        for ending in [".rar", ".RAR"] {
            let mut cand = name[..head_end].to_string();
            cand.push_str(ending);
            if !candidates.contains(&cand) {
                candidates.push(cand);
            }
        }
    } else if let Some(start) = numbered_volume_start(&name) {
        // A numbered volume of a split archive: "photos.zip.002" is
        // opened through "photos.zip.001", which chains the rest.
        let digits = &name[start + 1..];
        if digits.parse::<u32>().unwrap_or(0) > 1 {
            let mut widths = vec![digits.len(), 1, 2, 3];
            widths.dedup();
            for width in widths {
                let mut cand = name[..start + 1].to_string();
                cand.push_str(&format!("{:0width$}", 1, width = width));
                if !candidates.contains(&cand) {
                    candidates.push(cand);
                }
            }
        }
    }
    for cand in &candidates {
        let path = parent.join(cand);
        if crate::entry_exists(&path) {
            return path;
        }
    }
    archive.to_path_buf()
}

/// The name of the folder that is made for an archive: the name of the
/// archive without the ending that tells what it is.
pub(crate) fn folder_name(archive: &Path) -> String {
    let mut name = crate::base_name(archive);
    // A numbered volume of a split archive packs under the name of the
    // archive inside it: "photos.zip.001" is the archive "photos.zip".
    if let Some(start) = numbered_volume_start(&name) {
        name.truncate(start);
    }
    let lower = name.to_lowercase();
    for ending in [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz"] {
        if lower.ends_with(ending) {
            let head = name[..name.len() - ending.len()].trim_end_matches('.');
            if !head.is_empty() {
                return head.to_string();
            }
            return "archive".to_string();
        }
    }
    match name.rsplit_once('.') {
        Some((head, tail)) if !head.is_empty() && !tail.is_empty() => {
            // A split rar packs into one folder: "movie.part1.rar" and
            // "movie" are the same film.
            if tail.eq_ignore_ascii_case("rar") {
                if let Some(start) = part_start(&head.to_ascii_lowercase()) {
                    if start > 0 {
                        return head[..start].to_string();
                    }
                }
            }
            head.to_string()
        }
        _ => name,
    }
}

/// A folder of that name that is not there yet. When the folder is there,
/// the name gets a number behind it, so that nothing is written over. A
/// folder that is already there is never given back: the caller makes the
/// folder it is told and takes it away again when the work fails, and a
/// folder of the user must never be taken away like that.
pub(crate) fn unique_folder(parent: &Path, name: &str) -> Result<PathBuf, String> {
    let name = if name.trim().is_empty() { "archive" } else { name };
    let mut candidate = parent.join(name);
    if !crate::entry_exists(&candidate) {
        return Ok(candidate);
    }
    for number in 2..10000 {
        candidate = parent.join(format!("{} ({})", name, number));
        if !crate::entry_exists(&candidate) {
            return Ok(candidate);
        }
    }
    Err(format!(
        "no free name for a folder like {} in {}",
        name,
        parent.display()
    ))
}

/// How many files of one archive are read into memory. An archive made
/// to hold more is listed in part: the names beyond this are not read,
/// so that one hostile or broken archive cannot fill the memory of the
/// program or the window with its table.
const MAX_ENTRIES: usize = 100_000;

// --------------------------------------------------------------- the archives

/// The files of an archive of zip, as unzip tells them.
fn zip_entries(archive: &Path, _password: Option<&str>) -> Result<Vec<ArchiveEntry>, String> {
    // The names and sizes of a zip are not locked, the password is only
    // needed when the files themselves are unpacked.
    let mut command = Command::new("unzip");
    command.arg("-l").arg(tool_path(archive));
    let capped = output_capped(&mut command, None, LISTING_CAP)
        .map_err(|e| format!("unzip is not available: {}", e))?;
    let output = &capped.output;
    if !output.status.success() && !capped.overflow {
        let stderr = String::from_utf8_lossy(&output.stderr).to_lowercase();
        // A zip with no entries is valid, but unzip reports it as a
        // warning and exits with a failure status instead of printing
        // an empty table.
        if stderr.contains("zipfile is empty") || stderr.contains("empty zipfile") {
            return Ok(Vec::new());
        }
        return Err(read_error(&output.stderr));
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let mut entries: Vec<ArchiveEntry> = Vec::new();
    // The table of the files begins after the line of dashes and ends with
    // another line of dashes.
    let mut in_table = false;
    for line in text.lines() {
        let trimmed = line.trim();
        if !in_table {
            if trimmed.starts_with("----") {
                in_table = true;
            }
            continue;
        }
        if trimmed.starts_with("----") {
            break;
        }
        if let Some(entry) = zip_row(trimmed) {
            entries.push(entry);
        }
        if entries.len() >= MAX_ENTRIES {
            break;
        }
    }
    Ok(entries)
}

/// One line of the table of unzip.
fn zip_row(line: &str) -> Option<ArchiveEntry> {
    // The length, the date and the time come first, the name is the rest
    // of the line and may hold spaces.
    let mut words: Vec<String> = Vec::new();
    let mut rest = line.trim_start();
    for _ in 0..3 {
        if rest.is_empty() {
            return None;
        }
        let end = rest.find(char::is_whitespace).unwrap_or(rest.len());
        words.push(rest[..end].to_string());
        rest = rest[end..].trim_start();
    }
    if rest.is_empty() {
        return None;
    }
    let size: u64 = words[0].parse().unwrap_or(0);
    let name = rest.to_string();
    Some(ArchiveEntry {
        dir: name.ends_with('/'),
        size,
        date: format!("{} {}", words[1], words[2]),
        name,
    })
}

/// The files of an archive of tar, as tar tells them.
fn tar_entries(archive: &Path, kind: &str) -> Result<Vec<ArchiveEntry>, String> {
    let flag = match kind {
        "tar" => "-tvf",
        "tar.gz" => "-tzvf",
        "tar.bz2" => "-tjvf",
        _ => "-tJvf",
    };
    let mut command = Command::new("tar");
    command.arg(flag).arg(tool_path(archive));
    let capped = output_capped(&mut command, None, LISTING_CAP)
        .map_err(|e| format!("tar is not available: {}", e))?;
    let output = &capped.output;
    if !output.status.success() && !capped.overflow {
        return Err(read_error(&output.stderr));
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let mut entries: Vec<ArchiveEntry> = Vec::new();
    for line in text.lines() {
        if let Some(entry) = tar_row(line) {
            entries.push(entry);
        }
        if entries.len() >= MAX_ENTRIES {
            break;
        }
    }
    Ok(entries)
}

/// One line of the list of tar.
fn tar_row(line: &str) -> Option<ArchiveEntry> {
    // The rights, the owner, the size, the date and the time come first.
    // The name of the owner is one word or two, so the size is looked for
    // and the name is what is left after the time.
    let mut words: Vec<String> = Vec::new();
    // The place where every word ends, the name begins after the time.
    let mut ends: Vec<usize> = Vec::new();
    let bytes = line.as_bytes();
    let mut at = 0usize;
    while at < bytes.len() {
        while at < bytes.len() && bytes[at].is_ascii_whitespace() {
            at += 1;
        }
        if at >= bytes.len() {
            break;
        }
        let start = at;
        while at < bytes.len() && !bytes[at].is_ascii_whitespace() {
            at += 1;
        }
        words.push(line[start..at].to_string());
        ends.push(at);
    }
    if words.is_empty() {
        return None;
    }
    let dir = words[0].starts_with('d');
    let mut size_at = None;
    for (index, word) in words.iter().enumerate().skip(1) {
        if !word.is_empty() && word.chars().all(|c| c.is_ascii_digit()) {
            size_at = Some(index);
            break;
        }
    }
    let size_at = size_at?;
    if size_at + 2 >= words.len() {
        return None;
    }
    let size: u64 = words[size_at].parse().unwrap_or(0);
    let date = words[size_at + 1].clone();
    let time = words[size_at + 2].clone();
    let name = line[ends[size_at + 2]..].trim_start();
    if name.is_empty() {
        return None;
    }
    // A link is told by the place it leads to, that is not part of the name.
    let name = match name.split_once(" -> ") {
        Some((head, _)) => head.to_string(),
        None => name.to_string(),
    };
    Some(ArchiveEntry {
        dir,
        size,
        date: format!("{} {}", date, time),
        name,
    })
}

/// The files of an archive of 7z, as 7z tells them.
fn seven_entries(archive: &Path, password: Option<&str>) -> Result<Vec<ArchiveEntry>, String> {
    if !tool_exists("7z") {
        return Err("unsupported archive format".into());
    }
    let mut command = Command::new("7z");
    command.arg("l").arg("-slt");
    // With no "-p" 7z asks on its pipe (a bare "-p" would mean an
    // empty password and no ask); the password (empty when
    // there is none, so a locked archive is told as a wrong password
    // instead of a hung ask) is fed on that pipe, never in the process
    // list.
    command.arg(tool_path(archive));
    let input = format!("{}\n", password.unwrap_or("")).into_bytes();
    let capped = output_capped(&mut command, Some(&input), LISTING_CAP)
        .map_err(|e| format!("7z is not available: {}", e))?;
    let output = &capped.output;
    let text = String::from_utf8_lossy(&output.stdout);
    let entries = parse_seven(&text);
    // A split rar whose middle volume is missing still lists every name,
    // but 7z leaves with an error over the absent volume. The names are
    // there to read, so they are used; only a listing that brought no
    // entries at all (a locked archive, a corrupt one) is an error.
    if output.status.success() || !entries.is_empty() {
        return Ok(entries);
    }
    Err(read_error(&output.stderr))
}

/// The blocks of the list of 7z. Every block holds a file and is ended by
/// an empty line.
fn parse_seven(text: &str) -> Vec<ArchiveEntry> {
    let mut entries: Vec<ArchiveEntry> = Vec::new();
    let mut name = String::new();
    let mut size: u64 = 0;
    let mut date = String::new();
    let mut dir = false;
    let mut have = false;
    // The head of the list talks about the archive itself, the files come
    // after the line of dashes.
    let mut in_files = false;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with("----------") {
            in_files = true;
            // The head of the list talks about the archive itself, that is
            // not a file of the archive.
            name.clear();
            size = 0;
            date.clear();
            dir = false;
            have = false;
            continue;
        }
        if !in_files {
            continue;
        }
        if line.is_empty() {
            if have {
                entries.push(ArchiveEntry {
                    name: name.clone(),
                    size,
                    dir,
                    date: short_date(&date),
                });
                if entries.len() >= MAX_ENTRIES {
                    return entries;
                }
            }
            name.clear();
            size = 0;
            date.clear();
            dir = false;
            have = false;
            continue;
        }
        if let Some(rest) = line.strip_prefix("Path = ") {
            name = rest.trim().to_string();
            have = true;
        } else if let Some(rest) = line.strip_prefix("Size = ") {
            size = rest.trim().parse().unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("Modified = ") {
            date = rest.trim().to_string();
        } else if let Some(rest) = line.strip_prefix("Attributes = ") {
            dir = rest.trim_start().starts_with('D');
        } else if let Some(rest) = line.strip_prefix("Folder = ") {
            // A zip read through 7z tells its folders this way, with no
            // "D" in its attributes.
            dir = rest.trim() == "+";
        }
    }
    if have {
        entries.push(ArchiveEntry {
            name,
            size,
            dir,
            date: short_date(&date),
        });
    }
    entries
}

/// The time of a moment, as "YYYY-MM-DD HH:MM".
fn short_date(text: &str) -> String {
    let text = text.trim();
    if text.len() >= 16 && text.as_bytes()[10] == b' ' {
        return text[..16].to_string();
    }
    text.to_string()
}

/// A file that is only compressed and not an archive of many files holds one
/// file, the name of it is the name of the archive without its ending.
fn single_entries(archive: &Path) -> Result<Vec<ArchiveEntry>, String> {
    let meta = fs::metadata(archive).map_err(|e| format!("{}: {}", archive.display(), e))?;
    let name = crate::single_file_name(archive);
    Ok(vec![ArchiveEntry {
        name,
        size: meta.len(),
        dir: false,
        date: file_date(&meta),
    }])
}

/// The time a file was changed the last time.
fn file_date(meta: &fs::Metadata) -> String {
    let time = match meta.modified() {
        Ok(t) => match t.duration_since(UNIX_EPOCH) {
            Ok(d) => d.as_secs() as i64,
            Err(_) => 0,
        },
        Err(_) => 0,
    };
    // The time of the place, the same the tools of the system tell.
    match local_time_string(time) {
        Some(text) => text.replace('T', " ")[..16].to_string(),
        None => String::new(),
    }
}

/// The words of a tool of the system when it could not read the archive.
fn read_error(stderr: &[u8]) -> String {
    let message = last_line(&String::from_utf8_lossy(stderr));
    if message.is_empty() {
        "the archive cannot be read".into()
    } else {
        format!("the archive cannot be read: {}", message)
    }
}

// ------------------------------------------------------------------- the name

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folders_that_are_only_in_names_are_listed() {
        let entries = vec![
            ArchiveEntry {
                name: "top/sub/".into(),
                size: 0,
                dir: true,
                date: "2026-11-20 15:34".into(),
            },
            ArchiveEntry {
                name: "top/sub/a.txt".into(),
                size: 6,
                dir: false,
                date: "2026-11-20 15:34".into(),
            },
            ArchiveEntry {
                name: "other/b.txt".into(),
                size: 3,
                dir: false,
                date: "2026-11-20 15:34".into(),
            },
        ];
        let all = with_parent_folders(entries);
        let folders: Vec<&str> = all
            .iter()
            .filter(|e| e.dir)
            .map(|e| e.name.as_str())
            .collect();
        assert!(folders.contains(&"top/"), "{:?}", folders);
        assert!(folders.contains(&"top/sub/"), "{:?}", folders);
        assert!(folders.contains(&"other/"), "{:?}", folders);
        assert_eq!(all.iter().filter(|e| e.dir).count(), 3);
        assert_eq!(all.iter().filter(|e| !e.dir).count(), 2);
    }

    #[test]
    fn a_single_compressed_file_uses_the_name_it_is_unpacked_under() {
        assert_eq!(crate::single_file_name(Path::new("/tmp/notes.txt.gz")), "notes.txt");
        assert_eq!(crate::single_file_name(Path::new("/tmp/photo.jpg")), "photo");
        assert_eq!(crate::single_file_name(Path::new("/tmp/.gz")), "extracted");
    }

    #[test]
    fn a_row_of_unzip_is_read() {
        let entry = zip_row("        6  2026-11-20 15:34   arc/a.txt").unwrap();
        assert_eq!(entry.name, "arc/a.txt");
        assert_eq!(entry.size, 6);
        assert!(!entry.dir);
        assert_eq!(entry.date, "2026-11-20 15:34");
    }

    #[test]
    fn a_folder_of_unzip_is_read() {
        let entry = zip_row("        0  2026-11-20 15:34   arc/sub/").unwrap();
        assert_eq!(entry.name, "arc/sub/");
        assert!(entry.dir);
    }

    #[test]
    fn a_name_with_spaces_is_kept() {
        let entry = zip_row("       12  2026-11-20 15:34   my notes.txt").unwrap();
        assert_eq!(entry.name, "my notes.txt");
        assert_eq!(entry.size, 12);
    }

    #[test]
    fn a_row_of_tar_is_read() {
        let entry = tar_row("-rw-r--r-- linux/linux       6 2026-11-20 15:34 arc/a.txt").unwrap();
        assert_eq!(entry.name, "arc/a.txt");
        assert_eq!(entry.size, 6);
        assert!(!entry.dir);
    }

    #[test]
    fn a_folder_of_tar_is_read() {
        let entry = tar_row("drwxr-xr-x linux/linux       0 2026-11-20 15:34 arc/").unwrap();
        assert_eq!(entry.name, "arc/");
        assert!(entry.dir);
    }

    #[test]
    fn an_owner_of_two_words_is_read() {
        let entry = tar_row("-rw-r--r-- linux linux 6 2026-11-20 15:34 arc/a.txt").unwrap();
        assert_eq!(entry.name, "arc/a.txt");
        assert_eq!(entry.size, 6);
    }

    #[test]
    fn the_blocks_of_7z_are_read() {
        let text = "Path = t.7z\nType = 7z\nPhysical Size = 194\n\n----------\nPath = arc\nSize = 0\nModified = 2026-11-20 15:34:30.4831662\nAttributes = D drwxr-xr-x\n\nPath = arc/a.txt\nSize = 6\nModified = 2026-11-20 15:34:30.4831662\nAttributes = A\n\n";
        let entries = parse_seven(text);
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].name, "arc");
        assert!(entries[0].dir);
        assert_eq!(entries[0].date, "2026-11-20 15:34");
        assert_eq!(entries[1].name, "arc/a.txt");
        assert_eq!(entries[1].size, 6);
        assert!(!entries[1].dir);
    }

    #[test]
    fn the_name_of_the_folder_of_an_archive_is_told() {
        assert_eq!(folder_name(Path::new("/tmp/photos.tar.gz")), "photos");
        assert_eq!(folder_name(Path::new("/tmp/photos.zip")), "photos");
        assert_eq!(folder_name(Path::new("/tmp/my.data.7z")), "my.data");
        assert_eq!(folder_name(Path::new("/tmp/plain")), "plain");
        // Every volume of a split rar unpacks into the one folder.
        assert_eq!(folder_name(Path::new("/tmp/movie.part1.rar")), "movie");
        assert_eq!(folder_name(Path::new("/tmp/movie.part01.rar")), "movie");
        assert_eq!(folder_name(Path::new("/tmp/movie.part12.rar")), "movie");
        assert_eq!(folder_name(Path::new("/tmp/movie.r00")), "movie");
        assert_eq!(folder_name(Path::new("/tmp/movie.rar")), "movie");
        // Every numbered piece of a split archive packs into the one
        // folder of the archive inside the pieces.
        assert_eq!(folder_name(Path::new("/tmp/photos.zip.001")), "photos");
        assert_eq!(folder_name(Path::new("/tmp/photos.zip.002")), "photos");
        assert_eq!(folder_name(Path::new("/tmp/backup.tar.gz.003")), "backup");
        assert_eq!(folder_name(Path::new("/tmp/data.001")), "data");
    }

    #[test]
    fn a_later_rar_volume_is_turned_into_the_first_one() {
        let base = std::env::temp_dir().join(format!("batik-rarvol-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        std::fs::create_dir_all(&base).unwrap();
        std::fs::write(base.join("movie.part01.rar"), b"x").unwrap();
        std::fs::write(base.join("old.rar"), b"x").unwrap();
        assert_eq!(
            first_volume(&base.join("movie.part02.rar")),
            base.join("movie.part01.rar")
        );
        assert_eq!(first_volume(&base.join("old.r05")), base.join("old.rar"));
        // The first volume itself, and a name whose set is not there,
        // are given back as they are.
        assert_eq!(
            first_volume(&base.join("movie.part01.rar")),
            base.join("movie.part01.rar")
        );
        assert_eq!(
            first_volume(&base.join("gone.part2.rar")),
            base.join("gone.part2.rar")
        );
        assert_eq!(
            first_volume(&base.join("plain.zip")),
            base.join("plain.zip")
        );
        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn an_archive_that_is_only_an_ending_gets_a_plain_name() {
        assert_eq!(folder_name(Path::new("/tmp/.tar.gz")), "archive");
        assert_eq!(folder_name(Path::new("/tmp/.zip")), ".zip");
    }

    #[test]
    fn a_folder_name_that_is_free_is_given_and_never_one_that_is_there() {
        let base = std::env::temp_dir().join(format!("batik-folders-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        std::fs::create_dir_all(&base).unwrap();
        let first = unique_folder(&base, "photos").unwrap();
        assert_eq!(first, base.join("photos"));
        std::fs::create_dir(&first).unwrap();
        let second = unique_folder(&base, "photos").unwrap();
        assert_eq!(second, base.join("photos (2)"));
        assert!(!second.exists());
        let _ = std::fs::remove_dir_all(&base);
    }
}
