import crypto.Base64
import crypto.Sha256
import tools.JsonValue
import Url

## What an authorization server decides that is plain Roc (D-257): its metadata (RFC 8414); its
## clients, read from their metadata documents or from what they register (RFC 7591), and the
## addresses they may be sent back to; an authorization request checked, and where it goes back to;
## PKCE (RFC 7636, S256 only); the token endpoint's answers and refusals (RFC 6749). `OAuth` keeps
## and reads what these decide; the `expect`s below check them.
Rules := [].{

	## A client, as an authorization request names it: its `client_id`, the name it goes by, the
	## redirect URIs it lists, and how it is known. `Document(host)`: its client_id is the https
	## URL of its metadata document (a Client ID Metadata Document), on that host, which vouches for
	## the name. `Registered`: it registered itself (RFC 7591), and its name is whatever it said.
	Client : { id : Str, name : Str, redirect_uris : List(Str), kind : [Document(Str), Registered] }

	## Where the server is and what its tokens are for: its issuer (the app's origin,
	## `https://app.example.com`) and the resource's URL (`https://app.example.com/mcp`, RFC 8707).
	Where : { issuer : Str, resource : Str }

	## An authorization request that may go ahead, for the consent page to show and the app to
	## approve (`OAuth.approve!`) or decline: the client, where it is sent back to (one of its
	## redirect URIs), its state and PKCE challenge, the resource its tokens will be for, and the
	## issuer, which the answer names (`iss`, RFC 9207).
	Asked : { client : Rules.Client, redirect_uri : Str, state : [None, Some(Str)], code_challenge : Str, resource : Str, issuer : Str }

	## The server's metadata (RFC 8414), as JSON: the endpoints at the issuer's paths, the
	## registration endpoint when it takes registrations (`register`), the code flow with PKCE (S256)
	## for public clients alone, and clients known by their metadata documents.
	metadata : { issuer : Str, authorize : Str, token : Str, register : [None, Some(Str)] } -> Str
	metadata = |at| {
		texts = |items| Ok(Array(items.map(|item| String(item))))
		JsonValue.to_str(
			JsonValue.object_of([
				{ name: "issuer", value: Ok(String(at.issuer)) },
				{ name: "authorization_endpoint", value: Ok(String("${at.issuer}${at.authorize}")) },
				{ name: "token_endpoint", value: Ok(String("${at.issuer}${at.token}")) },
				{
					name: "registration_endpoint",
					value: match at.register {
						Some(path) => Ok(String("${at.issuer}${path}"))
						None => Err(Absent)
					},
				},
				{ name: "response_types_supported", value: texts(["code"]) },
				{ name: "grant_types_supported", value: texts(["authorization_code", "refresh_token"]) },
				{ name: "code_challenge_methods_supported", value: texts(["S256"]) },
				{ name: "token_endpoint_auth_methods_supported", value: texts(["none"]) },
				{ name: "client_id_metadata_document_supported", value: Ok(Boolean(Bool.True)) },
				{ name: "authorization_response_iss_parameter_supported", value: Ok(Boolean(Bool.True)) },
			]),
		)
	}

	# Clients known by their metadata documents.

	## Whether a client_id names a metadata document (a URL: it has a scheme), rather than a client
	## that registered (an id this server made, which has none).
	is_document : Str -> Bool
	is_document = |client_id| client_id.contains(":")

	## Why `client_id` can't be a metadata document's URL: it must be a canonical https URL with a
	## path, on a public host name, without credentials, port or fragment. `Local` (under `--dev`)
	## takes one on this machine too (`localhost`, `127.0.0.1`, `[::1]`; http, any port), for a
	## client being made.
	document_refusal : Str, [Public, Local] -> [None, Some(Str)]
	document_refusal = |client_id, reach|
		match client_id.split_first(":") {
			Err(_) => Some("The client_id is not a URL.")
			Ok(parts) if parts.before.is_empty() => Some("The client_id is not a URL.")
			Ok(parts) =>
				match Url.address(client_id) {
					Err(NotAUrl) =>
						if (parts.before.with_ascii_lowercased() == "https") Some("The client_id must be a plain https URL.") else Some("The client_id must be an https URL.")
					Ok(address) => {
						local =
							match reach {
								Local => loopback_host(address.host)
								Public => Bool.False
							}
						if address.scheme != "https" and !local {
							Some("The client_id must be an https URL.")
						} else if !Url.canonical(client_id) or !address.username.is_empty() or !address.password.is_empty() or !address.fragment.is_empty() or (!address.port.is_empty() and !local) {
							Some("The client_id must be a plain https URL.")
						} else if address.path == "/" {
							Some("The client_id must have a path.")
						} else if !local and !public_host(address.host) {
							Some("The client_id must be on a public host name.")
						} else {
							None
						}
					}
				}
		}

	## What fetching a client's metadata document came to: its answer's status and text, an answer
	## too large to read, or none at all.
	Fetched : [Answered({ status : U16, body : Str }), TooLarge, Unreachable]

	## A client from its metadata document, as fetched: it must answer 200 itself (no redirects).
	client_from_fetch : Str, Rules.Fetched -> Try(Rules.Client, [Refused(Str)])
	client_from_fetch = |client_id, fetched|
		match fetched {
			TooLarge => Err(Refused("The client's metadata is too large."))
			Unreachable => Err(Refused("The client's metadata could not be fetched."))
			Answered(answer) if answer.status != 200 => Err(Refused("The client's metadata answered ${answer.status.to_str()}."))
			Answered(answer) => client_from_document(client_id, answer.body)
		}

	## A client from its metadata document's text: it names this client_id, a name, and redirect
	## URIs that are all https or loopback; and it is a public client.
	client_from_document : Str, Str -> Try(Rules.Client, [Refused(Str)])
	client_from_document = |client_id, text| {
		document = JsonValue.parse(text).map_err(|_| Refused("The client's metadata is not JSON."))?
		if document.get("client_id") != Ok(String(client_id)) {
			return Err(Refused("The client's metadata names a different client_id."))
		}
		name =
			match document.get("client_name") {
				Ok(String(given)) => given.trim()
				_ => ""
			}
		if name.is_empty() {
			return Err(Refused("The client's metadata has no client_name."))
		}
		uris =
			match document.get("redirect_uris") {
				Ok(Array(items)) => {
					texts = items.keep_oks(redirect_text)
					if (texts.len() == items.len()) texts else []
				}
				_ => []
			}
		if uris.is_empty() {
			return Err(Refused("The client's redirect_uris must be https or loopback addresses."))
		}
		match document.get("token_endpoint_auth_method") {
			Err(Missing) | Ok(String("none")) => Ok({ id: client_id, name: first_characters(name, 100), redirect_uris: uris, kind: Document(Url.host_of(client_id)) })
			_ => Err(Refused("Only public clients are taken (token_endpoint_auth_method \"none\")."))
		}
	}

	# Clients that register (RFC 7591).

	## What a client registers as: the name it gives and its redirect URIs.
	Registering : { name : Str, redirect_uris : List(Str) }

	## Why a registration is refused (RFC 7591, 3.2.2): its redirect URIs, or anything else.
	RegistrationError : { error : [InvalidRedirectUri, InvalidClientMetadata], description : Str }

	## Reads a registration's JSON. It must be an object with 1 to 10 redirect URIs, each https or
	## loopback, and a `client_name`; `grant_types` and `response_types`, when given, must include the
	## code flow's. Every client registered is a public one: whatever `token_endpoint_auth_method` it
	## asks for, it gets "none" (RFC 7591 lets the server replace what it doesn't support), and it
	## proves itself with PKCE alone.
	registering : Str -> Try(Rules.Registering, Rules.RegistrationError)
	registering = |text| {
		metadata_problem = |description| Err({ error: InvalidClientMetadata, description })
		document =
			match JsonValue.parse(text) {
				Ok(value) if value.is_object() => value
				_ => return metadata_problem("Send the client's metadata as a JSON object.")
			}
		uris =
			match document.get("redirect_uris") {
				Ok(Array(items)) if !items.is_empty() => items
				_ => return Err({ error: InvalidRedirectUri, description: "redirect_uris is required: https or loopback addresses." })
			}
		if uris.len() > max_redirect_uris {
			return Err({ error: InvalidRedirectUri, description: "Give at most ${max_redirect_uris.to_str()} redirect_uris." })
		}
		texts = uris.keep_oks(redirect_text)
		if texts.len() != uris.len() {
			return Err({ error: InvalidRedirectUri, description: "Each redirect_uri must be an https or loopback http address, without a fragment." })
		}
		name =
			match document.get("client_name") {
				Ok(String(given)) => given.trim()
				_ => ""
			}
		if name.is_empty() {
			return metadata_problem("client_name is required.")
		}
		match document.get("grant_types") {
			Err(Missing) => {}
			Ok(Array(items)) if items.contains(String("authorization_code")) => {}
			_ => return metadata_problem("Only the authorization_code grant (and refresh_token) is supported.")
		}
		match document.get("response_types") {
			Err(Missing) => {}
			Ok(Array(items)) if items.contains(String("code")) => {}
			_ => return metadata_problem("Only the code response type is supported.")
		}
		Ok({ name: first_characters(name, 100), redirect_uris: texts })
	}

	## The answer to a registration (RFC 7591, 3.2.1), as JSON: the client_id made for it, when (in
	## seconds since 1970), and the metadata it is registered with.
	registered_json : { id : Str, name : Str, redirect_uris : List(Str), issued_s : I64 } -> Str
	registered_json = |client| {
		texts = |items| Array(items.map(|item| String(item)))
		JsonValue.to_str(
			Object([
				{ name: "client_id", value: String(client.id) },
				{ name: "client_id_issued_at", value: JsonValue.int(client.issued_s) },
				{ name: "client_name", value: String(client.name) },
				{ name: "redirect_uris", value: texts(client.redirect_uris) },
				{ name: "grant_types", value: texts(["authorization_code", "refresh_token"]) },
				{ name: "response_types", value: texts(["code"]) },
				{ name: "token_endpoint_auth_method", value: String("none") },
			]),
		)
	}

	## A registration's refusal, as JSON.
	registration_error_json : Rules.RegistrationError -> Str
	registration_error_json = |problem| {
		code =
			match problem.error {
				InvalidRedirectUri => "invalid_redirect_uri"
				InvalidClientMetadata => "invalid_client_metadata"
			}
		JsonValue.to_str(Object([{ name: "error", value: String(code) }, { name: "error_description", value: String(problem.description) }]))
	}

	## A registered client's redirect URIs as its row keeps them: one a line (a URI has no line
	## breaks), and back.
	lines : List(Str) -> Str
	lines = |uris| Str.join_with(uris, "\n")

	from_lines : Str -> List(Str)
	from_lines = |text| text.split_on("\n").keep_if(|line| !line.is_empty())

	# Redirect URIs.

	## A loopback redirect URI (RFC 8252: an app on this computer, which picks a port each time).
	is_loopback : Str -> Bool
	is_loopback = |uri| loopback_key(uri) != None

	## Whether a client may be sent back to `requested`: one of its redirect URIs, or a loopback one
	## of them on any port.
	redirect_allowed : Rules.Client, Str -> Bool
	redirect_allowed = |client, requested|
		client.redirect_uris.contains(requested)
			or (
				match loopback_key(requested) {
					Some(key) => client.redirect_uris.any(|uri| loopback_key(uri) == Some(key))
					None => Bool.False
				}
			)

	# Authorization.

	## Checks an authorization request (its query's fields) once its client is known. Until the
	## redirect URI is known to be the client's, a problem is the person's to see (`Problem`); after,
	## it goes back to the client (`Back`, where to send the browser, RFC 6749 4.1.2.1).
	authorization : List((Str, Str)), Rules.Where, Rules.Client -> [Allowed(Rules.Asked), Problem(Str), Back(Str)]
	authorization = |params, at, client| {
		redirect_uri = Url.field(params, "redirect_uri")
		if !redirect_allowed(client, redirect_uri) {
			return Problem("The redirect_uri is not one ${client.name} lists.")
		}
		state = Url.param(params, "state")
		back = |error, description|
			Back(Url.with_params(redirect_uri, [("error", Some(error)), ("error_description", Some(description)), ("state", state), ("iss", Some(at.issuer))]))
		if Url.param(params, "response_type") != Some("code") {
			return back("unsupported_response_type", "Only the authorization code flow is supported.")
		}
		code_challenge = Url.field(params, "code_challenge")
		if Url.param(params, "code_challenge_method") != Some("S256") or !is_challenge(code_challenge) {
			return back("invalid_request", "PKCE with S256 is required.")
		}
		match Url.param(params, "resource") {
			Some(resource) if !is_resource(resource, at.resource) => back("invalid_target", "Tokens are issued for ${at.resource} only.")
			_ => Allowed({ client, redirect_uri, state, code_challenge, resource: at.resource, issuer: at.issuer })
		}
	}

	## Where an approved request goes back to, with its code.
	approved : Rules.Asked, Str -> Str
	approved = |asked, code| Url.with_params(asked.redirect_uri, [("code", Some(code)), ("state", asked.state), ("iss", Some(asked.issuer))])

	## Where a declined request goes back to.
	declined : Rules.Asked -> Str
	declined = |asked|
		Url.with_params(asked.redirect_uri, [("error", Some("access_denied")), ("error_description", Some("The person declined.")), ("state", asked.state), ("iss", Some(asked.issuer))])

	# PKCE and tokens.

	## A PKCE S256 challenge: 43 base64url characters.
	is_challenge : Str -> Bool
	is_challenge = |text| text.count_utf8_bytes() == 43 and text.to_utf8().all(|byte| word_byte(byte) or byte == '-')

	## A PKCE verifier: 43 to 128 of the unreserved characters.
	is_verifier : Str -> Bool
	is_verifier = |text| {
		length = text.count_utf8_bytes()
		length >= 43 and length <= 128 and text.to_utf8().all(|byte| word_byte(byte) or ".~-".to_utf8().contains(byte))
	}

	## PKCE's S256 challenge for `verifier`: base64url of its SHA-256.
	challenge : Str -> Str
	challenge = |verifier| hash(verifier)

	## A new code, token or client_id from random bytes (32 of them): base64url.
	token : List(U8) -> Str
	token = |random| Base64.url_encode(random)

	## How a code or a token is kept: its SHA-256, base64url.
	hash : Str -> Str
	hash = |text| Base64.url_encode(Sha256.hash(text.to_utf8()))

	## Whether a `resource` names the resource's URL (scheme and host in any case).
	is_resource : Str, Str -> Bool
	is_resource = |resource, expected|
		match Url.address(resource) {
			Ok(parts) => Url.href(parts) == expected
			Err(NotAUrl) => Bool.False
		}

	## The tokens the token endpoint answers with.
	TokenSet : { access_token : Str, token_type : Str, expires_in : I64, refresh_token : Str }

	## The token endpoint's refusals (RFC 6749 5.2, and RFC 8707's `invalid_target`).
	ErrorCode : [InvalidRequest, InvalidClient, InvalidGrant, UnsupportedGrantType, InvalidTarget]

	## A refusal and why.
	TokenError : { error : Rules.ErrorCode, description : Str }

	## A refusal's code as RFC 6749 writes it.
	error_code : Rules.ErrorCode -> Str
	error_code = |code|
		match code {
			InvalidRequest => "invalid_request"
			InvalidClient => "invalid_client"
			InvalidGrant => "invalid_grant"
			UnsupportedGrantType => "unsupported_grant_type"
			InvalidTarget => "invalid_target"
		}

	## The status a refusal answers with: 401 for `invalid_client`, 400 for the others.
	error_status : Rules.ErrorCode -> U16
	error_status = |code|
		match code {
			InvalidClient => 401
			InvalidRequest | InvalidGrant | UnsupportedGrantType | InvalidTarget => 400
		}

	## The token endpoint's JSON for tokens.
	token_set_json : Rules.TokenSet -> Str
	token_set_json = |tokens|
		JsonValue.to_str(Object([{ name: "access_token", value: String(tokens.access_token) }, { name: "token_type", value: String(tokens.token_type) }, { name: "expires_in", value: JsonValue.int(tokens.expires_in) }, { name: "refresh_token", value: String(tokens.refresh_token) }]))

	## The token endpoint's JSON for a refusal.
	token_error_json : Rules.TokenError -> Str
	token_error_json = |problem| JsonValue.to_str(Object([{ name: "error", value: String(error_code(problem.error)) }, { name: "error_description", value: String(problem.description) }]))

	## What a code was issued for, which a token request must match.
	Issued : { client_id : Str, redirect_uri : Str, code_challenge : Str }

	## Why a live code isn't traded for tokens (the token request's fields, its verifier): another
	## client or redirect URI, a verifier that doesn't match its challenge, or another resource.
	code_refusal : Rules.Issued, List((Str, Str)), Str -> [None, Some(Rules.TokenError)]
	code_refusal = |issued, form, resource|
		if issued.client_id != Url.field(form, "client_id") or Url.param(form, "redirect_uri") != Some(issued.redirect_uri) {
			Some({ error: InvalidGrant, description: "The code was issued to another client or redirect_uri." })
		} else {
			verifier = Url.field(form, "code_verifier")
			if !is_verifier(verifier) or challenge(verifier) != issued.code_challenge {
				Some({ error: InvalidGrant, description: "The code_verifier does not match." })
			} else {
				match Url.param(form, "resource") {
					Some(asked) if !is_resource(asked, resource) => Some({ error: InvalidTarget, description: "Tokens are issued for ${resource} only." })
					_ => None
				}
			}
		}

	## The first `count` characters of `text` (code points).
	first_characters : Str, U64 -> Str
	first_characters = |text, count| {
		bytes = text.to_utf8()
		var $starts = 0.U64
		var $end = 0.U64
		for byte in bytes {
			if byte < 0x80 or byte >= 0xC0 {
				$starts = $starts + 1
			}
			if $starts <= count {
				$end = $end + 1
			}
		}
		Str.from_utf8_lossy(bytes.take_first($end))
	}
}

