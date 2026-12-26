//! `rocx-update` (D-268): an app's update over the air, written for `rocx build --android --update`,
//! and the key it is signed with. `ROCX_UPDATES_KEY` in its environment is the private key.
//!
//! - `rocx-update key`: a new private key.
//! - `rocx-update public`: the public key of `ROCX_UPDATES_KEY`, which an app is built with.
//! - `rocx-update write <address's folder> <app's id> <host> <number> <version> <file>…`: each
//!   file packed into
//!   `files/<sha256>`, then `<host>/latest.txt` and the phone's (`android/latest.txt`: the newest of any
//!   host, D-275), last and whole, so what an app reads is always there.

use rocx_native::updates::{self, File, Update};
use std::path::Path;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let ran = match args[..] {
        ["key"] => new_key(),
        ["public"] => {
            private().and_then(|seed| updates::public(&seed)).map(|key| updates::hex(&key))
        }
        ["write", folder, app, host, number, version, ref files @ ..] => {
            write(Path::new(folder), app, host, (number, version), files)
        }
        _ => {
            Err("usage: rocx-update key | public | write <folder> <app> <host> <number> <version> <file>…"
                .into())
        }
    };
    match ran {
        Ok(said) => println!("{said}"),
        Err(why) => {
            eprintln!("{why}");
            std::process::exit(1);
        }
    }
}

fn new_key() -> Result<String, String> {
    use ring::rand::SecureRandom;
    let mut seed = [0u8; 32];
    ring::rand::SystemRandom::new()
        .fill(&mut seed)
        .map_err(|_| "the system gave no random bytes")?;
    Ok(updates::hex(&seed))
}

fn private() -> Result<[u8; 32], String> {
    let given = std::env::var("ROCX_UPDATES_KEY").unwrap_or_default();
    updates::key(&given).ok_or_else(|| "ROCX_UPDATES_KEY isn't a key: 64 hexadecimal digits".into())
}

fn write(
    folder: &Path,
    app: &str,
    host: &str,
    (number, version): (&str, &str),
    files: &[&str],
) -> Result<String, String> {
    let seed = private()?;
    let number = number.parse().map_err(|_| format!("{number} isn't a number"))?;
    let failed = |path: &Path, why: std::io::Error| format!("{}: {why}", path.display());
    let packed_in = folder.join("files");
    let said_in = [folder.join(host), folder.join(updates::phone(host))];
    for dir in [&packed_in].into_iter().chain(&said_in) {
        std::fs::create_dir_all(dir).map_err(|why| failed(dir, why))?;
    }
    let mut update = Update {
        app: app.into(),
        host: host.into(),
        number,
        version: version.into(),
        files: Vec::new(),
    };
    let mut total = 0;
    for path in files.iter().map(Path::new) {
        let bytes = std::fs::read(path).map_err(|why| failed(path, why))?;
        let packed = updates::pack(&bytes).map_err(|why| failed(path, why))?;
        let sha256 = updates::sha256(&packed);
        total += packed.len();
        let to = packed_in.join(&sha256);
        std::fs::write(&to, &packed).map_err(|why| failed(&to, why))?;
        let name = path.file_name().unwrap_or_default().to_string_lossy().into_owned();
        update.files.push(File { name, sha256, size: bytes.len() as u64 });
    }
    let text = update.signed(&seed)?;
    // What an app will read it as: refused here, not on the phone.
    Update::read(&text, &updates::public(&seed)?)?;
    for dir in &said_in {
        let at = dir.join(updates::LATEST);
        let making = dir.join("latest.txt.new");
        std::fs::write(&making, &text)
            .and_then(|()| std::fs::rename(&making, &at))
            .map_err(|why| failed(&at, why))?;
    }
    Ok(total.to_string())
}
