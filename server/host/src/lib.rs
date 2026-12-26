//! The server platform's host (`server/platform`): Roc compiled to native code, linked with this
//! library into one executable. It answers HTTP with tokio and hyper (`http`), keeps Roc's memory
//! and catches its crashes (`roc`), and gives Roc general effects (`hosted`): the app's database,
//! Postgres, or SQLite on SQLite's engine or Turso's (`db`), live topics and rooms (`live`), actors' mailboxes and timers (`actors`), named values (`memory`), TCP
//! and TLS (`tcp`, `tls`), HTTP requests to other servers on connections kept alive, through a proxy
//! when there is one (`client`, `proxy`), the settings it was started
//! with (`settings`), values by key in memory (`kv`, for `Kv`); and it renders a page of components
//! with the one engine (`render`, rocx-engine's server mode). Jobs, cron, migrations, actors' state and email are the platform's Roc.
//!
//! Starting: the address is taken (a port in use stops the server before anything starts); the
//! platform's start runs in Roc (the app's database opened, where its program and `--database-url`
//! say, and for Postgres a connection that listens to it; the app's plugins checked, its tables, the plugins' and the app's migrations applied, the plugins'
//! starts run: the jobs plugin's queues again the jobs a stop cut short); its background loops
//! start (the plugins': the job workers, the schedules), each a call of its own that pauses while
//! it waits; then it answers. Stopping (SIGTERM, or ^C): it stops listening, the
//! loops end (a worker finishes the job it is running), and it waits for what is running (up to ten
//! seconds) before it exits, its log flushed.
//!
//! Roc runs on threads of its own (`coroutine`, D-027), as many as the machine has cores
//! (`--roc-threads`, or `ROCX_ROC_THREADS`, says otherwise): each call into Roc (a request, a stream, an actor's turn, a
//! background loop) is a coroutine on one of them, which pauses whenever an effect waits, so any
//! number of calls can be waiting at once, and none holds a thread while it does.
//!
//! Every line it logs, and every line Roc does, is an event on the log (`logging`): a level, a
//! message and fields, written pretty or as JSON, as the app's `program` says, by a thread of its
//! own.
//!
//! What it sends is compressed for a client that takes it (`compression`, D-245): a release's
//! files by the copies `rocx build` wrote, a plugin's files once as it starts, and a page or a JSON
//! answer as it is sent.

// rustfmt leaves the glue as `just glue` writes it, which `just glue-check` compares.
#[rustfmt::skip]
#[path = "roc_platform_abi.rs"]
#[allow(clippy::all, clippy::undocumented_unsafe_blocks, unsafe_op_in_unsafe_fn)]
mod abi;
mod actors;
mod blobs;
mod channels;
mod client;
mod commands;
mod compression;
mod coroutine;
mod db;
mod dev;
mod disk;
mod dotenv;
mod files;
mod hosted;
mod http;
#[cfg(feature = "images")]
mod images;
mod kv;
mod live;
mod locked;
mod logging;
mod memory;
mod preempt;
mod proxy;
mod render;
mod roc;
mod settings;
mod tcp;
mod timers;
mod tls;
mod trace;
#[cfg(feature = "wasm")]
mod wasm;

use std::ffi::{CStr, c_char, c_int};
use std::time::Duration;

/// How long a stop waits for requests, streams and jobs still running.
const GRACE: Duration = Duration::from_secs(10);