## How many redirect URIs a client may register.
max_redirect_uris : U64
max_redirect_uris = 10

word_byte : U8 -> Bool
word_byte = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '_'

## A host name, not localhost or an IP address.
public_host : Str -> Bool
public_host = |host|
	host
		!= "localhost"
		and !host.ends_with(".localhost")
		and !host.starts_with("[")
		and !host.to_utf8().all(|byte| (byte >= '0' and byte <= '9') or byte == '.')

## A host on this machine.
loopback_host : Str -> Bool
loopback_host = |host| ["localhost", "127.0.0.1", "[::1]"].contains(host)

## A loopback redirect URI without its port.
loopback_key : Str -> [None, Some(Str)]
loopback_key = |uri|
	match Url.address(uri) {
		Ok(parts) if parts.scheme == "http" and loopback_host(parts.host) =>
			Some("${parts.host}${parts.path}${if (parts.query == "?") "" else parts.query}")
		_ => None
	}

## A redirect URI from a client's list, if it is one: https, or loopback http; no fragment.
redirect_text : JsonValue -> Try(Str, [NotRedirect])
redirect_text = |item|
	match item {
		String(uri) =>
			match Url.address(uri) {
				Ok(parts) if parts.fragment.is_empty() and (parts.scheme == "https" or Rules.is_loopback(uri)) => Ok(uri)
				_ => Err(NotRedirect)
			}
		_ => Err(NotRedirect)
	}

