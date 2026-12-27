import Host

## An app's wasm (D-279), its Roc alone, over the memory, table and stack of what runs it: made of what
## `roc build` and the linker write, and cut by page (D-226) and by `<Lazy>` part (D-254), by the splitter
## (`split/`, a crate of rocx's own) in the host.
Wasm := [].{

	## What an app's wasm came to: how many pages and `<Lazy>` parts it has, how many chunks they load
	## between them, and the bytes of `app.wasm` and of the chunks together.
	Made : { pages : U64, parts : U64, chunks : U64, main : U64, moved : U64 }

	## The app's object, from the archive `roc build` wrote at `archive`, put at `object` ready to be
	## linked alone: the platform's hosted functions, which Roc's compiler wants weakly, are imports.
	object! : { archive : Str, object : Str } => Try({}, [Failed(Str)])
	object! = |asked| Host.wasm_object!(asked.archive, asked.object).map_err(|why| Failed("the app's object: ${why}"))

	## The app's files, into `out`, of its module at `linked` (its relocations kept, wasm-ld's
	## `--emit-relocs`): `app.wasm`; and where `paged` (its program is the paged root's), the code only
	## some pages reach in chunks, `chunk-<16 hex digits>.wasm` (named by their bytes), with the manifest
	## `pages.txt`, line N of which is page N's chunks, then the parts it may show with theirs
	## (`chunk-a | 3fa2b91c:chunk-b`). With nothing to move there are no chunks and no manifest. Another
	## build's there go. `Failed` when its pages weren't found or the plan failed its proof, a bug in
	## rocx: nothing is written then.
	app! : { linked : Str, out : Str, paged : Bool } => Try(Made, [Failed(Str)])
	app! = |asked|
		match Host.wasm_app!(asked.linked, asked.out, asked.paged) {
			Ok(said) => {
				number = |name| {
					word = said.split_on(" ").keep_if(|each| each.starts_with("${name}=")).first() ?? ""
					U64.from_str(word.drop_prefix("${name}=")) ?? 0
				}
				Ok({ pages: number("pages"), parts: number("parts"), chunks: number("chunks"), main: number("main"), moved: number("moved") })
			}
			Err(why) => Err(Failed("the app's wasm: ${why}"))
		}

	## What an app runs over in a browser, linked at `linked`, put into `out` under its bytes' name, which
	## is the answer (`engine-<16 hex digits>`), once it is seen to leave the app its room. Another
	## build's there goes.
	engine! : { linked : Str, out : Str } => Try(Str, [Failed(Str)])
	engine! = |asked| Host.wasm_engine!(asked.linked, asked.out).map_err(|why| Failed("the engine's wasm: ${why}"))

	## Where an app's wasm is in the memory and the table it is given, and what it says of itself, as
	## text: with another, an app and what runs it don't fit.
	layout! : () => Str
	layout! = || Host.wasm_layout!()
}
