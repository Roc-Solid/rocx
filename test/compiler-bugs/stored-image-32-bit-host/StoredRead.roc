# A constant whose value is written from its expression (a value-form root)
# reading another constant that is stored as an image with a pointer in it:
# `both` holds `greeting` twice, and `greeting` is too long to be held in
# its descriptor. A stored image is at the 64-bit layout; a 32-bit compiler
# host read it as a live value at its own width. With safety checks that
# indexed past the program's const plans ("index out of bounds"); without,
# `both` was stored wrong, which `checked`, evaluated from it, finds.
StoredRead := [].{
	greeting = "a string longer than a small string, held in an allocation of its own"

	both = [greeting, greeting]

	checked = if both == [greeting, greeting] { both.len() } else { crash "both was stored wrong" }
}
