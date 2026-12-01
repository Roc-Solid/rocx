//! Applies a batch of the native host's ops (native/core/src/native.rs) to UIKit views, as
//! Android's Kotlin `Applier` applies them to Android's: views kept by the host's ids (each view's
//! `tag` is its id, so a touch finds it), a box a `RocxBox` whose children are where their frames
//! say, text a `RocxCanvas` drawing its CoreText lines (measured here for the host's layout), a box
//! that scrolls a UIScrollView around a `RocxBox` as big as what it holds (EXTENT), an `<svg>` a
//! canvas drawing its shapes, a checkbox or radio a canvas drawing a browser's look, a select a
//! canvas with its chosen label, fields UIKit's own (UITextField, UITextView), an image a
//! UIImageView. Every view's CSS paint is on its layer (`paint.rs`). Fixed views are on the
//! screen's layer, over the page, which scrolls.
//!
//! Ops: `1 CREATE id kind tag`, `2 SET id key value`, `3 CHILDREN id n ids…`, `4 DESTROY id`, `5 ROOT
//! id`, `6 TITLE text`, `7 FRAME id x y w h`, `8 EXTENT id w h`, `9 MOVE id x y w h`, `10 SNAPSHOT
//! id n ids…`; numbers little-endian, a string its UTF-8 length (u32) and bytes; sizes in CSS px,
//! which are iOS's points.

use crate::classes::{RocxBox, RocxCanvas, Target};
use crate::paint::{self, Paint};
use crate::svg::Drawing;
use crate::text::Text;
use objc2::rc::Retained;
use objc2::runtime::ProtocolObject;
use objc2::{MainThreadMarker, sel};
use objc2_core_foundation::{CGAffineTransform, CGPoint, CGRect, CGSize};
use objc2_core_graphics::CGContext;
use objc2_foundation::NSString;
use objc2_quartz_core::{CAShapeLayer, kCAFillRuleEvenOdd};
use objc2_ui_kit::{NSObjectUIAccessibility, UIAccessibilityIdentification};
use objc2_ui_kit::{
    NSTextAlignment, UIColor, UIControlEvents, UIGraphicsGetCurrentContext, UIImage, UIImageView,
    UIKeyboardType, UIScrollView, UITextAutocapitalizationType, UITextAutocorrectionType,
    UITextBorderStyle, UITextField, UITextFieldViewMode, UITextInputTraits, UITextView, UIView,
    UIViewContentMode,
};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};

/// What a canvas draws.
pub enum Drawn {
    Text(Text),
    Svg(Drawing, Text),
    /// A checkbox or radio: checked, whether it is a radio, its accent, disabled.
    Check {
        checked: bool,
        radio: bool,
        accent: Option<String>,
        disabled: bool,
        dark: bool,
    },
}

thread_local! {
    static APPLIER: RefCell<Option<Applier>> = const { RefCell::new(None) };
    /// What each canvas draws, by its id: apart from the applier, as a canvas draws while UIKit
    /// displays, never inside a batch.
    static DRAWN: RefCell<HashMap<u64, Drawn>> = RefCell::new(HashMap::new());
    /// While a batch is applied: what the applier does to a field isn't the user's typing.
    static APPLYING: Cell<bool> = const { Cell::new(false) };
}

pub struct Applier {
    mtm: MainThreadMarker,
    /// The controller's view: the page, the fixed layer and a page's picture over it.
    stage: Retained<UIView>,
    /// The page's scroll view: the root view is its content.
    screen: Retained<UIScrollView>,
    target: Retained<Target>,
    views: HashMap<u64, Retained<UIView>>,
    kinds: HashMap<u64, String>,
    /// A scrolling view's content: where its children go.
    contents: HashMap<u64, Retained<UIView>>,
    paints: HashMap<u64, Paint>,
    sizes: HashMap<u64, (f64, f64)>,
    clickable: HashSet<u64>,
    /// Elements that are `disabled` now: a tap on one does nothing, and it takes taps again once it
    /// isn't (its `click` isn't sent again: what listens on it didn't change).
    disabled: HashSet<u64>,
    /// Fields' types and the text each had when it took the focus (`change` on blur).
    field_types: HashMap<u64, String>,
    focused_with: HashMap<u64, String>,
    /// A select's options (JSON) and value.
    selects: HashMap<u64, (String, String)>,
    root: u64,
    root_frame: (f64, f64),
    root_extent: (f64, f64),
    layers: Vec<u64>,
    pub title: String,
    pub batches: u64,
    canvas: Option<String>,
}

