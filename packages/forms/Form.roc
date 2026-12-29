import Value
import Issues
import time.Date
import crypto.Percent
import tools.JsonValue

## A form's schema, written once in Roc and run on both sides: a browser checks what is typed as
## it is typed, and an endpoint reads what was posted with the very same rules, into a typed
## record, or refuses it with the same issues. Fields are put together with Roc's record builder,
## each under the name the form posts it as:
##
##     signup : Form({ name : Str, email : Str, age : I64, terms : Bool })
##     signup = {
##         name: Form.text("name", [Trim, Required, MaxLength(80)]),
##         email: Form.text("email", [Trim, Lowercase, Required, Email]),
##         age: Form.int("age", [Min(18), Max(130)]),
##         terms: Form.checkbox("terms", [Required]),
##     }.Form
##
##     signup.parse(posted) # Ok({ name: "Ada", … }), or Err(issues), each at its field
##
## It writes a record back as its fields, too (`write`): what a browser would post for it, which
## reading gives back as the record. So a checked endpoint's typed arg (`send!`, `use_action!`) goes
## to the server as a form's fields, read there as any form is.
#
# Its functions are boxed. A form made of others holds theirs, so a record of a dozen fields would be
# kilobytes, which every closure that holds the form (a `LiveForm`'s) copies, and with it every piece
# of markup in the app: in a page's wasm a node is as big as the biggest closure in any.
Form(a) := { read : Box(Posted -> Parsed(a)), written : Box(Writing -> Try(Written, Form.Unwritten)), fields : List(Field), at : Str }.{

	## What a browser posts: each field's name and value, in order, a name once for each value
	## (a list's, a group of checkboxes'), as `Server.form_fields` reads a form's body.
	Posted : List({ name : Str, value : Str })

	## A list's checks: at least, at most so many items.
	ListCheck : [MinItems(U64), MaxItems(U64)]

	## Why a value isn't written as a form's fields (`write`), each at its field's name: the record
	## has no field of the name (`NoValueFor`: name each record field as the form's field it holds),
	## or has one no field of the form's has (`NotAField`); a value made into another, with no way
	## back (`OneWay`: `map`, `try_map`); a choice none of whose options stands for the value
	## (`NotAnOption`); a field holding another type than the form's field of its name reads
	## (`NotItsType`).
	Unwritten : [NoValueFor(Str), NotAField(Str), OneWay(Str), NotAnOption(Str), NotItsType(Str)]

	## Two forms as one, for Roc's record builder: `{ a: …, b: … }.Form`. Both are read, and the
	## issues of each are kept.
	map2 : Form(x), Form(y), (x, y -> z) -> Form(z)
	map2 = |first, second, combine| {
		read_first = Box.unbox(first.read)
		read_second = Box.unbox(second.read)
		write_first = Box.unbox(first.written)
		write_second = Box.unbox(second.written)
		{
			read: Box.box(
				|posted| {
					one = read_first(posted)
					two = read_second(posted)
					value =
						match (one.value, two.value) {
							(Ok(x), Ok(y)) => Ok(combine(x, y))
							_ => Err(Unread)
						}
					{ value, issues: one.issues.concat(two.issues) }
				},
			),
			written: Box.box(|writing| record_written(write_first, write_second, first.fields.concat(second.fields), writing)),
			fields: first.fields.concat(second.fields),
			at: "",
		}
	}

	## A form of no fields that reads as `value`: a constant in a record builder. Written, it posts
	## nothing: reading gives the constant again. The record's field holding it is the one of its
	## value (as JSON), never taken for a field the form hasn't.
	always : a -> Form(a) where [a.Json.Encodable(e)]
	always = |value| {
		held =
			match JsonValue.encode(value) {
				Ok(json) => [json]
				Err(Unwritable) => []
			}
		{ read: Box.box(|_| { value: Ok(value), issues: [] }), written: Box.box(|_| Ok({ fields: [], claimed: [], constants: held })), fields: [], at: "" }
	}

	## The field posted as `name`, read as `value` says: its first value, or `""` when there is
	## none (an empty text box sends `""`; an unticked box, nothing).
	field : Str, Value(a) -> Form(a)
	field = |name, value| {
		read_value = value.reader()
		write_value = value.writer()
		{
			read: Box.box(
				|posted| {
					got = read_value(first_of(posted, name))
					{ value: got.value, issues: got.codes.map(|code| Issues.at_field(name, code)) }
				},
			),
			written: Box.box(
				|writing|
					match given(writing, name) {
						Ok(found) => text_written(write_value, name, found.value).map_ok(|said| field_written(name, found.member, [said]))
						Err(Absent) => Err(NoValueFor(name))
					},
			),
			fields: [{ name, attributes: value.attributes(), schema: value.schema(), required: value.is_required(), many: Bool.False }],
			at: name,
		}
	}

	## A field that may be left empty: `Err(Missing)` when it is (nothing, or only white space),
	## and otherwise read as `value` says. `Form.optional("age", Value.int([Min(18)]))`.
	optional : Str, Value(a) -> Form(Try(a, [Missing]))
	optional = |name, value| {
		read_value = value.reader()
		write_value = value.writer()
		{
			read: Box.box(
				|posted| {
					raw = first_of(posted, name)
					if raw.trim().is_empty() {
						{ value: Ok(Err(Missing)), issues: [] }
					} else {
						got = read_value(raw)
						{ value: got.value.map_ok(|read| Ok(read)), issues: got.codes.map(|code| Issues.at_field(name, code)) }
					}
				},
			),
			# `Err(Missing)` is a field JSON leaves out, and posts nothing, as an empty field reads.
			written: Box.box(
				|writing|
					match given(writing, name) {
						Ok({ value: Null, member }) => Ok(field_written(name, member, []))
						Err(Absent) => Ok(field_written(name, name, []))
						Ok(found) => text_written(write_value, name, found.value).map_ok(|said| field_written(name, found.member, [said]))
					},
			),
			fields: [{ name, attributes: { ..value.attributes(), required: Bool.False }, schema: value.schema(), required: Bool.False, many: Bool.False }],
			at: name,
		}
	}

	## Every value posted as `name` (checkboxes that share a name, a `<select multiple>`, several
	## inputs), each read as `value` says; the empty ones left out. An item's issues are at
	## `name[i]` (`tags[2]`: the third posted), the list's own (`TooFew`, `TooMany`) at `name`.
	list : Str, Value(a), List(Form.ListCheck) -> Form(List(a))
	list = |name, value, checks| {
		read_value = value.reader()
		write_value = value.writer()
		least = checks.fold(
			0,
			|found, rule| match rule {
				MinItems(n) => n
				_ => found
			},
		)
		{
			read: Box.box(
				|posted| {
					raws = posted.keep_if(|each| each.name == name).map(|each| each.value)
					var $items = []
					var $issues = []
					var $readable = Bool.True
					var $index = 0.U64
					for raw in raws {
						if !raw.trim().is_empty() {
							got = read_value(raw)
							position = $index
							$issues = $issues.concat(got.codes.map(|code| Issues.at_field("${name}[${position.to_str()}]", code)))
							match got.value {
								Ok(item) => {
									$items = $items.append(item)
								}
								Err(Unread) => {
									$readable = Bool.False
								}
							}
						}
						$index = $index + 1
					}
					count = $items.len()
					counted = checks.keep_oks(
						|rule|
							match rule {
								MinItems(min) => if (count < min) Ok(Issues.at_field(name, TooFew(min))) else Err(Fine)
								MaxItems(max) => if (count > max) Ok(Issues.at_field(name, TooMany(max))) else Err(Fine)
							},
					)
					{ value: if ($readable) Ok($items) else Err(Unread), issues: $issues.concat(counted) }
				},
			),
			written: Box.box(
				|writing|
					match given(writing, name) {
						Ok({ value: Array(items), member }) => {
							var $texts = []
							for item in items {
								$texts = $texts.append(text_written(write_value, name, item)?)
							}
							Ok(field_written(name, member, $texts))
						}
						Ok(_) => Err(NotItsType(name))
						Err(Absent) => Err(NoValueFor(name))
					},
			),
			fields: [
				{
					name,
					attributes: { ..value.attributes(), required: Bool.False },
					schema: list_schema(value.schema(), checks),
					required: least > 0,
					many: Bool.True,
				},
			],
			at: name,
		}
	}

	## `Form.field(name, Value.text(checks))`: text.
	text : Str, List(Value.TextCheck) -> Form(Str)
	text = |name, checks| Form.field(name, Value.text(checks))

	## `Form.field(name, Value.int(checks))`: a whole number.
	int : Str, List(Value.IntCheck) -> Form(I64)
	int = |name, checks| Form.field(name, Value.int(checks))

	## `Form.field(name, Value.dec(checks))`: a decimal.
	dec : Str, List(Value.DecCheck) -> Form(Dec)
	dec = |name, checks| Form.field(name, Value.dec(checks))

	## `Form.field(name, Value.checkbox(checks))`: a box, ticked or not.
	checkbox : Str, List([Required]) -> Form(Bool)
	checkbox = |name, checks| Form.field(name, Value.checkbox(checks))

	## `Form.field(name, Value.choice(options))`: one of the options.
	choice : Str, List({ name : Str, value : a }) -> Form(a) where [a.Json.Encodable(e)]
	choice = |name, options| Form.field(name, Value.choice(options))

	## `Form.field(name, Value.date(checks))`: a day.
	date : Str, List(Value.DateCheck) -> Form(Date)
	date = |name, checks| Form.field(name, Value.date(checks))

	## A check of what was read, with its issue at the form's own field: a field's name, or `""`
	## for a whole form (an issue to show above it). It runs when every field could be read, even
	## if some are wrong, so it says what it has to say along with them.
	check : Form(a), (a -> Bool), Issues.Code -> Form(a)
	check = |form, ok, code| Form.check_at(form, form.at, ok, code)

	## A check across fields, its issue at `field`: a password typed twice, a day after another.
	##
	##     ({ password: …, confirm: … }.Form).check_at("confirm", |p| p.password == p.confirm, NotSame("password"))
	check_at : Form(a), Str, (a -> Bool), Issues.Code -> Form(a)
	check_at = |form, field_name, ok, code| {
		read_form = Box.unbox(form.read)
		{
			read: Box.box(
				|posted| {
					got = read_form(posted)
					match got.value {
						Ok(read) => if (ok(read)) got else { ..got, issues: got.issues.append(Issues.at_field(field_name, code)) }
						Err(Unread) => got
					}
				},
			),
			written: form.written,
			fields: form.fields,
			at: form.at,
		}
	}

	## What was read, made into another. It has no way back, so it isn't written (`write` answers
	## `Err(OneWay(…))`).
	map : Form(a), (a -> b) -> Form(b)
	map = |form, change| {
		read_form = Box.unbox(form.read)
		at = form.at
		{
			read: Box.box(
				|posted| {
					got = read_form(posted)
					{ value: got.value.map_ok(change), issues: got.issues }
				},
			),
			written: Box.box(|_| Err(OneWay(at))),
			fields: form.fields,
			at: form.at,
		}
	}

	## What was read, made into another, or an issue at the form's own field. As `map`'s, it isn't
	## written.
	try_map : Form(a), (a -> Try(b, Issues.Code)) -> Form(b)
	try_map = |form, change| {
		read_form = Box.unbox(form.read)
		at = form.at
		{
			read: Box.box(
				|posted| {
					got = read_form(posted)
					match got.value {
						Ok(read) =>
							if got.issues.is_empty() {
								match change(read) {
									Ok(changed) => { value: Ok(changed), issues: [] }
									Err(code) => { value: Err(Unread), issues: [Issues.at_field(at, code)] }
								}
							} else {
								{ value: Err(Unread), issues: got.issues }
							}
						Err(Unread) => { value: Err(Unread), issues: got.issues }
					}
				},
			),
			written: Box.box(|_| Err(OneWay(at))),
			fields: form.fields,
			at,
		}
	}

	## Its issues, each with this message instead of its own (the code stays): for a field,
	## `Form.text("zip", [Matches("\\d{5}")]).message("Enter five digits")`.
	message : Form(a), Str -> Form(a)
	message = |form, said| {
		read_form = Box.unbox(form.read)
		{
			read: Box.box(
				|posted| {
					got = read_form(posted)
					{ ..got, issues: got.issues.map(|issue| { ..issue, message: said }) }
				},
			),
			written: form.written,
			fields: form.fields,
			at: form.at,
		}
	}

	## Reads what was posted: the record, or every issue, each at its field.
	parse : Form(a), Form.Posted -> Try(a, List(Issues.Issue))
	parse = |form, posted| {
		read_form = Box.unbox(form.read)
		got = read_form(posted)
		match got.value {
			Ok(read) => if (got.issues.is_empty()) Ok(read) else Err(got.issues)
			Err(Unread) => Err(got.issues)
		}
	}

	## Reads a form's body as a browser posts it (`name=Ada&plan=pro`,
	## `application/x-www-form-urlencoded`): `form.parse_body(Server.text_of(request))`.
	parse_body : Form(a), Str -> Try(a, List(Issues.Issue))
	parse_body = |form, body| Form.parse(form, Form.decode(body))

	## `value` as a browser would post it: each field's value, as its `Value` writes it
	## (`Value.write`), under the field's name, which `parse` reads back as `value`.
	##
	##     signup.write({ name: "Ada", email: "ada@example.com", age: 36, plan: Pro, terms: Bool.True })
	##     # Ok([{ name: "name", value: "Ada" }, …, { name: "plan", value: "pro" }, { name: "terms", value: "on" }])
	##
	## A record's fields are found by name: each field of the form takes the record's field of its
	## own name, so a record written back names its fields as the form's fields. A form of its own
	## inside the record (a sign-up's passwords, under `passwords`) finds its fields in the record
	## there, and posts them beside the others, as it reads them. A missing optional and a constant
	## (`always`) post nothing; a list, each item under its name. What has no way back (`map`,
	## `try_map`), or a name the two don't share, isn't written, and `Unwritten` says which field. A
	## checked endpoint's arg (D-093) is sent so: its typed `send!(arg)`, or `use_action!`'s, reaches
	## the server as this form's fields (D-249).
	write : Form(a), a -> Try(Form.Posted, Form.Unwritten) where [a.Json.Encodable(e)]
	write = |form, value| {
		written = Box.unbox(form.written)
		match JsonValue.encode(value) {
			Ok(json) => written(Whole(json)).map_ok(|done| done.fields)
			Err(Unwritable) => Err(NotItsType(form.at))
		}
	}

	## What is wrong with what was posted: none when it reads.
	issues : Form(a), Form.Posted -> List(Issues.Issue)
	issues = |form, posted|
		match Form.parse(form, posted) {
			Ok(_) => []
			Err(found) => found
		}

	## The names of its fields, in order.
	names : Form(a) -> List(Str)
	names = |form| form.fields.map(|each| each.name)

	## The fields that are `Secret` (passwords): what a page that comes back after a post doesn't
	## fill in again. The platform doesn't either: it never writes a `value` into an
	## `<input type="password">`, and leaves such a field out of the page's note of the flash.
	secrets : Form(a) -> List(Str)
	secrets = |form| form.fields.keep_if(|each| each.attributes.type == "password").map(|each| each.name)

	## Whether the field `name` takes several values (`Form.list`).
	is_list : Form(a), Str -> Bool
	is_list = |form, name| form.fields.any(|each| each.name == name and each.many)

	## What a browser's constraint attributes say of the field `name` (`Value.Attributes`), for its
	## input: `required={attributes.required} minlength??={attributes.minlength}`. A browser then
	## checks it as this does, without the runtime too.
	attributes : Form(a), Str -> Value.Attributes
	attributes = |form, name|
		match form.fields.find_first(|each| each.name == name) {
			Ok(found) => found.attributes
			Err(_) => Value.text([]).attributes()
		}

	## Its JSON Schema: an object with a property for each field (its type and its checks:
	## `minLength`, `pattern`, `minimum`, `enum`…), and the ones that must be given `required`.
	## For an OpenAPI document of the endpoint the form posts to.
	json_schema : Form(a) -> Str
	json_schema = |form| {
		unique = form.fields.fold([], |kept, each| if (kept.any(|other| other.name == each.name)) kept else kept.append(each))
		properties = Str.join_with(unique.map(|each| "${Json.to_str(each.name)}:${each.schema}"), ",")
		required = unique.keep_if(|each| each.required).map(|each| each.name)
		"{\"type\":\"object\",\"properties\":{${properties}},\"required\":${Json.to_str(required)}}"
	}

	## A form's body (`name=Ada+L&tag=a&tag=b`) as its fields, decoded (`+` is a space, `%XX` a
	## byte), in order.
	decode : Str -> Form.Posted
	decode = |body|
		body.split_on("&").keep_if(|pair| !pair.is_empty()).map(
			|pair|
				match pair.split_first("=") {
					Ok({ before, after }) => { name: Percent.form_decode(before), value: Percent.form_decode(after) }
					Err(_) => { name: Percent.form_decode(pair), value: "" }
				},
		)
}

