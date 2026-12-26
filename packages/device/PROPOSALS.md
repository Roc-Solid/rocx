# device: proposals

What packages/device waits on, and what it could do next. Both are `Storage`'s; an iOS half for
`audio.play` and `vibrate.pattern` is TODO.md's ("Phones").

## 1. Two tabs in step

**Problem.** A browser tells every other tab of a site when `localStorage` changes (the `storage`
event), but nothing listens: a second tab of Rack shows the game as it was when it was opened.

**Options.**

1. The plugin's script listens for `storage`, and the page hears it as an event on `<Document>`
   (`on:localchange.value`), which `Storage.signal!` can't listen for by itself: the app wires it.
2. `Storage.signal!` subscribes itself, through a browser call that answers later (packages/push's
   PROPOSALS.md §5: an answer that comes as a handler), once one exists.

**Recommended: 2**, when a call can answer later; solid-primitives' `makePersisted` has it as `sync`.

## 2. Storage that isn't a key's whole value

**Problem.** Each `set!` writes the value's whole JSON. A list that grows (the games played) is
written whole at every change; `localStorage` holds about 5 MB per site.

**Options.** A list kept as one key per item, with an index; or IndexedDB in the browser (which
answers later, so it waits on the same call as §1's option 2).

**Recommended:** wait until an app has a list that big.
