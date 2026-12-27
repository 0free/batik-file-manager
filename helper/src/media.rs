// Media metadata of the files: the size of the picture of images and videos
// and the bitrate of audio and video files.
//
// Everything is read from the header of the file, no external program and no
// crate is used. A file whose format is not known simply has no metadata.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

#[derive(Default, Clone, Copy)]
pub struct MediaInfo {
    pub width: u32,
    pub height: u32,
    /// Bits per second.
    pub bitrate: u64,
    /// Seconds.
    pub duration: u64,
}

impl MediaInfo {
    fn empty(&self) -> bool {
        self.width == 0 && self.height == 0 && self.bitrate == 0 && self.duration == 0
    }
}

// ------------------------------------------------------------------ reading

fn read_head(path: &Path, len: usize) -> Option<Vec<u8>> {
    let mut file = File::open(path).ok()?;
    let mut buf = vec![0u8; len];
    let mut filled = 0;
    while filled < len {
        match file.read(&mut buf[filled..]) {
            Ok(0) => break,
            Ok(n) => filled += n,
            Err(_) => return None,
        }
    }
    buf.truncate(filled);
    Some(buf)
}

fn read_tail(path: &Path, len: usize) -> Option<Vec<u8>> {
    let mut file = File::open(path).ok()?;
    let size = file.metadata().ok()?.len();
    if size <= len as u64 {
        return None;
    }
    file.seek(SeekFrom::Start(size - len as u64)).ok()?;
    let mut buf = vec![0u8; len];
    let mut filled = 0;
    while filled < len {
        match file.read(&mut buf[filled..]) {
            Ok(0) => break,
            Ok(n) => filled += n,
            Err(_) => return None,
        }
    }
    buf.truncate(filled);
    Some(buf)
}

fn be16(b: &[u8], o: usize) -> u16 {
    if o + 2 > b.len() {
        return 0;
    }
    ((b[o] as u16) << 8) | b[o + 1] as u16
}

fn be32(b: &[u8], o: usize) -> u32 {
    if o + 4 > b.len() {
        return 0;
    }
    ((b[o] as u32) << 24) | ((b[o + 1] as u32) << 16) | ((b[o + 2] as u32) << 8) | b[o + 3] as u32
}

fn be64(b: &[u8], o: usize) -> u64 {
    if o + 8 > b.len() {
        return 0;
    }
    let mut v = 0u64;
    for i in 0..8 {
        v = (v << 8) | b[o + i] as u64;
    }
    v
}

fn le16(b: &[u8], o: usize) -> u16 {
    if o + 2 > b.len() {
        return 0;
    }
    (b[o] as u16) | ((b[o + 1] as u16) << 8)
}

fn le32(b: &[u8], o: usize) -> u32 {
    if o + 4 > b.len() {
        return 0;
    }
    (b[o] as u32) | ((b[o + 1] as u32) << 8) | ((b[o + 2] as u32) << 16) | ((b[o + 3] as u32) << 24)
}

fn starts_with(b: &[u8], tag: &[u8]) -> bool {
    b.len() >= tag.len() && &b[..tag.len()] == tag
}

// ------------------------------------------------------------------- images

fn png_size(b: &[u8]) -> Option<(u32, u32)> {
    if !starts_with(b, b"\x89PNG\r\n\x1a\n") || b.len() < 24 {
        return None;
    }
    if &b[12..16] != b"IHDR" {
        return None;
    }
    Some((be32(b, 16), be32(b, 20)))
}

fn jpeg_size(b: &[u8]) -> Option<(u32, u32)> {
    if b.len() < 4 || b[0] != 0xff || b[1] != 0xd8 {
        return None;
    }
    let mut i = 2;
    while i + 9 < b.len() {
        if b[i] != 0xff {
            i += 1;
            continue;
        }
        let marker = b[i + 1];
        if marker == 0xff {
            i += 1;
            continue;
        }
        if marker == 0x01 || (0xd0..=0xd7).contains(&marker) || marker == 0xd8 {
            i += 2;
            continue;
        }
        let sof = matches!(
            marker,
            0xc0 | 0xc1
                | 0xc2
                | 0xc3
                | 0xc5
                | 0xc6
                | 0xc7
                | 0xc9
                | 0xca
                | 0xcb
                | 0xcd
                | 0xce
                | 0xcf
        );
        if sof {
            return Some((be16(b, i + 7) as u32, be16(b, i + 5) as u32));
        }
        let len = be16(b, i + 2) as usize;
        if len < 2 {
            return None;
        }
        i += 2 + len;
    }
    None
}

