// The video player of batik.
//
// There is no media library in the toolkit, so the pictures of a video are
// decoded by ffmpeg and written as jpeg pictures. The program reads them one
// after the other and tells the interface how far the video is.

use std::fs;
use std::io::{Read, Write};
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::thread;

/// The signal that ends a process.
const SIGKILL: i32 = 9;
/// The option of prctl that sets the signal for the death of the parent.
const PR_SET_PDEATHSIG: i32 = 1;

extern "C" {
    fn prctl(option: i32, ...) -> i32;
}

/// The largest picture that is decoded. A bigger one would cost more time
/// and more memory than it is worth.
const MAX_WIDTH: u32 = 960;
const MAX_HEIGHT: u32 = 540;

/// The most room that the picture of one frame may take in the memory of
/// the helper. A video whose picture is bigger than that is not played.
const MAX_PICTURE: usize = 64 << 20;

/// Start ffmpeg. The child dies with the helper, so that no decoder stays
/// behind when the player is closed.
fn spawn(args: &[String]) -> std::io::Result<Child> {
    // The private copy of the helper is used when the system's ffmpeg does
    // not run; when neither runs the error is told as an io error.
    let (program, _) = match crate::ffmpeg::resolve("ffmpeg") {
        Ok(found) => found,
        Err(message) => {
            return Err(std::io::Error::new(
                std::io::ErrorKind::NotFound,
                message,
            ));
        }
    };
    unsafe {
        Command::new(&program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .pre_exec(|| {
                // The child is killed when the helper dies.
                prctl(PR_SET_PDEATHSIG, SIGKILL);
                Ok(())
            })
            .spawn()
    }
}

/// Read everything the child writes into its error output. It is done in a
/// thread, so that a decoder that writes much cannot block.
fn read_stderr(child: &mut Child) -> thread::JoinHandle<String> {
    let pipe = child.stderr.take();
    thread::spawn(move || {
        let mut text = String::new();
        if let Some(mut pipe) = pipe {
            let _ = pipe.read_to_string(&mut text);
        }
        text
    })
}

/// The last line of the error output of a decoder, it holds the reason why
/// it gave up.
fn last_line(text: &str) -> String {
    let mut out = String::new();
    for line in text.lines() {
        let line = line.trim();
        if !line.is_empty() {
            out = line.to_string();
        }
    }
    out
}

/// The place where a jpeg picture starts.
const JPEG_START: [u8; 2] = [0xFF, 0xD8];

/// The length of the jpeg picture at the beginning of the data, if it is
/// complete. None means that more data is needed.
///
/// The picture is walked marker by marker, so that a picture in the data of
/// the picture (a small picture in the exif data for example) does not end
/// the search too early.
fn jpeg_length(data: &[u8]) -> Option<usize> {
    if data.len() < 4 || data[0] != JPEG_START[0] || data[1] != JPEG_START[1] {
        return None;
    }
    let mut i = 2usize;
    while i + 1 < data.len() {
        if data[i] != 0xFF {
            return None;
        }
        let marker = data[i + 1];
        i += 2;
        match marker {
            // The start of a picture, a temporary marker and the restarts
            // have no length of their own.
            0xD8 | 0x01 | 0xD0..=0xD7 => continue,
            // The end of the picture.
            0xD9 => return Some(i),
            // A fill byte, the marker follows it.
            0xFF => {
                i -= 1;
                continue;
            }
            // The start of the picture data: the data follows the header and
            // ends at the next marker.
            0xDA => {
                if i + 1 >= data.len() {
                    return None;
                }
                let len = ((data[i] as usize) << 8) | data[i + 1] as usize;
                if len < 2 {
                    return None;
                }
                i += len;
                loop {
                    if i >= data.len() {
                        return None;
                    }
                    if data[i] == 0xFF {
                        if i + 1 >= data.len() {
                            return None;
                        }
                        let inner = data[i + 1];
                        // A 0xFF in the data is followed by a 0x00, a
                        // restart marker ends a part of the data.
                        if inner == 0x00 || (0xD0..=0xD7).contains(&inner) {
                            i += 2;
                            continue;
                        }
                        break;
                    }
                    i += 1;
                }
                continue;
            }
            // Every other marker has a length of its own.
            _ => {
                if i + 1 >= data.len() {
                    return None;
                }
                let len = ((data[i] as usize) << 8) | data[i + 1] as usize;
                if len < 2 {
                    return None;
                }
                i += len;
            }
        }
    }
    None
}

/// The place where the next jpeg picture starts.
fn find_start(data: &[u8]) -> Option<usize> {
    if data.len() < 2 {
        return None;
    }
    (0..=data.len() - 2).find(|&i| data[i] == JPEG_START[0] && data[i + 1] == JPEG_START[1])
}

/// The colours that tell that a video is in the high dynamic range.
fn is_hdr(transfer: &str, primaries: &str) -> bool {
    transfer == "smpte2084" || transfer == "arib-std-b67" || primaries == "bt2020"
}

/// The turn that the file itself asks for, in degrees.
fn file_rotation(root: &crate::J) -> i32 {
    let mut turn = 0i32;
    if let Some(crate::J::Arr(streams)) = crate::jget(root, "streams") {
        for stream in streams {
            if let Some(crate::J::Arr(parts)) = crate::jget(stream, "side_data_list") {
                for part in parts {
                    if let Some(crate::J::Num(value)) = crate::jget(part, "rotation") {
                        let mut angle = *value as i32;
                        while angle < 0 {
                            angle += 360;
                        }
                        turn = angle % 360;
                    }
                }
            }
        }
    }
    turn
}


/// The program that reads the files of sound and video. The private copy of
/// the helper is used when the system's ffprobe does not run.
fn probe_command() -> Result<Command, String> {
    let (program, _) = crate::ffmpeg::resolve("ffprobe")?;
    Ok(Command::new(&program))
}
/// The length and the loudness of a file of sound.
///
/// The helper can find the length of a few kinds of sound by itself, the
/// other ones are asked of ffprobe.
pub fn cmd_audio_info(args: &[String]) -> Result<String, String> {
    if args.is_empty() {
        return Err("audio-info requires a file".into());
    }
    crate::require_regular_file(&PathBuf::from(&args[0]))?;
    let output = probe_command().map_err(|e| format!("ffprobe: {}", e))?
        .args([
            "-v",
            "error",
            "-show_entries",
            "format=duration,bit_rate",
            "-of",
            "json",
        ])
        .arg(&args[0])
        .output()
        .map_err(|e| format!("ffprobe error: {}", e))?;
    if !output.status.success() {
        let err = last_line(&String::from_utf8_lossy(&output.stderr));
        return Err(if err.is_empty() {
            "the sound could not be read".into()
        } else {
            err
        });
    }
    let text = String::from_utf8_lossy(&output.stdout).to_string();
    let root = crate::json_parse(&text).ok_or("the answer of ffprobe could not be read")?;

    let mut duration = 0.0f64;
    let mut bitrate = 0u64;
    if let Some(format) = crate::jget(&root, "format") {
        if let Some(crate::J::Str(value)) = crate::jget(format, "duration") {
            duration = value.parse::<f64>().unwrap_or(0.0);
        }
        if let Some(crate::J::Str(value)) = crate::jget(format, "bit_rate") {
            bitrate = value.parse::<u64>().unwrap_or(0);
        }
    }

    Ok(format!(
        "{{\"ok\":true,\"duration\":{},\"bitrate\":{}}}",
        duration, bitrate
    ))
}

/// The length and the streams of a video.
pub fn cmd_video_info(args: &[String]) -> Result<String, String> {
    if args.is_empty() {
        return Err("video-info requires a file".into());
    }
    crate::require_regular_file(&PathBuf::from(&args[0]))?;
    let output = probe_command().map_err(|e| format!("ffprobe: {}", e))?
        .args([
            "-v",
            "error",
            "-show_entries",
            "format=duration:stream=codec_type,width,height,color_transfer,color_primaries:stream_side_data_list",
            "-of",
            "json",
        ])
        .arg(&args[0])
        .output()
        .map_err(|e| format!("ffprobe error: {}", e))?;
    if !output.status.success() {
        let err = last_line(&String::from_utf8_lossy(&output.stderr));
        return Err(if err.is_empty() {
            "the video could not be read".into()
        } else {
            err
        });
    }
    let text = String::from_utf8_lossy(&output.stdout).to_string();
    let root = crate::json_parse(&text).ok_or("the answer of ffprobe could not be read")?;

    let mut duration = 0.0f64;
    if let Some(format) = crate::jget(&root, "format") {
        if let Some(crate::J::Str(value)) = crate::jget(format, "duration") {
            duration = value.parse::<f64>().unwrap_or(0.0);
        }
    }
    let mut width = 0u32;
    let mut height = 0u32;
    let mut audio = false;
    let mut transfer = String::new();
    let mut primaries = String::new();
    if let Some(crate::J::Arr(streams)) = crate::jget(&root, "streams") {
        for stream in streams {
            let kind = match crate::jget(stream, "codec_type") {
                Some(crate::J::Str(kind)) => kind.clone(),
                _ => continue,
            };
            if kind == "audio" {
                audio = true;
                continue;
            }
            if kind != "video" || width != 0 {
                continue;
            }
            if let Some(crate::J::Num(value)) = crate::jget(stream, "width") {
                width = *value as u32;
            }
            if let Some(crate::J::Num(value)) = crate::jget(stream, "height") {
                height = *value as u32;
            }
            if let Some(crate::J::Str(value)) = crate::jget(stream, "color_transfer") {
                transfer = value.clone();
            }
            if let Some(crate::J::Str(value)) = crate::jget(stream, "color_primaries") {
                primaries = value.clone();
            }
        }
    }

    Ok(format!(
        "{{\"ok\":true,\"duration\":{},\"width\":{},\"height\":{},\"audio\":{},\"hdr\":{},\"rotation\":{}}}",
        duration,
        width,
        height,
        crate::jbool(audio),
        crate::jbool(is_hdr(&transfer, &primaries)),
        file_rotation(&root)
    ))
}

/// The filter that makes the pictures of a video.
///
/// The video is turned first, then it is made smaller, and the colours are
/// brought down to the ordinary range at the end when the video is a high
/// dynamic range one.
fn video_filter(max_width: u32, max_height: u32, rotation: u32, tonemap: bool) -> String {
    let mut parts: Vec<String> = Vec::new();
    match rotation {
        90 => parts.push("transpose=1".to_string()),
        180 => parts.push("transpose=1,transpose=1".to_string()),
        270 => parts.push("transpose=2".to_string()),
        _ => {}
    }
    if max_width > 0 && max_height > 0 {
        parts.push(format!(
            "scale=w='min({},iw)':h='min({},ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
            max_width, max_height
        ));
    }
    if tonemap {
        parts.push("zscale=t=linear:npl=100".to_string());
        parts.push("format=gbrpf32le".to_string());
        parts.push("zscale=p=bt709".to_string());
        parts.push("tonemap=tonemap=hable:desat=0".to_string());
        parts.push("zscale=t=bt709:m=bt709:r=tv".to_string());
        parts.push("format=yuv420p".to_string());
    }
    parts.join(",")
}

/// The arguments of the decoder, the part that is the same for every video.
fn decoder_args(file: &str, start: f64) -> Vec<String> {
    let mut args: Vec<String> = vec![
        "-hide_banner".into(),
        "-loglevel".into(),
        "error".into(),
        "-nostdin".into(),
        // The video is read as fast as it is played, not faster.
        "-re".into(),
    ];
    if start > 0.0 {
        args.push("-ss".into());
        args.push(format!("{:.3}", start));
    }
    args.push("-i".into());
    args.push(file.to_string());
    args
}

/// The pictures of a video, one after the other.
///
/// Every picture is written to the file that is given, the name of the
/// picture grows with every one of them, so that the interface reads it
/// again.
pub fn cmd_video_frames(args: &[String]) -> Result<String, String> {
    if args.len() < 4 {
        return Err("video-frames requires <file> <output> <start> <fps>".into());
    }
    let file = args[0].clone();
    crate::require_regular_file(&PathBuf::from(&file))?;
    let output = PathBuf::from(&args[1]);
    let start: f64 = args[2].parse().unwrap_or(0.0);
    let fps: u32 = args[3].parse().unwrap_or(25).clamp(1, 60);
    // The size of the pictures, the turn and the tone mapping are optional.
    let mut max_width: u32 = args
        .get(4)
        .and_then(|s| s.parse().ok())
        .unwrap_or(MAX_WIDTH);
    let mut max_height: u32 = args
        .get(5)
        .and_then(|s| s.parse().ok())
        .unwrap_or(MAX_HEIGHT);
    let rotation: u32 = args
        .get(6)
        .and_then(|s| s.parse().ok())
        .unwrap_or(0)
        % 360;
    let tonemap = args.get(7).map(|s| s == "1").unwrap_or(false);

    // A video that is turned stands the other way round, its width and its
    // height change places.
    if rotation == 90 || rotation == 270 {
        std::mem::swap(&mut max_width, &mut max_height);
    }

    if let Some(parent) = output.parent() {
        let _ = fs::create_dir_all(parent);
    }

    let mut ffmpeg_args = decoder_args(&file, start);
    ffmpeg_args.push("-an".into());
    // The filter is only given to the decoder when there is one. A filter
    // that is empty makes the decoder give up at once.
    let filter = video_filter(max_width, max_height, rotation, tonemap);
    if !filter.is_empty() {
        ffmpeg_args.push("-vf".into());
        ffmpeg_args.push(filter);
    }
    ffmpeg_args.push("-r".into());
    ffmpeg_args.push(fps.to_string());
    ffmpeg_args.push("-q:v".into());
    ffmpeg_args.push("5".into());
    ffmpeg_args.push("-f".into());
    ffmpeg_args.push("image2pipe".into());
    ffmpeg_args.push("-vcodec".into());
    ffmpeg_args.push("mjpeg".into());
    ffmpeg_args.push("-".into());

    let mut child = spawn(&ffmpeg_args).map_err(|e| format!("ffmpeg error: {}", e))?;
    let errors = read_stderr(&mut child);
    let mut pipe = match child.stdout.take() {
        Some(pipe) => pipe,
        None => return Err("the decoder gave no pictures".into()),
    };

    // The picture is written to a file of its own first and is then moved
    // over the file of the interface, so that a picture is never read
    // while it is written.
    let part = PathBuf::from(format!("{}.part", output.to_string_lossy()));
    let mut buf: Vec<u8> = Vec::with_capacity(1 << 18);
    let mut chunk = [0u8; 1 << 16];
    let mut frames: u64 = 0;
    let begun = std::time::Instant::now();

    let result = 'pictures: loop {
        let read = match pipe.read(&mut chunk) {
            Ok(read) => read,
            Err(e) => break 'pictures Err(format!("read error: {}", e)),
        };
        if read == 0 {
            break 'pictures Ok(());
        }
        buf.extend_from_slice(&chunk[..read]);
        // A picture that is not there would let the memory grow without
        // end, so the decoder gives up when the buffer is too big.
        if buf.len() > MAX_PICTURE {
            break 'pictures Err("the picture of the video is too big".into());
        }
        loop {
            // Everything that is not the start of a picture is skipped.
            if buf.len() >= 2 && !(buf[0] == JPEG_START[0] && buf[1] == JPEG_START[1]) {
                match find_start(&buf) {
                    Some(place) => {
                        buf.drain(..place);
                        continue;
                    }
                    None => {
                        // A start that is split over two reads is kept.
                        let keep = buf.len().saturating_sub(1);
                        buf.drain(..keep);
                        break;
                    }
                }
            }
            let length = match jpeg_length(&buf) {
                Some(length) => length,
                None => break,
            };
            // The temporary place is newly made for every picture, so a
            // link that waits there cannot lead the writing astray.
            let written = (|| -> std::io::Result<()> {
                let _ = fs::remove_file(&part);
                let mut handle = fs::OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .open(&part)?;
                handle.write_all(&buf[..length])
            })();
            if let Err(e) = written {
                break 'pictures Err(format!("write error: {}", e));
            }
            if let Err(e) = fs::rename(&part, &output) {
                break 'pictures Err(format!("rename error: {}", e));
            }
            frames += 1;
            // The number of the picture and the time it took, so that a
            // slow decoder can be seen. The caller may have gone away, then
            // the line goes nowhere, but that is no reason to give up.
            {
                let mut out = std::io::stdout();
                let _ = writeln!(out, "f {} {}", frames, begun.elapsed().as_millis());
                let _ = out.flush();
            }
            buf.drain(..length);
        }
    };

    // On an error the decoder may still be writing into a full pipe
    // while this side has given up reading: it is killed first, so that
    // waiting for it cannot hang.
    if result.is_err() {
        let _ = child.kill();
    }
    let status = child.wait();
    let message = errors.join().unwrap_or_default();
    result?;

    if frames == 0 {
        let reason = last_line(&message);
        return Err(if reason.is_empty() {
            "the video has no pictures".into()
        } else {
            reason
        });
    }
    // The decoder that gave up in the middle of the video says why.
    if let Ok(status) = status {
        if !status.success() {
            let reason = last_line(&message);
            return Err(if reason.is_empty() {
                "the decoder gave up".into()
            } else {
                reason
            });
        }
    }
    Ok(format!("{{\"ok\":true,\"frames\":{}}}", frames))
}

