import Base64
import Sha256

## RSA signatures checked (RFC 8017), in pure Roc: RSASSA-PKCS1-v1_5 with SHA-256, which is a JSON
## Web Token's `RS256` (`Jwt`) and what OpenID Connect providers (Google among them) sign their ID
## tokens with. Checking only: a public key, a message and a signature in, whether it is that
## message's signature under that key out. No signing, no other padding (PSS) or hash, no
## encryption. A modulus of 2048 to 8192 bits (RFC 7518 asks for 2048 at least) and a public
## exponent of up to 64 bits (65537 everywhere) are taken; the arithmetic is Montgomery's, on 32-bit
## limbs.
Rsa := [].{

	## A public key: its modulus `n` and its public exponent `e`, each as big-endian bytes (a JSON
	## Web Key's `n` and `e`, Base64url-decoded).
	PublicKey : { n : List(U8), e : List(U8) }

	## Whether `signature` is `message` signed under `key` with RSASSA-PKCS1-v1_5 and SHA-256 (RFC
	## 8017, 8.2.2). The signature raised to `e` modulo `n` must be byte for byte the encoding a
	## signer pads the message's digest to: compared whole, never parsed, so a loosely padded
	## forgery has nothing to slip through. False for a key it doesn't take (a modulus under 2048
	## bits or over 8192, or even; an exponent that is even, under 3 or over 8 bytes) and for a
	## signature that isn't the modulus's length or isn't below it.
	verify_pkcs1_sha256 : Rsa.PublicKey, List(U8), List(U8) -> Bool
	verify_pkcs1_sha256 = |key, message, signature| {
		modulus = without_zeros(key.n)
		size = modulus.len()
		bits = bits_of(modulus)
		match exponent(key.e) {
			Ok(e) if bits >= 2048 and bits <= 8192 and signature.len() == size and is_odd(modulus) => {
				k = (size + 3) // 4
				n = limbs_of(modulus, k)
				s = limbs_of(signature, k)
				if less(s, n) {
					bytes_of(power(s, e, n), size) == encoded(Sha256.hash(message), size)
				} else {
					Bool.False
				}
			}
			_ => Bool.False
		}
	}
}

## The low 32 bits.
mask : U64
mask = 0xFFFF_FFFF

## `bytes` without the zeros it starts with.
without_zeros : List(U8) -> List(U8)
without_zeros = |bytes| {
	var $at = 0
	while $at < bytes.len() and (bytes.get($at) ?? 0) == 0 {
		$at = $at + 1
	}
	bytes.drop_first($at)
}

## How many bits a number takes (big-endian bytes, no leading zeros).
bits_of : List(U8) -> U64
bits_of = |bytes|
	match bytes.first() {
		Ok(top) => (bytes.len() - 1) * 8 + 8 - top.count_leading_zero_bits().to_u64()
		Err(_) => 0
	}

## Whether a number (big-endian bytes) is odd.
is_odd : List(U8) -> Bool
is_odd = |bytes| (bytes.last() ?? 0).bitwise_and(1) == 1

## The public exponent: at most 8 bytes, odd, at least 3.
exponent : List(U8) -> Try(U64, [BadExponent])
exponent = |bytes| {
	digits = without_zeros(bytes)
	if digits.is_empty() or digits.len() > 8 {
		Err(BadExponent)
	} else {
		e = digits.fold(0.U64, |sum, byte| sum.shl_wrap(8).bitwise_or(byte.to_u64()))
		if (e >= 3 and e % 2 == 1) Ok(e) else Err(BadExponent)
	}
}

## The byte `at` places from the end of `bytes` (0 past its start).
from_end : List(U8), U64 -> U64
from_end = |bytes, at| if (at < bytes.len()) (bytes.get(bytes.len() - 1 - at) ?? 0).to_u64() else 0

