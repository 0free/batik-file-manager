// Disk and partition management.
//
// Disks and their partitions are read from lsblk as JSON. Partition tables
// are changed with sgdisk (GPT), and filesystems are made with the tools of
// the system. Destructive work never touches a mounted device, a swap
// partition or the disk the system lives on (including a ZFS root pool).

use std::collections::HashSet;
use std::env;
use std::fs;
use std::os::unix::fs::FileTypeExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::{jbool, jget, json_parse, jstr, J};

const FILESYSTEMS: [(&str, &str); 11] = [
    ("ext4", "ext4"),
    ("btrfs", "Btrfs"),
    ("xfs", "XFS"),
    ("f2fs", "F2FS"),
    ("ntfs", "NTFS"),
    ("exfat", "exFAT"),
    ("vfat", "FAT32"),
    ("udf", "UDF"),
    ("zfs", "ZFS"),
    ("bcachefs", "bcacheFS"),
    ("refs", "ReFS"),
];

struct Partition {
    number: u32,
    path: String,
    size: u64,
    fstype: String,
    label: String,
    uuid: String,
    mountpoint: String,
    mounted: bool,
    swap: bool,
    in_use: bool,
    system: bool,
}

struct Disk {
    path: String,
    name: String,
    model: String,
    size: u64,
    transport: String,
    interface: String,
    kind: String,
    rotational: bool,
    removable: bool,
    hotplug: bool,
    pttype: String,
    fstype: String,
    label: String,
    uuid: String,
    mountpoint: String,
    system: bool,
    mounted: bool,
    in_use: bool,
    partitions: Vec<Partition>,
}

fn jget_u64(v: &J, key: &str) -> u64 {
    match jget(v, key) {
        Some(J::Num(n)) if n.is_finite() && *n >= 0.0 => *n as u64,
        _ => 0,
    }
}

fn jget_bool(v: &J, key: &str) -> bool {
    match jget(v, key) {
        Some(J::Bool(b)) => *b,
        Some(J::Num(n)) => *n != 0.0,
        _ => false,
    }
}

fn jget_string(v: &J, key: &str) -> String {
    match jget(v, key) {
        Some(J::Str(s)) => s.clone(),
        _ => String::new(),
    }
}

fn jget_array<'a>(v: &'a J, key: &str) -> &'a [J] {
    match jget(v, key) {
        Some(J::Arr(items)) => items.as_slice(),
        _ => &[],
    }
}

/// The mountpoints whose devices must never be changed: the system itself
/// and the places that belong to it. A separate /home is included as well.
fn is_system_mount(target: &str) -> bool {
    matches!(target, "/" | "/boot" | "/boot/efi" | "/usr" | "/var" | "/home")
        || target == "/boot/efi/"
}

fn canonical_or_raw(path: &str) -> String {
    fs::canonicalize(path)
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_else(|_| path.to_string())
}

/// Read the sources of the system mounts and the names of the ZFS pools
/// they live in from the text of /proc/mounts.
fn system_sources_from_mounts(
    text: &str,
) -> (HashSet<String>, HashSet<String>) {
    let mut devices = HashSet::new();
    let mut pools = HashSet::new();
    for line in text.lines() {
        let mut fields = line.split_whitespace();
        let source = match fields.next() {
            Some(s) => s,
            None => continue,
        };
        let target = match fields.next() {
            Some(s) => s,
            None => continue,
        };
        let fstype = fields.next().unwrap_or("");
        if !is_system_mount(target) {
            continue;
        }
        if source.starts_with("/dev/") {
            devices.insert(canonical_or_raw(source));
        } else if fstype == "zfs" || fstype.starts_with("zfs") {
            if let Some(pool) = source.split('/').next() {
                if !pool.is_empty() && pool != "none" {
                    pools.insert(pool.to_string());
                }
            }
        }
    }
    (devices, pools)
}

fn system_sources() -> (HashSet<String>, HashSet<String>) {
    let mut devices = HashSet::new();
    let mut pools = HashSet::new();
    if let Ok(text) = fs::read_to_string("/proc/mounts") {
        let (d, p) = system_sources_from_mounts(&text);
        devices.extend(d);
        pools.extend(p);
    }
    // A swap partition is not in /proc/mounts. It is still in use and must
    // not be changed; lsblk marks it with [SWAP], and /proc/swaps names it.
    if let Ok(text) = fs::read_to_string("/proc/swaps") {
        for line in text.lines().skip(1) {
            if let Some(source) = line.split_whitespace().next() {
                if source.starts_with("/dev/") {
                    devices.insert(canonical_or_raw(source));
                }
            }
        }
    }
    (devices, pools)
}

fn node_system(path: &str, fstype: &str, label: &str, sources: &(HashSet<String>, HashSet<String>)) -> bool {
    let canonical = canonical_or_raw(path);
    if sources.0.contains(&canonical) || sources.0.contains(path) {
        return true;
    }
    let low = fstype.to_lowercase();
    low.contains("zfs") && !label.is_empty() && sources.1.contains(label)
}

fn node_path(v: &J) -> String {
    let p = jget_string(v, "path");
    if p.is_empty() {
        format!("/dev/{}", jget_string(v, "name"))
    } else {
        p
    }
}

/// Does this node or anything below it (a partition holder, LUKS or LVM
/// mapping) belong to the running system?
fn subtree_system(v: &J, sources: &(HashSet<String>, HashSet<String>)) -> bool {
    let path = node_path(v);
    let fstype = jget_string(v, "fstype");
    let label = jget_string(v, "label");
    if node_system(&path, &fstype, &label, sources) {
        return true;
    }
    jget_array(v, "children")
        .iter()
        .any(|c| subtree_system(c, sources))
}

fn node_mounted(v: &J) -> bool {
    let mp = jget_string(v, "mountpoint");
    !mp.is_empty() && mp != "[SWAP]"
}

fn node_swap(v: &J) -> bool {
    jget_string(v, "mountpoint") == "[SWAP]" || jget_string(v, "fstype").eq_ignore_ascii_case("swap")
}

/// Does this node or anything below it carry a mount or a swap signature?
fn subtree_in_use(v: &J) -> bool {
    if node_mounted(v) || node_swap(v) {
        return true;
    }
    jget_array(v, "children").iter().any(subtree_in_use)
}

