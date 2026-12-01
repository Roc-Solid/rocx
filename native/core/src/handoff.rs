//! Signing in through a browser tab (D-144): RFC 8252's pattern, for what a phone's own views can't
//! do. A provider (Google) refuses to sign anyone in inside an app's views, and the system's browser
//! shares no cookies with the app, so a navigation of the app's whose redirects leave its site (a
//! provider's sign-in at `/auth/google`, an account connected at `/accounts/<platform>`) is done in
//! a browser tab (Android's Custom Tab) that comes back to the app with a ticket:
//!
//! 1. The app keeps a PKCE verifier (32 random bytes, in its files too, for a process the system
//!    ends while the tab is open) and asks its server for a transfer ticket
//!    (`POST <handoff>/transfer`, with its session cookie: a ticket that signs the tab in as the same
//!    user, or `""` signed out). A server without the handoff (404, 405) or that refuses it (an admin
//!    acting as someone) gets the old way: the place it left for, opened in the system's browser.
//! 2. The tab opens at `<handoff>/start?challenge=<S256 of the verifier>&back=<the app's URI>&then=
//!    <the path that left the site>&ticket=<transfer>`: the server keeps the challenge and the app's
//!    URI in a cookie of the tab's, signs it in by the ticket, and sends it on to `then`, which leaves
//!    for the provider as before. The flow runs there, as in any browser.
//! 3. Once it comes back to one of the app's pages, the server sends the tab to the app's URI
//!    (`<package>:/auth/app/back?ticket=…`, the activity's intent filter), with a ticket for whoever
//!    the tab signed in as; the tab's session is ended.
//! 4. The app posts `<handoff>/exchange` (`ticket`, `verifier`) as a navigation: the server checks
//!    the verifier against the ticket's challenge, starts the app's session (its cookie in the jar),
//!    and redirects to the page the tab came back to, which the app goes to.
//!
//! The handoff's path (`/auth/app`, packages/auth's) and the app's URI are the shell's to say
//! (`ask("handoff", …)`, from the manifest); without them, a navigation that leaves the site opens
//! in the system's browser, as before.
//!
//! **Google's own account sheet (D-150).** On a phone that has it (Android 14 and later with Google
//! Play services: Credential Manager; the shell says so with `ask("google", "<the app's Google
//! sign-in path>")`), the app's "Sign in with Google" (a navigation of `/auth/google?then=…` that
//! leaves for Google) needs no tab: the host asks the server for the client id and a nonce
//! (`POST <handoff>/nonce`, `provider=google`; its cookie in the jar), the shell shows Google's
//! sheet (`Platform::google`), and the ID token it gives is posted as a navigation
//! (`<handoff>/id-token`: `provider`, `credential`, `then`), whose redirect, with the session cookie,
//! is the page the app goes to. The person closing the sheet leaves the app where it was; a server
//! without the step (404), a phone with no Google account on it, or any other failure: the tab, as
//! above.

use crate::url::{Url, decode};
use crate::{Level, engine, json, log, nav};
use std::cell::RefCell;
use std::path::PathBuf;

/// How long a verifier is kept for a tab: ten minutes, as long as the server's handoff cookie.
const KEPT_MS: u64 = 600_000;

#[derive(Default)]
struct State {
    /// The server's handoff path (`/auth/app`) and the URI the tab sends the app back to.
    path: String,
    back: String,
    /// Where the verifier is kept between the tab's opening and its return (the app's files).
    file: Option<PathBuf>,
    /// The verifier of the tab on its way.
    verifier: Option<String>,
    /// The handoff waiting for its transfer ticket: the request's id, the path that left the site,
    /// and where it left for (what the system's browser opens if there is no handoff).
    asked: Option<(u64, String, String)>,
    /// A return that came before the app's first page was in (the app started by it).
    early: Option<String>,
    /// The path of the app's sign-in with Google (`/auth/google`) when the phone has Google's own
    /// account sheet (D-150); "" without.
    google: String,
    /// A sign-in at Google's sheet on its way: the nonce's request while it is asked for, and the
    /// navigation it stands in for (the path that left, where it left for), for the tab if the
    /// sheet can't do it.
    sheet: Option<Sheet>,
}

/// A sign-in at Google's own account sheet (D-150), on its way.
struct Sheet {
    asked: Option<u64>,
    from: Url,
    elsewhere: Url,
}

thread_local! {
    static STATE: RefCell<State> = RefCell::new(State::default());
}

