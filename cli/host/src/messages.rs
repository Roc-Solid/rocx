//! Messages framed as the Language Server Protocol's base protocol frames them: a `Content-Length`
//! header, an empty line, then that many bytes. This program's stdin and stdout (`listen`, `say`
//! to 0), and a child's (`talk`): a thread reads each stream's messages and puts each on the event
//! queue, so `Host.next!` gives them in the order they came, among the program's other events.

use crate::events::{self, Event};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::process::ChildStdin;
use std::sync::{Mutex, OnceLock};

/// Each talking child's stdin, by its id.
fn inputs() -> &'static Mutex<HashMap<u64, ChildStdin>> {
    static INPUTS: OnceLock<Mutex<HashMap<u64, ChildStdin>>> = OnceLock::new();
    INPUTS.get_or_init(|| Mutex::new(HashMap::new()))
}

/// One message from `from`, or None at the stream's end (or a frame that isn't one).
fn read_message(from: &mut impl BufRead) -> Option<String> {
    let mut length: Option<usize> = None;
    loop {
        let mut line = String::new();
        if from.read_line(&mut line).ok()? == 0 {
            return None;
        }
        let line = line.trim_end_matches(['\r', '\n']);
        if line.is_empty() {
            if length.is_some() {
                break;
            }
            continue;
        }
        if let Some((name, value)) = line.split_once(':')
            && name.trim().eq_ignore_ascii_case("content-length")
        {
            length = value.trim().parse().ok();
        }
    }
    let mut body = vec![0u8; length?];
    from.read_exact(&mut body).ok()?;
    Some(String::from_utf8_lossy(&body).into_owned())
}

fn frame(text: &str) -> Vec<u8> {
    let mut framed = format!("Content-Length: {}\r\n\r\n", text.len()).into_bytes();
    framed.extend_from_slice(text.as_bytes());
    framed
}

/// Reads `stream`'s messages onto the queue as from `from`, then says it ended.
pub fn read_from(from: u64, stream: impl Read + Send + 'static) {
    std::thread::spawn(move || {
        let mut reader = BufReader::new(stream);
        while let Some(text) = read_message(&mut reader) {
            events::push(Event::Message { from, text });
        }
        events::push(Event::Ended { from });
    });
}

/// This program's stdin, read as messages from 0. Once: a second call does nothing.
pub fn listen() {
    static LISTENING: OnceLock<()> = OnceLock::new();
    LISTENING.get_or_init(|| read_from(0, std::io::stdin()));
}

/// A talking child's stdin, kept for `say`.
pub fn keep_input(id: u64, input: ChildStdin) {
    inputs().lock().unwrap().insert(id, input);
}

pub fn forget(id: u64) {
    inputs().lock().unwrap().remove(&id);
}

/// One message to `to`: 0 is this program's stdout, any other a talking child's stdin.
pub fn say(to: u64, text: &str) -> Result<(), String> {
    let framed = frame(text);
    if to == 0 {
        let mut out = std::io::stdout().lock();
        return out.write_all(&framed).and_then(|()| out.flush()).map_err(|e| e.to_string());
    }
    let mut inputs = inputs().lock().unwrap();
    let input = inputs.get_mut(&to).ok_or_else(|| format!("no child {to} to talk to"))?;
    input.write_all(&framed).and_then(|()| input.flush()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_framed_messages_in_turn() {
        let mut both = frame("{\"a\":1}");
        both.extend(b"Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n");
        both.extend(frame("é"));
        let mut reader = BufReader::new(&both[..]);
        assert_eq!(read_message(&mut reader).as_deref(), Some("{\"a\":1}"));
        assert_eq!(read_message(&mut reader).as_deref(), Some("é"));
        assert_eq!(read_message(&mut reader), None);
    }
}