fn collect_partitions(
    node: &J,
    disk_path: &str,
    sources: &(HashSet<String>, HashSet<String>),
    out: &mut Vec<Partition>,
) {
    for child in jget_array(node, "children") {
        let kind = jget_string(child, "type");
        let path = node_path(child);
        let fstype = jget_string(child, "fstype");
        let label = jget_string(child, "label");
        let mountpoint = jget_string(child, "mountpoint");
        let mounted = node_mounted(child);
        let swap = node_swap(child);
        let in_use = subtree_in_use(child);
        let system = subtree_system(child, sources);
        if kind == "part" {
            let number = match jget(child, "partn") {
                Some(J::Num(n)) if *n >= 0.0 => *n as u32,
                _ => 0,
            };
            out.push(Partition {
                number,
                path,
                size: jget_u64(child, "size"),
                fstype,
                label,
                uuid: jget_string(child, "uuid"),
                mountpoint: if mountpoint == "[SWAP]" { String::new() } else { mountpoint },
                mounted,
                swap,
                in_use,
                system,
            });
        }
        // Partitions are not nested in lsblk on ordinary disks, but holders
        // (dm, md) can sit under a partition and still make it busy.
        if kind != "part" && !in_use && !system {
            collect_partitions(child, disk_path, sources, out);
        }
    }
}

fn interface_of(transport: &str, name: &str, rotational: bool) -> (String, String) {
    let tran = transport.to_lowercase();
    let low_name = name.to_lowercase();
    let is_nvme = tran == "nvme" || low_name.starts_with("nvme");
    let is_usb = tran == "usb" || low_name.starts_with("sd") && tran == "usb";
    let is_sata = tran == "sata" || tran == "ata";
    let is_mmc = tran == "mmc" || low_name.starts_with("mmcblk");
    let (interface, kind) = if is_nvme {
        ("NVMe (NGFF/M.2)".to_string(), "nvme".to_string())
    } else if is_usb {
        ("USB".to_string(), "usb".to_string())
    } else if is_mmc {
        ("MMC".to_string(), "mmc".to_string())
    } else if is_sata {
        ("SATA".to_string(), "sata".to_string())
    } else if !tran.is_empty() {
        (tran.to_uppercase(), tran.to_string())
    } else {
        (String::new(), if rotational { "hdd".to_string() } else { "ssd".to_string() })
    };
    let media = if rotational { "HDD" } else { "SSD" };
    (interface, if kind == "nvme" || kind == "usb" || kind == "mmc" || kind == "sata" {
        format!("{} ({})", kind, media)
    } else {
        kind
    })
}

fn parse_lsblk(
    text: &str,
    sources: &(HashSet<String>, HashSet<String>),
) -> Result<Vec<Disk>, String> {
    let root = json_parse(text).ok_or_else(|| "lsblk returned invalid JSON".to_string())?;
    let devices = match jget(&root, "blockdevices") {
        Some(J::Arr(items)) => items,
        _ => return Err("lsblk returned no block devices".into()),
    };
    let mut disks = Vec::new();
    for v in devices {
        if jget_string(v, "type") != "disk" {
            continue;
        }
        let name = jget_string(v, "name");
        if name.starts_with("loop")
            || name.starts_with("ram")
            || name.starts_with("zram")
            || name.starts_with("sr")
            || name.starts_with("dm-")
            || name.starts_with("md")
        {
            continue;
        }
        let path = node_path(v);
        let fstype = jget_string(v, "fstype");
        let label = jget_string(v, "label");
        let uuid = jget_string(v, "uuid");
        let mountpoint = jget_string(v, "mountpoint");
        let transport = jget_string(v, "tran");
        let model = jget_string(v, "model").trim().to_string();
        let rotational = jget_bool(v, "rota");
        let removable = jget_bool(v, "rm");
        let hotplug = jget_bool(v, "hotplug");
        let (interface, kind) = interface_of(&transport, &name, rotational);
        let own_mounted = node_mounted(v);
        let in_use = subtree_in_use(v);
        let disk_system = subtree_system(v, sources);
        let mut partitions = Vec::new();
        collect_partitions(v, &path, sources, &mut partitions);
        disks.push(Disk {
            path,
            name,
            model,
            size: jget_u64(v, "size"),
            transport,
            interface,
            kind,
            rotational,
            removable,
            hotplug,
            pttype: jget_string(v, "pttype"),
            fstype,
            label,
            uuid,
            mountpoint: if mountpoint == "[SWAP]" { String::new() } else { mountpoint },
            system: disk_system,
            mounted: own_mounted,
            in_use,
            partitions,
        });
    }
    disks.sort_by(|a, b| a.path.cmp(&b.path));
    Ok(disks)
}

fn list_disks() -> Result<Vec<Disk>, String> {
    if find_tool("lsblk").is_none() {
        return Err("lsblk is not installed".into());
    }
    let output = Command::new("lsblk")
        .args([
            "-J",
            "-b",
            "-o",
            "NAME,KNAME,PATH,SIZE,TYPE,ROTA,TRAN,MODEL,PTTYPE,FSTYPE,LABEL,UUID,MOUNTPOINT,PARTN,RM,HOTPLUG",
        ])
        .output()
        .map_err(|e| format!("lsblk: {}", e))?;
    if !output.status.success() {
        let err = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return Err(if err.is_empty() {
            "lsblk failed".into()
        } else {
            format!("lsblk failed: {}", err)
        });
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let sources = system_sources();
    parse_lsblk(&text, &sources)
}

fn find_tool(name: &str) -> Option<PathBuf> {
    let mut dirs: Vec<PathBuf> = Vec::new();
    if let Some(path) = env::var_os("PATH") {
        for part in env::split_paths(&path) {
            dirs.push(part);
        }
    }
    for dir in ["/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin"] {
        dirs.push(PathBuf::from(dir));
    }
    for dir in dirs {
        let candidate = dir.join(name);
        if let Ok(meta) = fs::metadata(&candidate) {
            if meta.is_file() && meta.permissions().mode() & 0o111 != 0 {
                return Some(candidate);
            }
        }
    }
    None
}

fn require_tool(name: &str) -> Result<PathBuf, String> {
    find_tool(name).ok_or_else(|| format!("{} is not installed", name))
}

fn tool_ok(name: &str) -> bool {
    find_tool(name).is_some()
}

fn udf_tool() -> Option<&'static str> {
    if tool_ok("mkudffs") {
        Some("mkudffs")
    } else if tool_ok("mkfs.udf") {
        Some("mkfs.udf")
    } else {
        None
    }
}

fn json_formats() -> String {
    let items: Vec<String> = FILESYSTEMS
        .iter()
        .map(|(id, label)| {
            let tool = match *id {
                "udf" => udf_tool().map(|s| s.to_string()),
                "zfs" => if tool_ok("zpool") { Some("zpool".into()) } else { None },
                "bcachefs" => if tool_ok("bcachefs") { Some("bcachefs".into()) } else { None },
                _ => {
                    let tool = format!("mkfs.{}", id);
                    if tool_ok(&tool) { Some(tool) } else { None }
                }
            };
            let available = tool.is_some();
            let tool_name = match *id {
                "udf" => "mkudffs".to_string(),
                "zfs" => "zpool".to_string(),
                "bcachefs" => "bcachefs".to_string(),
                other => format!("mkfs.{}", other),
            };
            format!(
                "{{\"id\":{},\"label\":{},\"tool\":{},\"available\":{}}}",
                jstr(id),
                jstr(label),
                jstr(&tool_name),
                jbool(available)
            )
        })
        .collect();
    format!("[{}]", items.join(","))
}