fn gif_size(b: &[u8]) -> Option<(u32, u32)> {
    if !starts_with(b, b"GIF87a") && !starts_with(b, b"GIF89a") {
        return None;
    }
    if b.len() < 10 {
        return None;
    }
    Some((le16(b, 6) as u32, le16(b, 8) as u32))
}

fn bmp_size(b: &[u8]) -> Option<(u32, u32)> {
    if !starts_with(b, b"BM") || b.len() < 26 {
        return None;
    }
    let w = le32(b, 18) as i32;
    let h = le32(b, 22) as i32;
    Some((w.unsigned_abs(), h.unsigned_abs()))
}

fn webp_size(b: &[u8]) -> Option<(u32, u32)> {
    // The chunk type is read from the bytes 12..16, the header has to be
    // that long.
    if b.len() < 16 || !starts_with(b, b"RIFF") || !starts_with(&b[8..], b"WEBP") {
        return None;
    }
    match &b[12..16] {
        b"VP8 " => {
            if b.len() < 30 {
                return None;
            }
            Some(((le16(b, 26) & 0x3fff) as u32, (le16(b, 28) & 0x3fff) as u32))
        }
        b"VP8L" => {
            if b.len() < 25 {
                return None;
            }
            let bits = le32(b, 21);
            Some(((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1))
        }
        b"VP8X" => {
            if b.len() < 30 {
                return None;
            }
            let w = (b[24] as u32) | ((b[25] as u32) << 8) | ((b[26] as u32) << 16);
            let h = (b[27] as u32) | ((b[28] as u32) << 8) | ((b[29] as u32) << 16);
            Some((w + 1, h + 1))
        }
        _ => None,
    }
}

fn ico_size(b: &[u8]) -> Option<(u32, u32)> {
    if b.len() < 6 || b[0] != 0 || b[1] != 0 {
        return None;
    }
    let count = le16(b, 4) as usize;
    let mut best = (0u32, 0u32);
    for i in 0..count {
        let off = 6 + i * 16;
        if off + 16 > b.len() {
            break;
        }
        let w = if b[off] == 0 { 256 } else { b[off] as u32 };
        let h = if b[off + 1] == 0 {
            256
        } else {
            b[off + 1] as u32
        };
        if w > best.0 {
            best = (w, h);
        }
    }
    if best.0 == 0 {
        None
    } else {
        Some(best)
    }
}

fn qoi_size(b: &[u8]) -> Option<(u32, u32)> {
    if !starts_with(b, b"qoif") || b.len() < 14 {
        return None;
    }
    Some((be32(b, 4), be32(b, 8)))
}

fn tiff_size(b: &[u8]) -> Option<(u32, u32)> {
    if b.len() < 8 {
        return None;
    }
    let little = match &b[0..2] {
        b"II" => true,
        b"MM" => false,
        _ => return None,
    };
    let count = if little { le16(b, 6) } else { be16(b, 6) } as usize;
    let mut width = 0u32;
    let mut height = 0u32;
    for i in 0..count {
        let off = 8 + i * 12;
        if off + 12 > b.len() {
            break;
        }
        let tag = if little { le16(b, off) } else { be16(b, off) };
        let value = if little {
            le32(b, off + 8)
        } else {
            be32(b, off + 8)
        };
        match tag {
            0x0100 => width = value,
            0x0101 => height = value,
            _ => {}
        }
    }
    if width == 0 || height == 0 {
        None
    } else {
        Some((width, height))
    }
}

// A number of an attribute of an svg file, the unit is dropped.
fn svg_number(text: &str, name: &str) -> Option<u32> {
    let mut from = 0;
    while let Some(pos) = text[from..].find(name) {
        let at = from + pos;
        // The name has to be an attribute of its own: "width" must not
        // match the end of "stroke-width" or "data-width".
        if let Some(before) = text[..at].chars().next_back() {
            if !before.is_whitespace() && before != '<' {
                from = at + name.len();
                continue;
            }
        }
        let rest = &text[at + name.len()..];
        let rest = rest.trim_start();
        if !rest.starts_with('=') {
            from = at + name.len();
            continue;
        }
        let rest = rest[1..].trim_start();
        if !rest.starts_with('"') && !rest.starts_with('\'') {
            from = at + name.len();
            continue;
        }
        let quote = rest.chars().next().unwrap();
        let rest = &rest[1..];
        if let Some(end) = rest.find(quote) {
            let value = rest[..end]
                .trim()
                .trim_end_matches(['p', 'x', 'u', 'm'])
                .trim();
            if let Ok(number) = value.parse::<f64>() {
                return Some(number.round() as u32);
            }
        }
        from = at + name.len();
    }
    None
}

fn svg_size(b: &[u8]) -> Option<(u32, u32)> {
    let text = String::from_utf8_lossy(b);
    let width = svg_number(&text, "width");
    let height = svg_number(&text, "height");
    if let (Some(w), Some(h)) = (width, height) {
        if w > 0 && h > 0 {
            return Some((w, h));
        }
    }
    // The view box holds the size when no width is given.
    if let Some(pos) = text.find("viewBox") {
        let rest = &text[pos..];
        if let Some(quote) = rest.find('"') {
            let rest = &rest[quote + 1..];
            if let Some(end) = rest.find('"') {
                let parts: Vec<&str> = rest[..end].split_whitespace().collect();
                if parts.len() == 4 {
                    let w = parts[2].parse::<f64>().ok()?;
                    let h = parts[3].parse::<f64>().ok()?;
                    if w > 0.0 && h > 0.0 {
                        return Some((w.round() as u32, h.round() as u32));
                    }
                }
            }
        }
    }
    None
}

fn image_size(b: &[u8]) -> Option<(u32, u32)> {
    if let Some(size) = png_size(b) {
        return Some(size);
    }
    if let Some(size) = jpeg_size(b) {
        return Some(size);
    }
    if let Some(size) = gif_size(b) {
        return Some(size);
    }
    if let Some(size) = bmp_size(b) {
        return Some(size);
    }
    if let Some(size) = webp_size(b) {
        return Some(size);
    }
    if let Some(size) = ico_size(b) {
        return Some(size);
    }
    if let Some(size) = qoi_size(b) {
        return Some(size);
    }
    if let Some(size) = tiff_size(b) {
        return Some(size);
    }
    if starts_with(b, b"<svg") || starts_with(b, b"<?xml") {
        return svg_size(b);
    }
    None
}

// ------------------------------------------------------------ mp4 family

// The callback that receives the boxes of a file.
type BoxFn<'a> = dyn FnMut(&[u8], [u8; 4], usize, usize) + 'a;

// Walk the boxes of a range and hand every box to the callback.
fn walk_boxes<'a>(b: &[u8], mut pos: usize, end: usize, f: &mut BoxFn<'a>) {
    while end >= 8 && pos <= end - 8 {
        let size = be32(b, pos) as usize;
        let mut typ = [0u8; 4];
        typ.copy_from_slice(&b[pos + 4..pos + 8]);
        let (start, next) = if size == 1 {
            if pos + 16 > end {
                return;
            }
            let large = be64(b, pos + 8) as usize;
            (pos + 16, pos + large)
        } else if size == 0 {
            (pos + 8, end)
        } else {
            (pos + 8, pos + size)
        };
        if next <= pos || next < start || start > end {
            return;
        }
        // A box that is not complete in the buffer is walked with the part
        // of it that is there: the header of a movie can be bigger than the
        // part of the file that was read.
        let stop = if next > end { end } else { next };
        f(b, typ, start, stop);
        if next > end {
            return;
        }
        pos = next;
    }
}

