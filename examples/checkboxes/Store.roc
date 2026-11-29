import pf.Kv
import pf.Endpoint
import pf.Log
import Grid
import Generated/Api

## The million boxes, in the server's memory (`Kv`): a key a chunk (`boxes:<n>`), each its version
## and its boxes as hex, and how many pages have the boxes' channel open (`boxes:online`). Nothing
## is written anywhere else: a restart clears them. A thousand small keys rather than one large
## one, so that two boxes checked at once in different chunks don't wait on each other, and one in
## the same chunk is read and written again (`Kv.update!`, which spreads out writes that keep
## colliding, so none is starved). Server-only (it imports `pf.Kv`): the routes' files import it,
## the page doesn't.
Store := [].{

	## A chunk as it is kept.
	Kept : { version : U64, bits : Str }

	## Box `index` checked, or not: its chunk written again, one version on, and every page told the
	## chunk (`Changed`, the latest of it kept for a page that is behind). Nothing changes, and nothing
	## is said, when the box already is. A chunk that others kept changing a thousand times while it
	## tried isn't written, and the log says so.
	set! : U64, Bool => {}
	set! = |index, on| {
		if index >= Grid.size {
			return {}
		}
		chunk = Grid.chunk_of(index)
		name = Store.key(chunk)
		at = index % Grid.chunk_size
		with_box = |was| {
			bytes = Grid.decode(was.bits)
			if (Grid.bit(bytes, at) == on) was else { version: was.version + 1, bits: Grid.encode(Grid.with_bit(bytes, at, on)) }
		}
		changed : Try({ was : Store.Kept, now : Store.Kept }, [Busy, BadValue(Str)])
		changed = Kv.update!(name, { version: 0, bits: "" }, with_box, {})
		match changed {
			Ok({ was, now }) => if (now.version != was.version) Endpoint.publish_latest!(Api.channel_boxes({}), chunk.to_str(), Changed({ chunk: chunk, version: now.version, bits: now.bits })) else {}
			Err(Busy) => Log.warn!("a box wasn't written: its chunk changed a thousand times while it tried", { index: index, chunk: chunk })
			Err(BadValue(why)) => {
				# Not a chunk (a key another version of the app wrote): a fresh one in its place.
				Log.warn!("a chunk that didn't read was written afresh", { chunk: chunk, error: why })
				fresh = with_box({ version: 0, bits: "" })
				Kv.set!(name, fresh, {})
				Endpoint.publish_latest!(Api.channel_boxes({}), chunk.to_str(), Changed({ chunk: chunk, version: fresh.version, bits: fresh.bits }))
			}
		}
	}

	## Every chunk that has changed since the server started (the others have no box checked), and
	## how many pages are open.
	snapshot! : {} => Grid.Snapshot
	snapshot! = |{}| {
		var $chunks = []
		var $n = 0
		while $n < Grid.chunk_count {
			kept : Try(Store.Kept, [NotFound, BadValue(Str)])
			kept = Kv.get!(Store.key($n))
			$chunks =
				match kept {
					Ok(found) => $chunks.append({ chunk: $n, version: found.version, bits: found.bits })
					Err(_) => $chunks
				}
			$n = $n + 1
		}
		{ chunks: $chunks, online: Store.online!({}) }
	}

	## A page opened the channel: one more online, and every page told.
	opened! : {} => U64
	opened! = |{}| Store.counted!(1)

	## A page's channel closed: one fewer.
	closed! : {} => {}
	closed! = |{}| {
		_ = Store.counted!(-1)
		{}
	}

	## How many pages are open now.
	online! : {} => U64
	online! = |{}| {
		kept : Try(I64, [NotFound, BadValue(Str)])
		kept = Kv.get!("boxes:online")
		(kept ?? 0).to_u64_wrap()
	}

	## The pages open, `by` more (or fewer), told to every page.
	counted! : I64 => U64
	counted! = |by| {
		now =
			match Kv.increment!("boxes:online", by, {}) {
				Ok(n) => if (n < 0) 0 else n.to_u64_wrap()
				Err(_) => 0
			}
		Endpoint.publish_latest!(Api.channel_boxes({}), "online", Online(now))
		now
	}

	## The key chunk `n` is kept under.
	key : U64 -> Str
	key = |n| "boxes:${n.to_str()}"
}
