app [main!] { pf: platform "platform/main.roc" }

# App.roc without its `+ 1`: a few instructions less code, and nothing else.
main! = || {
	first = "Twenty-four bytes long: "
	second = "and a second literal, as long as you like"
	first.count_utf8_bytes() + second.count_utf8_bytes()
}
