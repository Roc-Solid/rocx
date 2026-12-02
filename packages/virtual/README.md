# virtual

`<VirtualList>`: a list of any length that renders only the rows that show. A thousand rows or a
million cost the page the same: the rows inside its box, plus four more on each side. As the box
scrolls, rows that come into view are made and rows that leave are dropped; the rows in between stay
as they are. It is built from the browser platform's `<Repeat>` and `on:viewport`, and isn't a
plugin: it adds nothing to the server.

The docs site's [Virtual lists page](https://roc-solid.github.io/ecosystem/virtual) is the
reference: a live demo, the props, the scrolling box, what the server renders, writing signals from
`on_view!`, lists taller than a browser allows, `Rows` (the arithmetic), the limits and the tests.

## Installing it

Name the package in the app's header:

```roc
app [program] { pf: platform "…/server/platform/main.roc", virtual: "…/packages/virtual/main.roc" }
```

Then import the component in a `.rocx` file:

```roc
import virtual.VirtualList
```

`rocx generate` (which `rocx dev` and `rocx build` run first) copies `components/VirtualList.rocx`
into each app that names the package (`Generated/virtual/`).

## API

```rocx
<VirtualList count={rows!()} row_height={28} class="grid" label="Boxes">
	{|row| <Row index={row} />}
</VirtualList>
```

| Prop | Type | What it is |
|---|---|---|
| `count` | `U64` | How many rows. A getter, like every value prop of an effectful component: the list follows it. |
| `row_height` | `U64` | Each row's height, in pixels. Every row is this high (0 counts as 1). |
| `overscan` | `U64 ?? 4` | Rows rendered beyond those that show, on each side. |
| `first_height` | `U64 ?? 800` | The box height, in pixels, to render rows for before the box is measured: on the server, and until the page has hydrated. |
| `class` | `Str ?? ""` | Classes for the box, added to `virtual-list`. **Give the box a height** here. |
| `label` | `Str ?? ""` | The box's `aria-label`; left out when empty. The box has `role="group"`. |
| `on_view!` | `(Html.Viewport => {}) ?? (\|_\| {})` | Called with each measure of the box (`top`, `left`, `width`, `height`, in pixels): the box's width, say, to lay rows out by. |
| the child | `U64 => Html` | A row, given its index from 0. It runs once, when the row is made, as an effectful component does. |

## On a phone

`<VirtualList>` is pure Roc on the platform's `<Repeat>` and `on:viewport`, with no script of its
own, so on Android and iOS it runs in the same engine as in the browser. The phone's layout tells
`on:viewport` the box's scroll and size, as a browser does (`native/README.md`, "CSS and layout"),
and the box scrolls as a native scroll view.
