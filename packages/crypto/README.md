# crypto

Hashes, MACs, key derivation and the encodings their bytes travel in, for Roc Solid apps: SHA-256,
HMAC-SHA256, HKDF-SHA256, Base64, hexadecimal and percent-decoding; SHA-1, HMAC-SHA1 and Base32, for
authenticator apps' codes (TOTP, which packages/auth's two-factor sign-in uses); UUIDs, version 7
and version 4, as text; a small stable hash for buckets; and RSA signatures checked
(RSASSA-PKCS1-v1_5 with SHA-256) with JSON Web Tokens signed so (`RS256`) read against a JSON Web
Key Set, as OpenID Connect providers sign their ID tokens. It is plain Roc on no platform, so the
server, a page in the browser and an `expect` all run the same code.

The docs site's [Crypto page](https://roc-solid.github.io/ecosystem/crypto) is the reference: a
signed link as an app writes one, the modules, every function's type, UUIDs, strict decoding,
constant time, how it is tested and what isn't here. The server platform's
[crypto page](https://roc-solid.github.io/platform/crypto) shows it with the platform's `Random`
and `AesGcm`, for tokens, signed links and sealed secrets.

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

A package that uses it (file-storage, push, auth, stripe, email and others) names it in its own header,
so an app that uses one of them doesn't have to name this one too.

## API

| Module | Function | What it does |
|---|---|---|
| `Sha256` | `hash : List(U8) -> List(U8)` | The 32-byte digest. |
| | `hex : List(U8) -> Str` | The digest as 64 lowercase hex digits, as `sha256sum` and AWS SigV4 write it. |
| | `chunks : List(List(U8)) -> List(U8)` | The digest of the pieces one after another, without joining them first. |
| | `block_size : U64` | 64, the bytes SHA-256 works on at a time (HMAC pads its key to this). |
| `Sha1` | `hash : List(U8) -> List(U8)` | The 20-byte SHA-1 digest, for HMAC-SHA1 (TOTP) and a WebSocket handshake's `Sec-WebSocket-Accept` alone: SHA-1 is broken for collisions, so never sign with it or keep a token's digest in it. |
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
| | `fnv1a : Str -> U64` | FNV-1a alone, without the mixing, as its authors publish it: for checking against their test values. |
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
| `Uuid` | `v7 : I64, List(U8) -> Str` | A version 7 UUID (RFC 9562) of a time (milliseconds since 1970, its low 48 bits) and the first 10 of the random bytes, in lowercase: ids made later sort after earlier ones. |
| | `v4 : List(U8) -> Str` | A version 4 UUID of the first 16 of the random bytes. |
| | `is_uuid : Str -> Bool` | Whether text is a UUID: hex digits (either case) in groups of 8, 4, 4, 4 and 12, with hyphens between. |
| `Rsa` | `verify_pkcs1_sha256 : Rsa.PublicKey, List(U8), List(U8) -> Bool` | Whether a signature (third) is the message (second) signed under the key with RSASSA-PKCS1-v1_5 and SHA-256 (RFC 8017, 8.2.2): the signature raised to `e` modulo `n` must be byte for byte the padding a signer makes of the digest, compared whole, never parsed. A modulus of 2048 to 8192 bits, odd; an exponent of at most 8 bytes, odd, at least 3; a signature of the modulus's length, below it. Anything else is `Bool.False`. |
| | `PublicKey : { n : List(U8), e : List(U8) }` | The modulus and the public exponent, big-endian bytes (a JSON Web Key's `n` and `e`, Base64url-decoded); leading zeros don't matter. |
| `Jwt` | `verify_rs256 : Str, List(Jwt.Key) -> Try(Str, [BadJwt, NotRs256, UnknownKey, BadSignature])` | A token's claims (their JSON text), if its header says `RS256` and one of the keys signed it: the key its `kid` names, or each key when the token or the key has no `kid`. `NotRs256` for any other `alg` (`none`, `HS256`: a token never chooses how it is checked); `UnknownKey` when no key has its `kid` (fetch the set again: the provider may have changed keys); `BadSignature` when none signed it. What the claims must say (issuer, audience, expiry, nonce) is the caller's to check. |
| | `keys : Str -> Try(List(Jwt.Key), [BadKeys])` | The RSA keys of a JSON Web Key Set's JSON (`{"keys":[{"kty":"RSA","kid":…,"n":…,"e":…}]}`, RFC 7517). A set with a key of another kind in it (an elliptic curve's) isn't read. |
| | `parse : Str -> Try(Jwt.Token, [BadJwt])` | A token's parts, unchecked: `alg`, `kid` ("" for none), the header and claims as JSON text, the bytes the signature covers, the signature. |
| | `Token : { alg : Str, kid : Str, header : Str, claims : Str, signed : List(U8), signature : List(U8) }` | What `parse` answers. |
| | `Key : { kid : Str, key : Rsa.PublicKey }` | A key of a set, with its `kid` ("" for none). |

## On a phone

Plain Roc runs the same everywhere: on the server, in the browser, on Android and on iOS, a digest,
a signature or a UUID is the same. Nothing here reaches past Roc, so there is nothing for a phone to
answer. Random bytes and encryption are the server platform's (`Random`, `AesGcm`).