## A number (big-endian bytes) as `k` limbs of 32 bits, the lowest first.
limbs_of : List(U8), U64 -> List(U64)
limbs_of = |bytes, k| {
	var $out = List.with_capacity(k)
	var $i = 0.U64
	while $i < k {
		at = $i * 4
		$out = $out.append(from_end(bytes, at).bitwise_or(from_end(bytes, at + 1).shl_wrap(8)).bitwise_or(from_end(bytes, at + 2).shl_wrap(16)).bitwise_or(from_end(bytes, at + 3).shl_wrap(24)))
		$i = $i + 1
	}
	$out
}

## A number (limbs, the lowest first) as `size` big-endian bytes.
bytes_of : List(U64), U64 -> List(U8)
bytes_of = |limbs, size| {
	var $out = List.with_capacity(size)
	var $at = size
	while $at > 0 {
		$at = $at - 1
		$out = $out.append((limbs.get($at // 4) ?? 0).shr_zf_wrap(($at % 4 * 8).to_u8_wrap()).to_u8_wrap())
	}
	$out
}

## Whether `a` < `b` (as many limbs each).
less : List(U64), List(U64) -> Bool
less = |a, b| {
	var $i = a.len()
	while $i > 0 {
		$i = $i - 1
		x = a.get($i) ?? 0
		y = b.get($i) ?? 0
		if x != y {
			return x < y
		}
	}
	Bool.False
}

## `a` - `b` (as many limbs each; modulo 2^(32 × limbs) when `b` is the larger).
minus : List(U64), List(U64) -> List(U64)
minus = |a, b| {
	var $out = List.with_capacity(a.len())
	var $borrow = 0.U64
	var $i = 0.U64
	while $i < a.len() {
		difference = (a.get($i) ?? 0) + 0x1_0000_0000 - (b.get($i) ?? 0) - $borrow
		$out = $out.append(difference.bitwise_and(mask))
		$borrow = 1 - difference.shr_zf_wrap(32)
		$i = $i + 1
	}
	$out
}

## `t` (one limb more than `n`, below 2n) less `n` if it is at least `n`: below `n`, in `n`'s limbs.
reduced : List(U64), List(U64) -> List(U64)
reduced = |t, n| {
	k = n.len()
	low = t.take_first(k)
	if ((t.get(k) ?? 0) != 0 or !less(low, n)) minus(low, n) else low
}

## `x` × 2 (below `n`), modulo `n`.
doubled : List(U64), List(U64) -> List(U64)
doubled = |x, n| {
	var $out = List.with_capacity(x.len() + 1)
	var $carry = 0.U64
	for limb in x {
		twice = limb.shl_wrap(1) + $carry
		$out = $out.append(twice.bitwise_and(mask))
		$carry = twice.shr_zf_wrap(32)
	}
	reduced($out.append($carry), n)
}

## -n⁻¹ modulo 2^32, for an odd `n0` (Newton's iteration doubles the bits that are right each time).
negated_inverse : U64 -> U64
negated_inverse = |n0| {
	var $x = n0
	var $round = 0.U64
	while $round < 5 {
		$x = $x.times_wrap((2.U64).minus_wrap(n0.times_wrap($x))).bitwise_and(mask)
		$round = $round + 1
	}
	(0x1_0000_0000 - $x).bitwise_and(mask)
}

## Montgomery's product of `a` and `b` (each below `n`): a × b × 2^(-32k) modulo `n`, its k limbs
## (CIOS: a limb of `a` at a time, the sum shifted down a limb each time). `inv` is
## `negated_inverse` of `n`'s lowest limb. Every sum fits 64 bits: a limb is below 2^32, so a
## product and two of them added is at most 2^64 - 1.
times : List(U64), List(U64), List(U64), U64 -> List(U64)
times = |a, b, n, inv| {
	k = n.len()
	var $t = List.repeat(0.U64, k + 1)
	var $i = 0.U64
	while $i < k {
		ai = a.get($i) ?? 0
		first = ($t.get(0) ?? 0) + ai * (b.get(0) ?? 0)
		low = first.bitwise_and(mask)
		m = (low * inv).bitwise_and(mask)
		var $c1 = first.shr_zf_wrap(32)
		var $c2 = (low + m * (n.get(0) ?? 0)).shr_zf_wrap(32)
		var $next = List.with_capacity(k + 1)
		var $j = 1.U64
		while $j < k {
			s1 = ($t.get($j) ?? 0) + ai * (b.get($j) ?? 0) + $c1
			$c1 = s1.shr_zf_wrap(32)
			s2 = s1.bitwise_and(mask) + m * (n.get($j) ?? 0) + $c2
			$c2 = s2.shr_zf_wrap(32)
			$next = $next.append(s2.bitwise_and(mask))
			$j = $j + 1
		}
		top = ($t.get(k) ?? 0) + $c1 + $c2
		$t = $next.append(top.bitwise_and(mask)).append(top.shr_zf_wrap(32))
		$i = $i + 1
	}
	reduced($t, n)
}

## `base` (in Montgomery's form) to the power `e`, in Montgomery's form; `one` is 1 in that form.
raised : List(U64), U64, List(U64), List(U64), U64 -> List(U64)
raised = |base, e, one, n, inv| {
	var $out = one
	var $bit = 64 - e.count_leading_zero_bits()
	while $bit > 0 {
		$bit = $bit - 1
		$out = times($out, $out, n, inv)
		if e.shr_zf_wrap($bit).bitwise_and(1) == 1 {
			$out = times($out, base, n, inv)
		}
	}
	$out
}

## `s` (below `n`) to the power `e`, modulo `n`.
power : List(U64), U64, List(U64) -> List(U64)
power = |s, e, n| {
	k = n.len()
	inv = negated_inverse(n.get(0) ?? 1)
	# R = 2^(32k). R modulo n (1 in Montgomery's form): the top bit of n, doubled up to R.
	bits = n_bits(n)
	var $one = top_bit(bits - 1, k)
	var $at = bits - 1
	while $at < 32 * k {
		$one = doubled($one, n)
		$at = $at + 1
	}
	# R² modulo n (to bring s in): 2 in Montgomery's form, to the power 32k.
	square = raised(doubled($one, n), 32 * k, $one, n, inv)
	base = times(s, square, n, inv)
	unit = List.repeat(0.U64, k).set(0, 1) ?? []
	times(raised(base, e, $one, n, inv), unit, n, inv)
}

## How many bits `n` (limbs) takes.
n_bits : List(U64) -> U64
n_bits = |n| {
	var $i = n.len()
	while $i > 0 {
		$i = $i - 1
		limb = n.get($i) ?? 0
		if limb != 0 {
			return $i * 32 + 64 - limb.count_leading_zero_bits().to_u64()
		}
	}
	0
}

## 2^at, as `k` limbs.
top_bit : U64, U64 -> List(U64)
top_bit = |at, k| {
	var $out = List.with_capacity(k)
	var $i = 0.U64
	while $i < k {
		$out = $out.append(if ($i == at // 32) (1.U64).shl_wrap((at % 32).to_u8_wrap()) else 0)
		$i = $i + 1
	}
	$out
}

## What a signer pads a SHA-256 digest to, for a modulus of `size` bytes (EMSA-PKCS1-v1_5, RFC
## 8017 9.2): 00 01, FF bytes, 00, the DER of SHA-256's DigestInfo, the digest.
encoded : List(U8), U64 -> List(U8)
encoded = |digest, size| [0x00, 0x01].concat(List.repeat(0xFF, size - 54)).concat([0x00, 0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20]).concat(digest)

# ---- Tests ----

## A key of a JSON Web Key's Base64url `n` and `e`.
key_of : Str, Str -> Rsa.PublicKey
key_of = |n, e| { n: Base64.url_decode(n) ?? [], e: Base64.url_decode(e) ?? [] }

## The bytes of Base64url text.
from_base64 : Str -> List(U8)
from_base64 = |text| Base64.url_decode(text) ?? []

# RFC 7515, appendix A.2: the JWS Signing Input of its RS256 example, signed by its key.
rfc_key : Rsa.PublicKey
rfc_key = key_of("ofgWCuLjybRlzo0tZWJjNiuSfb4p4fAkd_wWJcyQoTbji9k0l8W26mPddxHmfHQp-Vaw-4qPCJrcS2mJPMEzP1Pt0Bm4d4QlL-yRT-SFd2lZS-pCgNMsD1W_YpRPEwOWvG6b32690r2jZ47soMZo9wGzjb_7OMg0LOL-bSf63kpaSHSXndS5z5rexMdbBYUsLA9e-KXBdQOS-UTo7WTBEMa2R2CapHg665xsmtdVMTBQY4uDZlxvb3qCo5ZwKh9kG4LT6_I5IhlJH7aGhyxXFvUK-DWNmoudF8NAco9_h9iaGNj8q2ethFkMLs91kzk2PAcDTW9gb54h4FRWyuXpoQ", "AQAB")

rfc_input : List(U8)
rfc_input = "eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ".to_utf8()

rfc_signature : List(U8)
rfc_signature = from_base64("cC4hiUPoj9Eetdgtv3hF80EGrhuB__dzERat0XF9g2VtQgr9PJbu3XOiZj5RZmh7AAuHIm4Bh-0Qc_lF5YKt_O8W2Fp5jujGbds9uJdbF9CUAr7t1dnZcAcQjbKBYNX4BAynRFdiuB--f_nZLgrnbyTyWzO75vRK5h6xBArLIARNPvkSjtQBMHlb1L07Qe7K0GarZRmB_eSN9383LcOLn6_dO--xi12jzDwusC-eOkHWEsqtFZESc6BfI7noOPqvhJ1phCnvWh6IeYI2w9QOYEUipUTI8np6LbgGY9Fs98rqVt5AXLIhWkWywlVmtVrBp0igcN_IoypGlUPQGe77Rw")

expect Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, rfc_signature)
# Another message, a signature with one bit changed, or cut short: no.
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input.append('x'), rfc_signature)
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, rfc_signature.update(100, |byte| byte.bitwise_xor(0x01)) ?? [])
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, rfc_signature.drop_first(1))
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, [0].concat(rfc_signature))
# A signature that isn't below the modulus (the modulus itself), or all zeros: no.
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, rfc_key.n)
expect !Rsa.verify_pkcs1_sha256(rfc_key, rfc_input, List.repeat(0, 256))
# Leading zeros on the key's numbers change nothing; an even exponent, or none, isn't a key.
expect Rsa.verify_pkcs1_sha256({ n: [0, 0].concat(rfc_key.n), e: [0, 1, 0, 1] }, rfc_input, rfc_signature)
expect !Rsa.verify_pkcs1_sha256({ n: rfc_key.n, e: [1, 0, 0] }, rfc_input, rfc_signature)
expect !Rsa.verify_pkcs1_sha256({ n: rfc_key.n, e: [] }, rfc_input, rfc_signature)
# A key under 2048 bits isn't taken (the modulus's low half here).
expect !Rsa.verify_pkcs1_sha256({ n: rfc_key.n.drop_first(128), e: rfc_key.e }, rfc_input, rfc_signature.drop_first(128))