# What a server at an issuer takes, and a client known by its metadata document.
issuer : Str
issuer = "https://app.example.com"

our_resource : Str
our_resource = "${issuer}/mcp"

our_server : Rules.Where
our_server = { issuer, resource: our_resource }

example_client : Str
example_client = "https://client.example.com/oauth/metadata.json"

example_document : Str
example_document = "{\"client_id\":\"${example_client}\",\"client_name\":\"Example Agent\",\"redirect_uris\":[\"http://localhost/callback\",\"http://127.0.0.1/callback\"],\"grant_types\":[\"authorization_code\",\"refresh_token\"],\"response_types\":[\"code\"],\"token_endpoint_auth_method\":\"none\"}"

agent : Rules.Client
agent = { id: example_client, name: "Example Agent", redirect_uris: ["http://localhost/callback", "http://127.0.0.1/callback"], kind: Document("client.example.com") }

example_verifier : Str
example_verifier = "a-verifier-that-is-long-enough-to-be-one-0123456789"

authorize_params : List((Str, Str)) -> List((Str, Str))
authorize_params = |changes| {
	base = [
		("response_type", "code"),
		("client_id", example_client),
		("redirect_uri", "http://localhost:53682/callback"),
		("state", "state-1"),
		("code_challenge", Rules.challenge(example_verifier)),
		("code_challenge_method", "S256"),
		("resource", our_resource),
	]
	base.map(|(name, value)| changes.find_first(|(changed, _)| changed == name).map_ok(|(_, new_value)| (name, new_value)).ok_or((name, value)))
		.keep_if(|(_, value)| value != "-")
}

