//! Traces (D-199): each call into Roc carries its trace, and the spans open in it, in its context
//! (`hosted::Context`'s `spans`), which a call that pauses takes out and puts back with the rest of
//! its context; a call never moves to another thread. A request's call opens its root span
//! (`http.request`, continuing the trace its `traceparent` header names, W3C Trace Context); an
//! isolated call (a job's run) inherits its caller's current span as its parent; any other call has
//! no trace until Roc opens a span (`Trace.span!`), which starts one.
//!
//! What a span is called and what it says are Roc's (`server/platform/Trace.roc`). The host keeps
//! the ids, the times, the attributes as JSON, and the finished spans: a queue for each subscriber
//! (`Trace.subscribe!`, an exporter's plugin), the newest `KEPT`, which `Trace.take!` empties. With no
//! subscriber a finished span is dropped as it closes, so tracing costs its ids and a clock read.

use serde_json::{Map, Value, json};
use std::collections::VecDeque;
use std::sync::Mutex;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

/// A span's attributes, or a trace's baggage: a JSON object.
pub type Attributes = Map<String, Value>;

/// The span the next one opened is the child of: its trace, its id, and the trace's baggage.
#[derive(Clone, Debug, PartialEq)]
pub struct Parent {
    pub trace_id: [u8; 16],
    pub span_id: [u8; 8],
    pub baggage: Attributes,
}

/// A span not yet closed.
struct Open {
    trace_id: [u8; 16],
    id: [u8; 8],
    parent: Option<[u8; 8]>,
    name: String,
    /// Nanoseconds since the Unix epoch as it opened, and a steady clock to measure it with.
    start_ns: u64,
    started: Instant,
    attributes: Attributes,
    baggage: Attributes,
    error: Option<String>,
    /// A request's root span: named `<method> <route>` as it closes, once Roc said the route.
    request: Option<String>,
}

/// A call's spans: those open, innermost last, and the span of the call it runs inside (an
/// isolated call's caller), which its first span is the child of.
#[derive(Default)]
pub struct Spans {
    open: Vec<Open>,
    inherited: Option<Parent>,
}

impl Spans {
    /// A call's spans that begin under `parent` (a caller's current span).
    pub fn under(parent: Option<Parent>) -> Spans {
        Spans { open: Vec::new(), inherited: parent }
    }

    /// The span the next one would be the child of: the innermost open, else the inherited one.
    pub fn current(&self) -> Option<Parent> {
        match self.open.last() {
            Some(open) => Some(Parent {
                trace_id: open.trace_id,
                span_id: open.id,
                baggage: open.baggage.clone(),
            }),
            None => self.inherited.clone(),
        }
    }

    /// Opens a span named `name`, the child of `parent` (`Some`: a trace continued), or else of
    /// the current span, or else the first of a trace of its own.
    pub fn open(&mut self, name: &str, attributes: Attributes, parent: Option<Parent>) {
        let from = parent.or_else(|| self.current());
        let (trace_id, parent_id, baggage) = match from {
            Some(from) => (from.trace_id, Some(from.span_id), from.baggage),
            None => (trace_id(), None, Attributes::new()),
        };
        self.open.push(Open {
            trace_id,
            id: span_id(),
            parent: parent_id,
            name: name.to_string(),
            start_ns: now_ns(),
            started: Instant::now(),
            attributes,
            baggage,
            error: None,
            request: None,
        });
    }

    /// Opens a span that begins a trace of its own, or continues `parent` (a span another call
    /// carried, `carried`), whatever this call's current span is: a loop's turn at another call's
    /// work. It closes as any other.
    pub fn start(&mut self, name: &str, attributes: Attributes, parent: Option<Parent>) {
        let parent = parent.unwrap_or_else(|| Parent {
            trace_id: trace_id(),
            span_id: [0; 8],
            baggage: Attributes::new(),
        });
        self.open(name, attributes, Some(parent));
        if let Some(open) = self.open.last_mut().filter(|open| open.parent == Some([0; 8])) {
            open.parent = None;
        }
    }

    /// Opens a request's root span, continuing the trace its `traceparent` names, if it names one.
    pub fn open_request(&mut self, method: &str, path: &str, traceparent: Option<&str>) {
        let parent = traceparent.and_then(parse_traceparent).map(|(trace_id, span_id)| Parent {
            trace_id,
            span_id,
            baggage: Attributes::new(),
        });
        let mut attributes = Attributes::new();
        attributes.insert("http.request.method".into(), json!(method));
        attributes.insert("url.path".into(), json!(path));
        self.open("http.request", attributes, parent);
        if let Some(open) = self.open.last_mut() {
            open.request = Some(method.to_string());
        }
    }

