//! An app's updates over the air (D-268). An app's Roc is a WebAssembly module (D-267), so a phone
//! may start a newer one than it was installed with: one it found at the address its build names,
//! signed with the app's key, made for the host it has.
//!
//! An address (`rocx build --android --updates …`) holds files alone, so an app's own server or any
//! host of files can be one:
//!
//! ```text
//! <address>/<host>/latest.txt    what the newest update for that host is (`Update`), signed
//! <address>/<phone>/latest.txt   the newest of any host (`android`, a host's name up to its `-`)
//! <address>/files/<sha256>       each of its files, compressed (gzip), named by what it holds
//! ```
//!
//! `<host>` says what a module needs of the app it runs in (the platform's fingerprint, and the app's
//! Kotlin): an app sees only the updates made for it, and none once the host moves on, until it is
//! installed again. `rocx-update` (src/bin) writes them.
//!
//! **A newer app.** When the newest of any host is newer than what runs and for another host, no update
//! brings it: the person installs the app again (D-275), and the page is told, to say so
//! (`Updates.needs_install!`).
//!
//! **When.** The app starts at once with what it has. A check (after the start, as the app comes back
//! to the screen, `Updates.check!`) runs on a thread of its own; an update is taken whole or not at
//! all, starts at the next start of the process, and the page is told it waits
//! (`Updates.ready!`: `listen`), to offer `Updates.restart!`.
//!
//! **Going back.** A start is held good once the app has run for `SETTLED`, or is left. An update that
//! can't be loaded, or whose process ended twice before that, is never started again; the one before it
//! is, else the app as installed. A newer install wins over an older update.
//!
//! The shell's part: `configure` before the start, `choose` for what to start, `failed` when that
//! didn't, `came_back` and `left` as the app is shown and hidden.

use crate::{Level, Message, http, log, post};
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

/// How long an app has run when its start is held good.
const SETTLED: Duration = Duration::from_secs(5);
/// The starts of an update that may end before they were held good.
const TRIES: u32 = 2;
/// How long after a check the app's coming back to the screen makes another.
const AGAIN: Duration = Duration::from_secs(600);
/// The most an update's files may be, unpacked, and what says what they are.
const MOST: u64 = 64 << 20;
const MOST_SAID: usize = 64 << 10;

/// The app's module among an update's files; the others are its stylesheets' tables
/// (`styles-<hash>.css.rcss`) and their order (`sheets.txt`, D-281).
pub const MODULE: &str = "app.wasm";
/// An address's file for a host, and for the newest of any (`phone`).
pub const LATEST: &str = "latest.txt";
/// Its version, kept beside them.
const VERSION: &str = "version";

// ---- What an address holds ----

/// `latest.txt`: an update, as its signer said it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Update {
    /// The app's id (`dev.acme.app`): a key two apps share signs for one at a time.
    pub app: String,
    /// The host it is for (`<host>` above).
    pub host: String,
    /// Which is newer: the time it was built (seconds since 1970).
    pub number: u64,
    /// What people call it (`1.2.0`: mobile.properties' `version`).
    pub version: String,
    pub files: Vec<File>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct File {
    pub name: String,
    /// The SHA-256 of the packed file, in hex: its name at the address.
    pub sha256: String,
    /// Its size unpacked.
    pub size: u64,
}

const FIRST: &str = "rocx update 1";

impl Update {
    /// `latest.txt`'s text, signed by `seed` (the app's private key).
    pub fn signed(&self, seed: &[u8; 32]) -> Result<String, String> {
        let mut text = format!(
            "{FIRST}\napp {}\nhost {}\nnumber {}\nversion {}\n",
            self.app, self.host, self.number, self.version
        );
        for file in &self.files {
            text.push_str(&format!("file {} {} {}\n", file.sha256, file.size, file.name));
        }
        let signature = pair(seed)?.sign(text.as_bytes());
        text.push_str(&format!("signed {}\n", hex(signature.as_ref())));
        Ok(text)
    }