## The error a request is sent back with, after checking it is sent to the right place.
back_error : List((Str, Str)) -> Str
back_error = |changes|
	match Rules.authorization(authorize_params(changes), our_server, agent) {
		Back(url) =>
			match url.split_first("?") {
				Ok({ before: "http://localhost:53682/callback", after: query }) => {
					fields = Url.parse(query)
					if (Url.field(fields, "state") == "state-1" and Url.field(fields, "iss") == issuer) Url.field(fields, "error") else "wrong state or iss"
				}
				_ => "sent elsewhere"
			}
		_ => "not sent back"
	}

answered_with : U16, Str -> Rules.Fetched
answered_with = |status, body| Answered({ status, body })

registration : Str -> Try(Rules.Registering, [InvalidRedirectUri, InvalidClientMetadata])
registration = |text| Rules.registering(text).map_err(|problem| problem.error)

# The metadata names the endpoints, and the registration endpoint only when there is one.
expect {
	metadata = JsonValue.parse(Rules.metadata({ issuer, authorize: "/oauth/authorize", token: "/oauth/token", register: None })) ?? Null
	metadata.get("issuer")
		== Ok(String(issuer))
		and metadata.get("authorization_endpoint")
			== Ok(String("${issuer}/oauth/authorize"))
		and metadata.get("token_endpoint")
			== Ok(String("${issuer}/oauth/token"))
		and metadata.get("code_challenge_methods_supported")
			== Ok(Array([String("S256")]))
		and metadata.get("token_endpoint_auth_methods_supported")
			== Ok(Array([String("none")]))
		and metadata.get("client_id_metadata_document_supported")
			== Ok(Boolean(Bool.True))
		and metadata.get("authorization_response_iss_parameter_supported")
			== Ok(Boolean(Bool.True))
		and metadata.get("registration_endpoint")
			== Err(Missing)
}
expect {
	metadata = JsonValue.parse(Rules.metadata({ issuer, authorize: "/oauth/authorize", token: "/oauth/token", register: Some("/oauth/register") })) ?? Null
	metadata.get("registration_endpoint") == Ok(String("${issuer}/oauth/register"))
}

