## What a person said about being tracked, as plain Roc on no platform, so the server and the
## browser read it alike: the purposes an app may ask about, what someone answered for each, when,
## and under which version of the question; how that is written in the `consent` cookie; and what a
## page is told (`State`) and sends back (`Answer`). `ConsentServer` keeps it, on the server's
## platform; `components/Consented` holds it in a page.
##
## Nothing said is the same as no: a purpose is granted only once someone granted it, under the
## version the app asks now, within `max_age_days`.
##
##     Consent.granted(state, Analytics)   # Bool.False until they said yes
Consent := [].{

	## What an app may ask about, the usual categories (Google's Consent Mode has the same three):
	## `Analytics` (product analytics, session replay), `Marketing` (ad pixels, embeds that follow
	## people), `Preferences` (what a third party remembers about someone, a chat widget's). What
	## an app needs to work (its session, a payment's page) is never asked.
	Purpose : [Analytics, Marketing, Preferences]

	## One purpose as someone left it: not asked yet (the same as no), granted or denied.
	Choice : [Unasked, Granted, Denied]

	## Where a choice is kept: in the `consent` cookie alone (`Cookie`: this browser's, nothing to
	## store), or also on the account of whoever is signed in (`Account`: it follows them to every
	## browser they sign in on; the plugin's table, so the app needs a database).
	Keep : [Cookie, Account]

	## What an app asks: the purposes, in the order a banner lists them; the question's version
	## (raise it when what a purpose covers changes, and everyone is asked again); where choices are
	## kept; and how long an answer holds (182 days, about six months, is common; CNIL's guidance
	## is 6 to 13).
	Config : { purposes : List(Consent.Purpose), version : U32, keep : Consent.Keep, max_age_days : U64 }

	## One answer: a purpose, and whether it was granted.
	Said : { purpose : Consent.Purpose, granted : Bool }

	## What someone said, as kept: each purpose they answered, when (milliseconds since 1970), and
	## the question's version then.
	Record : { said : List(Consent.Said), at_ms : I64, version : U32 }

	## What a page is told as it renders (the app's GET, `ConsentServer.state!`): the purposes the
	## app asks about, what this person said that still holds, and whether this browser's cookie is
	## behind their account's (`resync`: the page sends the answer back, so the cookie catches up).
	State : { purposes : List(Consent.Purpose), said : List(Consent.Said), resync : Bool }

	## What a person answers (the app's POST, `ConsentServer.choose_route!`): every purpose (`All`),
	## none (`None`), or those in `granted` (`Picked`). The same record as a form's fields
	## (`answer=Picked&granted=Analytics`) or as JSON, so the banner's buttons work without a script.
	Answer : { answer : [All, None, Picked], granted : List(Consent.Purpose) }

	## Nothing said.
	nothing : Consent.Record
	nothing = { said: [], at_ms: 0, version: 0 }

	## A state for a page with no consent anywhere above it: nothing asked, nothing granted.
	silent : Consent.State
	silent = { purposes: [], said: [], resync: Bool.False }

	## What `purpose` is in `state`.
	choice : Consent.State, Consent.Purpose -> Consent.Choice
	choice = |state, purpose|
		match state.said.find_first(|said| said.purpose == purpose) {
			Ok(said) => if (said.granted) Granted else Denied
			Err(_) => Unasked
		}

	## Whether `purpose` was granted in `state`: what a page or the server checks before anything
	## of the purpose's runs.
	granted : Consent.State, Consent.Purpose -> Bool
	granted = |state, purpose| Consent.choice(state, purpose) == Granted

	## Whether a page should ask: a purpose the app asks about hasn't been answered.
	asking : Consent.State -> Bool
	asking = |state| state.purposes.any(|purpose| Consent.choice(state, purpose) == Unasked)

	## Which answer `state` is, for the buttons that give one (`aria-pressed`): every purpose
	## granted (`All`), none (`None`), some (`Picked`), or not every purpose answered yet (`Unasked`).
	summary : Consent.State -> [Unasked, All, None, Picked]
	summary = |state| {
		choices = state.purposes.map(|purpose| Consent.choice(state, purpose))
		if state.purposes.is_empty() or choices.contains(Unasked) {
			Unasked
		} else if choices.all(|each| each == Granted) {
			All
		} else if choices.all(|each| each == Denied) {
			None
		} else {
			Picked
		}
	}

	## What still holds of `record` at `now_ms`: nothing once it was said under another version,
	## longer ago than `max_age_days`, or (a clock set wrong) in the future; else its answers for
	## the purposes the app asks about now.
	holding : Consent.Config, Consent.Record, I64 -> Consent.Record
	holding = |config, record, now_ms| {
		max_age_ms = config.max_age_days.to_i64_wrap() * 86_400_000
		if record.version != config.version or record.at_ms > now_ms + 60_000 or now_ms - record.at_ms > max_age_ms {
			Consent.nothing
		} else {
			{ ..record, said: record.said.keep_if(|said| config.purposes.contains(said.purpose)) }
		}
	}

	## The record `answer` makes at `now_ms`: an answer for every purpose the app asks about.
	answered : Consent.Config, Consent.Answer, I64 -> Consent.Record
	answered = |config, answer, now_ms| {
		said = config.purposes.map(
			|purpose| {
				yes =
					match answer.answer {
						All => Bool.True
						None => Bool.False
						Picked => answer.granted.contains(purpose)
					}
				{ purpose, granted: yes }
			},
		)
		{ said, at_ms: now_ms, version: config.version }
	}

	## `state` once `answer` is given: what a page shows before the server has it.
	chosen : Consent.State, Consent.Answer -> Consent.State
	chosen = |state, answer| {
		config = { purposes: state.purposes, version: 0, keep: Cookie, max_age_days: 1 }
		{ ..state, said: Consent.answered(config, answer, 0).said, resync: Bool.False }
	}

	## The answer that says again what `state` says: what a page sends to bring its cookie up to
	## date (`State.resync`).
	again : Consent.State -> Consent.Answer
	again = |state| { answer: Picked, granted: state.said.keep_if(|said| said.granted).map(|said| said.purpose) }

	## A record as the `consent` cookie keeps it: `v=1;at=1764633600000;Analytics=1;Marketing=0`.
	cookie : Consent.Record -> Str
	cookie = |record| {
		parts = record.said.map(|said| ";${Consent.name(said.purpose)}=${if (said.granted) "1" else "0"}")
		"v=${record.version.to_str()};at=${record.at_ms.to_str()}${Str.join_with(parts, "")}"
	}

	## The record a `consent` cookie keeps; `nothing` for one that isn't (a part it doesn't know is
	## passed over, so a purpose an app stopped asking about reads as unsaid).
	of_cookie : Str -> Consent.Record
	of_cookie = |text| {
		parts = text.split_on(";").keep_oks(|part| part.split_first("="))
		value = |key|
			match parts.find_first(|part| part.before == key) {
				Ok(part) => part.after
				Err(_) => ""
			}
		said = parts.keep_oks(
			|part|
				match (Consent.purpose_of(part.before), part.after) {
					(Ok(found), "1") => Ok({ purpose: found, granted: Bool.True })
					(Ok(found), "0") => Ok({ purpose: found, granted: Bool.False })
					_ => Err(NotAnAnswer)
				},
		)
		match (U32.from_str(value("v")), I64.from_str(value("at"))) {
			(Ok(version), Ok(at_ms)) => { said, at_ms, version }
			_ => Consent.nothing
		}
	}

	## A purpose's name, in the cookie and in a form's fields.
	name : Consent.Purpose -> Str
	name = |purpose|
		match purpose {
			Analytics => "Analytics"
			Marketing => "Marketing"
			Preferences => "Preferences"
		}

	## The purpose `text` names.
	purpose_of : Str -> Try(Consent.Purpose, [UnknownPurpose(Str)])
	purpose_of = |text|
		match text {
			"Analytics" => Ok(Analytics)
			"Marketing" => Ok(Marketing)
			"Preferences" => Ok(Preferences)
			_ => Err(UnknownPurpose(text))
		}
}