    /// `latest.txt` read, when `key` (the app's public key) signed it. Nothing of it is read before
    /// that is known.
    pub fn read(text: &str, key: &[u8; 32]) -> Result<Update, String> {
        let (said, signature) =
            text.rsplit_once("signed ").ok_or("it isn't signed (no `signed` line)")?;
        let signature = unhex(signature.trim()).ok_or("its signature isn't hexadecimal")?;
        ring::signature::UnparsedPublicKey::new(&ring::signature::ED25519, key)
            .verify(said.as_bytes(), &signature)
            .map_err(|_| "it isn't signed with this app's key")?;
        let mut lines = said.lines();
        if lines.next() != Some(FIRST) {
            return Err("it is another version's".into());
        }
        let mut update = Update {
            app: String::new(),
            host: String::new(),
            number: 0,
            version: String::new(),
            files: Vec::new(),
        };
        for line in lines {
            let wrong = || format!("a line isn't an update's: {line}");
            let (word, rest) = line.split_once(' ').ok_or_else(wrong)?;
            match word {
                "app" => update.app = rest.to_string(),
                "host" => update.host = rest.to_string(),
                "version" => update.version = rest.to_string(),
                "number" => update.number = rest.parse().map_err(|_| wrong())?,
                "file" => {
                    let mut parts = rest.splitn(3, ' ');
                    let (Some(sha256), Some(size), Some(name)) =
                        (parts.next(), parts.next(), parts.next())
                    else {
                        return Err(wrong());
                    };
                    let size = size.parse().map_err(|_| wrong())?;
                    if unhex(sha256).is_none_or(|hash| hash.len() != 32) || !plain(name) {
                        return Err(wrong());
                    }
                    let (name, sha256) = (name.to_string(), sha256.to_string());
                    update.files.push(File { name, sha256, size });
                }
                _ => return Err(wrong()),
            }
        }
        if update.files.iter().map(|file| file.size).fold(0u64, u64::saturating_add) > MOST {
            return Err("its files are too big".into());
        }
        if !update.files.iter().any(|file| file.name == MODULE) {
            return Err(format!("it has no {MODULE}"));
        }
        Ok(update)
    }
}

/// A file's name in the update's own folder: never a path out of it.
fn plain(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('.')
        && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"-_.".contains(&byte))
}

/// A host's phone, `android` of `android-<hash>`: the folder of the newest update of any of its hosts.
pub fn phone(host: &str) -> &str {
    host.split('-').next().unwrap_or(host)
}

fn pair(seed: &[u8; 32]) -> Result<ring::signature::Ed25519KeyPair, String> {
    ring::signature::Ed25519KeyPair::from_seed_unchecked(seed)
        .map_err(|why| format!("the key can't be used: {why}"))
}

/// The public key of a private one, which the app is built with.
pub fn public(seed: &[u8; 32]) -> Result<[u8; 32], String> {
    use ring::signature::KeyPair;
    let made = pair(seed)?;
    made.public_key().as_ref().try_into().map_err(|_| "the key has no public half".to_string())
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn unhex(text: &str) -> Option<Vec<u8>> {
    let digits: Option<Vec<u8>> =
        text.chars().map(|digit| digit.to_digit(16).map(|digit| digit as u8)).collect();
    let digits = digits?;
    (digits.len() % 2 == 0).then(|| digits.chunks(2).map(|two| two[0] << 4 | two[1]).collect())
}

/// 32 bytes in hex: a key.
pub fn key(text: &str) -> Option<[u8; 32]> {
    unhex(text.trim())?.try_into().ok()
}

pub fn sha256(bytes: &[u8]) -> String {
    hex(ring::digest::digest(&ring::digest::SHA256, bytes).as_ref())
}

pub fn pack(bytes: &[u8]) -> std::io::Result<Vec<u8>> {
    let mut out = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::best());
    out.write_all(bytes)?;
    out.finish()
}

/// A packed file as its update says it is: its hash checked before it is unpacked, and never
/// unpacked past the size said.
fn unpack(packed: &[u8], file: &File) -> Result<Vec<u8>, String> {
    if sha256(packed) != file.sha256 {
        return Err(format!("{} isn't the file that was signed", file.name));
    }
    let mut out = Vec::new();
    flate2::read::GzDecoder::new(packed)
        .take(file.size + 1)
        .read_to_end(&mut out)
        .map_err(|why| format!("{} can't be unpacked: {why}", file.name))?;
    if out.len() as u64 != file.size {
        return Err(format!("{} isn't as long as was said", file.name));
    }
    Ok(out)
}

// ---- What the phone keeps ----

