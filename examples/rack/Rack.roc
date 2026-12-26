## Rack's rules, pure, the same in a browser, on a phone and in the server's render: each language's
## letters (their points, and how many tiles have each), the board's bonus squares, a word laid on
## the board and checked (in one line, with no gap, touching what is there, the first over the
## centre), what it scores (every word it makes, the bonus squares under its new tiles, 50 for all
## seven), a game's scores from its moves, the letters not seen yet, and the end. The pages keep
## the state in signals that keep themselves on the device (packages/device); nothing here reads
## or writes anything.
##
## Every type here is a plain record or tag union, so `Storage.signal!` can keep it as JSON and
## signals can compare it. A move keeps only its tiles: what it scored is worked out again from the
## board before it, so nothing is kept twice.
Rack := [].{

	## The languages Rack has the letters of.
	Language : [Polish, English]

	## A letter of a language's set: as written on its tile (a capital), small, its points, and
	## how many tiles have it.
	Letter : { letter : Str, small : Str, points : U64, count : U64 }

	## What a square adds to what is put on it.
	Bonus : [Plain, DoubleLetter, TripleLetter, DoubleWord, TripleWord]

	## The way a word goes.
	Direction : [Across, Down]

	## A tile on the board: its square (row and column, from 0, the top left), its letter (as the
	## set writes it), and whether it is a blank (worth nothing).
	Tile : { row : U64, col : U64, letter : Str, blank : Bool }

	## Where a word is laid: its first square, and the way it goes.
	Place : { row : U64, col : U64, direction : Rack.Direction }

	## What a turn was: tiles put down, a pass, or tiles exchanged with the bag.
	Play : [Word(List(Rack.Tile)), Pass, Exchange]

	## A move: whose turn it was (the player's place in the game, from 0), and what they did.
	Move : { player : U64, play : Rack.Play }

	## A game in progress: when it started (`Time.now_millis!`'s, also its id), its letters, the
	## players in the order they play, and the moves so far, oldest first.
	Game : { started : I64, language : Rack.Language, players : List(Str), moves : List(Rack.Move) }

	## What the game page holds: no game, or one in progress.
	Table : [Idle, Playing(Rack.Game)]

	## A game finished: its moves, when it ended, and the letters left on each player's rack (in
	## the players' order, as the set writes them, `?` a blank). Whoever has none left went out.
	Finished : { started : I64, ended : I64, language : Rack.Language, players : List(Str), moves : List(Rack.Move), racks : List(Str) }

	## A word a move makes, and its points.
	Word : { word : Str, points : U64, letters : List(Rack.Face) }

	## A letter of a word as its tile shows it: its points (a blank's none), whether the move that
	## made the word laid it, and the bonus square it was laid on (`Plain` for a tile already there:
	## a bonus counts once, for the move that covers it).
	Face : { letter : Str, points : U64, fresh : Bool, bonus : Rack.Bonus }

	## What a move scores: each word it makes, whether all seven tiles went down, and the total.
	Scored : { words : List(Rack.Word), all_seven : Bool, points : U64 }

	## A move, as the game and its replay show it: whose, what, and what it scored.
	Turn : { player : U64, play : Rack.Play, words : List(Rack.Word), points : U64 }

	## A tile as it is in the bag or on a rack: a letter (as the set writes it), or a blank.
	Piece : [Letter(Str), Blank]

	## Why a word can't be laid there.
	Problem : [NoTiles, MoreThanRack, OffBoard, Taken(Str, Str), NotInLine, Gap, NotTouching, NotOnCentre, OneLetter, UnknownLetter(Str), TooMany(Str), TooManyBlanks]

	## Why a past move can't be changed so: a later move (`at`) would no longer fit, a tile of its on a
	## square the changed move now takes, or its tiles unplayable on the board before it.
	Broken : { at : U64, why : [Covered(Str), Unplayable(Rack.Problem)] }

	## A player's line on a score sheet: their name and score.
	Line : { name : Str, score : I64 }

	## The board's size, and its centre square (row and column).
	size : U64
	size = 15

	centre : U64
	centre = 7

	## The fewest and the most players a game has; the tiles on a rack.
	fewest : U64
	fewest = 2

	most : U64
	most = 4

	rack_size : U64
	rack_size = 7

	## What putting all seven tiles down in one move adds, in every language's rules.
	bonus_all_seven : U64
	bonus_all_seven = 50

	## How many blanks a set has.
	blank_count : U64
	blank_count = 2

	## What a device starts with: no players remembered, no game, no game finished.
	nobody : List(Str)
	nobody = []

	idle : Rack.Table
	idle = Idle

	## No word: what a move that made none has for its main one.
	no_word : Rack.Word
	no_word = { word: "", points: 0, letters: [] }

	no_games : List(Rack.Finished)
	no_games = []

	## Each language Rack has, with its name as its speakers write it.
	languages : List((Rack.Language, Str))
	languages = [(Polish, "Polski"), (English, "English")]

	## A language's letters, in its alphabet's order (the Polish federation's set; the
	## English set as most of the world plays it). Each has 100 tiles with its two blanks.
	letters_of : Rack.Language -> List(Rack.Letter)
	letters_of = |language|
		match language {
			Polish => [
				letter("A", "a", 1, 9),
				letter("Ą", "ą", 5, 1),
				letter("B", "b", 3, 2),
				letter("C", "c", 2, 3),
				letter("Ć", "ć", 6, 1),
				letter("D", "d", 2, 3),
				letter("E", "e", 1, 7),
				letter("Ę", "ę", 5, 1),
				letter("F", "f", 5, 1),
				letter("G", "g", 3, 2),
				letter("H", "h", 3, 2),
				letter("I", "i", 1, 8),
				letter("J", "j", 3, 2),
				letter("K", "k", 2, 3),
				letter("L", "l", 2, 3),
				letter("Ł", "ł", 3, 2),
				letter("M", "m", 2, 3),
				letter("N", "n", 1, 5),
				letter("Ń", "ń", 7, 1),
				letter("O", "o", 1, 6),
				letter("Ó", "ó", 5, 1),
				letter("P", "p", 2, 3),
				letter("R", "r", 1, 4),
				letter("S", "s", 1, 4),
				letter("Ś", "ś", 5, 1),
				letter("T", "t", 2, 3),
				letter("U", "u", 3, 2),
				letter("W", "w", 1, 4),
				letter("Y", "y", 2, 4),
				letter("Z", "z", 1, 5),
				letter("Ź", "ź", 9, 1),
				letter("Ż", "ż", 5, 1),
			]
			English => [
				letter("A", "a", 1, 9),
				letter("B", "b", 3, 2),
				letter("C", "c", 3, 2),
				letter("D", "d", 2, 4),
				letter("E", "e", 1, 12),
				letter("F", "f", 4, 2),
				letter("G", "g", 2, 3),
				letter("H", "h", 4, 2),
				letter("I", "i", 1, 9),
				letter("J", "j", 8, 1),
				letter("K", "k", 5, 1),
				letter("L", "l", 1, 4),
				letter("M", "m", 3, 2),
				letter("N", "n", 1, 6),
				letter("O", "o", 1, 8),
				letter("P", "p", 3, 2),
				letter("Q", "q", 10, 1),
				letter("R", "r", 1, 6),
				letter("S", "s", 1, 4),
				letter("T", "t", 1, 6),
				letter("U", "u", 1, 4),
				letter("V", "v", 4, 2),
				letter("W", "w", 4, 2),
				letter("X", "x", 8, 1),
				letter("Y", "y", 4, 2),
				letter("Z", "z", 10, 1),
			]
		}

	## A letter's points in a language (a blank's and one the set hasn't: none).
	letter_points : Rack.Language, Str -> U64
	letter_points = |language, written|
		match Rack.letters_of(language).find_first(|each| each.letter == written) {
			Ok(found) => found.points
			Err(_) => 0
		}

	## What a square adds: the standard board's, the same for every language. The board is the same
	## mirrored across its middle row, its middle column and its diagonal, so each square is found
	## in the top left quarter, above the diagonal.
	bonus : U64, U64 -> Rack.Bonus
	bonus = |row, col| {
		r = if (row > Rack.centre) Rack.size - 1 - row else row
		c = if (col > Rack.centre) Rack.size - 1 - col else col
		near = U64.min(r, c)
		far = U64.max(r, c)
		if (near == 0 and far == 0) or (near == 0 and far == 7) {
			TripleWord
		} else if near == far and (near <= 4 or near == 7) {
			DoubleWord
		} else if (near == 1 and far == 5) or (near == 5 and far == 5) {
			TripleLetter
		} else if (near == 0 and far == 3) or (near == 2 and far == 6) or (near == 3 and far == 7) or (near == 6 and far == 6) {
			DoubleLetter
		} else {
			Plain
		}
	}

	## A square's name, as players say it: its column's letter and its row's number (`H8`, the
	## centre).
	square : U64, U64 -> Str
	square = |row, col| "${Rack.column(col)}${(row + 1).to_str()}"

	## A column's letter, A to O.
	column : U64 -> Str
	column = |col| Str.from_utf8_lossy([65 + col.to_u8_wrap()])

	## The letters typed, as the set writes them: small letters and capitals alike, spaces passed
	## over. `Err(UnknownLetter(c))` for one the set hasn't.
	spell : Rack.Language, Str -> Try(List(Str), [UnknownLetter(Str)])
	spell = |language, typed| spell_from(Rack.letters_of(language), typed, Bool.False, Bool.False, []).map_ok(letters_only)

	## The letters typed so far, as the set writes them, what isn't a letter of the set left out: how
	## far along the board a word being typed has come.
	typed_letters : Rack.Language, Str -> List(Str)
	typed_letters = |language, typed| letters_only(spell_from(Rack.letters_of(language), typed, Bool.False, Bool.True, []) ?? [])

	## The square the next letter typed goes on: as many squares from the start as letters typed,
	## the way the word goes; none past the board's edge.
	caret : Rack.Language, Rack.Place, Str -> List((U64, U64))
	caret = |language, place, typed| {
		count = Rack.typed_letters(language, typed).len()
		row = if (place.direction == Down) place.row + count else place.row
		col = if (place.direction == Across) place.col + count else place.col
		if (row < Rack.size and col < Rack.size) [(row, col)] else []
	}

	## A rack's letters as the set writes them, one string (`ŹA?`); what isn't a letter of the set
	## left out.
	rack_text : Rack.Language, Str -> Str
	rack_text = |language, typed| Str.join_with(spelled_rack(Rack.letters_of(language), typed).map(Rack.piece_text), "")

	## What a rack's letters are worth (a blank nothing).
	rack_points : Rack.Language, Str -> U64
	rack_points = |language, rack|
		spelled_rack(Rack.letters_of(language), rack)
			.map(
				|piece|
					match piece {
						Letter(written) => Rack.letter_points(language, written)
						Blank => 0
					},
			)
			.sum()

	## A tile as a rack's text writes it: its letter, `?` a blank.
	piece_text : Rack.Piece -> Str
	piece_text = |piece|
		match piece {
			Letter(written) => written
			Blank => "?"
		}

	## The tile on a square, if there is one.
	tile_at : List(Rack.Tile), U64, U64 -> Try(Rack.Tile, [Empty])
	tile_at = |board, row, col|
		match board.find_first(|tile| tile.row == row and tile.col == col) {
			Ok(tile) => Ok(tile)
			Err(_) => Err(Empty)
		}

	## The new tiles a word typed from `place` puts down: each letter on the next square, a square
	## that has a tile already taking the letter typed for it (it must be the same). `blanks` are
	## the letters whose new tiles are blanks, by their place in the word (from 0).
	lay : List(Rack.Tile), Rack.Language, Rack.Place, Str, List(U64) -> Try(List(Rack.Tile), Rack.Problem)
	lay = |board, language, place, typed, blanks| {
		letters =
			match Rack.spell(language, typed) {
				Ok(spelled) => spelled
				Err(UnknownLetter(unknown)) => return Err(UnknownLetter(unknown))
			}
		if letters.is_empty() {
			return Err(NoTiles)
		}
		letters.fold_with_index(
			Ok([]),
			|so_far, written, index|
				match so_far {
					Err(problem) => Err(problem)
					Ok(tiles) => {
						row = if (place.direction == Down) place.row + index else place.row
						col = if (place.direction == Across) place.col + index else place.col
						if row >= Rack.size or col >= Rack.size {
							Err(OffBoard)
						} else {
							match Rack.tile_at(board, row, col) {
								Ok(there) => if (there.letter == written) Ok(tiles) else Err(Taken(Rack.square(row, col), there.letter))
								Err(Empty) => Ok(tiles.append({ row: row, col: col, letter: written, blank: blanks.contains(index) }))
							}
						}
					}
				},
		)
	}

	## The tiles a word typed so far puts down, as far as it can go: a letter that isn't the set's
	## passed over, the word stopped at the board's edge, at a square whose tile has another letter, or
	## after a rack's seven new tiles. What the board shows while the word is typed, before it is
	## checked (`put`).
	laid_so_far : List(Rack.Tile), Rack.Language, Rack.Place, Str, List(U64) -> List(Rack.Tile)
	laid_so_far = |board, language, place, typed, blanks| {
		walked = Rack.typed_letters(language, typed).fold_with_index(
			{ tiles: [], stopped: Bool.False },
			|so_far, written, index| {
				row = if (place.direction == Down) place.row + index else place.row
				col = if (place.direction == Across) place.col + index else place.col
				if so_far.stopped or row >= Rack.size or col >= Rack.size {
					{ ..so_far, stopped: Bool.True }
				} else {
					match Rack.tile_at(board, row, col) {
						Ok(there) => if (there.letter == written) so_far else { ..so_far, stopped: Bool.True }
						Err(Empty) =>
							if so_far.tiles.len() >= Rack.rack_size {
								{ ..so_far, stopped: Bool.True }
							} else {
								{ ..so_far, tiles: so_far.tiles.append({ row: row, col: col, letter: written, blank: blanks.contains(index) }) }
							}
					}
				}
			},
		)
		walked.tiles
	}

	## A tile's place in a word laid from `place`: how many letters are before it.
	place_in : Rack.Place, Rack.Tile -> U64
	place_in = |place, tile| if (place.direction == Across) tile.col - place.col else tile.row - place.row

	## The blanks of a word typed again, its letters `was` before and `now` after: the letters the two
	## start with and end with keep theirs, wherever they are now; one typed in place of another isn't
	## a blank.
	kept_blanks : List(U64), List(Str), List(Str) -> List(U64)
	kept_blanks = |blanks, was, now| {
		head = same_start(was, now)
		tail = same_start(was.drop_first(head).rev(), now.drop_first(head).rev())
		blanks.join_map(|at| if (at < head) [at] else if (at < was.len() and at + tail >= was.len()) [at + now.len() - was.len()] else [])
	}

	## How many letters a word typed from `place` can have: the squares from it the way it goes, up to
	## the board's edge or the last before an eighth empty one (a move lays a rack's seven tiles at
	## most; the board's letters in the word don't count).
	reach : List(Rack.Tile), Rack.Place -> U64
	reach = |board, place| reach_from(board, place, 0, 0)

	## What new tiles put on `board` score, or why they can't go there: in one row or one column,
	## with no empty square between them, touching a tile already there (the first word over the
	## centre, of two letters at least), no more of a letter than the set has, a rack's seven at most. Each word they make
	## scores: its letters' points (a blank's none), a letter's doubled or tripled where a new tile
	## is on that bonus, the whole word doubled or tripled for each new tile on a word bonus; all
	## seven tiles add 50.
	score_of : List(Rack.Tile), List(Rack.Tile), Rack.Language -> Try(Rack.Scored, Rack.Problem)
	score_of = |board, tiles, language| {
		first = match tiles.first() {
			Ok(tile) => tile
			Err(_) => return Err(NoTiles)
		}
		if tiles.len() > Rack.rack_size {
			return Err(MoreThanRack)
		}
		across = tiles.all(|tile| tile.row == first.row)
		down = tiles.all(|tile| tile.col == first.col)
		if !across and !down {
			return Err(NotInLine)
		}
		after = board.concat(tiles)
		# No empty square between the new tiles (one already there fills it).
		gap =
			if across {
				low = tiles.map(|tile| tile.col).min() ?? 0
				high = tiles.map(|tile| tile.col).max() ?? 0
				List.repeat(0, high - low + 1).map_with_index(|_, step| low + step).any(|col| Rack.tile_at(after, first.row, col).is_err())
			} else {
				low = tiles.map(|tile| tile.row).min() ?? 0
				high = tiles.map(|tile| tile.row).max() ?? 0
				List.repeat(0, high - low + 1).map_with_index(|_, step| low + step).any(|row| Rack.tile_at(after, row, first.col).is_err())
			}
		if gap {
			return Err(Gap)
		}
		if board.is_empty() {
			if !tiles.any(|tile| tile.row == Rack.centre and tile.col == Rack.centre) {
				return Err(NotOnCentre)
			}
		} else if !tiles.any(|tile| touches(board, tile)) {
			return Err(NotTouching)
		}
		# A letter on more tiles than the set has: one of them was a blank.
		too_many = Rack.letters_of(language).find_first(|each| after.count_if(|tile| !tile.blank and tile.letter == each.letter) > each.count)
		match too_many {
			Ok(each) => return Err(TooMany(each.letter))
			Err(_) => {}
		}
		if after.count_if(|tile| tile.blank) > Rack.blank_count {
			return Err(TooManyBlanks)
		}
		# The word along the line (both lines, for one tile), and each word across it.
		lines =
			if tiles.len() == 1 {
				[word_at(after, tiles, first, Across, language), word_at(after, tiles, first, Down, language)]
			} else {
				main = word_at(after, tiles, first, if (across) Across else Down, language)
				[main].concat(tiles.map(|tile| word_at(after, tiles, tile, if (across) Down else Across, language)))
			}
		words = lines.keep_oks(|found| found)
		if words.is_empty() {
			return Err(OneLetter)
		}
		all_seven = tiles.len() == Rack.rack_size
		Ok({ words: words, all_seven: all_seven, points: words.map(|word| word.points).sum() + (if (all_seven) Rack.bonus_all_seven else 0) })
	}

	## A word typed from `place`, laid and scored.
	put : List(Rack.Tile), Rack.Language, Rack.Place, Str, List(U64) -> Try({ tiles : List(Rack.Tile), scored : Rack.Scored }, Rack.Problem)
	put = |board, language, place, typed, blanks| {
		tiles = Rack.lay(board, language, place, typed, blanks)?
		scored = Rack.score_of(board, tiles, language)?
		Ok({ tiles: tiles, scored: scored })
	}

	## A new game, started at `now`, in `language`, with `players` in the order they play.
	start : List(Str), Rack.Language, I64 -> Rack.Game
	start = |players, language, now| { started: now, language: language, players: players, moves: [] }

	## Whose turn it is: the next player after the last move's, the first when there are none.
	turn : Rack.Game -> U64
	turn = |game| if (game.players.is_empty()) 0 else game.moves.len() % game.players.len()

	## The game with a move made by whoever's turn it is.
	move : Rack.Game, Rack.Play -> Rack.Game
	move = |game, play| { ..game, moves: game.moves.append({ player: Rack.turn(game), play: play }) }

	## Whether whose turn it is can still be picked: the first round, while two players or more
	## haven't played yet (the last of them has no choice). Players draw for who goes first at the
	## table, and Rack follows.
	picking : Rack.Game -> Bool
	picking = |game| game.moves.len() + 1 < game.players.len()

	## In the first round, the player at `at`, one who hasn't played yet, plays now: they move up to
	## the place whose turn it is, and those who haven't played keep their order after them. The
	## players' places after the first round are the order of play; the moves already made keep
	## theirs.
	play_next : Rack.Game, U64 -> Rack.Game
	play_next = |game, at| {
		now = game.moves.len()
		match game.players.get(at) {
			Ok(picked) =>
				if Rack.picking(game) and at > now {
					rest = game.players.drop_at(at)
					{ ..game, players: rest.take_first(now).append(picked).concat(rest.drop_first(now)) }
				} else {
					game
				}
			Err(_) => game
		}
	}

	## The game with move `at` made again as `play`, by the same player (a word mistyped, say):
	## refused with the first move, from that one on, that no longer fits on the board before it.
	## Every score is the moves' replayed, so the later moves' points follow the change (a word
	## across the changed one is spelled and scored anew).
	edit : Rack.Game, U64, Rack.Play -> Try(Rack.Game, Rack.Broken)
	edit = |game, at, play| {
		moves = game.moves.map_with_index(|each, index| if (index == at) { ..each, play: play } else each)
		checked = moves.drop_first(at).fold_with_index(
			Ok({}),
			|so_far, each, offset|
				match so_far {
					Err(broken) => Err(broken)
					Ok(_) =>
						match each.play {
							Word(tiles) => {
								index = at + offset
								before = Rack.board_after(moves, index)
								match tiles.find_first(|tile| Rack.tile_at(before, tile.row, tile.col).is_ok()) {
									Ok(tile) => Err({ at: index, why: Covered(Rack.square(tile.row, tile.col)) })
									Err(_) =>
										match Rack.score_of(before, tiles, game.language) {
											Ok(_) => Ok({})
											Err(why) => Err({ at: index, why: Unplayable(why) })
										}
								}
							}
							_ => Ok({})
						}
				},
		)
		match checked {
			Ok(_) => Ok({ ..game, moves: moves })
			Err(broken) => Err(broken)
		}
	}

	## A word move as it would be typed again on the board before it: the square its word starts on
	## and the way it goes, the word with the board's letters in it, and its blanks' places in it. What
	## changing it starts from.
	retyped : List(Rack.Tile), List(Rack.Tile) -> Try({ place : Rack.Place, typed : Str, blanks : List(U64) }, [NoTiles])
	retyped = |board, tiles| {
		lead =
			match tiles.first() {
				Ok(tile) => tiles.fold(tile, |best, each| if (each.row * Rack.size + each.col < best.row * Rack.size + best.col) each else best)
				Err(_) => return Err(NoTiles)
			}
		after = board.concat(tiles)
		# A word of one new tile goes the way it makes a word (across, if both).
		way =
			if tiles.len() > 1 {
				if (tiles.all(|tile| tile.row == lead.row)) Across else Down
			} else {
				across = back_to_start(after, lead.row, lead.col, Across)
				if (run_from(after, across.0, across.1, Across, []).len() >= 2) Across else Down
			}
		from = back_to_start(after, lead.row, lead.col, way)
		spelled = run_from(after, from.0, from.1, way, [])
		place = { row: from.0, col: from.1, direction: way }
		Ok({ place: place, typed: Str.join_with(spelled.map(|tile| tile.letter), ""), blanks: tiles.keep_if(|tile| tile.blank).map(|tile| Rack.place_in(place, tile)) })
	}

	## The game without its last move.
	undo : Rack.Game -> Rack.Game
	undo = |game| { ..game, moves: game.moves.drop_last(1) }

	## The tiles on the board after the first `count` moves.
	board_after : List(Rack.Move), U64 -> List(Rack.Tile)
	board_after = |moves, count|
		moves.take_first(count).fold(
			[],
			|board, each|
				match each.play {
					Word(tiles) => board.concat(tiles)
					Pass => board
					Exchange => board
				},
		)

	## The tiles on the board now.
	board_of : List(Rack.Move) -> List(Rack.Tile)
	board_of = |moves| Rack.board_after(moves, moves.len())

	## Every move, with what it scored on the board as it was before it.
	history : Rack.Language, List(Rack.Move) -> List(Rack.Turn)
	history = |language, moves|
		moves.map_with_index(
			|each, index|
				match each.play {
					Word(tiles) =>
						match Rack.score_of(Rack.board_after(moves, index), tiles, language) {
							Ok(scored) => { player: each.player, play: each.play, words: scored.words, points: scored.points }
							Err(_) => { player: each.player, play: each.play, words: [], points: 0 }
						}
					_ => { player: each.player, play: each.play, words: [], points: 0 }
				},
		)

	## Each player's score from the moves, in the players' order.
	scores : Rack.Language, List(Str), List(Rack.Move) -> List(I64)
	scores = |language, players, moves| {
		turns = Rack.history(language, moves)
		players.map_with_index(|_, at| turns.fold(0.I64, |sum, each| if (each.player == at) sum + each.points.to_i64_wrap() else sum))
	}

	## The tiles not on the board, so in the bag or on a rack, with how many of each: the set's
	## order, the blanks last.
	unseen : Rack.Language, List(Rack.Tile) -> List({ piece : Rack.Piece, left : U64 })
	unseen = |language, board| {
		letters = Rack.letters_of(language).map(|each| { piece: Letter(each.letter), left: each.count - U64.min(each.count, board.count_if(|tile| !tile.blank and tile.letter == each.letter)) })
		letters.append({ piece: Blank, left: Rack.blank_count - U64.min(Rack.blank_count, board.count_if(|tile| tile.blank)) })
	}

	## How many tiles aren't on the board.
	unseen_count : Rack.Language, List(Rack.Tile) -> U64
	unseen_count = |language, board| Rack.unseen(language, board).map(|each| each.left).sum()

	## The game finished at `now`, with the letters left on each player's rack, as typed.
	finish : Rack.Game, I64, List(Str) -> Rack.Finished
	finish = |game, now, racks| {
		started: game.started,
		ended: now,
		language: game.language,
		players: game.players,
		moves: game.moves,
		racks: game.players.map_with_index(|_, at| Rack.rack_text(game.language, racks.get(at) ?? "")),
	}

	## Who went out: the one player with no letters left (nobody, when the game ended on passes).
	out : Rack.Finished -> [Nobody, Player(U64)]
	out = |game| {
		empty = game.racks.map_with_index(|rack, index| if (rack.is_empty()) [index] else []).join_map(|each| each)
		if (empty.len() == 1) Player(empty.first() ?? 0) else Nobody
	}

	## A finished game's scores: each player's moves, less what is left on their rack; the player
	## who went out also gets everyone else's.
	final : Rack.Finished -> List(I64)
	final = |game| {
		left = game.racks.map(|rack| Rack.rack_points(game.language, rack))
		others = left.sum().to_i64_wrap()
		went = Rack.out(game)
		Rack.scores(game.language, game.players, game.moves).map_with_index(
			|score, at| {
				own = (left.get(at) ?? 0).to_i64_wrap()
				if (went == Player(at)) score + others else score - own
			},
		)
	}

	## A finished game's score sheet: each player's name and final score, highest first (a tie in
	## the order they played).
	sheet : Rack.Finished -> List(Rack.Line)
	sheet = |game| {
		lines = Rack.final(game).map_with_index(|score, at| { name: game.players.get(at) ?? "", score: score })
		lines.sort_with(|a, b| if (a.score > b.score) Before else if (a.score < b.score) After else Same)
	}

	## Who won a finished game: every player with the highest score (more than one on a tie).
	winners : Rack.Finished -> List(Str)
	winners = |game| {
		lines = Rack.sheet(game)
		top = lines.first().map_ok(|line| line.score) ?? 0
		lines.keep_if(|line| line.score == top).map(|line| line.name)
	}

	## The players remembered, with a game's players at the front in the order they played, each
	## name once.
	remember : List(Str), List(Str) -> List(Str)
	remember = |known, played| played.concat(known.drop_if(|name| played.contains(name)))

	## A name as typed, trimmed: `Err(Empty)` when nothing is left, `Err(Taken)` when the game has
	## it already.
	read_name : Str, List(Str) -> Try(Str, [Empty, Taken])
	read_name = |typed, chosen| {
		trimmed = typed.trim()
		if trimmed.is_empty() {
			Err(Empty)
		} else if chosen.contains(trimmed) {
			Err(Taken)
		} else {
			Ok(trimmed)
		}
	}
}

