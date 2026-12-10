import { test } from "node:test";
import assert from "node:assert/strict";
import { RocxError, transpile, transpileModule, viewsDefined } from "../rocx-cli/rocx.mjs";
import { remap } from "../rocx-cli/rocx.mjs";
import { scopeClass } from "../rocx-cli/rocx.mjs";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

/** The generated code without the closing note, which every output ends with. */
const roc = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");

function failure(source) {
	try {
		transpile(source, "T.rocx");
	} catch (error) {
		assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
		return { reason: error.reason, line: error.line, column: error.column };
	}
	assert.fail("expected the source to be refused");
}

test("elements, attributes, text and holes", () => {
	assert.equal(roc(`x = <a href={link} title="Hi">{caption}</a>`), `x = Html.element("a", [Html.attr("href", link), Html.attr_literal("title", "Hi"),], [Html.shown(caption),])`);
	assert.equal(roc(`x = <div class:on={a} hidden={b} required></div>`), `x = Html.element("div", [Html.class_if("on", a), Html.attr("hidden", b), Html.attr("required", Bool.True),], [])`);
	assert.equal(roc(`x = <p>{pill} {...rows}</p>`), `x = Html.element("p", [], [Html.shown(pill), Html.text(" "), Html.join(rows),])`);
	assert.equal(roc(`x = <br />`), `x = Html.void("br", [])`);
	assert.equal(roc(`x = <div />`), `x = Html.element("div", [], [])`);
	assert.equal(roc(`x = <!doctype html>`), `x = Html.doctype()`);
	assert.equal(roc(`x = <><b>a</b></>`), `x = Html.join([Html.element("b", [], [Html.text("a"),]),])`);
	assert.equal(roc(`x = <></>`), `x = Html.join([])`, "the empty fragment: nothing, as Html.empty() is");
});

