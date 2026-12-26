import intl.Intl
import intl.Locales
import intl.Catalog
import Rack

## Rack's two languages, and its words in each (packages/intl): English and Polish. The page starts
## in English (the static copy's HTML is rendered in it), then, once it is drawn, in the language
## the person picked before (kept on the device), else the device's own (`Browser.languages!`), the
## closer of the two Rack has: intl's `Language.device_store!`, in the layout. Plurals are Polish's
## three (`1 punkt`, `2 punkty`, `5 punktów`).
I18n := [].{

	## The languages Rack is written in, the default first. Only these are compiled in.
	supported : List(Locales.Data)
	supported = [Locales.en, Locales.pl]

	## The tiles a new game starts with: the language's own, where Rack has its set.
	tiles : Intl -> Rack.Language
	tiles = |intl| if (intl.tag() == "pl") Polish else English

	## The tag of the other of the two languages: what the header's flag changes to.
	other : Intl -> Str
	other = |intl| if (intl.tag() == "pl") "en" else "pl"

	## The day a game started, as the language writes it: `November 29, 2026`, `29 listopada 2026`.
	day : Intl, Rack.Finished -> Str
	day = |intl, game| intl.date(game.started, Long)

	## Who won a game: `Ada won with 312`, `Ada and Bo tied on 280`.
	won : Intl, Rack.Finished -> Str
	won = |intl, game| {
		winners = Rack.winners(game)
		top = Int((Rack.sheet(game).first() ?? { name: "", score: 0 }).score.to_i64_wrap())
		if winners.len() == 1 {
			intl.t("games.won", [{ name: "name", value: Text(Str.join_with(winners, "")) }, { name: "score", value: top }])
		} else {
			intl.t("games.tied", [{ name: "names", value: Text(Str.join_with(winners, intl.t("games.and", []))) }, { name: "score", value: top }])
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
			MoreThanRack => intl.t("problem.more_than_rack", [{ name: "count", value: Int(Rack.rack_size.to_i64_wrap()) }])
			OffBoard => intl.t("problem.off_board", [])
			Taken(square, letter) => intl.t("problem.taken", [{ name: "square", value: Text(square) }, { name: "letter", value: Text(letter) }])
			NotInLine => intl.t("problem.not_in_line", [])
			Gap => intl.t("problem.gap", [])
			NotTouching => intl.t("problem.not_touching", [])
			NotOnCentre => intl.t("problem.not_on_centre", [])
			OneLetter => intl.t("problem.one_letter", [])
			UnknownLetter(letter) => intl.t("problem.unknown", [{ name: "letter", value: Text(letter) }])
			TooMany(letter) => intl.t("problem.too_many", [{ name: "letter", value: Text(letter) }])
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
			{ locale: "en", messages: english },
			{ locale: "pl", messages: polish },
		],
	)
}

