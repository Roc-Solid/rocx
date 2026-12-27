//! The process and the shell's half of the phone (`rocx_native::Platform`), as native/android's
//! lib.rs and its Kotlin are Android's:
//!
//! - `main`: UIApplicationMain with the shell's delegates (classes.rs). The scene's window shows the
//!   controller, whose view (the stage) holds the page's scroll view (the screen), inside the safe
//!   area, and the fixed layer over it.
//! - The app starts once the stage is first laid out (its safe area known: the viewport, D-137),
//!   pointed at its server: `--origin <url>` and `--path <path>` among the process's arguments
//!   (`rocx run --origin http://127.0.0.1:8080`), else Info.plist's `RocxOrigin`.
//! - Other threads wake the main queue (GCD) to pump; the display's frames are a CADisplayLink's;
//!   a tap is found where it is drawn (`tapped`), a field's typing and focus are its control
//!   events, a hardware keyboard's keys the controller's presses.
//! - `--steps "<step> …"` drives the screen for tests, through the same paths a finger takes:
//!   `wait:<ms>`, `tap:<text>` (the view that says it, tapped at its centre), `type:<text>` (into
//!   the first field, by UIKit's own text input), `enter`, `pause:<name>` (until a file named
//!   `go-<name>` is in the app's tmp/, for a screenshot), `dump` (the views and their frames).
//!
//! # Safety
//!
//! The shell's unsafe blocks are Apple calls that objc2 marks unsafe because their types can't say
//! all they need: what objc2 calls the shell's **objc2 rule**, which each block's comment names
//! with the part it relies on. Each is made on the main thread (UIKit's; a `MainThreadMarker` where
//! objc2 asks), on objects alive for the call, with arguments of the types Apple documents for the
//! method. A selector given as an action or callback (`tapped:`, `keyboard:`, `frame:`, `edited:`)
//! is one `Target` (classes.rs) defines, with the signature UIKit calls it with; an object UIKit
//! keeps only weakly (a delegate, an observer) is the shell's `Target`, which lives as long as the
//! app. A `msg_send!` names a method of the receiver's class, with its declared types.

use crate::applier;
use crate::classes::{AppDelegate, Controller, SceneDelegate, Target};
use dispatch2::DispatchQueue;
use objc2::rc::Retained;
use objc2::{ClassType, MainThreadMarker, msg_send, sel};
use objc2_core_foundation::{CGPoint, CGRect, CGSize};
use objc2_foundation::{
    NSDictionary, NSLocale, NSNotification, NSNotificationCenter, NSRunLoop, NSRunLoopCommonModes,
    NSSet, NSString, NSURL, NSUserDefaults, NSValue,
};
use objc2_quartz_core::CADisplayLink;
use objc2_ui_kit::NSObjectUIAccessibility;
use objc2_ui_kit::{
    NSValueUIGeometryExtensions, UIAlertAction, UIAlertActionStyle, UIAlertController,
    UIAlertControllerStyle, UIApplication, UIGestureRecognizer, UIGestureRecognizerState,
    UIKeyModifierFlags, UIKeyboardFrameEndUserInfoKey, UIKeyboardWillChangeFrameNotification,
    UIPasteboard, UIPress, UIScene, UIScrollView, UIScrollViewContentInsetAdjustmentBehavior,
    UITapGestureRecognizer, UITextField, UITextView, UIView, UIWindow, UIWindowScene,
};
use rocx_native::Level;
use rocx_native::items::Items;
use std::cell::RefCell;
use std::path::Path;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

struct Shell {
    controller: Retained<Controller>,
    target: Retained<Target>,
    link: Option<Retained<CADisplayLink>>,
    viewport: (f64, f64),
    started: bool,
    origin: String,
    path: String,
    steps: Vec<String>,
}

thread_local! {
    static SHELL: RefCell<Option<Shell>> = const { RefCell::new(None) };
}

/// The screen's pixels a point (UIKit's scale), for `srcset` (D-139).
static DENSITY: AtomicU64 = AtomicU64::new(0);
/// A pump is on its way to the main queue.
static PENDING: AtomicBool = AtomicBool::new(false);

pub fn main() {
    let mtm = MainThreadMarker::new().expect("main runs on the main thread");
    // The classes registered before UIKit looks for them by Info.plist's names.
    let _ = (AppDelegate::class(), SceneDelegate::class(), Controller::class());
    let delegate = NSString::from_str("RocxAppDelegate");
    UIApplication::main(None, Some(&delegate), mtm);
}

fn argument(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter().position(|arg| arg == name).and_then(|at| args.get(at + 1).cloned())
}

/// The bundle's Info.plist value for `key`, if it has one.
fn info(key: &str) -> Option<String> {
    let bundle = objc2_foundation::NSBundle::mainBundle();
    let value = bundle.objectForInfoDictionaryKey(&NSString::from_str(key))?;
    value.downcast::<NSString>().ok().map(|s| s.to_string())
}