test("components: a type's view!, imported or this file's, run where they are rendered; a tag that names none is refused (D-169)", () => {
	const source = `import ui.StatusPill\nimport Button as Btn\n\nx = <StatusPill status={s} />\ny = <Btn label="Go" primary />\nz = <Local>hi</Local>\n\nLocal := [].{\n\tview! : { children : List(Html) } => Html\n\tview! = |{ children }| <p>{...children}</p>\n}`;
	const lines = roc(source).split("\n");
	assert.equal(lines[3], `x = StatusPill.view!({ status: s, })`, "a package's is markup, made where it is written");
	assert.equal(lines[4], `y = Html.component(|| Btn.view!({ label: || "Go", primary: || Bool.True, }))`, "its value props are getters (D-039)");
	assert.equal(lines[5], `z = Html.component(|| Local.view!({ children: [Html.text("hi"),], }))`, "a type of this file's");
	// A function is called in a hole, never written as a tag: one way to write a component.
	assert.deepEqual(failure(`local_thing! = |{ children }| <p>{...children}</p>\nx = <LocalThing>hi</LocalThing>`), {
		reason: "<LocalThing> isn't a component here: a component is a type with a view! in its block (LocalThing := [].{ view! = |props| … }), in this file or imported (import LocalThing, or import pf.LocalThing for the platform's); a function is called in a hole: {local_thing({ … })} (D-169)",
		line: 2,
		column: 5,
	});
	assert.match(failure(`x = <Title>Home</Title>`).reason, /^<Title> isn't a component here: .*import pf\.Title/, "one written without its import");
	const paths = roc(`import Ui/Card\nimport ../Ui/Pill as P\n\nx = <Card><P /></Card>`).split("\n");
	assert.equal(paths[3], `x = Html.component(|| Card.view!({ children: [Html.component(|| P.view!({})),], }))`, "modules imported by path count too");
});

test("output lines are input lines", () => {
	const source = [
		"view = |posts|",
		"\t<ul",
		'\t\tclass="list"',
		"\t>",
		"\t\t{...posts.map(|post|",
		"\t\t\t<li>",
		"\t\t\t\t{post.title}",
		"\t\t\t\tmore text",
		"\t\t\t</li>",
		"\t\t)}",
		"\t\t<!-- a comment",
		"\t\t     over two lines -->",
		"\t\t{# and a Roc-side one",
		"\t\t   over two lines }",
		"\t\t<script>",
		"\t\t\tif (a < b) { go() }",
		"\t\t</script>",
		"\t</ul>",
	].join("\n");
	const out = roc(source);
	assert.equal(out.split("\n").length, source.split("\n").length);
	assert.match(out.split("\n")[6], /Html\.shown\(post\.title\)/);
	assert.match(out.split("\n")[7], /Html\.text\(" more text"\)/, "after a value on the line above: a space");
	assert.match(out.split("\n")[15], /"\\t\\t\\tif \(a < b\) \{ go\(\) \}"/);
});

test("< is markup only where an expression can start", () => {
	assert.equal(roc(`x = a < b`), `x = a < b`);
	assert.equal(roc(`x = f(y)<z`), `x = f(y)<z`);
	assert.equal(roc(`x = n<b`), `x = n<b`);
	assert.equal(roc(`x = if (a < b) <b/> else <i/>`), `x = if (a < b) Html.element("b", [], []) else Html.element("i", [], [])`);
	assert.equal(roc(`x = match m { A => <b/>, B => [<i/>] }`), `x = match m { A => Html.element("b", [], []), B => [Html.element("i", [], [])] }`);
	assert.equal(roc(`x = |p| <b/>`), `x = |p| Html.element("b", [], [])`);
	assert.equal(roc(`Props := { fallback : Html ?? <></>, n : U64 }`), `Props := { fallback : Html ?? Html.join([]), n : U64 }`, "a default after ??");
	assert.equal(roc(`x = found ?? <i/>`), `x = found ?? Html.element("i", [], [])`);
	assert.equal(roc(`x = f? <b`), `x = f? <b`, "a lone ? ends a value");
	assert.equal(roc(`x = a ?? |b| b`), `x = a ?? |b| b`);
	assert.equal(roc(`x = {\n\tm = match a { B => 1 }\n\t<b/>\n}`), `x = {\n\tm = match a { B => 1 }\n\tHtml.element("b", [], [])\n}`, "first on its line, after a statement");
	assert.equal(roc(`x = '<'`), `x = '<'`);
	assert.equal(roc(`x = "<b>" # <i>`), `x = "<b>" # <i>`);
	assert.equal(roc(`x = "a\\"<b>${1}"`), `x = "a\\"<b>${1}"`);
	assert.equal(roc("x =\n\t\\\\<b>${y}</b>"), "x =\n\t\\\\<b>${y}</b>", "a \\\\ line is a string");
	assert.equal(roc(`x = "\${<b/>}"`), `x = "\${Html.element("b", [], [])}"`);
});

test("HTML's whitespace rule, as Svelte has it, but for a space on the tag's line", () => {
	assert.equal(roc(`x = <p>Published {at}</p>`), `x = Html.element("p", [], [Html.text("Published "), Html.shown(at),])`);
	assert.equal(roc(`x = <p>a <b>b</b> c</p>`), `x = Html.element("p", [], [Html.text("a "), Html.element("b", [], [Html.text("b"),]), Html.text(" c"),])`);
	assert.equal(roc(`x = <p>\n\t\tone\n\t\ttwo\n\t</p>`), `x = Html.element("p", [], [\n\t\tHtml.text("one two"),\n\t\t\n\t])`);
	assert.equal(roc(`x = <p>  spaced   out  </p>`), `x = Html.element("p", [], [Html.text(" spaced out "),])`, "runs collapsed; a space on the tag's line stays");
	assert.equal(roc(`x = <span>You are </span>`), `x = Html.element("span", [], [Html.text("You are "),])`, "a space before the closing tag, on its line, stays");
	assert.equal(roc(`x = <b> x</b>`), `x = Html.element("b", [], [Html.text(" x"),])`, "and one after the opening tag");
	assert.equal(roc(`x = <span> </span>`), `x = Html.element("span", [], [Html.text(" "),])`, "a space alone is a space");
	assert.equal(roc(`x = <span>\n</span>`), `x = Html.element("span", [], [\n])`, "a line break alone is nothing");
	assert.equal(roc(`x = <p> one \n</p>`), `x = Html.element("p", [], [Html.text(" one"),\n])`, "whitespace with a line break before the closing tag goes, spaces before the break too");
	assert.equal(roc(`x = <p>\t \n\tone </p>`), `x = Html.element("p", [], [\n\tHtml.text("one "),])`, "and after the opening tag");
	assert.equal(roc(`x = <p>Hi <!-- a comment -->\n</p>`), `x = Html.element("p", [], [Html.text("Hi"),\n])`, "a comment's whitespace is the run's");
	assert.equal(roc(`x = <p><b>a</b> </p>`), `x = Html.element("p", [], [Html.element("b", [], [Html.text("a"),]), Html.text(" "),])`, "between an element and the closing tag, on one line");
	assert.equal(
		roc(`x = <p>\n\tthe <a href="/t">terms</a> and\n\t<a href="/p">policy</a> of\n\t{name}\n</p>`),
		`x = Html.element("p", [], [\n\tHtml.text("the "), Html.element("a", [Html.attr_literal("href", "/t"),], [Html.text("terms"),]), Html.text(" and "),\n\tHtml.element("a", [Html.attr_literal("href", "/p"),], [Html.text("policy"),]), Html.text(" of "),\n\tHtml.shown(name),\n])`,
		"a line break next to a link or a value is a space, as in HTML",
	);
	assert.equal(roc(`x = <ul>\n\t<li>a</li>\n\t<li>b</li>\n</ul>`), `x = Html.element("ul", [], [\n\tHtml.element("li", [], [Html.text("a"),]), Html.text(" "),\n\tHtml.element("li", [], [Html.text("b"),]),\n])`);
	assert.equal(roc(`x = <pre>  a\n  <b>b</b>  </pre>`), `x = Html.element("pre", [], [Html.text("  a\\n  "),\n  Html.element("b", [], [Html.text("b"),]), Html.text("  "),])`, "pre keeps it");
	assert.equal(roc(`x = <p>a&nbsp;\n</p>`), `x = Html.element("p", [], [Html.text("a\u00a0"),\n])`, "&nbsp; is not whitespace");
	assert.equal(roc(`import Button\nx = <Button>\n\tSave\n</Button>`), `import Button\nx = Html.component(|| Button.view!({ children: [\n\tHtml.text("Save"),\n], }))`);
});

test("entities and literal text", () => {
	assert.equal(roc(`x = <p>Tom &amp; Jerry &middot; &#x2014; &#39;</p>`), `x = Html.element("p", [], [Html.text("Tom & Jerry · — '"),])`);
	// Only these names: Object's own methods (`name in ENTITIES` answered them) are unknown too.
	for (const name of ["toString", "constructor", "valueOf", "hasOwnProperty"]) {
		assert.match(failure(`x = <p>&${name};</p>`).reason, new RegExp(`^unknown entity &${name};`));
		assert.match(failure(`x = <p title="&${name};" />`).reason, new RegExp(`^unknown entity &${name};`));
	}
	// A number past Unicode's last code point, at its line.
	assert.deepEqual(failure(`x =\n\t<p>&#x110000;</p>`), { reason: "&#x110000; is no character: Unicode's last is &#x10FFFF;", line: 2, column: 5 });
	assert.match(failure(`x = <p title="&#1114112;" />`).reason, /^&#1114112; is no character/);
	assert.equal(roc(`x = <p>{"<"} and {"{"}</p>`), `x = Html.element("p", [], [Html.shown("<"), Html.text(" and "), Html.shown("{"),])`);
	assert.equal(roc(`x = <p title="a &quot;b&quot;" />`), `x = Html.element("p", [Html.attr_literal("title", "a \\"b\\""),], [])`);
});

test("script and style keep their text as written", () => {
	assert.equal(roc(`x = <style>a { color: red }</style>`), `x = Html.element("style", [], [Html.source_text("a { color: red }"),])`);
	assert.equal(roc("x = <script>\n\tlet s = `${1}`\n</script>"), 'x = Html.element("script", [], [Html.source_text(Str.join_with(["", \n\t"\\tlet s = `\\${1}`", \n""], "\\n")),])');
	assert.equal(roc(`x = while (i < n) <b/>`), `x = while (i < n) Html.element("b", [], [])`, "after a condition, an expression starts");
});

test("every file is components: a page's markup has handlers and keys too; Html is the platform's", () => {
	assert.equal(roc(`x = <button on:click={save!}>Save</button>`), `x = Html.element("button", [Html.on("click", save!),], [Html.text("Save"),])`);
	assert.equal(roc(`x = <li key={item.id}>{item.text}</li>`), `x = Html.element("li", [Html.key(item.id),], [Html.shown(item.text),])`);
	assert.equal(roc(`import Pill\nx = <Pill on={a} />`), `import Pill\nx = Html.component(|| Pill.view!({ on: || a, }))`, "a component's prop may be called on");
	assert.equal(roc(`import Row\nx = <ul>{...rows.map(|r| <Row key={r.id} />)}</ul>`), `import Row\nx = Html.element("ul", [], [Html.list_of(|| rows.map(|r| Html.component(|| Row.view!({})))),])`, "a component's key is its .map row's (D-071), never a prop");
	// Anywhere else nothing keeps it by its key (D-169).
	assert.deepEqual(failure(`import Row\nx = <div><Row key={k} /></div>`), {
		reason: "key on <Row> is the key of the .map row it is the root of (D-071), and this <Row> is no row's root, so nothing keeps it by its key: drop it; or, to make it anew when a value changes, write {...[value].map(|value| <Row key={value.id} … />)}",
		line: 2,
		column: 15,
	});
	assert.match(failure(`import Row\nx = <ul>{...rows.map(|r| <li><Row key={r.id} /></li>)}</ul>`).reason, /^key on <Row> is the key of the \.map row/, "inside a row's root, it is no row's");
	// There is no other Html: the html package, which rendered static pages, is gone.
	assert.deepEqual(failure("import html.Html\n\nview! = |_| <p>Hi</p>"), {
		reason: "import html.Html: markup is components, written with the platform's Html, which the server renders and the browser hydrates: import pf.Html",
		line: 1,
		column: 8,
	});
	assert.match(failure("import pf.Server\nimport ui.Html as Page\n").reason, /^import ui\.Html: markup is components/);
});

test("on: a component's handlers are effects, given what the event says", () => {
	const component = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	const refused = (source) => {
		try {
			component(source);
		} catch (error) {
			assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
			return error.reason;
		}
		assert.fail("expected the source to be refused");
	};
	assert.equal(component(`x = <button on:click={save!}>Save</button>`), `x = Html.element("button", [Html.on("click", save!),], [Html.text("Save"),])`);
	assert.equal(component(`x = <input type="checkbox" on:change.checked={set_done!} />`), `x = Html.void("input", [Html.attr_literal("type", "checkbox"), Html.on_checked("change", set_done!),])`);
	assert.equal(component(`x = <div tabindex="0" on:keydown.ArrowUp={up!} on:keydown.w={up!} />`), `x = Html.element("div", [Html.attr_literal("tabindex", "0"), Html.on_named_key("keydown", "ArrowUp", up!), Html.on_named_key("keydown", "w", up!),], [])`);
	assert.match(refused(`x = <b on:click="go()" />`), /not a string: a handler is Roc, never script/);
	assert.match(refused(`x = <b on:click />`), /on:click needs \{a handler\}/);
	assert.match(refused(`x = <b on:click??={a} />`), /takes \{a handler\}/);
	assert.match(refused(`x = <b on:Click={a} />`), /write on:event=\{a handler\}/);
	assert.match(refused(`x = <b on:input.blob={a} />`), /takes .value, .checked, .keys, .point, .turn, .visible, .data or .files, a key's name \(.Enter, .ArrowUp, .w\) after any modifier keys \(.Shift\+Enter, .Mod\+K\), or .prevent, not .blob/);
	// Key combinations: the modifier keys held, each once, then the key; `.keys` gives them all.
	assert.equal(component(`x = <input on:keydown.Shift+Enter={send!} on:keydown.Mod+K={open!} on:keydown.Ctrl+Alt+Delete={reset!} on:keyup.Mod+Space={go!} />`), `x = Html.void("input", [Html.on_named_key("keydown", "Shift+Enter", send!), Html.on_named_key("keydown", "Mod+K", open!), Html.on_named_key("keydown", "Ctrl+Alt+Delete", reset!), Html.on_named_key("keyup", "Mod+ ", go!),])`);
	assert.equal(component(`x = <input on:keydown.keys={pressed!} />`), `x = Html.void("input", [Html.on_keys("keydown", pressed!),])`);
	assert.match(refused(`x = <input on:keydown.key={pressed!} />`), /^on:keydown\.key: write on:keydown\.keys=\{\|keys\| …\}, which gets the key \(keys\.key\)/, "the key alone is .keys's key");
	assert.match(refused(`x = <input on:keydown.Hyper+K={a} />`), /Hyper isn't a modifier key: the keys held are Shift, Ctrl, Alt, Meta and Mod/);
	assert.match(refused(`x = <input on:keydown.Shift+Shift+K={a} />`), /each modifier key goes in once/);
	assert.match(refused(`x = <input on:keydown.Mod+Ctrl+K={a} />`), /Mod is ⌘ on macOS and Ctrl elsewhere/);
	assert.match(refused(`x = <input on:keydown.Shift+={a} />`), /not .Shift\+/);
	assert.match(refused(`x = <input on:click.Shift+Enter={a} />`), /a key's name goes with on:keydown or on:keyup/);
	assert.match(refused(`x = <input data-a+b="c" />`), /unexpected \+ in data-a\+b: a \+ joins the keys of a combination/);
	// <Document> and <Window>: handlers on the whole document or window, written as an element's.
	assert.equal(component(`x = <Document on:keydown.Mod+K={open!} on:keydown.Escape={close!} on:click.prevent={away!} />`), `x = Html.on_document([Html.on_named_key("keydown", "Mod+K", open!), Html.on_named_key("keydown", "Escape", close!), Html.on_prevent("click", away!),])`);
	assert.equal(component(`x = <Window on:resize={fit!} on:keydown.keys={pressed!} />`), `x = Html.on_window([Html.on("resize", fit!), Html.on_keys("keydown", pressed!),])`);
	assert.match(refused(`x = <Document on:click={a}><p>x</p></Document>`), /<Document> renders nothing, so it has no children/);
	assert.match(refused(`x = <Document class="a" on:click={a} />`), /<Document> takes handlers only/);
	assert.match(refused(`x = <Window on:frame.ms={tick!} />`), /on:frame.ms is gone \(D-183\): frames are a hook/);
	assert.match(refused(`x = <Document onclick="go()" />`), /inline event handlers \(onclick\) aren't allowed/);
	assert.equal(component(`import Document\n\nx = <Document title="t" />`), `import Document\n\nx = Html.component(|| Document.view!({ title: || "t", }))`, "a module of the file's own by that name is a component, its value props getters (D-039)");
	// <Meta>, <Link> and <Style> (D-054): elements in the document's <head>, written as a <meta>'s, a
	// <link>'s and a <style>'s are; <Style>'s CSS static, as written.
	assert.equal(component(`x = <Meta name="description" content={summary!()} />`), `x = Html.document_head(Html.void("meta", [Html.attr_literal("name", "description"), Html.attr_of("content", || Html.attr_value(summary!())),]))`);
	assert.equal(component(`x = <Link rel="canonical" href="/posts" />`), `x = Html.document_head(Html.void("link", [Html.attr_literal("rel", "canonical"), Html.attr_literal("href", "/posts"),]))`);
	assert.equal(component(`x = <Style>p { color: red }</Style>`), `x = Html.document_head(Html.element("style", [], [Html.source_text("p { color: red }")]))`);
	assert.match(refused(`x = <Style />`), /<Style> holds its CSS/);
	assert.match(refused(`x = <Meta name="a">b</Meta>`), /<Meta> has no children/);
	assert.match(refused(`x = <Link rel="x" on:load={a} />`), /<Link> is an element in the document's <head>: it takes no handlers/);
	assert.equal(component(`import Meta\n\nx = <Meta title="t" />`), `import Meta\n\nx = Html.component(|| Meta.view!({ title: || "t", }))`, "a module of the file's own by that name is a component");
	// Drag and drop are events as any other; `.prevent` takes over what the browser would do.
	assert.equal(component(`x = <li draggable="true" on:dragstart={start!} on:dragend={stop!}>a</li>`), `x = Html.element("li", [Html.attr_literal("draggable", "true"), Html.on("dragstart", start!), Html.on("dragend", stop!),], [Html.text("a"),])`);
	assert.equal(component(`x = <ul on:dragenter={over!} on:dragleave={out!} on:drop={|| put!(day)} on:drop.value={dropped!} />`), `x = Html.element("ul", [Html.on("dragenter", over!), Html.on("dragleave", out!), Html.on("drop", || put!(day)), Html.on_value("drop", dropped!),], [])`);
	assert.equal(component(`x = <a href="/next" on:click.prevent={go!}>Next</a>`), `x = Html.element("a", [Html.attr_literal("href", "/next"), Html.on_prevent("click", go!),], [Html.text("Next"),])`);
	assert.match(refused(`x = <b on:input.constructor={a} />`), /not .constructor/);
	// D-183: frames are a hook in the component's body, not an element's handler.
	assert.match(refused(`x = <div on:frame={tick!} />`), /on:frame is gone \(D-183\): frames are a hook in the component's body, on_frame!\(\|ms\| …\)/);
	assert.match(refused(`x = <i on:frame.ms={tick!}></i>`), /on:frame.ms is gone \(D-183\).*create_effect!\(moving!, \|on\| if on \{ on_frame!\(\|ms\| …\) \}\)/);
	assert.match(refused(`x = <div on:click.ms={tick!} />`), /on:click.ms is gone \(D-183\)/);
	assert.match(refused(`x = <div on:viewport.value={seen!} />`), /write on:viewport=\{\|view\| …\}/);
	assert.match(refused(`x = <Window on:viewport={seen!} />`), /<Window> takes handlers only/);
	// SVG's elements named with capitals are written as SVG names them; an HTML tag isn't.
	assert.equal(component(`x = <svg><defs><linearGradient id="g"><stop offset="0" /></linearGradient><clipPath id="c"><rect /></clipPath></defs></svg>`), `x = Html.element("svg", [], [Html.element("defs", [], [Html.element("linearGradient", [Html.attr_literal("id", "g"),], [Html.element("stop", [Html.attr_literal("offset", "0"),], []),]), Html.element("clipPath", [Html.attr_literal("id", "c"),], [Html.element("rect", [], []),]),]),])`);
	assert.match(refused(`x = <linearGRADIENT />`), /write HTML tags in lower case/);
	assert.match(refused(`x = <dIv />`), /write HTML tags in lower case: <div>/);
	// D-198: whether an element is on the screen, and how far it has gone through it.
	assert.match(refused(`x = <div on:inview.value={seen!} />`), /write on:inview=\{\|shown\| …\}/);
	assert.match(refused(`x = <div on:passing.point={seen!} />`), /write on:passing=\{\|passing\| …\}/);
	assert.match(refused(`x = <Window on:passing={seen!} />`), /<Window> takes handlers only/);
	// D-055: where the pointer is, whether the page shows, what a drop carries and its files; what a
	// drag of an element carries and shows.
	assert.equal(component(`x = <div on:pointermove.point={moved!} on:drop.data={took!} on:drop.files={kept!} />`), `x = Html.element("div", [Html.on_point("pointermove", moved!), Html.on_data("drop", took!), Html.on_files("drop", kept!),], [])`);
	// D-227: how far the wheel turned over an element, and where.
	assert.equal(component(`x = <div on:wheel.turn={turned!} />`), `x = Html.element("div", [Html.on_turn("wheel", turned!),], [])`);
	assert.match(refused(`x = <div on:scroll.turn={turned!} />`), /\.turn goes with on:wheel/);
	assert.equal(component(`x = <input type="file" on:change.files={chose!} />`), `x = Html.void("input", [Html.attr_literal("type", "file"), Html.on_files("change", chose!),])`);
	assert.equal(component(`x = <Document on:visibilitychange.visible={shown!} on:paste.files={pasted!} />`), `x = Html.on_document([Html.on_visible("visibilitychange", shown!), Html.on_files("paste", pasted!),])`);
	assert.equal(component(`x = <li draggable="true" drag:data={[{ type: "text/plain", value: title }]} drag:image="ghost" />`), `x = Html.element("li", [Html.attr_literal("draggable", "true"), Html.drag_data([{ type: "text/plain", value: title }]), Html.drag_image("ghost"),], [])`);
	assert.equal(component(`x = <li drag:data={[{ type: "text/plain", value: card!().title }]} drag:image={"ghost-\${card!().id}"} />`), `x = Html.element("li", [Html.drag_data_of(|| [{ type: "text/plain", value: card!().title }]), Html.drag_image_of(|| "ghost-\${card!().id}"),], [])`);
	assert.match(refused(`x = <div on:click.visible={a!} />`), /.visible goes with on:visibilitychange/);
	assert.match(refused(`x = <div on:click.files={a!} />`), /.files goes with on:drop or on:paste, or a file input's on:change/);
	assert.match(refused(`x = <div on:change.data={a!} />`), /.data goes with on:drop or on:paste, which carry it/);
	assert.match(refused(`x = <li drag:ghost={a} />`), /write drag:data=\{\[\{ type, value \}, …\]\} \(what a drag of it carries\) or drag:image=\{id\}/);
	assert.match(refused(`x = <li drag:data="text" />`), /drag:data needs \{a list of \{ type, value \}\}/);
	assert.match(refused(`x = <li drag:data={[("text/plain", title)]} />`), /drag:data takes \{ type, value \} records now, as on:drop\.data gives them \(D-216\)/);
	assert.match(refused(`x = <div on:click.Enter={go!} />`), /a key's name goes with on:keydown or on:keyup/);
	assert.match(refused(`x = <div on:keydown.enter={go!} />`), /not .enter/, "key names are as the browser has them: Enter");
	assert.match(refused(`x = <a onclick="go()">x</a>`), /inline event handlers \(onclick\) aren't allowed: in a component, write on:click=\{…\}/);
});

test("enhanced:src (D-125): an <img>'s photo, its src and the server's mark, lazy unless it says", () => {
	assert.equal(roc(`x = <img enhanced:src="/images/harbour.jpg" alt="The harbour" />`), `x = Html.void("img", [Html.attr_literal("src", "/images/harbour.jpg"), Html.enhanced, Html.attr_literal("alt", "The harbour"), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])`);
	assert.equal(roc(`x = <img enhanced:src={post.cover} alt="" width="120" />`), `x = Html.void("img", [Html.attr("src", post.cover), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("width", "120"), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])`);
	assert.equal(roc(`x = <img enhanced:src={photo!()} alt="" />`), `x = Html.void("img", [Html.attr_of("src", || Html.attr_value(photo!())), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("loading", "lazy"), Html.attr_literal("decoding", "async"),])`);
	// The page's first photo loads at once, as written; one that says how it decodes is left so.
	assert.equal(roc(`x = <img enhanced:src="/a.jpg" alt="" fetchpriority="high" decoding="sync" />`), `x = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("fetchpriority", "high"), Html.attr_literal("decoding", "sync"),])`);
	assert.equal(roc(`x = <img enhanced:src="/a.jpg" alt="" loading="eager" />`), `x = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.enhanced, Html.attr_literal("alt", ""), Html.attr_literal("loading", "eager"), Html.attr_literal("decoding", "async"),])`);
	// A plain src is left as it is.
	assert.equal(roc(`x = <img src="/a.jpg" alt="" />`), `x = Html.void("img", [Html.attr_literal("src", "/a.jpg"), Html.attr_literal("alt", ""),])`);
	assert.match(failure(`x = <div enhanced:src="/a.jpg" />`).reason, /enhanced:src is an <img>'s: <div> has no photo/);
	assert.match(failure(`x = <img enhanced:srcset="/a.jpg" />`).reason, /enhanced:srcset: write enhanced:src=\{…\}/);
	assert.match(failure(`x = <img enhanced:src />`).reason, /enhanced:src needs a path of this site/);
	assert.match(failure(`x = <img enhanced:src="/a.jpg" src="/b.jpg" />`).reason, /<img> has enhanced:src and src: enhanced:src is its src/);
	assert.match(failure(`x = <img enhanced:src="/a.jpg" srcset="/b.jpg 2x" />`).reason, /<img> has enhanced:src and srcset: .*the server writes its srcset/);
});

test("server! is gone (D-023): refused at its line, saying what to write instead", () => {
	try {
		transpile("import pf.Server\n\necho! = server!(|_, m| m)\n", "Echo.rocx");
		assert.fail("expected server! to be refused");
	} catch (error) {
		assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
		assert.deepEqual(
			{ reason: error.reason, line: error.line, column: error.column },
			{ reason: "server!(…) is gone (D-023): define a GET endpoint (get! in a route's +server.roc) and read it with Api.get_…(params).read!()", line: 3, column: 9 },
		);
	}
	// Still the removed form beside a mention in a string or a comment, or another module's.
	for (const source of [
		"x! = server!(|_, m| m)\nsaid = \"server! = 1\" # server! = 2\n",
		"import Remote\n\nx! = server!(|_, m| m)\ny = Remote.server!\n",
	]) {
		assert.throws(() => transpile(source, "Echo.rocx"), (error) => error instanceof RocxError && /server!\(…\) is gone \(D-023\)/.test(error.reason), source);
	}
});

test("server! is an app's own where the module names it (D-023): defined, taken, imported, or another module's or value's", () => {
	for (const source of [
		"server! = |name| Ok(name)\n\nx = server!(\"acme\")\n",
		"server! : Str => Try(Str, [])\nserver! = |name| Ok(name)\n\nx = server!(\"acme\")\n",
		"start! = |server!| server!(\"acme\")\n",
		"import Remote exposing [server!]\n\nx = server!(\"acme\")\n",
		"import Remote\n\nx = Remote.server!(\"acme\")\n",
		"x = |client| client.server!(\"acme\")\n",
		"{ server! } = Remote.tools\nx = server!(\"acme\")\n",
	]) {
		assert.doesNotThrow(() => transpile(source, "Own.rocx"), source);
	}
});

test("components: a record spread on a component passes its fields on as they are (D-052): Solid's merge (the last of a name wins) and, with a pattern's ..rest, its omit", () => {
	const code = (lines, opts = {}) => transpileModule(lines.join("\n"), "Ui/Button.rocx", { module: "Ui/Button", ...opts }).code.split("\n");
	const annotated = code(["import Base", "Button := [].{", "\tview! : { kind : Str, label : Str, size : U64, on_press! : () => {} } => Html", "\tview! = |{ kind, ..rest }| <Base {...rest} size={3} class={kind} />", "}"]);
	assert.equal(annotated[3], "\tview! = |{ kind: kind!, ..rest }| Html.component(|| Base.view!({ label: rest.label, on_press!: rest.on_press!, size: || 3, class: || kind!(), }))", "the fields rocx knows, written out, getters as they are; an attribute after replaces one");
	const before = code(["import Base", "Button := [].{", "\tview! : { label : Str } => Html", "\tview! = |props| <Base label=\"x\" {...props} />", "}"]);
	assert.equal(before[3], "\tview! = |props| Html.component(|| Base.view!({ label: props.label, }))", "a spread after an attribute replaces it, as in JSX");
	const unknown = code(["import Base", "Button := [].{", "\tview : { kind : Str, label : Str } -> Html", "\tview = |{ kind, ..rest }| <Base {...rest} size={3} />", "}"]);
	assert.equal(unknown[3], "\tview = |{ kind, ..rest }| Html.component(|| Base.view!({ ..rest, size: || 3, }))", "a pure view's, whose fields rocx doesn't write out: Roc's record update");
	const alone = code(["import Base", "Button := [].{", "\tview : { kind : Str, label : Str } -> Html", "\tview = |{ kind, ..rest }| <Base {...rest} />", "}"]);
	assert.equal(alone[3], "\tview = |{ kind, ..rest }| Html.component(|| Base.view!(rest))", "alone, the record as it is");
	const read = code(["Button := [].{", "\tview! : { kind : Str, label : Str } => Html", "\tview! = |{ kind, ..rest }| <p>{rest.label} {kind}</p>", "}"]);
	assert.equal(read[2], `\tview! = |{ kind: kind!, ..rest }| Html.element("p", [], [Html.hole_of(|| Html.hole((rest.label)())), Html.text(" "), Html.hole_of(|| Html.hole(kind!())),])`, "a field of the rest read through its getter, as a whole record's is");
	assert.throws(() => code(["import Base", "Button := [].{", "\tview : { kind : Str, label : Str } -> Html", "\tview = |{ kind, ..rest }| <Base {...rest} {...kind} />", "}"]), /two records whose fields rocx doesn't know/);
	assert.throws(() => code(["import pf.Loading", "Button := [].{", "\tview! : { kind : Str, label : Str } => Html", "\tview! = |{ kind, ..rest }| <Loading {...rest} />", "}"]), /<Loading> takes its props as they are written/);
	assert.throws(() => code(["import Base", "x = <Base {...make(1)} />"]), /spread a record by its name/);
	assert.throws(() => code(["x = <div {...attrs} />"]), /unexpected "\{" in <div>/, "an element takes no spread");
});

test("rocx check: a report at a component given a record's fields gets a hint, what rocx wrote and what to do (D-052)", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-spread-"));
	try {
		// The compiler's report at the line (1-based) of the generated Button.roc, which quotes it.
		const report = (lines, line) => {
			const source = lines.join("\n");
			writeFileSync(join(dir, "Button.rocx"), source);
			const generated = transpileModule(source, "Button.rocx", { module: "Button" }).code;
			writeFileSync(join(dir, "Button.roc"), generated);
			const quoted = generated.split("\n")[line - 1].trim();
			return remap([`── ✗ type mismatch ──── ${join(dir, "Button.roc")}:${line}:30`, "", "This expression is used in an unexpected way.", "", quoted, "^^^^", "", "Hint: This record is missing the field: size", "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
		};
		const update = report(["import Base", "Button := [].{", "\tview : { kind : Str, label : Str } -> Html", "\tview = |{ kind, ..rest }| <Base {...rest} size={3} />", "}"], 4);
		const hint = update.findIndex((line) => line.startsWith("Hint: rocx passes {...record} on as Roc's record update"));
		assert.ok(hint > 0 && hint < update.indexOf("── 1 errors and 0 warnings ──"), update.join("\n"));
		assert.ok(update.some((line) => line.trim() === "view = |{ kind, ..rest }| <Base {...rest} size={3} />"), "the .rocx line quoted");
		const written = report(["import Base", "Button := [].{", "\tview! : { kind : Str, label : Str } => Html", "\tview! = |{ kind, ..rest }| <Base {...rest} />", "}"], 4);
		assert.ok(written.some((line) => line.startsWith("Hint: rocx passes {...record} on field by field")), written.join("\n"));
		const plain = report(["import Base", "Button := [].{", "\tview! : { kind : Str } => Html", "\tview! = |{ kind }| <Base size={3} />", "}"], 4);
		assert.ok(!plain.some((line) => line.startsWith("Hint: rocx passes")), "no spread, no hint");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check: a report that a signal's value doesn't compare gets a hint, create_signal_with! (D-145)", () => {
	const equality = (title, quoted, body) => remap([`── ✗ ${title} ──── Timer.roc:3:10`, "", body, "", quoted, "^^^^", "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: create_signal!'s setter compares"));
	const timer = equality("type does not support equality", "(timer!, set_timer!) = create_signal!(idle)", "A where clause requires equality here, but the type being used doesn't support equality.");
	assert.ok(hinted(timer) > 0 && hinted(timer) < timer.indexOf("── 1 errors and 0 warnings ──"), timer.join("\n"));
	const own = equality("missing method", "(typing!, set_typing!) = create_signal!(Typing.new(ttl))", "A where clause requires the is_eq method here, but the type being used doesn't have that method.");
	assert.ok(hinted(own) > 0, "a type of one's own without is_eq");
	assert.equal(hinted(equality("type does not support equality", "same = a == b", "A where clause requires equality here.")), -1, "no signal, no hint");
	assert.equal(hinted(equality("type mismatch", "(n!, set_n!) = create_signal!(0)", "This expression is used in an unexpected way.")), -1, "another report about a signal, no hint");
});

test("rocx check: a type mismatch between pairs and { name, value } records gets a hint (D-216)", () => {
	const report = (given, needed) =>
		remap(["── ✗ type mismatch ──── Page.roc:6:12", "", "The first argument being passed to this function has the wrong type.", "", 'x = search.set!([("a", "b")])', "               ^^^^^^^^^^^^", "", "This argument has the type:", "", `    ${given}`, "", "But search.set! needs the first argument to be:", "", `    ${needed}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: a list of names and values is a list of records now"));
	const pairs = report("List((c, d))", "List({ name: Str, value: Str })");
	assert.ok(hinted(pairs) > 0 && hinted(pairs) < pairs.indexOf("── 1 errors and 0 warnings ──"), pairs.join("\n"));
	assert.ok(hinted(report("List({ name: Str, value: Str })", "List((Str, Str))")) > 0, "records where an app's own helper takes pairs");
	assert.equal(hinted(report("List(Str)", "List({ name: Str, value: Str })")), -1, "no pair, no hint");
});

test("rocx check: a report that an aria-* attribute was given a Bool gets a hint, the state spelled out (D-180)", () => {
	const report = (needed) =>
		remap(["── ✗ type mismatch ──── Menu.roc:3:10", "", "The encode_bool method on Html.Hole has an incompatible type.", "", "x = 1", "^^^^", "", "The method encode_bool has the type:", "", "    Html.Hole, Bool -> Try(Html.Flagged, [])", "", "But I need it to have the type:", "", `    ${needed}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: an aria-* attribute"));
	const aria = report("Html.Hole, Bool -> Try(Html.Valued, [])");
	assert.ok(hinted(aria) > 0 && hinted(aria) < aria.indexOf("── 1 errors and 0 warnings ──"), aria.join("\n"));
	assert.equal(hinted(report("Html.Hole, Bool -> Try(Html.Other, [])")), -1, "another mismatch, no hint");
	const hole = (type) => remap(["── ✗ missing method ──── Done.roc:3:10", "", "A where clause requires the in_hole method here, but the type being used", "doesn't have that method.", "", "x = 1", "^^^^", "", "The value's type, which does not have a method named in_hole, is:", "", `    ${type}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const shown = (lines) => lines.findIndex((line) => line.startsWith("Hint: a hole shows text, a number or markup; a Bool"));
	assert.ok(shown(hole("Html.Flagged")) > 0, "a Bool in a hole");
	assert.equal(shown(hole("Html.Other")), -1, "another type, no hint");
});

test("components: holes and attributes are computations, handlers effects", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	assert.equal(reactive(`x = <p title="Hi" class:on={a.get!()}>Hi {name.get!()}</p>`), `x = Html.element("p", [Html.attr_literal("title", "Hi"), Html.class_of("on", || a.get!()),], [Html.text("Hi "), Html.hole_of(|| Html.hole(name.get!())),])`);
	assert.equal(reactive(`x = <ul>{...items.get!().map(|i| <li key={i}>{i}</li>)}</ul>`), `x = Html.element("ul", [], [Html.rows!(|| items.get!(), |i| i, |i!, _| Html.template_row!("T:0", [Html.part("li", Html.key(i!())), Html.slot(Html.hole_of(|| Html.hole(i!()))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),]))),])`, "its rows (D-071): `{i}` reads the row's item now");
	assert.equal(reactive(`x = <button on:click={|| n.set!(1)} disabled={busy.get!()}>Go</button>`), `x = Html.element("button", [Html.on("click", || n.set!(1)), Html.attr_of("disabled", || Html.attr_value(busy.get!())),], [Html.text("Go"),])`);
	assert.equal(reactive(`x = <input on:input.value={|v| draft.set!(v)} value={draft.get!()} />`), `x = Html.void("input", [Html.on_value("input", |v| draft.set!(v)), Html.attr_of("value", || Html.attr_value(draft.get!())),])`);
	// Frames, keys' names, custom properties and optional attributes.
	const more = reactive;
	assert.equal(more(`x = <p style:--a={b!()}></p>`), `x = Html.element("p", [Html.style_of("--a", || b!()),], [])`);
	assert.equal(more(`x = <p title??={t!()}></p>`), `x = Html.element("p", [Html.optional_of("title", || t!()),], [])`);
	assert.equal(more(`x = <p on:keydown.ArrowUp={up!}></p>`), `x = Html.element("p", [Html.on_named_key("keydown", "ArrowUp", up!),], [])`);
	assert.equal(more(`x = <p on:keydown.Space={go!}></p>`), `x = Html.element("p", [Html.on_named_key("keydown", " ", go!),], [])`);
	assert.equal(more(`x = <div on:viewport={seen!}></div>`), `x = Html.element("div", [Html.on_viewport(seen!),], [])`);
	assert.equal(more(`x = <div on:inview={seen!} on:passing={|p| went!(p)}></div>`), `x = Html.element("div", [Html.on_in_view(seen!), Html.on_passing(|p| went!(p)),], [])`);
	assert.equal(more(`x = <p style:color={b!()} style:-webkit-line-clamp={n}></p>`), `x = Html.element("p", [Html.style_of("color", || b!()), Html.style_var("-webkit-line-clamp", n),], [])`, "a property of the style, computed or not");
	assert.throws(() => more(`x = <p style:col0r={b}></p>`), /a style property's name is letters and dashes \(style:color=\{…\}\), or a custom property's/);
	// A component's children are its `view!`'s `children`: markup, or a function child as it is.
	const lines = (source) => reactive(source).split("\n").slice(1).join("\n");
	assert.equal(lines(`import pf.Loading\nx = <Loading fallback={<p>Wait</p>}><p>Some</p></Loading>`), `x = Loading.view!({ fallback: Html.element("p", [], [Html.text("Wait"),]), children: [Html.element("p", [], [Html.text("Some"),]),], })`);
	assert.equal(lines(`import pf.Repeat\nx = <Repeat count!={n!()}>{|index| <i>{index.to_str()}</i>}</Repeat>`), `x = Repeat.view!({ count!: || n!(), children: |index| Html.element("i", [], [Html.shown(index.to_str()),]), })`);
	assert.throws(() => reactive(`x = <ul>{|a| a}</ul>`), /a function child is a component's/);
	assert.throws(() => reactive(`import pf.Loading\nx = <Loading fallback={<p />}>{|a!, i| a}<li></li></Loading>`), /function child must be its only child/);
	// A prop named as an effect is an accessor, as Solid makes a prop a getter: an expression is
	// wrapped in one; an accessor's name or a lambda is passed as it is; other props are getters
	// (D-039). (A component's call is put off, to run where it is rendered: `Html.component`.)
	const second = (source) => reactive(source).split("\n")[1];
	assert.equal(second(`import Stats\nx = <Stats likes!={likes!} label="Likes" />`), `x = Html.component(|| Stats.view!({ likes!: likes!, label: || "Likes", }))`);
	assert.equal(second(`import Heading\nx = <Heading text!={user!().name} level={2} />`), `x = Html.component(|| Heading.view!({ text!: || user!().name, level: || 2, }))`);
	assert.equal(second(`import Field\nx = <Field value!={Store.title!} save!={|text| set_title!(text)} />`), `x = Html.component(|| Field.view!({ value!: Store.title!, save!: |text| set_title!(text), }))`);
});

test("components: a hole or attribute that calls nothing named with ! is static", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	// Text, markup and a list: no closure, nothing for the runtime to run again (no <!--x-->).
	assert.equal(reactive(`x = <p>Hi {name} {count!().to_str()}</p>`), `x = Html.element("p", [], [Html.text("Hi "), Html.shown(name), Html.text(" "), Html.hole_of(|| Html.hole(count!().to_str())),])`);
	assert.equal(reactive(`x = <div>{header}{...rows}</div>`), `x = Html.element("div", [], [Html.shown(header), Html.join(rows),])`);
	assert.equal(reactive(`x = <div>{if (big) <b>{n}</b> else <i>{m!()}</i>}</div>`), `x = Html.element("div", [], [Html.hole_of(|| Html.hole(if (big) Html.element("b", [], [Html.shown(n),]) else Html.element("i", [], [Html.hole_of(|| Html.hole(m!())),]))),])`, "a hole is computed if anything in it is");
	// Every kind of attribute.
	assert.equal(
		reactive(`x = <input value={v} title??={t} disabled={off} class:on={on} style:--w={w} class={c} />`),
		`x = Html.void("input", [Html.attr("value", v), Html.optional("title", t), Html.attr("disabled", off), Html.class_if("on", on), Html.style_var("--w", w), Html.attr("class", c),])`,
	);
	assert.equal(
		reactive(`x = <input value={v!()} title??={t!()} disabled={off!()} class:on={on!()} class={c!()} />`),
		`x = Html.void("input", [Html.attr_of("value", || Html.attr_value(v!())), Html.optional_of("title", || t!()), Html.attr_of("disabled", || Html.attr_value(off!())), Html.class_of("on", || on!()), Html.attr_of("class", || Html.attr_value(c!())),])`,
	);
	// An attribute that takes its state spelled out takes no Bool (D-180): its value goes through Html.token.
	assert.equal(
		reactive(`x = <button aria-pressed={p} aria-expanded={open!()} draggable={d} aria-label="Bold" />`),
		`x = Html.element("button", [Html.attr("aria-pressed", Html.token(p)), Html.attr_of("aria-expanded", || Html.attr_value(Html.token(open!()))), Html.attr("draggable", Html.token(d)), Html.attr_literal("aria-label", "Bold"),], [])`,
	);
	// A ! anywhere in it makes it a computation: in a string's interpolation, a lambda, a field.
	assert.equal(reactive('x = <p title={"${n!()} left"}>{"${n!()} left"}</p>'), 'x = Html.element("p", [Html.attr_of("title", || Html.attr_value("${n!()} left")),], [Html.hole_of(|| Html.hole("${n!()} left")),])');
	assert.equal(reactive(`x = <p>{xs.map(|x| f!(x))}</p>`), `x = Html.element("p", [], [Html.hole_of(|| Html.hole(xs.map(|x| f!(x)))),])`);
	assert.equal(reactive(`x = <p>{props.title!()}</p>`), `x = Html.element("p", [], [Html.hole_of(|| Html.hole(props.title!())),])`);
	// But not in a string, a character or a comment, and not `!=` or `!cond`.
	assert.equal(reactive('x = <p title={"Go!"}>{if (a != b) "yes!" else "no"}{if (!done) \'!\' else \'.\'}</p>'), 'x = Html.element("p", [Html.attr("title", "Go!"),], [Html.shown(if (a != b) "yes!" else "no"), Html.shown(if (!done) \'!\' else \'.\'),])');
	// A component in a hole is an effect; so is a provider. Handlers and keys are what they were.
	assert.equal(reactive(`import Card\nx = <div>{if (big) <Card /> else <></>}</div>`).split("\n")[1], `x = Html.element("div", [], [Html.hole_of(|| Html.hole(if (big) Html.component(|| Card.view!({})) else Html.join([]))),])`);
	assert.equal(reactive(`x = <button on:click={go} key={id}>Go</button>`), `x = Html.element("button", [Html.on("click", go), Html.key(id),], [Html.text("Go"),])`);
	// A prop named with ! is still an accessor; other props are getters (D-039).
	assert.equal(reactive(`import Heading\nx = <Heading text!={user.name} level={2} />`).split("\n")[1], `x = Html.component(|| Heading.view!({ text!: || user.name, level: || 2, }))`);
});

test("components: transition, transition:in, transition:out and transition:move are a Transition the element plays, computed if it reads anything", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	assert.equal(
		reactive(`x = <li transition={Transition.fade} transition:in={Transition.fly({ x: 0.0, y: 8.0 })} transition:out={Transition.fade.ms(100)}>Hi</li>`),
		`x = Html.element("li", [Html.transition(Both, Transition.fade), Html.transition(In, Transition.fly({ x: 0.0, y: 8.0 })), Html.transition(Out, Transition.fade.ms(100)),], [Html.text("Hi"),])`,
	);
	assert.equal(reactive(`x = <rect transition:out={Transition.grow(if (bar!().value < 0.0) Top else Bottom)} />`), `x = Html.element("rect", [Html.transition_of(Out, || Transition.grow(if (bar!().value < 0.0) Top else Bottom)),], [])`);
	// How it moves, with the key that makes it the same element in another list.
	assert.equal(reactive(`x = <li key={card.id} transition:move={Transition.glide}>Hi</li>`), `x = Html.element("li", [Html.key(card.id), Html.transition(Move, Transition.glide),], [Html.text("Hi"),])`);
	assert.equal(reactive(`x = <li key={card!().id} transition:move={Transition.glide}>Hi</li>`), `x = Html.element("li", [Html.key_of(|| card!().id), Html.transition(Move, Transition.glide),], [Html.text("Hi"),])`);
	assert.equal(reactive(`x = <li transition:move={if (fast!()) Transition.glide.ms(100) else Transition.glide}>Hi</li>`), `x = Html.element("li", [Html.transition_of(Move, || if (fast!()) Transition.glide.ms(100) else Transition.glide),], [Html.text("Hi"),])`);
	// A component's prop of that name is its own.
	assert.equal(reactive(`import Card\nx = <Card transition={t} />`).split("\n")[1], `x = Html.component(|| Card.view!({ transition: || t, }))`);
	assert.match(failure(`x = <li transition:fade={Transition.fade}></li>`).reason, /write transition=\{…\} \(both ways\), transition:in=\{…\}, transition:out=\{…\} or transition:move=\{…\}/);
	assert.throws(() => reactive(`x = <li transition="fade"></li>`), /transition needs \{a Transition\}: write transition=\{Transition\.fade\}/);
	assert.throws(() => reactive(`x = <li transition:out></li>`), /transition:out needs \{a Transition\}/);
	assert.throws(() => reactive(`x = <li transition??={on}></li>`), /transition needs \{a Transition\}/);
});

test("components: a doctype, and <script> and <style> in markup, are the platform's raw text", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	assert.equal(reactive(`view! = |{}| <><!doctype html><html><body>{n!()}</body></html></>`), `view! = |{}| Html.join([Html.doctype(), Html.element("html", [], [Html.element("body", [], [Html.hole_of(|| Html.hole(n!())),]),]),])`);
	assert.equal(reactive(`x = <div><style>p > a { color: red }</style><script>if (a < b) go()</script></div>`), `x = Html.element("div", [], [Html.element("style", [], [Html.source_text("p > a { color: red }"),]), Html.element("script", [], [Html.source_text("if (a < b) go()"),]),])`);
	assert.equal(reactive("x = <div><script>\n\tlet s = `${n}`\n</script></div>"), 'x = Html.element("div", [], [Html.element("script", [], [Html.source_text(Str.join_with(["", \n\t"\\tlet s = `\\${n}`", \n""], "\\n")),]),])', "its lines kept as lines; ${…} in it is text");
	// A component's first <style>, in its block, is still its stylesheet: lifted, never raw text.
	const source = "import pf.Html\n\nCard := [].{\n\tview! : {} => Html\n\tview! = |{}| <p class=\"a\">{n!()}<style>i {}</style></p>\n\n\t<style>.a { color: red }</style>\n}\n";
	const { code, styles } = transpileModule(source, "Card.rocx", { module: "Card" });
	const scope = scopeClass("Card.Card");
	assert.equal(code.split("\n")[4], `\tview! = |{}| Html.element("p", [Html.attr_literal("class", "a ${scope}"),], [Html.hole_of(|| Html.hole(n!())), Html.element("style", [], [Html.source_text("i {}"),]),])`);
	assert.equal(code.split("\n")[6], "", "the stylesheet's line, blank");
	assert.deepEqual(styles, [{ css: `.a.${scope} { color: red }`, line: 7, component: "Card" }]);
	// A computed class keeps the scope class, in the computation.
	const computed = transpileModule("import pf.Html\n\nCard := [].{\n\tview! : {} => Html\n\tview! = |{}| <p class={c!()}></p>\n\t<style>p {}</style>\n}\n", "Card.rocx", { module: "Card" }).code;
	assert.equal(computed.split("\n")[4], `\tview! = |{}| Html.element("p", [Html.attr_of("class", || Html.attr_value(Str.concat(c!(), " ${scope}"))),], [])`);
});

test("components: one runs where it is rendered; a context is named, and provided by its own tag", () => {
	const reactive = (source, options = {}) => transpileModule(source, "Picks.rocx", { module: "Picks", ...options }).code.replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	// A component's call is put off: it runs where it is rendered, so it sees the contexts above
	// that place, as in Solid. A platform's component (`import pf.Loading`) is markup, made now.
	assert.equal(reactive(`import pf.Loading\nimport Tally\nx = <Loading fallback={<p />}><Tally /></Loading>`).split("\n")[2], `x = Loading.view!({ fallback: Html.element("p", [], []), children: [Html.component(|| Tally.view!({})),], })`);
	// A context is named after its module and definition, with a default or none.
	const defined = reactive(`import pf.Context\n\tpicks_context = create_context()\n\ttheme = create_context("light")`).split("\n");
	assert.equal(defined[1], `\tpicks_context = Context.required("Picks.picks_context")`);
	assert.equal(defined[2], `\ttheme = Context.define("Picks.theme", "light")`);
	// Its provider is its own tag, as in Solid 2.0: here, or in a module that imports it.
	assert.equal(reactive(`import pf.Context\nimport Tally\n\tpicks_context = create_context()\nx = <PicksContext value={store!()}><Tally /></PicksContext>`).split("\n")[3], `x = Context.provide!(picks_context, store!(), [Html.component(|| Tally.view!({})),])`);
	assert.equal(reactive(`import pf.Context\nimport Picks\nx = <PicksContext value={s}><p>Hi</p></PicksContext>`, { contexts: { PicksContext: "Picks.picks_context" } }).split("\n")[2], `x = Context.provide!(Picks.picks_context, s, [Html.element("p", [], [Html.text("Hi"),]),])`);
	assert.throws(() => reactive(`import pf.Context\nx = <PicksContext value={s}><p>Hi</p></PicksContext>`, { contexts: { PicksContext: "Picks.picks_context" } }), /<PicksContext> isn't a component here/, "another module's, only if this one imports it");
	assert.throws(() => reactive(`import pf.Context\nx = foo(create_context())`), /create_context\(…\) defines a context: write it as a definition/);
	assert.throws(() => reactive(`\tpicks_context = create_context()`), /needs `import pf.Context`/);
	assert.throws(() => reactive(`import pf.Context\n\tpicks_context = create_context()\nx = <PicksContext><p /></PicksContext>`), /write <PicksContext value=\{…\}>/);
	assert.throws(() => reactive(`import pf.Context\n\tpicks_context = create_context()\nx = <PicksContext value={s} />`), /it needs children/);
});

test("components: a value prop is a getter (D-039), read where the component reads it; an accessor, a function and children are given as they are", () => {
	const reactive = (source) => transpileModule(source, "Page.rocx", { module: "Page" }).code.split("\n")[1];
	assert.equal(reactive(`import Shows\nx = <p>{<Shows label={word!()} />}</p>`), `x = Html.element("p", [], [Html.hole_of(|| Html.hole(Html.component(|| Shows.view!({ label: || word!(), })))),])`, "the hole reads nothing: Shows reads label");
	assert.equal(reactive(`import Shows\nx = <Shows label={word!()} size={2} />`), `x = Html.component(|| Shows.view!({ label: || word!(), size: || 2, }))`, "outside a hole, the same");
	assert.equal(reactive(`import Shows\nx = <Shows label!={word!()} save!={save!} pick={|it| pick!(it)} size="2" on>Hi</Shows>`), `x = Html.component(|| Shows.view!({ label!: || word!(), save!: save!, pick: || |it| pick!(it), size: || "2", on: || Bool.True, children: [Html.text("Hi"),], }))`, "an accessor and an effect as they are; a lambda, a string and a flag as getters; children as markup");
});

test("components: a component's value props are getters inside it (D-039): its type, its pattern, and each read where it is written", () => {
	const code = (source) => transpileModule(source, "Page.rocx", { module: "Page" }).code.replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	const shows = code(["Shows := [].{", "\tview! : { label : Str, n : U64 } => Html", "\tview! = |{ label, n }| {", "\t\tfirst = label", "\t\t<p title={label} on:click={|| say!(label)}>{label} {first} {n.to_str()}</p>", "\t}", "}"].join("\n")).split("\n");
	assert.equal(shows[1], "\tview! : { label : () => Str, n : () => U64 } => Html", "its type: getters");
	assert.equal(shows[2], "\tview! = |{ label: label!, n: n! }| {", "its pattern binds the getters");
	assert.equal(shows[3], "\t\tfirst = label!()", "a read in its body: once, as it runs");
	assert.equal(shows[4], `\t\tHtml.element("p", [Html.attr_of("title", || Html.attr_value(label!())), Html.on("click", || say!(label!())),], [Html.hole_of(|| Html.hole(label!())), Html.text(" "), Html.shown(first), Html.text(" "), Html.hole_of(|| Html.hole(n!().to_str())),])`, "a read in a hole or an attribute is a computation's; a handler's when it runs; what the body read is static");
	const props = code(["Card := [].{", "\tProps := { title : Str, max : U64 ?? 5, pick! : Str => {}, children : List(Html) }", "", "\tview! : Props => Html", "\tview! = |{ title, max, pick!, children }| <div class={title}>{max.to_str()}{...children}</div>", "}"].join("\n")).split("\n");
	assert.equal(props[1], "\tProps := { title : () => Str, max : (() => U64) ?? (|| 5), pick! : Str => {}, children : List(Html) }", "the block's Props: getters, a default as one");
	assert.equal(props[4], `\tview! = |{ title: title!, max: max!, pick!, children }| Html.element("div", [Html.attr_of("class", || Html.attr_value(title!())),], [Html.hole_of(|| Html.hole(max!().to_str())), Html.join(children),])`);
	const markup = code(["Gate := [].{", "\tProps := { open : Bool, fallback : Html ?? <></>, note : Html ?? <em>{\"none\"}</em>, n : U64 ?? 1 }", "", "\tview! : Props => Html", "\tview! = |{ open, fallback, note, n }| <p>{if (open) note else fallback}</p>", "}"].join("\n")).split("\n");
	assert.equal(markup[1], `\tProps := { open : () => Bool, fallback : (() => Html) ?? (|| Html.join([])), note : (() => Html) ?? (|| Html.element("em", [], [Html.shown("none"),])), n : (() => U64) ?? (|| 1) }`, "markup in a default, as anywhere");
	const whole = code(["Chart := [].{", "\tview! : { label : Str, data! : () => List(U64) } => Html", "\tview! = |props| {", "\t\tdata! = props.data!", "\t\t<p>{props.label}</p>", "\t}", "}"].join("\n")).split("\n");
	assert.equal(whole[3], "\t\tdata! = props.data!", "an accessor field as it is");
	assert.equal(whole[4], `\t\tHtml.element("p", [], [Html.hole_of(|| Html.hole((props.label)())),])`, "a value field through its getter (in parentheses: `props.label()` would call a method)");
});

test("components: a prop read in a lambda that may be pure is read where that lambda is made (D-039)", () => {
	const line = (body) => transpileModule(["Day := [].{", "\tview! : { day : { id : U64 }, me : Str } => Html", "\tview! = |{ day, me }| {", `\t\t${body}`, "\t}", "}"].join("\n"), "Page.rocx", { module: "Page" }).code.split("\n")[3];
	assert.equal(line("here! = || plans!().keep_if(|plan| plan.day == day.id)"), "\t\there! = || plans!().keep_if((|day| |plan| plan.day == day.id)(day!()))", "given to keep_if: read when the lambda is made, in here!");
	assert.equal(line("<p>{xs.map(|x| x.concat(me).concat(day)).join(\",\")}</p>"), `\t\tHtml.element("p", [], [Html.hole_of(|| Html.hole(xs.map((|me, day| |x| x.concat(me).concat(day))(me!(), day!())).join(","))),])`, "in a hole, the hole reads them: it is a computation");
	assert.equal(line("fmt = |x| \"${x} ${me}\""), "\t\tfmt = (|me| |x| \"${x} ${me}\")(me!())", "a pure helper in the body: read once, as it is made");
	assert.equal(line("fmt! = |x| \"${x} ${me}\""), "\t\tfmt! = |x| \"${x} ${me!()}\"", "one named as an effect reads it when called");
	assert.equal(line("create_effect!(|| day.id, |id| log!(id, me))"), "\t\tcreate_effect!(|| day!().id, |id| log!(id, me!()))", "an effect's halves");
	assert.equal(line("rows = xs.map(|x| <li on:click={|| pick!(xs.keep_if(|y| y == me))}>{me}</li>)"), `\t\trows = xs.map(|x| Html.element("li", [Html.on("click", || pick!(xs.keep_if((|me_2| |y| y == me_2)(me!())))),], [Html.hole_of(|| Html.hole(me!())),]))`, "markup in a pure lambda reads for itself; a handler there too (a root inside another's run names its own)");
	assert.equal(line("rows = xs.map(|x| (x, me, <b on:click={|| f!(xs.keep_if(|y| y == me))} />))"), `\t\trows = xs.map((|me| |x| (x, me, Html.element("b", [Html.on("click", || f!(xs.keep_if((|me_2| |y| y == me_2)(me!())))),], [])))(me!()))`, "a root inside another's run: its own names, read where it is made");
	assert.equal(line("x = { id: day.id, me }"), "\t\tx = { id: day!().id, me: me!() }", "a record's label is no read; a punned field is");
	assert.equal(line("x = card.me"), "\t\tx = card.me", "a field of something else");
	assert.equal(line("x = xs.map(|y| if y == me { 1 } else { 2 })"), "\t\tx = xs.map((|me| |y| if y == me { 1 } else { 2 })(me!()))", "a body that is an if: its own else doesn't end it");
	assert.equal(line("x = xs.map(|y| if y == me { 1 } else if y == day { 2 } else { 3 })"), "\t\tx = xs.map((|me, day| |y| if y == me { 1 } else if y == day { 2 } else { 3 })(me!(), day!()))", "nor an else if's");
	assert.equal(line("x = if (me == 1) |y| y + day else |y| y"), "\t\tx = if (me!() == 1) (|day| |y| y + day )(day!())else |y| y", "a lambda that is an if's branch still ends at its else");
});

test("components: a dev build says where a component's body calls an accessor, for the browser's warning of a read made once (D-052)", () => {
	const lines = (body, dev = true) => transpileModule(["Chart := [].{", "\tview! : { goal : U64, label : Str } => Html", "\tview! = |{ goal, label }| {", ...body.map((line) => `\t\t${line}`), "\t}", "}"].join("\n"), "Ui/Chart.rocx", { module: "Ui/Chart", dev }).code.split("\n").slice(3, 3 + body.length);
	const body = ["(drawn!, set_drawn!) = create_signal!(goal)", "first = drawn!()", "x = { id: label, goal }", "fmt = |x| \"${x} ${label}\"", "kept = untrack!(|| goal)", "n = store.count!()", "<p on:click={|| set_drawn!(goal)}>{label} {drawn!().to_str()}</p>"];
	const [signal, first, record, fmt, kept, field, markup] = lines(body);
	assert.equal(signal, `\t\t(drawn!, set_drawn!) = create_signal!(Html.read_at!("Ui/Chart.rocx:4:41", goal!))`, "a prop read in the body: its getter, said where");
	assert.equal(first, `\t\tfirst = Html.read_at!("Ui/Chart.rocx:5:11", drawn!)`, "an accessor called with nothing");
	assert.equal(record, `\t\tx = { id: Html.read_at!("Ui/Chart.rocx:6:13", label!), goal: Html.read_at!("Ui/Chart.rocx:6:20", goal!) }`, "in a record, punned too");
	assert.equal(fmt, `\t\tfmt = (|label| |x| "\${x} \${label}")(Html.read_at!("Ui/Chart.rocx:7:9", label!))`, "a pure helper's read, made in the body: where the helper is");
	assert.equal(kept, "\t\tkept = untrack!(|| goal!())", "inside untrack!'s lambda: not the body's");
	assert.equal(field, "\t\tn = store.count!()", "a field's accessor, as written");
	assert.equal(markup, `\t\tHtml.element("p", [Html.on("click", || set_drawn!(goal!())),], [Html.hole_of(|| Html.hole(label!())), Html.text(" "), Html.hole_of(|| Html.hole(drawn!().to_str())),])`, "markup's holes and handlers: not the body's");
	assert.deepEqual(lines(body, false).slice(0, 2), ["\t\t(drawn!, set_drawn!) = create_signal!(goal!())", "\t\tfirst = drawn!()"], "any other build: as before");
	const outside = transpileModule("x! = || count!()\ny = count!()", "Page.rocx", { module: "Page", dev: true }).code.split("\n");
	assert.deepEqual(outside.slice(0, 2), ["x! = || count!()", "y = count!()"], "outside a component: as written");
});

test("components: a prop's name can't be bound again in its view (D-039)", () => {
	const fails = (body) => assert.throws(() => transpileModule(["Day := [].{", "\tview! : { day : U64 } => Html", "\tview! = |{ day }| {", `\t\t${body}`, "\t\tday", "\t}", "}"].join("\n"), "Page.rocx", { module: "Page" }), /day is a prop of this component/);
	fails("day = 1");
	fails("xs.map(|day| day)");
	fails("for day in days {}");
});

test("components: a function of the file's is called in a hole, not written as a tag (D-169); its props are values, as written", () => {
	const code = (source) => transpileModule(source, "Page.rocx", { module: "Page" }).code.split("\n");
	const called = code("stats! = |{ n }| <p>{n}</p>\nx = <p>{stats!({ n: count!() })}</p>");
	assert.equal(called[0], `stats! = |{ n }| Html.element("p", [], [Html.shown(n),])`, "kept as written");
	assert.equal(called[1], `x = Html.element("p", [], [Html.hole_of(|| Html.hole(stats!({ n: count!() }))),])`, "a hole that reads what changes, made anew when it does");
	const pure = code("card = |{ title }| <h2>{title}</h2>\nx = <p>{card({ title: \"T\" })}</p>");
	assert.equal(pure[1], `x = Html.element("p", [], [Html.shown(card({ title: "T" })),])`);
	assert.throws(() => code("stats! = |{ n }| <p>{n}</p>\nx = <Stats n={count!()} />"), /<Stats> isn't a component here: .*a function is called in a hole: \{stats\(\{ … \}\)\} \(D-169\)/);
	// A view_with! (D-053's) is view! now: a function child is the children it is given.
	assert.throws(() => code("Rows := [].{\n\tview_with! = |{ children }| children(0)\n}"), /Page\.rocx:2:2: view_with! is view! now: a function child is the children view! is given \(D-169\)/);
});

test("components: a view without a type is refused at its line, saying what to write (D-217)", () => {
	assert.deepEqual(failure("T := [].{\n\ttitle = \"x\"\n\tview = |{ title }| <h1>{title}</h1>\n}"), {
		reason: "T's view has no type: write its props above it, as in `view : { title : Str } -> Html` (`{}` when it takes none, D-217)",
		line: 3,
		column: 2,
	});
	assert.match(failure("T := [].{\n\tview! = |{}| <p />\n}").reason, /^T's view! has no type: .*`view! : \{ title : Str \} => Html`/, "a view!'s says =>");
	const typed = "Varied := [].{\n\tview! : {} => Html\n\tview! = |_|\n\t\t<p>Plain</p>\n\n\t<variant name=\"Loud\">\n\t\tview! = |_|\n\t\t\t<h2>Loud</h2>\n\t</variant>\n}\n";
	assert.doesNotThrow(() => transpileModule(typed, "Varied.rocx", { module: "Varied", dev: true }), "a variant's view! has its component's type (D-209)");
	assert.doesNotThrow(() => transpile("import pf.Html\n\nview! = |{ params }| <p>{params.lang}</p>\n", "+page.rocx"), "a route's view!, in no type's block, has the route's props");
});

test("components: a pure one (`view`, no `!`) is called where it is written, as a function; it makes the hole it is in no computation", () => {
	const reactive = (source, options = {}) => transpileModule(source, "Page.rocx", { module: "Page", ...options }).code.replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	const views = { Heading: "view", Counter: "view!" };
	assert.equal(reactive(`import Ui/Heading\nx = <Heading id="a">Hi</Heading>`, { views }).split("\n")[1], `x = Heading.view({ id: "a", children: [Html.text("Hi"),], })`, "rocx build says Heading's view is pure");
	assert.equal(reactive(`import Counter\nx = <Counter start={1} />`, { views }).split("\n")[1], `x = Html.component(|| Counter.view!({ start: || 1, }))`, "a view! is put off, given getters");
	assert.equal(reactive(`import Ui/Heading\nx = <Heading id={id!()}>Hi</Heading>`, { views }).split("\n")[1], `x = Html.html_of(|| Heading.view({ id: id!(), children: [Html.text("Hi"),], }))`, "given a value read from what changes, its call is a hole of its own (D-039)");
	assert.equal(reactive(`import Badge\nx = <Badge />`).split("\n")[1], `x = Html.component(|| Badge.view!({}))`, "not known to be pure: view!");
	assert.equal(reactive(`import Ui/Heading\nx = <ul>{...items.map(|item| <li><Heading id={item}>{item}</Heading></li>)}</ul>`, { views }).split("\n")[1], `x = Html.element("ul", [], [Html.join(items.map(|item| Html.element("li", [], [Heading.view({ id: item, children: [Html.shown(item),], }),]))),])`, "static: nothing in the hole is an effect");
	assert.equal(reactive(`Card := [].{\n\tview : { title : Str } -> Html\n\tview = |{ title }| <h2>{title}</h2>\n}\nx = <Card title="T" />`).split("\n")[4], `x = Card.view({ title: "T", })`, "this file's own");
	assert.equal(reactive(`import pf.Loading\nx = <Loading fallback={<p />}><p /></Loading>`, { views: { Loading: "view" } }).split("\n")[1], `x = Loading.view!({ fallback: Html.element("p", [], []), children: [Html.element("p", [], []),], })`, "a platform's is the platform's");
	assert.deepEqual(viewsDefined("Heading := [].{\n\tview : { id : Str } -> Html\n\tview = |_| x\n}\n\nCounter := [].{\n\tview! = |_| x\n\tview_with = 1\n}\n\nOther := [].{\n\tx = 1\n}\n"), { Heading: "view", Counter: "view!" });
	// A type nested above the view: the view is the outer block's.
	assert.deepEqual(viewsDefined("Icon := [].{\n\tName := [Check, Cross].{\n\t\tis_eq : Name, Name -> Bool\n\t\tis_eq = |a, b| a == b\n\t}\n\n\tview! : { name : Name } => Html\n\tview! = |_| x\n}\n"), { Icon: "view!" });
	assert.deepEqual(viewsDefined("Card := [].{\n\tPart := [Head].{\n\t\tview = |_| y\n\t}\n\n\tview = |_| x\n}\n"), { Card: "view", Part: "view" }, "each its own");
});

test("a hole's if with no else (D-070): nothing shows otherwise, an empty fragment rocx adds; each branch a hole, so text or markup; static when the condition reads nothing that changes; lines stay lines", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	assert.equal(reactive(`x = <div>{if open!() { <p>Open</p> }}</div>`), `x = Html.element("div", [], [Html.branched(|| Ok(if (open!() ) "0" else "1"), || if (open!() ) Html.shown({ Html.element("p", [], [Html.text("Open"),]) }) else Html.empty()),])`);
	assert.equal(reactive(`x = <div>{if (ready) <i />}</div>`), `x = Html.element("div", [], [(if (ready) Html.shown( Html.element("i", [], [])) else Html.empty()),])`, "static");
	assert.equal(reactive(`x = <p>{if busy!() { "Saving…" }}</p>`), `x = Html.element("p", [], [Html.branched(|| Ok(if (busy!() ) "0" else "1"), || if (busy!() ) Html.shown({ "Saving…" }) else Html.empty()),])`, "text");
	assert.equal(reactive(`x = <div>{if (a!()) <i /> else if (b!()) <u />}</div>`), `x = Html.element("div", [], [Html.branched(|| Ok(if (a!()) "0" else if (b!()) "1" else "2"), || if (a!()) Html.shown( Html.element("i", [], []) ) else if (b!()) Html.shown( Html.element("u", [], [])) else Html.empty()),])`, "else if, and no else");
	const lines = "x = <div>{if open!() {\n\t<p>Open</p>\n}}</div>";
	assert.equal(reactive(lines).split("\n").length, 3);
});

test("<Show>, <Switch> and <Match> are gone (D-070): writing one says what to write instead; a component of the app's own by that name is the app's", () => {
	for (const tag of ["Show", "Switch", "Match"]) {
		assert.throws(() => transpile(`x = <div><${tag} when!={a!()}><p>hi</p></${tag}></div>`, "T.rocx"), (error) => error instanceof RocxError && error.message.includes(`<${tag}> is gone (D-070): write a hole's if or match`), tag);
	}
	assert.match(transpile(`import Show\nx = <Show when={a} />`, "T.rocx"), /Show\.view!\(/, "an imported module\'s");
	assert.throws(() => transpile(`import pf.Show\nx = <div><Show when!={a!()}><p>hi</p></Show></div>`, "T.rocx"), (error) => error instanceof RocxError && error.message.includes("<Show> is gone (D-070)"), "the platform's, imported before D-070");
});

test("a hole's if and match (D-070): one that reads what changes is the part its branch makes, each branch a hole of its own; a match arm's names are getters; text in every branch, or a condition that reads nothing that changes, is a hole as before; lines stay lines", () => {
	const reactive = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	assert.equal(reactive(`x = <div>{if (count!() > 3) <b>big</b> else <></>}</div>`), `x = Html.element("div", [], [Html.branched(|| Ok(if (count!() > 3) "0" else "1"), || if (count!() > 3) Html.shown( Html.element("b", [], [Html.text("big"),]) ) else Html.shown( Html.join([]))),])`, "the case names the branch; the part made again only when it changes");
	assert.equal(reactive(`x = <div>{if open!() and big { <i /> } else if loading!() { <u /> } else { <></> }}</div>`), `x = Html.element("div", [], [Html.branched(|| Ok(if (open!() and big ) "0" else if (loading!() ) "1" else "2"), || if (open!() and big ) Html.shown({ Html.element("i", [], []) } ) else if (loading!() ) Html.shown({ Html.element("u", [], []) } ) else Html.shown( { Html.join([]) })),])`, "else if, and blocks");
	assert.equal(reactive(`x = <p>{if (n!() > 1) "items" else "item"}</p>`), `x = Html.element("p", [], [Html.hole_of(|| Html.hole(if (n!() > 1) "items" else "item")),])`, "text in every branch: a text hole, patched");
	assert.equal(reactive(`x = <div>{if (ready) <i /> else <u />}</div>`), `x = Html.element("div", [], [Html.shown(if (ready) Html.element("i", [], []) else Html.element("u", [], [])),])`, "a condition that reads nothing that changes: static");
	const arms = reactive(`x = <div>{match tab!() { Home => <p>home</p>, Other(name) => <p>{name}</p> }}</div>`);
	assert.ok(arms.startsWith(`x = Html.element("div", [], [Html.branched(|| Ok(match  tab!()  { Home => "0", Other(_) => "1" }), || match  tab!()  {Home => Html.shown( Html.element("p", [], [Html.text("home"),])), Other(_) => (|name!| `), arms);
	assert.ok(arms.includes(`Html.hole_of(|| Html.hole(name!()))`), "the arm's name, read through its getter where the arm reads it");
	assert.ok(arms.includes(`(|| match  tab!()  { Other(name) => name, _ => Html.unmatched!("name is read after its match arm stopped matching") })`), "the getter: the arm's pattern again, binding that name alone");
	const guarded = reactive(`x = <div>{match pair!() { (a, _) if a > 1 => <p>{a}</p>, _ => <></> }}</div>`);
	assert.ok(guarded.includes(`Ok(match  pair!()  { (a, _) if  a > 1  => "0", _ => "1" })`), "a guard is the case's too, with the names it reads");
	assert.ok(guarded.includes(`_ => Html.shown( Html.join([]) ) }`), "a catch-all arm");
	const lines = `x = <div>{match user!() {\n\tOk({ name, age: years }) if years > 17 =>\n\t\t<p>{name}</p>\n\tErr(_) => <></>\n}}</div>`;
	assert.equal(reactive(lines).split("\n").length, lines.split("\n").length, "as many lines");
	assert.match(reactive(lines).split("\n")[2], /Html\.element\("p"/, "the arm's markup on its line");
	assert.match(reactive(lines).split("\n")[1], /^\tOk\(\{ name: _, age: years \}\) if {2}years > 17 {2}=> /, "the arm's pattern on its line, indented as written, binding only what its guard reads");
	// Comments before an arm (the first, and one after another) are passed over: the match is still
	// its arms, kept while their case holds, not a plain hole made anew for each value.
	const noted = `x = <div>{match found!() {\n\t# The post, kept while it is there.\n\tFound(data) => <p>{data}</p>\n\t## None.\n\t# Gone.\n\tMissing => <></>\n}}</div>`;
	assert.ok(reactive(noted).includes(`Html.branched(|| Ok(match  found!()  { Found(_) => "0", Missing => "1" })`), reactive(noted));
	assert.equal(reactive(noted).split("\n").length, noted.split("\n").length, "as many lines, the comments' kept as lines");
	assert.match(reactive(noted).split("\n")[2], /^\tFound\(_\) => /, "the arm on its line");
	assert.ok(!reactive(noted).includes("#"), "the comments after an arm aren't taken into its code, where they hid what closes it");
	assert.match(reactive(noted).split("\n")[2], /\)\)\)\(\|\| match {2}found!\(\) {2}\{ Found\(data\) => data, _ => /, "the arm's code closed on its own line, then its getter");
	// An or-pattern binds its names in each alternative: each is one getter, read by the arm.
	const either = reactive(`x = <div>{match said!() {\n\tOk(A(why)) | Ok(B(why)) => <p>{why}</p>\n\tErr(_) => <></>\n}}</div>`);
	assert.ok(either.includes(`Ok(A(_)) | Ok(B(_)) => (|why!| `), either);
	assert.ok(either.includes(`(|| match  said!()  { Ok(A(why)) | Ok(B(why)) => why, _ => Html.unmatched!("why is read after its match arm stopped matching") })\n`), "one getter, with the whole pattern");
});

test("a hole's .map (D-071): a list that changes is its rows, by the root's key, its names getters; by position with .map_with_index and key={i}; a list that doesn't change is made once, as before", () => {
	const line = (source) => transpile(source, "T.rocx").split("\n")[0];
	assert.equal(line(`x = <ul>{...posts!().map(|post| <li key={post.id}>{post.title}</li>)}</ul>`), `x = Html.element("ul", [], [Html.rows!(|| posts!(), |post| post.id, |post!, _| Html.template_row!("T:0", [Html.part("li", Html.key(post!().id)), Html.slot(Html.hole_of(|| Html.hole(post!().title))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),]))),])`);
	assert.equal(line(`x = <ul>{...names!().map_with_index(|name, i| <li key={i}>{i.to_str()} {name}</li>)}</ul>`), `x = Html.element("ul", [], [Html.rows_at!(|| names!(), |name!, i| Html.template_row!("T:0", [Html.part("li", Html.key(i)), Html.slot(Html.shown(i.to_str())), Html.slot(Html.hole_of(|| Html.hole(name!()))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1), Html.text(" "), Html.kept_at(rocx_row_parts, 2),]))),])`);
	// A row that is an if (or a match) is one shape or another: no template, which is one skeleton for every row.
	assert.equal(line(`x = <tr>{...cells!().map_with_index(|cell, i| if i == 0 { <th key={i}>{cell}</th> } else { <td key={i}><a href="/">{cell}</a></td> })}</tr>`), `x = Html.element("tr", [], [Html.rows_at!(|| cells!(), |cell!, i|  if i == 0 { Html.element("th", [Html.key(i),], [Html.hole_of(|| Html.hole(cell!())),]) } else { Html.element("td", [Html.key(i),], [Html.element("a", [Html.attr_literal("href", "/"),], [Html.hole_of(|| Html.hole(cell!())),]),]) }),])`);
	// A component's key is the row's, never a prop.
	assert.match(transpile(`import Row\nx = <ul>{...xs!().map(|x| <Row key={x.id} label={x.name} />)}</ul>`, "T.rocx").split("\n")[1], /Html\.rows!\(\|\| xs!\(\), \|x\| x\.id, \|x!, _\| .*Row\.view!\(\{ label: \|\| x!\(\)\.name, \}/);
	assert.equal(line(`x = <ul>{...names.map(|name| <li>{name}</li>)}</ul>`), `x = Html.element("ul", [], [Html.join(names.map(|name| Html.element("li", [], [Html.shown(name),]))),])`);
	// Roc's values have no identity: a row says its key.
	assert.throws(() => line(`x = <ul>{...xs!().map(|a| <li>{a}</li>)}</ul>`), /T\.rocx:1:27: a list that changes is a row per key, kept as the list changes/);
	assert.throws(() => line(`x = <ul>{...xs!().map_with_index(|a, i| <li key={a.id + i}>{a}</li>)}</ul>`), /a key made from the index is a row per position: write key=\{i\} alone/);
	assert.throws(() => line(`import pf.For\nx = <For each!={xs!()} keyed={|a| a}>{|a!, _| <li />}</For>`), /<For> is gone \(D-071\)/);
});

test("a row's parts are written apart from its markup (D-201): each on the line it is written on, the markup they go in on the row's last; a row that can't be is written whole", () => {
	const roc = (source) => transpile(source, "T.rocx").replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
	const source = [
		`x = <ul>{...xs!().map(|x|`,
		`\t<li key={x.id} class="row"`,
		`\t\ttitle={x.title}>`,
		`\t\t<b>{x.name}</b> and`,
		`\t\t<input type="checkbox" checked={x.done} on:change={|| toggle!(x.id)} />`,
		`\t\t{if x.done { <i>done</i> } else { <i>open</i> }}`,
		`\t</li>)}</ul>`,
	];
	const lines = roc(source.join("\n")).split("\n");
	assert.equal(lines.length, source.length, "as many lines as the row is written on");
	assert.match(lines[0], /Html\.template_row!\("T:0", \[$/);
	// An attribute not written in the file is a part, with its element's tag; one written in it isn't.
	// A line of the parts is indented as its line of the row is: one in the first column would read as a
	// definition of the module's.
	assert.equal(lines[1], `\tHtml.part("li", Html.key(x!().id)), `);
	assert.match(lines[6], /^\t\], \|rocx_row_parts\| /);
	assert.equal(lines[2].trim(), `Html.part("li", Html.attr_of("title", || Html.attr_value(x!().title))),`);
	// A child that isn't an element or text written in the file is a part too.
	assert.equal(lines[3].trim(), `Html.slot(Html.hole_of(|| Html.hole(x!().name))),`);
	assert.equal(lines[4].trim(), `Html.part("input", Html.attr_of("checked", || Html.attr_value(x!().done))), Html.part("input", Html.on("change", || toggle!(x!().id))),`);
	assert.match(lines[5], /^\t\tHtml\.slot\(Html\.branched\(/);
	// The markup, on one line, each part read where it was; what the file writes stays in it.
	assert.equal(
		lines[6].replaceAll("\t", ""),
		`], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "row"),Html.part_at(rocx_row_parts, 1),], [Html.element("b", [], [Html.kept_at(rocx_row_parts, 2),]), Html.text(" and "),Html.void("input", [Html.attr_literal("type", "checkbox"), Html.part_at(rocx_row_parts, 3), Html.part_at(rocx_row_parts, 4),]), Html.text(" "),Html.kept_at(rocx_row_parts, 5),]))),])`,
	);
	assert.doesNotMatch(lines.join("\n"), /[\u0001-\u0004]/, "no mark is left in what is written");
	// A component put off, rows of its own and a hole are known not to be elements (`kept_at`); a pure
	// component's call may be one, and is one part whatever it is (`slot_at`).
	const mixed = roc(`import Row\nimport Heading\nx = <ul>{...xs!().map(|x| <li key={x.id}><Row label={x.name} /><Heading text="a" />{...x.kids!().map(|k| <b key={k}>{k}</b>)}</li>)}</ul>`, "T.rocx");
	assert.match(mixed, /Html\.slot\(Html\.component\(\|\| Row\.view!/);
	assert.match(mixed, /Html\.slot\(Html\.rows!\(\|\| x!\(\)\.kids!\(\), \|k\| k, \|k!, _\| Html\.template_row!\("T:1", /, "a row's rows are a part of it, with parts of their own");
	// Written whole (`Html.template`): a row whose root is a component, one that holds a <style> or a
	// <script>, and one with an <input> whose value the runtime may leave out (a password's: its type
	// a password, or not written in the file).
	const whole = (row) => roc(`import Row\nx = <ul>{...xs!().map(|x| ${row})}</ul>`).split("\n")[1];
	assert.match(whole(`<Row key={x.id} label={x.name} />`), /Html\.template\("T:0",  Html\.component\(/);
	assert.match(whole(`<li key={x.id}><style>{"b{}"}</style></li>`), /Html\.template\("T:0",  Html\.element\("li", \[Html\.key\(x!\(\)\.id\),\]/);
	assert.match(whole(`<li key={x.id}><input type="password" value={x.secret} /></li>`), /Html\.template\("T:0",  Html\.element\("li"/);
	assert.match(whole(`<li key={x.id}><input type={x.kind} value={x.v} /></li>`), /Html\.template\("T:0",  Html\.element\("li"/);
	assert.match(whole(`<li key={x.id}><input type="text" value={x.v} /></li>`), /Html\.template_row!\("T:0", \[Html\.part\("li", Html\.key\(x!\(\)\.id\)\), Html\.part\("input", Html\.attr_of\("value"/);
	assert.match(whole(`<li key={x.id}><input on:input.value={|v| set!(v)} /></li>`), /Html\.template_row!\(/, "an input with no value is no risk");
});

test("<NoHydration>: what is inside renders on the server only; the browser's copy has none of it, nor an import only it used", () => {
	const source = [
		"import pf.Html",
		"import Ui/Code",
		"import Ui/Counter",
		"",
		"Page := [].{",
		"\tview! : {} => Html",
		"\tview! = |{}|",
		"\t\t<main>",
		"\t\t\t<NoHydration>",
		"\t\t\t\t<p>Prose, <Code code=\"x\" />, {count!().to_str()}</p>",
		"\t\t\t\t<Counter />",
		"\t\t\t\t<ul>",
		"\t\t\t\t\t<li>A child over lines</li>",
		"\t\t\t\t</ul>",
		"\t\t\t</NoHydration>",
		"\t\t\t<Counter />",
		"\t\t</main>",
		"}",
	].join("\n");
	const views = { Code: "view", Counter: "view!" };
	const server = transpileModule(source, "Page.rocx", { module: "Page", views });
	const browser = transpileModule(source, "Page.rocx", { module: "Page", views, client: true });
	assert.equal(server.regions, 1);
	const lines = server.code.split("\n");
	assert.deepEqual(lines.slice(8, 15), [
		"\t\t\tHtml.no_hydration([",
		'\t\t\t\tHtml.element("p", [], [Html.text("Prose, "), Code.view({ code: "x", }), Html.text(", "), Html.hole_of(|| Html.hole(count!().to_str())),]), Html.text(" "),',
		"\t\t\t\tHtml.component(|| Counter.view!({})), Html.text(\" \"),",
		'\t\t\t\tHtml.element("ul", [], [',
		'\t\t\t\t\tHtml.element("li", [], [Html.text("A child over lines"),]),',
		"\t\t\t\t]),",
		"\t\t\t]), Html.text(\" \"),",
	], "on the server, what is inside as it is anywhere else, in Html.no_hydration");
	const kept = browser.code.split("\n");
	assert.equal(kept.length, lines.length, "lines stay lines");
	assert.deepEqual(kept.slice(8, 15), ["\t\t\tHtml.no_hydration([", "\t\t\t\t", "\t\t\t\t", "\t\t\t\t", "\t\t\t\t\t", "\t\t\t\t", '\t\t\t]), Html.text(" "),'], "the browser's copy: a placeholder, its children gone, every line kept");
	assert.equal(kept[1], "", "an import only the children used goes, its line left empty");
	assert.equal(kept[2], "import Ui/Counter", "one the rest uses stays");
	assert.equal(kept[15], lines[15], "the rest is as on the server");
	assert.doesNotMatch(browser.code, /Prose|Code\.view/);
	// A file without one: the browser's copy is the server's.
	const plain = "import pf.Html\n\nview! = |{}| <p>Hi</p>\n";
	assert.equal(transpileModule(plain, "P.rocx", { reactive: true, client: true }).code, transpileModule(plain, "P.rocx").code);
	assert.equal(transpileModule(plain, "P.rocx").regions, 0);
});

test("<NoHydration>: a name only what is inside used is rewritten in the browser's copy where it is bound, so the compiler doesn't warn (D-044)", () => {
	const browserOf = (source) => transpileModule(source, "P.rocx", { module: "P", client: true }).code;
	// A field of the view's record pattern: `params: _` (its getter's binding, `params: params!`, D-039).
	const page = browserOf("import pf.Html\n\nview! = |{ params }|\n\t<main>\n\t\t<NoHydration><p>{params.lang}</p></NoHydration>\n\t</main>\n");
	assert.match(page, /^view! = \|\{ params: _ \}\|$/m);
	// Two fields, one still used: only the other.
	const error = browserOf("import pf.Html\n\nview! = |{ status, problem }|\n\t<main>\n\t\t<h1>{status.to_str()}</h1>\n\t\t<NoHydration><p>{problem}</p></NoHydration>\n\t</main>\n");
	assert.match(error, /^view! = \|\{ status: status!, problem: _ \}\|$/m);
	// A plain parameter: `_props`.
	assert.match(browserOf("import pf.Html\n\nview! = |props|\n\t<main><NoHydration><p>{props.text}</p></NoHydration></main>\n"), /^view! = \|_props\|$/m);
	// A local definition: `_lang = …`; what it reads (`params`) is still used, so it stays.
	const local = browserOf("import pf.Html\n\nview! = |{ params }| {\n\tlang = params.lang\n\t<main><NoHydration><p>{lang}</p></NoHydration></main>\n}\n");
	assert.match(local, /^\t_lang = params!\(\)\.lang$/m);
	assert.match(local, /^view! = \|\{ params: params! \}\| \{$/m);
	// What the browser's copy still uses, and a member of a block (another module may read it), are left as they are.
	const kept = browserOf("import pf.Html\n\nview! = |{ name }|\n\t<main><p>{name}</p><NoHydration><p>{name}</p></NoHydration></main>\n");
	assert.match(kept, /^view! = \|\{ name: name! \}\|$/m);
	const member = browserOf("import pf.Html\n\nCard := [].{\n\ttitle = \"Hi\"\n\n\tview! : {} => Html\n\tview! = |{}| <main><NoHydration><p>{title}</p></NoHydration></main>\n}\n");
	assert.match(member, /^\ttitle = "Hi"$/m);
	// A word in a string's text or a comment is no name: left as it is, though the server's copy has it twice.
	const text = browserOf("import pf.Html\n\nview! = |{}| {\n\titem = { label: \"Comments, entities, raw ${\"text\"}\", sign: '\"' } # entities, too\n\t<main><p>{item.label}</p><NoHydration><p>{\"entities, \"}</p></NoHydration></main>\n}\n");
	assert.match(text, /^\titem = \{ label: "Comments, entities, raw \$\{"text"\}", sign: '"' \} # entities, too$/m);
	// A file with no <NoHydration> is untouched (and so is the server's copy).
	assert.match(transpileModule("import pf.Html\n\nview! = |{ params }|\n\t<main><NoHydration><p>{params.lang}</p></NoHydration></main>\n", "P.rocx", { module: "P" }).code, /^view! = \|\{ params: params! \}\|$/m);
});

test("<NoHydration>: a handler, a key or a transition written inside is refused (it would never run), as is one with attributes", () => {
	const refused = (inner) => {
		try {
			transpile(`import pf.Html\n\nview! = |{}|\n\t<main>\n\t\t<NoHydration>\n\t\t\t${inner}\n\t\t</NoHydration>\n\t</main>\n`, "T.rocx");
		} catch (error) {
			assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
			return { reason: error.reason, line: error.line, column: error.column };
		}
		assert.fail("expected the source to be refused");
	};
	assert.deepEqual(refused("<button on:click={go!}>Go</button>"), { reason: "on:click is inside <NoHydration>, which the browser never hydrates, so this handler would never run: put <button> outside <NoHydration>", line: 6, column: 12 });
	assert.match(refused("<p>{if (open!()) <button on:click={go!}>Go</button> else <></>}</p>").reason, /^on:click is inside <NoHydration>/, "markup in a hole inside it too");
	assert.match(refused("<li key={id}>x</li>").reason, /^key is inside <NoHydration>, which the browser never hydrates: nothing keeps <li> by it there/);
	assert.match(refused("<p transition:in={Transition.fade}>x</p>").reason, /^transition:in is inside <NoHydration>, which the browser never hydrates, so nothing there comes or goes/);
	assert.match(failureOf(() => transpile("import pf.Html\n\nview! = |{}| <NoHydration class=\"x\"><p /></NoHydration>\n", "T.rocx")), /<NoHydration> takes no attributes/);
	assert.match(failureOf(() => transpile("import pf.Html\n\nview! = |{}| <NoHydration />\n", "T.rocx")), /<NoHydration> holds what the server alone renders/);
	// Outside it, the same are a component's as ever; a component inside it is allowed, and renders once.
	assert.match(transpile("import pf.Html\nimport Counter\n\nview! = |{}| <div><NoHydration><Counter /></NoHydration><button on:click={go!}>Go</button></div>\n", "T.rocx"), /Html\.no_hydration\(\[Html\.component\(\|\| Counter\.view!\(\{\}\)\),\]\), Html\.element\("button", \[Html\.on\("click", go!\),\]/);
});

const failureOf = (render) => {
	try {
		render();
	} catch (error) {
		return error.reason;
	}
	assert.fail("expected the source to be refused");
};

test("unsafe or unclear markup is refused at its line and column", () => {
	assert.deepEqual(failure(`x =\n\t<a onclick="go()">x</a>`), { reason: "inline event handlers (onclick) aren't allowed: in a component, write on:click={…}", line: 2, column: 5 });
	assert.match(failure(`x = <a class={c}x</a>`).reason, /unexpected/);
	assert.match(failure(`x = <a title=hi>x</a>`).reason, /unquoted values aren't allowed/);
	assert.match(failure(`x = <p style={s}>x</p>`).reason, /style takes a static value/);
	assert.match(failure(`x = <br>`).reason, /write <br \/>/);
	assert.deepEqual(failure(`x = <ul>\n  <li>a</li>\n</ol>`), { reason: "<ul> is closed by </ol>", line: 3, column: 1 });
	assert.match(failure(`x = <p>a < b</p>`).reason, /write &lt;/);
	assert.match(failure(`x = <p>a > b</p>`).reason, /write &gt;/);
	assert.match(failure(`x = <p>{}</p>`).reason, /empty/);
	assert.match(failure(`x = <p>&bogus;</p>`).reason, /unknown entity/);
	assert.deepEqual(failure(`x = <p>{=pill}</p>`), { reason: "{=…} is gone: write {…}, the same hole (D-070, D-169)", line: 1, column: 8 });
	// An attribute's name: one a page can't have, or a namespace rocx doesn't know, is refused, never lost (D-169).
	assert.match(failure(`x = <button @click={go!}>Go</button>`).reason, /^@click: write on:click=\{…\}, a handler$/);
	assert.match(failure(`x = <b _x="1" />`).reason, /^_x: an attribute's name starts with a letter/);
	assert.match(failure(`x = <input bind:value={v} />`).reason, /^bind:value: rocx binds nothing both ways: .*value=\{draft!\(\)\} on:input\.value=\{set_draft!\}/);
	assert.match(failure(`x = <input bind:checked={v} />`).reason, /checked=\{on!\(\)\} on:change\.checked=\{set_on!\}/);
	assert.match(failure(`x = <p in:fade={t} />`).reason, /^in:fade: write transition:in=\{…\}/);
	assert.match(failure(`x = <p out:fade={t} />`).reason, /^out:fade: write transition:out=\{…\}/);
	assert.match(failure(`x = <li animate:flip={t} />`).reason, /^animate:flip: write transition:move=\{…\}/);
	assert.match(failure(`x = <div use:tooltip={t} />`).reason, /^use:tooltip: rocx has no directives/);
	assert.match(failure(`x = <input prop:value={v} />`).reason, /^prop:value: write value=\{…\}$/);
	assert.match(failure(`x = <input bool:hidden={v} />`).reason, /^bool:hidden: write hidden=\{…\}$/);
	assert.match(failure(`x = <p data:x="1" />`).reason, /^data:x: rocx knows no data: namespace, so this would be a plain attribute doing nothing/);
	assert.equal(roc(`x = <svg xmlns:xlink="http://www.w3.org/1999/xlink" xml:lang="en"><use xlink:href="#a" /></svg>`), `x = Html.element("svg", [Html.attr_literal("xmlns:xlink", "http://www.w3.org/1999/xlink"), Html.attr_literal("xml:lang", "en"),], [Html.element("use", [Html.attr_literal("xlink:href", "#a"),], []),])`, "SVG's and XML's namespaces are written as they are");
	assert.match(failure(`x = <Div>x</Div>`).reason, /^<Div> isn't a component here/, "a capitalised tag is a component, and there is none of that name");
	assert.match(failure(`x = <DIV>x</DIV>`).reason, /lower case/);
	assert.match(failure(`x = <p>never closed`).reason, /<p> is never closed/);
	assert.match(failure(`import Pill\nx = <Pill data-x="1" />`).reason, /props are Roc field names/);
	// `name?={bool}` is gone (D-180): `name={…}` is a boolean attribute when its value is a Bool.
	assert.match(failure(`x = <input checked?={done} />`).reason, /^checked\?= is gone: write checked=\{…\}, which is there while a Bool is true and left out while it is false, as in Solid \(D-180\)$/);
	assert.match(failure(`x = <input checked?="yes" />`).reason, /^checked\?= is gone: write checked=\{…\}/);
	assert.match(failure(`import Pill\nx = <Pill shown?={on} />`).reason, /^shown\?= is gone: write shown=\{…\}/, "on a component too");
	assert.match(failure(`x = <b on:click?={a} />`).reason, /^on:click\?= is gone/);
	assert.match(failure(`x = <button aria-pressed>B</button>`).reason, /^aria-pressed takes its state spelled out, never on its own: write aria-pressed="true" \(D-180\)$/);
	assert.match(failure(`x = <div draggable />`).reason, /^draggable takes its state spelled out/);
	assert.equal(roc(`x = <img alt={a} width={w} />`), `x = Html.void("img", [Html.attr("alt", a), Html.attr("width", w),])`, "text and numbers are the same call, picked by type");
	assert.equal(roc(`x = <p style:color={c} />`), `x = Html.element("p", [Html.style_var("color", c),], [])`, "a property of the style, from data");
	assert.match(failure(`x = <p style:background:url={c} />`).reason, /a style property's name is letters and dashes/);
	assert.match(failure(`x = <a class:card-link>x</a>`).reason, /class:card-link needs \{a Bool\}/, "not a literal attribute");
	assert.match(failure(`x = <a style:--x />`).reason, /style:--x needs \{a value\}/);
	assert.equal(roc(`x = <p style:--size={s} />`), `x = Html.element("p", [Html.style_var("--size", s),], [])`);
	assert.equal(roc(`x = <a rel??={r} />`), `x = Html.element("a", [Html.optional("rel", r),], [])`);
	assert.match(failure(`x = <a rel??="x" />`).reason, /always there/);
});

test("a channel's route file (channel! and its hooks, plain Roc) is left as it is, in both copies (its middleware is its directory's, D-103)", () => {
	const source = [
		"import pf.Server",
		"import pf.Endpoint",
		"import pf.Channel",
		"",
		"## An org's news.",
		"channel! : { request : Server.Request, params : { org : Str }, context : { org : Str, name : Str } } => Try(Channel(Str, { title : Str }, []), Endpoint.Refusal)",
		"channel! = |{ params, context, .. }| if context.org == params.org Ok(Channel.allow(context.name)) else Err(Forbidden)",
		"",
		"on_open! = |{ who, .. }| [{ title: \"welcome, ${who}\" }]",
		"",
	].join("\n");
	const file = "routes/org/[org]/news/+server.roc";
	const server = transpileModule(source, file, { module: "Generated/Route_OrgOrgNewsServer" }).code;
	assert.match(server, /^channel! = \|\{ params, context, \.\. \}\| if context\.org == params\.org Ok\(Channel\.allow\(context\.name\)\) else Err\(Forbidden\)$/m, "the check, as written");
	const browser = transpileModule(source, file, { module: "Generated/Route_OrgOrgNewsServer", client: true, route: true }).code;
	assert.match(browser, /^channel! = /m, "the check, as written: nothing in the browser calls it");
	assert.match(browser, /^on_open! = \|\{ who, \.\. \}\| \[\{ title: "welcome, \$\{who\}" \}\]$/m, "the hooks, as written: nothing in the browser calls them");
});
