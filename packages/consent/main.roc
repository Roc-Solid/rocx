## Consent for Roc Solid apps: asking whether a page may run what tracks people (product analytics
## and session replay, ad pixels, a chat widget), keeping the answer, and running those scripts only
## once someone said yes.
##
## - The logic, plain Roc on no platform, so the server and the browser read a choice alike
##   (`Consent`): the purposes, what was said, the cookie, what a page is told and sends back.
## - The server's half (`ConsentServer`): the plugin, the app's GET and POST, and `granted!`, which
##   a middleware asks before it tracks. Choices are kept in a cookie, or on the signed-in person's
##   account too (`keep: Account`).
## - The page's half, components: `Consented` (the store a layout provides, and what is shown only
##   to those who granted a purpose), `ConsentBanner`, `ConsentChoices` and `ConsentScript`.
##
## It names the server platform, for `ConsentServer`; the browser's half sees `Consent`
## (`browser.roc`). See README.md.
package [Consent, ConsentServer] { pf: platform "../../server/platform/main.roc" }