pub fn init(
    mtm: MainThreadMarker,
    stage: Retained<UIView>,
    screen: Retained<UIScrollView>,
    target: Retained<Target>,
) {
    APPLIER.with(|applier| {
        *applier.borrow_mut() = Some(Applier {
            mtm,
            stage,
            screen,
            target,
            views: HashMap::new(),
            kinds: HashMap::new(),
            contents: HashMap::new(),
            paints: HashMap::new(),
            sizes: HashMap::new(),
            clickable: HashSet::new(),
            disabled: HashSet::new(),
            field_types: HashMap::new(),
            focused_with: HashMap::new(),
            selects: HashMap::new(),
            root: 0,
            root_frame: (0.0, 0.0),
            root_extent: (0.0, 0.0),
            layers: Vec::new(),
            title: String::new(),
            batches: 0,
            canvas: None,
        })
    });
}

/// The applier, if the screen is there.
pub fn with<R>(f: impl FnOnce(&mut Applier) -> R) -> Option<R> {
    APPLIER.with(|applier| {
        applier.try_borrow_mut().ok().and_then(|mut applier| applier.as_mut().map(f))
    })
}

pub fn applying() -> bool {
    APPLYING.with(Cell::get)
}

/// One batch, on the main thread.
pub fn apply(ops: &[u8]) {
    let started = std::time::Instant::now();
    APPLYING.with(|flag| flag.set(true));
    let done = with(|applier| {
        applier.walk(ops);
        applier.batches += 1;
        (applier.batches, applier.views.len())
    });
    APPLYING.with(|flag| flag.set(false));
    if let Some((batches, views)) = done
        && batches <= 2
    {
        rocx_native::log(
            rocx_native::Level::Info,
            &format!(
                "batch {batches}: {} bytes, {views} views, applied in {:.2} ms",
                ops.len(),
                started.elapsed().as_secs_f64() * 1000.0
            ),
        );
    }
}

/// A text view's size for the host's layout (`Platform::measure`).
pub fn measure(
    id: u64,
    content: &rocx_native::layout::Content,
    width: rocx_native::layout::Width,
) -> (f32, f32) {
    DRAWN.with(|drawn| match drawn.borrow_mut().get_mut(&id) {
        Some(Drawn::Text(text)) => text.measure(width),
        _ => rocx_native::layout::rough_measure(content, width),
    })
}

/// A canvas drawing itself (`drawRect:`), on the main thread while UIKit displays.
pub fn draw(view: &UIView) {
    let id = view.tag() as u64;
    let Some(context) = UIGraphicsGetCurrentContext() else { return };
    let bounds = view.bounds();
    DRAWN.with(|drawn| {
        let Ok(mut drawn) = drawn.try_borrow_mut() else { return };
        match drawn.get_mut(&id) {
            Some(Drawn::Text(text)) => text.draw(&context, bounds),
            Some(Drawn::Svg(drawing, look)) => drawing.draw(&context, bounds, look.inset()),
            Some(Drawn::Check { checked, radio, accent, disabled, dark }) => {
                check(&context, bounds, *checked, *radio, accent.as_deref(), *disabled, *dark)
            }
            None => {}
        }
    });
}

/// A browser's checkbox or radio, as big as its box: a ring or a rounded square, filled with
/// `accent-color` once checked (a radio's dot, a checkbox's tick).
fn check(
    context: &CGContext,
    bounds: CGRect,
    checked: bool,
    radio: bool,
    accent: Option<&str>,
    disabled: bool,
    dark: bool,
) {
    let c = Some(context);
    let size = bounds.size.width.min(bounds.size.height);
    if size <= 0.0 {
        return;
    }
    let accent = accent.and_then(paint::cg).unwrap_or_else(|| {
        if dark {
            objc2_core_graphics::CGColor::new_srgb(0.6, 0.78, 1.0, 1.0)
        } else {
            objc2_core_graphics::CGColor::new_srgb(0.0, 0.46, 1.0, 1.0)
        }
    });
    let stroke = (size / 13.0).max(1.0);
    let rect = CGRect::new(
        CGPoint::new(
            (bounds.size.width - size) / 2.0 + stroke / 2.0,
            (bounds.size.height - size) / 2.0 + stroke / 2.0,
        ),
        CGSize::new(size - stroke, size - stroke),
    );
    let corner = if radio { (size - stroke) / 2.0 } else { size * 2.0 / 13.0 };
    // SAFETY: shell.rs's objc2 rule: a rectangle and corners by value, and no transform (null).
    let shape = unsafe {
        objc2_core_graphics::CGPath::with_rounded_rect(rect, corner, corner, std::ptr::null())
    };
    CGContext::save_g_state(c);
    if disabled {
        CGContext::set_alpha(c, 0.5);
    }
    if checked && !radio {
        CGContext::add_path(c, Some(&shape));
        CGContext::set_fill_color_with_color(c, Some(&accent));
        CGContext::fill_path(c);
        // The tick.
        let white = objc2_core_graphics::CGColor::new_srgb(1.0, 1.0, 1.0, 1.0);
        CGContext::set_stroke_color_with_color(c, Some(&white));
        CGContext::set_line_width(c, (size / 7.0).max(1.5));
        CGContext::set_line_cap(c, objc2_core_graphics::CGLineCap::Round);
        CGContext::set_line_join(c, objc2_core_graphics::CGLineJoin::Round);
        let (x, y, s) = (rect.origin.x, rect.origin.y, rect.size.width);
        CGContext::move_to_point(c, x + s * 0.22, y + s * 0.52);
        CGContext::add_line_to_point(c, x + s * 0.42, y + s * 0.72);
        CGContext::add_line_to_point(c, x + s * 0.78, y + s * 0.3);
        CGContext::stroke_path(c);
    } else {
        let face = if dark {
            objc2_core_graphics::CGColor::new_srgb(0.23, 0.23, 0.23, 1.0)
        } else {
            objc2_core_graphics::CGColor::new_srgb(1.0, 1.0, 1.0, 1.0)
        };
        CGContext::add_path(c, Some(&shape));
        CGContext::set_fill_color_with_color(c, Some(&face));
        CGContext::fill_path(c);
        let edge = if checked {
            accent.clone()
        } else if dark {
            objc2_core_graphics::CGColor::new_srgb(0.55, 0.55, 0.55, 1.0)
        } else {
            objc2_core_graphics::CGColor::new_srgb(0.46, 0.46, 0.46, 1.0)
        };
        CGContext::add_path(c, Some(&shape));
        CGContext::set_stroke_color_with_color(c, Some(&edge));
        CGContext::set_line_width(c, stroke);
        CGContext::stroke_path(c);
        if checked && radio {
            let dot = size * 0.5;
            let inner = CGRect::new(
                CGPoint::new((bounds.size.width - dot) / 2.0, (bounds.size.height - dot) / 2.0),
                CGSize::new(dot, dot),
            );
            CGContext::set_fill_color_with_color(c, Some(&accent));
            CGContext::fill_ellipse_in_rect(c, inner);
        }
    }
    CGContext::restore_g_state(c);
}