# A client known by its metadata document is a plain https URL on a public host.
expect Rules.document_refusal(example_client, Public) == None
expect
	[
		"agent",
		"http://client.example.com/c",
		"https://client.example.com/",
		"https://client.example.com",
		"https://client.example.com:8443/c",
		"https://client.example.com/c#x",
		"https://user@client.example.com/c",
		"https://client.example.com/a/../c",
		"https://CLIENT.example.com/c",
		"https://localhost/c",
		"https://127.0.0.1/c",
		"https://[::1]/c",
		"javascript:alert(1)",
	].all(|bad| Rules.document_refusal(bad, Public) != None)
expect Rules.document_refusal("agent", Public) == Some("The client_id is not a URL.")
expect Rules.document_refusal("http://client.example.com/c", Public) == Some("The client_id must be an https URL.")
expect Rules.document_refusal("https://client.example.com/", Public) == Some("The client_id must have a path.")
expect Rules.document_refusal("https://dev.localhost/c", Public) == Some("The client_id must be on a public host name.")
# Under --dev, one on this machine too, on any port.
expect Rules.document_refusal("http://127.0.0.1:5173/client.json", Local) == None
expect Rules.document_refusal("http://localhost:5173/client.json", Local) == None
expect Rules.document_refusal("http://client.example.com/c", Local) == Some("The client_id must be an https URL.")
expect Rules.document_refusal("http://127.0.0.1:5173/client.json", Public) != None
expect Rules.is_document(example_client) and !Rules.is_document("dGhpcy1pcy1hLWNsaWVudA")

