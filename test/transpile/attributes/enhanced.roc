# enhanced:src (D-125): an <img>'s photo, its src and the server's mark (Html.enhanced), lazy unless it
# says how it loads; async unless it says how it decodes. A plain src is left as it is.
literal = Html.void("img", [Html.attr_literal("src", "/images/harbour.jpg"), Html.enhanced, Html.attr_literal("alt", "The harbour"), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])
value = Html.void("img", [Html.attr("src", post.cover), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("width", "120"), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])
computed = Html.void("img", [Html.attr_of("src", || Html.attr_value(photo!())), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])
priority = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("fetchpriority", "high"), Html.attr_literal("decoding", "sync"),])
eager = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("loading", "eager"), Html.attr_literal("decoding", "async"),])
plain = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.attr_literal("alt", ""),])

# rocx: generated from enhanced.rocx: edit that file, not this one. Line N here is line N there.