fn mp4_times(b: &[u8], start: usize, end: usize) -> (u64, u64) {
    // The time scale and the duration of a movie or a media header.
    if start >= end {
        return (0, 0);
    }
    let version = b[start];
    if version == 1 {
        if start + 28 > end {
            return (0, 0);
        }
        (be32(b, start + 20) as u64, be64(b, start + 24))
    } else {
        if start + 20 > end {
            return (0, 0);
        }
        (be32(b, start + 12) as u64, be32(b, start + 16) as u64)
    }
}

struct Mp4State {
    info: MediaInfo,
    movie_time: (u64, u64),
    media_time: (u64, u64),
}

fn mp4_moov(b: &[u8], start: usize, end: usize, state: &mut Mp4State) {
    walk_boxes(b, start, end, &mut |b, typ, s, e| {
        if &typ == b"mvhd" {
            state.movie_time = mp4_times(b, s, e);
        } else if &typ == b"trak" {
            mp4_trak(b, s, e, state);
        }
    });
}

fn mp4_trak(b: &[u8], start: usize, end: usize, state: &mut Mp4State) {
    walk_boxes(b, start, end, &mut |b, typ, s, e| {
        if &typ == b"tkhd" {
            // The width and the height are the last two fields of the track
            // header.
            if e.saturating_sub(s) >= 8 {
                let w = be32(b, e - 8) >> 16;
                let h = be32(b, e - 4) >> 16;
                if w > 0 {
                    state.info.width = w;
                }
                if h > 0 {
                    state.info.height = h;
                }
            }
        } else if &typ == b"mdia" {
            mp4_mdia(b, s, e, state);
        }
    });
}