fn json_tools() -> String {
    let names = [
        "lsblk", "sgdisk", "wipefs", "partprobe", "partx", "udevadm",
        "mkfs.ext4", "mkfs.btrfs", "mkfs.xfs", "mkfs.f2fs", "mkfs.ntfs",
        "mkfs.exfat", "mkfs.vfat", "mkudffs", "mkfs.udf", "zpool", "bcachefs",
        "mkfs.refs",
    ];
    let fields: Vec<String> = names
        .iter()
        .map(|name| format!("{}:{}", jstr(name), jbool(tool_ok(name))))
        .collect();
    format!("{{{}}}", fields.join(","))
}

pub(crate) fn cmd_disks() -> Result<String, String> {
    let disks = list_disks()?;
    let list: Vec<String> = disks
        .iter()
        .map(|d| {
            let parts: Vec<String> = d
                .partitions
                .iter()
                .map(|p| {
                    format!(
                        "{{\"path\":{},\"number\":{},\"size\":{},\"fstype\":{},\"label\":{},\"uuid\":{},\"mountpoint\":{},\"mounted\":{},\"swap\":{},\"inUse\":{},\"system\":{}}}",
                        jstr(&p.path),
                        p.number,
                        p.size,
                        jstr(&p.fstype),
                        jstr(&p.label),
                        jstr(&p.uuid),
                        jstr(&p.mountpoint),
                        jbool(p.mounted),
                        jbool(p.swap),
                        jbool(p.in_use),
                        jbool(p.system)
                    )
                })
                .collect();
            format!(
                "{{\"path\":{},\"name\":{},\"model\":{},\"size\":{},\"transport\":{},\"interface\":{},\"kind\":{},\"rotational\":{},\"removable\":{},\"hotplug\":{},\"pttype\":{},\"fstype\":{},\"label\":{},\"uuid\":{},\"mountpoint\":{},\"system\":{},\"mounted\":{},\"inUse\":{},\"partitions\":[{}]}}",
                jstr(&d.path),
                jstr(&d.name),
                jstr(&d.model),
                d.size,
                jstr(&d.transport),
                jstr(&d.interface),
                jstr(&d.kind),
                jbool(d.rotational),
                jbool(d.removable),
                jbool(d.hotplug),
                jstr(&d.pttype),
                jstr(&d.fstype),
                jstr(&d.label),
                jstr(&d.uuid),
                jstr(&d.mountpoint),
                jbool(d.system),
                jbool(d.mounted),
                jbool(d.in_use),
                parts.join(",")
            )
        })
        .collect();
    Ok(format!(
        "{{\"ok\":true,\"disks\":[{}],\"formats\":{},\"tools\":{}}}",
        list.join(","),
        json_formats(),
        json_tools()
    ))
}

fn check_block_device(path: &str) -> Result<PathBuf, String> {
    if !path.starts_with("/dev/") {
        return Err("only a block device under /dev can be changed".into());
    }
    let canonical = fs::canonicalize(path).map_err(|e| format!("{}: {}", path, e))?;
    let name = canonical.to_string_lossy().to_string();
    if !name.starts_with("/dev/") {
        return Err("only a block device under /dev can be changed".into());
    }
    let meta = fs::metadata(&canonical).map_err(|e| format!("{}: {}", path, e))?;
    if !meta.file_type().is_block_device() {
        return Err(format!("{} is not a block device", path));
    }
    Ok(canonical)
}

fn find_target<'a>(
    disks: &'a [Disk],
    target: &str,
) -> Option<(&'a Disk, Option<&'a Partition>)> {
    for disk in disks {
        if disk.path == target {
            return Some((disk, None));
        }
        for part in &disk.partitions {
            if part.path == target {
                return Some((disk, Some(part)));
            }
        }
    }
    None
}

fn change_args(device: &Path) -> String {
    device.to_string_lossy().to_string()
}

fn run_tool(program: &str, args: &[String], what: &str) -> Result<String, String> {
    let output = Command::new(program)
        .args(args)
        .output()
        .map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                format!("{} is not installed", program)
            } else {
                format!("{}: {}", what, e)
            }
        })?;
    if output.status.success() {
        return Ok(String::from_utf8_lossy(&output.stdout).to_string());
    }
    let stderr = String::from_utf8_lossy(&output.stderr);
    let stdout = String::from_utf8_lossy(&output.stdout);
    let text = stderr
        .lines()
        .rev()
        .find(|l| !l.trim().is_empty())
        .or_else(|| stdout.lines().rev().find(|l| !l.trim().is_empty()))
        .unwrap_or("")
        .trim();
    Err(if text.is_empty() {
        format!("{} failed", what)
    } else {
        format!("{} failed: {}", what, text)
    })
}

fn run_tool_path(path: &Path, args: &[String], what: &str) -> Result<String, String> {
    let program = path.to_string_lossy().to_string();
    run_tool(&program, args, what)
}

extern "C" {
    fn geteuid() -> u32;
}

/// Changing partitions or filesystems needs the administrator. The check
/// is made before any tool runs, so the file manager can ask for the
/// password instead of showing a tool's own refusal.
fn require_admin() -> Result<(), String> {
    if unsafe { geteuid() } == 0 {
        Ok(())
    } else {
        Err("permission denied: administrator rights are required to change disks".into())
    }
}

fn notify_kernel(disk: &Path) -> Result<(), String> {
    if let Some(partprobe) = find_tool("partprobe") {
        let args = vec![change_args(disk)];
        // Some tools report a temporary busy condition while the device
        // nodes are being updated; udevadm settle below gives them time.
        if run_tool_path(&partprobe, &args, "partprobe").is_ok() {
            // fall through to settle
        } else if let Some(partx) = find_tool("partx") {
            let args = vec!["-u".to_string(), change_args(disk)];
            run_tool_path(&partx, &args, "partx")?;
        } else {
            let args = vec![change_args(disk)];
            run_tool_path(&partprobe, &args, "partprobe")?;
        }
    } else if let Some(partx) = find_tool("partx") {
        let args = vec!["-u".to_string(), change_args(disk)];
        run_tool_path(&partx, &args, "partx")?;
    }
    if let Some(udevadm) = find_tool("udevadm") {
        let args = vec!["settle".to_string()];
        let _ = run_tool_path(&udevadm, &args, "udevadm");
    }
    Ok(())
}

fn wipe_device(device: &Path) -> Result<(), String> {
    if let Some(wipefs) = find_tool("wipefs") {
        let args = vec!["-a".to_string(), change_args(device)];
        run_tool_path(&wipefs, &args, "wipefs")?;
    }
    Ok(())
}