letter : Str, Str, U64, U64 -> Rack.Letter
letter = |written, small, points, count| { letter: written, small: small, points: points, count: count }

## The tiles left of `rest`, each letter as the set writes it, after `so_far`: `?` a blank where a
## rack's are spelled (`rack`); what isn't a letter of the set passed over where `lenient`, else
## refused.
spell_from : List(Rack.Letter), Str, Bool, Bool, List(Rack.Piece) -> Try(List(Rack.Piece), [UnknownLetter(Str)])
spell_from = |set, rest, rack, lenient, so_far|
	if rest.is_empty() {
		Ok(so_far)
	} else if rest.starts_with(" ") {
		spell_from(set, rest.drop_prefix(" "), rack, lenient, so_far)
	} else if rack and rest.starts_with("?") {
		spell_from(set, rest.drop_prefix("?"), rack, lenient, so_far.append(Blank))
	} else {
		match set.find_first(|each| rest.starts_with(each.letter) or rest.starts_with(each.small)) {
			Ok(each) => spell_from(set, rest.drop_prefix(if (rest.starts_with(each.letter)) each.letter else each.small), rack, lenient, so_far.append(Letter(each.letter)))
			Err(_) => {
				unknown = first_character(rest)
				if (lenient) spell_from(set, rest.drop_prefix(unknown), rack, lenient, so_far) else Err(UnknownLetter(unknown))
			}
		}
	}