/// `--describe-sql FILE` (D-058): no HTTP, no background loops. The platform's start, on a
/// scratch database (`db::check`), applies the program's migrations; then each statement in `FILE`
/// (a JSON array of SQL) is prepared and described, and the answers, in the same order, go to
/// stdout: `{ "engine": "sqlite", "statements": [{ "params": […], "columns": […] } or { "error": … }] }`.
/// The scratch database goes, whatever happened.
async fn described(
    config: http::Config,
    mut given: std::collections::HashMap<String, String>,
    file: &std::path::Path,
) -> Result<(), String> {
    let text = std::fs::read_to_string(file)
        .map_err(|error| format!("--describe-sql {}: {error}", file.display()))?;
    let statements: Vec<String> = serde_json::from_str(&text).map_err(|error| {
        format!("--describe-sql {}: a JSON array of SQL, each a string: {error}", file.display())
    })?;
    db::check::start(config.sql_database.clone());
    // The platform's start opens the app's kind of database whatever URL is about (a SQLite app's
    // check makes a file, and needs none): DATABASE_URL may be a Postgres one in a shell.
    given.insert("describe_sql".to_string(), "yes".to_string());
    given.insert(
        "public_url".to_string(),
        config.public_url.clone().unwrap_or_else(|| "http://127.0.0.1".to_string()),
    );
    // What the app's `init!` is given: the text of `--context-file`.
    given.insert("context".to_string(), config.context.clone());
    settings::set(given);
    let (_stop, stopping) = tokio::sync::watch::channel(false);
    hosted::set_stop(stopping);
    actors::start(None, config.actor_mailbox);
    // The platform's part of the start alone (`roc::init`: the migrations), not the app's `init!`:
    // a check of its SQL needs the tables, not its context.
    let started = coroutine::run(|| hosted::call(None, roc::init))
        .await
        .map_err(|_| "starting failed".to_string());
    let answer = match started {
        Ok(Ok(Ok(()))) => match db::flavor() {
            Some(flavor) => {
                let mut answers = Vec::with_capacity(statements.len());
                for sql in &statements {
                    answers.push(db::check::describe(sql).await);
                }
                Ok(serde_json::json!({ "engine": flavor.name(), "statements": answers }))
            }
            None if statements.is_empty() => Ok(serde_json::json!({ "engine": null, "statements": [] })),
            None => Err("the app has no database to check against: its program says `database: Postgres`, and the check has no server to make a scratch database on: give --database-url (DATABASE_URL), or name a database the check may migrate with --sql-database URL (ROCX_SQL_DATABASE)".to_string()),
        },
        Ok(Ok(Err(why))) => Err(why),
        Ok(Err(crash)) => Err(format!("starting crashed: {}", crash.0)),
        Err(why) => Err(why),
    };
    db::check::finish().await;
    let answer = answer?;
    println!("{answer}");
    Ok(())
}

/// The executable's entry: Roc links the app against this library, and the app has no `main` of
/// its own. Not under `cargo test`, whose harness has the `main`: the test executable keeps nothing
/// that calls into an app, so it links with none (`just test-engine` runs the host's tests).
#[cfg_attr(not(test), unsafe(no_mangle))]
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "the process's entry, given its arguments by the C runtime"
)]
pub extern "C" fn main(argc: c_int, argv: *const *const c_char) -> c_int {
    // Rust's own `main` would do this: a write to a client that has gone must be an error, not a
    // signal that ends the process.
    // SAFETY: C: SIGPIPE set to be ignored, before any other thread starts.
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
    // The engine's hosted functions call Roc through the server's own memory, guard and calls.
    rocx_engine::roc::set_hooks(&render::HOOKS);
    let args: Vec<String> = (1..argc.max(1) as usize)
        // SAFETY: the C runtime gives `main` `argc` NUL-terminated strings in `argv`, which live as
        // long as the process.
        .map(|index| unsafe { CStr::from_ptr(*argv.add(index)) }.to_string_lossy().into_owned())
        .collect();
    // `--env-file`'s file into the environment first, while this is the only thread, so the log's
    // settings (`TZ`, `ROCX_LOG`), the server's (`PORT`, `DATABASE_URL`) and the app's all see it
    // (D-088; only when named, D-098).
    // SAFETY: nothing has started a thread yet: the log's writer starts next, Roc's threads later.
    let loaded = unsafe { dotenv::load(dotenv::named(&args).as_deref()) };
    logging::start();
    let code = match loaded {
        dotenv::Loaded::Failed { file, why } => {
            logging::error(
                "rocx server: can't start",
                &[("error", format!("{}: {why}", dotenv::shown(&file)).into())],
            );
            2
        }
        dotenv::Loaded::Read { file, set, kept } => {
            dotenv::noted(&file, &set, &kept);
            served(args)
        }
        dotenv::Loaded::Nothing => served(args),
    };
    // What is still on the log's queue is written before the process exits.
    logging::flush();
    code
}

/// `--precompile IN OUT` (`Wasm`): the module at IN compiled by this server's wasmtime, as its
/// runner compiles, written to OUT (a `.cwasm`, which the runner maps rather than compiles).
#[cfg_attr(not(feature = "wasm"), allow(unused_variables))]
fn precompiled(input: Option<&String>, output: Option<&String>) -> c_int {
    let (Some(input), Some(output)) = (input, output) else {
        eprintln!("--precompile needs IN.wasm OUT.cwasm");
        return 2;
    };
    #[cfg(feature = "wasm")]
    let made = wasm::precompile(std::path::Path::new(input), std::path::Path::new(output));
    #[cfg(not(feature = "wasm"))]
    let made: Result<(), String> =
        Err(format!("{input}: this server's host was built without wasm (its `wasm` feature)"));
    match made {
        Ok(()) => 0,
        Err(why) => {
            eprintln!("rocx server: --precompile: {why}");
            1
        }
    }
}