    /// Closes the innermost span, which goes to every subscriber.
    pub fn close(&mut self) {
        if let Some(open) = self.open.pop()
            && subscribed()
        {
            publish(finished(open));
        }
    }

    /// Closes the request's root span (the outermost), with the answer's status: an error from 500.
    pub fn close_request(&mut self, status: u16) {
        while self.open.len() > 1 {
            self.fail("a span was left open when the request was answered");
            self.close();
        }
        if let Some(open) = self.open.last_mut() {
            open.attributes.insert("http.response.status_code".into(), json!(status));
            if status >= 500 && open.error.is_none() {
                open.error = Some(format!("answered {status}"));
            }
        }
        self.close();
    }

    /// Adds `attributes` to the innermost span (none open: nothing).
    pub fn set(&mut self, attributes: Attributes) {
        if let Some(open) = self.open.last_mut() {
            open.attributes.extend(attributes);
        }
    }

    /// Adds `attributes` to the trace's baggage: every span of it open now carries them, and every
    /// span opened under them, here or in what this call queues (`carried`).
    pub fn baggage(&mut self, attributes: Attributes) {
        let Some(trace) = self.open.last().map(|open| open.trace_id) else { return };
        for open in self.open.iter_mut().filter(|open| open.trace_id == trace) {
            open.baggage.extend(attributes.clone());
        }
    }

    /// Marks the innermost span as an error, saying why.
    pub fn fail(&mut self, why: &str) {
        if let Some(open) = self.open.last_mut() {
            open.error = Some(why.to_string());
        }
    }

    /// The call has ended: what it left open is closed, as an error.
    pub fn end(&mut self) {
        while !self.open.is_empty() {
            if let Some(open) = self.open.last_mut().filter(|open| open.error.is_none()) {
                open.error = Some("the call ended with it open".to_string());
            }
            self.close();
        }
    }

    /// The innermost span's trace and span ids, as hex, for the log.
    pub fn ids(&self) -> Option<(String, String)> {
        self.open.last().map(|open| (hex(&open.trace_id), hex(&open.id)))
    }
}

/// What a span says when it closes: a JSON object, as `Trace.take!` reads it.
fn finished(open: Open) -> String {
    let took = open.started.elapsed().as_nanos() as u64;
    let name = match (&open.request, open.attributes.get("http.route").and_then(Value::as_str)) {
        (Some(method), Some(route)) => format!("{method} {route}"),
        (Some(method), None) => method.clone(),
        (None, _) => open.name,
    };
    let mut merged = open.baggage;
    merged.extend(open.attributes);
    let attributes: Vec<Value> =
        merged.into_iter().map(|(key, value)| attribute(key, value)).collect();
    json!({
        "trace_id": hex(&open.trace_id),
        "span_id": hex(&open.id),
        "parent_id": open.parent.map(|id| hex(&id)).unwrap_or_default(),
        "name": name,
        "start_ns": open.start_ns,
        "end_ns": open.start_ns.saturating_add(took),
        "error": open.error.unwrap_or_default(),
        "attributes": attributes,
    })
    .to_string()
}

/// An attribute as Roc reads it: its key, its kind (`text`, `int`, `float`, `bool`, or `json` for
/// a list, an object or null) and its value as text (a `json` one written as JSON).
fn attribute(key: String, value: Value) -> Value {
    let (kind, text) = match &value {
        Value::String(text) => ("text", text.clone()),
        Value::Number(number) if number.is_i64() || number.is_u64() => ("int", number.to_string()),
        Value::Number(number) => ("float", number.to_string()),
        Value::Bool(yes) => ("bool", yes.to_string()),
        _ => ("json", value.to_string()),
    };
    json!({ "key": key, "kind": kind, "value": text })
}

// ---- Carried: a trace as text, to continue elsewhere ----

/// The current span as text, to continue its trace in another call (a job's run): its
/// `traceparent` and the trace's baggage, as JSON.
pub fn carried(parent: &Parent) -> String {
    json!({ "traceparent": traceparent(parent), "baggage": parent.baggage }).to_string()
}

/// The span `carried` wrote, if it is one.
pub fn parse_carried(text: &str) -> Option<Parent> {
    let value: Value = serde_json::from_str(text).ok()?;
    let (trace_id, span_id) = parse_traceparent(value.get("traceparent")?.as_str()?)?;
    let baggage = value.get("baggage").and_then(Value::as_object).cloned().unwrap_or_default();
    Some(Parent { trace_id, span_id, baggage })
}

