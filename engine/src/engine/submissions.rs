//! Submissions (D-054, D-095, D-117 to D-124, D-138): an endpoint's actions and the forms the engine
//! sends, their answers and redirects, and the page's reads read again after them (`revalidate`);
//! optimistic values (`create_optimistic!`, D-054) and optimistic stores' guesses
//! (`create_optimistic_store!`, D-181), held by their transition until its submissions are done; what
//! runs as a submission is sent (`on_submit!`, D-266), whose guesses that submission alone holds. A
//! part of the engine (a module of engine.rs): it reads and writes the
//! engine's state as engine.rs does.

use super::*;

impl Engine {
    /// The open transition, if any, joined by a submission being sent: it waits for its answer.
    fn join_transition(&mut self) -> Option<u64> {
        let id = self.transition?;
        let open = self.transitions.get_mut(&id)?;
        open.pending += 1;
        open.sent = true;
        Some(id)
    }

    /// A submission's request, sent once the engine is let go of (`send`).
    fn send(&mut self, key: &str, entry: u64, sent: Sent) {
        let request = self.id();
        self.asked.insert(request, Asked::Submission { key: key.to_string(), id: entry });
        let full = self.under(sent.url.as_deref().unwrap_or(key));
        self.outbox.push((request, sent.method, full, sent.headers, sent.body));
    }
}

/// A submission refused, or with no answer, that nothing on the page reads (D-095): no computation
/// reads its endpoint's submissions (its action's `error!`, `refused!` and the rest), so nothing shows
/// it, and the log says so, as the browser's console does. An action nothing is read of (D-249) sends its forms as the runtime's, and still has nothing to show their refusals.
pub(super) fn unread(key: &str, status: u16, why: &str) {
    if with(|engine| !engine.observers_of(&Source::Submission(key.to_string())).is_empty()) {
        return;
    }
    let what = if status == 0 {
        format!("had no answer ({why})")
    } else {
        format!("was refused ({status}: {why})")
    };
    log(
        Level::Warn,
        &format!(
            "rocx: a submission to {key} {what}, and nothing on the page reads it: its action's error! or refused! (use_action!) shows it"
        ),
    );
}

fn submission_json(entry: &Submission, listed: bool) -> String {
    // serde_json's order: its keys sorted.
    let mut out = String::from("{\"body\":");
    json::quote(&entry.body, &mut out);
    out.push_str(&format!(",\"emptied\":{}", entry.emptied));
    if listed {
        out.push_str(&format!(",\"id\":{}", entry.id));
    }
    out.push_str(",\"input\":");
    json::quote(&entry.input, &mut out);
    out.push_str(&format!(",\"json\":{},\"state\":", entry.json));
    json::quote(entry.state.name(), &mut out);
    out.push_str(&format!(",\"status\":{}}}", entry.status));
    out
}

/// `use_action!` (D-118, D-249, D-264): a form posting to the
/// endpoint is sent as the runtime's while what called it is there; called where nothing is (no
/// component, no effect), for good.
pub fn action(url: String) {
    with(|engine| {
        engine.touch(false);
        *engine.actions.entry(url.clone()).or_default() += 1;
        let _ = engine.push_cleanup(Cleanup::Action(url));
    });
}

pub fn submission(url: String, all: bool) -> String {
    with(|engine| {
        engine.touch(true);
        engine.track(Source::Submission(url.clone()));
        let source = engine.submissions.entry(url).or_default();
        if all {
            if source.list.is_empty() && !source.cleared {
                return String::new();
            }
            let list: Vec<String> =
                source.list.iter().map(|entry| submission_json(entry, true)).collect();
            return format!("{{\"cleared\":{},\"list\":[{}]}}", source.cleared, list.join(","));
        }
        if source.cleared {
            return submission_json(
                &Submission {
                    id: 0,
                    state: SubmissionState::Cleared,
                    input: String::new(),
                    json: false,
                    status: 0,
                    body: String::new(),
                    emptied: false,
                    sent: Sent::default(),
                    plain: false,
                    form: None,
                    navigations: 0,
                },
                false,
            );
        }
        source.list.last().map(|entry| submission_json(entry, false)).unwrap_or_default()
    })
}

/// `Action.clear!` (Solid's `clear`), from a handler: the latest submission as the handler sees
/// it goes once it is done, so one it sends after (`send!`) stays (D-249).
pub fn submission_clear(url: String) {
    let seen =
        with(|engine| engine.submissions.get(&url).map(Submissions::seen).unwrap_or_default());
    later(Write::Cleared(url, seen));
}

/// What a handler saw of an endpoint's submissions when it called `clear!`: the latest (none when
/// it was cleared already), and the newest there was.
#[derive(Clone, Copy, Default)]
pub(super) struct Seen {
    latest: Option<u64>,
    newest: Option<u64>,
}

impl Submissions {
    fn seen(&self) -> Seen {
        let newest = self.list.last().map(|entry| entry.id);
        Seen { latest: if self.cleared { None } else { newest }, newest }
    }

