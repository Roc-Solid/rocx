# A pure view's spread, whose fields rocx doesn't write out: Roc's record update; alone, the record as
# it is.
import Base
Button := [].{
	view : { kind : Str, label : Str } -> Html
	view = |{ kind, ..rest }| Html.component(|| Base.view!({ ..rest, size: || 3, }))
}

Alone := [].{
	view : { kind : Str, label : Str } -> Html
	view = |{ kind, ..rest }| Html.component(|| Base.view!(rest))
}

# rocx: generated from spreads-pure.rocx: edit that file, not this one. Line N here is line N there.