fn valid_partition_size(size: &str) -> Result<String, String> {
    let s = size.trim();
    if s.is_empty() || s.eq_ignore_ascii_case("rest") || s == "0" || s == "100%" {
        return Ok("0".into());
    }
    let bytes = s.as_bytes();
    let (num, unit) = if let Some(last) = bytes.last() {
        if last.is_ascii_alphabetic() || *last == b'%' {
            (&s[..s.len() - 1], Some((*last as char).to_ascii_uppercase()))
        } else {
            (s, None)
        }
    } else {
        return Err("the size is not valid".into());
    };
    if num.is_empty() || !num.chars().all(|c| c.is_ascii_digit()) {
        return Err("the size is not valid (use a number with K, M, G or T)".into());
    }
    match unit {
        Some('K') | Some('M') | Some('G') | Some('T') | Some('P') => {
            if num == "0" {
                return Err("the size must be greater than zero".into());
            }
            Ok(format!("+{}{}", num, unit.unwrap()))
        }
        Some('%') => {
            let percent: u32 = num
                .parse()
                .map_err(|_| "the size is not valid".to_string())?;
            if percent == 0 || percent > 100 {
                return Err("the percentage must be between 1 and 100".into());
            }
            Ok(format!("+{}%", percent))
        }
        None => {
            if num == "0" {
                return Err("the size must be greater than zero".into());
            }
            // Bare numbers are taken as bytes by sgdisk, which is almost
            // never what a person means. Ask for a unit instead.
            Err("add a unit to the size (for example 4G or 512M)".into())
        }
        _ => Err("the size is not valid (use K, M, G, T, P or %)".into()),
    }
}

fn normalize_fs(name: &str) -> Result<String, String> {
    let low = name.trim().to_ascii_lowercase();
    let low = match low.as_str() {
        "fat32" | "fat" | "msdos" => "vfat",
        "ext" => "ext4",
        _ => low.as_str(),
    };
    if FILESYSTEMS.iter().any(|(id, _)| *id == low) {
        Ok(low.to_string())
    } else {
        Err(format!("unsupported filesystem: {}", name))
    }
}

fn label_limit(fs: &str) -> usize {
    match fs {
        "vfat" => 11,
        "xfs" => 12,
        "exfat" => 15,
        "ext4" | "f2fs" => 16,
        "zfs" => 64,
        "ntfs" | "refs" => 128,
        "udf" => 126,
        "btrfs" => 255,
        "bcachefs" => 32,
        _ => 64,
    }
}

fn clean_label(fs: &str, label: &str) -> Result<String, String> {
    let label = label.trim();
    if label.chars().any(|c| c.is_control()) {
        return Err("the label must not contain control characters".into());
    }
    if label.len() > label_limit(fs) {
        return Err(format!(
            "the label is too long for {} (at most {} characters)",
            fs,
            label_limit(fs)
        ));
    }
    Ok(label.to_string())
}

fn zfs_pool_name(label: &str, device: &Path) -> String {
    let raw = if label.trim().is_empty() {
        device
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "pool".into())
    } else {
        label.trim().to_string()
    };
    let mut name = String::new();
    for c in raw.chars() {
        if c.is_ascii_alphanumeric() || c == '_' || c == '-' || c == ':' || c == '.' {
            name.push(c);
        } else if c.is_whitespace() {
            name.push('_');
        }
    }
    while name.starts_with('-') {
        name.insert(0, 'p');
    }
    if name.is_empty() {
        name = "pool".into();
    }
    if !name.chars().next().map(|c| c.is_ascii_alphabetic() || c == '_').unwrap_or(false) {
        name.insert_str(0, "pool_");
    }
    name.truncate(64);
    if name.is_empty() {
        "pool".into()
    } else {
        name
    }
}

struct FormatPlan {
    tool: String,
    args: Vec<String>,
    pool: String,
}

#[derive(Default)]
struct FormatOptions {
    sector_size: Option<u64>,
    block_size: Option<u64>,
}

fn parse_format_size(value: &str, what: &str) -> Result<Option<u64>, String> {
    let s = value.trim();
    if s.is_empty() {
        return Ok(None);
    }
    let split = s
        .find(|c: char| !c.is_ascii_digit())
        .unwrap_or(s.len());
    let (digits, suffix) = s.split_at(split);
    if digits.is_empty() {
        return Err(format!(
            "{} is not valid (use bytes or K/M, for example 4096 or 4K)",
            what
        ));
    }
    let multiplier: u64 = match suffix.trim().to_ascii_lowercase().as_str() {
        "" | "b" => 1,
        "k" | "kb" | "kib" => 1024,
        "m" | "mb" | "mib" => 1024 * 1024,
        _ => {
            return Err(format!(
                "{} is not valid (use bytes or K/M, for example 4096 or 4K)",
                what
            ))
        }
    };
    let number: u64 = digits
        .parse()
        .map_err(|_| format!("{} is too large", what))?;
    let bytes = number
        .checked_mul(multiplier)
        .ok_or_else(|| format!("{} is too large", what))?;
    if bytes < 512 || !bytes.is_power_of_two() {
        return Err(format!(
            "{} must be a power of two of at least 512 bytes",
            what
        ));
    }
    if bytes > 1024 * 1024 {
        return Err(format!("{} is too large (at most 1M)", what));
    }
    Ok(Some(bytes))
}

fn format_size_args(
    fs: &str,
    options: &FormatOptions,
) -> Result<Vec<String>, String> {
    let sector = options.sector_size;
    let block = options.block_size;
    let mut args: Vec<String> = Vec::new();
    match fs {
        "ext4" => {
            if sector.is_some() {
                return Err("ext4 does not support a custom sector/LBA size".into());
            }
            if let Some(b) = block {
                args.push("-b".into());
                args.push(b.to_string());
            }
        }
        "btrfs" => {
            if let Some(s) = sector {
                args.push("-s".into());
                args.push(s.to_string());
            }
            if let Some(b) = block {
                args.push("-n".into());
                args.push(b.to_string());
            }
        }
        "xfs" => {
            if let Some(s) = sector {
                args.push("-s".into());
                args.push(format!("size={}", s));
            }
            if let Some(b) = block {
                args.push("-b".into());
                args.push(format!("size={}", b));
            }
        }
        "f2fs" => {
            if let Some(s) = sector {
                args.push("-w".into());
                args.push(s.to_string());
            }
            if let Some(b) = block {
                args.push("-b".into());
                args.push(b.to_string());
            }
        }
        "ntfs" | "exfat" => {
            if let Some(s) = sector {
                args.push("-s".into());
                args.push(s.to_string());
            }
            if let Some(b) = block {
                args.push("-c".into());
                args.push(b.to_string());
            }
        }
        "vfat" => {
            let sector_size = sector.unwrap_or(512);
            if let Some(b) = block {
                if b < sector_size || b % sector_size != 0 {
                    return Err(
                        "the block size must be a multiple of the sector/LBA size".into(),
                    );
                }
                if sector.is_some() {
                    args.push("-S".into());
                    args.push(sector_size.to_string());
                }
                args.push("-s".into());
                args.push((b / sector_size).to_string());
            } else if let Some(s) = sector {
                args.push("-S".into());
                args.push(s.to_string());
            }
        }
        "udf" => {
            if sector.is_some() {
                return Err(
                    "UDF does not support a separate sector/LBA size; use the block size".into(),
                );
            }
            if let Some(b) = block {
                args.push(format!("--blocksize={}", b));
            }
        }
        "zfs" => {
            if block.is_some() {
                return Err("ZFS pools do not support a custom block size here".into());
            }
            if let Some(s) = sector {
                args.push("-o".into());
                args.push(format!("ashift={}", s.trailing_zeros()));
            }
        }
        "bcachefs" => {
            if sector.is_some() {
                return Err("bcacheFS does not support a custom sector/LBA size here".into());
            }
            if let Some(b) = block {
                args.push(format!("--block_size={}", b));
            }
        }
        "refs" => {
            if sector.is_some() || block.is_some() {
                return Err(
                    "ReFS formatting does not support custom sector/LBA or block sizes".into(),
                );
            }
        }
        _ => {}
    }
    Ok(args)
}