    /// `clear!`, once its handler is done: the latest it saw gone, and none the latest until one
    /// sent after it, which stays the latest (ids only grow).
    pub(super) fn clear(&mut self, seen: Seen) {
        if let Some(latest) = seen.latest {
            self.list.retain(|entry| entry.id != latest);
        }
        self.cleared = !self.list.iter().any(|entry| Some(entry.id) > seen.newest);
    }
}

pub fn submission_drop(url: String, id: u64) {
    later(Write::Dropped(url, id));
}

/// An action's `send!`, from a handler: sent once it is done.
pub fn submit(
    method: String,
    url: String,
    content_type: String,
    body: String,
    input: String,
) -> Result<(), String> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Submit { method, url, content_type, body, input });
            Ok(())
        }
        None => Err(format!(
            "the action to {url} sends (send!) from a handler (an event, a timer, an effect's apply), not while computing"
        )),
    })
}

/// An action's request: its body as `content_type` says (`Endpoint.to_request!`'s: JSON, or a
/// checked endpoint's form fields, D-249), none for a GET or a HEAD.
pub(super) fn send_action(method: &str, url: &str, content_type: &str, body: &str, input: &str) {
    // An arg naming a picked file (D-054's `fileOf`, D-139): sent as a form with files.
    let with_files = match content_type {
        "application/json" => files_form(body),
        "application/x-www-form-urlencoded" => files_of_fields(body),
        _ => None,
    };
    if let Some((content_type, form)) = with_files {
        send_submission(
            url,
            None,
            method,
            vec![("content-type".to_string(), content_type)],
            &form,
            input,
            true,
            false,
            None,
        );
        return;
    }
    let headers = if method == "GET" || method == "HEAD" || content_type.is_empty() {
        Vec::new()
    } else {
        vec![("content-type".to_string(), content_type.to_string())]
    };
    send_submission(url, None, method, headers, body, input, true, false, None);
}

/// An action's JSON as a form with files, if a top-level field of it
/// holds the URL of a file a file input was given (or a list of them): each such file a part of
/// that field's name, the other fields as a form's (text as it is, a number or a flag as written, a
/// list as its items, null left out).
fn files_form(json: &str) -> Option<(String, String)> {
    if !FILES {
        return None;
    }
    let arg = json::parse(json)?;
    let Value::Object(fields) = &arg else { return None };
    let platform = platform();
    let file = |value: &Value| value.as_str().and_then(|url| platform.file(url));
    let holds = fields.iter().any(|(_, value)| {
        file(value).is_some()
            || value.as_array().is_some_and(|items| {
                !items.is_empty() && items.iter().all(|item| file(item).is_some())
            })
    });
    if !holds {
        return None;
    }
    let mut parts = Vec::new();
    for (name, value) in fields {
        let items: Vec<&Value> = match value.as_array() {
            Some(items) => items.iter().collect(),
            None => vec![value],
        };
        for item in items {
            if let Some(found) = file(item) {
                parts.push((name.to_string(), Part::File(found)));
            } else if item.is_null() {
                continue;
            } else {
                let text = match item {
                    Value::String(text) => text.to_string(),
                    Value::Bool(flag) => flag.to_string(),
                    Value::Number(json::Number::Whole(n)) => n.to_string(),
                    Value::Number(json::Number::Negative(n)) => n.to_string(),
                    Value::Number(json::Number::Fraction(n)) => n.to_string(),
                    _ => return None,
                };
                parts.push((name.to_string(), Part::Text(text)));
            }
        }
    }
    Some(forms::multipart(&parts, &forms::boundary(platform.epoch_nanos())))
}

/// A checked endpoint's arg, written as its form's fields (D-249), as a form with files, if a field
/// holds the URL of a file the page has: that field a part with the file, the others as they are,
/// in their order.
fn files_of_fields(body: &str) -> Option<(String, String)> {
    if !FILES {
        return None;
    }
    let platform = platform();
    let parts: Vec<(String, Part)> = body
        .split('&')
        .filter(|pair| !pair.is_empty())
        .map(|pair| {
            let (name, value) = pair.split_once('=').unwrap_or((pair, ""));
            let (name, value) = (crate::url::decode(name, true), crate::url::decode(value, true));
            match platform.file(&value) {
                Some(found) => (name, Part::File(found)),
                None => (name, Part::Text(value)),
            }
        })
        .collect();
    if !parts.iter().any(|(_, part)| matches!(part, Part::File(_))) {
        return None;
    }
    Some(forms::multipart(&parts, &forms::boundary(platform.epoch_nanos())))
}

/// `Router.app!`'s route table (D-040): its pages (which a link may navigate to, D-138), and the paths
/// of the app's endpoints that take a POST (D-095).
pub fn app(routes: &str) {
    let table = json::parse(routes);
    let posts = table
        .as_ref()
        .and_then(|table| table.get("posts").cloned())
        .and_then(Value::into_strings)
        .unwrap_or_default();
    let pages = table.as_ref().map(crate::nav::pages_of).unwrap_or_default();
    let (trees, tree) = table.as_ref().map(crate::nav::trees_of).unwrap_or_default();
    with(|engine| {
        engine.posts = posts;
        // A table that lists no pages (a paged root's, D-226: the document names the page) is no
        // table of pages: any path of the root's tree may be one.
        engine.nav.has_table = table.as_ref().is_some_and(|table| table.get("pages").is_some());
        engine.nav.pages = pages;
        engine.nav.trees = trees;
        engine.nav.tree = tree;
    });
}