/// The scene's window, made when the scene connects: the controller, the page's scroll view, the
/// tap recogniser, the keyboard's notifications. The app starts at the first layout.
pub fn connect(scene: &UIScene) -> Option<Retained<UIWindow>> {
    let mtm = MainThreadMarker::new()?;
    let scene = scene.downcast_ref::<UIWindowScene>()?;
    let window = UIWindow::initWithWindowScene(mtm.alloc(), scene);
    let controller = Controller::new(mtm);
    let target = Target::new(mtm);
    let stage = controller.view()?;
    let screen = UIScrollView::initWithFrame(mtm.alloc(), stage.bounds());
    // The safe area is the screen's frame (`laid_out`): its content is the page, as a browser's.
    screen.setContentInsetAdjustmentBehavior(UIScrollViewContentInsetAdjustmentBehavior::Never);
    screen.setAlwaysBounceVertical(true);
    stage.addSubview(&screen);
    // SAFETY: objc2 rule: the delegate, kept weakly, is the app's `Target`, which outlives the
    // screen; its `scrollViewDidScroll:` tells the screen's scroll (D-198).
    unsafe { screen.setDelegate(Some(objc2::runtime::ProtocolObject::from_ref(&*target))) };
    let white = objc2_ui_kit::UIColor::whiteColor();
    stage.setBackgroundColor(Some(&white));
    screen.setBackgroundColor(Some(&white));
    applier::init(mtm, stage.clone(), screen.clone(), target.clone());
    // One tap recogniser for the screen: the tap goes to what is drawn where it lands (`tapped`).
    // It cancels nothing, so a field still takes its touches.
    // SAFETY: objc2 rule: `tapped:` is `Target`'s, taking the recogniser.
    let tap = unsafe {
        UITapGestureRecognizer::initWithTarget_action(
            mtm.alloc(),
            Some(&target),
            Some(sel!(tapped:)),
        )
    };
    tap.setCancelsTouchesInView(false);
    stage.addGestureRecognizer(&tap);
    // SAFETY: objc2 rule: `keyboard:` is `Target`'s, taking the notification; the center holds the
    // observer weakly, and the target lives as long as the app.
    unsafe {
        NSNotificationCenter::defaultCenter().addObserver_selector_name_object(
            &target,
            sel!(keyboard:),
            Some(UIKeyboardWillChangeFrameNotification),
            None,
        );
    }
    let scale = scene.screen().scale();
    DENSITY.store(scale.to_bits(), Ordering::Relaxed);
    window.setRootViewController(Some(&controller));
    window.makeKeyAndVisible();
    let origin = argument("--origin")
        .or_else(|| info("RocxOrigin"))
        .unwrap_or_else(|| "http://127.0.0.1:8730".into());
    let path = argument("--path").unwrap_or_else(|| "/".into());
    let steps = argument("--steps")
        .map(|steps| steps.split(' ').filter(|s| !s.is_empty()).map(str::to_string).collect())
        .unwrap_or_default();
    SHELL.with(|shell| {
        *shell.borrow_mut() = Some(Shell {
            controller,
            target,
            link: None,
            viewport: (0.0, 0.0),
            started: false,
            origin,
            path,
            steps,
        })
    });
    Some(window)
}

/// The app's Roc: the bundle's `rocx/app.wasm` (D-267).
fn module() -> Result<Vec<u8>, String> {
    let exe = std::env::current_exe().map_err(|why| why.to_string())?;
    let file = exe.parent().unwrap_or(&exe).join("rocx/app.wasm");
    std::fs::read(&file).map_err(|why| format!("{}: {why}", file.display()))
}

/// The app's stylesheets compiled at build time (D-156, as Android's assets; D-160: a page drawn
/// without its document is styled by them): the bundle's `rocx/<file>.rcss`, handed to the host
/// before the app starts.
fn sheets() {
    let Some(dir) =
        std::env::current_exe().ok().and_then(|exe| exe.parent().map(|bundle| bundle.join("rocx")))
    else {
        return;
    };
    // The order the app's pages apply them in (D-281).
    if let Ok(order) = std::fs::read_to_string(dir.join("sheets.txt")) {
        rocx_native::ask("sheets", &order);
    }
    let Ok(entries) = std::fs::read_dir(&dir) else { return };
    for entry in entries.flatten() {
        let file = entry.file_name().to_string_lossy().into_owned();
        let Some(name) = file.strip_suffix(".rcss") else { continue };
        match std::fs::read(entry.path()) {
            Ok(table) => {
                if !rocx_native::native::add_table(name, table) {
                    log(
                        Level::Warn,
                        &format!(
                            "rocx ios: the stylesheet {name} was compiled by another version: it is fetched"
                        ),
                    );
                }
            }
            Err(why) => log(
                Level::Warn,
                &format!("rocx ios: the stylesheet {name} couldn't be read: {why}"),
            ),
        }
    }
}

/// The certificate authorities the app was built to trust beside the phone's (D-165: rocx build's
/// `--trust`, the bundle's `rocx/trust.pem`), handed to the host before the app starts. An
/// authority installed on the phone (a simulator's `xcrun simctl keychain … add-root-cert`) needs
/// none: Apple's own check trusts it.
fn trusted() {
    let Some(file) = std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|bundle| bundle.join("rocx/trust.pem")))
    else {
        return;
    };
    let Ok(pem) = std::fs::read(&file) else { return };
    match rocx_native::tls::trust(&pem) {
        Ok(count) => log(
            Level::Info,
            &format!(
                "rocx ios: trusting {count} certificate authorit{} of the app's own beside the phone's",
                if count == 1 { "y" } else { "ies" }
            ),
        ),
        Err(why) => log(Level::Error, &format!("rocx ios: the app's rocx/trust.pem: {why}")),
    }
}

