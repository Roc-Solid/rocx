# markdown

Markdown for Roc Solid apps: a parser in plain Roc (CommonMark, with GitHub's tables,
strikethrough, task lists, bare links and footnotes); a `<Markdown>` component that renders the
parsed document as the platform's markup, with hooks to draw headings, code, links, images and
footnotes your own way; frontmatter read into a record type the app declares; and collections, a
folder of Markdown files as a typed list, in the manner of Astro. It is safe by default: raw HTML in
the source is shown as text, and a link or an image whose URL could run script (`javascript:`)
points nowhere.

The docs site's [Markdown page](https://roc-solid.github.io/ecosystem/markdown) is the reference:
every example rendered, the document as data, the hooks and every prop, footnotes, safety,
frontmatter and collections, the modules, the cost in the browser, and what works today.

## Installing it

Name the package in the app's header (`main.roc`):

```roc
app [program] { markdown: "../packages/markdown/main.roc", pf: platform "…" }
```

It is a package, not a plugin: there is nothing to register. Import the parser's modules as
`markdown.Md` and so on, in either half of the app or a test. The component,
`components/Markdown.rocx`, is copied into the app as `Generated/markdown/Markdown.roc` by
`rocx generate` (which `rocx dev` and `rocx build` run first), and `import markdown.Markdown` in a
`.rocx` file imports that copy:

```roc
import markdown.Markdown

<Markdown source={post.body} />
```

## API

| Module | What it does |
|---|---|
| `Md` | `parse(source)` makes the document. `to_html(doc)` writes it as HTML text (a feed's, an email's), raw HTML escaped and headings without ids; `to_html_with(doc, { raw, ids })` with options (`raw : [Escape, Drop, Trusted]`, `ids : Bool`, both optional). `headings(doc)` (a table of contents: `{ level, id, text }`), `slug(text)`, `words(doc)`, `reading_minutes(doc)` (200 words a minute, rounded up), `safe_url(url)`, `href(url)` (percent-encodes what a URL can't hold), `escape(text)`. Footnotes: `footnotes(doc)`, `footnote_id(label)`, `footnote_ref_id(label, nth)`, `footnote_problems(source)`. |
| `Block` | A block: `Paragraph`, `Heading({ level, id, content })`, `Code({ lang, info, text })`, `Quote`, `Unordered({ tight, items })`, `Ordered({ start, tight, items })`, `Table({ align, head, rows })`, `Raw` (an HTML block), `Rule`, `Footnotes(List(Note))`. An item is `{ task : [None, Open, Done], blocks }`; a note is `{ label, number, refs, blocks }`. `Block.plain(doc)` is the document's words. |
| `Inline` | What text is made of: `Text`, `Code`, `Emph`, `Strong`, `Strike`, `Link({ url, title, content })`, `Image({ url, title, alt })`, `Raw`, `Footnote({ label, number, nth })`, `Break`, `SoftBreak`. `Inline.plain(content)` is the words. |
| `Frontmatter` | `read(source)`: the YAML between the `---` lines at a file's start, decoded into your record, and the body. `split(source)`: the YAML, the body, and the body's first line number, undecoded. |
| `Yaml` | The YAML frontmatter is written in: `parse`, `decode` (into any type with a parser), `get`, `describe(problem)`. |
| `Collection` | Files as entries: `load(files)`, `entry(path, source)`, `find(entries, id)`, `id(path)`, `describe(problem)`. `Collection.Entry(data)` is `{ id, data, body, doc }`. |
| `Spec` | Nothing to import: examples from the specs, as `expect`s. |
| `<Markdown>` | The component (`components/Markdown.rocx`): `source` or `doc`, `raw`, `class`, and the hooks `heading`, `code`, `link`, `image`, `footnote` and `notes`; `Markdown.highlight` makes a `code` hook from any highlighter. |

## On a phone

The parser, frontmatter and collections are plain Roc, and `<Markdown>` makes plain markup
(headings, lists, tables, links, images), so on Android and iOS a document renders as the same
elements a browser gets, drawn by rocx-native. Nothing here reaches past Roc, so a phone has nothing
to answer.

`PROPOSALS.md` says what it waits on.