/// Whether one of the app's endpoints that take a POST is at an action's path (its query and hash
/// left out; a path from the root, as `Endpoint.url_of` writes one), each `[param]` of its path any
/// one segment.
fn posted_to(posts: &[String], action: &str) -> bool {
    let path = action.split(['?', '#']).next().unwrap_or("");
    if !path.starts_with('/') {
        return false;
    }
    // Its segments decoded: a path that can't be is no endpoint's.
    let Some(segments) = crate::nav::segments(path) else { return false };
    posts.iter().any(|post| {
        let parts: Vec<&str> = post.split('/').filter(|part| !part.is_empty()).collect();
        parts.len() == segments.len()
            && parts.iter().zip(&segments).all(|(part, segment)| {
                (part.len() > 2 && part.starts_with('[') && part.ends_with(']')) || part == segment
            })
    })
}

/// The endpoint a form posting to `action` (a path from the app's root, with its query) is sent to
/// (D-095): one a component asks for by that URL, or by its URL with fields after it (a query
/// given ahead of time, the longest), or else one of the app's that takes a POST, kept by its
/// path (its query is fields); `None` for the browser's.
fn form_key(actions: &HashMap<String, u32>, posts: &[String], action: &str) -> Option<String> {
    if actions.contains_key(action) {
        return Some(action.to_string());
    }
    actions
        .keys()
        .filter(|known| {
            action.starts_with(&format!("{known}?")) || action.starts_with(&format!("{known}&"))
        })
        .max_by_key(|known| known.len())
        .cloned()
        .or_else(|| {
            posted_to(posts, action)
                .then(|| action.split(['?', '#']).next().unwrap_or("").to_string())
        })
}

/// A form submitted (`submitted`): its named fields (and its button's, if it has a name),
/// URL-encoded. One posting to one of the app's endpoints (D-095), or to one a component reads the
/// submission of (with fields in its URL's query too), is sent by the host: as the runtime's if a component reads
/// it, else as a plain form (D-118). Any other is the browser's, which a phone does as a navigation
/// (D-138): a GET form goes to its URL with its fields as the query, a POST's answer (its redirect
/// followed) is the page the app goes to.
pub(super) fn submitted(form: NodeId, submitter: Option<NodeId>) -> bool {
    let found = with(|engine| {
        let of = |name: &str, attribute: &str| {
            submitter
                .and_then(|button| engine.dom.attr(button, attribute))
                .or_else(|| engine.dom.attr(form, name))
                .unwrap_or("")
                .to_string()
        };
        let method = of("method", "formmethod").to_ascii_lowercase();
        let action = of("action", "formaction");
        let action = if action.is_empty() { engine.path.clone() } else { action };
        // Each named field's value, in order (a file input's files, D-139): the form's own, inside it
        // or naming it (`form="…"`) elsewhere.
        let mut parts: Vec<(String, Part)> = Vec::new();
        for node in forms::elements(&engine.dom, form) {
            let tag = engine.dom.tag(node).unwrap_or("");
            if matches!(tag, "input" | "textarea" | "select")
                && let Some(name) = engine.dom.attr(node, "name")
                && engine.dom.attr(node, "disabled").is_none()
            {
                let kind = engine.dom.attr(node, "type").unwrap_or("").to_ascii_lowercase();
                let checkable = matches!(kind.as_str(), "checkbox" | "radio");
                let checked = engine
                    .values
                    .get(&node)
                    .map(|now| now == "true")
                    .unwrap_or_else(|| engine.dom.attr(node, "checked").is_some());
                if kind == "file" {
                    if FILES {
                        for file in engine.platform.files(node) {
                            parts.push((name.to_string(), Part::File(file)));
                        }
                    }
                } else if !(checkable && !checked)
                    && !matches!(kind.as_str(), "submit" | "button" | "reset" | "image")
                {
                    let value = if checkable {
                        engine.dom.attr(node, "value").unwrap_or("on").to_string()
                    } else {
                        forms::value_of(&engine.dom, &engine.values, node)
                    };
                    parts.push((name.to_string(), Part::Text(value)));
                }
            }
        }
        if let Some(button) = submitter
            && let Some(name) = engine.dom.attr(button, "name")
        {
            parts.push((
                name.to_string(),
                Part::Text(engine.dom.attr(button, "value").unwrap_or("").to_string()),
            ));
        }
        // As URL-encoded fields (a file by its name, as a browser's URL-encoded form sends one).
        let fields = parts
            .iter()
            .map(|(name, part)| match part {
                Part::Text(value) => format!("{}={}", encode(name), encode(value)),
                Part::File(file) => format!("{}={}", encode(name), encode(&file.name)),
            })
            .collect::<Vec<_>>()
            .join("&");
        if method != "post" {
            return Some(Submitted::Get(action, fields));
        }
        // Its endpoint: one a component asks for (by its URL, or its URL with fields after it), or
        // one of the app's that takes a POST.
        let key = form_key(&engine.actions, &engine.posts, &action);
        let reload =
            [submitter, Some(form)].into_iter().flatten().any(|node| reloads(&engine.dom, node));
        let enctype = of("enctype", "formenctype").to_ascii_lowercase();
        // A form with files (D-054, D-139): its fields and files as `multipart/form-data`.
        let (content_type, body) = if FILES && enctype == "multipart/form-data" {
            forms::multipart(&parts, &forms::boundary(engine.platform.epoch_nanos()))
        } else {
            ("application/x-www-form-urlencoded".to_string(), fields.clone())
        };
        match key {
            Some(key) if !reload && enctype != "text/plain" => {
                let query = action
                    .split_once('?')
                    .map(|(_, query)| query.split('#').next().unwrap_or("").to_string())
                    .unwrap_or_default();
                let input = [query, fields.clone()]
                    .into_iter()
                    .filter(|part| !part.is_empty())
                    .collect::<Vec<_>>()
                    .join("&");
                let plain = !engine.actions.contains_key(&key);
                Some(Submitted::Endpoint { key, url: action, body, content_type, input, plain })
            }
            _ => Some(Submitted::Document(action, body, content_type)),
        }
    });
    enum Submitted {
        Get(String, String),
        Endpoint {
            key: String,
            url: String,
            body: String,
            content_type: String,
            input: String,
            plain: bool,
        },
        Document(String, String, String),
    }
    match found {
        Some(Submitted::Endpoint { key, url, body, content_type, input, plain }) => {
            let url = (url != key).then_some(url);
            send_submission(
                &key,
                url,
                "POST",
                vec![("content-type".into(), content_type)],
                &body,
                &input,
                false,
                plain,
                Some(form),
            );
            true
        }
        Some(Submitted::Get(action, fields)) => {
            let path = action.split(['?', '#']).next().unwrap_or("");
            let to = if fields.is_empty() { path.to_string() } else { format!("{path}?{fields}") };
            // A browser loads a GET to elsewhere itself.
            if !defaults() && !crate::nav::is_ours(&to) {
                return false;
            }
            crate::nav::navigate(&to, crate::nav::Options { scroll: true, ..Default::default() });
            true
        }
        // A browser posts a document's form itself (its answer loaded as the page).
        Some(Submitted::Document(..)) if !defaults() => false,
        Some(Submitted::Document(action, body, content_type)) => {
            crate::nav::post(
                &action,
                crate::nav::Form { method: "POST".into(), body, content_type },
            );
            true
        }
        None => false,
    }
}

