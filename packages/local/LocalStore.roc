import pf.Plugin
import "static/local.js" as script : List(U8)

## The local plugin: the browser's half, a script every page loads (`/rocx/plugins/local/local.js`,
## before start.js), which answers what `Local` asks (`local.get`, `local.set`) from the browser's
## `localStorage`. Listed once, in the app's plugins:
##
## ```roc
## plugins: [LocalStore.plugin({})]
## ```
##
## A phone app needs no script: the phone's shell answers (Android's `SharedPreferences`, iOS's
## `NSUserDefaults`).
LocalStore := [].{

	## The plugin: the script, served before the app and its middleware, and loaded by every page.
	## (A function even with no options: a plugin is generic in the app's context, and a value can
	## have only one type.)
	plugin : {} -> Plugin.Value(context)
	plugin = |{}| {
		name: "local",
		files: [{ path: "local.js", at: Plugin, content_type: "text/javascript", body: script }],
		scripts: ["local.js"],
	}
}
