import intl.Intl
import intl.Locale
import intl.Locales
import intl.Catalog
import Rack

## Rack's two languages, and its words in each (packages/intl): English and Polish. The page starts
## in English (the static copy's HTML is rendered in it), then, once it is drawn, in the language
## the person picked before (kept on the device), else the device's own (`Browser.languages!`), the
## closer of the two Rack has. Plurals are Polish's three (`1 punkt`, `2 punkty`, `5 punktów`).
I18n := [].{

	## The languages Rack is written in, the default first. Only these are compiled in.
	supported : List(Locales.Data)
	supported = [Locales.en, Locales.pl]

	## The language a page starts in: the one picked before, if it is one of Rack's, else the closest
	## of the device's (`pl-PL` takes Polish), else English.
	start : Try(Str, [Missing, Unanswered, BadAnswer(Str)]), List(Str) -> Str
	start = |kept, device| {
		picked =
			match kept {
				Ok(tag) => tag
				Err(_) => ""
			}
		if (I18n.supported.any(|each| each.tag == picked)) picked else Intl.choose(I18n.supported, device.keep_oks(|tag| Locale.parse(tag))).tag()
	}

	## The tiles a new game starts with: the language's own, where Rack has its set.
	tiles : Intl -> Rack.Language
	tiles = |intl| if (intl.tag() == "pl") Polish else English

	## The day a game started, as the language writes it: `November 29, 2026`, `29 listopada 2026`.
	day : Intl, Rack.Finished -> Str
	day = |intl, game| intl.date(game.started.to_i64_wrap(), Long)

	## Who won a game: `Ada won with 312`, `Ada and Bo tied on 280`.
	won : Intl, Rack.Finished -> Str
	won = |intl, game| {
		winners = Rack.winners(game)
		top = Int((Rack.sheet(game).first() ?? { name: "", score: 0 }).score.to_i64_wrap())
		if winners.len() == 1 {
			intl.t("games.won", [("name", Text(Str.join_with(winners, ""))), ("score", top)])
		} else {
			intl.t("games.tied", [("names", Text(Str.join_with(winners, intl.t("games.and", [])))), ("score", top)])
		}
	}

	## Every player's final score: `Ada 312 · Bo 287`.
	line : Rack.Finished -> Str
	line = |game| Str.join_with(Rack.sheet(game).map(|each| "${each.name} ${each.score.to_str()}"), " · ")

	## Why a word can't go there, in words.
	problem : Intl, Rack.Problem -> Str
	problem = |intl, why|
		match why {
			NoTiles => intl.t("problem.no_tiles", [])
			MoreThanRack => intl.t("problem.more_than_rack", [("count", Int(Rack.rack_size.to_i64_wrap()))])
			OffBoard => intl.t("problem.off_board", [])
			Taken(square, letter) => intl.t("problem.taken", [("square", Text(square)), ("letter", Text(letter))])
			NotInLine => intl.t("problem.not_in_line", [])
			Gap => intl.t("problem.gap", [])
			NotTouching => intl.t("problem.not_touching", [])
			NotOnCentre => intl.t("problem.not_on_centre", [])
			OneLetter => intl.t("problem.one_letter", [])
			UnknownLetter(letter) => intl.t("problem.unknown", [("letter", Text(letter))])
			TooMany(letter) => intl.t("problem.too_many", [("letter", Text(letter))])
			TooManyBlanks => intl.t("problem.blanks", [])
		}

	## A tile not seen yet, in words: its letter, or `blank`.
	piece : Intl, Rack.Piece -> Str
	piece = |intl, each|
		match each {
			Letter(letter) => letter
			Blank => intl.t("unseen.blank", [])
		}

	## Rack's words, in each language.
	catalog : Catalog
	catalog = Catalog.new(
		"en",
		[
			("en", english),
			("pl", polish),
		],
	)
}