/// The stage was laid out: the screen and the layer fill its safe area, and the viewport follows
/// (a rotation, the bars). The app starts at the first.
pub fn laid_out() {
    let Some(stage) = applier::with(|applier| applier.stage()) else { return };
    let bounds = stage.bounds();
    let insets = stage.safeAreaInsets();
    let frame = CGRect::new(
        CGPoint::new(insets.left, insets.top),
        CGSize::new(
            bounds.size.width - insets.left - insets.right,
            bounds.size.height - insets.top - insets.bottom,
        ),
    );
    if frame.size.width <= 0.0 || frame.size.height <= 0.0 {
        return;
    }
    applier::with(|applier| {
        applier.screen().setFrame(frame);
        applier.place_layers();
    });
    let size = (frame.size.width, frame.size.height);
    let start = SHELL.with(|shell| {
        let mut shell = shell.borrow_mut();
        let shell = shell.as_mut()?;
        let changed = shell.viewport != size;
        shell.viewport = size;
        let start = !shell.started;
        shell.started = true;
        Some((changed, start, shell.origin.clone(), shell.path.clone()))
    });
    let Some((changed, start, origin, path)) = start else { return };
    if changed {
        rocx_native::viewport(size.0 as f32, size.1 as f32);
    }
    if start {
        let home =
            std::env::var("HOME").unwrap_or_else(|_| std::env::temp_dir().display().to_string());
        let files = format!("{home}/Library/Application Support");
        let _ = std::fs::create_dir_all(&files);
        rocx_native::files(&files);
        // What the app was installed as, for `Updates.version!` (D-272).
        rocx_native::ask("version", &info("CFBundleShortVersionString").unwrap_or_default());
        sheets();
        trusted();
        log(
            Level::Info,
            &format!(
                "rocx ios: starting at {origin}{path} ({}x{} pt, scale {})",
                size.0,
                size.1,
                density()
            ),
        );
        let started = std::time::Instant::now();
        if let Err(why) = rocx_native::start(Box::new(Ios), module, &origin, &path) {
            log(Level::Error, &format!("rocx ios: the app can't start: {why}"));
            return;
        }
        log(
            Level::Info,
            &format!(
                "rocx ios: mounted and its first batch applied in {:.1} ms",
                started.elapsed().as_secs_f64() * 1000.0
            ),
        );
        SHELL.with(|shell| {
            if let Some(shell) = shell.borrow().as_ref() {
                let _ = shell.controller.becomeFirstResponder();
            }
        });
        let steps = SHELL.with(|shell| {
            shell.borrow().as_ref().map(|shell| shell.steps.clone()).unwrap_or_default()
        });
        if !steps.is_empty() {
            run_steps(steps, 0);
        }
    }
}

fn density() -> f64 {
    let bits = DENSITY.load(Ordering::Relaxed);
    if bits == 0 { 3.0 } else { f64::from_bits(bits) }
}

/// The log: stderr (`xcrun simctl launch --console`), and the app's tmp/rocx.log, which the Mac
/// reads in the simulator's container (`xcrun simctl get_app_container <udid> <bundle id> data`).
fn log(level: Level, text: &str) {
    let level = match level {
        Level::Debug => "D",
        Level::Info => "I",
        Level::Warn => "W",
        Level::Error => "E",
    };
    let line = format!("rocx {level} {text}");
    eprintln!("{line}");
    use std::io::Write;
    static FILE: std::sync::Mutex<Option<std::fs::File>> = std::sync::Mutex::new(None);
    let mut file = FILE.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if file.is_none() {
        *file = std::fs::File::create(std::env::temp_dir().join("rocx.log")).ok();
    }
    if let Some(file) = file.as_mut() {
        let _ = writeln!(file, "{line}");
    }
}

/// The shell's half of the phone.
struct Ios;

/// packages/device's lists (D-271), in `Application Support/rocx.storage.db`: opened at the first
/// question for them. None, logged, when the file can't be.
fn kept_items(ask: impl FnOnce(&Items) -> Option<String>) -> Option<String> {
    static ITEMS: Mutex<Option<Items>> = Mutex::new(None);
    let mut items = ITEMS.lock().ok()?;
    if items.is_none() {
        let home = std::env::var("HOME").ok()?;
        let path = format!("{home}/Library/Application Support/rocx.storage.db");
        match Items::open(Path::new(&path)) {
            Ok(open) => *items = Some(open),
            Err(why) => log(Level::Error, &format!("storage: {path} can't be opened: {why}")),
        }
    }
    ask(items.as_ref()?)
}

impl rocx_native::Platform for Ios {
    fn wake(&self) {
        if !PENDING.swap(true, Ordering::AcqRel) {
            DispatchQueue::main().exec_async(|| {
                PENDING.store(false, Ordering::Release);
                rocx_native::pump();
            });
        }
    }

    fn apply(&self, ops: &[u8]) {
        applier::apply(ops);
    }

    fn log(&self, level: Level, text: &str) {
        log(level, text);
    }

