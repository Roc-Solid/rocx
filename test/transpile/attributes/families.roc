# Every kind of attribute, static: one that reads nothing that changes is set once. Text and numbers
# are the same call, picked by type.
static = Html.void("input", [Html.attr("value", v), Html.optional("title", t), Html.attr("disabled", off), Html.class_if("on", on), Html.style_var("--w", w), Html.attr("class", c),])
picked = Html.void("img", [Html.attr("alt", a), Html.attr("width", w),])
style_property = Html.element("p", [Html.style_var("color", c),], [])
custom_property = Html.element("p", [Html.style_var("--size", s),], [])
optional = Html.element("a", [Html.optional("rel", r),], [])
literal = Html.element("a", [Html.attr_literal("href", "/a"), Html.attr_literal("title", "single"),], [Html.text("x"),])
flag = Html.void("input", [Html.attr("required", Bool.True),])

# rocx: generated from families.rocx: edit that file, not this one. Line N here is line N there.