english : List((Str, Str))
english = [
	("nav.label", "Rack"),
	("nav.game", "Game"),
	("nav.games", "Games played"),
	("language", "Language"),
	("title.game", "Rack"),
	("title.games", "Games played · Rack"),
	("title.new", "New game · Rack"),
	("intro.new", "New game"),
	("intro.new.hint", "2 to 4 players, Polish or English tiles"),
	("intro.games", "Games played"),
	("intro.games.none", "None yet"),
	("intro.games.count", "{count, plural, one {# game} other {# games}}"),
	("intro.last", "Last game, {day}"),
	("intro.kept", "Everything stays on this device."),
	("new.players", "Players"),
	("new.players.count", "2 to 4"),
	("new.tiles.hint", "Each letter's points, and how many tiles it has."),
	("new.busy", "A game is in progress. Finish it, or throw it away from its menu (⋯), before starting another."),
	("new.busy.back", "Back to the game"),
	("reading", "Reading what this device keeps…"),
	("new.title", "New game"),
	("new.tiles", "The tiles"),
	("new.hint.first", "Add the players."),
	("new.hint", "Tap the players who play, or add someone new."),
	("new.known", "Players played with"),
	("new.forget", "Forget {name}"),
	("new.name", "A new player's name"),
	("new.add", "Add"),
	("new.order", "Playing"),
	("new.out", "Take {name} out of the game"),
	("new.most", "A game has at most {count} players."),
	("new.empty", "Type the new player's name first."),
	("new.taken", "That name is in the game already."),
	("new.fewest", "A game needs at least {count} players."),
	("new.start", "Start the game"),
	("board.scores", "Scores"),
	("board.whose", "{name}'s move"),
	("board.first", "Who goes first? Tap their name."),
	("board.next", "Who's next? Tap their name."),
	("board.from.none", "Tap the square the word starts on, then type the word, the board's letters too."),
	("board.from.across", "From {square}, across: type the word. Tap {square} again to go down."),
	("board.from.down", "From {square}, down: type the word. Tap {square} again to go across."),
	("board.typing.none", "The word: pick its first square on the board"),
	("board.typing.across", "The word from {square}, across"),
	("board.typing.down", "The word from {square}, down"),
	("board.blanks", "A blank? Tap its letter:"),
	("board.blank", "{letter} on {square}, a blank"),
	("board.all_seven", "all seven {points}"),
	("board.play", "Play"),
	("board.play_for", "Play for {points}"),
	("board.pass", "Pass"),
	("board.exchange", "Exchange"),
	("board.editing", "Changing move {n}, {name}'s"),
	("board.editing.hint", "The board as it was before it. Change the word (or tap another square to lay it there), then Enter keeps the change."),
	("board.keep", "Keep the change"),
	("board.keep_for", "Keep the change: {points}"),
	("board.leave", "Leave it as it was"),
	("edit.covered", "Then move {n}, {name}'s, would have a tile on {square}, which this word takes."),
	("edit.unplayable", "Then move {n}, {name}'s, couldn't be played: {why}"),
	("problem.no_tiles", "Type the word, with the letters already on the board too."),
	("problem.off_board", "The word runs off the board."),
	("problem.taken", "{square} has {letter} already: type the board's letters as they are."),
	("problem.not_in_line", "The tiles aren't in one line."),
	("problem.gap", "There's an empty square in the word."),
	("problem.not_touching", "The word doesn't touch the tiles on the board."),
	("problem.not_on_centre", "The first word goes over the centre square, H8."),
	("problem.one_letter", "A word has two letters at least."),
	("problem.unknown", "{letter} isn't a letter of this set."),
	("problem.too_many", "The set has no more {letter}: tap it, it must be a blank."),
	("problem.blanks", "There are only two blanks."),
	("problem.more_than_rack", "A move lays {count} tiles at most: a rack holds no more."),
	("end.title", "The end"),
	("end.hint", "The letters left on each rack (? for a blank). Whoever has none went out, and gets everyone else's."),
	("end.none", "none"),
	("end.finish", "Finish the game"),
	("end.back", "Back to the game"),
	("quit.ask", "Throw this game away? It won't be kept with the games played."),
	("quit.yes", "Throw it away"),
	("quit.no", "Keep playing"),
	("unseen", "Letters not seen yet: {count}"),
	("unseen.label", "Letters not seen yet, with how many of each"),
	("unseen.blank", "blank"),
	("moves", "Moves"),
	("moves.none", "No moves yet."),
	("moves.label", "Moves, the newest first"),
	("moves.pass", "pass"),
	("moves.exchange", "exchange"),
	("moves.edit", "Change move {n}: {name}, {what}"),
	("undo", "Undo the last move"),
	("end", "End the game"),
	("quit", "Throw it away"),
	("menu", "Game options"),
	("grid.label", "The board"),
	("grid.dl", "double letter"),
	("grid.tl", "triple letter"),
	("grid.dw", "double word"),
	("grid.tw", "triple word"),
	("grid.centre", "centre, double word"),
	("grid.empty", "empty"),
	("grid.tile", "{letter}, {points, plural, one {# point} other {# points}}"),
	("grid.blank", "{letter}, a blank"),
	("grid.new", ", being laid"),
	("grid.last", ", the last move"),
	("grid.start.across", ", the word starts here, across"),
	("grid.start.down", ", the word starts here, down"),
	("grid.next", ", the next letter goes here"),
	("grid.short.dl", "2L"),
	("grid.short.tl", "3L"),
	("grid.short.dw", "2W"),
	("grid.short.tw", "3W"),
	("games.title", "Games played"),
	("games.none", "None yet: a game shows here once it is finished."),
	("games.won", "{name} won with {score}"),
	("games.tied", "{names} tied on {score}"),
	("games.and", " and "),
	("games.all", "All games played"),
	("games.of", "The game of {day}"),
	("games.player", "Player"),
	("games.left", "Left on the rack"),
	("games.score", "Score"),
	("games.out", "{name} (went out)"),
	("games.winner", "won"),
	("games.left.none", "none"),
	("games.replay", "The board, move by move"),
	("games.before", "Before the first move"),
	("games.step", "Move {n} of {count}: {name}, {made}"),
	("games.first", "First"),
	("games.back", "Back"),
	("games.next", "Next"),
	("games.last", "Last"),
	("games.round", "Round"),
	("games.also", "(and {words})"),
	("games.forget", "Forget this game"),
	("lost.title", "Nothing here"),
	("lost.wrong", "Something went wrong"),
	("lost.hint", "Rack has two places: the game, and the games played."),
	("lost.back", "To the game"),
]