## What a form knows of each field: its name, a browser's attributes for it, its JSON Schema,
## whether it must be given, and whether it takes several values.
Field : { name : Str, attributes : Value.Attributes, schema : Str, required : Bool, many : Bool }

## What reading a form comes to: its value, unless a field couldn't be read, and its issues.
Parsed(a) : { value : Try(a, [Unread]), issues : List(Issues.Issue) }

## What a form writes from: its whole value (`Whole`, a form of one field, or the record of a form
## put together), or the fields of the record a part of it is in (`Members`), as JSON.
Writing : [Whole(JsonValue), Members(List({ name : Str, value : JsonValue }))]

## What writing a form, or a part of one, comes to: the fields it posts, the names of the record's
## fields it took, and the values of its constants (`always`), which post nothing: each holds a
## field of the record whose value is its own.
Written : { fields : List({ name : Str, value : Str }), claimed : List(Str), constants : List(JsonValue) }

## The JSON a field `name` writes from, and the record's field it is in: the whole value; or the
## record's field of that name, or, with none, the field of that name in a record inside it (a form
## of its own in the record, as a sign-up's passwords), which posts its fields beside the others.
given : Writing, Str -> Try({ value : JsonValue, member : Str }, [Absent])
given = |writing, name|
	match writing {
		Whole(json) => Ok({ value: json, member: name })
		Members(members) => member_named(members, name)
	}