    /// Browser.call!'s native halves: `clipboard.write` (UIPasteboard). Others aren't on iOS yet.
    fn call(&self, name: &str, arg: &str, _origin: &str) -> bool {
        match name {
            "clipboard.write" => {
                let text = rocx_native::json::parse(arg)
                    .and_then(|value| {
                        value.get("text").and_then(|t| t.as_str()).map(str::to_string)
                    })
                    .unwrap_or_default();
                // SAFETY: objc2 rule: an NSString for the general pasteboard, on the main thread.
                unsafe {
                    UIPasteboard::generalPasteboard().setString(Some(&NSString::from_str(&text)))
                };
                true
            }
            _ => false,
        }
    }

    /// The system's languages (D-164): NSLocale's preferred ones, most wanted first.
    fn languages(&self) -> Vec<String> {
        NSLocale::preferredLanguages().iter().map(|tag| tag.to_string()).collect()
    }

    /// Browser.ask!'s native halves (D-159): packages/device's `storage.get`, `storage.set` and
    /// `storage.remove`, kept in
    /// the app's `NSUserDefaults` under `rocx.local.<key>`, as the browser's `localStorage`;
    /// and its lists, in SQLite (`kept_items`).
    fn ask(&self, name: &str, arg: &str, _origin: &str) -> Option<String> {
        let arg = rocx_native::json::parse(arg)?;
        let field = |name: &str| {
            arg.get(name).and_then(|value| value.as_str()).unwrap_or_default().to_string()
        };
        if name.starts_with("storage.list.") {
            return kept_items(|items| items.ask(name, &arg));
        }
        let key = NSString::from_str(&format!("rocx.local.{}", field("key")));
        let defaults = NSUserDefaults::standardUserDefaults();
        match name {
            "storage.get" => {
                let kept =
                    defaults.stringForKey(&key).map(|text| text.to_string()).unwrap_or_default();
                let mut answer = String::new();
                rocx_native::json::quote(&kept, &mut answer);
                Some(answer)
            }
            "storage.set" => {
                let value = NSString::from_str(&field("value"));
                // SAFETY: objc2 rule: an NSString, a property list type as the defaults take.
                unsafe { defaults.setObject_forKey(Some(&value), &key) };
                Some("true".into())
            }
            "storage.remove" => {
                defaults.removeObjectForKey(&key);
                Some("true".into())
            }
            _ => None,
        }
    }

    fn scroll(&self) -> (f32, f32) {
        applier::with(|applier| {
            let offset = applier.screen().contentOffset();
            (offset.x as f32, offset.y as f32)
        })
        .unwrap_or((0.0, 0.0))
    }

    fn scroll_to(&self, x: f32, y: f32) {
        applier::with(|applier| {
            let screen = applier.screen();
            let content = screen.contentSize();
            let room = screen.bounds().size;
            let x = (x as f64).min((content.width - room.width).max(0.0)).max(0.0);
            let y = (y as f64).min((content.height - room.height).max(0.0)).max(0.0);
            screen.setContentOffset(CGPoint::new(x, y));
        });
    }

    fn open(&self, url: &str) -> bool {
        let Some(mtm) = MainThreadMarker::new() else { return false };
        let Some(url) = NSURL::URLWithString(&NSString::from_str(url)) else { return false };
        let app = UIApplication::sharedApplication(mtm);
        // SAFETY: objc2 rule: a URL and empty options, with no completion handler.
        unsafe { app.openURL_options_completionHandler(&url, &NSDictionary::new(), None) };
        true
    }

    fn focus(&self, views: &[u64]) -> bool {
        let Some(view) =
            applier::with(|applier| views.iter().find_map(|id| applier.view(*id))).flatten()
        else {
            return false;
        };
        view.becomeFirstResponder();
        true
    }

    fn reveal(&self, views: &[u64]) -> bool {
        applier::with(|applier| {
            let Some(view) = views.iter().find_map(|id| applier.view(*id)) else { return false };
            let screen = applier.screen();
            let at = view.convertRect_toView(view.bounds(), Some(&screen));
            screen.scrollRectToVisible_animated(at, false);
            true
        })
        .unwrap_or(false)
    }

    fn measure(
        &self,
        id: u64,
        content: &rocx_native::layout::Content,
        width: rocx_native::layout::Width,
    ) -> (f32, f32) {
        applier::measure(id, content, width)
    }

    fn density(&self) -> f32 {
        density() as f32
    }

    fn cache_dir(&self) -> Option<String> {
        let home = std::env::var("HOME").ok()?;
        let dir = format!("{home}/Library/Caches");
        std::fs::create_dir_all(&dir).ok()?;
        Some(dir)
    }

    /// Something moves (D-142): the display link runs, each frame `tick`, until it says nothing does.
    fn frames(&self) {
        SHELL.with(|shell| {
            let mut shell = shell.borrow_mut();
            let Some(shell) = shell.as_mut() else { return };
            if shell.link.is_none() {
                // SAFETY: objc2 rule: `frame:` is `Target`'s, taking the display link.
                let link = unsafe {
                    CADisplayLink::displayLinkWithTarget_selector(&shell.target, sel!(frame:))
                };
                // SAFETY: objc2 rule: the main run loop, in its common modes.
                unsafe {
                    link.addToRunLoop_forMode(&NSRunLoop::mainRunLoop(), NSRunLoopCommonModes)
                };
                shell.link = Some(link);
            }
            if let Some(link) = &shell.link {
                link.setPaused(false);
            }
        });
    }
}

