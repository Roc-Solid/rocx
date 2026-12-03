## The app's MCP server (/mcp) as an AI client talks to it (`rocx test examples/notes`): JSON-RPC
## over Streamable HTTP, with a personal access token. The handshake, the tools listed with their
## hints, each tool called, the resources and prompts; refused without a token, writes refused to a
## read-only one, another person's notes out of reach, and the limit on calls. Each test makes the
## tokens it uses (Ada signs in once for all, `Visitor.ada!`), and a note one makes it deletes
## again, so Ada's notebook is the seed's for the other tests, whatever their order.
import pf.Db
import pf.Test
import tools.JsonValue
import ../Generated/Api
import JsonRpc
import Visitor

NotesOverMcp := [].{

	initialize = Test.define(
		"initialize: the server, its version, what it offers, and how to use it",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			result = JsonRpc.result!(writer, "initialize", "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"clientInfo\":{\"name\":\"test\",\"version\":\"1\"}}")?
			expect JsonRpc.text(result, ["protocolVersion"]) == "2025-11-25"
			expect JsonRpc.same(JsonRpc.at(result, ["serverInfo"]), JsonValue.parse("{\"name\":\"acme-notes\",\"title\":\"Notes\",\"version\":\"1.0.0\"}") ?? Null)
			offers = JsonRpc.keys(JsonRpc.at(result, ["capabilities"]))
			expect offers.len() == 3 and ["prompts", "resources", "tools"].all(|each| offers.contains(each))
			expect JsonRpc.text(result, ["instructions"]).contains("search_notes")
			initialized = JsonRpc.send!(writer, "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}")?
			expect initialized.status == 202
			Ok({})
		},
	)

	tools_list = Test.define(
		"tools/list: six tools, those that only read marked so, each with its schemas",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			tools = JsonRpc.items(JsonRpc.at(JsonRpc.result!(writer, "tools/list", "{}")?, ["tools"]))
			expect tools.map(|tool| JsonRpc.text(tool, ["name"])) == ["search_notes", "read_note", "create_note", "append_to_note", "tag_note", "archive_note"]
			tool = |name| tools.find_first(|each| JsonRpc.text(each, ["name"]) == name) ?? Null
			hint = |name, which| JsonRpc.at(tool(name), ["annotations", which])
			expect hint("search_notes", "readOnlyHint") == Boolean(Bool.True)
			expect hint("read_note", "readOnlyHint") == Boolean(Bool.True)
			for name in ["create_note", "append_to_note", "tag_note", "archive_note"] {
				expect hint(name, "readOnlyHint") != Boolean(Bool.True)
			}
			expect hint("create_note", "destructiveHint") == Boolean(Bool.False)
			expect hint("tag_note", "idempotentHint") == Boolean(Bool.True)
			schema = |name| JsonRpc.at(tool(name), ["inputSchema"])
			required = JsonRpc.items(JsonRpc.at(schema("create_note"), ["required"])).map(|each| each.to_text() ?? "")
			expect required.len() == 3 and ["body", "tags", "title"].all(|each| required.contains(each))
			expect JsonRpc.text(schema("create_note"), ["properties", "tags", "type"]) == "array"
			expect JsonRpc.text(schema("archive_note"), ["properties", "archived", "type"]) == "boolean"
			# An endpoint with an id in its path: the id is an argument, beside its body's fields.
			read_schema = JsonValue.parse("{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"format\":\"int64\"}},\"required\":[\"id\"]}") ?? Null
			expect JsonRpc.same(schema("read_note"), read_schema)
			expect JsonRpc.items(JsonRpc.at(schema("append_to_note"), ["required"])) == [String("id"), String("text")]
			expect JsonRpc.keys(JsonRpc.at(schema("tag_note"), ["properties"])) == ["id", "tags"]
			expect JsonRpc.text(tool("read_note"), ["outputSchema", "properties", "title", "type"]) == "string"
			Ok({})
		},
	)

	tools_call = Test.define(
		"tools/call: search, read, create, append, tag and archive, as the token's person",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			found : { result : List({ id : I64, title : Str }) }
			found = JsonRpc.said!(writer, "search_notes", "{\"query\":\"sourdough OR loaf\"}")?
			expect found.result.map(|note| note.title) == ["Sourdough schedule"]
			id = found.result.first()?.id

			note : { body : Str, tags : List(Str) }
			note = JsonRpc.said!(writer, "read_note", "{\"id\":${id.to_str()}}")?
			expect note.body.contains("stretch and folds")
			expect note.tags == ["kitchen"]

			made : { id : I64, title : Str, tags : List(Str) }
			made = JsonRpc.said!(writer, "create_note", "{\"title\":\"Ideas from the call\",\"body\":\"- Try rye flour\",\"tags\":[\"Kitchen\",\"ideas\"]}")?
			expect (made.title, made.tags) == ("Ideas from the call", ["kitchen", "ideas"])
			mine = made.id.to_str()
			added : { body : Str }
			added = JsonRpc.said!(writer, "append_to_note", "{\"id\":${mine},\"text\":\"- Ask about the oven\"}")?
			expect added.body == "- Try rye flour\n\n- Ask about the oven"
			tagged : { tags : List(Str) }
			tagged = JsonRpc.said!(writer, "tag_note", "{\"id\":${mine},\"tags\":[\"baking\"]}")?
			expect tagged.tags == ["baking"]
			archived : { archived : Bool }
			archived = JsonRpc.said!(writer, "archive_note", "{\"id\":${mine},\"archived\":true}")?
			expect archived.archived
			rye : { result : List({ title : Str, archived : Bool }) }
			rye = JsonRpc.said!(writer, "search_notes", "{\"query\":\"rye\"}")?
			expect rye.result.map(|each| (each.title, each.archived)) == [("Ideas from the call", Bool.True)]

			# What a page shows is what the agent wrote.
			shown = Test.send!("ada", Api.get_notes_id({ id: made.id }), {})?
			expect shown.body == "- Try rye flour\n\n- Ask about the oven"
			row : { title : Str }
			row = Visitor.one!("select n.title from notes n join people p on p.id = n.person_id where n.id = $1 and p.email = 'ada@example.com'", [Int(made.id)])?
			expect row.title == "Ideas from the call"

			# Deleted again (archived, it may be), so Ada's notebook is the seed's for the other tests.
			gone = Visitor.bearer!(writer, Delete, "/api/notes/${mine}", "")?
			expect gone.status == 200
			Ok({})
		},
	)

	tool_refusal = Test.define(
		"a tool's refusal goes back to the model, saying why",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			untitled = JsonRpc.call!(writer, "create_note", "{\"title\":\"\",\"body\":\"\",\"tags\":[]}")?
			expect untitled == Refused("A note needs a title.")
			missing = JsonRpc.call!(writer, "read_note", "{\"id\":99999999}")?
			expect missing == Refused("Not found")
			not_a_tag = JsonRpc.call!(writer, "tag_note", "{\"id\":1,\"tags\":[\"not a tag\"]}")?
			expect
				match not_a_tag {
					Refused(why) => why.contains("letters, digits and dashes")
					Said(_) => Bool.False
				}
			# A note's id is a number, as the API answers it.
			text_id = JsonRpc.call!(writer, "read_note", "{\"id\":\"12\"}")?
			expect
				match text_id {
					Refused(why) => why.contains("id")
					Said(_) => Bool.False
				}
			unknown = JsonRpc.refused!(writer, "tools/call", "{\"name\":\"delete_everything\",\"arguments\":{}}")?
			expect unknown
			Ok({})
		},
	)

	no_token = Test.define(
		"no token, a bad one, or a browser's cookie alone: 401, before anything is read",
		|| {
			none = JsonRpc.ask!("", "tools/list", "{}")?
			expect none.status == 401
			expect (none.header("www-authenticate") ?? "").starts_with("Bearer")
			for bad in ["acme_pat_not-a-real-one", "acme_pat_${Str.repeat("A", 43)}"] {
				refused = JsonRpc.ask!(bad, "tools/list", "{}")?
				expect refused.status == 401
			}
			# An AI client needs a token of its own.
			Visitor.ada!()?
			cookie = Visitor.json!("ada", Post, "/mcp", "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}")?
			expect cookie.status == 401
			Ok({})
		},
	)

	read_only = Test.define(
		"a read-only token searches and reads, and every write is refused",
		|| {
			Visitor.ada!()?
			reader = Visitor.make_token!("ada", "Inspector", Bool.False)?
			shed = Visitor.id_of(Visitor.note_ids!("ada@example.com")?, "Shed ideas").to_str()
			launch : { result : List({ id : I64 }) }
			launch = JsonRpc.said!(reader, "search_notes", "{\"query\":\"launch\"}")?
			expect !launch.result.is_empty()
			read : { title : Str }
			read = JsonRpc.said!(reader, "read_note", "{\"id\":${shed}}")?
			expect read.title == "Shed ideas"
			before = NotesOverMcp.every_note!()?
			refusal = Refused("This token can only read. Make one that may write in Settings.")
			for (name, args) in [
				("create_note", "{\"title\":\"Nope\",\"body\":\"\",\"tags\":[]}"),
				("append_to_note", "{\"id\":${shed},\"text\":\"Nope\"}"),
				("tag_note", "{\"id\":${shed},\"tags\":[]}"),
				("archive_note", "{\"id\":${shed},\"archived\":true}"),
			] {
				answer = JsonRpc.call!(reader, name, args)?
				expect answer == refusal
			}
			# Nothing changed.
			after = NotesOverMcp.every_note!()?
			expect after == before
			Ok({})
		},
	)

	out_of_reach = Test.define(
		"another person's notes are out of reach of a token: its tools, its resources, its prompts",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			theirs = Visitor.id_of(Visitor.note_ids!("bo@example.com")?, "Telemetry dashboard")
			id = theirs.to_str()
			for (name, args) in [
				("read_note", "{\"id\":${id}}"),
				("append_to_note", "{\"id\":${id},\"text\":\"hello\"}"),
				("archive_note", "{\"id\":${id},\"archived\":true}"),
			] {
				answer = JsonRpc.call!(writer, name, args)?
				expect answer == Refused("Not found")
			}
			found : { result : List({ id : I64 }) }
			found = JsonRpc.said!(writer, "search_notes", "{\"query\":\"telemetry\"}")?
			expect !found.result.any(|note| note.id == theirs)
			resource = JsonRpc.refused!(writer, "resources/read", "{\"uri\":\"notes://note/${id}\"}")?
			expect resource
			prompt = JsonRpc.message!(writer, "prompts/get", "{\"name\":\"summarize_note\",\"arguments\":{\"id\":\"${id}\"}}")?
			expect prompt.get("error").is_ok() or JsonRpc.at(prompt, ["result", "isError"]) == Boolean(Bool.True) or !JsonValue.to_str(prompt).contains("Altitude")
			row : { body : Str, archived : Bool }
			row = Visitor.one!("select body, archived from notes where id = $1", [Int(theirs)])?
			expect (row.body.contains("hello"), row.archived) == (Bool.False, Bool.False)
			Ok({})
		},
	)

	resources = Test.define(
		"resources: the index, and each note as Markdown",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			listed = JsonRpc.result!(writer, "resources/list", "{}")?
			expect JsonRpc.items(JsonRpc.at(listed, ["resources"])).map(|each| JsonRpc.text(each, ["uri"])) == ["notes://index"]
			templates = JsonRpc.result!(writer, "resources/templates/list", "{}")?
			expect JsonRpc.items(JsonRpc.at(templates, ["resourceTemplates"])).map(|each| JsonRpc.text(each, ["uriTemplate"])) == ["notes://note/{id}"]

			read = JsonRpc.result!(writer, "resources/read", "{\"uri\":\"notes://index\"}")?
			index = JsonRpc.items(JsonRpc.at(read, ["contents"])).first() ?? Null
			expect JsonRpc.text(index, ["mimeType"]) == "text/markdown"
			text = JsonRpc.text(index, ["text"])
			start = "# Your notes\n\n- [Trip to the coast](notes://note/"
			expect text.starts_with(start) and NotesOverMcp.after_digits(text.drop_prefix(start)).starts_with(") (pinned) #travel #weekend")
			# Archived notes aren't listed.
			expect !text.contains("Old flat")

			id = Visitor.id_of(Visitor.note_ids!("ada@example.com")?, "Shed ideas").to_str()
			note_read = JsonRpc.result!(writer, "resources/read", "{\"uri\":\"notes://note/${id}\"}")?
			note = JsonRpc.items(JsonRpc.at(note_read, ["contents"])).first() ?? Null
			expect JsonRpc.text(note, ["uri"]) == "notes://note/${id}"
			expect JsonRpc.text(note, ["text"]).starts_with("# Shed ideas\n\nTags: #home #ideas\n\nThe shed could be a workshop")
			Ok({})
		},
	)

	prompts = Test.define(
		"prompts: summarize a note, and capture text as one",
		|| {
			Visitor.ada!()?
			writer = Visitor.make_token!("ada", "Claude", Bool.True)?
			listed = JsonRpc.result!(writer, "prompts/list", "{}")?
			expect JsonRpc.items(JsonRpc.at(listed, ["prompts"])).map(|each| JsonRpc.text(each, ["name"])) == ["summarize_note", "capture"]
			id = Visitor.id_of(Visitor.note_ids!("ada@example.com")?, "Reading list").to_str()
			# A prompt's arguments are text (MCP's), so its id is the number's.
			summary = JsonRpc.result!(writer, "prompts/get", "{\"name\":\"summarize_note\",\"arguments\":{\"id\":\"${id}\"}}")?
			expect JsonRpc.text(summary, ["description"]) == "Summarize “Reading list”"
			first = |result| JsonRpc.items(JsonRpc.at(result, ["messages"])).first() ?? Null
			expect JsonRpc.text(first(summary), ["content", "text"]).contains("# Reading list")
			capture = JsonRpc.result!(writer, "prompts/get", "{\"name\":\"capture\",\"arguments\":{\"text\":\"call the plumber\",\"tags\":\"home\"}}")?
			asked = JsonRpc.text(first(capture), ["content", "text"])
			expect
				match asked.split_first("create_note") {
					Ok({ after, .. }) => after.contains("call the plumber")
					Err(_) => Bool.False
				}
			missing = JsonRpc.refused!(writer, "prompts/get", "{\"name\":\"summarize_note\",\"arguments\":{}}")?
			expect missing
			Ok({})
		},
	)

	calls_limited = Test.define(
		"calls are limited for each token: past the limit, 429, and other tokens go on",
		|| {
			Visitor.ada!()?
			reader = Visitor.make_token!("ada", "Inspector", Bool.False)?
			busy = Visitor.make_token!("ada", "Busy agent", Bool.False)?
			# The limit is the app's own, 120 calls a minute for each token (the JS test made it 40,
			# with NOTES_MCP_PER_MINUTE, which a test here can't set), and the bucket fills again by one
			# each half second while they are sent.
			var $sent = 0.U64
			var $refused = 0.U16
			var $retry = ""
			var $others = []
			for _ in List.repeat({}, 160) {
				if $refused == 0 {
					answer = JsonRpc.ask!(busy, "tools/list", "{}")?
					if answer.status == 429 {
						$refused = answer.status
						$retry = answer.header("retry-after") ?? ""
					} else {
						$sent = $sent + 1
						if answer.status != 200 {
							$others = $others.append(answer.status)
						}
					}
				}
			}
			sent = $sent
			refused = $refused
			retry = $retry
			others = $others
			# Never refused, if it is 0.
			expect refused == 429
			expect others == []
			expect sent >= 120 and sent <= 122
			expect !retry.is_empty() and retry.to_utf8().all(|c| c >= '0' and c <= '9')
			other = JsonRpc.ask!(reader, "tools/list", "{}")?
			expect other.status == 200
			Ok({})
		},
	)

	## Every note's id, body, tags and whether it is archived, in order: what a write would change.
	every_note! = || {
		rows : List({ id : I64, body : Str, tags : Str, archived : Bool })
		rows = Db.all!("select id, body, cast(tags as text) as tags, archived from notes order by id", [])?
		Ok(rows)
	}

	## `text` from its first character that isn't a digit.
	after_digits : Str -> Str
	after_digits = |text|
		match text.to_utf8().first() {
			Ok(c) if c >= '0' and c <= '9' => NotesOverMcp.after_digits(Str.from_utf8_lossy(text.to_utf8().drop_first(1)))
			_ => text
		}
}
