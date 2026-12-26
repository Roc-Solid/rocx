import pf.Plugin
import "static/storage.js" as script : List(U8)

## The storage plugin: the browser's half, a script every page loads (`/rocx/plugins/storage/storage.js`,
## before start.js), which answers what `Storage` asks (`storage.get`, `storage.set`) from the browser's
## `localStorage`. Listed once, in the app's plugins:
##
## ```roc
## plugins: [BrowserStorage.plugin()]
## ```
##
## A phone app needs no script: the phone's shell answers (Android's `SharedPreferences`, iOS's
## `NSUserDefaults`).
BrowserStorage := [].{

	## The plugin: the script, served before the app and its middleware, and loaded by every page.
	## (A function even with no options: a plugin is generic in the app's context, and a value can
	## have only one type.)
	plugin : () -> Plugin.Value(context)
	plugin = || {
		name: "storage",
		files: [{ path: "storage.js", at: Plugin, content_type: "text/javascript", body: script }],
		scripts: ["storage.js"],
	}
}
