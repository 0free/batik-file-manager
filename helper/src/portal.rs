//! The XDG desktop portal file chooser, spoken over the session bus.
//!
//! The helper has no library for D-Bus, so the small part that is needed
//! is written here: the SASL handshake, method calls, and the Response
//! signal of the request. The portal shows the dialog of the session and
//! gives back the chosen file or folder.

use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const PORTAL_SERVICE: &str = "org.freedesktop.portal.Desktop";
const PORTAL_PATH: &str = "/org/freedesktop/portal/desktop";
const FILECHOOSER: &str = "org.freedesktop.portal.FileChooser";

static TOKEN_SEQUENCE: AtomicU64 = AtomicU64::new(0);

fn current_uid() -> Result<String, String> {
    let text = fs::read_to_string("/proc/self/status")
        .map_err(|e| format!("cannot read the user id: {}", e))?;
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            if let Some(uid) = rest.split_whitespace().next() {
                return Ok(uid.to_string());
            }
        }
    }
    Err("cannot read the user id".into())
}

fn encode_hex(text: &str) -> String {
    let mut out = String::with_capacity(text.len() * 2);
    for byte in text.bytes() {
        out.push_str(&format!("{:02x}", byte));
    }
    out
}

fn decode_address_value(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(value) = u8::from_str_radix(hex, 16) {
                    out.push(value);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn unix_transport_path(transport: &str) -> Option<PathBuf> {
    let (kind, rest) = transport.split_once(':')?;
    if kind != "unix" {
        return None;
    }
    let mut path: Option<String> = None;
    let mut runtime = false;
    for part in rest.split(',') {
        if let Some((key, value)) = part.split_once('=') {
            if key == "path" {
                path = Some(decode_address_value(value));
            } else if key == "runtime" && value == "yes" {
                runtime = true;
            }
        }
    }
    if let Some(path) = path {
        return Some(PathBuf::from(path));
    }
    if runtime {
        if let Ok(dir) = env::var("XDG_RUNTIME_DIR") {
            if !dir.is_empty() {
                return Some(PathBuf::from(dir).join("bus"));
            }
        }
    }
    None
}

fn session_bus_path() -> Result<PathBuf, String> {
    if let Ok(address) = env::var("DBUS_SESSION_BUS_ADDRESS") {
        for transport in address.split(';') {
            if let Some(path) = unix_transport_path(transport) {
                return Ok(path);
            }
        }
    }
    let runtime = env::var("XDG_RUNTIME_DIR").ok().filter(|v| !v.is_empty());
    if let Some(dir) = runtime {
        return Ok(PathBuf::from(dir).join("bus"));
    }
    let uid = current_uid()?;
    Ok(PathBuf::from(format!("/run/user/{}/bus", uid)))
}

fn read_sasl_line(stream: &mut UnixStream) -> Result<String, String> {
    let mut line: Vec<u8> = Vec::new();
    loop {
        let mut byte = [0u8; 1];
        stream
            .read_exact(&mut byte)
            .map_err(|e| format!("the session bus closed the connection: {}", e))?;
        if byte[0] == b'\n' {
            break;
        }
        if byte[0] != b'\r' {
            line.push(byte[0]);
        }
        if line.len() > 1024 {
            return Err("the session bus sent an overlong greeting".into());
        }
    }
    Ok(String::from_utf8_lossy(&line).into_owned())
}

fn connect_bus() -> Result<Connection, String> {
    let path = session_bus_path()?;
    let mut stream = UnixStream::connect(&path)
        .map_err(|e| format!("cannot connect to the session bus {}: {}", path.display(), e))?;
    stream
        .set_read_timeout(Some(Duration::from_secs(15)))
        .map_err(|e| format!("session bus timeout: {}", e))?;
    stream
        .set_write_timeout(Some(Duration::from_secs(10)))
        .map_err(|e| format!("session bus timeout: {}", e))?;
    let uid = current_uid()?;
    let auth = format!("\0AUTH EXTERNAL {}\r\n", encode_hex(&uid));
    stream
        .write_all(auth.as_bytes())
        .map_err(|e| format!("cannot greet the session bus: {}", e))?;
    let answer = read_sasl_line(&mut stream)?;
    if !answer.starts_with("OK") {
        return Err(format!("the session bus refused the connection: {}", answer));
    }
    stream
        .write_all(b"BEGIN\r\n")
        .map_err(|e| format!("cannot begin the session bus connection: {}", e))?;
    stream
        .set_read_timeout(Some(Duration::from_secs(660)))
        .map_err(|e| format!("session bus timeout: {}", e))?;
    Ok(Connection {
        stream,
        buffer: Vec::new(),
        serial: 1,
        next_token: 0,
    })
}

fn align_up(value: usize, align: usize) -> usize {
    if align <= 1 {
        return value;
    }
    (value + align - 1) & !(align - 1)
}

fn type_alignment(signature: &str) -> Result<usize, String> {
    match signature.as_bytes().first().copied() {
        Some(b'y' | b'g' | b'v') => Ok(1),
        Some(b'n' | b'q') => Ok(2),
        Some(b'b' | b'i' | b'u' | b'h' | b's' | b'o' | b'a') => Ok(4),
        Some(b'x' | b't' | b'd' | b'(' | b'{') => Ok(8),
        _ => Err(format!("unknown D-Bus type: {}", signature)),
    }
}

/// The length of the first complete type in a signature.
fn first_type(signature: &str) -> Result<(String, &str), String> {
    let bytes = signature.as_bytes();
    if bytes.is_empty() {
        return Err("empty D-Bus signature".into());
    }
    match bytes[0] {
        b'a' => {
            let (inner, _rest) = first_type(&signature[1..])?;
            let whole = format!("a{}", inner);
            let consumed = whole.len();
            Ok((whole, &signature[consumed..]))
        }
        b'(' | b'{' => {
            let close = if bytes[0] == b'(' { b')' } else { b'}' };
            let mut depth = 0i32;
            let mut end = None;
            for (i, &b) in bytes.iter().enumerate() {
                if b == bytes[0] {
                    depth += 1;
                } else if b == close {
                    depth -= 1;
                    if depth == 0 {
                        end = Some(i);
                        break;
                    }
                }
            }
            let end = end.ok_or_else(|| format!("unfinished D-Bus type: {}", signature))?;
            Ok((signature[..=end].to_string(), &signature[end + 1..]))
        }
        _ => Ok((signature[..1].to_string(), &signature[1..])),
    }
}

struct Writer {
    buf: Vec<u8>,
}

impl Writer {
    fn new() -> Self {
        Self { buf: Vec::new() }
    }

    fn align(&mut self, align: usize) {
        let next = align_up(self.buf.len(), align);
        while self.buf.len() < next {
            self.buf.push(0);
        }
    }

    fn u8(&mut self, value: u8) {
        self.buf.push(value);
    }

    fn u32(&mut self, value: u32) {
        self.align(4);
        self.buf.extend_from_slice(&value.to_le_bytes());
    }

    fn string(&mut self, text: &str) {
        self.align(4);
        self.u32(text.len() as u32);
        self.buf.extend_from_slice(text.as_bytes());
        self.buf.push(0);
    }

    fn signature(&mut self, text: &str) {
        self.u8(text.len() as u8);
        self.buf.extend_from_slice(text.as_bytes());
        self.buf.push(0);
    }

    fn variant_string(&mut self, text: &str) {
        self.signature("s");
        self.align(4);
        self.string(text);
    }

    fn variant_bool(&mut self, value: bool) {
        self.signature("b");
        self.align(4);
        self.u32(if value { 1 } else { 0 });
    }

    fn variant_byte_array(&mut self, bytes: &[u8]) {
        self.signature("ay");
        self.align(4);
        self.u32(bytes.len() as u32);
        self.buf.extend_from_slice(bytes);
    }

    fn dict(&mut self, entries: &[(&str, Variant)]) {
        self.align(4);
        let len_pos = self.buf.len();
        self.buf.extend_from_slice(&[0u8; 4]);
        self.align(8);
        let start = self.buf.len();
        for (key, value) in entries {
            self.align(8);
            self.string(key);
            match value {
                Variant::Text(text) => self.variant_string(text),
                Variant::Bool(flag) => self.variant_bool(*flag),
                Variant::Bytes(bytes) => self.variant_byte_array(bytes),
            }
        }
        let len = (self.buf.len() - start) as u32;
        self.buf[len_pos..len_pos + 4].copy_from_slice(&len.to_le_bytes());
    }
}

enum Variant {
    Text(String),
    Bool(bool),
    Bytes(Vec<u8>),
}

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    fn align(&mut self, align: usize) -> Result<(), String> {
        let next = align_up(self.pos, align);
        if next > self.buf.len() {
            return Err("D-Bus message ended in padding".into());
        }
        self.pos = next;
        Ok(())
    }

    fn take(&mut self, count: usize) -> Result<&'a [u8], String> {
        if self.pos + count > self.buf.len() {
            return Err("D-Bus message is too short".into());
        }
        let slice = &self.buf[self.pos..self.pos + count];
        self.pos += count;
        Ok(slice)
    }

    fn u8(&mut self) -> Result<u8, String> {
        Ok(self.take(1)?[0])
    }

    fn u32(&mut self) -> Result<u32, String> {
        self.align(4)?;
        let bytes = self.take(4)?;
        Ok(u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]))
    }

    fn string(&mut self) -> Result<String, String> {
        self.align(4)?;
        let len = self.u32()? as usize;
        let bytes = self.take(len)?;
        let nul = self.u8()?;
        if nul != 0 {
            return Err("D-Bus string is not ended".into());
        }
        String::from_utf8(bytes.to_vec())
            .map_err(|_| "D-Bus string is not UTF-8".to_string())
    }

    fn signature(&mut self) -> Result<String, String> {
        let len = self.u8()? as usize;
        let bytes = self.take(len)?;
        let nul = self.u8()?;
        if nul != 0 {
            return Err("D-Bus signature is not ended".into());
        }
        String::from_utf8(bytes.to_vec())
            .map_err(|_| "D-Bus signature is not UTF-8".to_string())
    }
}

