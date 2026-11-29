app [main!] { pf: platform "platform/main.roc" }

# Two string literals too long to be small strings, so each is read from the program's read-only
# data, behind a refcount word. The first is 24 bytes, a multiple of 8, so its last bytes are text
# and not padding. The `+ 1` is there for its code alone: Shorter.roc is the same without it.
main! = || {
	first = "Twenty-four bytes long: "
	second = "and a second literal, as long as you like"
	first.count_utf8_bytes() + second.count_utf8_bytes() + 1
}