## A rack's letters, spelled as far as they can be (what isn't a letter of the set left out).
spelled_rack : List(Rack.Letter), Str -> List(Rack.Piece)
spelled_rack = |set, rest| spell_from(set, rest, Bool.True, Bool.True, []) ?? []

## The letters of spelled tiles (a word's have no blanks: a blank is marked on the board).
letters_only : List(Rack.Piece) -> List(Str)
letters_only = |pieces|
	pieces.join_map(
		|piece|
			match piece {
				Letter(written) => [written]
				Blank => []
			},
	)

## The first character of a text (its first code point's bytes).
first_character : Str -> Str
first_character = |text| {
	bytes = text.to_utf8()
	lead = bytes.first() ?? 0
	width = if (lead < 0x80) 1 else if (lead < 0xE0) 2 else if (lead < 0xF0) 3 else 4
	Str.from_utf8_lossy(bytes.take_first(width))
}

## The squares a word from `place` can reach from its `step`-th, `empty` of those before it empty.
reach_from : List(Rack.Tile), Rack.Place, U64, U64 -> U64
reach_from = |board, place, step, empty| {
	row = if (place.direction == Down) place.row + step else place.row
	col = if (place.direction == Across) place.col + step else place.col
	if row >= Rack.size or col >= Rack.size {
		step
	} else if Rack.tile_at(board, row, col).is_ok() {
		reach_from(board, place, step + 1, empty)
	} else if empty >= Rack.rack_size {
		step
	} else {
		reach_from(board, place, step + 1, empty + 1)
	}
}

