## RFC 6455's frames (section 5): what a WebSocket message travels in, written and read. Pure, so
## its `expect`s check it, and a server side could share it. A frame is a header (whether it ends
## its message, what it carries, its length in 7, 16 or 64 bits, the masking key if it has one)
## and its payload. A client masks every frame it sends with a key of four random bytes; a server
## masks none.
Frame := [].{

	## What a frame carries: a message's first part (`Text`, `Binary`), a part after the first
	## (`Continuation`), or a control frame (`Close`, `Ping`, `Pong`).
	Op : [Continuation, Text, Binary, Close, Ping, Pong]

	## A frame read: whether it ends its message (`fin`), what it carries, whether it came masked,
	## its payload (unmasked), and how many bytes it took (`size`: its header's and its payload's).
	Decoded : { fin : Bool, op : Op, masked : Bool, payload : List(U8), size : U64 }

	## The bytes of a frame: `mask` is four bytes for a client's frame (the payload masked with
	## them), or `[]` for a server's.
	encode : { fin : Bool, op : Op, payload : List(U8), mask : List(U8) } -> List(U8)
	encode = |{ fin, op, payload, mask }| {
		first = (if (fin) 0x80.U8 else 0).bitwise_or(code_of(op))
		masking = if (mask.len() == 4) 0x80.U8 else 0
		count = payload.len()
		header =
			if count < 126 {
				[first, masking.bitwise_or(count.to_u8_wrap())]
			} else if count < 65536 {
				[first, masking.bitwise_or(126)].concat(big_endian(count, 2))
			} else {
				[first, masking.bitwise_or(127)].concat(big_endian(count, 8))
			}
		if mask.len() == 4 {
			header.concat(mask).concat(Frame.apply_mask(payload, mask))
		} else {
			header.concat(payload)
		}
	}

	## The frame at the start of `bytes`: `Whole` when all of it is there, `Partial` when more must
	## come first, `TooLarge` (its length) when a data frame's payload would be longer than `limit`
	## (a control frame is held to 125 bytes instead), and
	## `Broken` when it breaks the protocol: reserved bits set (no extension is ever agreed), an
	## opcode RFC 6455 doesn't define, a control frame split or longer than 125 bytes, or a 64-bit
	## length with its top bit set. The length is checked before the payload is waited for, so a
	## frame that says it is huge is refused at once.
	decode : List(U8), U64 -> [Whole(Decoded), Partial, TooLarge(U64), Broken(Str)]
	decode = |bytes, limit| {
		if bytes.len() < 2 {
			return Partial
		}
		first = bytes.get(0) ?? 0
		second = bytes.get(1) ?? 0
		fin = first.bitwise_and(0x80) != 0
		masked = second.bitwise_and(0x80) != 0
		if first.bitwise_and(0x70) != 0 {
			return Broken("a frame with reserved bits set, and no extension was agreed")
		}
		op =
			match op_of(first.bitwise_and(0x0F)) {
				Ok(known) => known
				Err(Unknown(code)) => return Broken("opcode ${code.to_str()}, which RFC 6455 doesn't define")
			}
		control = op == Close or op == Ping or op == Pong
		short = second.bitwise_and(0x7F).to_u64()
		(count, length_bytes) =
			if short == 126 {
				(read_big_endian(bytes, 2, 2), 2)
			} else if short == 127 {
				(read_big_endian(bytes, 2, 8), 8)
			} else {
				(short, 0)
			}
		if bytes.len() < 2 + length_bytes {
			return Partial
		}
		if length_bytes == 8 and count.shr_zf_wrap(63) != 0 {
			return Broken("a 64-bit length with its top bit set")
		}
		if control and (count > 125 or !fin) {
			return Broken("a control frame longer than 125 bytes, or split")
		}
		if !control and count > limit {
			return TooLarge(count)
		}
		start = 2 + length_bytes + (if (masked) 4 else 0)
		if bytes.len() < start + count {
			return Partial
		}
		payload = bytes.sublist({ start, len: count })
		Whole({
			fin,
			op,
			masked,
			payload: if (masked) Frame.apply_mask(payload, bytes.sublist({ start: 2 + length_bytes, len: 4 })) else payload,
			size: start + count,
		})
	}

	## `payload` masked with the four bytes of `mask`: each byte XORed with the mask's byte at its
	## position, modulo four. Masking again unmasks.
	apply_mask : List(U8), List(U8) -> List(U8)
	apply_mask = |payload, mask| {
		a = mask.get(0) ?? 0
		b = mask.get(1) ?? 0
		c = mask.get(2) ?? 0
		d = mask.get(3) ?? 0
		payload.map_with_index(
			|byte, at|
				match at % 4 {
					0 => byte.bitwise_xor(a)
					1 => byte.bitwise_xor(b)
					2 => byte.bitwise_xor(c)
					_ => byte.bitwise_xor(d)
				},
		)
	}

	## A close frame's payload: the code in two bytes, then the reason in UTF-8, cut to fit 125
	## bytes (at a character's start). Code 1005 ("no code") is sent as an empty payload.
	close_payload : U16, Str -> List(U8)
	close_payload = |code, reason|
		if code == 1005 {
			[]
		} else {
			[code.shr_zf_wrap(8).to_u8_wrap(), code.to_u8_wrap()].concat(cut(reason.to_utf8(), 123))
		}

	## What a close frame's payload says: an empty one is code 1005 (none given) and no reason; a
	## single byte, or a reason that isn't UTF-8, breaks the protocol.
	close_of : List(U8) -> Try({ code : U16, reason : Str }, Str)
	close_of = |payload|
		if payload.is_empty() {
			Ok({ code: 1005, reason: "" })
		} else if payload.len() == 1 {
			Err("a close frame with one byte for its code")
		} else {
			code = (payload.get(0) ?? 0).to_u16().shl_wrap(8).bitwise_or((payload.get(1) ?? 0).to_u16())
			match Str.from_utf8(payload.drop_first(2)) {
				Ok(reason) => Ok({ code, reason })
				Err(_) => Err("a close frame whose reason isn't UTF-8")
			}
		}
}