## The member `name`, or one of that name inside a member that is a record, at any depth: its
## value, and the member it is in.
member_named : List({ name : Str, value : JsonValue }), Str -> Try({ value : JsonValue, member : Str }, [Absent])
member_named = |members, name|
	match members.find_first(|member| member.name == name) {
		Ok(found) => Ok({ value: found.value, member: name })
		Err(_) =>
			members.fold(
				Err(Absent),
				|so_far, member|
					match (so_far, member.value) {
						(Ok(found), _) => Ok(found)
						(Err(Absent), Object(inner)) => member_named(inner, name).map_ok(|found| { value: found.value, member: member.name })
						_ => Err(Absent)
					},
			)
	}

## A field's value, as its `Value` writes it, or why not, at the field's name.
text_written : (Str -> Try(Str, Value.Unwritten)), Str, JsonValue -> Try(Str, Form.Unwritten)
text_written = |write_value, name, json|
	match write_value(JsonValue.to_str(json)) {
		Ok(said) => Ok(said)
		Err(OneWay) => Err(OneWay(name))
		Err(NotAnOption) => Err(NotAnOption(name))
		Err(NotItsType) => Err(NotItsType(name))
	}

## A field `name` written, from the record's field `member`: each text a value of it.
field_written : Str, Str, List(Str) -> Written
field_written = |name, member, texts| { fields: texts.map(|said| { name, value: said }), claimed: [member], constants: [] }