fn header_field(fields: &mut Writer, code: u8, signature: &str, write: impl FnOnce(&mut Writer)) {
    fields.align(8);
    fields.u8(code);
    fields.signature(signature);
    fields.align(type_alignment(signature).unwrap_or(1));
    write(fields);
}

fn build_call(
    serial: u32,
    destination: &str,
    path: &str,
    interface: &str,
    member: &str,
    signature: &str,
    body: &[u8],
) -> Vec<u8> {
    let mut fields = Writer::new();
    header_field(&mut fields, 1, "o", |w| w.string(path));
    header_field(&mut fields, 2, "s", |w| w.string(interface));
    header_field(&mut fields, 3, "s", |w| w.string(member));
    header_field(&mut fields, 6, "s", |w| w.string(destination));
    if !signature.is_empty() {
        header_field(&mut fields, 8, "g", |w| w.signature(signature));
    }
    let mut message = Vec::new();
    message.push(b'l');
    message.push(1); // METHOD_CALL
    message.push(0); // flags
    message.push(1); // protocol version
    message.extend_from_slice(&(body.len() as u32).to_le_bytes());
    message.extend_from_slice(&serial.to_le_bytes());
    message.extend_from_slice(&(fields.buf.len() as u32).to_le_bytes());
    message.extend_from_slice(&fields.buf);
    while message.len() % 8 != 0 {
        message.push(0);
    }
    message.extend_from_slice(body);
    message
}

