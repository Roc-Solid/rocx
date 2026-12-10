# A hole's if with no else (D-070): nothing shows otherwise, an empty fragment rocx adds; each branch a
# hole, so text or markup; static when the condition reads nothing that changes; lines stay lines.
open = Html.element("div", [], [Html.branched(|| Ok(if (open!() ) "0" else "1"), || if (open!() ) Html.shown({ Html.element("p", [], [Html.text("Open"),]) }) else Html.empty()),])
static = Html.element("div", [], [(if (ready) Html.shown( Html.element("i", [], [])) else Html.empty()),])
text = Html.element("p", [], [Html.branched(|| Ok(if (busy!() ) "0" else "1"), || if (busy!() ) Html.shown({ "Saving…" }) else Html.empty()),])
else_if = Html.element("div", [], [Html.branched(|| Ok(if (a!()) "0" else if (b!()) "1" else "2"), || if (a!()) Html.shown( Html.element("i", [], []) ) else if (b!()) Html.shown( Html.element("u", [], [])) else Html.empty()),])
lines = Html.element("div", [], [Html.branched(|| Ok(if (open!() ) "0" else "1"), || if (open!() ) Html.shown({
	Html.element("p", [], [Html.text("Open"),])
}) else Html.empty()),])

# rocx: generated from if-without-else.rocx: edit that file, not this one. Line N here is line N there.
