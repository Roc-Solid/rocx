//! rocx-split, by hand: splits one module and writes the files, for trying the crate on a build.
//! rocx itself calls the library (`rocx_split::split`).

use rocx_split::{Options, Split, pages, split};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

const USAGE: &str = "\
rocx-split <module.wasm> --host <host.wasm> --out <dir> [options]

Splits a linked wasm module, its relocations kept (wasm-ld --emit-relocs), into <dir>/app.wasm
(main), <dir>/chunk-<hash>.wasm and <dir>/pages.txt (line N: page N's chunks).

  --host <host.wasm>   the host's object: its functions stay in main
  --pages listed       the pages are found by the generated root's list (the default)
  --pages marked       the pages are found by `rocx-chunk:<page>` strings (the spike's builds)
  --names              each file keeps its functions' names
  --smallest <bytes>   a chunk estimated to compress to less is merged (2048)
  --most <count>       the most chunks a page loads besides main (3)
  --report             also writes <dir>/chunks.json: each chunk's pages by name, and its size
";

struct Args {
    module: PathBuf,
    host: PathBuf,
    out: PathBuf,
    find: pages::Finder,
    options: Options,
    report: bool,
}

fn args() -> Result<Args, String> {
    let mut module = None;
    let mut host = None;
    let mut out = None;
    let mut find: pages::Finder = pages::listed;
    let mut options = Options::default();
    let mut report = false;
    let mut given = std::env::args().skip(1);
    while let Some(arg) = given.next() {
        let mut value = || given.next().ok_or(format!("{arg} needs a value"));
        match arg.as_str() {
            "--host" => host = Some(PathBuf::from(value()?)),
            "--out" => out = Some(PathBuf::from(value()?)),
            "--pages" => {
                find = match value()?.as_str() {
                    "listed" => pages::listed,
                    "marked" => pages::marked,
                    other => return Err(format!("--pages is listed or marked, not {other}")),
                }
            }
            "--names" => options.names = true,
            "--smallest" => {
                options.rules.smallest =
                    value()?.parse().map_err(|_| "--smallest takes a number")?
            }
            "--most" => {
                options.rules.most = value()?.parse().map_err(|_| "--most takes a number")?
            }
            "--report" => report = true,
            "--help" | "-h" => return Err(String::new()),
            _ if arg.starts_with("--") => return Err(format!("no option {arg}")),
            _ => module = Some(PathBuf::from(arg)),
        }
    }
    match (module, host, out) {
        (Some(module), Some(host), Some(out)) => {
            Ok(Args { module, host, out, find, options, report })
        }
        _ => Err("a module, --host and --out are needed".to_string()),
    }
}

/// `chunks.json`: what the spike's render check reads (each chunk's pages by name), with sizes.
fn chunks_json(split: &Split) -> String {
    let each = split.chunks.iter().map(|chunk| {
        let names: Vec<String> =
            chunk.pages.iter().map(|page| format!("{:?}", split.pages[*page].name)).collect();
        format!(
            " {{ \"chunk\": {:?}, \"pages\": [{}], \"raw\": {} }}",
            chunk.name,
            names.join(", "),
            chunk.bytes.len()
        )
    });
    format!("[\n{}\n]\n", each.collect::<Vec<_>>().join(",\n"))
}

fn run(args: &Args) -> Result<(), String> {
    let read =
        |path: &Path| std::fs::read(path).map_err(|error| format!("{}: {error}", path.display()));
    let (module, host) = (read(&args.module)?, read(&args.host)?);
    let split =
        split(&module, &host, args.find, &args.options).map_err(|error| error.to_string())?;
    let write = |name: &str, bytes: &[u8]| {
        std::fs::write(args.out.join(name), bytes).map_err(|error| format!("{name}: {error}"))
    };
    std::fs::create_dir_all(&args.out)
        .map_err(|error| format!("{}: {error}", args.out.display()))?;
    for (name, bytes) in split.files() {
        write(&name, &bytes)?;
    }
    if args.report {
        write("chunks.json", chunks_json(&split).as_bytes())?;
    }
    let kb = |bytes: usize| bytes.div_ceil(1024);
    println!(
        "split · {} pages, {} chunks, main {} KB",
        split.pages.len(),
        split.chunks.len(),
        kb(split.main.len())
    );
    let all: usize = split.chunks.iter().map(|chunk| chunk.bytes.len()).sum();
    println!("the module {} KB; the chunks together {} KB", kb(module.len()), kb(all));
    println!("{:?}", split.report);
    Ok(())
}

fn main() -> ExitCode {
    let args = match args() {
        Ok(args) => args,
        Err(message) => {
            eprint!(
                "{}{USAGE}",
                if message.is_empty() {
                    String::new()
                } else {
                    format!("rocx-split: {message}\n\n")
                }
            );
            return ExitCode::from(2);
        }
    };
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("rocx-split: {message}");
            ExitCode::FAILURE
        }
    }
}