/// The shell's settings (`ask("handoff", "<path>\n<the app's URI>")`), before the app starts: the
/// server's handoff path and the URI the tab sends the app back to. An empty path turns it off.
pub fn configure(arg: &str) {
    let (path, back) = arg.split_once('\n').unwrap_or((arg, ""));
    let path = path.trim().trim_end_matches('/');
    STATE.with(|state| {
        let mut state = state.borrow_mut();
        state.path = if path.is_empty() || back.trim().is_empty() {
            String::new()
        } else {
            path.to_string()
        };
        state.back = back.trim().to_string();
    });
}

/// Where the verifier is kept (the app's files dir), before the app starts.
pub fn keep_in(dir: &str) {
    STATE.with(|state| state.borrow_mut().file = Some(PathBuf::from(dir).join("rocx-handoff.txt")));
}

/// Whether the app hands navigations that leave its site to a tab.
pub fn on() -> bool {
    STATE.with(|state| !state.borrow().path.is_empty())
}

/// The shell's (`ask("google", "<path>")`, D-150), before the app starts: the path of the app's
/// sign-in with Google, when the phone has Google's own account sheet; "" turns it off.
pub fn configure_google(path: &str) {
    let path = path.trim().trim_end_matches('/').to_string();
    STATE.with(|state| state.borrow_mut().google = path);
}

/// A navigation to `from` (one of the app's paths) whose redirects left the site for `elsewhere`:
/// handed to Google's own account sheet when it is the app's sign-in with Google and the phone has
/// the sheet (D-150: the nonce asked for first), else to a tab (its transfer ticket asked for
/// first). False when the app has no handoff: the caller opens `elsewhere` in the system's browser.
pub fn begin(from: &Url, elsewhere: &Url) -> bool {
    let Some(path) =
        STATE.with(|state| Some(state.borrow().path.clone()).filter(|path| !path.is_empty()))
    else {
        return false;
    };
    let google = STATE.with(|state| state.borrow().google.clone());
    if !google.is_empty() && from.path == google {
        let provider = google.rsplit('/').next().unwrap_or("google").to_string();
        let headers = vec![
            ("accept".into(), "application/json".into()),
            ("content-type".into(), "application/x-www-form-urlencoded".into()),
        ];
        let id = engine::with(|engine| {
            engine.ask(
                engine::Asked::Platform,
                "POST",
                format!("{}{path}/nonce", from.origin),
                headers,
                format!("provider={}", encode(&provider)),
            )
        });
        STATE.with(|state| {
            state.borrow_mut().sheet =
                Some(Sheet { asked: Some(id), from: from.clone(), elsewhere: elsewhere.clone() })
        });
        log(
            Level::Info,
            &format!("rocx: {} signs in with Google's own account sheet (D-150)", from.path),
        );
        return true;
    }
    in_tab(from, elsewhere, &path)
}

/// `begin`'s tab (D-144): the transfer ticket asked for, the tab opened once it is in.
fn in_tab(from: &Url, elsewhere: &Url, path: &str) -> bool {
    let verifier = base64url(&random_bytes());
    keep_verifier(&verifier);
    let id = engine::with(|engine| {
        engine.ask(
            engine::Asked::Platform,
            "POST",
            format!("{}{path}/transfer", from.origin),
            vec![("accept".into(), "application/json".into())],
            String::new(),
        )
    });
    STATE.with(|state| state.borrow_mut().asked = Some((id, from.target(), elsewhere.href())));
    log(
        Level::Info,
        &format!("rocx: {} leaves the site: signing in through a browser tab (D-144)", from.path),
    );
    true
}

/// One of the handoff's requests answered (`Asked::Platform`, `Platform::answered`): the nonce
/// Google's sheet waits for (D-150), or the transfer ticket a tab waits for (D-144).
pub fn answered(id: u64, result: Result<crate::http::Answered, String>) {
    let nonce = STATE
        .with(|state| state.borrow().sheet.as_ref().is_some_and(|sheet| sheet.asked == Some(id)));
    if nonce { nonced(id, result) } else { transferred(id, result) }
}

