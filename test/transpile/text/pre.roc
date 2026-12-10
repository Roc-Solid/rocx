# A <pre> and a <textarea> keep their whitespace as written.
pre = Html.element("pre", [], [Html.text("  a\n  "),
  Html.element("b", [], [Html.text("b"),]), Html.text("  "),])
textarea = Html.element("textarea", [], [Html.text("  a  b\n  c"),
  ])

# rocx: generated from pre.rocx: edit that file, not this one. Line N here is line N there.