# Read from its metadata document, which must name it and list redirect URIs.
expect Rules.client_from_fetch(example_client, answered_with(200, example_document)) == Ok(agent)
expect Rules.client_from_document(example_client, example_document.replace_first(example_client, "https://elsewhere.example/c")) == Err(Refused("The client's metadata names a different client_id."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"Example Agent\"", "\"  \"")) == Err(Refused("The client's metadata has no client_name."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"Example Agent\"", "7")) == Err(Refused("The client's metadata has no client_name."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"http://localhost/callback\",\"http://127.0.0.1/callback\"", "")) == Err(Refused("The client's redirect_uris must be https or loopback addresses."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"http://localhost/callback\"", "\"myapp://cb\"")) == Err(Refused("The client's redirect_uris must be https or loopback addresses."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"http://localhost/callback\"", "\"http://elsewhere.example/cb\"")) == Err(Refused("The client's redirect_uris must be https or loopback addresses."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"http://localhost/callback\"", "\"https://client.example.com/cb#x\"")) == Err(Refused("The client's redirect_uris must be https or loopback addresses."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"none\"", "\"client_secret_basic\"")) == Err(Refused("Only public clients are taken (token_endpoint_auth_method \"none\")."))
expect Rules.client_from_document(example_client, example_document.replace_first("\"none\"", "null")) == Err(Refused("Only public clients are taken (token_endpoint_auth_method \"none\")."))
expect Rules.client_from_document(example_client, example_document.replace_first(",\"token_endpoint_auth_method\":\"none\"", "")) == Ok(agent)
expect Rules.client_from_document(example_client, "[1]") == Err(Refused("The client's metadata names a different client_id."))
expect Rules.client_from_document(example_client, "{\"client_id\":\"${example_client}\",\"client_name\":\"${"ż".repeat(101)}\",\"redirect_uris\":[\"https://a.example/cb\"]}").map_ok(|client| client.name) == Ok("ż".repeat(100))