struct Message {
    kind: u8,
    path: Option<String>,
    interface: Option<String>,
    member: Option<String>,
    error_name: Option<String>,
    signature: String,
    reply_serial: Option<u32>,
    body: Vec<u8>,
}

fn skip_value(reader: &mut Reader, signature: &str) -> Result<(), String> {
    let (single, rest) = first_type(signature)?;
    if !rest.is_empty() {
        for part in split_signature(signature)? {
            skip_value(reader, &part)?;
        }
        return Ok(());
    }
    match single.as_bytes()[0] {
        b'y' => {
            reader.u8()?;
        }
        b'g' => {
            reader.signature()?;
        }
        b'n' | b'q' => {
            reader.align(2)?;
            reader.take(2)?;
        }
        b'b' | b'i' | b'u' | b'h' => {
            reader.align(4)?;
            reader.take(4)?;
        }
        b'x' | b't' | b'd' => {
            reader.align(8)?;
            reader.take(8)?;
        }
        b's' | b'o' => {
            reader.string()?;
        }
        b'v' => {
            let inner = reader.signature()?;
            reader.align(type_alignment(&inner)?)?;
            skip_value(reader, &inner)?;
        }
        b'a' => {
            let elem = &single[1..];
            reader.align(4)?;
            let len = reader.u32()? as usize;
            reader.align(type_alignment(elem)?)?;
            let start = reader.pos;
            while reader.pos - start < len {
                skip_value(reader, elem)?;
            }
            if reader.pos - start != len {
                return Err("D-Bus array has the wrong length".into());
            }
        }
        b'(' => {
            reader.align(8)?;
            let inner = &single[1..single.len() - 1];
            for part in split_signature(inner)? {
                skip_value(reader, &part)?;
            }
        }
        b'{' => {
            reader.align(8)?;
            let inner = &single[1..single.len() - 1];
            for part in split_signature(inner)? {
                skip_value(reader, &part)?;
            }
        }
        _ => return Err(format!("cannot skip D-Bus type {}", single)),
    }
    Ok(())
}

