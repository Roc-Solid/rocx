## Crypto: hashes, MACs, key derivation, RSA signatures checked, and the encodings their bytes
## travel in. SHA-256 (`Sha256`), SHA-1 for authenticator apps' codes alone (`Sha1`), HMAC-SHA256
## and HMAC-SHA1 (`Hmac`, with a comparison that takes the same time however much matched),
## HKDF-SHA256 (`Hkdf`), Base64 in both alphabets (`Base64`), Base32 (`Base32`), hexadecimal
## (`Hex`), percent-decoding, as URLs and forms carry bytes (`Percent`), UUIDs as text, version 7
## and version 4 (`Uuid`), RSASSA-PKCS1-v1_5 signatures with SHA-256 checked (`Rsa`), and JSON Web
## Tokens signed so (`RS256`) checked against a JSON Web Key Set (`Jwt`), as OpenID Connect
## providers sign ID tokens.
## It is plain Roc, on no platform, so a server, a page in the browser and an `expect` use the same
## code, and each module is checked against its RFC's own test vectors. What needs the host stays
## on the server platform: `AesGcm` (encryption), `P256` (key pairs, ES256 signatures, ECDH) and
## `Random` (bytes from the system). See README.md.
package [Base32, Base64, Hash, Hex, Hkdf, Hmac, Jwt, Percent, Rsa, Sha1, Sha256, Uuid] {}