fn format_plan(fs: &str, label: &str, device: &Path) -> Result<FormatPlan, String> {
    format_plan_with_options(fs, label, device, &FormatOptions::default())
}

fn format_plan_with_options(
    fs: &str,
    label: &str,
    device: &Path,
    options: &FormatOptions,
) -> Result<FormatPlan, String> {
    let dev = change_args(device);
    let label = clean_label(fs, label)?;
    let size_args = format_size_args(fs, options)?;
    let mut args: Vec<String> = Vec::new();
    let tool: &str;
    let mut pool = String::new();
    match fs {
        "ext4" => {
            tool = "mkfs.ext4";
            args.push("-F".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        "btrfs" => {
            tool = "mkfs.btrfs";
            args.push("-f".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        "xfs" => {
            tool = "mkfs.xfs";
            args.push("-f".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        "f2fs" => {
            tool = "mkfs.f2fs";
            args.push("-f".into());
            if !label.is_empty() {
                args.push("-l".into());
                args.push(label);
            }
            args.push(dev);
        }
        "ntfs" => {
            tool = "mkfs.ntfs";
            args.push("-F".into());
            args.push("-Q".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        "exfat" => {
            tool = "mkfs.exfat";
            args.push("-F".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        "vfat" => {
            tool = "mkfs.vfat";
            args.push("-I".into());
            if !label.is_empty() {
                args.push("-n".into());
                args.push(label);
            }
            args.push(dev);
        }
        "udf" => {
            tool = if tool_ok("mkudffs") {
                "mkudffs"
            } else if tool_ok("mkfs.udf") {
                "mkfs.udf"
            } else {
                "mkudffs"
            };
            args.push("--media-type=hd".into());
            args.push("--udfrev=2.01".into());
            if !label.is_empty() {
                args.push(format!("--label={}", label));
            }
            args.push(dev);
        }
        "zfs" => {
            tool = "zpool";
            pool = zfs_pool_name(&label, device);
            args.push("create".into());
            args.push("-f".into());
            args.push(pool.clone());
            args.push(dev);
        }
        "bcachefs" => {
            tool = "bcachefs";
            args.push("format".into());
            args.push("--force".into());
            if !label.is_empty() {
                args.push(format!("--fslabel={}", label));
            }
            args.push(dev);
        }
        "refs" => {
            tool = "mkfs.refs";
            args.push("-f".into());
            if !label.is_empty() {
                args.push("-L".into());
                args.push(label);
            }
            args.push(dev);
        }
        _ => return Err(format!("unsupported filesystem: {}", fs)),
    }
    if !size_args.is_empty() {
        let insert_at = if fs == "zfs" {
            args.len().saturating_sub(2)
        } else {
            args.len().saturating_sub(1)
        };
        args.splice(insert_at..insert_at, size_args);
    }
    Ok(FormatPlan {
        tool: tool.to_string(),
        args,
        pool,
    })
}

/// Tell udev and udisks that the contents of a device changed, so a newly
/// made filesystem is seen by the devices list without waiting for a poll.
/// This is only a refresh: a missing tool or a failed trigger must not turn
/// a finished format into an error.
fn refresh_device(device: &Path) {
    if let Some(udevadm) = find_tool("udevadm") {
        let name = change_args(device);
        let args = vec![
            "--action=change".to_string(),
            format!("--name-match={}", name),
        ];
        let _ = run_tool_path(&udevadm, &args, "udevadm");
        let args = vec!["settle".to_string()];
        let _ = run_tool_path(&udevadm, &args, "udevadm");
    }
}

fn format_device(device: &Path, fs: &str, label: &str) -> Result<String, String> {
    format_device_with_options(device, fs, label, &FormatOptions::default())
}

fn format_device_with_options(
    device: &Path,
    fs: &str,
    label: &str,
    options: &FormatOptions,
) -> Result<String, String> {
    let plan = format_plan_with_options(fs, label, device, options)?;
    let path = require_tool(&plan.tool)
        .map_err(|_| format!("{} is not installed (needed for {})", plan.tool, fs))?;
    // Remove an old filesystem signature first so that tools do not refuse
    // or see stale metadata. The format tool has already been found and all
    // safety checks have passed.
    wipe_device(device)?;
    run_tool_path(&path, &plan.args, &plan.tool)?;
    refresh_device(device);
    if fs == "zfs" {
        Ok(format!(
            "{{\"ok\":true,\"device\":{},\"filesystem\":{},\"label\":{},\"pool\":{}}}",
            jstr(&change_args(device)),
            jstr(fs),
            jstr(&plan.pool),
            jstr(&plan.pool)
        ))
    } else {
        Ok(format!(
            "{{\"ok\":true,\"device\":{},\"filesystem\":{},\"label\":{}}}",
            jstr(&change_args(device)),
            jstr(fs),
            jstr(label.trim())
        ))
    }
}

/// Check that the disk is safe to change as a whole: it must not be the
/// system disk and no partition (or the disk itself) may be mounted or swap.
fn check_disk_change(disk: &Disk) -> Result<(), String> {
    if disk.system {
        return Err("refusing to change the disk the system lives on".into());
    }
    if disk.mounted || disk.in_use {
        return Err("unmount the mounted partitions of this disk first".into());
    }
    Ok(())
}

fn check_partition_change(disk: &Disk, part: &Partition) -> Result<(), String> {
    if disk.system || part.system {
        return Err("refusing to change the disk the system lives on".into());
    }
    if part.swap {
        return Err("turn off the swap on this partition first".into());
    }
    if part.mounted || part.in_use {
        return Err("unmount this partition first".into());
    }
    Ok(())
}

pub(crate) fn cmd_disk_gpt(rest: &[String]) -> Result<String, String> {
    if rest.is_empty() {
        return Err("disk-gpt requires a disk".into());
    }
    let target = check_block_device(&rest[0])?;
    let target_text = target.to_string_lossy().to_string();
    let disks = list_disks()?;
    let (disk, part) = find_target(&disks, &target_text)
        .ok_or_else(|| format!("{} is not a known disk", target_text))?;
    if part.is_some() {
        return Err("choose the whole disk, not a partition".into());
    }
    check_disk_change(disk)?;
    if !disk.partitions.is_empty() {
        // Initializing GPT erases the old partition table; the user has
        // already confirmed it in the dialog. No partition is in use here.
    }
    let sgdisk = require_tool("sgdisk")
        .map_err(|_| "sgdisk is not installed (install gptfdisk)".to_string())?;
    require_admin()?;
    wipe_device(&target)?;
    let args = vec!["--zap-all".to_string(), change_args(&target)];
    run_tool_path(&sgdisk, &args, "sgdisk")?;
    let args = vec![
        "--clear".to_string(),
        "--set-alignment=2048".to_string(),
        change_args(&target),
    ];
    run_tool_path(&sgdisk, &args, "sgdisk")?;
    notify_kernel(&target)?;
    Ok(format!(
        "{{\"ok\":true,\"device\":{},\"pttype\":\"gpt\"}}",
        jstr(&target_text)
    ))
}

pub(crate) fn cmd_disk_add(rest: &[String]) -> Result<String, String> {
    if rest.len() < 2 {
        return Err("disk-add requires <disk> <size>".into());
    }
    let target = check_block_device(&rest[0])?;
    let target_text = target.to_string_lossy().to_string();
    let size = valid_partition_size(&rest[1])?;
    let fs = match rest.get(2) {
        Some(s) if !s.trim().is_empty() => Some(normalize_fs(s)?),
        _ => None,
    };
    let label = rest.get(3).map(|s| s.as_str()).unwrap_or("");
    if let Some(ref fs) = fs {
        clean_label(fs, label)?;
    }
    let sector_size = parse_format_size(
        rest.get(4).map(|s| s.as_str()).unwrap_or(""),
        "the sector/LBA size",
    )?;
    let block_size = parse_format_size(
        rest.get(5).map(|s| s.as_str()).unwrap_or(""),
        "the block size",
    )?;
    let options = FormatOptions {
        sector_size,
        block_size,
    };
    if fs.is_none() && (options.sector_size.is_some() || options.block_size.is_some()) {
        return Err(
            "choose a filesystem to use a sector/LBA or block size".into(),
        );
    }
    if let Some(ref fsid) = fs {
        // Refuse unsupported format options before changing the partition table.
        format_size_args(fsid, &options)?;
    }
    let disks = list_disks()?;
    let (disk, part) = find_target(&disks, &target_text)
        .ok_or_else(|| format!("{} is not a known disk", target_text))?;
    if part.is_some() {
        return Err("choose the whole disk, not a partition".into());
    }
    check_disk_change(disk)?;
    if disk.pttype.to_lowercase() != "gpt" {
        return Err("create a GPT partition table on the disk first".into());
    }
    let sgdisk = require_tool("sgdisk")
        .map_err(|_| "sgdisk is not installed (install gptfdisk)".to_string())?;
    if fs.is_some() {
        let tool = match fs.as_deref().unwrap_or("") {
            "udf" => udf_tool().map(|s| s.to_string()).unwrap_or_else(|| "mkudffs".into()),
            "zfs" => "zpool".into(),
            "bcachefs" => "bcachefs".into(),
            other => format!("mkfs.{}", other),
        };
        require_tool(&tool).map_err(|_| format!("{} is not installed", tool))?;
    }
    require_admin()?;
    let before_numbers: HashSet<u32> = disk.partitions.iter().map(|p| p.number).collect();
    let end = if size == "0" {
        "0".to_string()
    } else {
        size.trim_start_matches('+').to_string()
    };
    let spec = format!("0:0:{}", end);
    let args = vec!["-n".to_string(), spec, change_args(&target)];
    let output = run_tool_path(&sgdisk, &args, "sgdisk")?;
    notify_kernel(&target)?;
    // Wait a moment for the kernel and udev to show the new partition.
    // Never fall back to an existing partition: formatting the wrong one
    // would destroy data that the user did not ask to touch.
    let mut new_part: Option<(String, u32)> = None;
    for attempt in 0..10 {
        let refreshed = list_disks()?;
        if let Some(d) = refreshed.iter().find(|d| d.path == target_text) {
            if let Some(p) = d
                .partitions
                .iter()
                .find(|p| !before_numbers.contains(&p.number))
            {
                new_part = Some((p.path.clone(), p.number));
                break;
            }
        }
        if attempt < 9 {
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
    }
    let new_path = new_part.as_ref().map(|(path, _)| path.clone()).unwrap_or_default();
    let number = new_part.as_ref().map(|(_, number)| *number).unwrap_or(0);
    if let Some(ref fsid) = fs {
        if new_path.is_empty() {
            return Err("the partition was created but its device could not be found".into());
        }
        let device = check_block_device(&new_path)?;
        format_device_with_options(&device, fsid, label, &options)?;
    }
    let _ = output;
    Ok(format!(
        "{{\"ok\":true,\"device\":{},\"partition\":{},\"number\":{},\"size\":{},\"filesystem\":{},\"label\":{}}}",
        jstr(&target_text),
        jstr(&new_path),
        number,
        jstr(size.trim_start_matches('+')),
        jstr(fs.as_deref().unwrap_or("")),
        jstr(label.trim())
    ))
}

pub(crate) fn cmd_disk_delete(rest: &[String]) -> Result<String, String> {
    if rest.is_empty() {
        return Err("disk-delete requires a partition".into());
    }
    let target = check_block_device(&rest[0])?;
    let target_text = target.to_string_lossy().to_string();
    let disks = list_disks()?;
    let (disk, part) = find_target(&disks, &target_text)
        .ok_or_else(|| format!("{} is not a known partition", target_text))?;
    let part = part.ok_or_else(|| "choose a partition, not the whole disk".to_string())?;
    if disk.system || part.system {
        return Err("refusing to change the disk the system lives on".into());
    }
    if disk.mounted || disk.in_use || part.mounted || part.in_use || part.swap {
        return Err("unmount the partition first".into());
    }
    if part.number == 0 {
        return Err("the partition number is not known".into());
    }
    let sgdisk = require_tool("sgdisk")
        .map_err(|_| "sgdisk is not installed (install gptfdisk)".to_string())?;
    require_admin()?;
    let args = vec![
        "-d".to_string(),
        part.number.to_string(),
        change_args(Path::new(&disk.path)),
    ];
    run_tool_path(&sgdisk, &args, "sgdisk")?;
    notify_kernel(Path::new(&disk.path))?;
    Ok(format!(
        "{{\"ok\":true,\"device\":{},\"disk\":{},\"number\":{}}}",
        jstr(&target_text),
        jstr(&disk.path),
        part.number
    ))
}

pub(crate) fn cmd_disk_format(rest: &[String]) -> Result<String, String> {
    if rest.len() < 2 {
        return Err("disk-format requires <device> <filesystem> [label]".into());
    }
    let target = check_block_device(&rest[0])?;
    let target_text = target.to_string_lossy().to_string();
    let fs = normalize_fs(&rest[1])?;
    let label = rest.get(2).map(|s| s.as_str()).unwrap_or("");
    clean_label(&fs, label)?;
    let disks = list_disks()?;
    let (disk, part) = find_target(&disks, &target_text)
        .ok_or_else(|| format!("{} is not a known disk or partition", target_text))?;
    if let Some(part) = part {
        check_partition_change(disk, part)?;
    } else {
        check_disk_change(disk)?;
        if !disk.partitions.is_empty() {
            return Err("the disk has partitions; format a partition instead".into());
        }
    }
    require_admin()?;
    format_device(&target, &fs, label)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sources(mounts: &str) -> (HashSet<String>, HashSet<String>) {
        system_sources_from_mounts(mounts)
    }

    #[test]
    fn a_gpt_disk_and_its_partitions_are_read_from_lsblk() {
        let json = r#"{
            "blockdevices": [
                {"name":"sda","path":"/dev/sda","type":"disk","size":2000398934016,
                 "rota":false,"tran":"sata","model":"Micron 2TB","pttype":"gpt",
                 "fstype":"zfs_member","label":"rpool","rm":false,"hotplug":false,
                 "mountpoint":null,
                 "children":[
                   {"name":"sda1","path":"/dev/sda1","type":"part","partn":1,
                    "size":2000396746752,"fstype":"ntfs","label":"Micron-2TB",
                    "mountpoint":"/run/media/linux/Micron-2TB","uuid":"1234"}
                 ]},
                {"name":"nvme0n1","path":"/dev/nvme0n1","type":"disk","size":100000000000,
                 "rota":false,"tran":"nvme","model":"NVMe Disk","pttype":"gpt",
                 "children":[
                   {"name":"nvme0n1p1","path":"/dev/nvme0n1p1","type":"part","partn":1,
                    "size":500000000,"fstype":"vfat","label":"BOOT",
                    "mountpoint":"/boot","uuid":"abcd"},
                   {"name":"nvme0n1p2","path":"/dev/nvme0n1p2","type":"part","partn":2,
                    "size":1000000000,"fstype":"swap","label":"",
                    "mountpoint":"[SWAP]","uuid":"ef01"}
                 ]}
            ]
        }"#;
        let s = sources("rpool/ROOT/cachyos / zfs rw 0 0\n/dev/nvme0n1p1 /boot vfat rw 0 0\n");
        let disks = parse_lsblk(json, &s).unwrap();
        assert_eq!(disks.len(), 2);
        let sda = disks.iter().find(|d| d.path == "/dev/sda").unwrap();
        assert!(sda.system);
        assert_eq!(sda.interface, "SATA");
        assert_eq!(sda.kind, "sata (SSD)");
        assert!(sda.partitions[0].mounted);
        assert!(sda.partitions[0].in_use);
        assert!(!sda.partitions[0].system);
        let nvme = disks.iter().find(|d| d.path == "/dev/nvme0n1").unwrap();
        assert!(nvme.system);
        assert_eq!(nvme.interface, "NVMe (NGFF/M.2)");
        assert!(nvme.partitions.iter().any(|p| p.swap));
    }

    #[test]
    fn a_zfs_root_pool_is_a_system_disk() {
        let json = r#"{"blockdevices":[
            {"name":"sda","path":"/dev/sda","type":"disk","size":1000,"pttype":"gpt",
             "children":[{"name":"sda1","path":"/dev/sda1","type":"part","partn":1,
               "fstype":"zfs_member","label":"tank","mountpoint":null}]}
        ]}"#;
        let s = sources("tank/ROOT / zfs rw 0 0\n");
        let disks = parse_lsblk(json, &s).unwrap();
        assert!(disks[0].system);
        assert!(disks[0].partitions[0].system);
    }

    #[test]
    fn unmounted_removable_disks_are_not_system_disks() {
        let json = r#"{"blockdevices":[
            {"name":"sdb","path":"/dev/sdb","type":"disk","size":1000,"tran":"usb",
             "rm":true,"hotplug":true,"pttype":"gpt","children":[
               {"name":"sdb1","path":"/dev/sdb1","type":"part","partn":1,
                "size":1000,"fstype":"exfat","label":"USB","mountpoint":null}
             ]}
        ]}"#;
        let disks = parse_lsblk(json, &sources("/dev/sda1 / ext4 rw 0 0\n")).unwrap();
        assert!(!disks[0].system);
        assert_eq!(disks[0].interface, "USB");
        assert!(disks[0].removable);
        assert!(!disks[0].in_use);
    }

    #[test]
    fn partition_sizes_are_checked_before_touching_the_disk() {
        assert_eq!(valid_partition_size("").unwrap(), "0");
        assert_eq!(valid_partition_size("rest").unwrap(), "0");
        assert_eq!(valid_partition_size("100%").unwrap(), "0");
        assert_eq!(valid_partition_size("512m").unwrap(), "+512M");
        assert_eq!(valid_partition_size("4G").unwrap(), "+4G");
        assert_eq!(valid_partition_size("25%").unwrap(), "+25%");
        assert!(valid_partition_size("4GB").is_err());
        assert!(valid_partition_size("abc").is_err());
        assert!(valid_partition_size("0M").is_err());
        assert!(valid_partition_size("0%").is_err());
        assert!(valid_partition_size("101%").is_err());
    }

    #[test]
    fn filesystem_commands_carry_the_right_tool_and_label() {
        let p = format_plan("ext4", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.tool, "mkfs.ext4");
        assert_eq!(p.args, vec!["-F", "-L", "Data", "/dev/sdb1"]);
        let p = format_plan("btrfs", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-f", "-L", "Data", "/dev/sdb1"]);
        let p = format_plan("xfs", "", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-f", "/dev/sdb1"]);
        let p = format_plan("f2fs", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-f", "-l", "Data", "/dev/sdb1"]);
        let p = format_plan("ntfs", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-F", "-Q", "-L", "Data", "/dev/sdb1"]);
        let p = format_plan("exfat", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-F", "-L", "Data", "/dev/sdb1"]);
        let p = format_plan("vfat", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.args, vec!["-I", "-n", "Data", "/dev/sdb1"]);
        let p = format_plan("udf", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.tool, if tool_ok("mkudffs") { "mkudffs" } else { "mkfs.udf" });
        assert!(p.args.contains(&"--label=Data".to_string()));
        let p = format_plan("bcachefs", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.tool, "bcachefs");
        assert_eq!(p.args, vec!["format", "--force", "--fslabel=Data", "/dev/sdb1"]);
        let p = format_plan("refs", "Data", Path::new("/dev/sdb1")).unwrap();
        assert_eq!(p.tool, "mkfs.refs");
        assert_eq!(p.args, vec!["-f", "-L", "Data", "/dev/sdb1"]);
    }

    #[test]
    fn a_disk_change_without_root_asks_for_the_administrator() {
        if unsafe { geteuid() } == 0 {
            return;
        }
        let err = require_admin().unwrap_err();
        assert!(err.contains("permission denied"), "{}", err);
        assert!(err.contains("administrator"), "{}", err);
    }

    #[test]
    fn a_zfs_pool_name_is_made_safe() {
        assert_eq!(zfs_pool_name("My Pool", Path::new("/dev/sdb1")), "My_Pool");
        assert_eq!(zfs_pool_name("", Path::new("/dev/sdb1")), "sdb1");
        assert_eq!(zfs_pool_name("-bad", Path::new("/dev/sdb1")), "p-bad");
        assert_eq!(zfs_pool_name("9pool", Path::new("/dev/sdb1")), "pool_9pool");
    }

    #[test]
    fn labels_are_limited_by_the_filesystem() {
        assert!(clean_label("xfs", "123456789012").is_ok());
        assert!(clean_label("xfs", "1234567890123").is_err());
        assert!(clean_label("vfat", "12345678901").is_ok());
        assert!(clean_label("vfat", "123456789012").is_err());
        assert!(clean_label("refs", &"r".repeat(128)).is_ok());
        assert!(clean_label("refs", &"r".repeat(129)).is_err());
        assert!(clean_label("ext4", "bad\nlabel").is_err());
    }

    #[test]
    fn refs_is_offered_as_a_format_and_a_tool() {
        assert!(json_formats().contains("\"id\":\"refs\",\"label\":\"ReFS\",\"tool\":\"mkfs.refs\""));
        assert!(json_tools().contains("\"mkfs.refs\":"));
    }

    #[test]
    fn sector_and_block_sizes_are_parsed_as_power_of_two_bytes() {
        assert_eq!(parse_format_size("", "size").unwrap(), None);
        assert_eq!(parse_format_size("512", "size").unwrap(), Some(512));
        assert_eq!(parse_format_size("4K", "size").unwrap(), Some(4096));
        assert_eq!(parse_format_size("4KiB", "size").unwrap(), Some(4096));
        assert_eq!(parse_format_size(" 1M ", "size").unwrap(), Some(1024 * 1024));
        assert!(parse_format_size("256", "size").is_err());
        assert!(parse_format_size("3K", "size").is_err());
        assert!(parse_format_size("4GB", "size").is_err());
        assert!(parse_format_size("512M", "size").is_err());
        assert!(parse_format_size("abc", "size").is_err());
    }

    #[test]
    fn new_partition_format_options_are_passed_to_each_filesystem() {
        let dev = Path::new("/dev/sdb1");
        let both = FormatOptions {
            sector_size: Some(4096),
            block_size: Some(32768),
        };
        let p = format_plan_with_options("xfs", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-f", "-L", "Data", "-s", "size=4096", "-b", "size=32768", "/dev/sdb1"]
        );
        let p = format_plan_with_options("btrfs", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-f", "-L", "Data", "-s", "4096", "-n", "32768", "/dev/sdb1"]
        );
        let p = format_plan_with_options("f2fs", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-f", "-l", "Data", "-w", "4096", "-b", "32768", "/dev/sdb1"]
        );
        let p = format_plan_with_options("ntfs", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-F", "-Q", "-L", "Data", "-s", "4096", "-c", "32768", "/dev/sdb1"]
        );
        let p = format_plan_with_options("exfat", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-F", "-L", "Data", "-s", "4096", "-c", "32768", "/dev/sdb1"]
        );
        let p = format_plan_with_options("vfat", "Data", dev, &both).unwrap();
        assert_eq!(
            p.args,
            vec!["-I", "-n", "Data", "-S", "4096", "-s", "8", "/dev/sdb1"]
        );
        let block_only = FormatOptions {
            sector_size: None,
            block_size: Some(4096),
        };
        let p = format_plan_with_options("ext4", "Data", dev, &block_only).unwrap();
        assert_eq!(
            p.args,
            vec!["-F", "-L", "Data", "-b", "4096", "/dev/sdb1"]
        );
        let p = format_plan_with_options("udf", "Data", dev, &block_only).unwrap();
        assert_eq!(p.tool, if tool_ok("mkudffs") { "mkudffs" } else { "mkfs.udf" });
        assert!(p.args.contains(&"--blocksize=4096".to_string()));
        let p = format_plan_with_options("bcachefs", "Data", dev, &block_only).unwrap();
        assert_eq!(
            p.args,
            vec!["format", "--force", "--fslabel=Data", "--block_size=4096", "/dev/sdb1"]
        );
        let sector_only = FormatOptions {
            sector_size: Some(4096),
            block_size: None,
        };
        let p = format_plan_with_options("zfs", "Data", dev, &sector_only).unwrap();
        assert_eq!(p.args, vec!["create", "-f", "-o", "ashift=12", "Data", "/dev/sdb1"]);
        assert!(format_plan_with_options("ext4", "Data", dev, &sector_only).is_err());
        assert!(format_plan_with_options("udf", "Data", dev, &sector_only).is_err());
        assert!(format_plan_with_options("zfs", "Data", dev, &block_only).is_err());
        let good_vfat = FormatOptions {
            sector_size: Some(4096),
            block_size: Some(8192),
        };
        assert!(format_plan_with_options("vfat", "Data", dev, &good_vfat).is_ok());
        let bad_vfat = FormatOptions {
            sector_size: Some(4096),
            block_size: Some(1024),
        };
        assert!(format_plan_with_options("vfat", "Data", dev, &bad_vfat).is_err());
        assert!(format_plan_with_options("refs", "Data", dev, &block_only).is_err());
    }

    #[test]
    fn filesystems_are_named_consistently() {
        assert_eq!(normalize_fs("FAT32").unwrap(), "vfat");
        assert_eq!(normalize_fs("ZFS").unwrap(), "zfs");
        assert_eq!(normalize_fs("bcachefs").unwrap(), "bcachefs");
        assert_eq!(normalize_fs("ReFS").unwrap(), "refs");
        assert!(normalize_fs("ntfs3").is_err());
    }
}