/// The server, from its arguments to its stop: the process's exit code.
fn served(args: Vec<String>) -> c_int {
    // `--precompile IN OUT`: a module compiled for this server's wasm runner, and nothing served.
    if let Some(at) = args.iter().position(|arg| arg == "--precompile") {
        return precompiled(args.get(at + 1), args.get(at + 2));
    }
    let config = match http::Config::parse(args) {
        Ok(config) => config,
        // What it was asked for, for a person to read, as it is.
        Err(message) if message == http::USAGE => {
            eprintln!("{message}");
            return 2;
        }
        Err(message) => {
            logging::error("rocx server: can't start", &[("error", message.into())]);
            return 2;
        }
    };
    // Under --debug (as tests start a server), debug's lines too, unless ROCX_LOG names a level
    // (D-143).
    if config.debug {
        logging::debug_by_default();
    }
    // tokio's threads answer HTTP and drive every socket and timer. Roc runs on threads of its own
    // (`coroutine`), each call a coroutine with a stack as deep as Roc's own default (8 MiB: a page
    // is a deep tree to render), which pauses while it waits: a call that waits (an open stream's,
    // say) holds no thread.
    let runtime = match tokio::runtime::Builder::new_multi_thread().enable_all().build() {
        Ok(runtime) => runtime,
        Err(error) => {
            logging::error("rocx server: can't start", &[("error", error.to_string().into())]);
            return 1;
        }
    };
    hosted::set_runtime(runtime.handle().clone());
    if let Err(message) = coroutine::start(config.roc_threads, runtime.handle().clone()) {
        logging::error("rocx server: can't start", &[("error", message.into())]);
        return 1;
    }
    let code = match runtime.block_on(run(config)) {
        Ok(()) => 0,
        Err(message) => {
            logging::error("rocx server: can't start", &[("error", message.into())]);
            1
        }
    };
    // Whatever Roc still runs (past the grace) is left where it is: the process exits.
    coroutine::halt();
    code
}