/// Whether the app says a link or form is the browser's (`data-rocx-reload` on it or above it, but
/// not `"off"`: D-124). A phone has no browser to load it, so it is navigated to all the same.
fn reloads(dom: &Dom, node: NodeId) -> bool {
    let mut at = Some(node);
    while let Some(node) = at {
        if let Some(marked) = dom.attr(node, "data-rocx-reload") {
            return marked != "off";
        }
        at = dom.nodes.get(node).and_then(|node| node.parent());
    }
    false
}

fn encode(text: &str) -> String {
    let mut out = String::new();
    for byte in text.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'*' => {
                out.push(byte as char)
            }
            b' ' => out.push('+'),
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

/// Sends a submission (`submit`): a new one in its endpoint's list, pending until it is answered.
/// A form nothing on the page reads (`plain`) goes as the browser would post it (D-118: `accept:
/// text/html` and `x-rocx-in-place`), answered as a plain form, its redirect followed in place.
#[allow(
    clippy::too_many_arguments,
    reason = "a submission's parts, as its three callers have them"
)]
fn send_submission(
    key: &str,
    url: Option<String>,
    method: &str,
    mut headers: Vec<(String, String)>,
    body: &str,
    input: &str,
    json: bool,
    plain: bool,
    form: Option<NodeId>,
) {
    if plain {
        headers.push(("accept".into(), "text/html,application/xhtml+xml,*/*;q=0.8".into()));
        headers.push(("x-rocx-in-place".into(), "1".into()));
    } else {
        headers.push(("accept".into(), "application/json".into()));
        headers.push(("x-rocx-submission".into(), "1".into()));
    }
    let sent = Sent {
        method: method.to_string(),
        url,
        headers,
        body: if method == "GET" || method == "HEAD" { String::new() } else { body.to_string() },
    };
    let entry = with(|engine| Submission {
        id: engine.id(),
        state: SubmissionState::Pending,
        input: input.to_string(),
        json,
        status: 0,
        body: String::new(),
        sent,
        plain,
        form,
        emptied: false,
        navigations: engine.nav.navigations,
    });
    guess(key, &entry);
    with(|engine| {
        let (id, sent) = (entry.id, entry.sent.clone());
        let source = engine.submissions.entry(key.to_string()).or_default();
        source.list.push(entry);
        source.cleared = false;
        engine.submissions_changed(key);
        engine.send(key, id, sent);
    });
}