# Refused when the document is missing, redirected, too large, not JSON or out of reach.
expect Rules.client_from_fetch(example_client, answered_with(404, "")) == Err(Refused("The client's metadata answered 404."))
expect Rules.client_from_fetch(example_client, answered_with(302, "")) == Err(Refused("The client's metadata answered 302."))
expect Rules.client_from_fetch(example_client, TooLarge) == Err(Refused("The client's metadata is too large."))
expect Rules.client_from_fetch(example_client, answered_with(200, "<html>")) == Err(Refused("The client's metadata is not JSON."))
expect Rules.client_from_fetch(example_client, Unreachable) == Err(Refused("The client's metadata could not be fetched."))

# A registration: a name and https or loopback redirect URIs; a public client whatever it asks.
expect registration("{\"client_name\":\" Agent \",\"redirect_uris\":[\"http://127.0.0.1:33418/auth/callback\"],\"grant_types\":[\"authorization_code\",\"refresh_token\"],\"response_types\":[\"code\"],\"token_endpoint_auth_method\":\"none\"}") == Ok({ name: "Agent", redirect_uris: ["http://127.0.0.1:33418/auth/callback"] })
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"https://agent.example/cb\"],\"token_endpoint_auth_method\":\"client_secret_basic\"}") == Ok({ name: "Agent", redirect_uris: ["https://agent.example/cb"] })
expect registration("[]") == Err(InvalidClientMetadata)
expect registration("not json") == Err(InvalidClientMetadata)
expect registration("{\"client_name\":\"Agent\"}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[]}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"http://agent.example/cb\"]}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"agent://cb\"]}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"https://agent.example/cb#x\"]}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[7]}") == Err(InvalidRedirectUri)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[${Str.join_with(List.repeat("\"https://agent.example/cb\"", 11), ",")}]}") == Err(InvalidRedirectUri)
expect registration("{\"redirect_uris\":[\"https://agent.example/cb\"]}") == Err(InvalidClientMetadata)
expect registration("{\"client_name\":\"  \",\"redirect_uris\":[\"https://agent.example/cb\"]}") == Err(InvalidClientMetadata)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"https://agent.example/cb\"],\"grant_types\":[\"client_credentials\"]}") == Err(InvalidClientMetadata)
expect registration("{\"client_name\":\"Agent\",\"redirect_uris\":[\"https://agent.example/cb\"],\"response_types\":[\"token\"]}") == Err(InvalidClientMetadata)
expect Rules.registered_json({ id: "c1", name: "Agent", redirect_uris: ["https://agent.example/cb"], issued_s: 1700000000 }) == "{\"client_id\":\"c1\",\"client_id_issued_at\":1700000000,\"client_name\":\"Agent\",\"redirect_uris\":[\"https://agent.example/cb\"],\"grant_types\":[\"authorization_code\",\"refresh_token\"],\"response_types\":[\"code\"],\"token_endpoint_auth_method\":\"none\"}"
expect Rules.registration_error_json({ error: InvalidRedirectUri, description: "No." }) == "{\"error\":\"invalid_redirect_uri\",\"error_description\":\"No.\"}"
expect Rules.from_lines(Rules.lines(["https://a.example/cb", "http://127.0.0.1/cb"])) == ["https://a.example/cb", "http://127.0.0.1/cb"]

# Sent back to an address it lists; loopback ones on any port.
expect {
	client : Rules.Client
	client = { id: example_client, name: "Agent", redirect_uris: ["https://client.example.com/auth/callback", "http://localhost/callback"], kind: Registered }
	Rules.redirect_allowed(client, "https://client.example.com/auth/callback")
		and Rules.redirect_allowed(client, "http://localhost:53682/callback")
		and Rules.redirect_allowed(client, "http://localhost/callback")
		and !Rules.redirect_allowed(client, "http://localhost:53682/other")
		and !Rules.redirect_allowed(client, "http://127.0.0.1:53682/callback")
		and !Rules.redirect_allowed(client, "https://client.example.com:444/auth/callback")
		and !Rules.redirect_allowed(client, "https://client.example.com/auth/callback?x=1")
}