## How many letters two words start with alike.
same_start : List(Str), List(Str) -> U64
same_start = |a, b|
	match (a, b) {
		([x, .. as more_a], [y, .. as more_b]) if x == y => 1 + same_start(more_a, more_b)
		_ => 0
	}

## Whether a tile has a tile of `board` beside it (above, below, left or right).
touches : List(Rack.Tile), Rack.Tile -> Bool
touches = |board, tile|
	board.any(
		|there|
			(there.row == tile.row and (there.col + 1 == tile.col or tile.col + 1 == there.col))
				or (there.col == tile.col and (there.row + 1 == tile.row or tile.row + 1 == there.row)),
	)

## The word through `tile` along `direction` on `board` (its tiles in a row with no gap), scored:
## `Err(OneLetter)` when the tile has no neighbour that way. Bonuses count only under `new` tiles.
word_at : List(Rack.Tile), List(Rack.Tile), Rack.Tile, Rack.Direction, Rack.Language -> Try(Rack.Word, [OneLetter])
word_at = |board, new, tile, direction, language| {
	# The word's first square: back from the tile while there is a tile before it.
	from = back_to_start(board, tile.row, tile.col, direction)
	squares = run_from(board, from.0, from.1, direction, [])
	if squares.len() < 2 {
		Err(OneLetter)
	} else {
		total = squares.fold(
			{ word: "", sum: 0, times: 1, letters: [] },
			|so_far, there| {
				fresh = new.any(|each| each.row == there.row and each.col == there.col)
				value = if (there.blank) 0 else Rack.letter_points(language, there.letter)
				under = if (fresh) Rack.bonus(there.row, there.col) else Plain
				letter_times = if (under == DoubleLetter) 2 else if (under == TripleLetter) 3 else 1
				word_times = if (under == DoubleWord) 2 else if (under == TripleWord) 3 else 1
				{ word: "${so_far.word}${there.letter}", sum: so_far.sum + value * letter_times, times: so_far.times * word_times, letters: so_far.letters.append({ letter: there.letter, points: value, fresh: fresh, bonus: under }) }
			},
		)
		Ok({ word: total.word, points: total.sum * total.times, letters: total.letters })
	}
}