/// Which update the app starts with, kept in `<the app's files>/updates/state` beside a folder for
/// each update (its number).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
struct State {
    /// The newest one taken.
    at: Option<(u64, Health)>,
    /// The good one before it, until it is good too.
    was: Option<u64>,
    /// Those never to start again.
    bad: Vec<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Health {
    /// It ran.
    Good,
    /// How often it was started, never yet held good.
    Tried(u32),
}

impl State {
    fn text(&self) -> String {
        let mut out = String::new();
        match self.at {
            Some((number, Health::Good)) => out.push_str(&format!("good {number}\n")),
            Some((number, Health::Tried(times))) => {
                out.push_str(&format!("tried {number} {times}\n"))
            }
            None => {}
        }
        if let Some(number) = self.was {
            out.push_str(&format!("was {number}\n"));
        }
        for number in &self.bad {
            out.push_str(&format!("bad {number}\n"));
        }
        out
    }

    /// A line that says nothing known is passed over: at worst the app starts as installed.
    fn read(text: &str) -> State {
        let mut state = State::default();
        for line in text.lines() {
            let mut words = line.split(' ');
            let word = words.next().unwrap_or_default();
            let mut number = || words.next().and_then(|word| word.parse::<u64>().ok());
            match (word, number(), number()) {
                ("good", Some(at), _) => state.at = Some((at, Health::Good)),
                ("tried", Some(at), Some(times)) => {
                    state.at = Some((at, Health::Tried(times.min(u32::MAX as u64) as u32)))
                }
                ("was", Some(at), _) => state.was = Some(at),
                ("bad", Some(at), _) => state.bad.push(at),
                _ => {}
            }
        }
        state
    }

    /// The newest one given up: the one before it is next.
    fn give_up(&mut self) {
        if let Some((number, _)) = self.at.take() {
            self.bad.push(number);
        }
        self.at = self.was.take().map(|number| (number, Health::Good));
    }
}

/// The app's updates in this process.
struct Updates {
    address: String,
    key: [u8; 32],
    app: String,
    host: String,
    /// The installed app's own number.
    installed: u64,
    /// `<the app's files>/updates`.
    dir: PathBuf,
    state: State,
    /// What this process runs: an update's number, or the installed app's.
    running: u64,
    checked: Option<Instant>,
    /// Whether there is a newer version that only a newer install has.
    install: bool,
    /// One whose stylesheet's table only a newer host reads: not fetched again.
    unread: Option<u64>,
    /// The page's streams that wait to hear of one (`listen`), with the run of the app each is of.
    listening: BTreeMap<u64, u64>,
}

/// The installed app's version, as its shell says it (`version`).
static INSTALLED: Mutex<String> = Mutex::new(String::new());
static UPDATES: Mutex<Option<Updates>> = Mutex::new(None);
static CHECKING: AtomicBool = AtomicBool::new(false);

fn with<R>(f: impl FnOnce(&mut Updates) -> R) -> Option<R> {
    UPDATES.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_mut().map(f)
}

impl Updates {
    fn folder(&self, number: u64) -> PathBuf {
        self.dir.join(number.to_string())
    }

    /// Written beside and put in place, so a process that ends leaves one or the other.
    fn keep(&self) {
        let (at, making) = (self.dir.join("state"), self.dir.join("state.new"));
        let kept = std::fs::create_dir_all(&self.dir)
            .and_then(|()| std::fs::write(&making, self.state.text()))
            .and_then(|()| std::fs::rename(&making, &at));
        if let Err(why) = kept {
            log(Level::Error, &format!("rocx: the updates' state wasn't kept: {why}"));
        }
    }

    /// What to start now, its start counted; the installed app's when none. What isn't wanted any
    /// more is deleted.
    fn choose(&mut self) -> Option<PathBuf> {
        while let Some((number, health)) = self.state.at {
            if number <= self.installed {
                self.state.at = None;
                self.state.was = None;
            } else if let Health::Tried(times) = health {
                if times >= TRIES || !self.folder(number).join(MODULE).is_file() {
                    log(
                        Level::Error,
                        &format!("rocx: update {number} didn't start: it is given up"),
                    );
                    self.state.give_up();
                } else {
                    self.state.at = Some((number, Health::Tried(times + 1)));
                    break;
                }
            } else if self.folder(number).join(MODULE).is_file() {
                break;
            } else {
                self.state.at = None;
            }
        }
        self.state.bad.retain(|number| *number > self.installed);
        self.keep();
        self.tidy();
        self.running = self.state.at.map_or(self.installed, |(number, _)| number);
        self.state.at.map(|(number, _)| self.folder(number))
    }