/// A span as W3C Trace Context's `traceparent`: `00-<trace id>-<span id>-01`.
pub fn traceparent(parent: &Parent) -> String {
    format!("00-{}-{}-01", hex(&parent.trace_id), hex(&parent.span_id))
}

/// The trace and span a `traceparent` names, if it is one: version 00, ids neither all zero.
pub fn parse_traceparent(text: &str) -> Option<([u8; 16], [u8; 8])> {
    let parts: Vec<&str> = text.trim().split('-').collect();
    let [version, trace, span, flags] = parts.as_slice() else { return None };
    if *version != "00" || flags.len() != 2 {
        return None;
    }
    let trace_id: [u8; 16] = unhex(trace)?.try_into().ok()?;
    let span_id: [u8; 8] = unhex(span)?.try_into().ok()?;
    (trace_id != [0; 16] && span_id != [0; 8]).then_some((trace_id, span_id))
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn unhex(text: &str) -> Option<Vec<u8>> {
    if !text.len().is_multiple_of(2)
        || !text.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        return None;
    }
    (0..text.len()).step_by(2).map(|at| u8::from_str_radix(&text[at..at + 2], 16).ok()).collect()
}

fn random<const N: usize>() -> [u8; N] {
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; N];
    while bytes == [0u8; N] {
        if ring::rand::SystemRandom::new().fill(&mut bytes).is_err() {
            // No random bytes: an id from the clock, still never all zero.
            let now = now_ns().to_le_bytes();
            for (at, byte) in bytes.iter_mut().enumerate() {
                *byte = now[at % 8] ^ (at as u8 + 1);
            }
        }
    }
    bytes
}

fn trace_id() -> [u8; 16] {
    random()
}

fn span_id() -> [u8; 8] {
    random()
}

fn now_ns() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|since| since.as_nanos() as u64).unwrap_or(0)
}

// ---- Subscribers: the finished spans each exporter takes ----

/// How many finished spans a subscriber's queue keeps: the oldest go first, counted.
const KEPT: usize = 4096;

struct Subscriber {
    name: String,
    spans: VecDeque<String>,
    dropped: u64,
}

static SUBSCRIBERS: Mutex<Vec<Subscriber>> = Mutex::new(Vec::new());

/// From now on, every span that closes is kept for `name` too (subscribing again changes nothing).
pub fn subscribe(name: &str) {
    let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if !subscribers.iter().any(|each| each.name == name) {
        subscribers.push(Subscriber { name: name.to_string(), spans: VecDeque::new(), dropped: 0 });
    }
}

/// The spans that closed since `name` last took them, oldest first, and how many its queue had to
/// drop meanwhile: `{"spans":[…],"dropped":0}`. Nothing for a name that hasn't subscribed.
pub fn take(name: &str) -> String {
    let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let (spans, dropped) = match subscribers.iter_mut().find(|each| each.name == name) {
        Some(each) => (std::mem::take(&mut each.spans), std::mem::take(&mut each.dropped)),
        None => (VecDeque::new(), 0),
    };
    let listed: Vec<String> = spans.into_iter().collect();
    format!("{{\"spans\":[{}],\"dropped\":{dropped}}}", listed.join(","))
}

fn publish(span: String) {
    let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some((last, rest)) = subscribers.split_last_mut() {
        for each in rest {
            keep(each, span.clone());
        }
        keep(last, span);
    }
}

fn keep(subscriber: &mut Subscriber, span: String) {
    if subscriber.spans.len() >= KEPT {
        subscriber.spans.pop_front();
        subscriber.dropped += 1;
    }
    subscriber.spans.push_back(span);
}

/// Whether any exporter has subscribed: without one, nothing a span says is written out.
pub fn subscribed() -> bool {
    !SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).is_empty()
}