/// A frame of the display: `tick` with its time (ms, CADisplayLink's clock); paused once nothing
/// moves.
pub fn frame(link: &CADisplayLink) {
    let started = std::time::Instant::now();
    let more = rocx_native::tick(link.timestamp() * 1000.0);
    // What the frames cost, said when they stop or every 120 (as Android's Frames.kt says it).
    let took = started.elapsed().as_secs_f64() * 1000.0;
    let said = FRAMES.with(|frames| {
        let (count, spent, most) = &mut *frames.borrow_mut();
        *count += 1;
        *spent += took;
        *most = most.max(took);
        if *count == 120 || !more {
            let said = format!(
                "frames: {count} ticks, {:.3} ms each, at most {:.3} ms{}",
                *spent / *count as f64,
                most,
                if more { "" } else { "; nothing moves now" }
            );
            (*count, *spent, *most) = (0, 0.0, 0.0);
            Some(said)
        } else {
            None
        }
    });
    if let Some(said) = said {
        log(Level::Debug, &said);
    }
    if !more {
        link.setPaused(true);
    }
}

thread_local! {
    /// The display link's ticks since it last said them: how many, their time, the longest.
    static FRAMES: RefCell<(u64, f64, f64)> = const { RefCell::new((0, 0.0, 0.0)) };
}

/// The screen tapped: the topmost of the page's views at the finger (classes.rs's hitTest looks
/// past a box's bounds, as a browser hits what is painted), then up from it to the first that takes
/// a tap: a link's run in a text, a checkbox or radio (toggled), a select (its list), an element
/// with a click handler or a default action (`click`). A field takes its own touches.
pub fn tapped(recognizer: &UIGestureRecognizer) {
    if recognizer.state() != UIGestureRecognizerState::Ended {
        return;
    }
    let Some(stage) = applier::with(|applier| applier.stage()) else { return };
    let point = recognizer.locationInView(Some(&stage));
    tap_at(&stage, point);
}

fn tap_at(stage: &UIView, point: CGPoint) {
    if applier::applying() {
        return;
    }
    let started = std::time::Instant::now();
    let mut at = stage.hitTest_withEvent(point, None);
    let mut took = None;
    while let Some(view) = at {
        let id = view.tag() as u64;
        if id != 0 {
            let kind = applier::with(|applier| applier.kind(id).map(str::to_string)).flatten();
            match kind.as_deref() {
                // A field focuses itself; a tap on it is no click.
                Some("input") | Some("textarea") => return,
                Some("checkbox") | Some("radio") => {
                    if let Some(checked) = applier::toggle(id) {
                        let value = checked.to_string();
                        view.setNeedsDisplay();
                        rocx_native::event(id, "click", &value);
                        rocx_native::event(id, "input", &value);
                        rocx_native::event(id, "change", &value);
                    }
                    took = Some(id);
                    break;
                }
                Some("select") => {
                    choose(id, &view);
                    took = Some(id);
                    break;
                }
                Some("text") => {
                    let local = stage.convertPoint_toView(point, Some(&view));
                    if let Some(link) = applier::link_at(id, local, view.bounds().size.width) {
                        rocx_native::event(link, "click", "");
                        took = Some(link);
                        break;
                    }
                }
                _ => {}
            }
            if applier::with(|applier| applier.clickable(id)).unwrap_or(false) {
                rocx_native::event(id, "click", "");
                took = Some(id);
                break;
            }
        }
        at = view.superview();
    }
    // A tap off the focused field blurs it and the keyboard goes, as in a phone's browser.
    stage.endEditing(true);
    if let Some(id) = took {
        log(
            Level::Info,
            &format!(
                "tap on #{id}: handled and the screen patched in {:.2} ms",
                started.elapsed().as_secs_f64() * 1000.0
            ),
        );
    }
}

/// A select's options as an action sheet; a choice is the select's `input` then `change` (D-139).
fn choose(id: u64, view: &UIView) {
    let Some(mtm) = MainThreadMarker::new() else { return };
    let Some((options, value)) = applier::with(|applier| applier.select(id)).flatten() else {
        return;
    };
    rocx_native::event(id, "focus", &value);
    let sheet = UIAlertController::alertControllerWithTitle_message_preferredStyle(
        None,
        None,
        UIAlertControllerStyle::ActionSheet,
        mtm,
    );
    let options =
        rocx_native::json::parse(&options).and_then(|o| o.into_array()).unwrap_or_default();
    for option in options {
        let label = option.get("label").and_then(|l| l.as_str()).unwrap_or("").to_string();
        let own = option.get("value").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let disabled = option.get("disabled").and_then(|d| d.as_bool()).unwrap_or(false);
        let shown = if own == value { format!("✓ {label}") } else { label };
        let handler = block2::RcBlock::new(move |_action: std::ptr::NonNull<UIAlertAction>| {
            rocx_native::event(id, "input", &own);
            rocx_native::event(id, "change", &own);
        });
        let action = UIAlertAction::actionWithTitle_style_handler(
            Some(&NSString::from_str(&shown)),
            UIAlertActionStyle::Default,
            Some(&handler),
            mtm,
        );
        action.setEnabled(!disabled);
        sheet.addAction(&action);
    }
    let cancel = UIAlertAction::actionWithTitle_style_handler(
        Some(&NSString::from_str("Cancel")),
        UIAlertActionStyle::Cancel,
        None,
        mtm,
    );
    sheet.addAction(&cancel);
    // On an iPad the sheet points at the select.
    if let Some(popover) = sheet.popoverPresentationController() {
        popover.setSourceView(Some(view));
        popover.setSourceRect(view.bounds());
    }
    SHELL.with(|shell| {
        if let Some(shell) = shell.borrow().as_ref() {
            shell.controller.presentViewController_animated_completion(&sheet, true, None);
        }
    });
}