struct Reader<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl Reader<'_> {
    fn more(&self) -> bool {
        self.at < self.bytes.len()
    }
    fn u8(&mut self) -> u8 {
        self.at += 1;
        self.bytes[self.at - 1]
    }
    fn u32(&mut self) -> u32 {
        self.at += 4;
        u32::from_le_bytes(self.bytes[self.at - 4..self.at].try_into().unwrap())
    }
    fn u64(&mut self) -> u64 {
        self.at += 8;
        u64::from_le_bytes(self.bytes[self.at - 8..self.at].try_into().unwrap())
    }
    fn f32(&mut self) -> f64 {
        self.at += 4;
        f32::from_le_bytes(self.bytes[self.at - 4..self.at].try_into().unwrap()) as f64
    }
    fn str(&mut self) -> String {
        let length = self.u32() as usize;
        self.at += length;
        String::from_utf8_lossy(&self.bytes[self.at - length..self.at]).into_owned()
    }
}

fn rect(x: f64, y: f64, w: f64, h: f64) -> CGRect {
    CGRect::new(CGPoint::new(x, y), CGSize::new(w.max(0.0), h.max(0.0)))
}

fn colour(value: &str) -> Option<Retained<UIColor>> {
    paint::rgba(value).map(|[r, g, b, a]| UIColor::colorWithRed_green_blue_alpha(r, g, b, a))
}

impl Applier {
    fn walk(&mut self, ops: &[u8]) {
        let mut r = Reader { bytes: ops, at: 0 };
        while r.more() {
            match r.u8() {
                1 => {
                    let id = r.u64();
                    let kind = r.str();
                    let tag = r.str();
                    self.create(id, &kind, &tag);
                }
                2 => {
                    let id = r.u64();
                    let key = r.str();
                    let value = r.str();
                    self.set(id, &key, &value);
                }
                3 => {
                    let id = r.u64();
                    let count = r.u32();
                    let ids: Vec<u64> = (0..count).map(|_| r.u64()).collect();
                    self.children(id, &ids);
                }
                4 => {
                    let id = r.u64();
                    self.destroy(id);
                }
                5 => {
                    let id = r.u64();
                    self.root(id);
                }
                6 => self.title = r.str(),
                7 | 9 => {
                    let id = r.u64();
                    let (x, y, w, h) = (r.f32(), r.f32(), r.f32(), r.f32());
                    self.frame(id, x, y, w, h);
                }
                8 => {
                    let id = r.u64();
                    let (w, h) = (r.f32(), r.f32());
                    self.extent(id, w, h);
                }
                10 => {
                    let id = r.u64();
                    let count = r.u32();
                    let holes: Vec<u64> = (0..count).map(|_| r.u64()).collect();
                    self.snapshot(id, &holes);
                }
                op => {
                    rocx_native::log(
                        rocx_native::Level::Error,
                        &format!("rocx ios: unknown op {op}"),
                    );
                    return;
                }
            }
        }
    }

