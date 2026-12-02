# otel: proposals

What `packages/otel` needs from outside its folder. Three needs landed in the platform:
`Time.now_nanos!`, `Server.Request`'s `route`, and traces (D-199: the host keeps each call's trace,
`Trace` records spans, and the plugin sends them). What's left works around each need, as said.

## Spans of the platform's own effects

**Problem.** A database statement, a request to another server and a command open no span, so a
trace shows a request's time but not where it went; and an outgoing request doesn't send its
`traceparent`, so another service's spans don't join the trace. Every span is sent: there is no
sampling, and the host keeps the newest 4,096 between two sends.

**Options.** The host opens a span around each of those effects, off unless asked (their volume),
sends `traceparent` to the app's own services, and samples (a ratio, or errors kept). Until then,
an app wraps what it wants seen in `Trace.span!`. TODO.md has it, under "The server".
