## Every <style> in the app's .rocx files, scoped to the markup it styles (a component's, or at a
## file's top level the file's), as one stylesheet, which the root layout puts in its <head>:
## `<NoHydration>{Styles.style}</NoHydration>`. Written by rocx: edit the <style>s.
import pf.Html

Styles := [].{
	## The stylesheet's text.
	css : Str
	css = ""

	## Where the browser gets it: a file whose name is its content's hash, beside start.js (`/rocx/styles-<hash>.css`),
	## which it keeps; empty when the build has no browser's copy to put it in (then `style` is inline).
	href : Str
	href = ""

	## The stylesheet in a page's <head>: a <link> to `href`, or the stylesheet in a <style> when
	## there is no file; nothing when no file has a <style>.
	style : Html
	style = Html.empty()
}

# rocx: generated from every .rocx file's <style>: rocx build writes it.