/// Sends a submission again (`retry!`, D-054), by its id (0: the latest), with what it sent:
/// pending again, its answer to come. One on its way, or forgotten, isn't. It is out of its list
/// while its hooks run (`guess`), so they see the list as a new submission's do, and one that
/// clears what came before (`clear!`) doesn't clear it.
pub(super) fn retry_submission(key: &str, id: u64) {
    let found = with(|engine| {
        let navigations = engine.nav.navigations;
        let source = engine.submissions.get_mut(key)?;
        let at = if id == 0 {
            if source.cleared {
                return None;
            }
            source.list.len().checked_sub(1)?
        } else {
            source.list.iter().position(|entry| entry.id == id)?
        };
        if source.list[at].state == SubmissionState::Pending {
            return None;
        }
        let mut entry = source.list.remove(at);
        entry.state = SubmissionState::Pending;
        entry.status = 0;
        entry.body.clear();
        entry.emptied = false;
        entry.navigations = navigations;
        Some((entry, source.cleared))
    });
    let Some((entry, cleared)) = found else { return };
    guess(key, &entry);
    with(|engine| {
        let (id, sent) = (entry.id, entry.sent.clone());
        let source = engine.submissions.entry(key.to_string()).or_default();
        let at = source.list.partition_point(|each| each.id < id);
        source.list.insert(at, entry);
        source.cleared = cleared;
        engine.submissions_changed(key);
        engine.send(key, id, sent);
    });
}

/// `Action.on_submit!` (D-266): `runner` runs, as a handler, as each submission to `url` is sent,
/// while what called it is there. Outside a component or a computation nothing would own it.
pub fn on_submit(url: String, runner: Callable) -> Result<(), Callable> {
    with(|engine| {
        engine.touch(false);
        let Some(Current::Comp(owner)) = engine.current else { return Err(runner) };
        if engine.comps.get(&owner).is_none_or(|comp| comp.making.is_none()) {
            return Err(runner);
        }
        let hook = Hook {
            id: engine.id(),
            url,
            runner: engine.keep(runner),
            scope: engine.current_scope(),
            owner,
        };
        let id = hook.id;
        engine.submit_hooks.push(hook);
        let _ = engine.push_cleanup(Cleanup::Hook(id));
        Ok(())
    })
}

/// A submission about to be sent: it joins the open transition of the handler that sends it, if
/// any, and its endpoint's hooks (`on_submit`) run, given it as the latest submission is given
/// (`submission_json`), their optimistic writes held by a transition of its own. Whoever sent it (a
/// handler, a form, `retry!`), those writes show at once and go as it is answered.
fn guess(key: &str, entry: &Submission) {
    let (hooks, own) = with(|engine| {
        let hooks: Vec<(u64, Scope, u64)> = engine
            .submit_hooks
            .iter()
            .filter(|hook| hook.url == key)
            .map(|hook| (hook.runner, hook.scope.clone(), hook.owner))
            .collect();
        let own = (!hooks.is_empty()).then(|| {
            let own = engine.id();
            let open = Transition { pending: 1, sent: true, ..Default::default() };
            engine.transitions.insert(own, open);
            own
        });
        let holds: Vec<u64> = engine.join_transition().into_iter().chain(own).collect();
        if !holds.is_empty() {
            engine.holds.insert(entry.id, holds);
        }
        (hooks, own)
    });
    for (runner, scope, owner) in hooks {
        handle_held(runner, submission_json(entry, false), scope, Some(owner), own);
    }
}

pub(super) fn submission_done(key: &str, id: u64, status: u16, body: String) {
    submission_ended(key, id, status, body, false);
}

/// As `submission_done`, saying whether its form is emptied (`emptied`, D-122) as it ends, so what
/// reads it hears both at once.
fn submission_ended(key: &str, id: u64, status: u16, body: String, emptied: bool) {
    let ended = with(|engine| {
        if let Some(entry) = engine
            .submissions
            .get_mut(key)
            .and_then(|source| source.list.iter_mut().find(|entry| entry.id == id))
        {
            entry.state = SubmissionState::Done;
            entry.status = status;
            entry.body = body;
            entry.emptied = emptied;
            engine.submissions_changed(key);
        }
        // Forgotten or not, it is answered: the last of a transition's submissions undoes its
        // optimistic writes.
        let mut ended = Vec::new();
        for transition in engine.holds.remove(&id).unwrap_or_default() {
            let Some(open) = engine.transitions.get_mut(&transition) else { continue };
            open.pending = open.pending.saturating_sub(1);
            if open.pending == 0 && engine.transition != Some(transition) {
                ended.push(transition);
            }
        }
        ended
    });
    for transition in ended {
        end_transition(transition);
    }
}