## The first square of the run of tiles through (`row`, `col`) along `direction`.
back_to_start : List(Rack.Tile), U64, U64, Rack.Direction -> (U64, U64)
back_to_start = |board, row, col, direction|
	if direction == Across and col > 0 and Rack.tile_at(board, row, col - 1).is_ok() {
		back_to_start(board, row, col - 1, direction)
	} else if direction == Down and row > 0 and Rack.tile_at(board, row - 1, col).is_ok() {
		back_to_start(board, row - 1, col, direction)
	} else {
		(row, col)
	}

## The tiles from (`row`, `col`) along `direction` while there are tiles, after `so_far`.
run_from : List(Rack.Tile), U64, U64, Rack.Direction, List(Rack.Tile) -> List(Rack.Tile)
run_from = |board, row, col, direction, so_far|
	if row >= Rack.size or col >= Rack.size {
		so_far
	} else {
		match Rack.tile_at(board, row, col) {
			Ok(tile) => if (direction == Across) run_from(board, row, col + 1, direction, so_far.append(tile)) else run_from(board, row + 1, col, direction, so_far.append(tile))
			Err(Empty) => so_far
		}
	}

## A word laid, for the tests.
test_lay : List(Rack.Tile), Rack.Language, U64, U64, Rack.Direction, Str -> List(Rack.Tile)
test_lay = |board, language, row, col, direction, typed| Rack.lay(board, language, { row: row, col: col, direction: direction }, typed, []) ?? []