# Keys of the tests' own, 2048, 3072 and 4096 bits with e = 65537 and 2048 bits with e = 3, each
# message signed by Node's crypto (OpenSSL): `sign("sha256", message, key)`.

key_2048 : Rsa.PublicKey
key_2048 = key_of("1xwd7ZljOctla_6Qwp76FlmCG7ftLIQHWRxkvox1uwws575PfxrUpDNlOWSdKFNevSkhOXdFeUX4bGreC7rHuvHDdZq3O43ig_mEMj-XfMPRJW4o19ZFrGH4fB_tOdJOFtYMPG6khLzS-OMMs0nE47-5Z2jGVl2FJDIyQBOK1ncHuOtkTh1cBhPxhOybgM04G3j4vKfwma0St8UIJlNTR9lx6f0_1JoxMrEHH4E37iTyq-pgnuLf7dKGWLPfAgo9gl2U2cTNQnMSwOusLZedSWGAIBTIjRcfSU0zIxcRUsOrcg6Q3eaZNqSsXdeSW21F3jZYQGcLljHB-8NrjM7IQw", "AQAB")

expect Rsa.verify_pkcs1_sha256(key_2048, "a message for the 2048 key".to_utf8(), from_base64("H-C36YYtKfB7cOt6S804XWEHmnJhM8qzzB9FRvkiJHCF8OqTKKr0ta2HQ_nKcw9uraVWSllR4gPtSv9QniBf25QrAkbLVZZCL93tDW1LqT8CODugX9QdDBzHBUskZQBDFUY7OyVb7PVaJ-RnvSZAx-gCSMEDSLAetU0RAsdq51jSbngMuu_SmRak1ZdWCQScFYy_aVuGu8FVeKM6hThhXOUl8lVPHUXpqDV-XV5ffeNgNXthxmIZsapR5OfF034e4wDBcmZhmEokWy5BnOSrPMJ0XCkxF_8ivSGn0pFgFpT67KHBexKIVIE0eEGouVanYteKRz1fb4mHtUopmMV-jQ"))
expect !Rsa.verify_pkcs1_sha256(key_2048, "a message for the 2048 key!".to_utf8(), from_base64("H-C36YYtKfB7cOt6S804XWEHmnJhM8qzzB9FRvkiJHCF8OqTKKr0ta2HQ_nKcw9uraVWSllR4gPtSv9QniBf25QrAkbLVZZCL93tDW1LqT8CODugX9QdDBzHBUskZQBDFUY7OyVb7PVaJ-RnvSZAx-gCSMEDSLAetU0RAsdq51jSbngMuu_SmRak1ZdWCQScFYy_aVuGu8FVeKM6hThhXOUl8lVPHUXpqDV-XV5ffeNgNXthxmIZsapR5OfF034e4wDBcmZhmEokWy5BnOSrPMJ0XCkxF_8ivSGn0pFgFpT67KHBexKIVIE0eEGouVanYteKRz1fb4mHtUopmMV-jQ"))

