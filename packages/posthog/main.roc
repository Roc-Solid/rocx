## Errors reported to PostHog's error tracking, from the app itself (`PostHog.plugin`, a middleware,
## `capture!`): kept in the server's memory and sent as `$exception` events (`Event`), each with a
## fingerprint of its own (`Fingerprint`). In the same batches, what people do (`track!`,
## `identify!`, page views) and a model's calls, from packages/ai's spans (`AiEvents`). It names the
## server platform, so only an app on it names this package; the browser's half doesn't see it.
package [AiEvents, Event, Fingerprint, PostHog] { crypto: "../crypto/main.roc", pf: platform "../../server/platform/main.roc", time: "../time/main.roc" }