## The points of a word laid, for the tests (0 when it can't be).
test_points : List(Rack.Tile), Rack.Language, U64, U64, Rack.Direction, Str -> U64
test_points = |board, language, row, col, direction, typed|
	match Rack.put(board, language, { row: row, col: col, direction: direction }, typed, []) {
		Ok(played) => played.scored.points
		Err(_) => 0
	}

# Each set has 100 tiles with its blanks.
expect Rack.letters_of(Polish).map(|each| each.count).sum() + Rack.blank_count == 100
expect Rack.letters_of(English).map(|each| each.count).sum() + Rack.blank_count == 100

# The bonus squares: 8 triple words, 17 double words (the centre's one), 12 triple letters and 24
# double letters, where the standard board has them.
expect {
	all = List.repeat(0, 225).map_with_index(|_, at| Rack.bonus(at // 15, at % 15))
	(all.count_if(|b| b == TripleWord), all.count_if(|b| b == DoubleWord), all.count_if(|b| b == TripleLetter), all.count_if(|b| b == DoubleLetter)) == (8, 17, 12, 24)
}
expect Rack.bonus(7, 7) == DoubleWord
expect Rack.bonus(0, 0) == TripleWord and Rack.bonus(14, 7) == TripleWord
expect Rack.bonus(1, 5) == TripleLetter and Rack.bonus(13, 9) == TripleLetter
expect Rack.bonus(0, 3) == DoubleLetter and Rack.bonus(8, 12) == DoubleLetter and Rack.bonus(11, 7) == DoubleLetter
expect Rack.bonus(7, 6) == Plain

expect Rack.square(7, 7) == "H8"
expect Rack.square(0, 14) == "O1"

expect Rack.spell(Polish, "żółw") == Ok(["Ż", "Ó", "Ł", "W"])
expect Rack.spell(Polish, "Kot y") == Ok(["K", "O", "T", "Y"])
expect Rack.spell(Polish, "kox") == Err(UnknownLetter("x"))
expect Rack.spell(English, "ząb") == Err(UnknownLetter("ą"))
expect Rack.rack_text(Polish, "ź a?") == "ŹA?"
expect Rack.caret(Polish, { row: 7, col: 6, direction: Across }, "ko") == [(7, 8)]
expect Rack.caret(Polish, { row: 13, col: 7, direction: Down }, "kot") == []
expect Rack.caret(Polish, { row: 7, col: 7, direction: Down }, "k!") == [(8, 7)]
expect Rack.rack_points(Polish, "ŹA?") == 10

# The first word: KOT across from G8, over the centre (a double word): (2 + 1 + 2) × 2.
expect test_points([], Polish, 7, 6, Across, "kot") == 10

# Not over the centre; one letter; off the board.
expect Rack.put([], Polish, { row: 0, col: 0, direction: Across }, "kot", []) == Err(NotOnCentre)
expect Rack.put([], Polish, { row: 7, col: 7, direction: Across }, "k", []) == Err(OneLetter)
expect Rack.put([], Polish, { row: 7, col: 13, direction: Across }, "kot", []) == Err(OffBoard)

# A second word through the first's O: KOTY down from H7 has one new tile above (K) and two below
# (T, Y); H7 is plain, H9 plain, H10 plain: 2 + 1 + 2 + 2 = 7.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	test_points(board, Polish, 6, 7, Down, "koty") == 7
}

# Typed over a square that has another letter: refused, saying which.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.put(board, Polish, { row: 6, col: 7, direction: Down }, "katy", []) == Err(Taken("H8", "O"))
}