key_3072 : Rsa.PublicKey
key_3072 = key_of("4akWWprPaYSauJzUBeyTqf71s8a--YLqFCoAFiMI5IFTShV9JjdQjybZHoMte5M11MjZMU6epiIX8XOKvdjJDCHbHrnLScNNVCSVqfHPxcNINsS_VAHTo4eOoinTGPUuWoc4Wi5Yz1aHxNPC0gWX2hOYclKYkdBa6Xw6T6ndAJV3krMfpTExfgEZ5xbTaTjSiMLZcJXXUpLlCtBS5p8-dy_CqNmpTH0QAS1ufNB9i4GjdU4RVKOkJUCuwta_1dnj_O3-cGJ9Bj2A7KIF3P6ZmdaLLmzE36XnBPRcgXMWuuXuZbjFwWZM0TFa8SpZkSvMF6ng1NC_ji2_ok5qgxKVE85O_WXeRCbgkG1Qyg6LmibxPasjs8CXWjH1CvsoYKeVqWM_bIK7tMHai2lkCzJlM8C51lY8JhLan2hbHJbvKpl-PYmqcWV-aShRkPzYwJzNaRqDsDaxCFSUY4vyVkGb2SemdvLudKmpL2CpZjQn6LsNTqj1qABSH9w07OYPr2e_", "AQAB")

