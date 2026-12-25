import Base64
import Rsa

## JSON Web Tokens (RFC 7519) read and their signatures checked, in pure Roc: a token's three parts,
## and its `RS256` signature (RSASSA-PKCS1-v1_5 with SHA-256, RFC 7518, `Rsa`) checked against a
## JSON Web Key Set's RSA keys (RFC 7517), as an OpenID Connect provider publishes them (Google's at
## `https://www.googleapis.com/oauth2/v3/certs`). It says whether a token is signed by one of the
## keys and gives its claims; what they must say (the issuer, the audience, the expiry, a nonce) is
## the caller's to check, as only it knows.
Jwt := [].{

	## A token's parts: its header's `alg`, and its `kid` ("" when it names none), its header and
	## claims as JSON text, the bytes its signature covers (the header and the claims as sent, a dot
	## between), and the signature.
	Token : { alg : Str, kid : Str, header : Str, claims : Str, signed : List(U8), signature : List(U8) }

	## A key of a set: its id (`kid`, "" when it has none) and the RSA key.
	Key : { kid : Str, key : Rsa.PublicKey }

	## A token's parts (JWS Compact Serialization: three Base64url parts, dots between), its header
	## and claims JSON in UTF-8, its header with an `alg`. Nothing is checked but the shape.
	parse : Str -> Try(Jwt.Token, [BadJwt])
	parse = |text|
		match text.split_on(".") {
			[header_part, claims_part, signature_part] => {
				header = utf8(header_part)?
				claims = utf8(claims_part)?
				signature = Base64.url_decode(signature_part).map_err(|_| BadJwt)?
				named : Try({ alg : Str }, _)
				named = Json.parse(header)
				keyed : Try({ kid : Str }, _)
				keyed = Json.parse(header)
				match named {
					Ok({ alg }) => Ok({ alg: alg, kid: keyed.map_ok(|each| each.kid) ?? "", header: header, claims: claims, signed: "${header_part}.${claims_part}".to_utf8(), signature: signature })
					Err(_) => Err(BadJwt)
				}
			}
			_ => Err(BadJwt)
		}

	## The RSA keys of a JSON Web Key Set (`{"keys":[{"kty":"RSA","kid":…,"n":…,"e":…}, …]}`): every
	## key of `kty` "RSA" whose `n` and `e` are Base64url. A set whose keys all have a `kid`, or none
	## does. A set with a key of another kind (an elliptic curve's, which has no `n`) isn't read:
	## `BadKeys`.
	keys : Str -> Try(List(Jwt.Key), [BadKeys])
	keys = |text| {
		with_ids : Try({ keys : List({ kty : Str, kid : Str, n : Str, e : Str }) }, _)
		with_ids = Json.parse(text)
		without_ids : Try({ keys : List({ kty : Str, n : Str, e : Str }) }, _)
		without_ids = Json.parse(text)
		listed =
			match (with_ids, without_ids) {
				(Ok(set), _) => Ok(set.keys)
				(_, Ok(set)) => Ok(set.keys.map(|each| { kty: each.kty, kid: "", n: each.n, e: each.e }))
				_ => Err(BadKeys)
			}
		Ok(listed?.keep_if(|each| each.kty == "RSA").keep_oks(rsa_key))
	}

	## A token's claims (their JSON text), if its header says `RS256` and one of `keys` signed it:
	## the key its `kid` names (or each key, when the token or the key has no `kid`). `BadJwt` for
	## what isn't a token; `NotRs256` for a token signed any other way (`none`, `HS256`: never taken,
	## so a token can't choose how it is checked); `UnknownKey` when no key has its `kid` (a provider
	## that has just changed keys: fetch the set again); `BadSignature` when none of them signed it.
	verify_rs256 : Str, List(Jwt.Key) -> Try(Str, [BadJwt, NotRs256, UnknownKey, BadSignature])
	verify_rs256 = |text, set| {
		token = Jwt.parse(text)?
		candidates = set.keep_if(|each| token.kid.is_empty() or each.kid.is_empty() or each.kid == token.kid)
		if token.alg != "RS256" {
			Err(NotRs256)
		} else if candidates.is_empty() {
			Err(UnknownKey)
		} else if candidates.any(|each| Rsa.verify_pkcs1_sha256(each.key, token.signed, token.signature)) {
			Ok(token.claims)
		} else {
			Err(BadSignature)
		}
	}
}

