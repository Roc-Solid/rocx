## Show.roc's `view` using `show` from another module (Lib.roc): the shape rocx met (an app's page
## showing a record's field twice through the platform's `Html.hole`). Refused at `c1` on the pin.
import Lib

Imported := [].{
	view : { r : { a : Str, b : Str, c : Str } } -> Str
	view = |{ r }| {
		a = Lib.show(r.a)
		b = Lib.show(r.b)
		c1 = Lib.show(r.c)
		c2 = Lib.show(r.c)
		"${a} ${b} ${c1} ${c2}"
	}
}

expect Imported.view({ r: { a: "1", b: "2", c: "3" } }) == "<1> <2> <3> <3>"