code_of : Frame.Op -> U8
code_of = |op|
	match op {
		Continuation => 0x0
		Text => 0x1
		Binary => 0x2
		Close => 0x8
		Ping => 0x9
		Pong => 0xA
	}

op_of : U8 -> Try(Frame.Op, [Unknown(U8)])
op_of = |code|
	match code {
		0x0 => Ok(Continuation)
		0x1 => Ok(Text)
		0x2 => Ok(Binary)
		0x8 => Ok(Close)
		0x9 => Ok(Ping)
		0xA => Ok(Pong)
		_ => Err(Unknown(code))
	}

## `count` bytes of `value`, the most significant first (network order).
big_endian : U64, U64 -> List(U8)
big_endian = |value, count| {
	var $out = List.with_capacity(count)
	var $left = count
	while $left > 0 {
		$left = $left - 1
		$out = $out.append(value.shr_zf_wrap(($left * 8).to_u8_wrap()).to_u8_wrap())
	}
	$out
}

## The number in `count` bytes of `bytes` from `start`, the most significant first.
read_big_endian : List(U8), U64, U64 -> U64
read_big_endian = |bytes, start, count| {
	var $value = 0.U64
	var $at = 0
	while $at < count {
		$value = $value.shl_wrap(8).bitwise_or((bytes.get(start + $at) ?? 0).to_u64())
		$at = $at + 1
	}
	$value
}

## The first `max` bytes of UTF-8 text at most, cut where a character starts.
cut : List(U8), U64 -> List(U8)
cut = |bytes, max| {
	if bytes.len() <= max {
		return bytes
	}
	var $end = max
	# A continuation byte is 0b10xxxxxx: back up to the start of its character.
	while $end > 0 and (bytes.get($end) ?? 0).bitwise_and(0xC0) == 0x80 {
		$end = $end - 1
	}
	bytes.take_first($end)
}

# RFC 6455, section 5.7's examples: "Hello" in one unmasked frame, and masked.
expect Frame.encode({ fin: Bool.True, op: Text, payload: "Hello".to_utf8(), mask: [] }) == [0x81, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f]
expect Frame.encode({ fin: Bool.True, op: Text, payload: "Hello".to_utf8(), mask: [0x37, 0xfa, 0x21, 0x3d] }) == [0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58]

expect {
	match Frame.decode([0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58], 100) {
		Whole(frame) => frame.fin and frame.op == Text and frame.masked and frame.payload == "Hello".to_utf8() and frame.size == 11
		_ => Bool.False
	}
}

# A fragmented message's two frames: "Hel", then "lo".
expect {
	bytes = [0x01, 0x03, 0x48, 0x65, 0x6c, 0x80, 0x02, 0x6c, 0x6f]
	match Frame.decode(bytes, 100) {
		Whole(first) =>
			if !first.fin and first.op == Text and first.payload == "Hel".to_utf8() and first.size == 5 {
				match Frame.decode(bytes.drop_first(first.size), 100) {
					Whole(second) => second.fin and second.op == Continuation and second.payload == "lo".to_utf8()
					_ => Bool.False
				}
			} else {
				Bool.False
			}
		_ => Bool.False
	}
}