## A part of a token: Base64url of UTF-8 text.
utf8 : Str -> Try(Str, [BadJwt])
utf8 = |part|
	match Base64.url_decode(part) {
		Ok(decoded) => Str.from_utf8(decoded).map_err(|_| BadJwt)
		Err(_) => Err(BadJwt)
	}

## A key of a set, its numbers decoded.
rsa_key : { kty : Str, kid : Str, n : Str, e : Str } -> Try(Jwt.Key, [BadKey])
rsa_key = |each|
	match (Base64.url_decode(each.n), Base64.url_decode(each.e)) {
		(Ok(n), Ok(e)) => Ok({ kid: each.kid, key: { n: n, e: e } })
		_ => Err(BadKey)
	}

# ---- Tests ----

## The set's keys, or none.
set_of : Str -> List(Jwt.Key)
set_of = |text| Jwt.keys(text) ?? []

# RFC 7515, appendix A.2: its RS256 example, under its key (a set of one, with no `kid`).
rfc_set : List(Jwt.Key)
rfc_set = set_of("{\"keys\":[{\"kty\":\"RSA\",\"n\":\"ofgWCuLjybRlzo0tZWJjNiuSfb4p4fAkd_wWJcyQoTbji9k0l8W26mPddxHmfHQp-Vaw-4qPCJrcS2mJPMEzP1Pt0Bm4d4QlL-yRT-SFd2lZS-pCgNMsD1W_YpRPEwOWvG6b32690r2jZ47soMZo9wGzjb_7OMg0LOL-bSf63kpaSHSXndS5z5rexMdbBYUsLA9e-KXBdQOS-UTo7WTBEMa2R2CapHg665xsmtdVMTBQY4uDZlxvb3qCo5ZwKh9kG4LT6_I5IhlJH7aGhyxXFvUK-DWNmoudF8NAco9_h9iaGNj8q2ethFkMLs91kzk2PAcDTW9gb54h4FRWyuXpoQ\",\"e\":\"AQAB\"}]}")

rfc_token : Str
rfc_token = "eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ.cC4hiUPoj9Eetdgtv3hF80EGrhuB__dzERat0XF9g2VtQgr9PJbu3XOiZj5RZmh7AAuHIm4Bh-0Qc_lF5YKt_O8W2Fp5jujGbds9uJdbF9CUAr7t1dnZcAcQjbKBYNX4BAynRFdiuB--f_nZLgrnbyTyWzO75vRK5h6xBArLIARNPvkSjtQBMHlb1L07Qe7K0GarZRmB_eSN9383LcOLn6_dO--xi12jzDwusC-eOkHWEsqtFZESc6BfI7noOPqvhJ1phCnvWh6IeYI2w9QOYEUipUTI8np6LbgGY9Fs98rqVt5AXLIhWkWywlVmtVrBp0igcN_IoypGlUPQGe77Rw"

expect rfc_set.len() == 1
expect Jwt.verify_rs256(rfc_token, rfc_set) == Ok("{\"iss\":\"joe\",\r\n \"exp\":1300819380,\r\n \"http://example.com/is_root\":true}")
expect Jwt.parse(rfc_token).map_ok(|token| (token.alg, token.kid, token.header)) == Ok(("RS256", "", "{\"alg\":\"RS256\"}"))
# Its claims changed (the signature kept), its signature cut, its parts not three: no.
expect Jwt.verify_rs256(rfc_token.replace_first(".eyJpc3MiOiJqb2Ui", ".eyJpc3MiOiJqb2Ii"), rfc_set) == Err(BadSignature)
expect Jwt.verify_rs256(rfc_token.drop_suffix("Rw"), rfc_set) == Err(BadSignature)
expect Jwt.verify_rs256("${rfc_token}.x", rfc_set) == Err(BadJwt)
expect Jwt.verify_rs256("not a token", rfc_set) == Err(BadJwt)
expect Jwt.verify_rs256("", rfc_set) == Err(BadJwt)
# No keys: none signed it.
expect Jwt.verify_rs256(rfc_token, []) == Err(UnknownKey)