    fn create(&mut self, id: u64, kind: &str, tag: &str) {
        let mtm = self.mtm;
        let view: Retained<UIView> = match kind {
            "text" | "select" => {
                DRAWN.with(|drawn| drawn.borrow_mut().insert(id, Drawn::Text(Text::default())));
                RocxCanvas::make(mtm)
            }
            "svg" => {
                DRAWN.with(|drawn| {
                    drawn.borrow_mut().insert(id, Drawn::Svg(Drawing::default(), Text::default()))
                });
                RocxCanvas::make(mtm)
            }
            "checkbox" | "radio" => {
                DRAWN.with(|drawn| {
                    drawn.borrow_mut().insert(
                        id,
                        Drawn::Check {
                            checked: false,
                            radio: kind == "radio",
                            accent: None,
                            disabled: false,
                            dark: self.dark(),
                        },
                    )
                });
                RocxCanvas::make(mtm)
            }
            "scrolly" | "scrollx" | "scrollxy" => {
                let scroll = UIScrollView::initWithFrame(mtm.alloc(), CGRect::ZERO);
                scroll.setShowsVerticalScrollIndicator(false);
                scroll.setShowsHorizontalScrollIndicator(false);
                scroll.setAlwaysBounceVertical(kind != "scrollx");
                let content = RocxBox::make(mtm);
                scroll.addSubview(&content);
                self.contents.insert(id, content);
                Retained::into_super(scroll)
            }
            "input" => {
                let field = UITextField::initWithFrame(mtm.alloc(), CGRect::ZERO);
                field.setBorderStyle(UITextBorderStyle::None);
                field.setAutocapitalizationType(UITextAutocapitalizationType::None);
                field.setAutocorrectionType(UITextAutocorrectionType::No);
                // SAFETY: shell.rs's objc2 rule: each action is `Target`'s, taking the field; the
                // field keeps its target weakly, and the target lives as long as the app.
                unsafe {
                    field.addTarget_action_forControlEvents(
                        Some(&self.target),
                        sel!(edited:),
                        UIControlEvents::EditingChanged,
                    );
                    field.addTarget_action_forControlEvents(
                        Some(&self.target),
                        sel!(began:),
                        UIControlEvents::EditingDidBegin,
                    );
                    field.addTarget_action_forControlEvents(
                        Some(&self.target),
                        sel!(ended:),
                        UIControlEvents::EditingDidEnd,
                    );
                    field.addTarget_action_forControlEvents(
                        Some(&self.target),
                        sel!(returned:),
                        UIControlEvents::PrimaryActionTriggered,
                    );
                }
                Retained::into_super(Retained::into_super(field))
            }
            "textarea" => {
                let area = UITextView::initWithFrame_textContainer(mtm.alloc(), CGRect::ZERO, None);
                area.setBackgroundColor(Some(&UIColor::clearColor()));
                area.setTextContainerInset(objc2_ui_kit::UIEdgeInsets {
                    top: 0.0,
                    left: 0.0,
                    bottom: 0.0,
                    right: 0.0,
                });
                area.textContainer().setLineFragmentPadding(0.0);
                area.setAutocapitalizationType(UITextAutocapitalizationType::None);
                // SAFETY: shell.rs's objc2 rule: the delegate, kept weakly, is the app's `Target`,
                // which outlives the view.
                unsafe { area.setDelegate(Some(ProtocolObject::from_ref(&*self.target))) };
                Retained::into_super(Retained::into_super(area))
            }
            "image" => {
                let image = UIImageView::initWithFrame(mtm.alloc(), CGRect::ZERO);
                image.setClipsToBounds(true);
                image.setContentMode(UIViewContentMode::ScaleToFill);
                Retained::into_super(image)
            }
            "layer" => {
                let layer = RocxBox::make(mtm);
                self.stage.addSubview(&layer);
                layer.setFrame(self.screen.frame());
                self.layers.push(id);
                layer
            }
            "video" => {
                rocx_native::log(
                    rocx_native::Level::Warn,
                    "rocx ios: <video> isn't on iOS yet: an empty box",
                );
                RocxBox::make(mtm)
            }
            _ => RocxBox::make(mtm),
        };
        view.setTag(id as isize);
        view.setAccessibilityIdentifier(Some(&NSString::from_str(&format!("rocx:{id}:<{tag}>"))));
        self.views.insert(id, view);
        self.kinds.insert(id, kind.to_string());
    }

    /// Whether the page is dark (its canvas colour's lightness), for a control's face.
    fn dark(&self) -> bool {
        self.canvas
            .as_deref()
            .and_then(paint::rgba)
            .is_some_and(|[r, g, b, _]| r * 0.299 + g * 0.587 + b * 0.114 < 0.5)
    }

    fn redraw(&self, id: u64) {
        if let Some(view) = self.views.get(&id) {
            view.setNeedsDisplay();
        }
    }