/// Reads the page's reads again (Solid Router revalidating after an action), then the submission,
/// if any, is done: every computation that read a GET from the server asks it again, its last
/// value shown meanwhile. With `keys` (`Router.revalidate!`'s, or an answer's
/// `x-rocx-revalidate`, D-054), only the reads of a GET whose URL is one, or begins with one and a
/// `/` or a `?` (`revalidate`).
pub(super) fn revalidate(then: Finish, keys: Option<Vec<String>>, among: Option<Vec<u64>>) {
    let named = |call: &str| {
        let Some(rest) = call.strip_prefix("GET ") else { return false };
        let Some(keys) = &keys else { return true };
        let url = rest.split('\n').next().unwrap_or(rest);
        keys.iter().any(|wanted| {
            url == wanted
                || url.starts_with(&format!("{wanted}/"))
                || url.starts_with(&format!("{wanted}?"))
        })
    };
    let targets = with(|engine| {
        let targets: Vec<u64> = engine
            .readers
            .iter()
            .copied()
            .filter(|id| {
                among.as_ref().is_none_or(|among| among.contains(id))
                    && engine.comps.get(id).is_some_and(|comp| {
                        !comp.disposed && comp.rare().calls.keys().any(|call| named(call))
                    })
            })
            .collect();
        if targets.is_empty() {
            return targets;
        }
        let at = engine.id();
        engine.revalidations.insert(at, Revalidation { left: targets.len(), then: then.clone() });
        for target in &targets {
            if let Some(comp) = engine.comp(*target) {
                comp.rare_mut().revalidating.push(at);
            }
        }
        targets
    });
    if targets.is_empty() {
        finished(then);
        return;
    }
    for target in targets {
        refresh(target);
    }
}

/// A revalidation's reads are in: what it does then.
fn finished(then: Finish) {
    match then {
        Finish::Nothing => {}
        Finish::Result { key, entry, status, body } => {
            let form = with(|engine| {
                engine
                    .submissions
                    .get(&key)
                    .and_then(|source| source.list.iter().find(|each| each.id == entry))
                    .and_then(|each| each.form)
            });
            let empties = empties(form);
            submission_ended(&key, entry, status, body, empties);
            if empties {
                emptied(form);
            }
        }
        Finish::Redirected { key, entry, plain } => {
            let form = with(|engine| {
                engine
                    .submissions
                    .get(&key)
                    .and_then(|source| source.list.iter().find(|each| each.id == entry))
                    .and_then(|each| each.form)
            });
            // Succeeded: its form empty again, unless the page it came back to says it was refused.
            let refused = plain
                && with(|engine| {
                    json::parse(&engine.nav.flash)
                        .and_then(|flash| flash.get("status").and_then(Value::as_u64))
                        .unwrap_or(0)
                        >= 400
                });
            let empties = !refused && empties(form);
            submission_ended(&key, entry, 200, String::new(), empties);
            if empties {
                emptied(form);
            }
            if plain {
                with(|engine| {
                    if let Some(source) = engine.submissions.get_mut(&key) {
                        source.list.retain(|each| each.id != entry);
                    }
                    engine.submissions_changed(&key);
                });
            }
        }
    }
}

/// Whether a form the host sent is emptied once it succeeded (D-122): one on the screen, not marked
/// `data-rocx-keep` (on it or above it).
fn empties(form: Option<NodeId>) -> bool {
    let Some(form) = form else { return false };
    with(|engine| {
        if !engine.dom.connected(form) {
            return false;
        }
        let mut at = Some(form);
        while let Some(node) = at {
            if engine.dom.attr(node, "data-rocx-keep").is_some() {
                return false;
            }
            at = engine.dom.nodes.get(node).and_then(|node| node.parent());
        }
        true
    })
}

/// A form the host sent, emptied once it succeeded (`empties`, D-122), as `form.reset()` does: what
/// was typed in its fields (`forms::elements`) forgotten, so each shows its `value` again.
fn emptied(form: Option<NodeId>) {
    let Some(form) = form else { return };
    with(|engine| {
        for node in forms::elements(&engine.dom, form) {
            engine.values.remove(&node);
        }
    });
    // A front end whose fields hold what was typed (a browser's): `form.reset()`.
    platform().reset_form(form);
}

/// A plain form's refusal, shown where `node` is (`failAround`, D-121): the nearest `<Errored>`
/// around it shows its fallback, given it as `Errored.Failure`'s `Refused` (the lines
/// `Errored.wire` writes, D-231: `refused`, the method, the status, the URL, then why); with none,
/// the log says so, as text.
pub(super) fn fail_around(node: Option<NodeId>, url: &str, status: u16, why: &str) {
    let problem = refused("POST", url, status, why);
    let nearest = with(|engine| {
        let node = node?;
        let mut best: Option<(u64, usize)> = None;
        for (&id, boundary) in &engine.boundaries {
            if boundary.failed.is_some() || !engine.dom.connected(boundary.range.start) {
                continue;
            }
            // Inside: the node is among the range's (its depth below the range's parent says how near).
            let inside = engine.dom.inside(boundary.range);
            let mut depth = 0;
            let mut at = Some(node);
            let mut found = false;
            while let Some(each) = at {
                if inside.contains(&each) {
                    found = true;
                    break;
                }
                depth += 1;
                at = engine.dom.nodes.get(each).and_then(|each| each.parent());
            }
            if found && best.is_none_or(|(_, nearest)| depth < nearest) {
                best = Some((id, depth));
            }
        }
        best.map(|(id, _)| id)
    });
    match nearest {
        Some(boundary) => errored_fail(boundary, problem, None),
        None => log(
            Level::Error,
            &format!(
                "rocx: POST {url}: {status}: {why}, and no <Errored> on the page is around the form to show it"
            ),
        ),
    }
}