/// The sound of a video, or of a file of sound alone.
///
/// The sound is played through the sound server of the desktop. The volume
/// is a factor, one is the ordinary loudness.
pub fn cmd_video_audio(args: &[String]) -> Result<String, String> {
    if args.is_empty() {
        return Err("video-audio requires <file>".into());
    }
    let file = args[0].clone();
    crate::require_regular_file(&PathBuf::from(&file))?;
    let start: f64 = args.get(1).and_then(|s| s.parse::<f64>().ok()).unwrap_or(0.0);
    let volume: Option<f64> = args.get(2).and_then(|s| s.parse::<f64>().ok());

    let mut ffmpeg_args = decoder_args(&file, start);
    ffmpeg_args.push("-vn".into());
    if let Some(level) = volume {
        // A loudness of zero is a silence, it is not the ordinary loudness.
        if level.is_finite() && level >= 0.0 && (level - 1.0).abs() > 0.01 {
            ffmpeg_args.push("-af".into());
            ffmpeg_args.push(format!("volume={:.3}", level));
        }
    }

    // The sound server of this machine may not be one that ffmpeg can talk
    // to itself (the builds of ffmpeg that can be carried around often do
    // not know the pulse format). The sound is then written as a wav stream
    // and a player of the desktop pours it into the sound server.
    if let Some(player) = find_player("pw-cat") {
        ffmpeg_args.push("-f".into());
        ffmpeg_args.push("wav".into());
        ffmpeg_args.push("-".into());
        return play_through_player(&ffmpeg_args, &player);
    }

    ffmpeg_args.push("-f".into());
    ffmpeg_args.push("pulse".into());
    ffmpeg_args.push("-".into());

    let mut child = spawn(&ffmpeg_args).map_err(|e| format!("ffmpeg error: {}", e))?;
    let errors = read_stderr(&mut child);
    let status = child.wait().map_err(|e| format!("ffmpeg error: {}", e))?;
    let message = errors.join().unwrap_or_default();
    if !status.success() {
        let reason = last_line(&message);
        return Err(if reason.is_empty() {
            "the sound could not be played".into()
        } else {
            reason
        });
    }
    Ok("{\"ok\":true}".into())
}