    fn set(&mut self, id: u64, key: &str, value: &str) {
        let Some(view) = self.views.get(&id).cloned() else { return };
        let kind = self.kinds.get(&id).cloned().unwrap_or_default();
        // A canvas's text (a text view's, a select's label, an svg's inset) takes every text key.
        let is_text = DRAWN.with(|drawn| match drawn.borrow_mut().get_mut(&id) {
            Some(Drawn::Text(text)) => {
                if key == "text" || key == "runs" || key.starts_with("style.") {
                    text.set(key, value);
                }
                true
            }
            Some(Drawn::Svg(drawing, look)) => {
                if key == "svg" {
                    drawing.set(value);
                } else if key.starts_with("style.") {
                    look.set(key, value);
                }
                true
            }
            _ => false,
        });
        if is_text {
            self.redraw(id);
        }
        if let Some(name) = key.strip_prefix("style.") {
            self.style(id, &view, &kind, name, value);
            return;
        }
        match key {
            "value" => {
                if kind == "select" {
                    self.selects.entry(id).or_default().1 = value.to_string();
                } else if let Some(field) = view.downcast_ref::<UITextField>() {
                    let now = field.text().map(|t| t.to_string()).unwrap_or_default();
                    if now != value {
                        field.setText(Some(&NSString::from_str(value)));
                    }
                } else if let Some(area) = view.downcast_ref::<UITextView>()
                    && area.text().to_string() != value
                {
                    area.setText(Some(&NSString::from_str(value)));
                }
            }
            "options" => self.selects.entry(id).or_default().0 = value.to_string(),
            "placeholder" => {
                if let Some(field) = view.downcast_ref::<UITextField>() {
                    let placeholder = NSString::from_str(value);
                    field.setPlaceholder(if value.is_empty() { None } else { Some(&placeholder) });
                }
            }
            "disabled" => {
                let off = value == "true";
                if let Some(field) = view.downcast_ref::<UITextField>() {
                    field.setEnabled(!off);
                } else if let Some(area) = view.downcast_ref::<UITextView>() {
                    area.setEditable(!off);
                }
                DRAWN.with(|drawn| {
                    if let Some(Drawn::Check { disabled, .. }) = drawn.borrow_mut().get_mut(&id) {
                        *disabled = off;
                    }
                });
                if off {
                    self.disabled.insert(id);
                } else {
                    self.disabled.remove(&id);
                }
                self.redraw(id);
            }
            "checked" => {
                DRAWN.with(|drawn| {
                    if let Some(Drawn::Check { checked, .. }) = drawn.borrow_mut().get_mut(&id) {
                        *checked = value == "true";
                    }
                });
                self.redraw(id);
            }
            "accent" => {
                DRAWN.with(|drawn| {
                    if let Some(Drawn::Check { accent, .. }) = drawn.borrow_mut().get_mut(&id) {
                        *accent = if value.is_empty() { None } else { Some(value.to_string()) };
                    }
                });
                self.redraw(id);
            }
            "click" => {
                if value == "true" {
                    self.clickable.insert(id);
                } else {
                    self.clickable.remove(&id);
                }
            }
            "src" => {
                if let Some(image) = view.downcast_ref::<UIImageView>() {
                    let loaded = if value.is_empty() {
                        None
                    } else {
                        UIImage::imageWithContentsOfFile(&NSString::from_str(value))
                    };
                    image.setImage(loaded.as_deref());
                }
            }
            "fit" => {
                if let Some(image) = view.downcast_ref::<UIImageView>() {
                    image.setContentMode(match value {
                        "contain" | "scale-down" => UIViewContentMode::ScaleAspectFit,
                        "cover" => UIViewContentMode::ScaleAspectFill,
                        "none" => UIViewContentMode::Center,
                        _ => UIViewContentMode::ScaleToFill,
                    });
                }
            }
            "alt" => view.setAccessibilityLabel(Some(&NSString::from_str(value)), self.mtm),
            // D-161: an element's `aria-label`, what VoiceOver says of the view, which it reaches.
            "label" => {
                let label = (!value.is_empty()).then(|| NSString::from_str(value));
                view.setAccessibilityLabel(label.as_deref(), self.mtm);
                view.setIsAccessibilityElement(!value.is_empty(), self.mtm);
            }
            "type" => {
                self.field_types.insert(id, value.to_string());
                if let Some(field) = view.downcast_ref::<UITextField>() {
                    field.setSecureTextEntry(value == "password");
                    field.setKeyboardType(match value {
                        "email" => UIKeyboardType::EmailAddress,
                        "number" => UIKeyboardType::DecimalPad,
                        "tel" => UIKeyboardType::PhonePad,
                        "url" => UIKeyboardType::URL,
                        _ => UIKeyboardType::Default,
                    });
                }
            }
            "autofocus" => {
                if value == "true" && view.downcast_ref::<UITextField>().is_some() {
                    // Once the batch is on the screen, as a browser focuses after the DOM change.
                    let field = dispatch2::MainThreadBound::new(view.clone(), self.mtm);
                    dispatch2::DispatchQueue::main().exec_async(move || {
                        if let Some(mtm) = MainThreadMarker::new() {
                            let _ = field.get(mtm).becomeFirstResponder();
                        }
                    });
                }
            }
            "canvas" => {
                self.canvas = Some(value.to_string());
                if let Some(colour) = colour(value) {
                    self.stage.setBackgroundColor(Some(&colour));
                    self.screen.setBackgroundColor(Some(&colour));
                    if let Some(window) = self.stage.window() {
                        window.setBackgroundColor(Some(&colour));
                    }
                }
            }
            "untouchable" => view.setUserInteractionEnabled(value != "true"),
            _ => {}
        }
    }