/// The transfer ticket's answer (`POST <handoff>/transfer`): the tab opened at the handoff's start,
/// or, without a handoff on the server, where the navigation left for, in the system's browser.
pub fn transferred(id: u64, result: Result<crate::http::Answered, String>) {
    let asked = STATE.with(|state| {
        let mut state = state.borrow_mut();
        match &state.asked {
            Some((asked, _, _)) if *asked == id => state.asked.take(),
            _ => None,
        }
    });
    let Some((_, then, elsewhere)) = asked else { return };
    let ticket = match &result {
        Ok(answer) if answer.status == 200 => json::parse(&answer.body).and_then(|value| {
            value.get("ticket").and_then(|ticket| ticket.as_str().map(str::to_string))
        }),
        _ => None,
    };
    let Some(ticket) = ticket else {
        let why = match &result {
            Ok(answer) => format!("{} answered {}", answer.url, answer.status),
            Err(why) => why.clone(),
        };
        log(
            Level::Warn,
            &format!("rocx: no browser tab to sign in through ({why}): opening it elsewhere"),
        );
        forget_verifier();
        crate::open(&elsewhere);
        return;
    };
    let Some(verifier) = verifier() else {
        crate::open(&elsewhere);
        return;
    };
    let (path, back) = STATE.with(|state| {
        let state = state.borrow();
        (state.path.clone(), state.back.clone())
    });
    let origin = engine::with(|engine| {
        Url::parse(&engine.origin).map(|url| url.origin).unwrap_or_else(|| engine.origin.clone())
    });
    let mut query = vec![("challenge", challenge(&verifier)), ("back", back), ("then", then)];
    if !ticket.is_empty() {
        query.push(("ticket", ticket));
    }
    let query: Vec<String> =
        query.into_iter().map(|(name, value)| format!("{name}={}", encode(&value))).collect();
    let start = format!("{origin}{path}/start?{}", query.join("&"));
    if !crate::tab(&start) {
        forget_verifier();
        crate::open(&elsewhere);
    }
}

/// The nonce's answer (D-150: `POST <handoff>/nonce`): Google's sheet shown with the client id and
/// the nonce (`Platform::google`); a server without the step (404), or a sheet that can't be shown:
/// the tab.
pub fn nonced(id: u64, result: Result<crate::http::Answered, String>) {
    let waiting = STATE.with(|state| {
        let mut state = state.borrow_mut();
        match &mut state.sheet {
            Some(sheet) if sheet.asked == Some(id) => {
                sheet.asked = None;
                Some((sheet.from.clone(), sheet.elsewhere.clone()))
            }
            _ => None,
        }
    });
    let Some((from, elsewhere)) = waiting else { return };
    let asked = match &result {
        Ok(answer) if answer.status == 200 => json::parse(&answer.body).and_then(|value| {
            let client = value.get("client_id")?.as_str()?.to_string();
            let nonce = value.get("nonce")?.as_str()?.to_string();
            Some((client, nonce))
        }),
        _ => None,
    };
    match asked {
        Some((client, nonce))
            if !client.is_empty() && !nonce.is_empty() && crate::google(&client, &nonce) => {}
        _ => {
            let why = match &result {
                Ok(answer) if answer.status == 200 => "the sheet couldn't be shown".to_string(),
                Ok(answer) => format!("{} answered {}", answer.url, answer.status),
                Err(why) => why.clone(),
            };
            log(
                Level::Warn,
                &format!("rocx: no Google sheet to sign in with ({why}): a browser tab instead"),
            );
            fall_back(&from, &elsewhere);
        }
    }
}

/// What Google's sheet came to (D-150), from the shell: `token` (its ID token, posted to the server
/// as a navigation, which goes where the server sends it), `cancel` (the person closed it: the app
/// stays where it was), or `failed` (no Google account on the phone, Google refusing the app: the
/// tab, D-144). Whether a sign-in was waiting for it.
pub fn signed(outcome: &str, value: &str) -> bool {
    let Some(sheet) = STATE.with(|state| state.borrow_mut().sheet.take()) else { return false };
    match outcome {
        "token" if !value.is_empty() => {
            let path = STATE.with(|state| state.borrow().path.clone());
            let provider = STATE.with(|state| {
                state.borrow().google.rsplit('/').next().unwrap_or("google").to_string()
            });
            let then = field(sheet.from.query.as_deref().unwrap_or(""), "then");
            log(Level::Info, "rocx: Google's sheet gave an ID token: posted to the server (D-150)");
            let body = format!(
                "provider={}&credential={}&then={}",
                encode(&provider),
                encode(value),
                encode(&then)
            );
            nav::returned(
                &format!("{path}/id-token"),
                nav::Form {
                    method: "POST".into(),
                    body,
                    content_type: "application/x-www-form-urlencoded".into(),
                },
            );
        }
        "cancel" => log(Level::Info, "rocx: Google's sheet was closed: the app stays where it was"),
        _ => {
            log(
                Level::Warn,
                &format!("rocx: Google's sheet didn't sign in ({value}): a browser tab instead"),
            );
            fall_back(&sheet.from, &sheet.elsewhere);
        }
    }
    true
}

