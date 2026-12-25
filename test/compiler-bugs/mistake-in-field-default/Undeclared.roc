Page := { items : List(Undeclared) ?? [], count : U64 }

main! = |_args| {
	page : Page
	page = { count: 1 }
	echo!(page.count.to_str())
	Ok({})
}