config_for_tests : Consent.Config
config_for_tests = { purposes: [Analytics, Marketing], version: 2, keep: Cookie, max_age_days: 182 }

day_ms : I64
day_ms = 86_400_000

expect {
	record = Consent.answered(config_for_tests, { answer: Picked, granted: [Analytics, Preferences] }, 1_000)
	record == { said: [{ purpose: Analytics, granted: Bool.True }, { purpose: Marketing, granted: Bool.False }], at_ms: 1_000, version: 2 }
}
expect Consent.answered(config_for_tests, { answer: All, granted: [] }, 5).said.all(|said| said.granted)
expect Consent.answered(config_for_tests, { answer: None, granted: [Analytics] }, 5).said.all(|said| !said.granted)

# The cookie: written and read back; anything else, nothing said.
expect {
	record = Consent.answered(config_for_tests, { answer: Picked, granted: [Marketing] }, 1_764_633_600_000)
	Consent.cookie(record) == "v=2;at=1764633600000;Analytics=0;Marketing=1" and Consent.of_cookie(Consent.cookie(record)) == record
}
expect Consent.of_cookie("") == Consent.nothing
expect Consent.of_cookie("granted") == Consent.nothing
expect Consent.of_cookie("v=2;Analytics=1") == Consent.nothing
expect Consent.of_cookie("v=1;at=7;Tracking=1;Analytics=yes;Marketing=1").said == [{ purpose: Marketing, granted: Bool.True }]

