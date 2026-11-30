## One record field shown three times through `Lib.show`, as a `.rocx` component's holes are: the
## shape rocx met (packages/admin's Cell). Checked from its canonicalized cache entry, it was refused.
import Lib

Cell := [].{
	view : { cell : { text : Str, code : Bool, utc : Bool, href : Str } } -> Lib
	view = |{ cell }| {
		shown =
			if cell.code {
				Lib.show(cell.text)
			} else if cell.utc {
				Lib.show(cell.text)
			} else {
				Lib.show(cell.text)
			}
		if cell.href.is_empty() shown else Lib.text("x")
	}
}