fn mp4_mdia(b: &[u8], start: usize, end: usize, state: &mut Mp4State) {
    walk_boxes(b, start, end, &mut |b, typ, s, e| {
        if &typ == b"mdhd" {
            state.media_time = mp4_times(b, s, e);
        } else if &typ == b"minf" {
            mp4_minf(b, s, e, state);
        }
    });
}

fn mp4_minf(b: &[u8], start: usize, end: usize, state: &mut Mp4State) {
    walk_boxes(b, start, end, &mut |b, typ, s, e| {
        if &typ == b"stbl" {
            walk_boxes(b, s, e, &mut |b, typ, s, e| {
                if &typ == b"stsd" {
                    mp4_sample(b, s, e, &mut state.info);
                }
            });
        }
    });
}

fn mp4_parse(b: &[u8]) -> Option<MediaInfo> {
    let mut state = Mp4State {
        info: MediaInfo::default(),
        movie_time: (0, 0),
        media_time: (0, 0),
    };
    walk_boxes(b, 0, b.len(), &mut |b, typ, start, end| {
        if &typ == b"moov" {
            mp4_moov(b, start, end, &mut state);
        }
    });

    let (scale, duration) = if state.media_time.1 > 0 {
        state.media_time
    } else {
        state.movie_time
    };
    if scale > 0 && duration > 0 {
        state.info.duration = duration / scale;
    }
    let info = state.info;
    // A file of sound in an mp4 has no picture, but its length is known.
    if (info.width == 0 || info.height == 0) && info.duration == 0 {
        return None;
    }
    Some(info)
}

// The sample description holds the size of the picture.
fn mp4_sample(b: &[u8], start: usize, end: usize, info: &mut MediaInfo) {
    if start + 16 > end {
        return;
    }
    let count = be32(b, start + 4) as usize;
    let mut pos = start + 8;
    for _ in 0..count {
        if pos + 16 > end {
            return;
        }
        let size = be32(b, pos) as usize;
        if size < 16 || pos + size > end {
            return;
        }
        let mut format = [0u8; 4];
        format.copy_from_slice(&b[pos + 4..pos + 8]);
        let picture = matches!(
            &format,
            b"avc1"
                | b"avc3"
                | b"hvc1"
                | b"hev1"
                | b"mp4v"
                | b"av01"
                | b"vp08"
                | b"vp09"
                | b"jpeg"
                | b"mjpg"
                | b"s263"
        );
        if picture && pos + 36 <= end {
            let w = be16(b, pos + 32) as u32;
            let h = be16(b, pos + 34) as u32;
            if w > 0 {
                info.width = w;
            }
            if h > 0 {
                info.height = h;
            }
        }
        pos += size;
    }
}

/// The part of the movie header that is read. The beginning of it holds the
/// length of the video and the size of its pictures.
const MOOV_HEAD: usize = 1 << 16;

/// Read a part of a file that stands at a given place.
fn read_at(file: &mut File, place: u64, len: usize) -> Option<Vec<u8>> {
    file.seek(SeekFrom::Start(place)).ok()?;
    let mut buf = vec![0u8; len];
    let mut filled = 0;
    while filled < len {
        match file.read(&mut buf[filled..]) {
            Ok(0) => break,
            Ok(n) => filled += n,
            Err(_) => return None,
        }
    }
    buf.truncate(filled);
    Some(buf)
}

/// The place and the length of the movie header of a mp4 file.
///
/// The boxes of the file are walked with seeks, only the head of every box
/// is read. The walk stops when the boxes do not make sense any more.
fn mp4_moov_place(file: &mut File, size: u64) -> Option<(u64, u64)> {
    let mut place: u64 = 0;
    for _ in 0..64 {
        if place + 8 > size {
            return None;
        }
        let head = match read_at(file, place, 16) {
            Some(head) => head,
            None => return None,
        };
        if head.len() < 8 {
            return None;
        }
        let mut box_size = be32(&head, 0) as u64;
        let kind = &head[4..8];
        if box_size == 1 {
            // The size is in the bytes that follow the marker.
            if head.len() < 16 {
                return None;
            }
            box_size = be64(&head, 8);
        }
        if box_size == 0 {
            // The box goes to the end of the file.
            box_size = size - place;
        }
        if kind == b"moov" {
            return Some((place, box_size));
        }
        if box_size < 8 {
            return None;
        }
        place += box_size;
    }
    None
}

