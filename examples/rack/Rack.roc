## Rack's rules, pure, the same in a browser, on a phone and in the server's render: the moves of a
## game, each player's score, whose turn it is, how a game ends, and the players remembered. The
## pages keep the state in signals that keep themselves on the device (packages/local); nothing
## here reads or writes anything.
##
## Every type here is a plain record or tag union, so `Local.signal!` can keep it as JSON and
## signals can compare it.
Rack := [].{

	## A move: whose turn it was (the player's place in the game, from 0), the points the word made
	## (0 for a pass or an exchange), and whether all seven tiles went down (`bonus` more).
	Move : { player : U64, points : U64, seven : Bool }

	## A game in progress: when it started (`Time.now_millis!`'s, also its id), the players in the
	## order they play, and the moves so far, oldest first.
	Game : { started : U64, players : List(Str), moves : List(Rack.Move) }

	## What the game page holds: no game, or one in progress.
	Table : [Idle, Playing(Rack.Game)]

	## A game finished: the game's moves, when it ended, each player's leftover tiles in points (in
	## the players' order), and who went out (the player with no tiles left), if anyone did.
	Finished : { started : U64, ended : U64, players : List(Str), moves : List(Rack.Move), left : List(U64), out : [Nobody, Player(U64)] }

	## A player's line on a score sheet: their name and score.
	Line : { name : Str, score : I64 }

	## What a device starts with: no players remembered, no game, no game finished.
	nobody : List(Str)
	nobody = []

	idle : Rack.Table
	idle = Idle

	no_games : List(Rack.Finished)
	no_games = []

	## The fewest and the most players a game has.
	fewest : U64
	fewest = 2

	most : U64
	most = 4

	## What using all seven tiles in one move adds, in every language's rules.
	bonus : U64
	bonus = 50

	## A new game, started at `now`, with `players` in the order they play.
	start : List(Str), U64 -> Rack.Game
	start = |players, now| { started: now, players: players, moves: [] }

	## A move's worth: its points, and the bonus when all seven tiles went down.
	worth : Rack.Move -> U64
	worth = |move| move.points + (if (move.seven) Rack.bonus else 0)

	## Each player's score from the moves, in the players' order.
	scores : List(Str), List(Rack.Move) -> List(I64)
	scores = |players, moves| {
		players.map_with_index(
			|_, at| moves.fold(0.I64, |sum, move| if (move.player == at) sum + Rack.worth(move).to_i64_wrap() else sum),
		)
	}

	## Whose turn it is: the next player after the last move's, the first when there are none.
	turn : Rack.Game -> U64
	turn = |game|
		if game.players.is_empty() {
			0
		} else {
			game.moves.len() % game.players.len()
		}

	## The game with a move for whoever's turn it is.
	play : Rack.Game, U64, Bool -> Rack.Game
	play = |game, points, seven| { ..game, moves: game.moves.append({ player: Rack.turn(game), points: points, seven: seven }) }

	## The game without its last move.
	undo : Rack.Game -> Rack.Game
	undo = |game| { ..game, moves: game.moves.drop_last(1) }

	## The game with the move at `at` (from 0, oldest first) given new points; the same game when
	## there is no move there.
	fix : Rack.Game, U64, U64, Bool -> Rack.Game
	fix = |game, at, points, seven| {
		..game,
		moves: game.moves.map_with_index(|move, index| if (index == at) { ..move, points: points, seven: seven } else move),
	}

	## The game finished at `now`: each player's leftover tiles, in points, and who went out.
	finish : Rack.Game, U64, List(U64), [Nobody, Player(U64)] -> Rack.Finished
	finish = |game, now, left, out| {
		started: game.started,
		ended: now,
		players: game.players,
		moves: game.moves,
		left: game.players.map_with_index(|_, at| if (out == Player(at)) 0 else left.get(at) ?? 0),
		out: out,
	}

	## A finished game's scores: each player's moves, less their leftover tiles; the player who went
	## out also gets everyone else's leftovers.
	final : Rack.Finished -> List(I64)
	final = |game| {
		others = game.left.fold(0.U64, |sum, each| sum + each).to_i64_wrap()
		Rack.scores(game.players, game.moves).map_with_index(
			|score, at| {
				leftover = (game.left.get(at) ?? 0).to_i64_wrap()
				if (game.out == Player(at)) score + others else score - leftover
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

	## Points as typed: a whole number from 0, `Err(NotPoints)` otherwise.
	read_points : Str -> Try(U64, [NotPoints])
	read_points = |typed|
		match U64.from_str(typed.trim()) {
			Ok(n) => Ok(n)
			Err(_) => Err(NotPoints)
		}

	## A day as `2026-11-29`, from a moment in milliseconds since 1970 (UTC).
	day : U64 -> Str
	day = |millis| {
		# Howard Hinnant's days_from_civil, backwards (civil_from_days).
		z = (millis // 86_400_000).to_i64_wrap() + 719_468
		era = z // 146_097
		doe = z - era * 146_097
		yoe = (doe - doe // 1_460 + doe // 36_524 - doe // 146_096) // 365
		doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		mp = (5 * doy + 2) // 153
		d = doy - (153 * mp + 2) // 5 + 1
		m = if (mp < 10) mp + 3 else mp - 9
		y = yoe + era * 400 + (if (m <= 2) 1 else 0)
		"${y.to_str()}-${two(m)}-${two(d)}"
	}
}

two : I64 -> Str
two = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

## A game with moves played, for the tests.
played : Rack.Game, List((U64, Bool)) -> Rack.Game
played = |game, moves| moves.fold(game, |so_far, (points, seven)| Rack.play(so_far, points, seven))

expect Rack.worth({ player: 0, points: 12, seven: Bool.False }) == 12
expect Rack.worth({ player: 0, points: 12, seven: Bool.True }) == 62

expect {
	game = played(Rack.start(["Ada", "Bo"], 1), [(10, Bool.False), (7, Bool.False), (20, Bool.True)])
	Rack.scores(game.players, game.moves) == [80, 7] and Rack.turn(game) == 1
}

expect {
	game = Rack.undo(played(Rack.start(["Ada", "Bo", "Cy"], 1), [(10, Bool.False), (0, Bool.False)]))
	Rack.turn(game) == 1 and game.moves.len() == 1
}

expect {
	game = Rack.fix(played(Rack.start(["Ada", "Bo"], 1), [(10, Bool.False), (7, Bool.False)]), 0, 15, Bool.False)
	Rack.scores(game.players, game.moves) == [15, 7]
}

# Ada went out; Bo had 6 points of tiles left and Cy 4: Ada gets 10, Bo loses 6, Cy loses 4.
expect {
	game = played(Rack.start(["Ada", "Bo", "Cy"], 1), [(30, Bool.False), (40, Bool.False), (20, Bool.False)])
	finished = Rack.finish(game, 2, [9, 6, 4], Player(0))
	Rack.final(finished) == [40, 34, 16] and finished.left == [0, 6, 4]
}

# Nobody went out (the game ended on passes): everyone loses their own leftovers.
expect {
	game = played(Rack.start(["Ada", "Bo"], 1), [(30, Bool.False), (40, Bool.False)])
	Rack.final(Rack.finish(game, 2, [5, 3], Nobody)) == [25, 37]
}

expect {
	game = played(Rack.start(["Ada", "Bo"], 1), [(30, Bool.False), (30, Bool.False)])
	Rack.winners(Rack.finish(game, 2, [0, 0], Nobody)) == ["Ada", "Bo"]
}

expect {
	game = played(Rack.start(["Ada", "Bo"], 1), [(10, Bool.False), (30, Bool.False)])
	sheet = Rack.sheet(Rack.finish(game, 2, [0, 0], Nobody))
	sheet.map(|line| line.name) == ["Bo", "Ada"]
}

expect Rack.remember(["Cy", "Ada", "Dee"], ["Ada", "Bo"]) == ["Ada", "Bo", "Cy", "Dee"]

expect Rack.read_name("  Ada ", []) == Ok("Ada")
expect Rack.read_name("   ", []) == Err(Empty)
expect Rack.read_name("Ada", ["Ada"]) == Err(Taken)

expect Rack.read_points(" 42 ") == Ok(42)
expect Rack.read_points("-3") == Err(NotPoints)
expect Rack.read_points("") == Err(NotPoints)

expect Rack.day(0) == "1970-01-01"
expect Rack.day(1_795_910_400_000) == "2026-11-29"
expect Rack.day(951_782_400_000) == "2000-02-29"