expect Rsa.verify_pkcs1_sha256(key_3072, "a message for the 3072 key".to_utf8(), from_base64("1m9WMit2er3_qGcmI05nJXs-j9KUWk9YMlQhRnsMtvkFbH7gFEN1V0vqonPwRvjKjumwiKTA5NXhp7bE48546N6lGAwiJeXT0hepjne7frHMVlZXm6AS0JQH84G6zTN4gRdQRH70XAVIHYJqs3Rx5esrJGjl1llYHXGyLgeg83UZ2ALzGuZ4m8y_ItsMS_I9ceGA9HKiShxYrMQ1lumSu356IqQjL16Kj4M98H9uOFQsQuwmPMWRxy7y23R7ctlQXPqmrUOBkBrqEDHUnBBABo4Mp5uIULmdyv6csrjer6scruzl5O4g14Ipxjqffzpek_KLtHU0p6gzPqdbM5f1JbVjVhuK3I76jycOjre3R3MoQg0fHbrQZgqGH_2cjigA0Xe5whJB23bmBbuKDDctohDsaL9oOSyAG1DdoZVu4JoWMU8L1gi6Ssxz_jL0GJhMXF4nltCnmQUCr5nHZtrAf3kxkbuixBnh_uY1Jjx5u0qC__4xP46K0wrgHFAwzwuB"))
expect !Rsa.verify_pkcs1_sha256(key_3072, "a message for the 3072 key!".to_utf8(), from_base64("1m9WMit2er3_qGcmI05nJXs-j9KUWk9YMlQhRnsMtvkFbH7gFEN1V0vqonPwRvjKjumwiKTA5NXhp7bE48546N6lGAwiJeXT0hepjne7frHMVlZXm6AS0JQH84G6zTN4gRdQRH70XAVIHYJqs3Rx5esrJGjl1llYHXGyLgeg83UZ2ALzGuZ4m8y_ItsMS_I9ceGA9HKiShxYrMQ1lumSu356IqQjL16Kj4M98H9uOFQsQuwmPMWRxy7y23R7ctlQXPqmrUOBkBrqEDHUnBBABo4Mp5uIULmdyv6csrjer6scruzl5O4g14Ipxjqffzpek_KLtHU0p6gzPqdbM5f1JbVjVhuK3I76jycOjre3R3MoQg0fHbrQZgqGH_2cjigA0Xe5whJB23bmBbuKDDctohDsaL9oOSyAG1DdoZVu4JoWMU8L1gi6Ssxz_jL0GJhMXF4nltCnmQUCr5nHZtrAf3kxkbuixBnh_uY1Jjx5u0qC__4xP46K0wrgHFAwzwuB"))