async fn run(config: http::Config) -> Result<(), String> {
    let mut given = std::collections::HashMap::new();
    // The platform's start opens the database (`Host.db_open!`): at this URL, or the program's file.
    // A check (D-058) opens a scratch one instead (`db::check`), or the one named for it.
    let url = if config.describe_sql.is_some() {
        config.sql_database.as_ref().or(config.database_url.as_ref())
    } else {
        config.database_url.as_ref()
    };
    if let Some(url) = url {
        given.insert("database_url".to_string(), url.clone());
    }
    if config.dev {
        given.insert("dev".to_string(), "yes".to_string());
    }
    if config.debug {
        given.insert("debug".to_string(), "yes".to_string());
    }
    if config.test {
        given.insert("test".to_string(), "yes".to_string());
        logging::warn(
            "rocx server: --test: the app's tests answer at /__rocx/test; never deploy with it",
            &[],
        );
    }
    kv::set_limit(
        usize::try_from(config.kv_max_mb).unwrap_or(usize::MAX).saturating_mul(1024 * 1024),
    );
    if let Some(file) = config.describe_sql.clone() {
        return described(config, given, &file).await;
    }

    // The address first: a server that can't listen starts nothing (no loops to leave running into
    // a runtime that is shutting down).
    let listener = http::bind(&config).await?;
    // Where the app is: as it was given, or else where it listens, now that the port is known
    // (`--port 0`: the system's).
    let listening = listener.local_addr().map_err(|error| error.to_string())?;
    given.insert(
        "public_url".to_string(),
        config
            .public_url
            .clone()
            .unwrap_or_else(|| http::shown_url(listening, config.tls.is_some())),
    );
    // Where the server itself is reached from this machine: a test's requests go there (`Test`).
    given.insert("listening_url".to_string(), http::listening_url(listening));
    // What the app's `init!` is given: the text of `--context-file`.
    given.insert("context".to_string(), config.context.clone());
    settings::set(given);
    // enhanced:src's copies (D-125): their directory read, their workers and sweep started. A route's
    // photo is read as a signed-out visitor would: a GET of the server itself, no cookies.
    #[cfg(feature = "images")]
    {
        let base = http::listening_url(listening);
        let handle = tokio::runtime::Handle::current();
        let read: images::RouteReader = std::sync::Arc::new(move |path: &str| {
            let outbound = client::Outbound::new(
                "GET",
                &format!("{base}{path}"),
                "accept: image/webp,image/png,image/jpeg,image/*\n",
                Vec::new(),
            )?
            .through("direct")?;
            let fetched = handle
                .block_on(client::fetch(
                    outbound,
                    Some(Duration::from_secs(30)),
                    Some(images::MAX_SOURCE_BYTES as u64),
                    false,
                ))
                .map_err(|failure| match failure {
                    client::Failure::Http(why) => format!("{path}: {why}"),
                    client::Failure::TimedOut => format!("{path}: no answer in 30 s"),
                    client::Failure::TooLarge => {
                        format!("{path}: over {} MiB", images::MAX_SOURCE_BYTES / 1024 / 1024)
                    }
                })?;
            if fetched.status != 200 {
                return Err(format!("{path} answered {} to a signed-out GET", fetched.status));
            }
            Ok(fetched.body)
        });
        images::start(
            images::Config::new(
                config.images_dir.clone(),
                config.images_max_mb,
                config.statics.clone(),
                config.images_wait,
            ),
            read,
        );
    }
    let (stop, stopping) = tokio::sync::watch::channel(false);
    hosted::set_stop(stopping.clone());
    // Actors: their router, before the platform's start tells it the app's kinds. Kept in the
    // database, an actor idle for long enough is let go; without one, its task is all it has.
    let idle = (config.actor_idle_ms > 0).then(|| Duration::from_millis(config.actor_idle_ms));
    actors::start(idle, config.actor_mailbox);
    // The start, in Roc, three calls one after another: the platform's (a migration that fails
    // stops the server here), the app's context (its `init!`), and the rest, given it (the actors'
    // timers, the plugins' starts: a bad schedule stops it here).
    for step in [roc::init, roc::make_context, roc::started] {
        let started = coroutine::run(move || hosted::call(None, step))
            .await
            .map_err(|_| "starting failed".to_string())?;
        match started {
            Ok(Ok(())) => {}
            Ok(Err(why)) => return Err(why),
            Err(crash) => return Err(format!("starting crashed: {}", crash.0)),
        }
    }
    let count = coroutine::run(|| hosted::call(None, roc::background_count))
        .await
        .map_err(|_| "starting failed".to_string())?
        .map_err(|crash| format!("starting crashed: {}", crash.0))?;
    let loops: Vec<_> = (0..count).map(|index| coroutine::run(move || background(index))).collect();
    // The intervals and stop hooks the start set (D-151): the intervals run from now.
    timers::begin();

    let stop = std::sync::Arc::new(stop);
    let signalled = stop.clone();
    // SIGTERM and ^C (SIGINT) are handled from here on, before the server says it listens. Made in
    // the task below, a handler came only once the task first ran, so a stop asked for as soon as
    // the server said it listens (a deploy's, a test's: 1 in 200 on a Linux machine like CI's) met
    // the signal's default, which ended the process there and then, its log unflushed and its
    // loops, intervals and stop hooks never told.
    use tokio::signal::unix::{SignalKind, signal};
    let mut terminate =
        signal(SignalKind::terminate()).map_err(|error| format!("a SIGTERM handler: {error}"))?;
    let mut interrupt =
        signal(SignalKind::interrupt()).map_err(|error| format!("a SIGINT handler: {error}"))?;
    tokio::spawn(async move {
        tokio::select! {
            _ = interrupt.recv() => {}
            _ = terminate.recv() => {}
        }
        logging::info("rocx server: stopping", &[]);
        let _ = signalled.send(true);
    });

    let served =
        http::serve(listener, config, stopping, GRACE).await.map_err(|error| error.to_string());
    // Stopped, or failed: the loops are told, and end (a worker finishes its job first), or the
    // grace runs out; a job cut short runs again at the next start.
    let _ = stop.send(true);
    // The loops end, and the intervals' last runs, then the stop hooks run (D-151), all within the
    // grace.
    let finished =
        futures_util::future::join(futures_util::future::join_all(loops), timers::finish());
    if tokio::time::timeout(GRACE, finished).await.is_err() {
        logging::warn(
            "rocx server: stopped with jobs still running: they run again at the next start",
            &[],
        );
    }
    served
}

/// Runs background loop `index` until it ends; one that crashes starts again a second later,
/// unless the server is stopping.
fn background(index: u64) {
    loop {
        match hosted::call_background(index) {
            Ok(()) => return,
            Err(crash) => {
                logging::error(
                    "rocx server: a background loop crashed, and starts again in a second",
                    &[("error", crash.0.into())],
                );
                if hosted::pause(Duration::from_secs(1)) {
                    return;
                }
            }
        }
    }
}
