# Roc Solid (rocx) for VS Code

For `.rocx` files, the files Roc Solid's pages and components are written in: highlighting and a
file icon; problems as you type, types on hover, go to definition, references and completion, from
`rocx lsp`; `rocx check` on each save; formatting by `rocx fmt`; and tasks that run `rocx dev` and
`rocx check`.

## Highlighting

A `.rocx` file is Roc with markup in it. Outside markup, the Roc is coloured by the Roc extension's
grammar: this extension depends on that one (`roclang.roc`), and VS Code installs it too. Inside
markup:

- tags: an element's name, and a component's (`<StatusPill>`), coloured as a type;
- attributes in every form rocx accepts: `class:active`, `on:click.prevent`, `style:--size`,
  `checked?=`, `rel??=`, `text!=`, and a bare `required`;
- strings, entities (`&middot;`), fragments (`<>…</>`), and comments (`<!-- … -->` and `{# … }`);
- holes, `{expr}` and `{...expr}`, coloured as Roc again, with
  markup inside them too;
- CSS inside `<style>`, by VS Code's own CSS grammar.

Text between tags stays plain.

The one guess the grammar makes is whether a `<` starts markup: it does before a letter, unless a
value is right before it. So `a <b`, a comparison with a space before `<` and none after, is
coloured as markup.

## Problems

**As you type.** The language server (below) shows the problems of each `.rocx` file you have
open: a markup mistake as rocx says it, and rocx's warnings, else what the Roc compiler says of the
Roc rocx writes from the buffer, as you type, saved or not. When another of the app's files keeps
rocx from lowering it (two route files at one path, say), the file's first line names that file
and what is wrong there, until you fix it: the extension tells the language server of each save of
a `.rocx` or `.roc` file, a package's too, and of each `.rocx` or `.roc` file or folder you make or
move in the editor, and of anything you delete there. A change in a package (a component, a tree
an app mounts) is worked out again for every app with a file open. A file changed outside the
editor (by `git checkout`, say) counts once you save one. A file rocx wrote (under `Generated/`)
shows nothing. The checks across the app's files (its routes, its contract, an API that is gone)
are the check's on save, below.

**On save.** Each time you save a `.rocx` or `.roc` file, or make or move one (or a folder) in the
editor, or delete anything there, the extension runs `rocx check <app>` on the app it is in (the
nearest folder above it with `routes/` in it). For a file in no app, or in a package's tree that
apps mount, it checks each app with a `.rocx` or `.roc` file open instead (or the workspace folder,
when it is an app). It shows what the check reports, replacing the last check's: every file of the
app, and the browser's copy too. The status bar says when a check runs. It doesn't while that app's
`dev` task runs, because `rocx dev` builds on each save itself. The check reads the files on disk,
so at a file open with edits you haven't saved it shows nothing, until you save that file. At an
app's `.rocx` file open in the editor, it leaves out the compiler's problems, which the language
server shows as you type (one only the browser's copy has is shown by neither, for now), and rocx's
that the language server has there too; it shows the rest: a route's problem, an API that is gone.
At a package's component, or a file of a tree an app mounts, it shows all it finds. What keeps the
app's files from lowering is listed once at the file it is in, and once more at each `.rocx` file
open. Turn the check off with `rocx.checkOnSave`.

**Tasks.** **Terminal → Run Task… → rocx** lists two tasks for each app in the workspace (each folder with a
`routes/` folder holding a `+page.rocx`, `+layout.rocx` or `+server.roc`):

- `dev <dir>` runs `rocx dev <dir>` in a terminal of its own. Each time a save builds the app
  again, its problems replace the last build's (until a build ends, the last build's stay).
- `check <dir>` runs `rocx check <dir>` once: the app built from its sources and both of its
  programs type-checked. Its problems stay after it ends, until it runs again.

Problems show at their lines in the editor and in the Problems panel:

- the Roc compiler's errors and warnings, which rocx points into the `.rocx` files;
- rocx's own, each at its file and, where rocx knows them, its line and column: a markup
  mistake, a route file rocx refuses, a statement `rocx check --sql` refuses, or a warning (about
  the browser's copy of the app, say).

A problem's text is the report's message, without the quoted line, which the editor shows anyway.

Any other command that prints rocx's reports works the same way, as a task of your own in
`.vscode/tasks.json`. In the rocx repository, for example, `just dev` (the docs site) or
`just check`:

```json
{
	"version": "2.0.0",
	"tasks": [
		{ "type": "rocx", "dir": "examples/hello", "args": ["--port", "8081"], "label": "hello" },
		{ "type": "rocx", "dir": "examples/hello", "check": true, "label": "check hello" },
		{ "type": "rocx", "command": "just dev", "label": "docs site", "isBackground": true },
		{ "type": "rocx", "command": "just check", "label": "check" }
	]
}
```

A task's properties:

- `dir`: the app's folder, relative to the workspace folder;
- `check`: `true` to run `rocx check <dir>` once instead of `rocx dev <dir>`;
- `args`: more arguments for `rocx dev` (`--port`, `8081`; after `--`, the server's own);
- `command`: a command line to run in the workspace folder instead.

A command's problems stay after it ends, until it runs again.

## Formatting

**Format Document** (or saving, with `editor.formatOnSave`) runs `rocx fmt` on a copy of the
buffer: the Roc is formatted by `roc fmt`, and markup moves only with the code around it. A buffer
that doesn't parse stays as it is, and the status bar says where.

## The language server

For each workspace folder with a `.rocx` file open, the extension starts `rocx lsp` (`rocx help
lsp`). It lowers each open `.rocx` buffer to the Roc rocx writes from it, as you type, and asks the
Roc compiler's language server about that Roc. What comes back is at your `.rocx` file's lines and
columns:

- the problems (above);
- the type of a name under the pointer, and its `##` doc;
- **Go to Definition** and **Find All References**, and the other uses of a name highlighted;
- completion: the names in scope, and after a dot what the value has (`count!().` lists an
  `I64`'s methods);
- **Rename Symbol**: every use of a name, in the `.rocx` and `.roc` files it is in;
- a definition's type after its name (inlay hints, `: () => I64`);
- the Roc compiler's colours for names, over the grammar's (semantic highlighting).

rocx keeps lines when it writes Roc, but not columns on a line with markup, so a place there is
found by its word, the same time on the line. A tag's or an attribute's name, and text between
tags, have no type. A definition in the server platform's copy of a shared module is the browser
platform's file, the one to edit.

A rocx without `rocx lsp` (an older one) says so once, and the editor shows problems on save only.

## Settings

- `rocx.path`: the `rocx` to run (`~` is expanded). When it is empty, the extension runs `bin/rocx`
  in the workspace folder if there is one (the rocx repository's own), else `rocx` from your `PATH`.
- `rocx.checkOnSave`: `rocx check` on each save (on by default).

In a workspace you haven't trusted (VS Code's restricted mode), only highlighting works: checks,
formatting and types run the workspace's `rocx`, which builds and runs its code.

## Installing

From a clone of [Roc-Solid/rocx](https://github.com/Roc-Solid/rocx):

```sh
just vscode-extension    # packages editors/vscode into editors/build/rocx.vsix and installs it
```

It needs `code` on your `PATH`, and Node for `vsce`, the packager. Run it again after a pull to
update. Once installed, the extension works in every workspace.
