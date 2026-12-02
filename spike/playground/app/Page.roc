import pf.Html
import pf.Solid exposing [create_signal!]

Page := [].{
	view! = |_| {
		(count!, set_count!) = create_signal!(0.I64)
		Html.element(
			"main",
			[],
			[
				Html.element("h1", [], [Html.text("Hello, Roc Solid")]),
				Html.element(
					"button",
					[Html.on("click", || set_count!(count!() + 1))],
					[
						Html.text("Clicked "),
						Html.hole_of(|| Html.hole(count!().to_str())),
						Html.text(" times"),
					],
				),
			],
		)
	}
}