fn split_signature(signature: &str) -> Result<Vec<String>, String> {
    let mut rest = signature;
    let mut out = Vec::new();
    while !rest.is_empty() {
        let (single, tail) = first_type(rest)?;
        out.push(single);
        rest = tail;
    }
    Ok(out)
}

fn read_string_array(reader: &mut Reader) -> Result<Vec<String>, String> {
    reader.align(4)?;
    let len = reader.u32()? as usize;
    reader.align(4)?;
    let start = reader.pos;
    let mut out = Vec::new();
    while reader.pos - start < len {
        out.push(reader.string()?);
    }
    if reader.pos - start != len {
        return Err("D-Bus string array has the wrong length".into());
    }
    Ok(out)
}

fn parse_response(body: &[u8], signature: &str) -> Result<(u32, Vec<String>), String> {
    let mut reader = Reader::new(body);
    if !signature.starts_with('u') {
        return Err("the portal answered with an unexpected shape".into());
    }
    let response = reader.u32()?;
    let mut uris: Vec<String> = Vec::new();
    if signature.len() > 1 {
        if !signature[1..].starts_with("a{sv}") {
            return Err("the portal answered with an unexpected shape".into());
        }
        reader.align(4)?;
        let len = reader.u32()? as usize;
        reader.align(8)?;
        let start = reader.pos;
        let parsed = (|| -> Result<(), String> {
            while reader.pos - start < len {
                reader.align(8)?;
                let key = reader.string()?;
                let value_signature = reader.signature()?;
                reader.align(type_alignment(&value_signature)?)?;
                if key == "uris" && value_signature == "as" {
                    uris = read_string_array(&mut reader)?;
                } else {
                    skip_value(&mut reader, &value_signature)?;
                }
            }
            Ok(())
        })();
        parsed?;
    }
    Ok((response, uris))
}

fn parse_message(bytes: &[u8]) -> Result<Message, String> {
    if bytes.len() < 16 || bytes[0] != b'l' {
        return Err("the session bus sent a malformed message".into());
    }
    let kind = bytes[1];
    let body_len = u32::from_le_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]) as usize;
    let fields_len = u32::from_le_bytes([bytes[12], bytes[13], bytes[14], bytes[15]]) as usize;
    let fields_start = 16usize;
    let fields_end = fields_start
        .checked_add(fields_len)
        .ok_or_else(|| "the session bus sent a malformed message".to_string())?;
    let body_start = align_up(fields_end, 8);
    let body_end = body_start
        .checked_add(body_len)
        .ok_or_else(|| "the session bus sent a malformed message".to_string())?;
    if body_end > bytes.len() {
        return Err("the session bus sent a cut-off message".into());
    }
    let mut message = Message {
        kind,
        path: None,
        interface: None,
        member: None,
        error_name: None,
        signature: String::new(),
        reply_serial: None,
        body: bytes[body_start..body_end].to_vec(),
    };
    let mut reader = Reader::new(&bytes[fields_start..fields_end]);
    while reader.pos < fields_end - fields_start {
        reader.align(8)?;
        if reader.pos >= fields_end - fields_start {
            break;
        }
        let code = reader.u8()?;
        let value_signature = reader.signature()?;
        reader.align(type_alignment(&value_signature)?)?;
        match code {
            1 => message.path = Some(reader.string()?),
            2 => message.interface = Some(reader.string()?),
            3 => message.member = Some(reader.string()?),
            4 => message.error_name = Some(reader.string()?),
            5 => message.reply_serial = Some(reader.u32()?),
            6 => {
                let _ = reader.string()?;
            }
            7 => {
                let _ = reader.string()?;
            }
            8 => message.signature = reader.signature()?,
            9 => {
                let _ = reader.u32()?;
            }
            _ => skip_value(&mut reader, &value_signature)?,
        }
    }
    Ok(message)
}

