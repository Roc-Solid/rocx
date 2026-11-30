//! Roc's transitions (D-031, D-142): an element's `transition:in`, `out`, both and `move` (`Own`,
//! `Spec`), a part kept on the page while its transitions out play (`leave`, then `left`), and
//! `on:frame`'s handlers, run each frame of the display (`frame`). What moves on the screen is each
//! front end's (web/engine.js, native/core's motion.rs). A part of the engine (a module of
//! engine.rs): it reads and writes the engine's state as engine.rs does.

use super::*;

/// Roc's transition directives on an element (D-142): what it plays as
/// it comes (`transition:in`), as it goes (`transition:out`; `transition={…}` both), and how it
/// moves (`transition:move`).
#[derive(Clone, Default, Debug)]
pub struct Own {
    pub enter: Option<Spec>,
    pub leave: Option<Spec>,
    pub glide: Option<Spec>,
}

/// A `Transition` as `Transition.json` writes it: the element's style while hidden, its pace.
#[derive(Clone, Debug, PartialEq)]
pub struct Spec {
    pub hidden: Vec<(String, String)>,
    pub ms: f64,
    pub delay: f64,
    pub easing: String,
    pub origin: String,
}

impl Spec {
    fn of(value: &Value) -> Spec {
        let hidden = value
            .get("h")
            .and_then(Value::as_array)
            .map(|pairs| pairs.iter().filter_map(|pair| Some((pair.as_array()?.first()?.as_str()?.to_string(), pair.as_array()?.get(1)?.as_str()?.to_string()))).collect())
            .unwrap_or_default();
        let number = |name: &str| value.get(name).and_then(Value::as_u64).map(|n| n as f64);
        let text = |name: &str| value.get(name).and_then(Value::as_str).unwrap_or("").to_string();
        Spec { hidden, ms: number("ms").unwrap_or(200.0), delay: number("delay").unwrap_or(0.0), easing: text("easing"), origin: text("origin") }
    }

    /// Its hidden style as declarations over the element's own: its origin too.
    pub fn declarations(&self) -> Vec<(String, String)> {
        let mut out = self.hidden.clone();
        if !self.origin.is_empty() {
            out.push(("transform-origin".into(), self.origin.clone()));
        }
        out
    }
}

/// A part on its way out (`leave`): its range, kept where it was until the transitions out of the
/// elements in it are over (`left`), and those elements.
pub struct Leaving {
    pub range: Range,
    pub outs: Vec<NodeId>,
    /// Whether the render has started its animations.
    pub started: bool,
}

/// Runs `release` (disposing a part that is leaving) with what is inside it kept on the page.
pub(super) fn keeping_inside(release: impl FnOnce()) {
    let was = with(|engine| core::mem::replace(&mut engine.keeping, true));
    release();
    with(|engine| engine.keeping = was);
}

/// An element's transition (`way`: in, out, both or move), from the markup or a computation.
pub(super) fn set_transition(element: NodeId, way: &str, spec: &Value) {
    if !MOTION {
        return with(|engine| left_out(engine, "motion", "transitions (transition:in, out, both and move)"));
    }
    let spec = Spec::of(spec);
    with(|engine| {
        engine.dom.name_node(element);
        let own = engine.motions.entry(element).or_default();
        match way {
            "move" => own.glide = Some(spec),
            "in" => own.enter = Some(spec),
            "out" => own.leave = Some(spec),
            _ => {
                own.enter = Some(spec.clone());
                own.leave = Some(spec);
            }
        }
        if way != "move" {
            engine.animates = true;
        }
    });
}

/// The elements in a range with a transition in (`outs` false) or out, the <Show>s and <For>s in it
/// passed over, as is a part already leaving: theirs play when they come or go themselves, as
/// Svelte's transitions are local.
pub(super) fn transitioned(range: Range, outs: bool) -> Vec<NodeId> {
    if !MOTION {
        return Vec::new();
    }
    with(|engine| {
        let mut found = Vec::new();
        if !engine.animates {
            return found;
        }
        fn visit(engine: &Engine, first: Option<NodeId>, end: Option<NodeId>, outs: bool, found: &mut Vec<NodeId>) {
            let mut at = first;
            while let Some(node) = at {
                if Some(node) == end {
                    break;
                }
                if let Some(&part_end) = engine.parts.get(&node) {
                    at = engine.dom.next_sibling(part_end);
                    continue;
                }
                if engine.dom.tag(node).is_some() {
                    let own = engine.motions.get(&node);
                    if own.is_some_and(|own| if outs { own.leave.is_some() } else { own.enter.is_some() }) {
                        found.push(node);
                    }
                    visit(engine, engine.dom.first_child(node), None, outs, found);
                }
                at = engine.dom.next_sibling(node);
            }
        }
        visit(engine, engine.dom.next_sibling(range.start), Some(range.end), outs, &mut found);
        found
    })
}