# Keys of the tests' own (2048 bits, `kid` k1; 3072, k3), and tokens Node's crypto signed with them.
test_set : List(Jwt.Key)
test_set = set_of("{\"keys\":[{\"kty\":\"RSA\",\"kid\":\"k1\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"1xwd7ZljOctla_6Qwp76FlmCG7ftLIQHWRxkvox1uwws575PfxrUpDNlOWSdKFNevSkhOXdFeUX4bGreC7rHuvHDdZq3O43ig_mEMj-XfMPRJW4o19ZFrGH4fB_tOdJOFtYMPG6khLzS-OMMs0nE47-5Z2jGVl2FJDIyQBOK1ncHuOtkTh1cBhPxhOybgM04G3j4vKfwma0St8UIJlNTR9lx6f0_1JoxMrEHH4E37iTyq-pgnuLf7dKGWLPfAgo9gl2U2cTNQnMSwOusLZedSWGAIBTIjRcfSU0zIxcRUsOrcg6Q3eaZNqSsXdeSW21F3jZYQGcLljHB-8NrjM7IQw\",\"e\":\"AQAB\"},{\"kty\":\"RSA\",\"kid\":\"k3\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"4akWWprPaYSauJzUBeyTqf71s8a--YLqFCoAFiMI5IFTShV9JjdQjybZHoMte5M11MjZMU6epiIX8XOKvdjJDCHbHrnLScNNVCSVqfHPxcNINsS_VAHTo4eOoinTGPUuWoc4Wi5Yz1aHxNPC0gWX2hOYclKYkdBa6Xw6T6ndAJV3krMfpTExfgEZ5xbTaTjSiMLZcJXXUpLlCtBS5p8-dy_CqNmpTH0QAS1ufNB9i4GjdU4RVKOkJUCuwta_1dnj_O3-cGJ9Bj2A7KIF3P6ZmdaLLmzE36XnBPRcgXMWuuXuZbjFwWZM0TFa8SpZkSvMF6ng1NC_ji2_ok5qgxKVE85O_WXeRCbgkG1Qyg6LmibxPasjs8CXWjH1CvsoYKeVqWM_bIK7tMHai2lkCzJlM8C51lY8JhLan2hbHJbvKpl-PYmqcWV-aShRkPzYwJzNaRqDsDaxCFSUY4vyVkGb2SemdvLudKmpL2CpZjQn6LsNTqj1qABSH9w07OYPr2e_\",\"e\":\"AQAB\"}]}")

google_claims : Str
google_claims = "{\"iss\":\"https://accounts.google.com\",\"aud\":\"web-client\",\"sub\":\"1234567890\",\"exp\":2000000000,\"iat\":1999996400,\"nonce\":\"n-1\",\"email\":\"ada@example.com\",\"email_verified\":true,\"name\":\"Ada\"}"