/// A field's control event: `input` (typed), `focus`, `blur` (with `change` first when its text
/// changed since the focus), `enter` (the keyboard's return: `keydown` Enter, as Android's done key).
/// The screen scrolled (D-198): rocx-native tells what watches where it is on the screen
/// (`on:inview`, `on:passing`), which it works out from the screen's scroll (`scroll`).
pub fn screen_scrolled() {
    rocx_native::event(0, "screen:scroll", "");
}

pub fn field_event(field: &UITextField, name: &str) {
    if applier::applying() {
        return;
    }
    let id = field.tag() as u64;
    let now = field.text().map(|t| t.to_string()).unwrap_or_default();
    text_event(id, name, &now);
}

/// A text area's (its delegate's): `input`, `focus`, `blur`.
pub fn area_event(area: &UITextView, name: &str) {
    if applier::applying() {
        return;
    }
    let id = area.tag() as u64;
    let now = area.text().to_string();
    text_event(id, name, &now);
}

fn text_event(id: u64, name: &str, now: &str) {
    match name {
        "focus" => {
            applier::with(|applier| applier.focus_text(id, true, now));
            rocx_native::event(id, "focus", now);
        }
        "blur" => {
            if applier::with(|applier| applier.focus_text(id, false, now)).unwrap_or(false) {
                rocx_native::event(id, "change", now);
            }
            rocx_native::event(id, "blur", now);
        }
        "enter" => rocx_native::event(id, "keydown", "Enter"),
        _ => rocx_native::event(id, name, now),
    }
}

/// The keyboard's frame changed: the page's bottom is kept clear of it.
pub fn keyboard(notification: &NotificationRef) {
    let Some(info) = notification.userInfo() else { return };
    // SAFETY: UIKit's constant, set before any code runs and never changed.
    let Some(value) = info.objectForKey(unsafe { UIKeyboardFrameEndUserInfoKey }) else { return };
    let Some(value) = value.downcast_ref::<NSValue>() else { return };
    // SAFETY: objc2 rule: this key's value is an NSValue of a CGRect (UIKit's documentation).
    let frame = unsafe { value.CGRectValue() };
    applier::with(|applier| {
        let screen = applier.screen();
        let local = screen.convertRect_fromView(frame, None);
        let bounds = screen.bounds();
        let overlap = (bounds.origin.y + bounds.size.height - local.origin.y).max(0.0);
        screen.setContentInset(objc2_ui_kit::UIEdgeInsets {
            top: 0.0,
            left: 0.0,
            bottom: overlap,
            right: 0.0,
        });
    });
}

pub type NotificationRef = NSNotification;

/// A hardware keyboard's key (D-142): `keydown` or `keyup` on the focused field (else the body),
/// its value `<shift><ctrl><alt><meta><mod><key>\t<code>` as engine.rs's `KeyPress` reads it; `mod`
/// is ⌘ on Apple's platforms, as a browser on a Mac has it. Whether a handler took them.
pub fn presses(presses: &NSSet<UIPress>, down: bool) -> bool {
    let Some(mtm) = MainThreadMarker::new() else { return false };
    let mut taken = false;
    for press in presses.iter() {
        let Some(key) = press.key(mtm) else { continue };
        let Some((name, code)) = key_name(&key) else { continue };
        let flags = key.modifierFlags();
        let on = |flag: UIKeyModifierFlags| if flags.contains(flag) { '1' } else { '0' };
        let value = format!(
            "{}{}{}{}{}{name}\t{code}",
            on(UIKeyModifierFlags::Shift),
            on(UIKeyModifierFlags::Control),
            on(UIKeyModifierFlags::Alternate),
            on(UIKeyModifierFlags::Command),
            on(UIKeyModifierFlags::Command)
        );
        taken |= rocx_native::key(0, if down { "keydown" } else { "keyup" }, &value);
    }
    taken
}

