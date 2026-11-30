## A program's root: each of a/ and b/ has this, Cell.roc and Lib.roc byte for byte, and its own Dep.roc.
import Cell
import Lib

Main := [].{
	main : Lib
	main = Cell.view({ cell: { text: "x", code: False, utc: False, href: "" } })
}