struct Connection {
    stream: UnixStream,
    buffer: Vec<u8>,
    serial: u32,
    next_token: u64,
}

impl Connection {
    fn next_serial(&mut self) -> u32 {
        let serial = self.serial;
        self.serial = self.serial.wrapping_add(1);
        if self.serial == 0 {
            self.serial = 1;
        }
        serial
    }

    fn send(&mut self, bytes: &[u8]) -> Result<(), String> {
        self.stream
            .write_all(bytes)
            .map_err(|e| format!("cannot send to the session bus: {}", e))
    }

    fn read_message(&mut self) -> Result<Message, String> {
        loop {
            if self.buffer.len() >= 16 {
                let body_len =
                    u32::from_le_bytes([self.buffer[4], self.buffer[5], self.buffer[6], self.buffer[7]])
                        as usize;
                let fields_len = u32::from_le_bytes([
                    self.buffer[12],
                    self.buffer[13],
                    self.buffer[14],
                    self.buffer[15],
                ]) as usize;
                let total = align_up(16 + fields_len, 8)
                    .checked_add(body_len)
                    .ok_or_else(|| "the session bus sent a malformed message".to_string())?;
                if total > 16 * 1024 * 1024 {
                    return Err("the session bus sent an overlong message".into());
                }
                if self.buffer.len() >= total {
                    let bytes: Vec<u8> = self.buffer.drain(..total).collect();
                    return parse_message(&bytes);
                }
            }
            let mut chunk = [0u8; 8192];
            let count = self
                .stream
                .read(&mut chunk)
                .map_err(|e| format!("the session bus did not answer: {}", e))?;
            if count == 0 {
                return Err("the session bus closed the connection".into());
            }
            self.buffer.extend_from_slice(&chunk[..count]);
        }
    }

    fn call(
        &mut self,
        destination: &str,
        path: &str,
        interface: &str,
        member: &str,
        signature: &str,
        body: &[u8],
    ) -> Result<u32, String> {
        let serial = self.next_serial();
        let message = build_call(
            serial,
            destination,
            path,
            interface,
            member,
            signature,
            body,
        );
        self.send(&message)?;
        Ok(serial)
    }

    fn wait_reply(&mut self, serial: u32) -> Result<Message, String> {
        loop {
            let message = self.read_message()?;
            if message.reply_serial == Some(serial) {
                if message.kind == 2 {
                    return Ok(message);
                }
                if message.kind == 3 {
                    return Err(dbus_error(&message));
                }
            }
        }
    }

    fn hello(&mut self) -> Result<(), String> {
        let serial = self.call(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "Hello",
            "",
            &[],
        )?;
        self.wait_reply(serial)?;
        let mut body = Writer::new();
        body.string("type='signal',interface='org.freedesktop.portal.Request',member='Response'");
        let serial = self.call(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "AddMatch",
            "s",
            &body.buf,
        )?;
        self.wait_reply(serial)?;
        Ok(())
    }

    fn new_token(&mut self) -> String {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let seq = TOKEN_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        self.next_token += 1;
        format!(
            "batik_{}_{}_{}_{}",
            std::process::id(),
            nanos,
            seq,
            self.next_token
        )
    }