/// Look for a program of the desktop in the paths of the PATH.
fn find_player(name: &str) -> Option<String> {
    let path = std::env::var("PATH").ok()?;
    for dir in path.split(':') {
        if dir.is_empty() {
            continue;
        }
        let candidate = PathBuf::from(dir).join(name);
        if candidate.is_file() {
            return Some(candidate.to_string_lossy().into_owned());
        }
    }
    None
}

/// The decoder writes the sound as wav into the pipe, the player of the
/// desktop reads it and makes it heard. Both children die with the helper.
fn play_through_player(ffmpeg_args: &[String], player: &str) -> Result<String, String> {
    let mut decoder = spawn(ffmpeg_args).map_err(|e| format!("ffmpeg error: {}", e))?;
    let sound = decoder.stdout.take();

    let mut speaker = {
        let mut command = Command::new(player);
        command
            .arg("--playback")
            .arg("-")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped());
        // The player is killed when the helper dies, like the decoder.
        unsafe {
            command.pre_exec(|| {
                prctl(PR_SET_PDEATHSIG, SIGKILL);
                Ok(())
            });
        }
        command
            .spawn()
            .map_err(|e| format!("{} error: {}", player, e))?
    };
    let mouth = speaker.stdin.take();

    // The stream is poured from one child into the other. When the reader
    // is gone the writer stops by itself.
    let (pump_done, pump_rx) = std::sync::mpsc::channel::<()>();
    thread::spawn(move || {
        let mut source = sound;
        let mut sink = mouth;
        if let (Some(from), Some(to)) = (source.as_mut(), sink.as_mut()) {
            let mut room = [0u8; 65536];
            loop {
                match from.read(&mut room) {
                    Ok(0) => break,
                    Ok(got) => {
                        if to.write_all(&room[..got]).is_err() {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
        }
        let _ = pump_done.send(());
    });

    let decoder_errors = read_stderr(&mut decoder);
    let speaker_errors = read_stderr(&mut speaker);
    let decoder_status = decoder.wait().map_err(|e| format!("ffmpeg error: {}", e))?;
    // When the decoder is done the pouring stops by itself. A player
    // that no longer reads would hold the pouring thread here forever,
    // so after a short grace it is killed, which ends the pouring with
    // a broken pipe.
    if pump_rx.recv_timeout(std::time::Duration::from_secs(10)).is_err() {
        let _ = speaker.kill();
    }
    let speaker_status = speaker
        .wait()
        .map_err(|e| format!("{} error: {}", player, e))?;

    if !decoder_status.success() {
        let reason = last_line(&decoder_errors.join().unwrap_or_default());
        return Err(if reason.is_empty() {
            "the sound could not be decoded".into()
        } else {
            reason
        });
    }
    if !speaker_status.success() {
        let reason = last_line(&speaker_errors.join().unwrap_or_default());
        return Err(if reason.is_empty() {
            "the sound could not be played".into()
        } else {
            reason
        });
    }
    Ok("{\"ok\":true}".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_is_found_in_the_stream_of_pictures() {
        // Two small pictures, one after the other.
        let mut data: Vec<u8> = vec![0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00];
        data.extend_from_slice(&[0xFF, 0xD9]);
        let first = data.len();
        data.extend_from_slice(&[0xFF, 0xD8, 0xFF, 0xDB, 0x00, 0x04, 0x00, 0x00]);
        data.extend_from_slice(&[0xFF, 0xD9]);
        let second = data.len() - first;

        assert_eq!(jpeg_length(&data), Some(first));
        assert_eq!(jpeg_length(&data[first..]), Some(second));
        // A picture that is not complete yet.
        assert_eq!(jpeg_length(&data[..3]), None);
    }

    #[test]
    fn a_picture_in_the_data_of_a_picture_does_not_end_it() {
        // A picture with a small picture in its exif data.
        let mut data: Vec<u8> = vec![0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x06, 0xFF, 0xD8];
        data.extend_from_slice(&[0xFF, 0xD9]);
        data.extend_from_slice(&[0xFF, 0xD9]);
        assert_eq!(jpeg_length(&data), Some(data.len()));
    }

    #[test]
    fn the_pictures_are_turned_and_made_smaller() {
        // No turn, no tone mapping: the video is only made smaller.
        let plain = video_filter(960, 540, 0, false);
        assert!(plain.contains("scale="));
        assert!(!plain.contains("transpose"));
        assert!(!plain.contains("tonemap"));
        // A quarter turn and a half turn.
        assert!(video_filter(960, 540, 90, false).contains("transpose=1"));
        assert!(video_filter(960, 540, 180, false).contains("transpose=1,transpose=1"));
        assert!(video_filter(960, 540, 270, false).contains("transpose=2"));
        // The colours of a high dynamic range video are brought down.
        let mapped = video_filter(960, 540, 0, true);
        assert!(mapped.contains("tonemap"));
        // A video without a limit keeps its own size.
        assert_eq!(video_filter(0, 0, 0, false), "");
    }

    #[test]
    fn a_high_dynamic_range_video_is_told_by_its_colours() {
        assert!(is_hdr("smpte2084", "bt2020"));
        assert!(is_hdr("arib-std-b67", "bt2020"));
        assert!(is_hdr("bt709", "bt2020"));
        assert!(!is_hdr("bt709", "bt709"));
    }
}