key_4096 : Rsa.PublicKey
key_4096 = key_of("x7VtwZDaaLD5vAI7sBm7O0cNkLBjHkPM9Ic33oElhhBBfX-8I1aIpykXUtoUQIVh1Yp9b3ZbzqcEqY81HC2mO9ojvz1W11JvXueh5G9m3lMcfeKTJyFdOPtL8NGijNFbHqDzVHnsypkaoBfrjzxaGQpp0gUjaBGW3kQLEKGuNxHfKi6c8HSqNIDhUICvU3NCCxgPKMRhzowgsBAv-4fd0Sx7LcxPyw8YGJ6I2XQ0hvKeAb7tRJVJ0-Rub3Hfdk8fqhZ5glLlUMzLSzCDXLzT_xzJ4uUTFvkIJPMKaiup53pOEWjIG8pWfqubdk9XqpOHBy_BUpR3P6T5m-KegMbWv6nUcmxIpF84I6eqR05MBSrI0BSj7mvdlRt9ucR_lD4YnsKElQE8G209IghBfuezVM34keFANYQ8YOwO1boeEnOCOzEhc0C7Btrq1S_ZSxiIH-VEQwFQ8ZKmIjqAHa_bQzhbS5cdsTxeO-ctJykl_nNXaG8GSqJ9WyXeYLh6hJpkzoksQ_s8JVbkGbpgaznT5y2WV4p1EUvF9kLjR6H7DBaj7Nys4ZIX5S8FPKcmAhC4CxGHtHgXa-51m6uXTapmLMp-mdPPyooBmdxq_xU546mw16SqeaWU-AfoKtMrKVjLOWSFbClkqe34pKQ9RJKsFxSfoW6223LLmk7S8LBdFYc", "AQAB")