/// The tab, for a sign-in Google's sheet couldn't do; the system's browser without one.
fn fall_back(from: &Url, elsewhere: &Url) {
    STATE.with(|state| state.borrow_mut().sheet = None);
    let path = STATE.with(|state| state.borrow().path.clone());
    if path.is_empty() || !in_tab(from, elsewhere, &path) {
        crate::open(&elsewhere.href());
    }
}

/// The app opened at its URI (`back?ticket=…`: the tab sent it back): the ticket traded for a
/// session, with the verifier the tab was opened with, by a navigation that posts it
/// (`<handoff>/exchange`) and goes where the server sends it. Before the app's first page is in, it
/// waits for it. Whether `uri` was the app's.
pub fn returned(uri: &str) -> bool {
    let (path, back) = STATE.with(|state| {
        let state = state.borrow();
        (state.path.clone(), state.back.clone())
    });
    let Some(query) = uri
        .strip_prefix(back.as_str())
        .filter(|_| !path.is_empty() && !back.is_empty())
        .and_then(|rest| rest.strip_prefix('?'))
    else {
        return false;
    };
    let ticket = field(query, "ticket");
    if !engine::started() || !engine::with(|engine| engine.nav.started) {
        STATE.with(|state| state.borrow_mut().early = Some(uri.to_string()));
        return true;
    }
    let Some(verifier) = verifier() else {
        // Not a tab of this app's (or one from long ago): no verifier to trade a ticket with.
        log(Level::Warn, "rocx: the app was opened with a ticket it didn't ask for: ignored");
        return true;
    };
    forget_verifier();
    log(Level::Info, "rocx: back from the browser tab: its ticket traded (D-144)");
    let body = format!("ticket={}&verifier={}", encode(&ticket), encode(&verifier));
    nav::returned(
        &format!("{path}/exchange"),
        nav::Form {
            method: "POST".into(),
            body,
            content_type: "application/x-www-form-urlencoded".into(),
        },
    );
    true
}

/// Once the app's first page is in: a return that came before it.
pub fn after_start() {
    if let Some(uri) = STATE.with(|state| state.borrow_mut().early.take()) {
        returned(&uri);
    }
}

// ---- The verifier ----

fn keep_verifier(verifier: &str) {
    STATE.with(|state| {
        let mut state = state.borrow_mut();
        state.verifier = Some(verifier.to_string());
        if let Some(file) = &state.file {
            let _ = std::fs::write(file, format!("{verifier}\n{}\n", now_ms()));
        }
    });
}

/// The verifier of the tab on its way: kept in memory, or in the app's files (the system ended the
/// process while the tab was open), for ten minutes.
fn verifier() -> Option<String> {
    STATE.with(|state| {
        let state = state.borrow();
        if let Some(verifier) = &state.verifier {
            return Some(verifier.clone());
        }
        let text = std::fs::read_to_string(state.file.as_ref()?).ok()?;
        let mut lines = text.lines();
        let verifier = lines.next()?.trim().to_string();
        let made: u64 = lines.next()?.trim().parse().ok()?;
        (now_ms().saturating_sub(made) < KEPT_MS && !verifier.is_empty()).then_some(verifier)
    })
}

fn forget_verifier() {
    STATE.with(|state| {
        let mut state = state.borrow_mut();
        state.verifier = None;
        if let Some(file) = &state.file {
            let _ = std::fs::remove_file(file);
        }
    });
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

/// 32 bytes from the system's random source.
fn random_bytes() -> [u8; 32] {
    use std::io::Read;
    let mut bytes = [0u8; 32];
    if std::fs::File::open("/dev/urandom").and_then(|mut file| file.read_exact(&mut bytes)).is_err()
    {
        // Never on Android or the Mac; a verifier nobody can guess all the same.
        let seed = format!("{:?}{}", std::thread::current().id(), now_ms());
        bytes = sha256(seed.as_bytes());
    }
    bytes
}

// ---- PKCE (RFC 7636): S256 ----

/// PKCE's S256 challenge of `verifier`: base64url of its SHA-256.
pub fn challenge(verifier: &str) -> String {
    base64url(&sha256(verifier.as_bytes()))
}

/// Base64url without padding (RFC 4648 §5).
pub fn base64url(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = (chunk[0] as u32) << 16
            | (*chunk.get(1).unwrap_or(&0) as u32) << 8
            | *chunk.get(2).unwrap_or(&0) as u32;
        for at in 0..=chunk.len() {
            out.push(ALPHABET[(n >> (18 - 6 * at)) as usize & 63] as char);
        }
    }
    out
}