    fn choose(&mut self, member: &str, title: &str, options: &[(&str, Variant)]) -> Result<Option<PathBuf>, String> {
        let mut body = Writer::new();
        body.string("");
        body.string(title);
        body.dict(options);
        let serial = self.call(
            PORTAL_SERVICE,
            PORTAL_PATH,
            FILECHOOSER,
            member,
            "ssa{sv}",
            &body.buf,
        )?;
        let mut handle: Option<String> = None;
        let mut early: HashMap<String, (u32, Vec<String>)> = HashMap::new();
        loop {
            let message = self.read_message()?;
            if message.kind == 2 && message.reply_serial == Some(serial) {
                let mut reader = Reader::new(&message.body);
                handle = Some(reader.string()?);
                if let Some((response, uris)) = early.get(handle.as_ref().unwrap()) {
                    return portal_response(*response, uris);
                }
            } else if message.kind == 3 && message.reply_serial == Some(serial) {
                return Err(dbus_error(&message));
            } else if message.kind == 4
                && message.interface.as_deref() == Some("org.freedesktop.portal.Request")
                && message.member.as_deref() == Some("Response")
            {
                let (response, uris) = parse_response(&message.body, &message.signature)?;
                let path = message.path.clone().unwrap_or_default();
                if handle.as_deref() == Some(path.as_str()) {
                    return portal_response(response, &uris);
                }
                early.insert(path, (response, uris));
            }
        }
    }
}

fn dbus_error(message: &Message) -> String {
    let name = message.error_name.as_deref().unwrap_or("unknown error");
    let mut detail = String::new();
    if message.signature.starts_with('s') {
        let mut reader = Reader::new(&message.body);
        if let Ok(text) = reader.string() {
            detail = text;
        }
    }
    if name.contains("ServiceUnknown") || name.contains("NameHasNoOwner") {
        return "the XDG desktop portal is not available".into();
    }
    if name.contains("UnknownObject") || name.contains("UnknownInterface") || name.contains("UnknownMethod") {
        return "the XDG desktop portal does not offer save dialogs".into();
    }
    if !detail.is_empty() {
        format!("the portal refused the request: {}", detail)
    } else {
        format!("the portal refused the request: {}", name)
    }
}

fn portal_response(response: u32, uris: &[String]) -> Result<Option<PathBuf>, String> {
    match response {
        0 => {
            let uri = uris
                .first()
                .ok_or_else(|| "the portal gave no file".to_string())?;
            crate::uri_path(uri)
                .ok_or_else(|| "the portal gave a place of another kind".to_string())
                .map(Some)
        }
        1 => Ok(None),
        _ => Err("the portal dialog ended without a file".into()),
    }
}

fn folder_bytes(folder: Option<&str>) -> Vec<u8> {
    let mut bytes = folder.unwrap_or("").as_bytes().to_vec();
    if !bytes.is_empty() {
        bytes.push(0);
    }
    bytes
}

fn common_options(connection: &mut Connection, folder: Option<&str>) -> Vec<(&'static str, Variant)> {
    let token = connection.new_token();
    let mut options: Vec<(&'static str, Variant)> = vec![
        ("handle_token", Variant::Text(token)),
        ("modal", Variant::Bool(true)),
    ];
    if let Some(folder) = folder {
        if !folder.is_empty() {
            options.push(("current_folder", Variant::Bytes(folder_bytes(Some(folder)))));
        }
    }
    options
}

pub(crate) fn save_file(
    title: &str,
    current_name: &str,
    current_folder: Option<&str>,
) -> Result<Option<PathBuf>, String> {
    let mut connection = connect_bus()?;
    connection.hello()?;
    let mut options = common_options(&mut connection, current_folder);
    if !current_name.is_empty() {
        options.push(("current_name", Variant::Text(current_name.to_string())));
    }
    connection.choose("SaveFile", title, &options)
}

