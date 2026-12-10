# Variants (D-209): each view! is a definition of its own, and the component's view! picks one through
# Html.variants!, its lines kept; the component's <style> is the default's alone, and each
# variant's its own.
import pf.Html

Notice := [].{
	variant_default! : { text : () => Str } => Html
	variant_default! = |{ text: text! }|
		Html.element("p", [Html.attr_literal("class", "plain rx-dx6t4h"),], [Html.hole_of(|| Html.hole(text!())),])



	view! = |props| Html.variants!("variants/varied.Notice", "Notice", ["Loud", "Behind glass"], |at| if (at == 1) Notice.variant_loud!(props) else if (at == 2) Notice.variant_behind_glass!(props) else Notice.variant_default!(props))
		variant_loud! = |{ text: text! }|
			Html.element("h2", [Html.attr_literal("class", "loud rx-2psv6d"),], [Html.hole_of(|| Html.hole(text!())),])


	

	
		variant_behind_glass! = |{ text: text! }|
			Html.element("p", [], [Html.hole_of(|| Html.hole(text!())),])
	
}

# rocx: generated from varied.rocx: edit that file, not this one. Line N here is line N there.
