//! Programs a server runs (`Cmd`, D-185): one to its end, on a blocking thread (the call that runs
//! it waits, the server's other calls go on), in a process group of its own so that when its time
//! is up it is killed with everything it started; what it writes is read as it writes it and kept
//! up to a cap, the rest read and dropped, so a command that writes a lot never stalls on a full
//! pipe. Its input is the given text or nothing, never the server's stdin.

use std::io::{Read, Write};
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// What to run.
pub struct Asked {
    pub program: String,
    pub args: Vec<String>,
    pub cwd: String,
    /// `NAME=value`, added to the server's environment.
    pub vars: Vec<String>,
    pub input: String,
    /// 0: stdout and stderr apart; 1: both in one pipe; 2: neither kept.
    pub mode: u8,
    /// 0: no limit.
    pub limit_ms: u64,
    /// Bytes kept of each output; 0: all.
    pub cap: u64,
}

/// How it ended: its exit code (128 plus the signal's number when a signal ended it) and what it
/// wrote.
pub struct Ran {
    pub code: i32,
    pub out: String,
    pub err: String,
}

/// Runs `asked` to its end. `Err` when it couldn't be started.
pub fn run(asked: Asked) -> std::io::Result<Ran> {
    let mut command = Command::new(&asked.program);
    command.args(&asked.args);
    if !asked.cwd.is_empty() {
        command.current_dir(&asked.cwd);
    }
    // `NAME=value` adds a variable; an empty entry (`Cmd.clear_env`) clears what it has so far,
    // the server's own included, so only what comes after it is given.
    for var in &asked.vars {
        if var.is_empty() {
            command.env_clear();
        } else if let Some((name, value)) = var.split_once('=') {
            command.env(name, value);
        }
    }
    command.stdin(if asked.input.is_empty() { Stdio::null() } else { Stdio::piped() });
    // A group of its own: the time limit kills it and what it started, and a signal the server
    // gets (a terminal's ^C) isn't its.
    command.process_group(0);
    let cap = if asked.cap == 0 { u64::MAX } else { asked.cap };
    let (mut child, readers) = match asked.mode {
        2 => {
            command.stdout(Stdio::null()).stderr(Stdio::null());
            (command.spawn()?, Readers::None)
        }
        1 => {
            // One pipe for both: what it wrote, in the order it wrote it.
            let (reader, writer) = std::io::pipe()?;
            command.stdout(writer.try_clone()?).stderr(writer);
            let child = command.spawn()?;
            // The pipe's write ends the command held: reading ends when the child's do.
            drop(command);
            (child, Readers::Merged(read_capped(reader, cap)))
        }
        _ => {
            command.stdout(Stdio::piped()).stderr(Stdio::piped());
            let mut child = command.spawn()?;
            let out = child.stdout.take().map(|out| read_capped(out, cap));
            let err = child.stderr.take().map(|err| read_capped(err, cap));
            (child, Readers::Apart(out, err))
        }
    };
    feed(&mut child, asked.input);
    let deadline =
        (asked.limit_ms > 0).then(|| Instant::now() + Duration::from_millis(asked.limit_ms));
    let (status, timed_out) = wait_until(&mut child, deadline)?;
    // Its output ends when every process holding the pipes has: one it started may outlive it, so
    // what is left of the time is given, then the group is killed.
    let collected = readers.collect(&child, deadline);
    let mut ran = Ran { code: exit_code(status), out: collected.0, err: collected.1 };
    if timed_out {
        let note = format!("{}: killed after {} ms, its time limit", asked.program, asked.limit_ms);
        let into = if asked.mode == 1 { &mut ran.out } else { &mut ran.err };
        if !into.is_empty() && !into.ends_with('\n') {
            into.push('\n');
        }
        into.push_str(&note);
    }
    Ok(ran)
}

enum Readers {
    None,
    Merged(JoinHandle<String>),
    Apart(Option<JoinHandle<String>>, Option<JoinHandle<String>>),
}

impl Readers {
    /// What was read: (out, err).
    fn collect(self, child: &Child, deadline: Option<Instant>) -> (String, String) {
        let join = |handle: Option<JoinHandle<String>>| -> String {
            let Some(handle) = handle else { return String::new() };
            while !handle.is_finished() {
                if deadline.is_some_and(|at| Instant::now() >= at) {
                    kill_group(child);
                    break;
                }
                std::thread::sleep(Duration::from_millis(5));
            }
            handle.join().unwrap_or_default()
        };
        match self {
            Readers::None => (String::new(), String::new()),
            Readers::Merged(both) => (join(Some(both)), String::new()),
            Readers::Apart(out, err) => (join(out), join(err)),
        }
    }
}

/// Reads `from` to its end on a thread of its own, keeping the first `cap` bytes; a line at the end
/// says where it was cut.
fn read_capped(mut from: impl Read + Send + 'static, cap: u64) -> JoinHandle<String> {
    std::thread::spawn(move || {
        let mut kept = Vec::new();
        let mut seen: u64 = 0;
        let mut chunk = [0u8; 64 * 1024];
        loop {
            match from.read(&mut chunk) {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    let room = cap.saturating_sub(seen).min(n as u64) as usize;
                    kept.extend_from_slice(&chunk[..room]);
                    seen += n as u64;
                }
            }
        }
        let mut text = String::from_utf8_lossy(&kept).into_owned();
        if seen > cap {
            if !text.ends_with('\n') {
                text.push('\n');
            }
            text.push_str(&format!("… cut at {cap} bytes of {seen}"));
        }
        text
    })
}

/// Waits for the child, killing its group at `deadline`: how it ended, and whether its time ran out.
fn wait_until(child: &mut Child, deadline: Option<Instant>) -> std::io::Result<(ExitStatus, bool)> {
    let Some(deadline) = deadline else { return Ok((child.wait()?, false)) };
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok((status, false));
        }
        if Instant::now() >= deadline {
            kill_group(child);
            return Ok((child.wait()?, true));
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

/// SIGKILL to the child's process group (its id: `process_group(0)` made it the leader).
fn kill_group(child: &Child) {
    // SAFETY: C: numbers alone.
    unsafe { libc::kill(-(child.id() as i32), libc::SIGKILL) };
}

/// The child's input, written by a thread, then closed.
fn feed(child: &mut Child, input: String) {
    if let Some(mut stdin) = child.stdin.take() {
        std::thread::spawn(move || {
            let _ = stdin.write_all(input.as_bytes());
        });
    }
}

fn exit_code(status: ExitStatus) -> i32 {
    status.code().unwrap_or_else(|| 128 + status.signal().unwrap_or(0))
}