/// The information of a movie header. The buffer holds the box of the header
/// and the beginning of it.
fn mp4_moov_parse(b: &[u8]) -> Option<MediaInfo> {
    if b.len() < 8 {
        return None;
    }
    // The children of the header start after the box of it.
    let start = if be32(b, 0) == 1 { 16 } else { 8 };
    if start >= b.len() {
        return None;
    }
    let mut state = Mp4State {
        info: MediaInfo::default(),
        movie_time: (0, 0),
        media_time: (0, 0),
    };
    mp4_moov(b, start, b.len(), &mut state);

    let (scale, duration) = if state.media_time.1 > 0 {
        state.media_time
    } else {
        state.movie_time
    };
    if scale > 0 && duration > 0 {
        state.info.duration = duration / scale;
    }
    let info = state.info;
    // A file of sound in an mp4 has no picture, but its length is known.
    if (info.width == 0 || info.height == 0) && info.duration == 0 {
        return None;
    }
    Some(info)
}

fn mp4_info(path: &Path, size: u64) -> Option<MediaInfo> {
    let mut info = mp4_info_at(path, size)?;
    if info.duration > 0 {
        info.bitrate = size
            .saturating_mul(8)
            .checked_div(info.duration)
            .unwrap_or(0);
    }
    Some(info)
}

fn mp4_info_at(path: &Path, size: u64) -> Option<MediaInfo> {
    // The movie header is read where it stands. It is often at the end of
    // the file and it can be bigger than the part of the file that is read
    // at the beginning, so the boxes of the file are walked with seeks.
    if let Some(mut file) = File::open(path).ok() {
        if let Some((place, _len)) = mp4_moov_place(&mut file, size) {
            // Only the beginning of the header is read: it holds the length
            // of the video and the size of its pictures, the tables of the
            // pictures are of no use here.
            if let Some(buf) = read_at(&mut file, place, MOOV_HEAD) {
                if let Some(info) = mp4_moov_parse(&buf) {
                    return Some(info);
                }
            }
        }
    }
    // The header may also be in the part of the file that is read at the
    // beginning or at its end.
    let head = read_head(path, 1 << 16)?;
    if let Some(info) = mp4_parse(&head) {
        return Some(info);
    }
    if size > (1 << 17) {
        if let Some(tail) = read_tail(path, 1 << 17) {
            if let Some(info) = mp4_parse(&tail) {
                return Some(info);
            }
        }
    }
    None
}

// ---------------------------------------------------------------- matroska

// The id of an element keeps the marker bits of its first byte.
fn ebml_id(b: &[u8], pos: usize) -> Option<(u64, usize)> {
    if pos >= b.len() {
        return None;
    }
    let first = b[pos];
    if first == 0 {
        return None;
    }
    let length = first.leading_zeros() as usize + 1;
    if length > 8 || pos + length > b.len() {
        return None;
    }
    let mut value = 0u64;
    for i in 0..length {
        value = (value << 8) | b[pos + i] as u64;
    }
    Some((value, length))
}

// The size of an element, the marker bits are dropped. The flag tells that
// the size is not known.
fn ebml_size(b: &[u8], pos: usize) -> Option<(u64, usize, bool)> {
    if pos >= b.len() {
        return None;
    }
    let first = b[pos];
    if first == 0 {
        return None;
    }
    let length = first.leading_zeros() as usize + 1;
    if length > 8 || pos + length > b.len() {
        return None;
    }
    let mut value = (first as u64) & ((1u64 << (8 - length)) - 1);
    for i in 1..length {
        value = (value << 8) | b[pos + i] as u64;
    }
    // A size that is not known is written with all its bits set.
    let unknown = value == (1u64 << (7 * length)) - 1;
    Some((value, length, unknown))
}

fn ebml_number(b: &[u8], pos: usize, len: usize) -> u64 {
    let mut v = 0u64;
    for i in 0..len {
        if pos + i < b.len() {
            v = (v << 8) | b[pos + i] as u64;
        }
    }
    v
}

