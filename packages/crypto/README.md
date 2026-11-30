# crypto

Hashes, MACs, key derivation and the encodings their bytes travel in, for Roc Solid apps: SHA-256,
HMAC-SHA256, HKDF-SHA256, Base64, hexadecimal and percent-decoding; SHA-1, HMAC-SHA1 and Base32, for
authenticator apps' codes (TOTP, which packages/auth's two-factor sign-in uses); UUIDs, version 7
and version 4, as text; and RSA signatures checked (RSASSA-PKCS1-v1_5 with SHA-256) with JSON Web
Tokens signed so (`RS256`) read against a JSON Web Key Set, as OpenID Connect providers sign their
ID tokens (packages/auth's native sign-in with Google, D-150). It is plain Roc on no platform, so
the server, a page in the browser and an `expect` all run the same code.

The user guide is the docs site's [Crypto page](https://roc-solid.github.io/ecosystem/crypto); the
server platform's [crypto page](https://roc-solid.github.io/platform/crypto) shows it with the
platform's `Random` and `AesGcm`, for tokens, signed links and sealed secrets.

## Installing it

Name the package in the app's header, beside the platform:

```roc
app [program] { crypto: "../packages/crypto/main.roc", pf: platform "../server/platform/main.roc" }
```

Then import the modules you use:

```roc
import crypto.Base64
import crypto.Hkdf
import crypto.Hmac
import crypto.Sha256

digest = Sha256.hex(token.to_utf8())                                # 64 hex digits; Sha256.hash gives 32 bytes
key = Hkdf.sha256(secret, salt, "links".to_utf8(), 32)?             # Try(List(U8), [TooLong])
signature = Base64.url_encode(Hmac.sha256(key, message))            # a link's signature
Hmac.verify_sha256(key, message, Base64.url_decode(given) ?? [])    # compared in constant time
```

## API

| Module | Function | What it does |
|---|---|---|
| `Sha256` | `hash : List(U8) -> List(U8)` | The 32-byte digest. |
| | `hex : List(U8) -> Str` | The digest as 64 lowercase hex digits, as `sha256sum` and AWS SigV4 write it. |
| | `chunks : List(List(U8)) -> List(U8)` | The digest of the pieces one after another, without joining them first. |
| | `block_size : U64` | 64, the bytes SHA-256 works on at a time (HMAC pads its key to this). |
| `Sha1` | `hash : List(U8) -> List(U8)` | The 20-byte SHA-1 digest, for HMAC-SHA1 (TOTP) alone: SHA-1 is broken for collisions, so never sign with it or keep a token's digest in it. |
| | `hex : List(U8) -> Str` | The digest as 40 lowercase hex digits, as `sha1sum` writes it. |
| | `block_size : U64` | 64. |
| `Hmac` | `sha256 : List(U8), List(U8) -> List(U8)` | The 32-byte HMAC-SHA256 of a message (second) under a key (first). |
| | `verify_sha256 : List(U8), List(U8), List(U8) -> Bool` | Whether a signature (third) is the HMAC of the message under the key, compared with `equal`. |
| | `sha1 : List(U8), List(U8) -> List(U8)` | The 20-byte HMAC-SHA1: what TOTP and HOTP codes are made of (RFC 6238, RFC 4226). HMAC-SHA1 doesn't rest on SHA-1's collisions (RFC 6194), but use `sha256` for anything new. |
| | `verify_sha1 : List(U8), List(U8), List(U8) -> Bool` | As `verify_sha256`, for HMAC-SHA1. |
| | `equal : List(U8), List(U8) -> Bool` | Whether two byte lists are the same, in constant time (see below). |
| `Hkdf` | `sha256 : List(U8), List(U8), List(U8), U64 -> Try(List(U8), [TooLong])` | `length` bytes of key material from a key, a salt and an `info` (the key's purpose): `expand(extract(key, salt), info, length)`. At most 255 × 32 = 8160 bytes; more is `TooLong`. |
| | `extract : List(U8), List(U8) -> List(U8)` | The 32-byte pseudorandom key of a key and a salt. An empty salt means 32 zero bytes, as the RFC says. |
| | `expand : List(U8), List(U8), U64 -> Try(List(U8), [TooLong])` | `length` bytes from a pseudorandom key and `info`. |
| `Hash` | `of : Str -> U64` | A small, stable hash of text, the same on every machine and in every build: FNV-1a (64 bits), mixed by MurmurHash3's finalizer. Not cryptographic: for buckets and shards (packages/flags' rollouts, packages/guard's tallies). |
| | `bucket : Str, U64 -> U64` | The text's place among `count` (0 up to `count - 1`); 0 when `count` is 0. |
| `Base64` | `encode : List(U8) -> Str` | The standard alphabet (`+`, `/`), padded with `=`. |
| | `encode_unpadded : List(U8) -> Str` | The standard alphabet, without padding. |
| | `url_encode : List(U8) -> Str` | The URL and filename alphabet (`-`, `_`), without padding: tokens in links. |
| | `url_encode_padded : List(U8) -> Str` | The URL alphabet, padded. |
| | `decode : Str -> Try(List(U8), [InvalidBase64])` | Standard Base64, padded or not. |
| | `url_decode : Str -> Try(List(U8), [InvalidBase64])` | URL-alphabet Base64, padded or not. |
| | `lines : List(U8) -> Str` | `encode`, in lines of 76 characters split by CRLF, as MIME wants a body. |
| `Base32` | `encode : List(U8) -> Str` | RFC 4648's Base32 (`A`–`Z`, `2`–`7`), padded with `=`. |
| | `encode_unpadded : List(U8) -> Str` | Without padding: an `otpauth://` URI's secret. |
| | `decode : Str -> Try(List(U8), [InvalidBase32])` | Either case (a person may type a secret in lowercase), padded or not. |
| `Hex` | `encode : List(U8) -> Str` | Two lowercase digits per byte. |
| | `decode : Str -> Try(List(U8), [InvalidHex])` | Either case; nothing else (no `0x`, no spaces). |
| `Percent` | `decode : Str -> Str` | `%XX` as the byte it stands for, anything else as it is: a URL's part (a path's segment, a user or a password in a URL). Lenient, as browsers are: a `%` that two hex digits don't follow (`100%`, `%zz`, `%+f`) stays as written; bytes that aren't UTF-8 become U+FFFD. |
| | `form_decode : Str -> Str` | As `decode`, and `+` as a space: a form's or a query's name or value (`application/x-www-form-urlencoded`). On the server platform, `Server.form_fields` reads a whole form so. |
| `Uuid` | `v7 : U64, List(U8) -> Str` | A version 7 UUID (RFC 9562) of a time (milliseconds since 1970, its low 48 bits) and the first 10 of the random bytes, in lowercase: ids made later sort after earlier ones. |
| | `v4 : List(U8) -> Str` | A version 4 UUID of the first 16 of the random bytes. |
| | `is_uuid : Str -> Bool` | Whether text is a UUID: hex digits (either case) in groups of 8, 4, 4, 4 and 12, with hyphens between. |
| `Rsa` | `verify_pkcs1_sha256 : Rsa.PublicKey, List(U8), List(U8) -> Bool` | Whether a signature (third) is the message (second) signed under the key with RSASSA-PKCS1-v1_5 and SHA-256 (RFC 8017, 8.2.2): the signature raised to `e` modulo `n` must be byte for byte the padding a signer makes of the digest, compared whole, never parsed. A modulus of 2048 to 8192 bits, odd; an exponent of at most 8 bytes, odd, at least 3; a signature of the modulus's length, below it. Anything else is `Bool.False`. |
| | `PublicKey : { n : List(U8), e : List(U8) }` | The modulus and the public exponent, big-endian bytes (a JSON Web Key's `n` and `e`, Base64url-decoded); leading zeros don't matter. |
| `Jwt` | `verify_rs256 : Str, List(Jwt.Key) -> Try(Str, [BadJwt, NotRs256, UnknownKey, BadSignature])` | A token's claims (their JSON text), if its header says `RS256` and one of the keys signed it: the key its `kid` names, or each key when the token or the key has no `kid`. `NotRs256` for any other `alg` (`none`, `HS256`: a token never chooses how it is checked); `UnknownKey` when no key has its `kid` (fetch the set again: the provider may have changed keys); `BadSignature` when none signed it. What the claims must say (issuer, audience, expiry, nonce) is the caller's to check. |
| | `keys : Str -> Try(List(Jwt.Key), [BadKeys])` | The RSA keys of a JSON Web Key Set's JSON (`{"keys":[{"kty":"RSA","kid":…,"n":…,"e":…}]}`, RFC 7517). A set with a key of another kind in it (an elliptic curve's) isn't read. |
| | `parse : Str -> Try(Jwt.Token, [BadJwt])` | A token's parts, unchecked: `alg`, `kid` ("" for none), the header and claims as JSON text, the bytes the signature covers, the signature. |

**Constant time.** `Hmac.equal` compares two lists of the same length to the end, whatever their
first difference, so the time it takes doesn't tell a forger how much of a signature was right.
Lists of different lengths are unequal at once: a signature's length is no secret.

**UUIDs.** Row ids an app makes: `Uuid.v7(Time.now_millis!({}), Random.bytes!(10))`.
The module is given the time and the random bytes rather than reading them, as the rest of the
package is plain Roc. A version 7 id leads with its time, so rows added by id go to the end of an
index rather than anywhere in it, and sorting by id sorts by when they were made (to the
millisecond: two in the same one are ordered by their random bits). It also tells anyone who sees
the id when it was made; a version 4 id says nothing. Both are text of 36 characters, the same in
SQLite's `text` and Postgres's `text` or `uuid`. A byte missing from the random ones counts as 0, so
give each its full count.

**Strict decoding.** Each value has exactly one text: only the alphabet asked for, no spaces or line
breaks, padding either left out or exactly right, and the unused bits of the last character zero.
Base32 and hex take either case, as people type them.

## How it is tested

Each module's `expect`s check it against published test vectors: NIST's SHA-256 and SHA-1 examples
(FIPS 180-4), every test case of RFC 4231 (HMAC-SHA256) and RFC 2202 (HMAC-SHA1), RFC 5869's
SHA-256 cases (HKDF), RFC 4648's (Base64, Base32, hex), RFC 9562's version 7 and version 4
examples (UUIDs), and RFC 7515's RS256 example (appendix A.2: `Rsa` and `Jwt`), with keys of the tests'
own of 2048, 3072 and 4096 bits (and one with `e` = 3) whose signatures and tokens Node's crypto made:
each checks, and a changed message, a bit of the signature flipped, a signature of another key or
length, a token naming another key, `alg` `none` or `HS256`, and a set with an elliptic curve's key
don't. `roc test packages/crypto/main.roc` runs them (`just test-rocx` runs every
package's). The server platform's tests
(`server/test/server.test.mjs`) also compare SHA-256, HMAC-SHA256, HKDF, Base64 and hex with Node's
`crypto`, through a running server, and packages/auth's example compares the authenticator codes
made of `Sha1`, `Hmac.sha1` and `Base32` with codes Node makes. `Sha256` wraps Roc's builtin
`Crypto.SHA256`; `Sha1` is Roc of its own (no builtin has it).

## Used by

`packages/storage` (S3's signatures, and the app's signed URLs), `packages/push` (Web Push's HKDF
and base64url keys), `packages/auth` (tokens' SHA-256, PKCE, two-factor sign-in's TOTP on
HMAC-SHA1, Base32 secrets and HKDF's sealing key, its users' version 7 ids, and the Google ID
tokens a phone app posts, checked with `Jwt`),
`packages/stripe` (webhook signatures checked with HMAC-SHA256, idempotency keys), `packages/email`
(Base64 for SMTP sign-in and MIME bodies), `packages/headless` (Chromium's screenshots, sent as
Base64), `packages/mcp`, `packages/tools` and `packages/ai` (images, audio and blobs as Base64),
and `packages/forms`, `packages/admin`, `packages/otel`, `packages/mcp` and `packages/auth`'s
sign-in errors (`Percent`, for queries, forms and URLs on no platform), and `packages/flags` and
`packages/guard` (`Hash`: a user's place in a rollout, a key's shard). Each names this package in its own header, so an app that uses one of them doesn't have to
name this one too.

## What isn't here

- Encryption and random bytes need the operating system, so they are the server platform's:
  `AesGcm` (AES-256-GCM, by the host) and `Random` (bytes from the system's secure generator). A key
  for `AesGcm` comes from `Random.bytes!(32)`, or from the app's secret through `Hkdf`.
- Password hashing (bcrypt, scrypt, Argon2): not yet. SHA-256 and HKDF are too fast for passwords.
- Public-key cryptography is the server platform's too, as much as Web Push needs: `P256` (ES256
  signatures, ECDH with a key pair made for one call, D-080; and a new key pair, D-097). Here, in
  plain Roc: RSA signatures checked (`Rsa`, `Jwt`'s RS256). Not yet: RSA signing or encryption, PSS,
  ES256 tokens checked (`Jwt` reads RS256 alone), other curves.