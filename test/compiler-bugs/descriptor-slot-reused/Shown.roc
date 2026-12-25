Value : { name : Str, value : Str, null : Bool }

shown : List(Value), List({ name : Str, kind : Str }) -> List(Value)
shown = |values, columns| {
	value_of = |column| values.find_first(|each| each.name == column.name) ?? { name: column.name, value: "", null: Bool.True }
	columns.map(|column| value_of(column))
}

main! = |args| {
	n = args.len().to_str()
	values = [{ name: "a name long enough for the heap ${n}", value: "the first value, on the heap ${n}", null: Bool.False }]
	columns = [
		{ name: "a name long enough for the heap ${n}", kind: "NUMBER, a kind on the heap ${n}" },
		{ name: "another name long enough ${n}", kind: "INTEGER, a kind on the heap ${n}" },
	]
	for each in shown(values, columns) {
		echo!("${each.name}: ${each.value}\n")
	}
	Ok({})
}