    fn style(&mut self, id: u64, view: &UIView, kind: &str, name: &str, value: &str) {
        match name {
            "background" | "gradient" | "border" | "borderStyle" | "radius" | "shadow" | "ring"
            | "outline" => {
                let paint = self.paints.entry(id).or_default();
                paint.set(name, value);
                let (w, h) = self.sizes.get(&id).copied().unwrap_or((0.0, 0.0));
                paint.apply(view, w, h);
            }
            // `overflow` other than visible: what it holds is cut at its edges (its corners'
            // shape, the layer's), a scroll view's content too.
            "clip" => {
                let on = value == "true";
                view.setClipsToBounds(on || kind.starts_with("scroll"));
            }
            "opacity" => view.setAlpha(value.parse().unwrap_or(1.0)),
            "visibility" => view.setHidden(value == "hidden"),
            "transform" => {
                let parts: Vec<f64> = value.split(' ').filter_map(|p| p.parse().ok()).collect();
                let (w, h) = self.sizes.get(&id).copied().unwrap_or((0.0, 0.0));
                view.setTransform(transform(&parts, w, h));
            }
            "untouchable" => view.setUserInteractionEnabled(value != "true"),
            "inset" => {
                // A field's padding: the text inside it (a canvas's is its Text's).
                let parts: Vec<f64> = value.split(' ').filter_map(|p| p.parse().ok()).collect();
                if let Some(field) = view.downcast_ref::<UITextField>() {
                    let left = parts.get(3).copied().unwrap_or(0.0);
                    if left > 0.0 {
                        let pad = RocxBox::make(self.mtm);
                        pad.setFrame(rect(0.0, 0.0, left, 1.0));
                        field.setLeftView(Some(&pad));
                        field.setLeftViewMode(UITextFieldViewMode::Always);
                    } else {
                        field.setLeftView(None);
                    }
                } else if let Some(area) = view.downcast_ref::<UITextView>()
                    && parts.len() == 4
                {
                    area.setTextContainerInset(objc2_ui_kit::UIEdgeInsets {
                        top: parts[0],
                        left: parts[3],
                        bottom: parts[2],
                        right: parts[1],
                    });
                }
            }
            "fontSize" | "fontWeight" | "italic" | "fontFamily" | "color" | "textAlign" => {
                self.field_look(id, view, name, value)
            }
            _ => {}
        }
    }

    /// A field's text look: its font, colour and alignment, as the host last set them.
    fn field_look(&mut self, id: u64, view: &UIView, name: &str, value: &str) {
        let is_field = view.downcast_ref::<UITextField>().is_some()
            || view.downcast_ref::<UITextView>().is_some();
        if !is_field {
            return;
        }
        let look = FIELD_LOOKS.with(|looks| {
            let mut looks = looks.borrow_mut();
            let look = looks.entry(id).or_default();
            look.insert(name.to_string(), value.to_string());
            look.clone()
        });
        let size = look.get("fontSize").and_then(|s| s.parse().ok()).unwrap_or(16.0);
        let weight = look.get("fontWeight").and_then(|w| w.parse().ok()).unwrap_or(400);
        let font = crate::text::font(
            size,
            weight,
            look.get("italic").is_some_and(|i| i == "true"),
            look.get("fontFamily").map(String::as_str).unwrap_or("sans"),
            false,
        );
        let align = match look.get("textAlign").map(String::as_str) {
            Some("center") => NSTextAlignment::Center,
            Some("right") | Some("end") => NSTextAlignment::Right,
            _ => NSTextAlignment::Natural,
        };
        let ink = look.get("color").and_then(|c| colour(c));
        if let Some(field) = view.downcast_ref::<UITextField>() {
            field.setFont(Some(&font));
            field.setTextAlignment(align);
            if let Some(ink) = ink {
                field.setTextColor(Some(&ink));
            }
        } else if let Some(area) = view.downcast_ref::<UITextView>() {
            area.setFont(Some(&font));
            area.setTextAlignment(align);
            if let Some(ink) = ink {
                area.setTextColor(Some(&ink));
            }
        }
    }

    /// Where a view's children go: a scrolling view's content, or the view.
    fn holder(&self, id: u64) -> Option<Retained<UIView>> {
        self.contents.get(&id).or_else(|| self.views.get(&id)).cloned()
    }