# Authorization takes a PKCE request for the resource.
expect Rules.authorization(authorize_params([]), our_server, agent) == Allowed({ client: agent, redirect_uri: "http://localhost:53682/callback", state: Some("state-1"), code_challenge: Rules.challenge(example_verifier), resource: our_resource, issuer })
expect
	match Rules.authorization(authorize_params([("resource", "HTTPS://App.Example.Com/mcp")]), our_server, agent) {
		Allowed(asked) => asked.resource == our_resource
		_ => Bool.False
	}
expect
	match Rules.authorization(authorize_params([("resource", "-"), ("state", "-")]), our_server, agent) {
		Allowed(asked) => asked.resource == our_resource and asked.state == None
		_ => Bool.False
	}

# Problems show before the redirect URI is trusted, and go back after.
expect Rules.authorization(authorize_params([("redirect_uri", "https://elsewhere.example/cb")]), our_server, agent) == Problem("The redirect_uri is not one Example Agent lists.")
expect back_error([("response_type", "token")]) == "unsupported_response_type"
expect back_error([("code_challenge_method", "plain")]) == "invalid_request"
expect back_error([("code_challenge", "short")]) == "invalid_request"
expect back_error([("resource", "https://other.example/mcp")]) == "invalid_target"
expect {
	asked = { client: agent, redirect_uri: "http://localhost:53682/callback", state: Some("state-1"), code_challenge: Rules.challenge(example_verifier), resource: our_resource, issuer }
	Rules.declined(asked)
		== "http://localhost:53682/callback?error=access_denied&error_description=The+person+declined.&state=state-1&iss=https%3A%2F%2Fapp.example.com"
		and Rules.approved(asked, "c/1")
			== "http://localhost:53682/callback?code=c%2F1&state=state-1&iss=https%3A%2F%2Fapp.example.com"
}

# PKCE, RFC 7636's own example.
expect Rules.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
expect Rules.is_challenge(Rules.challenge(example_verifier)) and !Rules.is_challenge("short")
expect Rules.is_verifier(example_verifier) and !Rules.is_verifier("short") and !Rules.is_verifier("${example_verifier} ")

# A code goes to the client and redirect URI it was issued to, with its verifier, for this resource.
expect {
	issued = { client_id: example_client, redirect_uri: "http://localhost:53682/callback", code_challenge: Rules.challenge(example_verifier) }
	given = |changes| {
		fields = authorize_params(changes).keep_if(|(name, _)| name == "client_id" or name == "redirect_uri" or name == "resource")
		given_verifier =
			match Url.param(changes, "code_verifier") {
				Some(text) => text
				None => example_verifier
			}
		fields.append(("code_verifier", given_verifier))
	}
	refusal = |changes|
		match Rules.code_refusal(issued, given(changes), our_resource) {
			Some(problem) => Some(problem.error)
			None => None
		}
	refusal([])
		== None
		and refusal([("code_verifier", "${example_verifier}x")])
			== Some(InvalidGrant)
		and refusal([("code_verifier", "short")])
			== Some(InvalidGrant)
		and refusal([("client_id", "https://elsewhere.example/c")])
			== Some(InvalidGrant)
		and refusal([("redirect_uri", "http://localhost:1/callback")])
			== Some(InvalidGrant)
		and refusal([("resource", "https://other.example/mcp")])
			== Some(InvalidTarget)
}
expect Rules.token_set_json({ access_token: "a", token_type: "Bearer", expires_in: 3600, refresh_token: "r" }) == "{\"access_token\":\"a\",\"token_type\":\"Bearer\",\"expires_in\":3600,\"refresh_token\":\"r\"}"
expect Rules.token_error_json({ error: InvalidTarget, description: "No." }) == "{\"error\":\"invalid_target\",\"error_description\":\"No.\"}"
expect Rules.error_status(InvalidClient) == 401 and Rules.error_status(InvalidGrant) == 400
expect Rules.hash("abc") == "ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0"
expect Rules.first_characters("Zażółć", 3) == "Zaż"