expect Rsa.verify_pkcs1_sha256(key_4096, "a message for the 4096 key".to_utf8(), from_base64("kIMLNdi9LuhDgOeyHvjyTsbZLh3jWMWhplKmsCFavS7APqBE9AUAR5ct3WROWE4anhvHtHCxE6mHwHHPzcJKnECda2iOyFCbTake3NMcXxUph1IgEw62Tv0A0wIftm8qtKncgZpkm_Uxd4eCxDhVZGxobIpucWzddNc0cCi4RY0BycEeTIhoWL6rv-dV8pd8a1TO-bkdarLEQ03VMFjtPr2JzL1_bZmOm8i2lMfs76U9HZKyK8sczgAcnT-s2QNguLh4vg9-7fXHoH5CN-4UlTV3cRQXeQ8lPdFe-4Ckk3ZRY7KGEHFkVWU6LhzIZNl-6IILHCea1eBVfNaag42OnCpJ1PcQcv7fIlq7RnCYRZcoQSsqAOIQesx5eOQD7_bE2n_uEPWaZHbhpKmTe5td5BDgdnBoa4AgUr89fHoF50qxfUmzslhjO9T1sH-8jVbkEw-U576PNR3e1yYShcwyH1U93i_Eb5OMwmM48_l9ntjIlc1kZNOXaZUwosrmXYoVExc9FYshEPNn7UbKoI47GR2V34EJmctMj-h5V6pKoKj6gRU3BCy_M8w1B0CVdfcIrTuzLFbdDguUjz1bq__RoW1q0NnQ3-H6fblbKdrVJrHrnpH9HHov7WwZey-LCNzOeocRYqMZM1EEXk6idFMAPtkE9HxPatYeNc67d4Q0Vjo"))
expect !Rsa.verify_pkcs1_sha256(key_4096, "a message for the 4096 key!".to_utf8(), from_base64("kIMLNdi9LuhDgOeyHvjyTsbZLh3jWMWhplKmsCFavS7APqBE9AUAR5ct3WROWE4anhvHtHCxE6mHwHHPzcJKnECda2iOyFCbTake3NMcXxUph1IgEw62Tv0A0wIftm8qtKncgZpkm_Uxd4eCxDhVZGxobIpucWzddNc0cCi4RY0BycEeTIhoWL6rv-dV8pd8a1TO-bkdarLEQ03VMFjtPr2JzL1_bZmOm8i2lMfs76U9HZKyK8sczgAcnT-s2QNguLh4vg9-7fXHoH5CN-4UlTV3cRQXeQ8lPdFe-4Ckk3ZRY7KGEHFkVWU6LhzIZNl-6IILHCea1eBVfNaag42OnCpJ1PcQcv7fIlq7RnCYRZcoQSsqAOIQesx5eOQD7_bE2n_uEPWaZHbhpKmTe5td5BDgdnBoa4AgUr89fHoF50qxfUmzslhjO9T1sH-8jVbkEw-U576PNR3e1yYShcwyH1U93i_Eb5OMwmM48_l9ntjIlc1kZNOXaZUwosrmXYoVExc9FYshEPNn7UbKoI47GR2V34EJmctMj-h5V6pKoKj6gRU3BCy_M8w1B0CVdfcIrTuzLFbdDguUjz1bq__RoW1q0NnQ3-H6fblbKdrVJrHrnpH9HHov7WwZey-LCNzOeocRYqMZM1EEXk6idFMAPtkE9HxPatYeNc67d4Q0Vjo"))

key_e3 : Rsa.PublicKey
key_e3 = key_of("qAZD7ogPDjg6TnAyk6e4jn_NPNSZY9iNQPE3rRrdhdE5-zc9j6KksGSx9pb05I_BmWMb5TaemRibVbyCja6DUKn85m34W_46vnUt-N7vugUSVnMI88NaVXun6r2CS9tyxNCZRCbyhpfnKfQQ40xOJ75XEOZkHTZNMieQSTzFU2wNA6hMql4N_cf6M4PaBp4jEi8WnwLDPzBEy2iZnAg9duD-elrC85GcU3J-uRagRD5WmmvvGUFDXrwWdmRTJm5HytT9aKAJ1C1dA4v_ETBaydJgb7eXGuuiPXdtejkD5nmIZwHKJyXR1dX3WSCTx-OR2I872xt-YislO2lxbYLkPw", "Aw")