# What holds: the version now, within its age, the purposes asked now.
expect {
	record = Consent.answered(config_for_tests, { answer: All, granted: [] }, 10 * day_ms)
	Consent.holding(config_for_tests, record, 20 * day_ms) == record
}
expect Consent.holding(config_for_tests, Consent.answered(config_for_tests, { answer: All, granted: [] }, 0), 183 * day_ms) == Consent.nothing
expect Consent.holding({ ..config_for_tests, version: 3 }, Consent.answered(config_for_tests, { answer: All, granted: [] }, 0), 1) == Consent.nothing
expect Consent.holding(config_for_tests, Consent.answered(config_for_tests, { answer: All, granted: [] }, day_ms), 0) == Consent.nothing
expect Consent.holding({ ..config_for_tests, purposes: [Marketing] }, Consent.answered(config_for_tests, { answer: All, granted: [] }, 0), 1).said == [{ purpose: Marketing, granted: Bool.True }]

# A state: unasked is no, and a page asks until every purpose is answered.
expect {
	state = { purposes: [Analytics, Marketing], said: [{ purpose: Analytics, granted: Bool.True }], resync: Bool.False }
	Consent.granted(state, Analytics) and !Consent.granted(state, Marketing) and Consent.choice(state, Marketing) == Unasked and Consent.asking(state)
}
expect {
	state = Consent.chosen({ purposes: [Analytics, Marketing], said: [], resync: Bool.True }, { answer: None, granted: [] })
	!Consent.asking(state) and Consent.choice(state, Analytics) == Denied and !state.resync
}
expect !Consent.asking(Consent.silent)
expect Consent.summary(Consent.silent) == Unasked
expect Consent.summary({ purposes: [Analytics, Marketing], said: [{ purpose: Analytics, granted: Bool.True }], resync: Bool.False }) == Unasked
expect Consent.summary({ purposes: [Analytics, Marketing], said: [{ purpose: Analytics, granted: Bool.True }, { purpose: Marketing, granted: Bool.True }], resync: Bool.False }) == All
expect Consent.summary({ purposes: [Analytics], said: [{ purpose: Analytics, granted: Bool.False }], resync: Bool.False }) == None
expect Consent.summary({ purposes: [Analytics, Marketing], said: [{ purpose: Analytics, granted: Bool.True }, { purpose: Marketing, granted: Bool.False }], resync: Bool.False }) == Picked
expect Consent.again({ purposes: [Analytics, Marketing], said: [{ purpose: Analytics, granted: Bool.False }, { purpose: Marketing, granted: Bool.True }], resync: Bool.True }) == { answer: Picked, granted: [Marketing] }
expect {
	all : List(Consent.Purpose)
	all = [Analytics, Marketing, Preferences]
	all.keep_oks(|purpose| Consent.purpose_of(Consent.name(purpose))) == all
}