/// A row or part that came: its transitions in play once this flush is on the screen.
pub(super) fn entered(range: Range) {
    let entering = transitioned(range, false);
    with(|engine| engine.entering.extend(entering));
}

/// A row or part going with transitions out (`outs`): it stays where it is, inert and untouchable,
/// its holes no longer running, until they are over (`left`); then it is taken away.
pub(super) fn leave(range: Range, outs: Vec<NodeId>) {
    with(|engine| {
        engine.dom.name_node(range.start);
        engine.parts.insert(range.start, range.end);
        for node in engine.dom.inside(range) {
            if engine.dom.tag(node).is_some() {
                engine.dom.set_attr(node, "inert", "");
                // Hidden from assistive technology too.
                engine.dom.set_attr(node, "aria-hidden", "true");
                engine.dom.set_style(node, "pointer-events", "none");
            }
        }
        let token = engine.id();
        engine.leaving.insert(token, Leaving { range, outs, started: false });
    });
}

/// A leaving part's transitions are over (or it has none to play): it is taken away.
pub fn left(token: u64) {
    with(|engine| {
        if let Some(leaving) = engine.leaving.remove(&token) {
            free_nodes(engine, leaving.range);
        }
    });
}

/// The parts on their way out whose animations are to start (each once): their tokens and the
/// elements in them with a transition out.
pub fn leaving_now() -> Vec<(u64, Vec<NodeId>)> {
    with(|engine| {
        let mut out = Vec::new();
        for (token, leaving) in engine.leaving.iter_mut() {
            if !leaving.started {
                leaving.started = true;
                out.push((*token, leaving.outs.clone()));
            }
        }
        sorted_by(out, |(token, _)| *token)
    })
}

/// The part on its way out a node is in, by its token.
pub fn leaving_token_of(node: NodeId) -> Option<u64> {
    with(|engine| {
        for (token, leaving) in engine.leaving.iter() {
            let inside: HashSet<NodeId> = engine.dom.inside(leaving.range).into_iter().collect();
            let mut at = Some(node);
            while let Some(up) = at {
                if inside.contains(&up) {
                    return Some(*token);
                }
                at = engine.dom.nodes.get(up).and_then(|each| each.parent);
            }
        }
        None
    })
}

/// Whether a node is in a part on its way out (it plays no glide, and takes no events).
pub fn is_leaving(engine: &Engine, node: NodeId) -> bool {
    let mut at = Some(node);
    while let Some(node) = at {
        if engine.dom.attr(node, "inert").is_some() {
            return true;
        }
        at = engine.dom.nodes.get(node).and_then(|node| node.parent);
    }
    false
}

/// `on:frame`'s handlers, each frame of the display (D-142): each given the
/// time since its last frame in whole microseconds (at most 100 ms: an app that comes back resumes,
/// not jumps), while its element is on the page; one whose box was let go of (its owner ran again
/// or went), or whose element left the page, stops. Whether any ran, and whether any is left.
pub fn frame(now: f64) -> (bool, bool) {
    if !FRAMES {
        return (false, false);
    }
    let due: Vec<(u64, String, Scope, Option<u64>)> = with(|engine| {
        let mut due = Vec::new();
        let kept = &engine.kept;
        let dom = &engine.dom;
        engine.frames.retain_mut(|listener| {
            if !kept.contains_key(&listener.runner) {
                return false;
            }
            let connected = dom.connected(listener.element);
            if listener.shown && !connected {
                return false;
            }
            let ms = listener.last.map(|last| (now - last).clamp(0.0, 100.0)).unwrap_or(1000.0 / 60.0);
            listener.last = Some(now);
            if connected {
                listener.shown = true;
                due.push((listener.runner, format!("{}", (ms * 1000.0 + 0.5) as u64), listener.scope.clone(), listener.owner));
            }
            true
        });
        due
    });
    let ran = !due.is_empty();
    for (runner, micros, scope, owner) in due {
        handle(runner, micros, scope, owner, None, None);
    }
    (ran, with(|engine| !engine.frames.is_empty()))
}

/// The elements whose `on:frame` handlers run each frame (a browser's observer is told which ran).
/// Read before `frame` runs them: those whose handler is kept and whose element is on the page (one
/// that left is let go of by `frame`, and isn't told).
pub fn frame_elements() -> Vec<NodeId> {
    with(|engine| engine.frames.iter().filter(|listener| engine.kept.contains_key(&listener.runner) && engine.dom.connected(listener.element)).map(|listener| listener.element).collect())
}

/// Whether anything wants the display's frames (`on:frame`).
pub fn wants_frames() -> bool {
    FRAMES && started() && with(|engine| !engine.frames.is_empty())
}
