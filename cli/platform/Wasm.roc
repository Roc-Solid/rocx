import Host

## An app's browser wasm, cut by page (D-226) and by `<Lazy>` part (D-254): the splitter
## (`split/`, a crate of rocx's own) in the host.
Wasm := [].{

	## What a split made: how many pages and `<Lazy>` parts the module has, how many chunks they
	## load between them, and the bytes of main and of the chunks together.
	Made : { pages : U64, parts : U64, chunks : U64, main : U64, moved : U64 }

	## Cuts the linked module at `linked`, its relocations kept (wasm-ld's `--emit-relocs`), into
	## `out`: main as `app.wasm`, each chunk as `chunk-<16 hex digits>.wasm` (named by its bytes),
	## and the manifest `pages.txt`, line N of which is page N's chunks, then the parts it may show
	## with theirs (`chunk-a | 3fa2b91c:chunk-b`); another build's chunks
	## there go. `host` is the host's object the module was linked with: its functions stay in
	## main. With nothing to move (`chunks` 0) nothing is written. `CantSplit` says why a module
	## wasn't split (it has no relocations, its pages weren't found, or the plan failed its proof,
	## which is a bug in rocx): nothing is written then either.
	split! : { linked : Str, host : Str, out : Str } => Try(Made, [CantSplit(Str)])
	split! = |asked|
		match Host.split!(asked.linked, asked.host, asked.out) {
			Ok(said) => {
				number = |name| {
					word = said.split_on(" ").keep_if(|each| each.starts_with("${name}=")).first() ?? ""
					U64.from_str(word.drop_prefix("${name}=")) ?? 0
				}
				Ok({ pages: number("pages"), parts: number("parts"), chunks: number("chunks"), main: number("main"), moved: number("moved") })
			}
			Err(why) => Err(CantSplit(why))
		}
}
