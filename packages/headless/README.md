# headless

Chromium's headless shell, driven from Roc. `Chrome` starts it with a profile of its own and opens
tabs; a `Tab` is used as a test or a renderer uses a page: going to a URL, running JavaScript in it,
waiting for something to be true, real clicks, typing and keys through the browser's input
pipeline, its size, photographs of it, and what it threw and logged. Under it is Chromium's DevTools
protocol, on the CLI platform's `WebSocket`; nothing of Playwright's runs, though its downloaded
headless shell is used when `$CHROME` names none. It names the CLI platform (`cli/`), so programs on
that platform use it: rocx itself (`rocx render`, D-128, and `rocx test --browser`, which opens each
story's page in it, D-258) and checks written in Roc. Apps don't import it; `rocx test --browser`
runs it for them, and their tests in Node that click use packages/testing's browser, which drives
the same headless shell.

The docs site's [Headless page](https://roc-solid.github.io/ecosystem/headless) is the reference: a
first program, each function, who uses it, its tests and what isn't there yet.

## Installing it

Name it in the program's header, and import its two modules. It needs Chromium's headless shell:
`$CHROME`, or the newest Playwright keeps in its cache (`npx playwright install --only-shell
chromium`).

```roc
app [main!] { pf: platform "…/cli/platform/main.roc", headless: "…/packages/headless/main.roc" }

import headless.Chrome
import headless.Tab
```

## API

### `Chrome`

| Function | What it does |
|---|---|
| `Chrome.find!()` | The headless shell: `$CHROME`, else the newest Playwright keeps in its cache (`npx playwright install --only-shell chromium`); `NoChrome(how)` says how to get one |
| `Chrome.launch!(binary)` | Starts it headless in a new profile in the system's temporary directory, as a laptop's browser: motion as a page gets it when it asks for none, scrollbars that take no room, no sandbox (as Playwright runs it). It picks its own DevTools port, read from the profile once it listens. `CantLaunch(why)` with what it said |
| `Chrome.open!(chrome)` | A new tab at about:blank, on a socket of its own; the tabs share the profile's cookies |
| `Chrome.close!(chrome)` | Asks it to close, makes it, and deletes its profile |

### `Tab`

Each function that can fail fails with `Failed(why)`: the protocol method and the browser's own
message, what the page threw, or what timed out. A call nothing answers in a minute (or in the
time `Tab.with_timeout` gives) fails saying the page stopped answering: a script that never ends
keeps the page from answering anything, and the tab is best closed then.

| Function | What it does |
|---|---|
| `Tab.goto!(tab, url, ms)` | Goes to `url` and waits (up to `ms`, even for a page that stops answering) until its document has loaded; fails with the browser's error when nothing serves it (`net::ERR_CONNECTION_REFUSED`) |
| `Tab.eval!(tab, expression)` | The JavaScript's value as JSON (packages/tools' `JsonValue`; a promise awaited, `undefined` as `Null`); fails with what it threw |
| `Tab.wait!(tab, expression, ms)` | Waits until the expression is true, looking every 25 ms, up to `ms`, its last look given a second to be answered (even for a page that stops answering) |
| `Tab.before_each_document!(tab, source)` | Runs `source` in every document the tab loads from then on, before the page's own scripts (a clock to freeze, a listener) |
| `Tab.click!(tab, selector)`, `Tab.click_at!(tab, x, y)` | A real click in the middle of what the CSS selector finds (scrolled into view at once first), or at a point |
| `Tab.type!(tab, selector, text)` | Focuses the element and inserts `text` where the caret is, as typing does (an `input` event) |
| `Tab.press!(tab, key)` | A key pressed and released: `Enter` (which submits a form), `Escape`, `Tab`, `Backspace`, `Delete`, `Home`, `End`, the arrows, `" "`, a letter or a digit (which types itself, its `code` a keyboard's: `KeyA`, `Digit1`) |
| `Tab.viewport!(tab, { width, height, scale })` | Lays the page out at that size in CSS pixels, `scale` device pixels each |
| `Tab.screenshot!(tab, Viewport)`, `Tab.screenshot!(tab, Clip({ x, y, width, height }))` | A PNG of the viewport, or of a box of the page (from the document's top left, past the viewport too), at the device's scale |
| `Tab.console!(tab)` | What the page threw and logged since this was last asked, oldest first: `Threw(why)` (the browser's own words, the stack after them), or `Logged(level, text)`, a level of `Error` (an `assert` too), `Warning`, `Info`, `Log` (the rest: `table`, `dir`…) or `Debug`, and its arguments' text joined by spaces |
| `Tab.call!(tab, method, params)` | Any method of the DevTools protocol, with its params as a `JsonValue`: its result |
| `Tab.with_timeout(tab, ms)` | The same tab, each call failing when nothing answers it in `ms` (a minute until set): what `rocx test --browser` gives a story's page (10 s) |
| `Tab.close!(tab)` | Closes the tab |
| `Tab.at(socket)` | The tab on a DevTools socket (`ws://…/devtools/page/<id>`): what `Chrome.open!` gives, for a socket opened some other way |

## On a phone

Nothing here runs in an app, on a phone or anywhere else: the package is for programs on the CLI
platform, on a computer, and it drives Chromium alone. A page's look on a phone is checked on the
phone itself (native/README.md), not through this package.

`PROPOSALS.md` says what it waits on.