fn ebml_float(b: &[u8], pos: usize, len: usize) -> f64 {
    match len {
        4 => f32::from_be_bytes([b[pos], b[pos + 1], b[pos + 2], b[pos + 3]]) as f64,
        8 => f64::from_be_bytes([
            b[pos],
            b[pos + 1],
            b[pos + 2],
            b[pos + 3],
            b[pos + 4],
            b[pos + 5],
            b[pos + 6],
            b[pos + 7],
        ]),
        _ => 0.0,
    }
}

// The elements of the matroska file that are needed, by their id.
const MKV_SEGMENT: u64 = 0x18538067;
const MKV_INFO: u64 = 0x1549a966;
const MKV_TIMECODE_SCALE: u64 = 0x2ad7b1;
const MKV_DURATION: u64 = 0x4489;
const MKV_TRACKS: u64 = 0x1654ae6b;
const MKV_TRACK_ENTRY: u64 = 0xae;
const MKV_VIDEO: u64 = 0xe0;
const MKV_PIXEL_WIDTH: u64 = 0xb0;
const MKV_PIXEL_HEIGHT: u64 = 0xba;

struct MkvState {
    scale: u64,
    duration: f64,
    width: u32,
    height: u32,
}

fn mkv_walk(b: &[u8], mut pos: usize, end: usize, state: &mut MkvState, depth: usize) {
    if depth > 6 {
        return;
    }
    while pos < end {
        let id = match ebml_id(b, pos) {
            Some((id, len)) => {
                pos += len;
                id
            }
            None => return,
        };
        let (size, len, unknown) = match ebml_size(b, pos) {
            Some(v) => v,
            None => return,
        };
        pos += len;
        let start = pos;
        // A header that reaches past the part that is read leaves no room
        // for its element. Taking the end for its start would underflow
        // every length below and walk over the memory of the process.
        if start > end {
            return;
        }
        let stop = if unknown {
            end
        } else {
            start.saturating_add(size as usize).min(end)
        };
        if stop < start {
            return;
        }
        match id {
            MKV_INFO | MKV_TRACKS | MKV_TRACK_ENTRY | MKV_VIDEO | MKV_SEGMENT => {
                mkv_walk(b, start, stop, state, depth + 1)
            }
            MKV_TIMECODE_SCALE => state.scale = ebml_number(b, start, stop - start),
            MKV_DURATION => state.duration = ebml_float(b, start, stop - start),
            MKV_PIXEL_WIDTH => state.width = ebml_number(b, start, stop - start) as u32,
            MKV_PIXEL_HEIGHT => state.height = ebml_number(b, start, stop - start) as u32,
            _ => {}
        }
        pos = stop;
    }
}

fn mkv_parse(b: &[u8]) -> Option<MediaInfo> {
    let mut state = MkvState {
        scale: 1_000_000,
        duration: 0.0,
        width: 0,
        height: 0,
    };
    mkv_walk(b, 0, b.len(), &mut state, 0);

    let mut info = MediaInfo {
        width: state.width,
        height: state.height,
        ..Default::default()
    };
    if state.duration > 0.0 {
        let seconds = state.duration * state.scale as f64 / 1_000_000_000.0;
        info.duration = seconds as u64;
    }
    if info.empty() {
        None
    } else {
        Some(info)
    }
}

// --------------------------------------------------------------------- avi

struct AviState {
    info: MediaInfo,
    frames: u64,
    usec: u64,
    bytes_per_second: u64,
    found: bool,
}

fn avi_walk(b: &[u8], mut pos: usize, end: usize, state: &mut AviState) {
    while end >= 8 && pos <= end - 8 {
        let mut id = [0u8; 4];
        id.copy_from_slice(&b[pos..pos + 4]);
        let size = le32(b, pos + 4) as usize;
        let start = pos + 8;
        if start > end {
            return;
        }
        // AVI sizes are unsigned 32-bit values, adding them can overflow
        // usize arithmetic on the checked path, so clamp via saturating ops.
        let stop = if start.saturating_add(size) > end {
            end
        } else {
            start + size
        };
        if &id == b"LIST" {
            // The payload of a list starts with the name of the list.
            if start + 4 <= stop {
                avi_walk(b, start + 4, stop, state);
            }
        } else if &id == b"avih" && start + 40 <= stop {
            state.usec = le32(b, start) as u64;
            state.bytes_per_second = le32(b, start + 4) as u64;
            state.frames = le32(b, start + 16) as u64;
            state.info.width = le32(b, start + 32);
            state.info.height = le32(b, start + 36);
            state.found = true;
        }
        pos = start.saturating_add(size).saturating_add(size & 1);
    }
}

