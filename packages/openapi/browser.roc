## OpenAPI as the browser's half of an app sees it: the same module on the web platform (it needs
## only `Endpoint`, `Events` and `Server`, which both platforms have), for a page that shows a
## schema (`OpenApi.sent`), as the docs' forms page does. `main.roc` names the server platform.
package [OpenApi] { pf: platform "../../web/platform/main.roc" }