expect Rsa.verify_pkcs1_sha256(key_e3, "a message for the e3 key".to_utf8(), from_base64("R39UV8ldOvbDRYrMicNQTsx1pd1ZnjKR5xAr1bPENYG1YO2o6Q7NKRz3XTGzoFgN_XvIXWxCJqX4fkpN1n5coGw3BERZ13MEIj9DRYTf1gDD9k20xzuGl1t2Sqd9HvAOHIAHLNA4JHfXxWpSYxwuqO4tnNjcUjJS7hyd4NgHKhJhHbffaEmTuB8o0LSA868dKM1aH9zFgPEs9-BFX60aDzFcMxzOMefpceP647rnkykz62mGfoV2Bmb3kYXnjJULqfxguyJn82-2sKx7XsIi217BJWkQlvMzfjfFLc1W_qF2mf7gs7LfwCoqJYUgvRPWcdrkIhNocosTtZ3n_roFTg"))
expect !Rsa.verify_pkcs1_sha256(key_e3, "a message for the e3 key!".to_utf8(), from_base64("R39UV8ldOvbDRYrMicNQTsx1pd1ZnjKR5xAr1bPENYG1YO2o6Q7NKRz3XTGzoFgN_XvIXWxCJqX4fkpN1n5coGw3BERZ13MEIj9DRYTf1gDD9k20xzuGl1t2Sqd9HvAOHIAHLNA4JHfXxWpSYxwuqO4tnNjcUjJS7hyd4NgHKhJhHbffaEmTuB8o0LSA868dKM1aH9zFgPEs9-BFX60aDzFcMxzOMefpceP647rnkykz62mGfoV2Bmb3kYXnjJULqfxguyJn82-2sKx7XsIi217BJWkQlvMzfjfFLc1W_qF2mf7gs7LfwCoqJYUgvRPWcdrkIhNocosTtZ3n_roFTg"))

# A signature under another key: no.
expect !Rsa.verify_pkcs1_sha256(key_2048, "a message for the e3 key".to_utf8(), from_base64("R39UV8ldOvbDRYrMicNQTsx1pd1ZnjKR5xAr1bPENYG1YO2o6Q7NKRz3XTGzoFgN_XvIXWxCJqX4fkpN1n5coGw3BERZ13MEIj9DRYTf1gDD9k20xzuGl1t2Sqd9HvAOHIAHLNA4JHfXxWpSYxwuqO4tnNjcUjJS7hyd4NgHKhJhHbffaEmTuB8o0LSA868dKM1aH9zFgPEs9-BFX60aDzFcMxzOMefpceP647rnkykz62mGfoV2Bmb3kYXnjJULqfxguyJn82-2sKx7XsIi217BJWkQlvMzfjfFLc1W_qF2mf7gs7LfwCoqJYUgvRPWcdrkIhNocosTtZ3n_roFTg"))
expect !Rsa.verify_pkcs1_sha256(key_e3, "a message for the 2048 key".to_utf8(), from_base64("H-C36YYtKfB7cOt6S804XWEHmnJhM8qzzB9FRvkiJHCF8OqTKKr0ta2HQ_nKcw9uraVWSllR4gPtSv9QniBf25QrAkbLVZZCL93tDW1LqT8CODugX9QdDBzHBUskZQBDFUY7OyVb7PVaJ-RnvSZAx-gCSMEDSLAetU0RAsdq51jSbngMuu_SmRak1ZdWCQScFYy_aVuGu8FVeKM6hThhXOUl8lVPHUXpqDV-XV5ffeNgNXthxmIZsapR5OfF034e4wDBcmZhmEokWy5BnOSrPMJ0XCkxF_8ivSGn0pFgFpT67KHBexKIVIE0eEGouVanYteKRz1fb4mHtUopmMV-jQ"))