fn avi_info(b: &[u8]) -> Option<MediaInfo> {
    if b.len() < 12 || !starts_with(b, b"RIFF") || !starts_with(&b[8..], b"AVI ") {
        return None;
    }
    let mut state = AviState {
        info: MediaInfo::default(),
        frames: 0,
        usec: 0,
        bytes_per_second: 0,
        found: false,
    };
    avi_walk(b, 12, b.len(), &mut state);
    if !state.found {
        return None;
    }
    let mut info = state.info;
    if state.usec > 0 && state.frames > 0 {
        info.duration = state.frames * state.usec / 1_000_000;
    }
    info.bitrate = state.bytes_per_second * 8;
    Some(info)
}

// -------------------------------------------------------------------- audio

fn mp3_info(b: &[u8], size: u64) -> Option<MediaInfo> {
    // The first frame of the stream, the tag at the start is skipped.
    let mut pos = 0usize;
    if starts_with(b, b"ID3") && b.len() > 10 {
        let tag = ((b[6] as usize & 0x7f) << 21)
            | ((b[7] as usize & 0x7f) << 14)
            | ((b[8] as usize & 0x7f) << 7)
            | (b[9] as usize & 0x7f);
        pos = 10 + tag;
    }
    let mut i = pos;
    while i + 4 < b.len() {
        if b[i] == 0xff && (b[i + 1] & 0xe0) == 0xe0 {
            break;
        }
        i += 1;
    }
    if i + 4 > b.len() {
        return None;
    }
    let header = be32(b, i);
    let version = (header >> 19) & 0x03;
    let layer = (header >> 17) & 0x03;
    let bitrate_index = ((header >> 12) & 0x0f) as usize;
    let rate_index = ((header >> 10) & 0x03) as usize;
    if layer != 1 || bitrate_index == 0 || bitrate_index == 15 || rate_index == 3 {
        return None;
    }
    const V1_L3: [u32; 16] = [
        0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0,
    ];
    const V2_L3: [u32; 16] = [
        0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0,
    ];
    let bitrate = if version == 3 {
        V1_L3[bitrate_index]
    } else {
        V2_L3[bitrate_index]
    };
    const RATES: [[u32; 3]; 3] = [
        [44100, 48000, 32000],
        [22050, 24000, 16000],
        [11025, 12000, 8000],
    ];
    let rate = match version {
        3 => RATES[0][rate_index],
        2 => RATES[1][rate_index],
        0 => RATES[2][rate_index],
        _ => return None,
    };
    if bitrate == 0 || rate == 0 {
        return None;
    }
    let mut info = MediaInfo {
        bitrate: bitrate as u64 * 1000,
        ..Default::default()
    };
    let audio = size.saturating_sub(pos as u64);
    if audio > 0 {
        info.duration = audio
            .saturating_mul(8)
            .checked_div(bitrate as u64 * 1000)
            .unwrap_or(0);
    }
    Some(info)
}

fn flac_info(b: &[u8], size: u64) -> Option<MediaInfo> {
    if !starts_with(b, b"fLaC") || b.len() < 42 {
        return None;
    }
    // The stream information is the first metadata block of the file: its
    // four byte block header follows the marker, the data follows that.
    let pos = 4;
    let block = b[pos] & 0x7f;
    if block != 0 {
        return None;
    }
    let length = ((b[pos + 1] as u32) << 16) | ((b[pos + 2] as u32) << 8) | b[pos + 3] as u32;
    let start = pos + 4;
    if start + 18 > b.len() || length < 18 {
        return None;
    }
    let packed = be64(b, start + 10);
    let rate = (packed >> 44) & 0xfffff;
    let samples = packed & 0xfffffffff;
    if rate == 0 {
        return None;
    }
    let mut info = MediaInfo {
        duration: samples.checked_div(rate).unwrap_or(0),
        ..Default::default()
    };
    if info.duration > 0 {
        info.bitrate = size
            .saturating_mul(8)
            .checked_div(info.duration)
            .unwrap_or(0);
    }
    Some(info)
}

