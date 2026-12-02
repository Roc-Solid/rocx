//! The Objective-C classes the shell defines, through objc2's `define_class!`: no Swift and no
//! Objective-C source. Each forwards to the shell's Rust (`shell.rs`, `applier.rs`).
//!
//! - `RocxAppDelegate` and `RocxSceneDelegate`: the process and its one scene (Info.plist names
//!   both; iOS 27's SDK requires the scene life cycle). The scene's window shows `RocxController`.
//! - `RocxController`: the screen's controller: its view holds the page (a scroll view), the fixed
//!   layer over it, and a page's picture (SNAPSHOT); it tells the shell its safe area (the viewport)
//!   and a hardware keyboard's keys (`pressesBegan`, `pressesEnded`).
//! - `RocxBox`: a box: a plain view whose children are where their frames say. A touch finds what
//!   is drawn where it lands, even hanging out of its box, as a browser's does (`hitTest`), unless
//!   the box clips.
//! - `RocxCanvas`: a view the shell draws (`drawRect:`): a block's text (CoreText), an `<svg>`, a
//!   checkbox or radio, a select's label.
//! - `RocxTarget`: what controls, gestures, the display link and notifications call: taps, a
//!   field's typing, focus and Enter, a text view's (its delegate), the display's frames.

use crate::shell;
use objc2::rc::{Allocated, Retained};
use objc2::runtime::{NSObject, NSObjectProtocol};
use objc2::{DefinedClass, MainThreadMarker, MainThreadOnly, Message, define_class, msg_send};
use objc2_core_foundation::{CGPoint, CGRect};
use objc2_foundation::{NSDictionary, NSNotification, NSSet};
use objc2_quartz_core::CADisplayLink;
use objc2_ui_kit::{
    UIApplication, UIApplicationDelegate, UIEvent, UIGestureRecognizer, UIPress, UIPressesEvent,
    UIResponder, UIScene, UISceneConnectionOptions, UISceneDelegate, UISceneSession, UIScrollView,
    UIScrollViewDelegate, UITextField, UITextView, UITextViewDelegate, UIView, UIViewController,
    UIWindow, UIWindowSceneDelegate,
};
use std::cell::RefCell;

define_class!(
    #[unsafe(super(UIResponder))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxAppDelegate"]
    pub struct AppDelegate;

    unsafe impl NSObjectProtocol for AppDelegate {}

    unsafe impl UIApplicationDelegate for AppDelegate {
        #[unsafe(method(application:didFinishLaunchingWithOptions:))]
        fn did_finish_launching(
            &self,
            _application: &UIApplication,
            _options: Option<&NSDictionary>,
        ) -> bool {
            true
        }
    }
);

#[derive(Default)]
pub struct SceneIvars {
    window: RefCell<Option<Retained<UIWindow>>>,
}

define_class!(
    #[unsafe(super(UIResponder))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxSceneDelegate"]
    #[ivars = SceneIvars]
    pub struct SceneDelegate;

    impl SceneDelegate {
        #[unsafe(method_id(init))]
        fn init(this: Allocated<Self>) -> Retained<Self> {
            let this = this.set_ivars(SceneIvars::default());
            // SAFETY: shell.rs's objc2 rule: UIResponder's `init`, on the object just given its
            // ivars.
            unsafe { msg_send![super(this), init] }
        }
    }

    unsafe impl NSObjectProtocol for SceneDelegate {}

    unsafe impl UISceneDelegate for SceneDelegate {
        #[unsafe(method(scene:willConnectToSession:options:))]
        fn will_connect(&self, scene: &UIScene, _session: &UISceneSession, _options: &UISceneConnectionOptions) {
            let window = shell::connect(scene);
            *self.ivars().window.borrow_mut() = window;
        }
    }

    unsafe impl UIWindowSceneDelegate for SceneDelegate {
        #[unsafe(method_id(window))]
        fn window(&self) -> Option<Retained<UIWindow>> {
            self.ivars().window.borrow().clone()
        }

        #[unsafe(method(setWindow:))]
        fn set_window(&self, window: Option<&UIWindow>) {
            *self.ivars().window.borrow_mut() = window.map(|window| window.retain());
        }
    }
);

define_class!(
    #[unsafe(super(UIViewController))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxController"]
    pub struct Controller;

    impl Controller {
        #[unsafe(method(viewDidLayoutSubviews))]
        fn view_did_layout_subviews(&self) {
            // SAFETY: shell.rs's objc2 rule: UIViewController's own, returning nothing.
            unsafe {
                let _: () = msg_send![super(self), viewDidLayoutSubviews];
            }
            shell::laid_out();
        }

        #[unsafe(method(pressesBegan:withEvent:))]
        fn presses_began(&self, presses: &NSSet<UIPress>, event: Option<&UIPressesEvent>) {
            if !shell::presses(presses, true) {
                // SAFETY: shell.rs's objc2 rule: UIResponder's own, with the arguments it was given.
                unsafe {
                    let _: () = msg_send![super(self), pressesBegan: presses, withEvent: event];
                }
            }
        }

        #[unsafe(method(pressesEnded:withEvent:))]
        fn presses_ended(&self, presses: &NSSet<UIPress>, event: Option<&UIPressesEvent>) {
            if !shell::presses(presses, false) {
                // SAFETY: shell.rs's objc2 rule: UIResponder's own, with the arguments it was given.
                unsafe {
                    let _: () = msg_send![super(self), pressesEnded: presses, withEvent: event];
                }
            }
        }

        #[unsafe(method(canBecomeFirstResponder))]
        fn can_become_first_responder(&self) -> bool {
            true
        }
    }
);