# Far from what is there: refused.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.put(board, Polish, { row: 0, col: 0, direction: Across }, "kot", []) == Err(NotTouching)
}

# A word beside another makes the words across it too: KOT on row 8 (G8–I8), then ON on row 9
# from H9, its N on I9's double letter: ON (1 + 1 × 2), and the words down, OO (1 + 1) and TN
# (2 + 1 × 2): 3 + 2 + 4 = 9.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	played = Rack.put(board, Polish, { row: 8, col: 7, direction: Across }, "on", [])
	match played {
		Ok(it) => it.scored.points == 9 and it.scored.words.map(|w| w.word) == ["ON", "OO", "TN"]
		Err(_) => Bool.False
	}
}

# A blank is worth nothing: KOT with its K a blank, over the centre: (0 + 1 + 2) × 2.
expect {
	played = Rack.put([], Polish, { row: 7, col: 6, direction: Across }, "kot", [0])
	match played {
		Ok(it) => it.scored.points == 6
		Err(_) => Bool.False
	}
}

# The blank goes with its letter: KOT's O, laid from another square; a letter typed before it, after
# it or taken back; another letter in its place isn't one.
expect {
	laid = Rack.lay([], Polish, { row: 7, col: 7, direction: Down }, "kot", [1]) ?? []
	laid.map(|tile| (tile.row, tile.letter, tile.blank)) == [(7, "K", Bool.False), (8, "O", Bool.True), (9, "T", Bool.False)]
}
expect Rack.kept_blanks([1], ["K", "O", "T"], ["K", "O", "T", "Y"]) == [1]
expect Rack.kept_blanks([1], ["K", "O", "T"], ["S", "K", "O", "T"]) == [2]
expect Rack.kept_blanks([1], ["K", "O", "T"], ["O", "T"]) == [0]
expect Rack.kept_blanks([1], ["K", "O", "T"], ["K", "A", "T"]) == []
expect Rack.kept_blanks([1], ["K", "O"], ["K"]) == []

# A second Ź (the set has one) must be a blank.
expect {
	board = test_lay([], Polish, 7, 7, Across, "źle")
	Rack.put(board, Polish, { row: 6, col: 8, direction: Down }, "źl", []) == Err(TooMany("Ź"))
}

# Three blanks: the set has two.
expect Rack.put([], Polish, { row: 7, col: 6, direction: Across }, "kot", [0, 1, 2]) == Err(TooManyBlanks)

# All seven tiles: KOTEŁKA from H8 across (H8 to N8): K 2, O 1, T 2, E 1, Ł 3 on L8's double
# letter (6), K 2, A 1: 15, doubled by the centre (30), and 50 more.
expect {
	played = Rack.put([], Polish, { row: 7, col: 7, direction: Across }, "kotełka", [])
	match played {
		Ok(it) => it.scored.all_seven and it.scored.points == 80
		Err(_) => Bool.False
	}
}

# A triple word: KO down from A1, its K on the corner, the O there already: (2 + 1) × 3.
expect test_points([{ row: 1, col: 0, letter: "O", blank: Bool.False }], Polish, 0, 0, Down, "ko") == 9

# A game: two players, a word each, scores replayed from the board.
expect {
	game = Rack.start(["Ada", "Bo"], Polish, 1)
	first = Rack.move(game, Word(test_lay([], Polish, 7, 6, Across, "kot")))
	second = Rack.move(first, Word(test_lay(Rack.board_of(first.moves), Polish, 6, 7, Down, "koty")))
	Rack.scores(Polish, second.players, second.moves) == [10, 7] and Rack.turn(second) == 0
}

# The end: Ada went out (nothing left), Bo had Ź and A (10): Ada gets 10, Bo loses 10.
expect {
	game = Rack.move(Rack.start(["Ada", "Bo"], Polish, 1), Word(test_lay([], Polish, 7, 6, Across, "kot")))
	finished = Rack.finish(game, 2, ["", "źa"])
	Rack.out(finished) == Player(0) and Rack.final(finished) == [20, -10] and Rack.winners(finished) == ["Ada"]
}

# Ended on passes: nobody went out, each loses their own.
expect {
	game = Rack.move(Rack.move(Rack.start(["Ada", "Bo"], Polish, 1), Pass), Pass)
	finished = Rack.finish(game, 2, ["a", "b"])
	Rack.out(finished) == Nobody and Rack.final(finished) == [-1, -3]
}

# The letters not seen: KOT on the board leaves 2 K, 5 O and 2 T of Polish's 3, 6 and 3.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	left = Rack.unseen(Polish, board)
	left.find_first(|each| each.piece == Letter("K")).map_ok(|each| each.left) == Ok(2)
		and left.find_first(|each| each.piece == Letter("O")).map_ok(|each| each.left) == Ok(5)
		and left.find_first(|each| each.piece == Blank).map_ok(|each| each.left) == Ok(2)
		and Rack.unseen_count(Polish, board) == 97
}

# The first round: Cy is picked to play first (Ada and Bo keep their order after), then Bo; Ada,
# last, has no choice.
expect {
	game = Rack.start(["Ada", "Bo", "Cy"], Polish, 1)
	picked = Rack.play_next(game, 2)
	after = Rack.move(picked, Pass)
	again = Rack.play_next(after, 2)
	picked.players == ["Cy", "Ada", "Bo"] and Rack.turn(picked) == 0 and again.players == ["Cy", "Bo", "Ada"] and !Rack.picking(Rack.move(again, Pass))
}