## Two parts of a record's form written, each from the record's fields; the record's own (`Whole`)
## checked for a field neither took nor a constant holds: a name the form doesn't have. A whole
## value that isn't a record isn't its type, said at the names of the form's fields (`fields`).
record_written : (Writing -> Try(Written, Form.Unwritten)), (Writing -> Try(Written, Form.Unwritten)), List(Field), Writing -> Try(Written, Form.Unwritten)
record_written = |first, second, fields, writing| {
	members =
		match writing {
			Whole(Object(found)) => found
			Whole(_) => return Err(NotItsType(Str.join_with(fields.map(|field| field.name), ", ")))
			Members(found) => found
		}
	one = first(Members(members))?
	two = second(Members(members))?
	done = { fields: one.fields.concat(two.fields), claimed: one.claimed.concat(two.claimed), constants: one.constants.concat(two.constants) }
	match writing {
		Whole(_) => {
			untaken = members.drop_if(|member| done.claimed.contains(member.name))
			strays = done.constants.fold(untaken, |left, constant| without_first(left, |member| member.value == constant))
			match strays.first() {
				Ok(stray) => Err(NotAField(stray.name))
				Err(_) => Ok(done)
			}
		}
		Members(_) => Ok(done)
	}
}

## The list without its first item that `is`.
without_first : List(a), (a -> Bool) -> List(a)
without_first = |items, is|
	match items.find_first_index(is) {
		Ok(at) => items.drop_at(at)
		Err(_) => items
	}

