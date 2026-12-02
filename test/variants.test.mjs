import { test } from "node:test";
import assert from "node:assert/strict";
import { RocxError, rootModule, routeTable, transpileModule } from "../rocx-cli/rocx.mjs";

const CARD = `import pf.Html

Card := [].{
	Props := { title : Str }

	view! : Props => Html
	view! = |{ title }|
		<p class="plain">{title}</p>

	<style>
		.plain { color: red; }
	</style>

	<variant name="Loud">
		view! = |{ title }|
			<h2 class="loud">{title}</h2>

		<style>
			.loud { color: blue; }
		</style>
	</variant>

	<variant name="Quiet one">
		view! = |{ title }|
			<small>{title}</small>
	</variant>
}
`;

const refused = (source, options = {}) => {
	try {
		transpileModule(source, "Ui/Card.rocx", { module: "Ui/Card", ...options });
	} catch (error) {
		assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
		return `${error.line}:${error.column}: ${error.reason}`;
	}
	assert.fail("expected the source to be refused");
};

test("variants: each view! is a definition of its own, and the component's view! picks one through Html.variants!, its lines kept", () => {
	const { code } = transpileModule(CARD, "Ui/Card.rocx", { module: "Ui/Card" });
	const lines = code.split("\n");
	assert.equal(lines.length, CARD.split("\n").length + 2, "line N is line N in the source");
	assert.equal(lines[6], "\tvariant_default! = |{ title: title! }|", "the default's, props as getters (D-039)");
	assert.equal(lines[13], '\tview! = |props| Html.variants!("Ui/Card.Card", "Card", ["Loud", "Quiet one"], |at| if (at == 1) Card.variant_loud!(props) else if (at == 2) Card.variant_quiet_one!(props) else Card.variant_default!(props))');
	assert.equal(lines[14], "\t\tvariant_loud! = |{ title: title! }|");
	assert.equal(lines[23], "\t\tvariant_quiet_one! = |{ title: title! }|");
});

test("variants: the component's <style> is the default's alone, and each variant's its own", () => {
	const { code, styles } = transpileModule(CARD, "Ui/Card.rocx", { module: "Ui/Card" });
	const [own, loud] = styles;
	assert.equal(styles.length, 2);
	assert.equal(own.component, "Card");
	assert.equal(loud.component, "Card.Loud");
	const ownClass = own.css.match(/rx-\w+/)[0];
	const loudClass = loud.css.match(/rx-\w+/)[0];
	assert.notEqual(ownClass, loudClass);
	const lines = code.split("\n");
	assert.match(lines[7], new RegExp(`"plain ${ownClass}"`));
	assert.match(lines[15], new RegExp(`"loud ${loudClass}"`));
	assert.doesNotMatch(lines[15], new RegExp(ownClass), "the default's style doesn't reach a variant");
	assert.doesNotMatch(lines[24], /rx-/, "a variant with no <style> has no class");
});

test("variants: a release build refuses them, and so do a pure view, a stray or unclosed <variant>, and bad names", () => {
	assert.match(refused(CARD, { release: true }), /^14:2: Card has variants \("Loud" here\): a release build has one version of each component, so keep one first/);
	assert.match(refused(CARD.replaceAll("view!", "view")), /a component with variants writes view! \(an effect\)/);
	assert.match(refused('import pf.Html\n\n<variant name="A">\n</variant>\n'), /^3:1: a <variant> goes in a component's block/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n\t<variant name="A">\n\t\tview! = |_| <p>y</p>\n}\n'), /^6:2: <variant name="A"> is never closed: end it with <\/variant>/);
	assert.match(refused("import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n\t<variant>\n\t</variant>\n}\n"), /is named/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n\t<variant name="1st">\n\t</variant>\n}\n'), /starts with a letter/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n\t<variant name="Default">\n\t</variant>\n}\n'), /default/i);
	assert.match(refused('import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n\t<variant name="A">\n\t</variant>\n\t<variant name="A">\n\t</variant>\n}\n'), /A/);
});

test("variants: Root wraps the page in Variants.root! only for an app with variants, and adds nothing to any other's", () => {
	assert.equal(transpileModule(CARD, "Ui/Card.rocx", { module: "Ui/Card" }).varied, true);
	assert.equal(transpileModule("import pf.Html\n\nT := [].{\n\tview! : {} => Html\n\tview! = |_| <p>x</p>\n}\n", "T.rocx", { module: "T" }).varied, false);
	const table = routeTable(["+page.rocx"]);
	const sources = new Map([["+page.rocx", { view: "view!", meta: true, methods: [], middleware: null }]]);
	const varied = rootModule(table, { sources, variants: true });
	assert.match(varied, /^import pf\.Variants$/m);
	assert.match(varied, /Variants\.root!\(\[Errored\.view!/);
	assert.doesNotMatch(rootModule(table, { sources }), /Variants/);
});