/// A key's `KeyboardEvent.key` and `code`, from its HID usage and what it types.
fn key_name(key: &objc2_ui_kit::UIKey) -> Option<(String, String)> {
    let usage = key.keyCode().0 as i64;
    let named = |name: &str| Some((name.to_string(), name.to_string()));
    match usage {
        40 | 88 => return named("Enter"),
        41 => return named("Escape"),
        42 => return named("Backspace"),
        43 => return named("Tab"),
        44 => return Some((" ".into(), "Space".into())),
        57 => return named("CapsLock"),
        58..=69 => return named(&format!("F{}", usage - 57)),
        74 => return named("Home"),
        75 => return named("PageUp"),
        76 => return named("Delete"),
        77 => return named("End"),
        78 => return named("PageDown"),
        79 => return named("ArrowRight"),
        80 => return named("ArrowLeft"),
        81 => return named("ArrowDown"),
        82 => return named("ArrowUp"),
        224 => return Some(("Control".into(), "ControlLeft".into())),
        225 => return Some(("Shift".into(), "ShiftLeft".into())),
        226 => return Some(("Alt".into(), "AltLeft".into())),
        227 => return Some(("Meta".into(), "MetaLeft".into())),
        228 => return Some(("Control".into(), "ControlRight".into())),
        229 => return Some(("Shift".into(), "ShiftRight".into())),
        230 => return Some(("Alt".into(), "AltRight".into())),
        231 => return Some(("Meta".into(), "MetaRight".into())),
        _ => {}
    }
    let flags = key.modifierFlags();
    // What the key types with Shift alone held (⌘K is `k`, as in a browser).
    let typed = if flags.intersects(
        UIKeyModifierFlags::Command | UIKeyModifierFlags::Control | UIKeyModifierFlags::Alternate,
    ) {
        let plain = key.charactersIgnoringModifiers().to_string();
        if flags.contains(UIKeyModifierFlags::Shift) { plain.to_uppercase() } else { plain }
    } else {
        key.characters().to_string()
    };
    if typed.is_empty() {
        return None;
    }
    let code = match usage {
        4..=29 => format!("Key{}", (b'A' + (usage - 4) as u8) as char),
        30..=38 => format!("Digit{}", usage - 29),
        39 => "Digit0".into(),
        45 => "Minus".into(),
        46 => "Equal".into(),
        47 => "BracketLeft".into(),
        48 => "BracketRight".into(),
        49 => "Backslash".into(),
        51 => "Semicolon".into(),
        52 => "Quote".into(),
        53 => "Backquote".into(),
        54 => "Comma".into(),
        55 => "Period".into(),
        56 => "Slash".into(),
        _ => String::new(),
    };
    Some((typed, code))
}

// ---- Steps, for tests ----

/// The steps from `at` on, each after the last is done.
fn run_steps(steps: Vec<String>, at: usize) {
    let Some(step) = steps.get(at).cloned() else {
        log(Level::Info, "rocx-step: done");
        return;
    };
    let next = move |after_ms: u64, steps: Vec<String>| {
        let when = dispatch2::DispatchTime::NOW.time(after_ms as i64 * 1_000_000);
        let _ = DispatchQueue::main().after(when, move || run_steps(steps, at + 1));
    };
    let (name, arg) = step.split_once(':').unwrap_or((step.as_str(), ""));
    let arg = arg.replace('_', " ");
    log(Level::Info, &format!("rocx-step: {step}"));
    match name {
        "wait" => return next(arg.parse().unwrap_or(500), steps),
        "pause" => {
            let go = std::env::temp_dir().join(format!("go-{arg}"));
            log(Level::Info, &format!("rocx-step: paused {arg}"));
            wait_for(go, steps, at);
            return;
        }
        "tap" => tap_text(&arg),
        "type" => type_into(&arg),
        "enter" => {
            if let Some(field) =
                LAST_FIELD.with(|last| last.borrow().clone()).or_else(|| first_field(None))
            {
                field_event(&field, "enter");
            }
        }
        "dump" => dump(),
        _ => log(Level::Warn, &format!("rocx-step: unknown step {step}")),
    }
    next(250, steps);
}

fn wait_for(go: std::path::PathBuf, steps: Vec<String>, at: usize) {
    if go.exists() {
        let _ = std::fs::remove_file(&go);
        let when = dispatch2::DispatchTime::NOW.time(50_000_000);
        let _ = DispatchQueue::main().after(when, move || run_steps(steps, at + 1));
        return;
    }
    let when = dispatch2::DispatchTime::NOW.time(100_000_000);
    let _ = DispatchQueue::main().after(when, move || wait_for(go, steps, at));
}

/// The visible view that says `text` (its own text, a field's placeholder or value), tapped at its
/// centre as a finger would: the same hit test and walk up as a real tap.
fn tap_text(text: &str) {
    let Some(stage) = applier::with(|applier| applier.stage()) else { return };
    let views = applier::with(|applier| applier.each()).unwrap_or_default();
    // Where the field last typed into is: of several views that say the text (each column's
    // "Add"), the one nearest it.
    let near = LAST_FIELD.with(|last| {
        last.borrow()
            .as_ref()
            .map(|field| field.convertPoint_toView(CGPoint::new(0.0, 0.0), Some(&stage)))
    });
    let mut found: Option<(u64, Retained<UIView>)> = None;
    let mut best = (usize::MAX, f64::MAX);
    for (id, _kind, view) in views {
        if view.window().is_none() || view.isHidden() {
            continue;
        }
        // What the view says, or what VoiceOver says of it (D-161: an `aria-label`).
        let labelled = MainThreadMarker::new()
            .and_then(|mtm| view.accessibilityLabel(mtm))
            .map(|label| label.to_string());
        let Some(said) = applier::said(id).filter(|said| !said.trim().is_empty()).or(labelled)
        else {
            continue;
        };
        let said = said.replace('\u{fffc}', "");
        let said = said.trim();
        if said != text && !said.contains(text) {
            continue;
        }
        let length = if said == text { 0 } else { said.len() };
        let at = view.convertPoint_toView(CGPoint::new(0.0, 0.0), Some(&stage));
        let distance =
            near.map(|near| (at.x - near.x).hypot(at.y - near.y)).unwrap_or(at.y * 10000.0 + at.x);
        if (length, distance) < best {
            best = (length, distance);
            found = Some((id, view));
        }
    }
    let Some(found) = found else {
        log(Level::Warn, &format!("rocx-step: nothing says {text:?}"));
        return;
    };
    let (id, view) = found;
    // Scrolled into sight first, as a person scrolls to what they tap: each scroll view it is in.
    let mut above = view.superview();
    while let Some(each) = above {
        if let Some(scroll) = each.downcast_ref::<UIScrollView>() {
            let at = view.convertRect_toView(view.bounds(), Some(scroll));
            scroll.scrollRectToVisible_animated(at, false);
        }
        above = each.superview();
    }
    let size = view.bounds().size;
    // At the text's middle character (a link's run inside a paragraph), else the view's centre.
    let local = applier::point_of(id, text, size.width)
        .unwrap_or(CGPoint::new(size.width / 2.0, size.height / 2.0));
    let point = view.convertPoint_toView(local, Some(&stage));
    tap_at(&stage, point);
}