## The first value posted as `name`, or `""`.
first_of : List({ name : Str, value : Str }), Str -> Str
first_of = |posted, name|
	match posted.find_first(|each| each.name == name) {
		Ok(found) => found.value
		Err(_) => ""
	}

list_schema : Str, List([MinItems(U64), MaxItems(U64)]) -> Str
list_schema = |item, checks| {
	counts = checks.map(
		|rule|
			match rule {
				MinItems(n) => ",\"minItems\":${n.to_str()}"
				MaxItems(n) => ",\"maxItems\":${n.to_str()}"
			},
	)
	"{\"type\":\"array\",\"items\":${item}${Str.join_with(counts, "")}}"
}

codes : Try(a, List(Issues.Issue)) -> List({ name : Str, value : Issues.Code })
codes = |parsed|
	match parsed {
		Ok(_) => []
		Err(found) => found.map(|issue| { name: issue.field, value: issue.code })
	}

signup : Form({ name : Str, email : Str, age : I64, plan : [Free, Pro], terms : Bool })
signup = {
	name: Form.text("name", [Trim, Required, MaxLength(20)]),
	email: Form.text("email", [Trim, Lowercase, Required, Email]),
	age: Form.int("age", [Min(18), Max(130)]),
	plan: Form.choice("plan", [{ name: "free", value: Free }, { name: "pro", value: Pro }]),
	terms: Form.checkbox("terms", [Required]),
}.Form

