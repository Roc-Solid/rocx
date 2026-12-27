//! rocx-split, by hand: splits one module and writes the files, for trying the crate on a build.
//! rocx itself calls the library (`rocx_split::split`).

use rocx_split::{Options, Split, pages, split};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

const USAGE: &str = "\
rocx-split <module.wasm> --out <dir> [options]
rocx-split --wanted <app.a> --out <app.o>

Splits an app's module, linked alone with its relocations kept, into <dir>/app.wasm
(main), <dir>/chunk-<hash>.wasm and <dir>/pages.txt (line N: page N's chunks, then the <Lazy>
parts it may show with theirs).

  --wanted <app.a>     the app's object in an archive of roc build's, its undefined functions made
                       imports for the linker
  --whole              one file, whatever its pages
  --names              each file keeps its functions' names
  --smallest <bytes>   a chunk estimated to compress to less is merged (2048)
  --most <count>       the most chunks a page loads besides main, and a part (3)
  --report             also writes <dir>/chunks.json: each chunk's pages and parts by name, and
                       its size
";

struct Args {
    module: PathBuf,
    out: PathBuf,
    find: Option<pages::Finder>,
    options: Options,
    report: bool,
}

fn args() -> Result<Args, String> {
    let mut module = None;
    let mut out = None;
    let mut find: Option<pages::Finder> = Some(pages::listed);
    let mut options = Options::default();
    let mut report = false;
    let mut given = std::env::args().skip(1);
    while let Some(arg) = given.next() {
        let mut value = || given.next().ok_or(format!("{arg} needs a value"));
        match arg.as_str() {
            "--whole" => find = None,
            "--out" => out = Some(PathBuf::from(value()?)),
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
    match (module, out) {
        (Some(module), Some(out)) => Ok(Args { module, out, find, options, report }),
        _ => Err("a module and --out are needed".to_string()),
    }
}

/// `chunks.json`: what the spike's render check reads (each chunk's pages by name), with its
/// parts by name and its size.
fn chunks_json(split: &Split) -> String {
    let each = split.chunks.iter().map(|chunk| {
        let named = |units: &[usize], of: &[rocx_split::pages::Page]| -> String {
            let names: Vec<String> =
                units.iter().map(|unit| format!("{:?}", of[*unit].name)).collect();
            names.join(", ")
        };
        format!(
            " {{ \"chunk\": {:?}, \"pages\": [{}], \"parts\": [{}], \"raw\": {} }}",
            chunk.name,
            named(&chunk.pages, &split.pages),
            named(&chunk.parts, &split.parts),
            chunk.bytes.len()
        )
    });
    format!("[\n{}\n]\n", each.collect::<Vec<_>>().join(",\n"))
}

fn run(args: &Args) -> Result<(), String> {
    let read =
        |path: &Path| std::fs::read(path).map_err(|error| format!("{}: {error}", path.display()));
    let module = read(&args.module)?;
    let split = split(&module, args.find, &args.options).map_err(|error| error.to_string())?;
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
        "split · {} pages, {} parts, {} chunks, main {} KB",
        split.pages.len(),
        split.parts.len(),
        split.chunks.len(),
        kb(split.main.len())
    );
    let all: usize = split.chunks.iter().map(|chunk| chunk.bytes.len()).sum();
    println!("the module {} KB; the chunks together {} KB", kb(module.len()), kb(all));
    println!("{:?}", split.report);
    Ok(())
}

/// `--wanted`: the archive's object, for the linker.
fn wanted(archive: &str, out: &str) -> Result<(), String> {
    let archive = std::fs::read(archive).map_err(|error| format!("{archive}: {error}"))?;
    let made = rocx_split::app::object(&archive).and_then(rocx_split::wasm::wanted);
    std::fs::write(out, made.map_err(|error| error.to_string())?)
        .map_err(|error| format!("{out}: {error}"))
}

fn main() -> ExitCode {
    let given: Vec<String> = std::env::args().skip(1).collect();
    if let [option, archive, to, out] = &given[..]
        && option == "--wanted"
        && to == "--out"
    {
        return match wanted(archive, out) {
            Ok(()) => ExitCode::SUCCESS,
            Err(message) => {
                eprintln!("rocx-split: {message}");
                ExitCode::FAILURE
            }
        };
    }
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