# An unmasked ping, "Hello" (section 5.7), and its masked pong.
expect {
	match Frame.decode([0x89, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f], 100) {
		Whole(frame) => frame.op == Ping and frame.payload == "Hello".to_utf8() and !frame.masked
		_ => Bool.False
	}
}
expect {
	match Frame.decode([0x8a, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58], 100) {
		Whole(frame) => frame.op == Pong and frame.payload == "Hello".to_utf8()
		_ => Bool.False
	}
}

# A 256-byte binary message: a 16-bit length (section 5.7: 0x7E 0x01 0x00).
expect {
	payload = List.repeat(7, 256)
	bytes = Frame.encode({ fin: Bool.True, op: Binary, payload, mask: [] })
	bytes.take_first(4) == [0x82, 0x7E, 0x01, 0x00]
		and (
			match Frame.decode(bytes, 1000) {
				Whole(frame) => frame.op == Binary and frame.payload == payload and frame.size == 260
				_ => Bool.False
			}
		)
}

# A 65536-byte one: a 64-bit length (0x7F, then 0x0000000000010000), masked and back.
expect {
	payload = List.repeat(9, 65536)
	bytes = Frame.encode({ fin: Bool.True, op: Binary, payload, mask: [1, 2, 3, 4] })
	bytes.take_first(10) == [0x82, 0xFF, 0, 0, 0, 0, 0, 1, 0, 0]
		and (
			match Frame.decode(bytes, 65536) {
				Whole(frame) => frame.payload == payload and frame.size == 14 + 65536
				_ => Bool.False
			}
		)
}

# Lengths at the edges of each form: 125 in 7 bits, 126 and 65535 in 16, 65536 in 64.
expect Frame.encode({ fin: Bool.True, op: Binary, payload: List.repeat(0, 125), mask: [] }).take_first(2) == [0x82, 125]
expect Frame.encode({ fin: Bool.True, op: Binary, payload: List.repeat(0, 126), mask: [] }).take_first(4) == [0x82, 126, 0, 126]
expect Frame.encode({ fin: Bool.True, op: Binary, payload: List.repeat(0, 65535), mask: [] }).take_first(4) == [0x82, 126, 0xFF, 0xFF]

# Not all there yet: no length, half a 16-bit length, half a payload, a mask cut short.
expect Frame.decode([0x81], 100) == Partial
expect Frame.decode([0x81, 126, 0x01], 1000) == Partial
expect Frame.decode([0x81, 0x05, 0x48, 0x65], 100) == Partial
expect Frame.decode([0x81, 0x85, 0x37, 0xfa], 100) == Partial

# Too large, said by the header before any of the payload came: 2^40 bytes. A ping isn't held to
# the limit, which counts what a message has gathered so far.
expect Frame.decode([0x82, 127, 0, 0, 0x01, 0, 0, 0, 0, 0], 16777216) == TooLarge(1099511627776)
expect {
	match Frame.decode([0x89, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f], 2) {
		Whole(frame) => frame.op == Ping
		_ => Bool.False
	}
}

# Broken: reserved bits, an unknown opcode, a long ping, a split close, a 64-bit length's top bit.
expect {
	match Frame.decode([0xC1, 0x00], 100) {
		Broken(_) => Bool.True
		_ => Bool.False
	}
}
expect {
	match Frame.decode([0x83, 0x00], 100) {
		Broken(why) => why.contains("opcode 3")
		_ => Bool.False
	}
}
expect {
	match Frame.decode([0x89, 126, 0, 126].concat(List.repeat(0, 126)), 1000) {
		Broken(_) => Bool.True
		_ => Bool.False
	}
}
expect {
	match Frame.decode([0x08, 0x00], 100) {
		Broken(_) => Bool.True
		_ => Bool.False
	}
}
expect {
	match Frame.decode([0x82, 127, 0x80, 0, 0, 0, 0, 0, 0, 0], 100) {
		Broken(_) => Bool.True
		_ => Bool.False
	}
}

# A close frame's payload: the code, then the reason; none at all is 1005.
expect Frame.close_payload(1000, "bye") == [0x03, 0xE8, 0x62, 0x79, 0x65]
expect Frame.close_payload(1005, "ignored") == []
expect Frame.close_of([0x03, 0xE8, 0x62, 0x79, 0x65]) == Ok({ code: 1000, reason: "bye" })
expect Frame.close_of([]) == Ok({ code: 1005, reason: "" })
expect Frame.close_of([0x03]).is_err()
expect Frame.close_of([0x03, 0xE8, 0xFF]).is_err()

# A reason past 123 bytes is cut at a character's start: "é" is two bytes, so 61 of them and a
# half would be 123; the half is left out.
expect {
	payload = Frame.close_payload(1001, Str.repeat("é", 70))
	payload.len() == 2 + 122 and Frame.close_of(payload) == Ok({ code: 1001, reason: Str.repeat("é", 61) })
}