good : List({ name : Str, value : Str })
good = [{ name: "name", value: " Ada " }, { name: "email", value: "Ada@Example.com" }, { name: "age", value: "36" }, { name: "plan", value: "pro" }, { name: "terms", value: "on" }]

expect signup.parse(good) == Ok({ name: "Ada", email: "ada@example.com", age: 36, plan: Pro, terms: Bool.True })
expect codes(signup.parse([{ name: "name", value: "" }, { name: "email", value: "ada@" }, { name: "age", value: "12" }, { name: "plan", value: "gold" }])) == [{ name: "name", value: Required }, { name: "email", value: NotEmail }, { name: "age", value: TooSmall(18.0) }, { name: "plan", value: NotOneOf(["free", "pro"]) }, { name: "terms", value: Unchecked }]
expect codes(signup.parse(good.drop_last(1))) == [{ name: "terms", value: Unchecked }]
expect signup.issues(good) == []
expect signup.issues([{ name: "age", value: "x" }]).map(|issue| issue.message).first() == Ok("Fill this in")
expect signup.names() == ["name", "email", "age", "plan", "terms"]
expect signup.parse_body("name=Ada+L&email=ada%40example.com&age=36&plan=free&terms=on") == Ok({ name: "Ada L", email: "ada@example.com", age: 36, plan: Free, terms: Bool.True })

# A form inside a form: its fields' names are as posted, its record a record's field.
Passwords : { password : Str, confirm : Str }

passwords : Form(Passwords)
passwords = ({ password: Form.text("password", [Required, MinLength(8)]), confirm: Form.text("confirm", []) }.Form).check_at("confirm", |p| p.password == p.confirm, NotSame("password"))

account : Form({ email : Str, passwords : Passwords })
account = { email: Form.text("email", [Required, Email]), passwords }.Form

expect account.parse([{ name: "email", value: "a@b.c" }, { name: "password", value: "longenough" }, { name: "confirm", value: "longenough" }]) == Ok({ email: "a@b.c", passwords: { password: "longenough", confirm: "longenough" } })
expect codes(account.parse([{ name: "email", value: "a@b.c" }, { name: "password", value: "longenough" }, { name: "confirm", value: "longenuff" }])) == [{ name: "confirm", value: NotSame("password") }]
# Too short and not the same: said together, the record being readable.
expect codes(account.parse([{ name: "email", value: "" }, { name: "password", value: "short" }, { name: "confirm", value: "shirt" }])) == [{ name: "email", value: Required }, { name: "password", value: TooShort(8) }, { name: "confirm", value: NotSame("password") }]
expect Form.issues(passwords, [{ name: "password", value: "longenough" }, { name: "confirm", value: "x" }]).map(|issue| issue.message) == ["These don't match"]

# Days, one after another.
trip : Form({ start : Date, end : Date })
trip = ({ start: Form.date("start", []), end: Form.date("end", []) }.Form).check_at("end", |t| t.end > t.start, Custom("end_after_start", "End after the start"))

expect codes(trip.parse([{ name: "start", value: "2026-11-21" }, { name: "end", value: "2026-11-20" }])) == [{ name: "end", value: Custom("end_after_start", "End after the start") }]
expect trip.parse([{ name: "start", value: "2026-11-21" }, { name: "end", value: "2026-11-28" }]).is_ok()
expect codes(trip.parse([{ name: "start", value: "2026-11-21" }, { name: "end", value: "" }])) == [{ name: "end", value: Required }]

# Optional fields and lists.
profile : Form({ age : Try(I64, [Missing]), site : Str, topics : List([Roc, Zig, Rust]), tags : List(Str) })
profile = {
	age: Form.optional("age", Value.int([Min(18)])),
	site: Form.text("site", [Trim, Url]),
	topics: Form.list("topics", Value.choice([{ name: "roc", value: Roc }, { name: "zig", value: Zig }, { name: "rust", value: Rust }]), [MinItems(1), MaxItems(2)]),
	tags: Form.list("tags", Value.text([Trim, MaxLength(5)]), []),
}.Form

