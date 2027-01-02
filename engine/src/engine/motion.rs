//! Roc's transitions (D-031, D-142): an element's `transition:in`, `out`, both and `move` (`Own`,
//! `Spec`), a part kept on the page while its transitions out play (`leave`, then `left`), and
//! `on_frame!`'s handlers, run each frame of the display (`frame`, D-183). What moves on the screen
//! is each front end's (web/engine.js, native/core's motion.rs). A part of the engine (a module of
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
            .map(|pairs| {
                pairs
                    .iter()
                    .filter_map(|pair| {
                        Some((
                            pair.as_array()?.first()?.as_str()?.to_string(),
                            pair.as_array()?.get(1)?.as_str()?.to_string(),
                        ))
                    })
                    .collect()
            })
            .unwrap_or_default();
        let number = |name: &str| value.get(name).and_then(Value::as_u64).map(|n| n as f64);
        let text = |name: &str| value.get(name).and_then(Value::as_str).unwrap_or("").to_string();
        Spec {
            hidden,
            ms: number("ms").unwrap_or(200.0),
            delay: number("delay").unwrap_or(0.0),
            easing: text("easing"),
            origin: text("origin"),
        }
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

/// What a flush moved on the page, for a front end to play the glides (`transition:move`, D-031).
#[derive(Default)]
pub struct Moved {
    /// Whether a row came, went or moved, a part switched or markup was made anew: what glides is
    /// measured against the last render.
    pub changed: bool,
    /// The outermost nodes of each page (a route's level) that came.
    came: HashSet<NodeId>,
}

impl Moved {
    /// Whether an element that came may be taken for the one with its key that went, and glide from
    /// its place. Not one that came with another page (D-295): two pages that list the same things
    /// name them alike, and following a link moves nothing.
    pub fn pairs(&self, engine: &Engine, node: NodeId) -> bool {
        let mut at = (!self.came.is_empty()).then_some(node);
        while let Some(node) = at {
            if self.came.contains(&node) {
                return false;
            }
            at = engine.dom.nodes.get(node).and_then(|node| node.parent());
        }
        true
    }
}

/// What moved since a front end last asked.
pub fn moved(engine: &mut Engine) -> Moved {
    let pages = core::mem::take(&mut engine.pages);
    Moved {
        changed: core::mem::take(&mut engine.moved),
        came: pages
            .into_iter()
            .filter(|page| !engine.dom.is_gone(page.start))
            .flat_map(|page| engine.dom.inside(page))
            .collect(),
    }
}