/// SHA-256 (FIPS 180-4).
pub fn sha256(data: &[u8]) -> [u8; 32] {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
        0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
        0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
        0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
        0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
        0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
        0xc67178f2,
    ];
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];
    let mut message = data.to_vec();
    message.push(0x80);
    while message.len() % 64 != 56 {
        message.push(0);
    }
    message.extend_from_slice(&((data.len() as u64) * 8).to_be_bytes());
    for block in message.chunks(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([
                block[4 * i],
                block[4 * i + 1],
                block[4 * i + 2],
                block[4 * i + 3],
            ]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let choice = (e & f) ^ (!e & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(choice).wrapping_add(K[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let majority = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(majority);
            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(t1);
            d = c;
            c = b;
            b = a;
            a = t1.wrapping_add(t2);
        }
        for (each, add) in h.iter_mut().zip([a, b, c, d, e, f, g, hh]) {
            *each = each.wrapping_add(add);
        }
    }
    let mut out = [0u8; 32];
    for (i, word) in h.iter().enumerate() {
        out[4 * i..4 * i + 4].copy_from_slice(&word.to_be_bytes());
    }
    out
}

/// A query's value (`application/x-www-form-urlencoded`), decoded; "" when it isn't there.
fn field(query: &str, name: &str) -> String {
    query
        .split('&')
        .find_map(|pair| pair.strip_prefix(name).and_then(|rest| rest.strip_prefix('=')))
        .map(|value| decode(value, true))
        .unwrap_or_default()
}

fn encode(text: &str) -> String {
    let mut out = String::new();
    for byte in text.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(byte as char)
            }
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    #[test]
    fn sha256_as_fips_180_says() {
        assert_eq!(
            hex(&sha256(b"")),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            hex(&sha256(b"abc")),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(
            hex(&sha256(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        );
        // Two blocks' padding, and a message a block long.
        assert_eq!(
            hex(&sha256(&[b'a'; 64])),
            "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb"
        );
        assert_eq!(
            hex(&sha256(&[b'a'; 1000])),
            "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3"
        );
    }

    #[test]
    fn s256_as_rfc_7636_says() {
        assert_eq!(
            challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
        assert_eq!(base64url(&[0xff, 0xee]), "_-4");
        assert_eq!(base64url(b"f"), "Zg");
        assert_eq!(base64url(b"fo"), "Zm8");
        assert_eq!(base64url(b"foo"), "Zm9v");
        assert_eq!(base64url(&[0u8; 32]).len(), 43);
    }

    #[test]
    fn a_return_uri_is_the_apps_own() {
        configure("/auth/app/\ndev.acme.app:/auth/app/back");
        assert!(on());
        assert_eq!(STATE.with(|state| state.borrow().path.clone()), "/auth/app");
        // Not the app's URI.
        assert!(!returned("evil.app:/auth/app/back?ticket=x"));
        assert!(!returned("dev.acme.app:/auth/app/backdoor?ticket=x"));
        assert_eq!(field("a=1&ticket=t%2Bx+y&b", "ticket"), "t+x y");
        assert_eq!(field("tickets=1", "ticket"), "");
        configure("\ndev.acme.app:/back");
        assert!(!on(), "no path: no handoff");
    }

    #[test]
    fn googles_sheet_is_the_shells_to_turn_on_and_answers_only_a_sign_in_waiting_for_it() {
        configure_google("/auth/google/");
        assert_eq!(STATE.with(|state| state.borrow().google.clone()), "/auth/google");
        // Nothing waits for a sheet: its outcome, whatever it is, changes nothing.
        assert!(!signed("token", "header.claims.signature"));
        assert!(!signed("cancel", ""));
        assert!(!signed("failed", "no account"));
        // A nonce's answer for no sign-in on its way is dropped.
        nonced(7, Err("offline".into()));
        assert!(STATE.with(|state| state.borrow().sheet.is_none()));
        configure_google("");
        assert_eq!(STATE.with(|state| state.borrow().google.clone()), "");
    }

    #[test]
    fn a_verifier_outlives_the_process_for_ten_minutes() {
        let dir = std::env::temp_dir().join(format!("rocx-handoff-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        keep_in(dir.to_str().unwrap());
        keep_verifier("kept-verifier");
        // A new process: nothing in memory.
        STATE.with(|state| state.borrow_mut().verifier = None);
        assert_eq!(verifier().as_deref(), Some("kept-verifier"));
        std::fs::write(dir.join("rocx-handoff.txt"), format!("old\n{}\n", now_ms() - KEPT_MS - 1))
            .unwrap();
        assert_eq!(verifier(), None, "one from long ago isn't");
        keep_verifier("v");
        forget_verifier();
        assert_eq!(verifier(), None);
        assert!(!dir.join("rocx-handoff.txt").exists());
        let _ = std::fs::remove_dir_all(dir);
    }
}