expect profile.parse([{ name: "age", value: " " }, { name: "topics", value: "roc" }]) == Ok({ age: Err(Missing), site: "", topics: [Roc], tags: [] })
expect profile.parse([{ name: "age", value: "40" }, { name: "site", value: "https://roc-lang.org" }, { name: "topics", value: "roc" }, { name: "topics", value: "zig" }, { name: "tags", value: "a" }, { name: "tags", value: "" }, { name: "tags", value: "b" }]) == Ok({ age: Ok(40), site: "https://roc-lang.org", topics: [Roc, Zig], tags: ["a", "b"] })
expect codes(profile.parse([{ name: "age", value: "9" }, { name: "site", value: "roc-lang.org" }])) == [{ name: "age", value: TooSmall(18.0) }, { name: "site", value: NotUrl }, { name: "topics", value: TooFew(1) }]
expect codes(profile.parse([{ name: "topics", value: "roc" }, { name: "topics", value: "go" }, { name: "topics", value: "zig" }, { name: "topics", value: "rust" }])) == [{ name: "topics[1]", value: NotOneOf(["roc", "zig", "rust"]) }, { name: "topics", value: TooMany(2) }]
expect codes(profile.parse([{ name: "topics", value: "roc" }, { name: "tags", value: "" }, { name: "tags", value: "toolong" }])) == [{ name: "tags[1]", value: TooLong(5) }]

# Checks, changes, messages.
username : Form(Str)
username = Form.text("username", [Trim, Required]).check(|name| name != "admin", Custom("taken", "That name is taken"))