fn wav_info(b: &[u8], file_size: u64) -> Option<MediaInfo> {
    if b.len() < 12 || !starts_with(b, b"RIFF") || !starts_with(&b[8..], b"WAVE") {
        return None;
    }
    let mut byte_rate = 0u32;
    let mut data_size = 0u32;
    let mut pos = 12;
    while pos + 8 <= b.len() {
        let mut id = [0u8; 4];
        id.copy_from_slice(&b[pos..pos + 4]);
        let size = le32(b, pos + 4);
        let start = pos + 8;
        match &id {
            b"fmt " => {
                if start + 16 <= b.len() {
                    byte_rate = le32(b, start + 8);
                }
            }
            b"data" => {
                // A bogus chunk size larger than the file must not produce a
                // bogus duration, clamp to the bytes that really exist.
                // The sound data can run past the head that was read, so
                // the size of the file is the limit, not of the head.
                let actual =
                    (file_size as usize).saturating_sub(start) as u32;
                data_size = if size > actual { actual } else { size };
            }
            _ => {}
        }
        pos = start + size as usize + (size as usize & 1);
    }
    if byte_rate == 0 {
        return None;
    }
    let mut info = MediaInfo {
        bitrate: byte_rate as u64 * 8,
        ..Default::default()
    };
    if data_size > 0 {
        info.duration = (data_size as u64)
            .checked_div(byte_rate as u64)
            .unwrap_or(0);
    }
    Some(info)
}

// ------------------------------------------------------------------- probe

// Read the metadata of a file, the format is picked by the extension.
pub fn probe(path: &Path, ext: &str, size: u64) -> Option<MediaInfo> {
    let ext = ext.to_lowercase();
    let head_len = match ext.as_str() {
        "mp4" | "m4v" | "mov" | "m4a" | "3gp" | "3g2" => return mp4_info(path, size),
        "mkv" | "webm" | "mka" => {
            let head = read_head(path, 1 << 16)?;
            let mut info = mkv_parse(&head).unwrap_or_default();
            if info.duration > 0 {
                info.bitrate = size
                    .saturating_mul(8)
                    .checked_div(info.duration)
                    .unwrap_or(0);
            }
            return if info.empty() { None } else { Some(info) };
        }
        "avi" => {
            let head = read_head(path, 1 << 16)?;
            return avi_info(&head);
        }
        "mp3" => {
            let head = read_head(path, 1 << 16)?;
            return mp3_info(&head, size);
        }
        "flac" => {
            let head = read_head(path, 1 << 16)?;
            return flac_info(&head, size);
        }
        "wav" => {
            let head = read_head(path, 1 << 16)?;
            return wav_info(&head, size);
        }
        "svg" => {
            let head = read_head(path, 1 << 16)?;
            let (w, h) = svg_size(&head)?;
            return Some(MediaInfo {
                width: w,
                height: h,
                ..Default::default()
            });
        }
        "png" | "jpg" | "jpeg" | "gif" | "bmp" | "webp" | "ico" | "qoi" | "tif" | "tiff" => 1 << 14,
        _ => return None,
    };
    let head = read_head(path, head_len)?;
    let (w, h) = image_size(&head)?;
    Some(MediaInfo {
        width: w,
        height: h,
        ..Default::default()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_length_of_a_flac_file_is_read() {
        let mut bytes = Vec::new();
        bytes.extend_from_slice(b"fLaC");
        bytes.extend_from_slice(&[0x00, 0x00, 0x00, 0x22]);
        bytes.extend_from_slice(&[0u8; 10]);
        let packed: u64 = (44100u64 << 44) | (1u64 << 41) | (15u64 << 36) | 441_000u64;
        bytes.extend_from_slice(&packed.to_be_bytes());
        bytes.resize(4 + 4 + 34, 0);
        let info = flac_info(&bytes, bytes.len() as u64).expect("a flac file");
        assert_eq!(info.duration, 10);
    }

    #[test]
    fn an_svg_size_is_not_taken_from_another_attribute() {
        let b = br#"<svg stroke-width="2" width="24" height="12"></svg>"#;
        assert_eq!(svg_size(b), Some((24, 12)));
        let b = br#"<svg viewBox="0 0 32 16"></svg>"#;
        assert_eq!(svg_size(b), Some((32, 16)));
    }

    #[test]
    fn short_riff_headers_are_ignored_without_panicking() {
        for bytes in [
            b"RIFF".as_slice(),
            b"RIFF1234".as_slice(),
            b"RIFF1234W".as_slice(),
        ] {
            assert!(webp_size(bytes).is_none());
            assert!(avi_info(bytes).is_none());
            assert!(wav_info(bytes, bytes.len() as u64).is_none());
        }
    }
}