impl Controller {
    pub fn new(mtm: MainThreadMarker) -> Retained<Controller> {
        // SAFETY: shell.rs's objc2 rule: `init` of a controller just allocated, on the main thread.
        unsafe { msg_send![Controller::alloc(mtm), init] }
    }
}

define_class!(
    #[unsafe(super(UIView))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxBox"]
    pub struct RocxBox;

    impl RocxBox {
        #[unsafe(method_id(hitTest:withEvent:))]
        fn hit_test(&self, point: CGPoint, event: Option<&UIEvent>) -> Option<Retained<UIView>> {
            hit(self, point, event)
        }
    }
);

define_class!(
    #[unsafe(super(UIView))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxCanvas"]
    pub struct RocxCanvas;

    impl RocxCanvas {
        #[unsafe(method_id(hitTest:withEvent:))]
        fn hit_test(&self, point: CGPoint, event: Option<&UIEvent>) -> Option<Retained<UIView>> {
            hit(self, point, event)
        }

        #[unsafe(method(drawRect:))]
        fn draw_rect(&self, _rect: CGRect) {
            crate::applier::draw(self);
        }
    }
);

/// What is drawn at `point` in `view`: its children first (the last drawn first), even outside its
/// bounds, unless it clips; then the view itself, where it is.
fn hit(view: &UIView, point: CGPoint, event: Option<&UIEvent>) -> Option<Retained<UIView>> {
    if view.isHidden() || view.alpha() < 0.01 || !view.isUserInteractionEnabled() {
        return None;
    }
    let inside = view.pointInside_withEvent(point, event);
    if view.clipsToBounds() && !inside {
        return None;
    }
    let children = view.subviews();
    for at in (0..children.count()).rev() {
        let child = children.objectAtIndex(at);
        let local = view.convertPoint_toView(point, Some(&child));
        if let Some(found) = child.hitTest_withEvent(local, event) {
            return Some(found);
        }
    }
    // The fixed layer is as big as the screen: only what is on it is hit, never the layer itself
    // (a tap beside its views goes to the page below), as Android's Touches.hit has it.
    let layer = view.tag() as u64 & rocx_native::native::LAYER != 0;
    if inside && !layer { Some(view.retain()) } else { None }
}

macro_rules! new_view {
    ($class:ty, $mtm:expr) => {{
        // SAFETY: shell.rs's objc2 rule: UIView's `initWithFrame:` of a view just allocated, on the
        // main thread.
        let view: Retained<$class> = unsafe { msg_send![<$class>::alloc($mtm), initWithFrame: CGRect::ZERO] };
        Retained::into_super(view)
    }};
}

impl RocxBox {
    pub fn make(mtm: MainThreadMarker) -> Retained<UIView> {
        new_view!(RocxBox, mtm)
    }
}

impl RocxCanvas {
    pub fn make(mtm: MainThreadMarker) -> Retained<UIView> {
        let view: Retained<UIView> = new_view!(RocxCanvas, mtm);
        view.setOpaque(false);
        // Drawn again at its new size, not stretched.
        view.setContentMode(objc2_ui_kit::UIViewContentMode::Redraw);
        view
    }
}

define_class!(
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "RocxTarget"]
    pub struct Target;

    impl Target {
        /// The screen's tap (one recogniser on the controller's view).
        #[unsafe(method(tapped:))]
        fn tapped(&self, recognizer: &UIGestureRecognizer) {
            shell::tapped(recognizer);
        }

        /// A field typed in (`input`).
        #[unsafe(method(edited:))]
        fn edited(&self, field: &UITextField) {
            shell::field_event(field, "input");
        }

        #[unsafe(method(began:))]
        fn began(&self, field: &UITextField) {
            shell::field_event(field, "focus");
        }

        #[unsafe(method(ended:))]
        fn ended(&self, field: &UITextField) {
            shell::field_event(field, "blur");
        }

        /// The keyboard's return key in a field: Enter, as Android's done key.
        #[unsafe(method(returned:))]
        fn returned(&self, field: &UITextField) {
            shell::field_event(field, "enter");
        }

        /// The display's frame (CADisplayLink).
        #[unsafe(method(frame:))]
        fn frame(&self, link: &CADisplayLink) {
            shell::frame(link);
        }

        /// The keyboard's frame changed: the page is kept clear of it.
        #[unsafe(method(keyboard:))]
        fn keyboard(&self, notification: &NSNotification) {
            shell::keyboard(notification);
        }
    }

    unsafe impl NSObjectProtocol for Target {}

    unsafe impl UIScrollViewDelegate for Target {
        /// The screen scrolled (D-198): what watches where it is on the screen is told. Only the
        /// screen has the target as its delegate.
        #[unsafe(method(scrollViewDidScroll:))]
        fn scroll_view_did_scroll(&self, _screen: &UIScrollView) {
            shell::screen_scrolled();
        }
    }

    unsafe impl UITextViewDelegate for Target {
        #[unsafe(method(textViewDidChange:))]
        fn text_view_did_change(&self, view: &UITextView) {
            shell::area_event(view, "input");
        }

        #[unsafe(method(textViewDidBeginEditing:))]
        fn text_view_did_begin_editing(&self, view: &UITextView) {
            shell::area_event(view, "focus");
        }

        #[unsafe(method(textViewDidEndEditing:))]
        fn text_view_did_end_editing(&self, view: &UITextView) {
            shell::area_event(view, "blur");
        }
    }
);

impl Target {
    pub fn new(mtm: MainThreadMarker) -> Retained<Target> {
        // SAFETY: shell.rs's objc2 rule: NSObject's `init` of a target just allocated.
        unsafe { msg_send![Target::alloc(mtm), init] }
    }
}
