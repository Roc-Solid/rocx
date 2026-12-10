# A local definition: `_lang = …`; what it reads (`params`) is still used, so it stays.
import pf.Html

view! = |{ params: params! }| {
	_lang = params!().lang
	Html.element("main", [], [Html.no_hydration([]),])
}

# rocx: generated from local.rocx: edit that file, not this one. Line N here is line N there.