/// A refusal as `Errored.wire` writes it (D-231), for `Errored.of` to read: `refused`, the method,
/// the status and the URL a line each, then why, which may go on over more lines.
fn refused(method: &str, url: &str, status: u16, why: &str) -> String {
    format!("refused\n{method}\n{status}\n{url}\n{why}")
}

/// A submission answered with a redirect (`sendSubmission`, D-138): where it goes is where the app
/// goes, unless the visitor went elsewhere since it was sent; then what the navigation kept reads
/// again (`submission_redirected`).
pub(super) fn submission_redirect(key: &str, entry: u64, to: String, keys: Option<Vec<String>>) {
    let (sent_at, plain, navigations, before) = with(|engine| {
        let found = engine
            .submissions
            .get(key)
            .and_then(|source| source.list.iter().find(|each| each.id == entry));
        (
            found.map(|each| each.navigations),
            found.is_some_and(|each| each.plain),
            engine.nav.navigations,
            engine.readers.iter().copied().collect::<Vec<u64>>(),
        )
    });
    if sent_at == Some(navigations) {
        crate::nav::follow(
            &to,
            crate::nav::After { key: key.to_string(), entry, plain, keys, before },
        );
    } else {
        finished(Finish::Redirected { key: key.to_string(), entry, plain });
    }
}

/// A submission's redirect followed (`nav::follow`, once its page is in): what the page had read
/// before and the navigation didn't read again from its document reads from the server (D-117),
/// every read or the answer's `x-rocx-revalidate` keys; then the submission is done.
pub(crate) fn submission_redirected(
    key: &str,
    entry: u64,
    plain: bool,
    keys: Option<Vec<String>>,
    rest: Vec<u64>,
) {
    revalidate(Finish::Redirected { key: key.to_string(), entry, plain }, keys, Some(rest));
}

// ---- Optimistic values (`create_optimistic!`, D-054) and stores (`create_optimistic_store!`, D-181) ----

/// An optimistic write: the signal shows it, held (with its value before any, `base`) until its
/// transition ends, and every other that wrote the signal too; the latest held shows (`hold`).
pub(super) fn hold(signal: u64, value: Callable) {
    with(|engine| {
        let Some(transition) = engine.transition else {
            roc::release(value);
            return;
        };
        let Some(slot) = engine.signals.get_mut(&signal) else {
            roc::release(value);
            return;
        };
        let shown = core::mem::replace(slot, value);
        match engine.held.get_mut(&signal) {
            // `shown` is the latest write, still held.
            Some(held) => held.writes.push((value, transition)),
            None => {
                engine.held.insert(signal, Held { base: shown, writes: vec![(value, transition)] });
            }
        }
        if let Some(open) = engine.transitions.get_mut(&transition)
            && !open.signals.contains(&signal)
        {
            open.signals.push(signal);
        }
        engine.schedule_observers(&Source::Signal(signal));
    });
}

/// An optimistic store's write (D-181): a guess, a function Roc applies to the store's source, after
/// the guesses before it, each time the store is read. Held by the handler's transition, after the
/// store's other guesses, until that transition ends; the store's readers are told now.
pub(super) fn hold_guess(store: u64, value: Callable) {
    with(|engine| {
        let Some(transition) = engine.transition.filter(|_| engine.signals.contains_key(&store))
        else {
            roc::release(value);
            return;
        };
        engine.guesses.entry(store).or_default().push((value, transition));
        if let Some(open) = engine.transitions.get_mut(&transition)
            && !open.stores.contains(&store)
        {
            open.stores.push(store);
        }
        engine.schedule_observers(&Source::Signal(store));
    });
}

/// A transition is over: each signal it wrote shows its value before the writes again, unless
/// another transition still open wrote it too. Writes to one value from several transitions are one
/// guess (Solid 2.0 entangles them, its RULES-DERIVED's D-33): the latest shows until the last of
/// them ends, so a later write, which may have been made from an earlier one, never gives way to
/// the earlier one alone (`endTransition`). Each store it guessed in lets go of its guesses, and
/// only those: a store's guess is a function applied again to what is there, so the others still
/// held apply to the source without it (D-181).
pub(super) fn end_transition(transition: u64) {
    with(|engine| {
        let Some(open) = engine.transitions.remove(&transition) else { return };
        if engine.transition == Some(transition) {
            engine.transition = None;
        }
        for signal in open.signals {
            let entangled = engine.held.get(&signal).is_some_and(|held| {
                held.writes.iter().any(|(_, of)| engine.transitions.contains_key(of))
            });
            if entangled {
                continue;
            }
            // Gone with its part: its writes were let go of then.
            let Some(held) = engine.held.remove(&signal) else { continue };
            // The signal holds the latest write, one of these: it is let go of with them.
            for (write, _) in held.writes {
                roc::release(write);
            }
            engine.signals.insert(signal, held.base);
            engine.schedule_observers(&Source::Signal(signal));
        }
        for store in open.stores {
            // Gone with its part: its guesses were let go of then.
            let Some(writes) = engine.guesses.get_mut(&store) else { continue };
            let (ended, kept): (Vec<_>, Vec<_>) =
                core::mem::take(writes).into_iter().partition(|(_, of)| *of == transition);
            for (write, _) in ended {
                roc::release(write);
            }
            if kept.is_empty() {
                engine.guesses.remove(&store);
            } else {
                *writes = kept;
            }
            engine.schedule_observers(&Source::Signal(store));
        }
    });
}

