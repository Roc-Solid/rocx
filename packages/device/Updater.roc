import pf.Plugin
import "static/updates.js" as script : List(U8)

## The updater plugin: the browser's half of `Updates`, a script every page loads
## (`/rocx/plugins/updates/updates.js`, before start.js), which answers that a browser has nothing to
## update. Listed once, in the app's plugins:
##
## ```roc
## plugins: [Updater.plugin()]
## ```
##
## A phone app needs no script: the phone's host answers.
Updater := [].{

	## The plugin: the script, served before the app and its middleware, and loaded by every page.
	## (A function even with no options: a plugin is generic in the app's context, and a value can
	## have only one type.)
	plugin : () -> Plugin.Value(context)
	plugin = || {
		name: "updates",
		files: [{ path: "updates.js", at: Plugin, content_type: "text/javascript", body: script }],
		scripts: ["updates.js"],
	}
}