    fn tidy(&self) {
        let kept: Vec<String> = [self.state.at.map(|(number, _)| number), self.state.was]
            .into_iter()
            .flatten()
            .chain((self.running > 0).then_some(self.running))
            .map(|number| number.to_string())
            .collect();
        for entry in std::fs::read_dir(&self.dir).into_iter().flatten().flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if entry.path().is_dir() && !kept.contains(&name) {
                let _ = std::fs::remove_dir_all(entry.path());
            }
        }
    }

    /// Whether one newer than what runs waits for the next start.
    fn ready(&self) -> bool {
        self.state.at.is_some_and(|(number, _)| number > self.running)
    }

    /// Whether `number` is worth taking.
    fn wants(&self, number: u64) -> bool {
        number > self.running
            && self.state.at.is_none_or(|(at, _)| number > at)
            && !self.state.bad.contains(&number)
            && self.unread != Some(number)
    }

    /// Whether `newest`, of any host, needs the app installed again: a newer one than runs or waits,
    /// for a host this isn't.
    fn needs_install(&self, newest: &Update) -> bool {
        let at = self.state.at.map_or(self.running, |(number, _)| number.max(self.running));
        newest.app == self.app && newest.host != self.host && newest.number > at
    }

    /// `number`, whose files are in place, starts next.
    fn take(&mut self, number: u64) {
        if let Some((at, Health::Good)) = self.state.at {
            self.state.was = Some(at);
        }
        self.state.at = Some((number, Health::Tried(0)));
        self.keep();
        self.tidy();
    }

    fn good(&mut self) {
        if let Some((number, Health::Tried(_))) = self.state.at
            && number == self.running
        {
            self.state.at = Some((number, Health::Good));
            self.state.was = None;
            self.keep();
            self.tidy();
        }
    }
}

// ---- The shell's side ----

/// Before the start, after `crate::files`: where updates are and what the app takes, a line each:
/// the address, the public key (hex), the app's id, its host, the number it was installed with.
/// Without an address, or with one that can't be used, the app takes none.
pub(crate) fn configure(dir: &Path, said: &str) {
    let lines: Vec<&str> = said.lines().collect();
    let made = match lines[..] {
        [address, public, app, host, installed] => (|| {
            let dir = dir.join("updates");
            let state =
                State::read(&std::fs::read_to_string(dir.join("state")).unwrap_or_default());
            Some(Updates {
                address: address.trim_end_matches('/').to_string(),
                key: key(public)?,
                app: app.to_string(),
                host: host.to_string(),
                installed: installed.parse().ok()?,
                dir,
                state,
                running: 0,
                checked: None,
                install: false,
                unread: None,
                listening: BTreeMap::new(),
            })
        })(),
        _ => None,
    };
    if made.is_none() {
        log(Level::Error, "rocx: the app's updates aren't set up as rocx build sets them: none");
    }
    *UPDATES.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = made;
}

/// The folder of the update to start (its `app.wasm` and tables), "" for the installed app.
pub(crate) fn choose() -> String {
    let at = with(Updates::choose).flatten();
    at.map(|at| at.to_string_lossy().into_owned()).unwrap_or_default()
}

/// What `choose` gave didn't start: what to start in its place.
pub(crate) fn failed(why: &str) -> String {
    with(|updates| {
        log(Level::Error, &format!("rocx: update {} didn't load: {why}", updates.running));
        updates.state.give_up();
    });
    choose()
}

/// The app is up: its first check, and in a while its start held good, by the main thread itself, so
/// one that hangs isn't.
pub(crate) fn started() {
    if with(|_| ()).is_none() {
        return;
    }
    check(true);
    std::thread::spawn(|| {
        std::thread::sleep(SETTLED);
        post(Message::Updates(News::Settled));
    });
}

/// The app is on the screen again.
pub(crate) fn came_back() {
    check(false);
}

/// The app is left, which a start that failed never gets to.
pub(crate) fn left() {
    with(Updates::good);
}

/// Whether an update waits for the next start.
pub(crate) fn ready() -> bool {
    with(|updates| updates.ready()).unwrap_or(false)
}

// ---- The page's side (packages/device's `Updates`) ----

/// Where the page listens for an update (`Endpoint.listen!`): answered here, never by a server.
const STREAM: &str = "/rocx/phone/updates";

/// `updates.state`'s answer: whether the app takes updates, and whether one waits.
pub(crate) fn state() -> &'static str {
    match with(|updates| updates.ready()) {
        None => "\"none\"",
        Some(false) => "\"waiting\"",
        Some(true) => "\"ready\"",
    }
}