# Nothing to pick once the first round is played, nor a player who has played.
expect {
	game = Rack.move(Rack.move(Rack.start(["Ada", "Bo"], Polish, 1), Pass), Pass)
	Rack.play_next(game, 1).players == ["Ada", "Bo"] and Rack.play_next(Rack.move(Rack.start(["Ada", "Bo", "Cy"], Polish, 1), Pass), 0).players == ["Ada", "Bo", "Cy"]
}

# The letters typed so far, laid before the word is checked: KO from F8, though not yet over H8.
expect Rack.laid_so_far([], Polish, { row: 7, col: 5, direction: Across }, "ko", []).map(|tile| (tile.col, tile.letter)) == [(5, "K"), (6, "O")]

# Stopped at the board's edge, and where the board has another letter.
expect Rack.laid_so_far([], Polish, { row: 7, col: 13, direction: Across }, "kot", []).len() == 2
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.laid_so_far(board, Polish, { row: 6, col: 7, direction: Down }, "katy", []).map(|tile| tile.letter) == ["K"]
}

expect Rack.remember(["Cy", "Ada", "Dee"], ["Ada", "Bo"]) == ["Ada", "Bo", "Cy", "Dee"]
expect Rack.read_name("  Ada ", []) == Ok("Ada")
expect Rack.read_name("   ", []) == Err(Empty)
expect Rack.read_name("Ada", ["Ada"]) == Err(Taken)

# A move retyped as it was typed: KOT across from G8; ON across from H9, its O a blank.
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.retyped([], board) == Ok({ place: { row: 7, col: 6, direction: Across }, typed: "KOT", blanks: [] })
}
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	on = [{ row: 8, col: 7, letter: "O", blank: Bool.True }, { row: 8, col: 8, letter: "N", blank: Bool.False }]
	Rack.retyped(board, on) == Ok({ place: { row: 8, col: 7, direction: Across }, typed: "ON", blanks: [0] })
}

# One new tile: the way it makes a word, with the board's letters before it (Y after KOT: KOTY).
expect {
	board = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.retyped(board, [{ row: 7, col: 9, letter: "Y", blank: Bool.False }]) == Ok({ place: { row: 7, col: 6, direction: Across }, typed: "KOTY", blanks: [] })
		and Rack.retyped(board, [{ row: 8, col: 8, letter: "A", blank: Bool.False }]) == Ok({ place: { row: 7, col: 8, direction: Down }, typed: "TA", blanks: [] })
		and Rack.retyped(board, []) == Err(NoTiles)
}

# A word mistyped, changed: KOR to KOT; ON after it scores its crossword TN now, not RN.
expect {
	kor = test_lay([], Polish, 7, 6, Across, "kor")
	on = test_lay(kor, Polish, 8, 7, Across, "on")
	game = Rack.move(Rack.move(Rack.start(["Ada", "Bo"], Polish, 1), Word(kor)), Word(on))
	fixed = Rack.edit(game, 0, Word(test_lay([], Polish, 7, 6, Across, "kot")))
	match fixed {
		Ok(changed) => Rack.scores(Polish, changed.players, changed.moves) == [10, 9] and changed.moves.len() == 2
		Err(_) => Bool.False
	}
}

# Refused: the changed word on a square a later move took (H9), or a later word left touching
# nothing; a pass made a word, and a word made a pass, where nothing depends on it.
expect {
	kot = test_lay([], Polish, 7, 6, Across, "kot")
	on = test_lay(kot, Polish, 8, 7, Across, "on")
	game = Rack.move(Rack.move(Rack.start(["Ada", "Bo"], Polish, 1), Word(kot)), Word(on))
	down = test_lay([], Polish, 6, 7, Down, "kot")
	elsewhere = test_lay([], Polish, 7, 5, Across, "kot")
	Rack.edit(game, 0, Word(down)) == Err({ at: 1, why: Covered("H9") })
		and Rack.edit(game, 0, Word(elsewhere)).is_ok()
		and Rack.edit(game, 0, Pass) == Err({ at: 1, why: Unplayable(NotOnCentre) })
		and Rack.edit(game, 1, Pass).map_ok(|changed| Rack.scores(Polish, changed.players, changed.moves)) == Ok([10, 0])
}

# A move lays seven tiles at most: eight refused; typing stops laying at the seventh; the field
# reaches seven empty squares, with the board's letters between them besides, or the board's edge.
expect {
	eight = List.repeat(0, 8).map_with_index(|_, at| { row: 7, col: at, letter: "A", blank: Bool.False })
	Rack.score_of([], eight, Polish) == Err(MoreThanRack)
		and Rack.laid_so_far([], Polish, { row: 7, col: 1, direction: Across }, "dawidekxy", []).len() == 7
}
expect {
	kot = test_lay([], Polish, 7, 6, Across, "kot")
	Rack.reach([], { row: 7, col: 5, direction: Across }) == 7
		and Rack.reach(kot, { row: 7, col: 0, direction: Across }) == 10
		and Rack.reach([], { row: 7, col: 12, direction: Across }) == 3
		and Rack.reach(kot, { row: 7, col: 5, direction: Across }) == 10
}

# A word's letters as its tiles show them: KOT's, all laid by its move, its O on the centre's double
# word; ON's crossword OO, the board's O first, then the new one, a blank, worth nothing; ON's N on
# I9's double letter.
expect {
	kot = test_lay([], Polish, 7, 6, Across, "kot")
	first = (Rack.score_of([], kot, Polish) ?? { words: [], all_seven: Bool.False, points: 0 }).words
	on = [{ row: 8, col: 7, letter: "O", blank: Bool.True }, { row: 8, col: 8, letter: "N", blank: Bool.False }]
	second = (Rack.score_of(kot, on, Polish) ?? { words: [], all_seven: Bool.False, points: 0 }).words
	first.map(|word| word.letters) == [[{ letter: "K", points: 2, fresh: Bool.True, bonus: Plain }, { letter: "O", points: 1, fresh: Bool.True, bonus: DoubleWord }, { letter: "T", points: 2, fresh: Bool.True, bonus: Plain }]]
		and second.find_first(|word| word.word == "OO").map_ok(|word| word.letters) == Ok([{ letter: "O", points: 1, fresh: Bool.False, bonus: Plain }, { letter: "O", points: 0, fresh: Bool.True, bonus: Plain }])
		and second.find_first(|word| word.word == "ON").map_ok(|word| word.letters.map(|face| face.bonus)) == Ok([Plain, DoubleLetter])
}