    fn children(&mut self, id: u64, ids: &[u64]) {
        let Some(parent) = self.holder(id) else { return };
        let mut at = 0;
        for child_id in ids {
            let Some(child) = self.views.get(child_id) else { continue };
            let subviews = parent.subviews();
            let here = (at < subviews.count()).then(|| subviews.objectAtIndex(at));
            if here.as_deref().map(|here| here as *const UIView) != Some(&**child as *const UIView)
            {
                parent.insertSubview_atIndex(child, at as isize);
            }
            at += 1;
        }
        loop {
            let subviews = parent.subviews();
            if subviews.count() <= at {
                break;
            }
            subviews.objectAtIndex(subviews.count() - 1).removeFromSuperview();
        }
    }

    fn frame(&mut self, id: u64, x: f64, y: f64, w: f64, h: f64) {
        let Some(view) = self.views.get(&id).cloned() else { return };
        if self.layers.contains(&id) {
            view.setFrame(self.screen.frame());
            return;
        }
        let (w, h) = if id == self.root {
            self.root_frame = (w, h);
            (w.max(self.root_extent.0), h.max(self.root_extent.1))
        } else {
            (w, h)
        };
        // Bounds and centre, not the frame: a transformed view's frame isn't its box.
        view.setBounds(rect(0.0, 0.0, w, h));
        view.setCenter(CGPoint::new(x + w / 2.0, y + h / 2.0));
        let changed = self.sizes.insert(id, (w, h)) != Some((w, h));
        if changed {
            if let Some(paint) = self.paints.get_mut(&id) {
                paint.apply(&view, w, h);
            }
            view.setNeedsDisplay();
        }
        if id == self.root {
            self.screen.setContentSize(CGSize::new(w, h));
        }
    }

    fn extent(&mut self, id: u64, w: f64, h: f64) {
        if id == self.root {
            self.root_extent = (w, h);
            let (fw, fh) = self.root_frame;
            let (w, h) = (fw.max(w), fh.max(h));
            if let Some(view) = self.views.get(&id) {
                view.setBounds(rect(0.0, 0.0, w, h));
                view.setCenter(CGPoint::new(w / 2.0, h / 2.0));
            }
            self.screen.setContentSize(CGSize::new(w, h));
            return;
        }
        if let (Some(content), Some(view)) = (self.contents.get(&id), self.views.get(&id))
            && let Some(scroll) = view.downcast_ref::<UIScrollView>()
        {
            content.setFrame(rect(0.0, 0.0, w, h));
            scroll.setContentSize(CGSize::new(w, h));
        }
    }

    fn destroy(&mut self, id: u64) {
        let Some(view) = self.views.remove(&id) else { return };
        view.removeFromSuperview();
        self.kinds.remove(&id);
        self.contents.remove(&id);
        self.paints.remove(&id);
        self.sizes.remove(&id);
        self.clickable.remove(&id);
        self.disabled.remove(&id);
        self.field_types.remove(&id);
        self.focused_with.remove(&id);
        self.selects.remove(&id);
        self.layers.retain(|layer| *layer != id);
        DRAWN.with(|drawn| drawn.borrow_mut().remove(&id));
        FIELD_LOOKS.with(|looks| looks.borrow_mut().remove(&id));
    }

    fn root(&mut self, id: u64) {
        let Some(view) = self.views.get(&id).cloned() else { return };
        self.root = id;
        let subviews = self.screen.subviews();
        for at in 0..subviews.count() {
            let each = subviews.objectAtIndex(at);
            if each.tag() != 0 {
                each.removeFromSuperview();
            }
        }
        self.screen.addSubview(&view);
    }

    /// A navigation's view transition (D-142, SNAPSHOT): the screen as it is now pictured by UIKit
    /// (`snapshotViewAfterScreenUpdates`), cut where its named views are (they stay, live, and show
    /// through), put over everything as view `id`, which the host's frames fade and take away.
    fn snapshot(&mut self, id: u64, holes: &[u64]) {
        if let Some(old) = self.views.remove(&id) {
            old.removeFromSuperview();
        }
        let bounds = self.stage.bounds();
        let Some(picture) = self.stage.snapshotViewAfterScreenUpdates(false) else { return };
        picture.setFrame(bounds);
        picture.setUserInteractionEnabled(false);
        if !holes.is_empty() {
            let mask = CAShapeLayer::new();
            let path = objc2_core_graphics::CGMutablePath::new();
            // SAFETY: shell.rs's objc2 rule: a path of ours, a rectangle, and no transform (null).
            unsafe {
                objc2_core_graphics::CGMutablePath::add_rect(Some(&path), std::ptr::null(), bounds)
            };
            for hole in holes {
                if let Some(view) =
                    self.views.get(hole).filter(|view| view.window().is_some() && !view.isHidden())
                {
                    let cut = view.convertRect_toView(view.bounds(), Some(&self.stage));
                    // SAFETY: as above.
                    unsafe {
                        objc2_core_graphics::CGMutablePath::add_rect(
                            Some(&path),
                            std::ptr::null(),
                            cut,
                        )
                    };
                }
            }
            mask.setPath(Some(&path));
            // SAFETY: Core Animation's constant, set before any code runs and never changed.
            mask.setFillRule(unsafe { kCAFillRuleEvenOdd });
            // SAFETY: shell.rs's objc2 rule: a shape layer of ours as the picture's mask.
            unsafe { picture.layer().setMask(Some(&mask)) };
        }
        self.stage.addSubview(&picture);
        picture.setTag(id as isize);
        self.views.insert(id, picture);
        self.kinds.insert(id, "page".into());
    }

