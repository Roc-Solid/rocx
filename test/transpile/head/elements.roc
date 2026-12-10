# <Meta>, <Link> and <Style> (D-054): elements in the document's <head>, written as a <meta>'s, a
# <link>'s and a <style>'s are; <Style>'s CSS static, as written.
meta = Html.document_head(Html.void("meta", [Html.attr_literal("name", "description"), Html.attr_of("content", || Html.attr_value(summary!())),]))
link = Html.document_head(Html.void("link", [Html.attr_literal("rel", "canonical"), Html.attr_literal("href", "/posts"),]))
style = Html.document_head(Html.element("style", [], [Html.source_text("p { color: red }")]))

# rocx: generated from elements.rocx: edit that file, not this one. Line N here is line N there.