polish : List((Str, Str))
polish = [
	("nav.label", "Rack"),
	("nav.game", "Gra"),
	("nav.games", "Rozegrane gry"),
	("language", "Język"),
	("title.game", "Rack"),
	("title.games", "Rozegrane gry · Rack"),
	("title.new", "Nowa gra · Rack"),
	("intro.new", "Nowa gra"),
	("intro.new.hint", "2–4 graczy, polskie albo angielskie płytki"),
	("intro.games", "Rozegrane gry"),
	("intro.games.none", "Jeszcze żadnej"),
	("intro.games.count", "{count, plural, one {# gra} few {# gry} many {# gier} other {# gry}}"),
	("intro.last", "Ostatnia gra, {day}"),
	("intro.kept", "Wszystko zostaje na tym urządzeniu."),
	("new.players", "Gracze"),
	("new.players.count", "od 2 do 4"),
	("new.tiles.hint", "Punkty każdej litery i liczba jej płytek."),
	("new.busy", "Trwa gra. Zakończ ją albo porzuć w jej menu (⋯), zanim zaczniesz następną."),
	("new.busy.back", "Wróć do gry"),
	("reading", "Wczytuję to, co zapisano na urządzeniu…"),
	("new.title", "Nowa gra"),
	("new.tiles", "Płytki"),
	("new.hint.first", "Dodaj graczy."),
	("new.hint", "Stuknij graczy, którzy grają, albo dodaj kogoś nowego."),
	("new.known", "Gracze z poprzednich gier"),
	("new.forget", "Zapomnij gracza {name}"),
	("new.name", "Imię nowego gracza"),
	("new.add", "Dodaj"),
	("new.order", "Grają"),
	("new.out", "Usuń gracza {name} z gry"),
	("new.most", "W grze może być najwyżej {count} graczy."),
	("new.empty", "Najpierw wpisz imię nowego gracza."),
	("new.taken", "To imię już jest w grze."),
	("new.fewest", "Do gry potrzeba co najmniej {count} graczy."),
	("new.start", "Zacznij grę"),
	("board.scores", "Wyniki"),
	("board.whose", "Ruch: {name}"),
	("board.first", "Kto zaczyna? Stuknij imię."),
	("board.next", "Kto teraz? Stuknij imię."),
	("board.from.none", "Stuknij pole, od którego zaczyna się słowo, i wpisz je razem z literami, które już leżą na planszy."),
	("board.from.across", "Od {square}, poziomo: wpisz słowo. Stuknij {square} jeszcze raz, by iść pionowo."),
	("board.from.down", "Od {square}, pionowo: wpisz słowo. Stuknij {square} jeszcze raz, by iść poziomo."),
	("board.typing.none", "Słowo: wybierz jego pierwsze pole na planszy"),
	("board.typing.across", "Słowo od {square}, poziomo"),
	("board.typing.down", "Słowo od {square}, pionowo"),
	("board.blanks", "Blank? Stuknij jego literę:"),
	("board.blank", "{letter} na {square}, blank"),
	("board.all_seven", "wszystkie siedem {points}"),
	("board.play", "Zagraj"),
	("board.play_for", "Zagraj za {points}"),
	("board.pass", "Pas"),
	("board.exchange", "Wymiana"),
	("board.editing", "Poprawiasz ruch {n} ({name})"),
	("board.editing.hint", "Plansza sprzed tego ruchu. Popraw słowo (albo stuknij inne pole, by ułożyć je tam) i naciśnij Enter, by zapisać zmianę."),
	("board.keep", "Zapisz zmianę"),
	("board.keep_for", "Zapisz zmianę: {points}"),
	("board.leave", "Zostaw bez zmian"),
	("edit.covered", "Wtedy ruch {n} ({name}) miałby płytkę na {square}, a to pole zajmuje to słowo."),
	("edit.unplayable", "Wtedy ruchu {n} ({name}) nie dałoby się zagrać: {why}"),
	("problem.no_tiles", "Wpisz słowo razem z literami, które już leżą na planszy."),
	("problem.off_board", "Słowo wychodzi poza planszę."),
	("problem.taken", "Na {square} leży już {letter}: wpisz litery z planszy tak, jak leżą."),
	("problem.not_in_line", "Płytki nie leżą w jednej linii."),
	("problem.gap", "W słowie jest puste pole."),
	("problem.not_touching", "Słowo nie styka się z płytkami na planszy."),
	("problem.not_on_centre", "Pierwsze słowo musi przechodzić przez środkowe pole, H8."),
	("problem.one_letter", "Słowo ma co najmniej dwie litery."),
	("problem.unknown", "Litery {letter} nie ma w tym zestawie."),
	("problem.too_many", "W zestawie nie ma więcej płytek {letter}: stuknij ją, to musi być blank."),
	("problem.blanks", "Są tylko dwa blanki."),
	("problem.more_than_rack", "W jednym ruchu kładzie się najwyżej {count} płytek: tyle mieści stojak."),
	("end.title", "Koniec gry"),
	("end.hint", "Litery, które zostały na stojakach (? to blank). Kto nie ma żadnej, skończył grę i dostaje punkty pozostałych."),
	("end.none", "brak"),
	("end.finish", "Zapisz wynik"),
	("end.back", "Wróć do gry"),
	("quit.ask", "Porzucić tę grę? Nie trafi do rozegranych gier."),
	("quit.yes", "Porzuć"),
	("quit.no", "Graj dalej"),
	("unseen", "Jeszcze niewidziane litery: {count}"),
	("unseen.label", "Jeszcze niewidziane litery i ile ich zostało"),
	("unseen.blank", "blank"),
	("moves", "Ruchy"),
	("moves.none", "Jeszcze nie było ruchów."),
	("moves.label", "Ruchy, od najnowszego"),
	("moves.pass", "pas"),
	("moves.exchange", "wymiana"),
	("moves.edit", "Popraw ruch {n}: {name}, {what}"),
	("undo", "Cofnij ostatni ruch"),
	("end", "Zakończ grę"),
	("quit", "Porzuć grę"),
	("menu", "Opcje gry"),
	("grid.label", "Plansza"),
	("grid.dl", "podwójna premia literowa"),
	("grid.tl", "potrójna premia literowa"),
	("grid.dw", "podwójna premia słowna"),
	("grid.tw", "potrójna premia słowna"),
	("grid.centre", "środek, podwójna premia słowna"),
	("grid.empty", "puste"),
	("grid.tile", "{letter}, {points, plural, one {# punkt} few {# punkty} many {# punktów} other {# punktu}}"),
	("grid.blank", "{letter}, blank"),
	("grid.new", ", układana"),
	("grid.last", ", ostatni ruch"),
	("grid.start.across", ", tu zaczyna się słowo, poziomo"),
	("grid.start.down", ", tu zaczyna się słowo, pionowo"),
	("grid.next", ", tu trafi następna litera"),
	("grid.short.dl", "2L"),
	("grid.short.tl", "3L"),
	("grid.short.dw", "2S"),
	("grid.short.tw", "3S"),
	("games.title", "Rozegrane gry"),
	("games.none", "Jeszcze żadnej: gra pojawi się tu, gdy się skończy."),
	("games.won", "Wygrywa {name}: {score}"),
	("games.tied", "Remis: {names}, po {score}"),
	("games.and", " i "),
	("games.all", "Wszystkie rozegrane gry"),
	("games.of", "Gra z {day}"),
	("games.player", "Gracz"),
	("games.left", "Zostało na stojaku"),
	("games.score", "Wynik"),
	("games.out", "{name} (pusty stojak)"),
	("games.winner", "wygrywa"),
	("games.left.none", "brak"),
	("games.replay", "Plansza, ruch po ruchu"),
	("games.before", "Przed pierwszym ruchem"),
	("games.step", "Ruch {n} z {count}: {name}, {made}"),
	("games.first", "Początek"),
	("games.back", "Wstecz"),
	("games.next", "Dalej"),
	("games.last", "Koniec"),
	("games.round", "Runda"),
	("games.also", "(oraz {words})"),
	("games.forget", "Zapomnij tę grę"),
	("lost.title", "Nic tu nie ma"),
	("lost.wrong", "Coś poszło nie tak"),
	("lost.hint", "Rack ma dwa miejsca: grę i rozegrane gry."),
	("lost.back", "Do gry"),
]