/// The shell's, before the start: the installed app's version.
pub(crate) fn installed_as(version: &str) {
    *INSTALLED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = version.to_string();
}

/// `updates.version`'s answer: the version that runs, an update's or the installed app's.
pub(crate) fn version() -> String {
    let updated = with(|updates| {
        (updates.running > updates.installed)
            .then(|| std::fs::read_to_string(updates.folder(updates.running).join(VERSION)).ok())
            .flatten()
    });
    let said = updated.flatten().unwrap_or_else(|| {
        INSTALLED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
    });
    rocx_engine::json::quoted(&said)
}

/// A stream the page opens, when it is this one.
pub(crate) fn listen(id: u64, url: &str) -> bool {
    if !url.ends_with(STREAM) {
        return false;
    }
    let made = crate::generation();
    let heard = with(|updates| {
        updates.listening.insert(id, made);
        (updates.ready(), updates.install)
    });
    match heard {
        None => post(Message::Heard(made, id, http::Heard::Closed(None))),
        Some((ready, install)) => {
            if ready {
                tell(id, made, News::Ready);
            }
            if install {
                tell(id, made, News::Install);
            }
        }
    }
    true
}

pub(crate) fn unlisten(id: u64) {
    with(|updates| updates.listening.remove(&id));
}

/// `news` as the page's stream says it.
fn tell(id: u64, made: u64, news: News) {
    let data = match news {
        News::Ready => "\"ready\"",
        News::Install => "\"install\"",
        News::Settled => return,
    };
    let event = http::Heard::Event { name: "message".into(), data: data.into() };
    post(Message::Heard(made, id, event));
}

/// What a thread here tells the main one.
#[derive(Clone, Copy)]
pub enum News {
    Settled,
    /// An update waits for the next start.
    Ready,
    /// A newer version needs the app installed again.
    Install,
}

pub(crate) fn news(news: News) {
    match news {
        News::Settled => left(),
        News::Ready | News::Install => {
            let all = with(|updates| updates.listening.clone()).unwrap_or_default();
            for (id, made) in all {
                tell(id, made, news);
            }
        }
    }
}

// ---- A check ----

/// Looks for a newer update, on a thread of its own, one at a time; unless it is asked for (`now`),
/// not soon after the last.
pub(crate) fn check(now: bool) {
    let due = with(|updates| {
        let due = now || updates.checked.is_none_or(|at| at.elapsed() >= AGAIN);
        if due {
            updates.checked = Some(Instant::now());
        }
        due
    });
    if due != Some(true) || CHECKING.swap(true, Ordering::AcqRel) {
        return;
    }
    std::thread::spawn(|| {
        let had = with(|updates| updates.install);
        let found = look();
        let install = look_past();
        CHECKING.store(false, Ordering::Release);
        match found {
            Ok(Some(number)) => {
                log(
                    Level::Info,
                    &format!("rocx: update {number} is here: it starts at the next start"),
                );
                post(Message::Updates(News::Ready));
            }
            Ok(None) => {}
            // No network, say: the next check may find it.
            Err(why) => log(Level::Warn, &format!("rocx: no update: {why}")),
        }
        match install {
            Ok(true) if had != Some(true) => {
                log(Level::Info, "rocx: a newer version needs the app installed again");
                post(Message::Updates(News::Install));
            }
            Ok(_) => {}
            Err(why) => log(Level::Warn, &format!("rocx: the newest version isn't known: {why}")),
        }
    });
}

/// The newest update taken whole, its files checked and in place; none when there is nothing newer.
fn look() -> Result<Option<u64>, String> {
    let Some((address, key, app, host, dir)) = with(|updates| {
        let Updates { address, key, app, host, dir, .. } = updates;
        (address.clone(), *key, app.clone(), host.clone(), dir.clone())
    }) else {
        return Ok(None);
    };
    let Some(said) = get(&format!("{address}/{host}/{LATEST}"), MOST_SAID)? else {
        return Ok(None);
    };
    let update = Update::read(&String::from_utf8_lossy(&said), &key)?;
    if update.app != app || update.host != host {
        return Err(format!("it is for {} on {}", update.app, update.host));
    }
    if with(|updates| updates.wants(update.number)) != Some(true) {
        return Ok(None);
    }
    let failed = |why: std::io::Error| format!("it wasn't kept: {why}");
    let (making, folder) = (dir.join("new"), dir.join(update.number.to_string()));
    let _ = std::fs::remove_dir_all(&making);
    std::fs::create_dir_all(&making).map_err(failed)?;
    for file in &update.files {
        let url = format!("{address}/files/{}", file.sha256);
        let packed = get(&url, MOST as usize)?.ok_or_else(|| format!("{url}: 404"))?;
        let bytes = unpack(&packed, file)?;
        if file.name.ends_with(".rcss") && !crate::css::readable(&bytes) {
            with(|updates| updates.unread = Some(update.number));
            return Err(format!("{} is for another host", file.name));
        }
        // On the disk before it is taken: a phone may lose its power.
        std::fs::File::create(making.join(&file.name))
            .and_then(|mut out| out.write_all(&bytes).and_then(|()| out.sync_all()))
            .map_err(failed)?;
    }
    std::fs::write(making.join(VERSION), &update.version).map_err(failed)?;
    let _ = std::fs::remove_dir_all(&folder);
    std::fs::rename(&making, &folder).map_err(failed)?;
    with(|updates| updates.take(update.number));
    Ok(Some(update.number))
}

