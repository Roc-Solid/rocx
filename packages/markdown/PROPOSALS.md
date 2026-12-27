# Proposals: what packages/markdown would like from outside it

Proposals 1 and 2 are open, and nothing outside `packages/markdown/` was changed for them: the
package compiles and its tests pass without any of them. Proposal 3 was declined. Each section: the
problem, the options, the recommended change (sketched), what in the package depends on it, and how
to undo it.

## 1. Trusted raw HTML in `<Markdown>`

**Problem.** `<Markdown>` can show raw HTML as text or leave it out, never as HTML. The platform's
`Html` is opaque, so nothing outside it can make a string markup, and that is on purpose. The one
way in, `Html.source_text`, is rocx's for a `<script>`'s or `<style>`'s text: `rocx check` refuses it
in hand-written code, the server writes it as is, but the browser's runtime builds it as a text node
and, hydrating, takes the one text node it expects. HTML in it would show as text when the browser
renders the page, and break hydration.

**Options.**

1. Sanitize in Roc, in this package: read the raw HTML's tags, keep an allowlist (`kbd`, `sup`,
   `sub`, `mark`, `abbr`, `details`, `summary`, `br`, `span`…) and their safe attributes, and build
   them with `Html.element`. Safe by construction, on both halves, no platform change; but it needs
   an HTML tokenizer that pairs tags across Markdown's inlines and blocks (`<details>` around
   paragraphs), which is real work.
2. A platform node for trusted markup: `Html.trusted : Str -> Html`. The server writes it between
   comments (`<!--trusted-->…<!--/trusted-->`); the browser builds it through a `<template>` and,
   hydrating, keeps what is between the comments.
3. Leave it: escape or drop.

**Recommended: 1 when someone needs HTML in Markdown, as `raw={Allow(["kbd", "sup", "details"])}`;
2 only if the user decides a trusted escape hatch belongs in `Html` at all (open question 1).** A
sketch of 2, for the decision:

```roc
# web/platform/Html.roc (server/platform's is a copy of it)
Html :: [ …, Trusted(Str) ].{
	## Markup written as it is: for HTML the app trusts, never for anything a user typed.
	trusted : Str -> Html
	trusted = |markup| Trusted(markup)
}
# serialize!: Trusted(markup) => "{\"t\":\"trusted\",\"v\":${json_str(markup)}}"
# static_str: Trusted(markup) => "<!--trusted-->${markup}<!--/trusted-->"
```

The engine (`engine/src/engine.rs`) would build a `trusted` node as a range whose markup the page
parses (a new op for web/engine.js; a phone reads it with `engine/src/html.rs`), and hydrating would
claim the range and pass over what is inside, as it does a `<NoHydration>`.

`rocx check` would warn on `Html.trusted` as it refuses `Html.source_text`, and `<Markdown>`'s `raw`
would gain `Trusted`.

**Depends on it in the package:** nothing today. **Undo:** remove the variant; `raw` goes back to
`Escape` and `Drop`.

## 2. The site's highlighter in a package

**Problem.** `site/Ui/Highlight.roc` colours Roc, `.rocx` and HTML for the docs. An app can't import
the site's code, so an app's Markdown has no highlighting unless it brings its own.

**Options.**

1. Move it into `packages/highlight/` (plain Roc), with the site's `Code.rocx` as its component.
2. Fold it into this package. But highlighting is useful without Markdown, and Markdown without it.
3. Leave it in the site.

**Recommended: 1.** `Highlight.lines` stays as it is, so the site's callers don't change, and one
function picks a lexer by a code block's language:

```roc
## packages/highlight/main.roc
package [Highlight] {}

## packages/highlight/Highlight.roc (site/Ui/Highlight.roc, moved)
Highlight := [].{
	Token : { kind : Str, text : Str }
	lines : Str, [Code, Markup] -> List(List(Token))

	## The lexer for a code block's language: `roc` and `rocx` start in code, `html` in markup;
	## any other language is plain lines.
	for_lang : Str -> (Str -> List(List(Token)))
}
```

The move: `site/Ui/Highlight.roc` to `packages/highlight/Highlight.roc`; the site's header gains
`highlight: "../packages/highlight/main.roc"`; `site/Ui/Code.rocx` imports `highlight.Highlight`
(and may move to `packages/highlight/components/CodeBlock.rocx`, its `--t-*` colours documented as
custom properties, as charts documents `--chart-*`); `just test` adds
`roc test packages/highlight/main.roc`. Then, in any app:

```roc
<Markdown source={doc} code={Markdown.highlight(|text, lang| Highlight.for_lang(lang)(text))} />
```

**Depends on it in the package:** nothing. `Markdown.highlight` takes any function that gives
lines of `{ kind, text }` tokens, a structural type, so this package never imports the highlighter.
Tried with a copy of `site/Ui/Highlight.roc` in a scratch app: built on both halves, and the
browser's wasm renders the coloured code. **Undo:** move the file back.

## 3. A component that never hydrates

**Decided (the maintainer, 2026-11-30): no.** `<Markdown>` stays a component like any other, and a
page keeps it out of the browser's wasm with `<NoHydration>`, as the docs site's Markdown page says
([In the browser](https://roc-solid.github.io/ecosystem/markdown#browser)). The proposal was a
definition in the component's block (`hydrates = Bool.False`) that made rocx write each
`<Markdown …/>` tag as if inside `<NoHydration>`: a page of one `<Markdown>` was 278 KB of wasm
(94 KB gzipped) hydrated, and 52 KB (21 KB) inside `<NoHydration>`, in a scratch app.

## Open questions

1. **Trusted HTML.** Should `Html` gain a node that writes trusted markup as it is (proposal 1,
   option 2)? It would be the one way around "nothing outside `Html` can wrap a string as markup".
   Or should Markdown only ever sanitize (option 1)?
2. **Where a collection's type lives.** Built as a `.roc` file beside its Markdown
   (`content/posts/Post.roc`, D-042). Keep that, or one file declaring every collection, as Astro's
   `content.config.ts` does?
3. **Heading ids.** GitHub's slugs (`"Hello, World!"` is `hello-world`, non-ASCII letters kept as
   they are, duplicates numbered `-1`, `-2`): the convention you want?
4. **The specs' examples.** `Spec.roc` holds 202 examples from the CommonMark and GFM specs (both
   CC BY-SA 4.0), credited in its header, as markdown-it and others ship them. The repo is public
   now: keep them, or keep only examples written here?