# Every key in both languages, every message readable.
expect I18n.catalog.problems() == []

expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [("letter", Text("K")), ("points", Int(2))]) == "K, 2 punkty"
expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [("letter", Text("Ź")), ("points", Int(9))]) == "Ź, 9 punktów"
expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [("letter", Text("A")), ("points", Int(1))]) == "A, 1 punkt"
expect Intl.for_tag(I18n.supported, "en").with_catalog(I18n.catalog).t("grid.tile", [("letter", Text("A")), ("points", Int(1))]) == "A, 1 point"

expect I18n.start(Ok("pl"), ["en-US"]) == "pl"
expect I18n.start(Err(Missing), ["pl-PL", "en"]) == "pl"
expect I18n.start(Err(Missing), ["de-DE"]) == "en"
expect I18n.start(Ok("xx"), ["en-GB"]) == "en"

# How many games, in each language's plural.
expect {
	in_english = Intl.for_tag(I18n.supported, "en").with_catalog(I18n.catalog)
	in_polish = Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog)
	in_english.t("intro.games.count", [("count", Int(1))]) == "1 game"
		and in_polish.t("intro.games.count", [("count", Int(3))]) == "3 gry"
		and in_polish.t("intro.games.count", [("count", Int(5))]) == "5 gier"
}