pub(crate) fn save_folder(
    title: &str,
    current_folder: Option<&str>,
) -> Result<Option<PathBuf>, String> {
    let mut connection = connect_bus()?;
    connection.hello()?;
    let mut options = common_options(&mut connection, current_folder);
    options.push(("directory", Variant::Bool(true)));
    options.push(("multiple", Variant::Bool(false)));
    connection.choose("OpenFile", title, &options)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_method_call_has_the_shape_d_bus_expects() {
        let mut body = Writer::new();
        body.string("");
        body.string("Save file");
        body.dict(&[
            ("handle_token", Variant::Text("batik_1".into())),
            ("modal", Variant::Bool(true)),
            ("current_name", Variant::Text("a.txt".into())),
            ("current_folder", Variant::Bytes(b"/tmp\0".to_vec())),
        ]);
        let message = build_call(
            7,
            PORTAL_SERVICE,
            PORTAL_PATH,
            FILECHOOSER,
            "SaveFile",
            "ssa{sv}",
            &body.buf,
        );
        assert_eq!(message[0], b'l');
        assert_eq!(message[1], 1);
        let body_len = u32::from_le_bytes([message[4], message[5], message[6], message[7]]);
        assert_eq!(body_len as usize, body.buf.len());
        let fields_len = u32::from_le_bytes([message[12], message[13], message[14], message[15]]);
        let fields = &message[16..16 + fields_len as usize];
        let body_start = align_up(16 + fields_len as usize, 8);
        assert_eq!(&message[body_start..], &body.buf[..]);
        let mut reader = Reader::new(fields);
        let mut path = None;
        let mut member = None;
        while reader.pos < fields.len() {
            reader.align(8).unwrap();
            if reader.pos >= fields.len() {
                break;
            }
            let code = reader.u8().unwrap();
            let sig = reader.signature().unwrap();
            reader.align(type_alignment(&sig).unwrap()).unwrap();
            match code {
                1 => path = Some(reader.string().unwrap()),
                3 => member = Some(reader.string().unwrap()),
                8 => assert_eq!(reader.signature().unwrap(), "ssa{sv}"),
                _ => {
                    let _ = reader.string();
                }
            }
        }
        assert_eq!(path.as_deref(), Some(PORTAL_PATH));
        assert_eq!(member.as_deref(), Some("SaveFile"));
    }

    #[test]
    fn a_response_signal_names_the_chosen_file() {
        // A real a{sv} body: response number, then the dictionary with one
        // entry whose key is "uris" and whose variant holds a string array.
        let mut body = Writer::new();
        body.u32(0);
        body.align(4);
        let len_pos = body.buf.len();
        body.buf.extend_from_slice(&[0u8; 4]);
        body.align(8);
        let start = body.buf.len();
        body.align(8);
        body.string("uris");
        body.signature("as");
        body.align(4);
        let arr_len_pos = body.buf.len();
        body.buf.extend_from_slice(&[0u8; 4]);
        let arr_start = body.buf.len();
        body.string("file:///tmp/a%20b.txt");
        let arr_len = (body.buf.len() - arr_start) as u32;
        body.buf[arr_len_pos..arr_len_pos + 4].copy_from_slice(&arr_len.to_le_bytes());
        let len = (body.buf.len() - start) as u32;
        body.buf[len_pos..len_pos + 4].copy_from_slice(&len.to_le_bytes());
        let (response, uris) = parse_response(&body.buf, "ua{sv}").unwrap();
        assert_eq!(response, 0);
        assert_eq!(uris, vec!["file:///tmp/a%20b.txt".to_string()]);
        assert_eq!(
            crate::uri_path(&uris[0]),
            Some(PathBuf::from("/tmp/a b.txt"))
        );
    }

    #[test]
    fn an_address_value_is_decoded() {
        assert_eq!(decode_address_value("/run/user/1000/bus"), "/run/user/1000/bus");
        assert_eq!(decode_address_value("a%2Fb"), "a/b");
    }

    #[test]
    fn a_unix_bus_address_gives_the_socket_path() {
        assert_eq!(
            unix_transport_path("unix:path=/tmp/a%20b/bus"),
            Some(PathBuf::from("/tmp/a b/bus"))
        );
        assert_eq!(
            unix_transport_path("unix:guid=abc,path=/tmp/bus"),
            Some(PathBuf::from("/tmp/bus"))
        );
        assert_eq!(unix_transport_path("tcp:host=localhost,port=1"), None);
    }

    #[test]
    fn a_canceled_response_has_no_path() {
        let mut body = Writer::new();
        body.u32(1);
        body.dict(&[]);
        let (response, uris) = parse_response(&body.buf, "ua{sv}").unwrap();
        assert!(portal_response(response, &uris).unwrap().is_none());
    }
}