expect test_set.map(|each| each.kid) == ["k1", "k3"]
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiIsImtpZCI6ImsxIiwidHlwIjoiSldUIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.D2WcjYHaa8EpPSaqH17tzwUyUpj91sbE2OopipW5DN_TU_VuaLfAVGW-FtM09Rj2W0nqjh2H0TmsHXwXUzjovXPDqZJWIZqR1bUoXCMnn4ZPq8jxR278qGXB36eOczc11yslqnFZTx4IaHhSu25MOvJLG8IQYdsye-nOLo8-DyD3HZbj1Y-lV6DcEWMGgo9I_pX2r4bEBTWA5YwTqoSkv8SQkbctb2pWEW8R9ZsaRbcvBe90grjuO47cwcxC42kLZgUO1EzCU9DCQ0bEAo6EPzMIhYSTlmghR_oZQZLx3LXimltw4PGRhJeiJucNDfxTy_CrJceRJ0Bm8tw17fhvoQ", test_set) == Ok(google_claims)
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiIsImtpZCI6ImszIiwidHlwIjoiSldUIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.AZQgZsHBO1frS9-gWe9v_PYmjHlxKKFnbbOviD4LkF_iSYk-ZM7AwLHE3OoScn-2O572-zs3jSdrYV5fAU6-fGGzlWabapEtK8iigCyVfm5LyrxSUfisqVMxGEIElbacH0cxEDz5i5jEh1Mmt_c9dyRf7_DAPGvgOlYf2zhxnQahiW_jiAPcxK1zB7xtRw1ByI0y2EOC7refKFqtjvfcFjfjNBnEewncozHud0eO9RnC5XxfROmdzRkLShxO_koEqs8DIq3WUvmYRurZoRUWFmIloPGH0HJSvWrzWN94bPm2wThUuTCSFjOoyidI4grhfyZM3NcFW5vnlpk97XRqMy5C5EeFqlGp3O8UbnXT6RHVNwJzPMz8JOl0EdyiDSZ4pZcHkk2tU_lcs-dDl6dGLBicebuLqhCqdpg3ZvQgQcOSa-Xx3rmKZh-FDIxyBXesWreFVK0pNK74XlX0x1emiSyDreTtiSp1Tmj3Ay2d5krIOgYKVenipGtJWB2D7jKS", test_set) == Ok(google_claims)
# A token that names no key: each is tried.
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.Nr_AEK0IW0uvRSUrBMhgvdcpBWLJWlKu_z3Ljl8jd795G_YrHEkc-wP3aW-Cfxexd_c8xy3RXxSJAX--ISvXxLXl_SQ7rhL_zqlA7hh8SkW1g2C_HsW0gCB_ZX8oWDJHXxa2MrPqKoumnnJUxU_4xdBJYbS6Bh_NqESMAnM-WdietTHCLDpeMnUIEKZ9Jn89izFV1nFxKjq_yIc27PAbtDnl2kqFSqyOdQ18tIJepldkHB7hiSjH1Vw3na5vDPh07hh20b0Mb2SOyim7RG2QNcqcAgIe-mEUh0r6EuTUb26j8c9ua2lBFxXAsX8QM4p47TW0pBgWUVeHTfAVbP-5yg", test_set) == Ok(google_claims)
# Signed by k1 but naming k3: k3 didn't sign it.
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiIsImtpZCI6ImszIiwidHlwIjoiSldUIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.phHBLjZJXO7hw6_rDIDzgKGhcb-WSs58okzMFshiV0kXp0-IweCzbbxyNd2TOlEMt92SKg7Q2I58kkb2u_TTY4HWk57kCcAes_G0JMX2uvJgsTbEM1xcBqAbLyNzZnEQ881J6lqBl_r9dQTJlsX5WdNMXvAfaPJQ_rITAeE5L4Y23VX3H22rRO651pegfRi0FwRnYgUGlhSAhlrBXLPHHMDPiJesjYrhys5nOsEYN1zf8jv9HU4RKcGZCArYdY9boSMO0zkfg40mOmH7dnjpnPPhdlRoZWbh78-_F0RGCTun3dctJ3Mc83AzAnsPKugkDViSIPeR_9tf67Pat-EzKA", test_set) == Err(BadSignature)
# A key the set doesn't have (the provider has changed keys since the set was fetched).
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiIsImtpZCI6ImsxIiwidHlwIjoiSldUIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.D2WcjYHaa8EpPSaqH17tzwUyUpj91sbE2OopipW5DN_TU_VuaLfAVGW-FtM09Rj2W0nqjh2H0TmsHXwXUzjovXPDqZJWIZqR1bUoXCMnn4ZPq8jxR278qGXB36eOczc11yslqnFZTx4IaHhSu25MOvJLG8IQYdsye-nOLo8-DyD3HZbj1Y-lV6DcEWMGgo9I_pX2r4bEBTWA5YwTqoSkv8SQkbctb2pWEW8R9ZsaRbcvBe90grjuO47cwcxC42kLZgUO1EzCU9DCQ0bEAo6EPzMIhYSTlmghR_oZQZLx3LXimltw4PGRhJeiJucNDfxTy_CrJceRJ0Bm8tw17fhvoQ", test_set.keep_if(|each| each.kid == "k3")) == Err(UnknownKey)
# Unsigned (`none`) or HMAC'd (`HS256`, which a public key must never be taken for): never.
expect Jwt.verify_rs256("eyJhbGciOiJub25lIiwia2lkIjoiazEifQ.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.", test_set) == Err(NotRs256)
expect Jwt.verify_rs256("eyJhbGciOiJIUzI1NiIsImtpZCI6ImsxIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.D2WcjYHaa8EpPSaqH17tzwUyUpj91sbE2OopipW5DN_TU_VuaLfAVGW-FtM09Rj2W0nqjh2H0TmsHXwXUzjovXPDqZJWIZqR1bUoXCMnn4ZPq8jxR278qGXB36eOczc11yslqnFZTx4IaHhSu25MOvJLG8IQYdsye-nOLo8-DyD3HZbj1Y-lV6DcEWMGgo9I_pX2r4bEBTWA5YwTqoSkv8SQkbctb2pWEW8R9ZsaRbcvBe90grjuO47cwcxC42kLZgUO1EzCU9DCQ0bEAo6EPzMIhYSTlmghR_oZQZLx3LXimltw4PGRhJeiJucNDfxTy_CrJceRJ0Bm8tw17fhvoQ", test_set) == Err(NotRs256)
# A set whose keys have no `kid`: each is tried.
expect Jwt.verify_rs256("eyJhbGciOiJSUzI1NiIsImtpZCI6ImsxIiwidHlwIjoiSldUIn0.eyJpc3MiOiJodHRwczovL2FjY291bnRzLmdvb2dsZS5jb20iLCJhdWQiOiJ3ZWItY2xpZW50Iiwic3ViIjoiMTIzNDU2Nzg5MCIsImV4cCI6MjAwMDAwMDAwMCwiaWF0IjoxOTk5OTk2NDAwLCJub25jZSI6Im4tMSIsImVtYWlsIjoiYWRhQGV4YW1wbGUuY29tIiwiZW1haWxfdmVyaWZpZWQiOnRydWUsIm5hbWUiOiJBZGEifQ.D2WcjYHaa8EpPSaqH17tzwUyUpj91sbE2OopipW5DN_TU_VuaLfAVGW-FtM09Rj2W0nqjh2H0TmsHXwXUzjovXPDqZJWIZqR1bUoXCMnn4ZPq8jxR278qGXB36eOczc11yslqnFZTx4IaHhSu25MOvJLG8IQYdsye-nOLo8-DyD3HZbj1Y-lV6DcEWMGgo9I_pX2r4bEBTWA5YwTqoSkv8SQkbctb2pWEW8R9ZsaRbcvBe90grjuO47cwcxC42kLZgUO1EzCU9DCQ0bEAo6EPzMIhYSTlmghR_oZQZLx3LXimltw4PGRhJeiJucNDfxTy_CrJceRJ0Bm8tw17fhvoQ", set_of("{\"keys\":[{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"1xwd7ZljOctla_6Qwp76FlmCG7ftLIQHWRxkvox1uwws575PfxrUpDNlOWSdKFNevSkhOXdFeUX4bGreC7rHuvHDdZq3O43ig_mEMj-XfMPRJW4o19ZFrGH4fB_tOdJOFtYMPG6khLzS-OMMs0nE47-5Z2jGVl2FJDIyQBOK1ncHuOtkTh1cBhPxhOybgM04G3j4vKfwma0St8UIJlNTR9lx6f0_1JoxMrEHH4E37iTyq-pgnuLf7dKGWLPfAgo9gl2U2cTNQnMSwOusLZedSWGAIBTIjRcfSU0zIxcRUsOrcg6Q3eaZNqSsXdeSW21F3jZYQGcLljHB-8NrjM7IQw\",\"e\":\"AQAB\"},{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"4akWWprPaYSauJzUBeyTqf71s8a--YLqFCoAFiMI5IFTShV9JjdQjybZHoMte5M11MjZMU6epiIX8XOKvdjJDCHbHrnLScNNVCSVqfHPxcNINsS_VAHTo4eOoinTGPUuWoc4Wi5Yz1aHxNPC0gWX2hOYclKYkdBa6Xw6T6ndAJV3krMfpTExfgEZ5xbTaTjSiMLZcJXXUpLlCtBS5p8-dy_CqNmpTH0QAS1ufNB9i4GjdU4RVKOkJUCuwta_1dnj_O3-cGJ9Bj2A7KIF3P6ZmdaLLmzE36XnBPRcgXMWuuXuZbjFwWZM0TFa8SpZkSvMF6ng1NC_ji2_ok5qgxKVE85O_WXeRCbgkG1Qyg6LmibxPasjs8CXWjH1CvsoYKeVqWM_bIK7tMHai2lkCzJlM8C51lY8JhLan2hbHJbvKpl-PYmqcWV-aShRkPzYwJzNaRqDsDaxCFSUY4vyVkGb2SemdvLudKmpL2CpZjQn6LsNTqj1qABSH9w07OYPr2e_\",\"e\":\"AQAB\"}]}")) == Ok(google_claims)
expect set_of("{\"keys\":[{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"1xwd7ZljOctla_6Qwp76FlmCG7ftLIQHWRxkvox1uwws575PfxrUpDNlOWSdKFNevSkhOXdFeUX4bGreC7rHuvHDdZq3O43ig_mEMj-XfMPRJW4o19ZFrGH4fB_tOdJOFtYMPG6khLzS-OMMs0nE47-5Z2jGVl2FJDIyQBOK1ncHuOtkTh1cBhPxhOybgM04G3j4vKfwma0St8UIJlNTR9lx6f0_1JoxMrEHH4E37iTyq-pgnuLf7dKGWLPfAgo9gl2U2cTNQnMSwOusLZedSWGAIBTIjRcfSU0zIxcRUsOrcg6Q3eaZNqSsXdeSW21F3jZYQGcLljHB-8NrjM7IQw\",\"e\":\"AQAB\"},{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"4akWWprPaYSauJzUBeyTqf71s8a--YLqFCoAFiMI5IFTShV9JjdQjybZHoMte5M11MjZMU6epiIX8XOKvdjJDCHbHrnLScNNVCSVqfHPxcNINsS_VAHTo4eOoinTGPUuWoc4Wi5Yz1aHxNPC0gWX2hOYclKYkdBa6Xw6T6ndAJV3krMfpTExfgEZ5xbTaTjSiMLZcJXXUpLlCtBS5p8-dy_CqNmpTH0QAS1ufNB9i4GjdU4RVKOkJUCuwta_1dnj_O3-cGJ9Bj2A7KIF3P6ZmdaLLmzE36XnBPRcgXMWuuXuZbjFwWZM0TFa8SpZkSvMF6ng1NC_ji2_ok5qgxKVE85O_WXeRCbgkG1Qyg6LmibxPasjs8CXWjH1CvsoYKeVqWM_bIK7tMHai2lkCzJlM8C51lY8JhLan2hbHJbvKpl-PYmqcWV-aShRkPzYwJzNaRqDsDaxCFSUY4vyVkGb2SemdvLudKmpL2CpZjQn6LsNTqj1qABSH9w07OYPr2e_\",\"e\":\"AQAB\"}]}").map(|each| each.kid) == ["", ""]
# A set with an elliptic curve's key in it isn't read; nor is what isn't a set.
expect Jwt.keys("{\"keys\":[{\"kty\":\"EC\",\"crv\":\"P-256\",\"kid\":\"e1\",\"x\":\"AA\",\"y\":\"AA\"},{\"kty\":\"RSA\",\"kid\":\"k1\",\"use\":\"sig\",\"alg\":\"RS256\",\"n\":\"1xwd7ZljOctla_6Qwp76FlmCG7ftLIQHWRxkvox1uwws575PfxrUpDNlOWSdKFNevSkhOXdFeUX4bGreC7rHuvHDdZq3O43ig_mEMj-XfMPRJW4o19ZFrGH4fB_tOdJOFtYMPG6khLzS-OMMs0nE47-5Z2jGVl2FJDIyQBOK1ncHuOtkTh1cBhPxhOybgM04G3j4vKfwma0St8UIJlNTR9lx6f0_1JoxMrEHH4E37iTyq-pgnuLf7dKGWLPfAgo9gl2U2cTNQnMSwOusLZedSWGAIBTIjRcfSU0zIxcRUsOrcg6Q3eaZNqSsXdeSW21F3jZYQGcLljHB-8NrjM7IQw\",\"e\":\"AQAB\"}]}") == Err(BadKeys)
expect Jwt.keys("{}") == Err(BadKeys)
expect Jwt.keys("{\"keys\":[]}") == Ok([])