    // ---- What the shell asks ----

    pub fn view(&self, id: u64) -> Option<Retained<UIView>> {
        self.views.get(&id).cloned()
    }

    pub fn kind(&self, id: u64) -> Option<&str> {
        self.kinds.get(&id).map(String::as_str)
    }

    pub fn clickable(&self, id: u64) -> bool {
        self.clickable.contains(&id) && !self.disabled.contains(&id)
    }

    pub fn screen(&self) -> Retained<UIScrollView> {
        self.screen.clone()
    }

    pub fn stage(&self) -> Retained<UIView> {
        self.stage.clone()
    }

    pub fn select(&self, id: u64) -> Option<(String, String)> {
        self.selects.get(&id).cloned()
    }

    /// The layer(s) follow the screen's frame (the safe area).
    pub fn place_layers(&self) {
        for id in &self.layers {
            if let Some(layer) = self.views.get(id) {
                layer.setFrame(self.screen.frame());
            }
        }
    }

    /// A field took the focus with this text, or lost it: whether its text changed since.
    pub fn focus_text(&mut self, id: u64, focused: bool, now: &str) -> bool {
        if focused {
            self.focused_with.insert(id, now.to_string());
            false
        } else {
            self.focused_with.remove(&id).is_some_and(|was| was != now)
        }
    }

    /// Each view with its id and kind (steps that find a view by what it says).
    pub fn each(&self) -> Vec<(u64, String, Retained<UIView>)> {
        self.views
            .iter()
            .map(|(id, view)| (*id, self.kinds.get(id).cloned().unwrap_or_default(), view.clone()))
            .collect()
    }
}

thread_local! {
    static FIELD_LOOKS: RefCell<HashMap<u64, HashMap<String, String>>> = RefCell::new(HashMap::new());
}

/// A text view's link at a point of it (its own coordinates).
pub fn link_at(id: u64, point: CGPoint, width: f64) -> Option<u64> {
    DRAWN.with(|drawn| match drawn.borrow_mut().get_mut(&id) {
        Some(Drawn::Text(text)) => text.link_at(point, width),
        _ => None,
    })
}

/// A checkbox's or radio's checked state flipped by a tap (a radio only turns on), and the new one.
pub fn toggle(id: u64) -> Option<bool> {
    DRAWN.with(|drawn| match drawn.borrow_mut().get_mut(&id) {
        Some(Drawn::Check { checked, radio, disabled, .. }) if !*disabled => {
            *checked = if *radio { true } else { !*checked };
            Some(*checked)
        }
        _ => None,
    })
}

/// Where `part` of a text view's text is drawn (its own coordinates), for steps.
pub fn point_of(id: u64, part: &str, width: f64) -> Option<CGPoint> {
    DRAWN.with(|drawn| match drawn.borrow_mut().get_mut(&id) {
        Some(Drawn::Text(text)) => text.point_of(part, width),
        _ => None,
    })
}

/// What a canvas says (its text), for steps.
pub fn said(id: u64) -> Option<String> {
    DRAWN.with(|drawn| match drawn.borrow().get(&id) {
        Some(Drawn::Text(text)) => Some(text.said().to_string()),
        _ => None,
    })
}

/// The applier's transform (`tx ty sx sy degrees ox oy`, ox/oy from the box's top left) as UIKit's
/// (about the view's centre).
fn transform(parts: &[f64], w: f64, h: f64) -> CGAffineTransform {
    if parts.len() != 7 {
        return CGAffineTransform { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };
    }
    let (tx, ty, sx, sy, degrees, ox, oy) =
        (parts[0], parts[1], parts[2], parts[3], parts[4], parts[5], parts[6]);
    // About (ox, oy): move the origin there, scale and rotate, move back; then translate. UIKit's
    // transforms are about the centre, so the origin is taken from it.
    let (px, py) = (ox - w / 2.0, oy - h / 2.0);
    let (cos, sin) = (degrees.to_radians().cos(), degrees.to_radians().sin());
    // M = T(tx,ty) · T(p) · R · S · T(-p), as a, b, c, d, tx, ty (column vectors).
    let (a, b, c, d) = (cos * sx, sin * sx, -sin * sy, cos * sy);
    let ex = px - (a * px + c * py) + tx;
    let ey = py - (b * px + d * py) + ty;
    CGAffineTransform { a, b, c, d, tx: ex, ty: ey }
}
