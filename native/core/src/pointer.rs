//! A finger's pointer events (`on:pointerdown`, `on:pointermove`, `on:pointerup`,
//! `on:pointerenter`, `on:pointerleave`, `on:pointercancel`, their `.point` handlers, and
//! `on:touchstart`), as a browser gives a touch's.
//!
//! The projection marks the views that hear them (`pointer`, native.rs, with the element's
//! `touch-action`), so a phone sends a finger's moves over those alone: the event `touch` on the
//! marked view, `down|move|up|cancel,x,y`, the place in dp from the view's corner. What the finger
//! came down on has the gesture until it is lifted, or taken for a scroll (`cancel`), as a
//! browser's touch is captured. An SVG's `<rect>` that listens is found inside the `<svg>`'s one
//! view by its place. The handlers above the target hear what bubbles, each `.point` in shares of
//! its own box.

use crate::native;
use rocx_engine::dom::NodeId;
use rocx_engine::engine;
use std::cell::RefCell;

/// The events a listener makes its element's view hear a finger for.
pub const EVENTS: [&str; 7] = [
    "pointerdown", "pointermove", "pointerup", "pointerenter", "pointerleave", "pointercancel",
    "touchstart",
];

thread_local! {
    /// The finger's: the view the gesture is on and the element in it the finger came down on.
    static DOWN: RefCell<Option<(u64, NodeId)>> = const { RefCell::new(None) };
}

/// Whether the element listens to any of a pointer's events, with or without `.point`.
pub fn heard(engine: &engine::Engine, node: NodeId) -> bool {
    engine.listens_any(node)
        && EVENTS.iter().any(|event| {
            engine.listens(node, event) || engine.listens(node, &format!("pt:{event}"))
        })
}

/// Where `at` is in a box `[x, y, w, h]`: `x,y` in thousandths of it, within it (web/engine.js's
/// `pointAt`).
pub fn share(at: (f32, f32), on: [f32; 4]) -> String {
    let share = |at: f32, start: f32, size: f32| {
        if size > 0.0 { (((at - start) / size).clamp(0.0, 1.0) * 1000.0).round() as u32 } else { 0 }
    };
    format!("{},{}", share(at.0, on[0], on[2]), share(at.1, on[1], on[3]))
}

/// `touch` on view `id`: whether anything was told.
pub fn touch(id: u64, value: &str) -> bool {
    let mut parts = value.split(',');
    let what = parts.next().unwrap_or("");
    let mut number = || parts.next().and_then(|part| part.parse::<f32>().ok()).unwrap_or(0.0);
    let at = (number(), number());
    let down = match what {
        "down" => {
            let Some(target) = native::pointed(id, at) else { return false };
            let down = (id, target);
            DOWN.with(|slot| *slot.borrow_mut() = Some(down));
            down
        }
        "move" => match DOWN.with(|slot| *slot.borrow()) {
            Some(down) if down.0 == id => down,
            _ => return false,
        },
        _ => match DOWN.with(|slot| slot.borrow_mut().take()) {
            Some(down) if down.0 == id => down,
            _ => return false,
        },
    };
    let events: &[&str] = match what {
        "down" => &["pointerenter", "pointerdown", "touchstart"],
        "move" => &["pointermove"],
        "up" => &["pointerup", "pointerleave"],
        _ => &["pointercancel", "pointerleave"],
    };
    // The target and what it is in, the innermost first, with each box from the view's corner.
    let path = native::pointer_path(id, down.1);
    for event in events {
        for (node, on) in &path {
            // One a handler took away meanwhile has no listeners left, and hears nothing.
            engine::fire(*node, &format!("pt:{event}"), &share(at, *on));
            engine::fire(*node, event, "");
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::share;

    #[test]
    fn a_place_is_a_share_of_the_box_and_never_past_it() {
        assert_eq!(share((60.0, 30.0), [10.0, 10.0, 200.0, 40.0]), "250,500");
        assert_eq!(share((-5.0, 900.0), [10.0, 10.0, 200.0, 40.0]), "0,1000");
        assert_eq!(share((5.0, 5.0), [0.0, 0.0, 0.0, 0.0]), "0,0", "a box of no size");
    }
}