expect codes(username.parse([{ name: "username", value: "admin" }])) == [{ name: "username", value: Custom("taken", "That name is taken") }]
expect codes(username.parse([])) == [{ name: "username", value: Required }]
expect Form.text("zip", [Matches("\\d{5}")]).message("Enter five digits").issues([{ name: "zip", value: "123" }]) == [{ field: "zip", code: NoMatch("\\d{5}"), message: "Enter five digits" }]
expect Form.int("n", []).map(|n| n + 1).parse([{ name: "n", value: "1" }]) == Ok(2)
expect codes(Form.int("n", []).try_map(|n| if (n % 2 == 0) Ok(n // 2) else Err(Custom("even", "Enter an even number"))).parse([{ name: "n", value: "3" }])) == [{ name: "n", value: Custom("even", "Enter an even number") }]
expect codes(({ a: Form.always(1), b: Form.always(2) }.Form).check(|r| r.a > r.b, Custom("order", "a after b")).parse([])) == [{ name: "", value: Custom("order", "a after b") }]

# What a browser and an OpenAPI document are told.
expect signup.attributes("email") == { type: "email", required: Bool.True, minlength: "", maxlength: "", pattern: "", min: "", max: "", step: "" }
expect signup.attributes("age").min == "18"
expect profile.attributes("topics").required == Bool.False
expect profile.attributes("age").required == Bool.False
expect account.secrets() == []
expect Form.text("pin", [Secret]).secrets() == ["pin"]
expect profile.is_list("topics")
expect !profile.is_list("age")
expect signup.json_schema() == "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"minLength\":1,\"maxLength\":20},\"email\":{\"type\":\"string\",\"minLength\":1,\"format\":\"email\"},\"age\":{\"type\":\"integer\",\"minimum\":18,\"maximum\":130},\"plan\":{\"type\":\"string\",\"enum\":[\"free\",\"pro\"]},\"terms\":{\"type\":\"boolean\"}},\"required\":[\"name\",\"email\",\"age\",\"plan\",\"terms\"]}"
expect profile.json_schema() == "{\"type\":\"object\",\"properties\":{\"age\":{\"type\":\"integer\",\"minimum\":18},\"site\":{\"type\":\"string\",\"format\":\"uri\"},\"topics\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"enum\":[\"roc\",\"zig\",\"rust\"]},\"minItems\":1,\"maxItems\":2},\"tags\":{\"type\":\"array\",\"items\":{\"type\":\"string\",\"maxLength\":5}}},\"required\":[\"topics\"]}"

# A form's body.
expect Form.decode("name=Ada+L&plan=a%26b&empty=&bare&x=%E2%9C%93") == [{ name: "name", value: "Ada L" }, { name: "plan", value: "a&b" }, { name: "empty", value: "" }, { name: "bare", value: "" }, { name: "x", value: "✓" }]
expect Form.decode("") == []
expect Form.decode("pct=100%25&odd=%zz") == [{ name: "pct", value: "100%" }, { name: "odd", value: "%zz" }]
expect Form.decode("sign=%+f") == [{ name: "sign", value: "% f" }]

# Written back: a record as a browser would post it, its fields in the form's order, which reading
# gives back as the record.
written_back : Form(a), a -> Bool where [a.Json.Encodable(e), a.is_eq : a, a -> Bool]
written_back = |form, value|
	match form.write(value) {
		Ok(posted) => form.parse(posted) == Ok(value)
		Err(_) => Bool.False
	}

ada : { name : Str, email : Str, age : I64, plan : [Free, Pro], terms : Bool }
ada = { name: "Ada", email: "ada@example.com", age: 36, plan: Pro, terms: Bool.True }

expect signup.write(ada) == Ok([{ name: "name", value: "Ada" }, { name: "email", value: "ada@example.com" }, { name: "age", value: "36" }, { name: "plan", value: "pro" }, { name: "terms", value: "on" }])
expect written_back(signup, ada)
expect written_back(profile, { age: Err(Missing), site: "", topics: [Roc], tags: [] })
expect written_back(profile, { age: Ok(40), site: "https://roc-lang.org", topics: [Roc, Zig], tags: ["a", "b"] })
expect profile.write({ age: Err(Missing), site: "", topics: [Roc], tags: [] }) == Ok([{ name: "site", value: "" }, { name: "topics", value: "roc" }])
expect written_back(passwords, { password: "longenough", confirm: "longenough" })
expect {
	start = Date.from_iso_str("2026-11-21") ?? crash "a day"
	end = Date.from_iso_str("2026-11-28") ?? crash "a day"
	written_back(trip, { start: start, end: end })
}
expect written_back(username, "ada")
expect Form.text("name", [Trim]).write("Ada") == Ok([{ name: "name", value: "Ada" }])
# A constant posts nothing: reading gives it again.
expect written_back({ kind: Form.always(Note), title: Form.text("title", []) }.Form, { kind: Note, title: "Hello" })
expect ({ kind: Form.always(Note), title: Form.text("title", []) }.Form).write({ kind: Note, title: "Hello" }) == Ok([{ name: "title", value: "Hello" }])
# A form of its own inside the record (its passwords) posts its fields beside the others, as the
# form reads them.
expect account.write({ email: "a@b.c", passwords: { password: "longenough", confirm: "longenough" } }) == Ok([{ name: "email", value: "a@b.c" }, { name: "password", value: "longenough" }, { name: "confirm", value: "longenough" }])
expect written_back(account, { email: "a@b.c", passwords: { password: "longenough", confirm: "longenough" } })
# What isn't written, and which field says so: a name the record and the form don't share, either
# way, at the top or inside; no way back; no option.
expect ({ count: Form.dec("amount", []), unit: Form.text("unit", []) }.Form).write({ count: 1.5, unit: "g" }) == Err(NoValueFor("amount"))
expect {
	later : Form({ due_on : Try(Date, [Missing]), title : Str })
	later = { due_on: Form.optional("due", Value.date([])), title: Form.text("title", []) }.Form
	day = Date.from_iso_str("2026-12-01") ?? crash "a day"
	later.write({ due_on: Ok(day), title: "x" }) == Err(NotAField("due_on")) and later.write({ due_on: Err(Missing), title: "x" }) == Ok([{ name: "title", value: "x" }])
}
# A constant's field is never the one said: the record's field it doesn't take is.
expect {
	later : Form({ category : [Note], when : Try(Date, [Missing]), title : Str })
	later = { category: Form.always(Note), when: Form.optional("due", Value.date([])), title: Form.text("title", []) }.Form
	day = Date.from_iso_str("2026-12-01") ?? crash "a day"
	later.write({ category: Note, when: Ok(day), title: "x" }) == Err(NotAField("when")) and later.write({ category: Note, when: Err(Missing), title: "x" }) == Ok([{ name: "title", value: "x" }])
}
# Two fields made into one value that isn't a record: not its type, at their names.
expect Form.map2(Form.int("a", []), Form.int("b", []), |a, b| a + b).write(3) == Err(NotItsType("a, b"))
expect {
	renamed : Form({ email : Str, passwords : { password : Str, again : Str } })
	renamed = { email: Form.text("email", []), passwords: { password: Form.text("password", []), again: Form.text("confirm", []) }.Form }.Form
	renamed.write({ email: "a@b.c", passwords: { password: "x", again: "x" } }) == Err(NoValueFor("confirm"))
}
expect Form.int("n", []).map(|n| n + 1).write(2) == Err(OneWay("n"))
expect Joined.form.write({ code: "BKRT" }) == Err(OneWay("code"))
expect {
	plan : Form([Free, Pro, Gold])
	plan = Form.choice("plan", [{ name: "free", value: Free }, { name: "pro", value: Pro }])
	plan.write(Gold) == Err(NotAnOption("plan"))
}

Joined := [].{
	form : Form({ code : Str })
	form = Form.field("code", Value.text([Trim]).try_map(|typed| if (typed.count_utf8_bytes() == 4) Ok(typed) else Err(Custom("code", "Four letters")))).map(|code| { code: code })
}