/// A page on its way out (a level with transitions out at its root): what is in it gives its place
/// to none that comes meanwhile (D-295).
pub(super) fn nameless(page: Range) {
    with(|engine| {
        let gone = Moved { changed: true, came: engine.dom.inside(page).into_iter().collect() };
        let mut keys = core::mem::take(&mut engine.keys);
        keys.retain(|&node, _| gone.pairs(engine, node));
        engine.keys = keys;
    });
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
        return with(|engine| {
            left_out(engine, "motion", "transitions (transition:in, out, both and move)")
        });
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
        fn visit(
            engine: &Engine,
            first: Option<NodeId>,
            end: Option<NodeId>,
            outs: bool,
            found: &mut Vec<NodeId>,
        ) {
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
                    if own.is_some_and(
                        |own| if outs { own.leave.is_some() } else { own.enter.is_some() },
                    ) {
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
                at = engine.dom.nodes.get(up).and_then(|each| each.parent());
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
        at = engine.dom.nodes.get(node).and_then(|node| node.parent());
    }
    false
}

/// `on_frame!` (D-183): `runner`, a handler run each frame of the display from the next on, for as
/// long as what made it lives (its cleanups let it go). Made where a cleanup can go: a component's
/// body, a computation, an effect's apply (frames only while something holds start in one,
/// `create_effect!(moving!, |on| …)`, D-208). In an event handler it is refused, as `on_cleanup!`
/// is: nothing would ever stop it. The
/// component it is made in (the nearest above what made it) names it to the page: its first
/// element.
pub fn frames_new(runner: Callable) -> Result<(), String> {
    if !FRAMES {
        with(|engine| left_out(engine, "frames", "on_frame!'s frames"));
        roc::release(runner);
        return Ok(());
    }
    let refused = with(|engine| {
        engine.touch(false);
        let id = engine.keep(runner);
        if engine.push_cleanup(Cleanup::Frame(id)).is_err() {
            engine.kept.remove(&id);
            return true;
        }
        let (scope, owner) = (engine.current_scope(), engine.owner());
        let component = component_of(engine, owner);
        engine.frames.push(FrameListener {
            runner: id,
            scope,
            owner,
            component,
            shown: false,
            last: None,
        });
        false
    });
    if refused {
        roc::release(runner);
        return Err("on_frame! is called in a component's body, a computation or an effect: in an event handler, nothing would ever stop it (create_effect!(moving!, |on| if on { on_frame!(|ms| …) }) runs while a signal the handler sets says so)".into());
    }
    Ok(())
}

/// The component `owner` is in: itself, or the nearest that made it.
fn component_of(engine: &Engine, owner: Option<u64>) -> Option<u64> {
    let mut at = owner;
    while let Some(id) = at {
        let comp = engine.comps.get(&id)?;
        if comp.kind == CompKind::Component {
            return Some(id);
        }
        at = comp.owner;
    }
    None
}

/// A frame handler's component's first element, once its markup is built.
fn first_of(engine: &Engine, listener: &FrameListener) -> Option<NodeId> {
    listener
        .component
        .and_then(|component| engine.comps.get(&component))
        .and_then(|component| component.first)
}

/// The element a frame handler is named by: its component's first, while it is on the page.
fn named(engine: &Engine, listener: &FrameListener) -> Option<NodeId> {
    let element = first_of(engine, listener)?;
    (!engine.dom.is_gone(element) && engine.dom.connected(element)).then_some(element)
}

/// `on_frame!`'s handlers, each frame of the display (D-142, D-183): each given the time since its
/// last frame in whole microseconds (at most 100 ms: an app that comes back resumes, not jumps),
/// from the first frame its component's markup is on the page (one held back by a `<Loading>`
/// waits) until what made it goes. Whether any ran, and whether any is left.
pub fn frame(now: f64) -> (bool, bool) {
    if !FRAMES {
        return (false, false);
    }
    let due: Vec<(u64, String, Scope, Option<u64>)> = with(|engine| {
        let mut frames = core::mem::take(&mut engine.frames);
        let mut due = Vec::new();
        frames.retain_mut(|listener| {
            if !engine.kept.contains_key(&listener.runner) {
                return false;
            }
            if !listener.shown {
                if first_of(engine, listener).is_some_and(|element| !engine.dom.connected(element))
                {
                    return true;
                }
                listener.shown = true;
            }
            let ms =
                listener.last.map(|last| (now - last).clamp(0.0, 100.0)).unwrap_or(1000.0 / 60.0);
            listener.last = Some(now);
            due.push((
                listener.runner,
                format!("{}", (ms * 1000.0 + 0.5) as u64),
                listener.scope.clone(),
                listener.owner,
            ));
            true
        });
        engine.frames = frames;
        due
    });
    let ran = !due.is_empty();
    for (runner, micros, scope, owner) in due {
        handle(runner, micros, scope, owner, None, None);
    }
    (ran, wants_frames())
}

/// The elements named as running this frame's handlers (a browser's observer is told which ran):
/// read before `frame` runs them, each handler's component's first element, while it is on the page
/// (a handler whose component has none, or whose first element left, is run unnamed).
pub fn frame_elements() -> Vec<NodeId> {
    with(|engine| {
        engine
            .frames
            .iter()
            .filter(|listener| engine.kept.contains_key(&listener.runner))
            .filter_map(|listener| named(engine, listener))
            .collect()
    })
}

/// Whether anything wants the display's frames (`on_frame!`).
pub fn wants_frames() -> bool {
    FRAMES
        && started()
        && with(|engine| {
            engine.frames.iter().any(|listener| engine.kept.contains_key(&listener.runner))
        })
}