english : List({ name : Str, value : Str })
english = [
	{ name: "nav.game", value: "Game" },
	{ name: "nav.games", value: "Games played" },
	{ name: "language.switch", value: "Language: English. Change to Polish" },
	{ name: "title.game", value: "Rack" },
	{ name: "title.games", value: "Games played · Rack" },
	{ name: "title.new", value: "New game · Rack" },
	{ name: "intro.about", value: "Lay the words. Rack counts the points." },
	{ name: "intro.new", value: "New game" },
	{ name: "intro.new.hint", value: "2 to 4 players, Polish or English tiles" },
	{ name: "intro.games", value: "Games played" },
	{ name: "intro.games.none", value: "None yet" },
	{ name: "intro.games.count", value: "{count, plural, one {# game} other {# games}}" },
	{ name: "intro.last", value: "Last game, {day}" },
	{ name: "intro.kept", value: "Everything stays on this device." },
	{ name: "intro.apk", value: "Download the Android app (APK)" },
	{ name: "intro.apk.code", value: "Code of the Android app's address" },
	{ name: "intro.apk.scan", value: "Or scan it with your phone." },
	{ name: "intro.newer", value: "A new version of Rack is ready." },
	{ name: "intro.newer.restart", value: "Restart" },
	{ name: "intro.install", value: "A new version of Rack is out. Install it over this one: your games stay." },
	{ name: "intro.install.get", value: "Download" },
	{ name: "new.players", value: "Players" },
	{ name: "new.players.count", value: "2 to 4" },
	{ name: "new.tiles.hint", value: "Each letter's points, and how many tiles it has." },
	{ name: "new.busy", value: "A game is in progress. Finish it, or throw it away from its menu (⋯), before starting another." },
	{ name: "new.busy.back", value: "Back to the game" },
	{ name: "new.title", value: "New game" },
	{ name: "new.tiles", value: "The tiles" },
	{ name: "new.hint.first", value: "Add the players." },
	{ name: "new.hint", value: "Tap the players who play, or add someone new." },
	{ name: "new.known", value: "Players played with" },
	{ name: "new.forget", value: "Forget {name}" },
	{ name: "new.name", value: "A new player's name" },
	{ name: "new.add", value: "Add" },
	{ name: "new.order", value: "Playing" },
	{ name: "new.out", value: "Take {name} out of the game" },
	{ name: "new.most", value: "A game has at most {count} players." },
	{ name: "new.empty", value: "Type the new player's name first." },
	{ name: "new.taken", value: "That name is in the game already." },
	{ name: "new.fewest", value: "A game needs at least {count} players." },
	{ name: "new.start", value: "Start the game" },
	{ name: "board.scores", value: "Scores" },
	{ name: "board.whose", value: "{name}'s move" },
	{ name: "board.first", value: "Who goes first? Tap their name." },
	{ name: "board.next", value: "Who's next? Tap their name." },
	{ name: "board.from.none", value: "Tap the square the word starts on, then type the word, the board's letters too." },
	{ name: "board.from.across", value: "From {square}, across: type the word. Tap {square} again to go down." },
	{ name: "board.from.down", value: "From {square}, down: type the word. Tap {square} again to go across." },
	{ name: "board.typing.none", value: "The word: pick its first square on the board" },
	{ name: "board.typing.across", value: "The word from {square}, across" },
	{ name: "board.typing.down", value: "The word from {square}, down" },
	{ name: "board.blanks", value: "A blank? Tap its letter:" },
	{ name: "board.blank", value: "{letter} on {square}, a blank" },
	{ name: "board.all_seven", value: "all seven {points}" },
	{ name: "board.play", value: "Play" },
	{ name: "board.play_for", value: "Play for {points}" },
	{ name: "board.pass", value: "Pass" },
	{ name: "board.exchange", value: "Exchange" },
	{ name: "board.editing", value: "Changing move {n}, {name}'s" },
	{ name: "board.editing.hint", value: "The board as it was before it. Change the word (or tap another square to lay it there), then Enter keeps the change." },
	{ name: "board.keep", value: "Keep the change" },
	{ name: "board.keep_for", value: "Keep the change: {points}" },
	{ name: "board.leave", value: "Leave it as it was" },
	{ name: "edit.covered", value: "Then move {n}, {name}'s, would have a tile on {square}, which this word takes." },
	{ name: "edit.unplayable", value: "Then move {n}, {name}'s, couldn't be played: {why}" },
	{ name: "problem.no_tiles", value: "Type the word, with the letters already on the board too." },
	{ name: "problem.off_board", value: "The word runs off the board." },
	{ name: "problem.taken", value: "{square} has {letter} already: type the board's letters as they are." },
	{ name: "problem.not_in_line", value: "The tiles aren't in one line." },
	{ name: "problem.gap", value: "There's an empty square in the word." },
	{ name: "problem.not_touching", value: "The word doesn't touch the tiles on the board." },
	{ name: "problem.not_on_centre", value: "The first word goes over the centre square, H8." },
	{ name: "problem.one_letter", value: "A word has two letters at least." },
	{ name: "problem.unknown", value: "{letter} isn't a letter of this set." },
	{ name: "problem.too_many", value: "The set has no more {letter}: tap it, it must be a blank." },
	{ name: "problem.blanks", value: "There are only two blanks." },
	{ name: "problem.more_than_rack", value: "A move lays {count} tiles at most: a rack holds no more." },
	{ name: "end.title", value: "The end" },
	{ name: "end.hint", value: "The letters left on each rack (? for a blank). Whoever has none went out, and gets everyone else's." },
	{ name: "end.none", value: "none" },
	{ name: "end.finish", value: "Finish the game" },
	{ name: "end.back", value: "Back to the game" },
	{ name: "quit.ask", value: "Throw this game away? It won't be kept with the games played." },
	{ name: "quit.yes", value: "Throw it away" },
	{ name: "quit.no", value: "Keep playing" },
	{ name: "unseen", value: "Letters not seen yet: {count}" },
	{ name: "unseen.label", value: "Letters not seen yet, with how many of each" },
	{ name: "unseen.blank", value: "blank" },
	{ name: "moves", value: "Moves" },
	{ name: "moves.none", value: "No moves yet." },
	{ name: "moves.label", value: "Moves, the newest first" },
	{ name: "moves.pass", value: "pass" },
	{ name: "moves.exchange", value: "exchange" },
	{ name: "moves.edit", value: "Change move {n}: {name}, {what}" },
	{ name: "undo", value: "Undo the last move" },
	{ name: "end", value: "End the game" },
	{ name: "quit", value: "Throw it away" },
	{ name: "menu", value: "Game options" },
	{ name: "grid.label", value: "The board" },
	{ name: "grid.dl", value: "double letter" },
	{ name: "grid.tl", value: "triple letter" },
	{ name: "grid.dw", value: "double word" },
	{ name: "grid.tw", value: "triple word" },
	{ name: "grid.centre", value: "centre, double word" },
	{ name: "grid.empty", value: "empty" },
	{ name: "grid.tile", value: "{letter}, {points, plural, one {# point} other {# points}}" },
	{ name: "grid.blank", value: "{letter}, a blank" },
	{ name: "grid.new", value: ", being laid" },
	{ name: "grid.last", value: ", the last move" },
	{ name: "grid.start.across", value: ", the word starts here, across" },
	{ name: "grid.start.down", value: ", the word starts here, down" },
	{ name: "grid.next", value: ", the next letter goes here" },
	{ name: "grid.short.dl", value: "2L" },
	{ name: "grid.short.tl", value: "3L" },
	{ name: "grid.short.dw", value: "2W" },
	{ name: "grid.short.tw", value: "3W" },
	{ name: "games.title", value: "Games played" },
	{ name: "games.none", value: "None yet: a game shows here once it is finished." },
	{ name: "games.older", value: "Older games" },
	{ name: "games.won", value: "{name} won with {score}" },
	{ name: "games.tied", value: "{names} tied on {score}" },
	{ name: "games.and", value: " and " },
	{ name: "games.all", value: "All games played" },
	{ name: "games.of", value: "The game of {day}" },
	{ name: "games.player", value: "Player" },
	{ name: "games.left", value: "Left on the rack" },
	{ name: "games.score", value: "Score" },
	{ name: "games.out", value: "{name} (went out)" },
	{ name: "games.winner", value: "won" },
	{ name: "games.left.none", value: "none" },
	{ name: "games.replay", value: "The board, move by move" },
	{ name: "games.before", value: "Before the first move" },
	{ name: "games.step", value: "Move {n} of {count}: {name}, {made}" },
	{ name: "games.first", value: "First" },
	{ name: "games.back", value: "Back" },
	{ name: "games.next", value: "Next" },
	{ name: "games.last", value: "Last" },
	{ name: "games.round", value: "Round" },
	{ name: "games.also", value: "(and {words})" },
	{ name: "games.forget", value: "Forget this game" },
	{ name: "lost.title", value: "Nothing here" },
	{ name: "lost.wrong", value: "Something went wrong" },
	{ name: "lost.hint", value: "Rack has two places: the game, and the games played." },
	{ name: "lost.back", value: "To the game" },
]