/// Whether the newest version of any host is one only a newer install has.
fn look_past() -> Result<bool, String> {
    let Some((address, key, host)) =
        with(|updates| (updates.address.clone(), updates.key, updates.host.clone()))
    else {
        return Ok(false);
    };
    // None: written before D-275.
    let Some(said) = get(&format!("{address}/{}/{LATEST}", phone(&host)), MOST_SAID)? else {
        return Ok(false);
    };
    let newest = Update::read(&String::from_utf8_lossy(&said), &key)?;
    let install = with(|updates| {
        updates.install = updates.unread.is_some() || updates.needs_install(&newest);
        updates.install
    });
    Ok(install.unwrap_or(false))
}

/// A file at the address, or none there (404, or a store's 403 for what it doesn't have).
fn get(url: &str, most: usize) -> Result<Option<Vec<u8>>, String> {
    let answer = http::fetch_bytes("GET", url, &[], &[], false)?;
    match answer.status {
        200 if answer.body.len() <= most => Ok(Some(answer.body)),
        200 => Err(format!("{url} is too big")),
        403 | 404 => Ok(None),
        status => Err(format!("{url}: {status}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEED: [u8; 32] = [7; 32];

    fn folder(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("rocx-updates-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn update(number: u64, packed: &[u8], size: u64) -> Update {
        let file = File { name: MODULE.into(), sha256: sha256(packed), size };
        Update {
            app: "dev.acme.app".into(),
            host: "android-1".into(),
            number,
            version: "1.2.0".into(),
            files: vec![file],
        }
    }

    fn updates(dir: &Path, installed: u64) -> Updates {
        Updates {
            address: String::new(),
            key: public(&SEED).unwrap(),
            app: "dev.acme.app".into(),
            host: "android-1".into(),
            installed,
            state: State::read(&std::fs::read_to_string(dir.join("state")).unwrap_or_default()),
            dir: dir.to_path_buf(),
            running: 0,
            checked: None,
            install: false,
            unread: None,
            listening: BTreeMap::new(),
        }
    }

    /// `number`'s files put in place, as a check leaves them, and taken.
    fn taken(updates: &mut Updates, number: u64) {
        let at = updates.folder(number);
        std::fs::create_dir_all(&at).unwrap();
        std::fs::write(at.join(MODULE), "a module").unwrap();
        updates.take(number);
    }

    fn started(updates: &mut Updates) -> Option<u64> {
        updates.choose().map(|at| at.file_name().unwrap().to_str().unwrap().parse().unwrap())
    }

    #[test]
    fn what_is_signed_is_read_and_nothing_else() {
        let key = public(&SEED).unwrap();
        let made = update(5, b"packed", 6);
        let text = made.signed(&SEED).unwrap();
        assert_eq!(Update::read(&text, &key), Ok(made.clone()));
        for wrong in [
            text.replace("number 5", "number 6"),
            text.replace("signed ", "file x 1 app.wasm\nsigned "),
            made.signed(&[8; 32]).unwrap(),
            text.split("signed").next().unwrap().to_string(),
            String::new(),
        ] {
            assert!(Update::read(&wrong, &key).is_err(), "{wrong}");
        }
    }

    #[test]
    fn a_signed_update_still_cant_name_a_file_outside_its_folder_or_too_big() {
        let key = public(&SEED).unwrap();
        for name in ["../state", "/etc/x", ".hidden", "a b", ""] {
            let mut made = update(5, b"packed", 6);
            made.files.push(File { name: name.into(), sha256: sha256(b""), size: 1 });
            assert!(Update::read(&made.signed(&SEED).unwrap(), &key).is_err(), "{name}");
        }
        let big = update(5, b"packed", MOST + 1);
        assert!(Update::read(&big.signed(&SEED).unwrap(), &key).unwrap_err().contains("too big"));
        let none = Update { files: Vec::new(), ..big };
        assert!(Update::read(&none.signed(&SEED).unwrap(), &key).unwrap_err().contains(MODULE));
    }

    #[test]
    fn a_file_is_unpacked_only_as_it_was_signed() {
        let packed = pack(b"a module").unwrap();
        let file = |size| File { name: MODULE.into(), sha256: sha256(&packed), size };
        assert_eq!(unpack(&packed, &file(8)).unwrap(), b"a module");
        assert!(unpack(&packed, &file(7)).is_err());
        assert!(unpack(&packed, &file(9)).is_err());
        assert!(unpack(&pack(b"another").unwrap(), &file(7)).is_err());
    }

    #[test]
    fn an_update_starts_next_and_the_one_before_goes_once_it_is_good() {
        let dir = folder("next");
        let mut now = updates(&dir, 10);
        assert_eq!(started(&mut now), None);
        assert!(!now.ready());
        taken(&mut now, 20);
        assert!(now.ready() && !now.wants(20) && now.wants(21));

        let mut now = updates(&dir, 10);
        assert_eq!(started(&mut now), Some(20));
        assert!(!now.ready());
        now.good();
        taken(&mut now, 30);
        // The one that runs stays while it does.
        assert!(dir.join("20").exists());

        let mut now = updates(&dir, 10);
        assert_eq!(started(&mut now), Some(30));
        assert!(dir.join("20").exists());
        now.good();
        assert!(!dir.join("20").exists() && dir.join("30").exists());
    }

    #[test]
    fn one_whose_process_ends_twice_is_given_up_for_the_one_before() {
        let dir = folder("ends");
        let mut now = updates(&dir, 10);
        now.choose();
        taken(&mut now, 20);
        let mut now = updates(&dir, 10);
        now.choose();
        now.good();
        taken(&mut now, 30);
        assert_eq!(started(&mut updates(&dir, 10)), Some(30));
        assert_eq!(started(&mut updates(&dir, 10)), Some(30));
        let mut now = updates(&dir, 10);
        assert_eq!(started(&mut now), Some(20));
        assert!(!now.wants(30) && now.wants(31));
        assert!(!dir.join("30").exists());
    }

    #[test]
    fn one_that_cant_load_gives_way_at_once_down_to_the_installed_app() {
        let dir = folder("load");
        let mut now = updates(&dir, 10);
        now.choose();
        taken(&mut now, 20);
        assert_eq!(started(&mut now), Some(20));
        now.state.give_up();
        assert_eq!(started(&mut now), None);
        assert_eq!(now.running, 10);
        assert!(!now.wants(20));
    }

    #[test]
    fn a_newer_install_wins_over_an_older_update() {
        let dir = folder("install");
        let mut now = updates(&dir, 10);
        now.choose();
        taken(&mut now, 20);
        let mut now = updates(&dir, 25);
        assert_eq!(started(&mut now), None);
        assert!(!dir.join("20").exists());
        assert!(!now.wants(20) && now.wants(26));
    }

    #[test]
    fn only_a_newer_one_for_another_host_needs_an_install() {
        let dir = folder("needs");
        let mut now = updates(&dir, 10);
        now.choose();
        let newest = |host: &str, number| Update { host: host.into(), ..update(number, b"", 0) };
        assert!(now.needs_install(&newest("android-2", 20)));
        assert!(!now.needs_install(&newest("android-1", 20)), "an update brings it");
        assert!(!now.needs_install(&newest("android-2", 10)), "it isn't newer");
        let theirs = Update { app: "dev.other.app".into(), ..newest("android-2", 20) };
        assert!(!now.needs_install(&theirs));
        // One that waits here is newer than that.
        taken(&mut now, 30);
        assert!(!now.needs_install(&newest("android-2", 20)));
        assert!(now.needs_install(&newest("android-2", 31)));
    }

    #[test]
    fn a_state_it_cant_read_starts_the_installed_app() {
        let dir = folder("state");
        std::fs::write(dir.join("state"), "good\ntried x\n\u{0}\u{1}").unwrap();
        assert_eq!(started(&mut updates(&dir, 10)), None);
        // Nor does one whose files are gone.
        std::fs::write(dir.join("state"), "good 20\n").unwrap();
        assert_eq!(started(&mut updates(&dir, 10)), None);
    }

    /// The whole way, over HTTP: this process's one `UPDATES`, so one test.
    #[test]
    fn a_check_takes_what_the_address_has() {
        let dir = folder("check");
        let packed = pack(b"a module").unwrap();
        let made = update(20, &packed, 8);
        let latest = Arc::new(Mutex::new(Some(made.signed(&SEED).unwrap())));
        let any = Arc::new(Mutex::new(None));
        let (address, asked) = serve(latest.clone(), any.clone(), packed);
        let key = hex(&public(&SEED).unwrap());
        configure(&dir, &format!("{address}/updates/\n{key}\ndev.acme.app\nandroid-1\n10"));
        installed_as("1.0");
        assert_eq!(choose(), "");
        assert_eq!(version(), "\"1.0\"");
        assert_eq!(state(), "\"waiting\"");
        assert_eq!(look(), Ok(Some(20)));
        assert_eq!(state(), "\"ready\"");
        let kept = std::fs::read(dir.join("updates/20").join(MODULE)).unwrap();
        assert_eq!(kept, b"a module");
        // Not taken twice.
        assert_eq!(look(), Ok(None));
        assert_eq!(asked.lock().unwrap().len(), 3);

        // Another's, another key's, a file that isn't there, and none at all: what there is stays.
        let theirs = Update { app: "dev.other.app".into(), number: 30, ..made.clone() };
        for (text, why) in [
            (Some(theirs.signed(&SEED).unwrap()), "it is for dev.other.app"),
            (Some(update(30, b"gone", 4).signed(&SEED).unwrap()), "404"),
            (Some(update(30, b"gone", 4).signed(&[9; 32]).unwrap()), "this app's key"),
        ] {
            *latest.lock().unwrap() = text;
            assert!(look().unwrap_err().contains(why), "{why}");
        }
        *latest.lock().unwrap() = None;
        assert_eq!(look(), Ok(None));

        // The newest of any host: this one's, none, another's.
        assert_eq!(look_past(), Ok(false));
        let other = Update { host: "android-2".into(), number: 40, ..made.clone() };
        for (newest, install) in [(made.clone(), false), (other, true)] {
            *any.lock().unwrap() = Some(newest.signed(&SEED).unwrap());
            assert_eq!(look_past(), Ok(install));
        }
        assert_eq!(choose(), dir.join("updates/20").to_str().unwrap());
        assert_eq!(version(), "\"1.2.0\"");
        assert_eq!(failed("the test's"), "");
        assert_eq!(version(), "\"1.0\"");
        assert_eq!(state(), "\"waiting\"");

        configure(&dir, "nothing");
        assert_eq!(state(), "\"none\"");
    }

    use std::sync::Arc;

    /// An address: `latest` at the host's `latest.txt`, `any` at the phone's, `packed` by its hash, a 404 for the rest; what was asked.
    fn serve(
        latest: Arc<Mutex<Option<String>>>,
        any: Arc<Mutex<Option<String>>>,
        packed: Vec<u8>,
    ) -> (String, Arc<Mutex<Vec<String>>>) {
        use std::io::{BufRead, BufReader};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let asked = Arc::new(Mutex::new(Vec::new()));
        let noted = asked.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let mut reader = BufReader::new(stream);
                let mut first = String::new();
                reader.read_line(&mut first).unwrap();
                let mut line = String::new();
                while reader.read_line(&mut line).unwrap() > 2 {
                    line.clear();
                }
                let path = first.split(' ').nth(1).unwrap_or_default().to_string();
                let body = if path == "/updates/android-1/latest.txt" {
                    latest.lock().unwrap().clone().map(String::into_bytes)
                } else if path == "/updates/android/latest.txt" {
                    any.lock().unwrap().clone().map(String::into_bytes)
                } else {
                    (path == format!("/updates/files/{}", sha256(&packed))).then(|| packed.clone())
                };
                noted.lock().unwrap().push(path);
                let status = if body.is_some() { "200 OK" } else { "404 Not Found" };
                let body = body.unwrap_or_default();
                let head = format!(
                    "HTTP/1.1 {status}\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                    body.len()
                );
                let out = reader.get_mut();
                let _ = out.write_all(head.as_bytes()).and_then(|()| out.write_all(&body));
            }
        });
        (address, asked)
    }
}
