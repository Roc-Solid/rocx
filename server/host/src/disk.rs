//! Files a server reads and writes (`File`, D-185): the command-line platform's (cli/host), the
//! same semantics, so a module written against one works on the other. Each runs on a blocking
//! thread (hosted.rs's `blocking`), the call waiting for it.

use std::io::Write;
use std::path::Path;
use std::time::UNIX_EPOCH;

fn said(error: std::io::Error) -> String {
    error.to_string()
}

pub fn exists(path: &str) -> bool {
    Path::new(path).exists()
}

pub fn is_dir(path: &str) -> bool {
    Path::new(path).is_dir()
}

/// Nanoseconds since the epoch; 0 when there is nothing there.
pub fn modified(path: &str) -> u64 {
    std::fs::metadata(path)
        .and_then(|meta| meta.modified())
        .map(|at| at.duration_since(UNIX_EPOCH).map(|since| since.as_nanos() as u64).unwrap_or(0))
        .unwrap_or(0)
}

pub fn read(path: &str) -> Result<String, String> {
    std::fs::read_to_string(path).map_err(said)
}

pub fn read_bytes(path: &str) -> Result<Vec<u8>, String> {
    std::fs::read(path).map_err(said)
}

/// The file written, its directory made first.
pub fn write(path: &str, bytes: &[u8]) -> Result<(), String> {
    let path = Path::new(path);
    if let Some(dir) = path.parent().filter(|dir| !dir.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir).map_err(said)?;
    }
    std::fs::write(path, bytes).map_err(said)
}

/// Made only if nothing is there (`O_EXCL`): true when made, false when something was.
pub fn create_new(path: &str, text: &str) -> Result<bool, String> {
    match std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)
        .and_then(|mut file| file.write_all(text.as_bytes()))
    {
        Ok(()) => Ok(true),
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => Ok(false),
        Err(error) => Err(said(error)),
    }
}

pub fn rename(from: &str, to: &str) -> Result<(), String> {
    std::fs::rename(from, to).map_err(said)
}

pub fn real_path(path: &str) -> Result<String, String> {
    std::fs::canonicalize(path).map(|real| real.to_string_lossy().into_owned()).map_err(said)
}

pub fn make_dirs(path: &str) -> Result<(), String> {
    std::fs::create_dir_all(path).map_err(said)
}

/// A directory's entries, their names alone, sorted.
pub fn list(path: &str) -> Result<Vec<String>, String> {
    let entries = std::fs::read_dir(path).map_err(said)?;
    let mut names = entries
        .map(|entry| entry.map(|entry| entry.file_name().to_string_lossy().into_owned()))
        .collect::<Result<Vec<_>, _>>()
        .map_err(said)?;
    names.sort();
    Ok(names)
}

/// A file, or a directory and everything in it (a symbolic link as the link); nothing when there is
/// nothing there.
pub fn delete(path: &str) -> Result<(), String> {
    let path = Path::new(path);
    match std::fs::symlink_metadata(path) {
        Err(_) => Ok(()),
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path).map_err(said),
        Ok(_) => std::fs::remove_file(path).map_err(said),
    }
}

pub fn copy(from: &str, to: &str) -> Result<(), String> {
    copied(Path::new(from), Path::new(to)).map_err(said)
}

/// A file, or a directory and everything in it (a symbolic link as the link).
fn copied(from: &Path, to: &Path) -> std::io::Result<()> {
    let meta = std::fs::symlink_metadata(from)?;
    if meta.file_type().is_symlink() {
        let _ = std::fs::remove_file(to);
        return std::os::unix::fs::symlink(std::fs::read_link(from)?, to);
    }
    if meta.is_dir() {
        std::fs::create_dir_all(to)?;
        for entry in std::fs::read_dir(from)? {
            let entry = entry?;
            copied(&entry.path(), &to.join(entry.file_name()))?;
        }
        return Ok(());
    }
    if let Some(dir) = to.parent().filter(|dir| !dir.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir)?;
    }
    std::fs::copy(from, to).map(|_| ())
}

/// `link` made a symbolic link to `target`: beside it first, then renamed over what is there (a
/// link or a file; never a directory).
pub fn symlink(target: &str, link: &str) -> Result<(), String> {
    let partial = format!("{link}.{}.tmp", std::process::id());
    let _ = std::fs::remove_file(&partial);
    let made = std::os::unix::fs::symlink(target, &partial).and_then(|()| {
        if std::fs::symlink_metadata(link).is_ok_and(|meta| meta.is_dir()) {
            return Err(std::io::Error::other("a directory is there"));
        }
        std::fs::rename(&partial, link)
    });
    if made.is_err() {
        let _ = std::fs::remove_file(&partial);
    }
    made.map_err(said)
}