thread_local! {
    /// The field the last `type:` step typed into.
    static LAST_FIELD: RefCell<Option<Retained<UITextField>>> = const { RefCell::new(None) };
}

/// The first field from the top (then the left), or the first whose placeholder says `hint`.
fn first_field(hint: Option<&str>) -> Option<Retained<UITextField>> {
    let views = applier::with(|applier| applier.each()).unwrap_or_default();
    let stage = applier::with(|applier| applier.stage())?;
    let mut fields: Vec<((f64, f64), Retained<UITextField>)> = Vec::new();
    for (_, kind, view) in views {
        if kind != "input" || view.window().is_none() {
            continue;
        }
        if let Ok(field) = view.downcast::<UITextField>() {
            if let Some(hint) = hint
                && !field.placeholder().is_some_and(|said| said.to_string().contains(hint))
            {
                continue;
            }
            let at = field.convertPoint_toView(CGPoint::new(0.0, 0.0), Some(&stage));
            fields.push(((at.y, at.x), field));
        }
    }
    fields.sort_by(|a, b| a.0.0.total_cmp(&b.0.0).then(a.0.1.total_cmp(&b.0.1)));
    fields.into_iter().next().map(|(_, field)| field)
}

/// Text typed (`type:<text>`, or `type:<placeholder>=<text>`) into the first field from the top,
/// or the one whose placeholder says that, by UIKit's text input (`insertText:`, as the keyboard
/// types), after it takes the focus.
fn type_into(arg: &str) {
    let (hint, text) = match arg.split_once('=') {
        Some((hint, text)) => (Some(hint), text),
        None => (None, arg),
    };
    let Some(field) = first_field(hint) else {
        log(Level::Warn, &format!("rocx-step: no field to type into ({arg})"));
        return;
    };
    // Scrolled into sight, as `tap:` scrolls.
    let mut above = field.superview();
    while let Some(each) = above {
        if let Some(scroll) = each.downcast_ref::<UIScrollView>() {
            let at = field.convertRect_toView(field.bounds(), Some(scroll));
            scroll.scrollRectToVisible_animated(at, false);
        }
        above = each.superview();
    }
    field.becomeFirstResponder();
    for char in text.chars() {
        let one = NSString::from_str(&char.to_string());
        // SAFETY: objc2 rule: UITextField's `insertText:` (UIKeyInput), an NSString, returning
        // nothing.
        unsafe {
            let _: () = msg_send![&*field, insertText: &*one];
        }
    }
    LAST_FIELD.with(|last| *last.borrow_mut() = Some(field));
}

/// The views on the screen: each one's id, kind, frame on the screen and what it says.
fn dump() {
    let Some(stage) = applier::with(|applier| applier.stage()) else { return };
    let title = applier::with(|applier| applier.title.clone()).unwrap_or_default();
    log(Level::Info, &format!("rocx-dump: title {title:?}"));
    fn walk(view: &UIView, stage: &UIView, depth: usize) {
        let id = view.tag() as u64;
        if id != 0 && !view.isHidden() {
            let frame = view.convertRect_toView(view.bounds(), Some(stage));
            let kind = applier::with(|applier| applier.kind(id).map(str::to_string))
                .flatten()
                .unwrap_or_default();
            let said = applier::said(id)
                .map(|s| format!(" {:?}", s.chars().take(60).collect::<String>()))
                .unwrap_or_default();
            let value = view
                .downcast_ref::<UITextField>()
                .map(|f| {
                    format!(" value={:?}", f.text().map(|t| t.to_string()).unwrap_or_default())
                })
                .unwrap_or_default();
            log(
                Level::Info,
                &format!(
                    "rocx-dump: {}#{id} {kind} [{:.0} {:.0} {:.0}x{:.0}]{said}{value}",
                    "  ".repeat(depth),
                    frame.origin.x,
                    frame.origin.y,
                    frame.size.width,
                    frame.size.height
                ),
            );
        }
        let children = view.subviews();
        for at in 0..children.count() {
            walk(&children.objectAtIndex(at), stage, if id != 0 { depth + 1 } else { depth });
        }
    }
    walk(&stage, &stage, 0);
}