polish : List({ name : Str, value : Str })
polish = [
	{ name: "nav.game", value: "Gra" },
	{ name: "nav.games", value: "Rozegrane gry" },
	{ name: "language.switch", value: "Język: polski. Zmień na angielski" },
	{ name: "title.game", value: "Rack" },
	{ name: "title.games", value: "Rozegrane gry · Rack" },
	{ name: "title.new", value: "Nowa gra · Rack" },
	{ name: "intro.about", value: "Wy układacie słowa, Rack liczy punkty." },
	{ name: "intro.new", value: "Nowa gra" },
	{ name: "intro.new.hint", value: "2–4 graczy, polskie albo angielskie płytki" },
	{ name: "intro.games", value: "Rozegrane gry" },
	{ name: "intro.games.none", value: "Jeszcze żadnej" },
	{ name: "intro.games.count", value: "{count, plural, one {# gra} few {# gry} many {# gier} other {# gry}}" },
	{ name: "intro.last", value: "Ostatnia gra, {day}" },
	{ name: "intro.kept", value: "Wszystko zostaje na tym urządzeniu." },
	{ name: "intro.apk", value: "Pobierz aplikację na Androida (APK)" },
	{ name: "intro.apk.code", value: "Kod z adresem aplikacji na Androida" },
	{ name: "intro.apk.scan", value: "Albo zeskanuj kod telefonem." },
	{ name: "intro.newer", value: "Nowa wersja Racka jest gotowa." },
	{ name: "intro.newer.restart", value: "Uruchom ponownie" },
	{ name: "intro.install", value: "Jest nowa wersja Racka. Zainstaluj ją na tej: gry zostaną." },
	{ name: "intro.install.get", value: "Pobierz" },
	{ name: "new.players", value: "Gracze" },
	{ name: "new.players.count", value: "od 2 do 4" },
	{ name: "new.tiles.hint", value: "Punkty każdej litery i liczba jej płytek." },
	{ name: "new.busy", value: "Trwa gra. Zakończ ją albo porzuć w jej menu (⋯), zanim zaczniesz następną." },
	{ name: "new.busy.back", value: "Wróć do gry" },
	{ name: "new.title", value: "Nowa gra" },
	{ name: "new.tiles", value: "Płytki" },
	{ name: "new.hint.first", value: "Dodaj graczy." },
	{ name: "new.hint", value: "Stuknij graczy, którzy grają, albo dodaj kogoś nowego." },
	{ name: "new.known", value: "Gracze z poprzednich gier" },
	{ name: "new.forget", value: "Zapomnij gracza {name}" },
	{ name: "new.name", value: "Imię nowego gracza" },
	{ name: "new.add", value: "Dodaj" },
	{ name: "new.order", value: "Grają" },
	{ name: "new.out", value: "Usuń gracza {name} z gry" },
	{ name: "new.most", value: "W grze może być najwyżej {count} graczy." },
	{ name: "new.empty", value: "Najpierw wpisz imię nowego gracza." },
	{ name: "new.taken", value: "To imię już jest w grze." },
	{ name: "new.fewest", value: "Do gry potrzeba co najmniej {count} graczy." },
	{ name: "new.start", value: "Zacznij grę" },
	{ name: "board.scores", value: "Wyniki" },
	{ name: "board.whose", value: "Ruch: {name}" },
	{ name: "board.first", value: "Kto zaczyna? Stuknij imię." },
	{ name: "board.next", value: "Kto teraz? Stuknij imię." },
	{ name: "board.from.none", value: "Stuknij pole, od którego zaczyna się słowo, i wpisz je razem z literami, które już leżą na planszy." },
	{ name: "board.from.across", value: "Od {square}, poziomo: wpisz słowo. Stuknij {square} jeszcze raz, by iść pionowo." },
	{ name: "board.from.down", value: "Od {square}, pionowo: wpisz słowo. Stuknij {square} jeszcze raz, by iść poziomo." },
	{ name: "board.typing.none", value: "Słowo: wybierz jego pierwsze pole na planszy" },
	{ name: "board.typing.across", value: "Słowo od {square}, poziomo" },
	{ name: "board.typing.down", value: "Słowo od {square}, pionowo" },
	{ name: "board.blanks", value: "Blank? Stuknij jego literę:" },
	{ name: "board.blank", value: "{letter} na {square}, blank" },
	{ name: "board.all_seven", value: "wszystkie siedem {points}" },
	{ name: "board.play", value: "Zagraj" },
	{ name: "board.play_for", value: "Zagraj za {points}" },
	{ name: "board.pass", value: "Pas" },
	{ name: "board.exchange", value: "Wymiana" },
	{ name: "board.editing", value: "Poprawiasz ruch {n} ({name})" },
	{ name: "board.editing.hint", value: "Plansza sprzed tego ruchu. Popraw słowo (albo stuknij inne pole, by ułożyć je tam) i naciśnij Enter, by zapisać zmianę." },
	{ name: "board.keep", value: "Zapisz zmianę" },
	{ name: "board.keep_for", value: "Zapisz zmianę: {points}" },
	{ name: "board.leave", value: "Zostaw bez zmian" },
	{ name: "edit.covered", value: "Wtedy ruch {n} ({name}) miałby płytkę na {square}, a to pole zajmuje to słowo." },
	{ name: "edit.unplayable", value: "Wtedy ruchu {n} ({name}) nie dałoby się zagrać: {why}" },
	{ name: "problem.no_tiles", value: "Wpisz słowo razem z literami, które już leżą na planszy." },
	{ name: "problem.off_board", value: "Słowo wychodzi poza planszę." },
	{ name: "problem.taken", value: "Na {square} leży już {letter}: wpisz litery z planszy tak, jak leżą." },
	{ name: "problem.not_in_line", value: "Płytki nie leżą w jednej linii." },
	{ name: "problem.gap", value: "W słowie jest puste pole." },
	{ name: "problem.not_touching", value: "Słowo nie styka się z płytkami na planszy." },
	{ name: "problem.not_on_centre", value: "Pierwsze słowo musi przechodzić przez środkowe pole, H8." },
	{ name: "problem.one_letter", value: "Słowo ma co najmniej dwie litery." },
	{ name: "problem.unknown", value: "Litery {letter} nie ma w tym zestawie." },
	{ name: "problem.too_many", value: "W zestawie nie ma więcej płytek {letter}: stuknij ją, to musi być blank." },
	{ name: "problem.blanks", value: "Są tylko dwa blanki." },
	{ name: "problem.more_than_rack", value: "W jednym ruchu kładzie się najwyżej {count} płytek: tyle mieści stojak." },
	{ name: "end.title", value: "Koniec gry" },
	{ name: "end.hint", value: "Litery, które zostały na stojakach (? to blank). Kto nie ma żadnej, skończył grę i dostaje punkty pozostałych." },
	{ name: "end.none", value: "brak" },
	{ name: "end.finish", value: "Zapisz wynik" },
	{ name: "end.back", value: "Wróć do gry" },
	{ name: "quit.ask", value: "Porzucić tę grę? Nie trafi do rozegranych gier." },
	{ name: "quit.yes", value: "Porzuć" },
	{ name: "quit.no", value: "Graj dalej" },
	{ name: "unseen", value: "Jeszcze niewidziane litery: {count}" },
	{ name: "unseen.label", value: "Jeszcze niewidziane litery i ile ich zostało" },
	{ name: "unseen.blank", value: "blank" },
	{ name: "moves", value: "Ruchy" },
	{ name: "moves.none", value: "Jeszcze nie było ruchów." },
	{ name: "moves.label", value: "Ruchy, od najnowszego" },
	{ name: "moves.pass", value: "pas" },
	{ name: "moves.exchange", value: "wymiana" },
	{ name: "moves.edit", value: "Popraw ruch {n}: {name}, {what}" },
	{ name: "undo", value: "Cofnij ostatni ruch" },
	{ name: "end", value: "Zakończ grę" },
	{ name: "quit", value: "Porzuć grę" },
	{ name: "menu", value: "Opcje gry" },
	{ name: "grid.label", value: "Plansza" },
	{ name: "grid.dl", value: "podwójna premia literowa" },
	{ name: "grid.tl", value: "potrójna premia literowa" },
	{ name: "grid.dw", value: "podwójna premia słowna" },
	{ name: "grid.tw", value: "potrójna premia słowna" },
	{ name: "grid.centre", value: "środek, podwójna premia słowna" },
	{ name: "grid.empty", value: "puste" },
	{ name: "grid.tile", value: "{letter}, {points, plural, one {# punkt} few {# punkty} many {# punktów} other {# punktu}}" },
	{ name: "grid.blank", value: "{letter}, blank" },
	{ name: "grid.new", value: ", układana" },
	{ name: "grid.last", value: ", ostatni ruch" },
	{ name: "grid.start.across", value: ", tu zaczyna się słowo, poziomo" },
	{ name: "grid.start.down", value: ", tu zaczyna się słowo, pionowo" },
	{ name: "grid.next", value: ", tu trafi następna litera" },
	{ name: "grid.short.dl", value: "2L" },
	{ name: "grid.short.tl", value: "3L" },
	{ name: "grid.short.dw", value: "2S" },
	{ name: "grid.short.tw", value: "3S" },
	{ name: "games.title", value: "Rozegrane gry" },
	{ name: "games.none", value: "Jeszcze żadnej: gra pojawi się tu, gdy się skończy." },
	{ name: "games.older", value: "Starsze gry" },
	{ name: "games.won", value: "Wygrywa {name}: {score}" },
	{ name: "games.tied", value: "Remis: {names}, po {score}" },
	{ name: "games.and", value: " i " },
	{ name: "games.all", value: "Wszystkie rozegrane gry" },
	{ name: "games.of", value: "Gra z {day}" },
	{ name: "games.player", value: "Gracz" },
	{ name: "games.left", value: "Zostało na stojaku" },
	{ name: "games.score", value: "Wynik" },
	{ name: "games.out", value: "{name} (pusty stojak)" },
	{ name: "games.winner", value: "wygrywa" },
	{ name: "games.left.none", value: "brak" },
	{ name: "games.replay", value: "Plansza, ruch po ruchu" },
	{ name: "games.before", value: "Przed pierwszym ruchem" },
	{ name: "games.step", value: "Ruch {n} z {count}: {name}, {made}" },
	{ name: "games.first", value: "Początek" },
	{ name: "games.back", value: "Wstecz" },
	{ name: "games.next", value: "Dalej" },
	{ name: "games.last", value: "Koniec" },
	{ name: "games.round", value: "Runda" },
	{ name: "games.also", value: "(oraz {words})" },
	{ name: "games.forget", value: "Zapomnij tę grę" },
	{ name: "lost.title", value: "Nic tu nie ma" },
	{ name: "lost.wrong", value: "Coś poszło nie tak" },
	{ name: "lost.hint", value: "Rack ma dwa miejsca: grę i rozegrane gry." },
	{ name: "lost.back", value: "Do gry" },
]

# Every key in both languages, every message readable.
expect I18n.catalog.problems() == []

expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [{ name: "letter", value: Text("K") }, { name: "points", value: Int(2) }]) == "K, 2 punkty"
expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [{ name: "letter", value: Text("Ź") }, { name: "points", value: Int(9) }]) == "Ź, 9 punktów"
expect Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog).t("grid.tile", [{ name: "letter", value: Text("A") }, { name: "points", value: Int(1) }]) == "A, 1 punkt"
expect Intl.for_tag(I18n.supported, "en").with_catalog(I18n.catalog).t("grid.tile", [{ name: "letter", value: Text("A") }, { name: "points", value: Int(1) }]) == "A, 1 point"

# How many games, in each language's plural.
expect {
	in_english = Intl.for_tag(I18n.supported, "en").with_catalog(I18n.catalog)
	in_polish = Intl.for_tag(I18n.supported, "pl").with_catalog(I18n.catalog)
	in_english.t("intro.games.count", [{ name: "count", value: Int(1) }]) == "1 game"
		and in_polish.t("intro.games.count", [{ name: "count", value: Int(3) }]) == "3 gry"
		and in_polish.t("intro.games.count", [{ name: "count", value: Int(5) }]) == "5 gier"
}