pub(super) fn revalidated(id: u64) {
    let done = with(|engine| {
        let waiting = engine
            .comps
            .get_mut(&id)
            .and_then(|comp| comp.rare.as_mut())
            .map(|rare| core::mem::take(&mut rare.revalidating))
            .unwrap_or_default();
        let mut done = Vec::new();
        for at in waiting {
            if let Some(revalidation) = engine.revalidations.get_mut(&at) {
                revalidation.left -= 1;
                if revalidation.left == 0 {
                    done.push(engine.revalidations.remove(&at).expect("it is there"));
                }
            }
        }
        done
    });
    for revalidation in done {
        finished(revalidation.then);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clear_forgets_the_latest_its_handler_saw() {
        let entry = |id| Submission {
            id,
            state: SubmissionState::Done,
            input: String::new(),
            json: false,
            status: 200,
            body: String::new(),
            sent: Sent::default(),
            plain: false,
            form: None,
            emptied: false,
            navigations: 0,
        };
        let ids =
            |source: &Submissions| source.list.iter().map(|entry| entry.id).collect::<Vec<_>>();
        let mut source = Submissions { list: vec![entry(1), entry(2)], cleared: false };
        // A handler clears, then sends an action, whose submission is in before the clear is
        // applied: the one it saw goes, and the action's is the latest.
        let seen = source.seen();
        source.list.push(entry(3));
        source.clear(seen);
        assert_eq!((ids(&source), source.cleared), (vec![1, 3], false));
        // Nothing sent after: none is the latest, as before.
        let seen = source.seen();
        source.clear(seen);
        assert_eq!((ids(&source), source.cleared), (vec![1], true));
        // Cleared again: what is left stays.
        let seen = source.seen();
        source.clear(seen);
        assert_eq!((ids(&source), source.cleared), (vec![1], true));
        // With none at all: none still, and the flash forgotten (`cleared`).
        let mut none = Submissions::default();
        let seen = none.seen();
        none.clear(seen);
        assert!(none.list.is_empty() && none.cleared);
    }

    #[test]
    fn a_form_is_an_endpoints_by_its_path() {
        let posts = vec!["/members/join".to_string(), "/lists/[id]".to_string(), "/".to_string()];
        for (action, sent) in [
            ("/members/join", true),
            ("/members/join?then=%2F", true),
            ("/lists/7", true),
            ("/lists/7/tasks", false),
            ("/lists", false),
            ("/", true),
            ("/sign-out", false),
            ("", false),
            ("lists/7", false),
        ] {
            assert_eq!(posted_to(&posts, action), sent, "{action:?}");
        }
        assert!(!posted_to(&[], "/members/join"), "no route table: no endpoint");
    }

    /// Which forms the engine sends (D-095), each case once a browser test's
    /// (web/test/navigation.test.mjs). The page's URL for a form with no
    /// action, another site's URL and the site's base are the page side's (engine.js writes the app's
    /// paths under the base and reads them back), so the engine sees a path from the app's root.
    #[test]
    fn which_forms_the_engine_sends() {
        let posts = vec!["/notes".to_string(), "/items/[id]".to_string(), "/".to_string()];
        let actions: HashMap<String, u32> = [("/asked".to_string(), 1)].into_iter().collect();
        let key = |action: &str| form_key(&actions, &posts, action);
        assert_eq!(key("/notes").as_deref(), Some("/notes"));
        assert_eq!(
            key("/items/3?star=yes").as_deref(),
            Some("/items/3"),
            "kept by its path: its query is fields"
        );
        assert_eq!(key("/items/3/more"), None);
        assert_eq!(key("/").as_deref(), Some("/"));
        assert_eq!(
            key("/asked?id=7").as_deref(),
            Some("/asked"),
            "an endpoint a component asks for, with fields after its URL"
        );
        assert_eq!(key("/asked&more").as_deref(), Some("/asked"));
        assert_eq!(key("/nowhere"), None, "no endpoint there: the browser's");
        assert_eq!(key("http://elsewhere.test/notes"), None, "another site's");
        assert_eq!(key("/items/%E0%A4%A"), None, "a path that can't be decoded");
        assert_eq!(
            key("/items/caf%C3%A9").as_deref(),
            Some("/items/caf%C3%A9"),
            "decoded, a [param]'s segment"
        );
        assert_eq!(
            form_key(&actions, &[], "/notes"),
            None,
            "no route table (an app with no routes/): only what is asked for"
        );
        assert_eq!(form_key(&actions, &[], "/asked").as_deref(), Some("/asked"));
        let old = json::parse(r#"{"pages":[],"error":null}"#)
            .and_then(|table| table.get("posts").cloned())
            .and_then(Value::into_strings)
            .unwrap_or_default();
        assert!(old.is_empty(), "a table written before D-095: no endpoints");
    }
}