/// An object from a JSON text Roc wrote (`{}` for anything else).
pub fn attributes(text: &str) -> Attributes {
    serde_json::from_str::<Value>(text)
        .ok()
        .and_then(|value| value.as_object().cloned())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The subscribers are the process's: each test takes its turn, with every queue emptied first.
    fn alone() -> std::sync::MutexGuard<'static, ()> {
        static SERIAL: Mutex<()> = Mutex::new(());
        let guard = SERIAL.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let names: Vec<String> =
            SUBSCRIBERS.lock().unwrap().iter().map(|each| each.name.clone()).collect();
        for name in names {
            take(&name);
        }
        guard
    }

    /// An attribute's value, as text, from a span as `take` wrote it.
    fn attr(span: &Value, key: &str) -> Value {
        span["attributes"]
            .as_array()
            .unwrap()
            .iter()
            .find(|each| each["key"] == key)
            .map(|each| each["value"].clone())
            .unwrap_or(Value::Null)
    }

    fn spans_of(taken: &str) -> Vec<Value> {
        let value: Value = serde_json::from_str(taken).unwrap();
        value["spans"].as_array().unwrap().clone()
    }

    #[test]
    fn traceparent_round_trips_and_refuses_what_isnt_one() {
        let parent =
            Parent { trace_id: [0xab; 16], span_id: [0x01; 8], baggage: Attributes::new() };
        let text = traceparent(&parent);
        assert_eq!(text, "00-abababababababababababababababab-0101010101010101-01");
        assert_eq!(parse_traceparent(&text), Some(([0xab; 16], [0x01; 8])));
        assert_eq!(
            parse_traceparent("00-00000000000000000000000000000000-0101010101010101-01"),
            None
        );
        assert_eq!(
            parse_traceparent("01-abababababababababababababababab-0101010101010101-01"),
            None
        );
        assert_eq!(parse_traceparent("00-ABAB-0101010101010101-01"), None);
        assert_eq!(parse_traceparent("nonsense"), None);
    }

    #[test]
    fn carried_keeps_the_span_and_the_baggage() {
        let mut baggage = Attributes::new();
        baggage.insert("enduser.id".into(), json!("ada"));
        let parent = Parent { trace_id: [7; 16], span_id: [9; 8], baggage };
        assert_eq!(parse_carried(&carried(&parent)), Some(parent));
        assert_eq!(parse_carried(""), None);
    }

    #[test]
    fn spans_nest_carry_baggage_and_reach_every_subscriber() {
        let _alone = alone();
        subscribe("test-a");
        subscribe("test-b");
        let mut spans = Spans::default();
        spans.open_request("GET", "/items/42", None);
        spans.baggage(attributes(r#"{"enduser.id":"ada"}"#));
        spans.set(attributes(r#"{"http.route":"/items/[id]"}"#));
        spans.open("work", attributes(r#"{"n":1}"#), None);
        spans.fail("it broke");
        spans.close();
        spans.close_request(200);
        assert!(spans.ids().is_none());
        let taken = spans_of(&take("test-a"));
        let [work, request] = taken.as_slice() else { panic!("{taken:?}") };
        assert_eq!(work["name"], "work");
        assert_eq!(work["error"], "it broke");
        assert_eq!(work["parent_id"], request["span_id"]);
        assert_eq!(work["trace_id"], request["trace_id"]);
        assert_eq!(attr(work, "enduser.id"), "ada");
        assert_eq!(attr(work, "n"), "1");
        assert_eq!(request["name"], "GET /items/[id]");
        assert_eq!(request["parent_id"], "");
        assert_eq!(request["error"], "");
        assert_eq!(attr(request, "http.response.status_code"), "200");
        assert_eq!(spans_of(&take("test-b")).len(), 2);
        assert!(spans_of(&take("test-a")).is_empty());
    }

    #[test]
    fn a_request_continues_its_traceparent_and_an_isolated_call_its_caller() {
        let _alone = alone();
        subscribe("test-c");
        let mut request = Spans::default();
        request.open_request(
            "POST",
            "/order",
            Some("00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"),
        );
        let mut isolated = Spans::under(request.current());
        isolated.open("job", Attributes::new(), None);
        isolated.end();
        request.close_request(503);
        let taken = spans_of(&take("test-c"));
        let [job, root] = taken.as_slice() else { panic!("{taken:?}") };
        assert_eq!(root["trace_id"], "0af7651916cd43dd8448eb211c80319c");
        assert_eq!(root["parent_id"], "b7ad6b7169203331");
        assert_eq!(root["error"], "answered 503");
        assert_eq!(job["parent_id"], root["span_id"]);
        assert_eq!(job["error"], "the call ended with it open");
    }

    #[test]
    fn a_subscriber_that_falls_behind_keeps_the_newest() {
        let _alone = alone();
        subscribe("test-d");
        let mut spans = Spans::default();
        for _ in 0..KEPT + 3 {
            spans.open("s", Attributes::new(), None);
            spans.close();
        }
        let value: Value = serde_json::from_str(&take("test-d")).unwrap();
        assert_eq!(value["spans"].as_array().unwrap().len(), KEPT);
        assert_eq!(value["dropped"], 3);
    }
}
