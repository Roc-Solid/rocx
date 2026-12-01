//! A block's inline content (D-137) as CoreText lays it out: its text as styled runs (each run's
//! size, weight, italic, family, letter spacing, colour, background, decoration, link and inline
//! gap), broken into lines by a CTTypesetter at a width, each line's height and baseline as CSS
//! gives them (a `line-height` in px, a unitless one times the line's biggest run, or the font's
//! own), and drawn as measured. The host's layout asks the size (`measure`: at most a width, on as
//! few lines as it can, or as narrow as its words let it), which is what is drawn: Android's
//! TextBox does the same with a StaticLayout.
//!
//! # Safety
//!
//! objc2 marks CoreText's and UIKit's calls unsafe where their types can't say all they need (see
//! shell.rs's header): here each is made on the main thread, on objects alive for the call (held in
//! a `Retained` or `CFRetained`), with a range inside the string it indexes (`0..length`, in UTF-16
//! units, as CoreText counts), out-pointers to locals or null where CoreText takes null, and an
//! attribute's value of the type CoreText documents for its name.

use crate::paint;
use objc2::rc::Retained;
use objc2_core_foundation::{
    CFAttributedString, CFIndex, CFMutableAttributedString, CFNumber, CFRange, CFRetained,
    CFString, CFType, CGAffineTransform, CGFloat, CGPoint, CGRect,
};
use objc2_core_graphics::CGContext;
use objc2_core_text::{
    CTLine, CTLineTruncationType, CTRunDelegate, CTRunDelegateCallbacks, CTTypesetter,
    kCTBackgroundColorAttributeName, kCTFontAttributeName, kCTForegroundColorAttributeName,
    kCTKernAttributeName, kCTRunDelegateAttributeName, kCTUnderlineStyleAttributeName,
};
use objc2_ui_kit::{UIFont, UIFontDescriptorSymbolicTraits, UIFontDescriptorSystemDesignSerif};
use rocx_native::json;
use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::c_void;
use std::ptr::NonNull;

/// A CF object as the CFType CoreText's attributes take.
fn cf<T: AsRef<CFType> + ?Sized>(object: &T) -> &CFType {
    object.as_ref()
}

/// A font as the CFType CoreText's attributes take: a UIFont is a CTFont on iOS.
fn font_cf(font: &UIFont) -> &CFType {
    // SAFETY: UIFont is toll-free bridged with CTFont on iOS (Apple's documentation), so a UIFont
    // is a CF object, which `CFType` is objc2's type for; the reference keeps the font's lifetime.
    unsafe { &*(font as *const UIFont as *const CFType) }
}

thread_local! {
    static FONTS: RefCell<HashMap<(u64, i32, bool, String, bool), Retained<UIFont>>> = RefCell::new(HashMap::new());
}

/// CSS's weight (100..900) as UIKit's (`UIFontWeight`: -0.8 ultra light .. 0.62 black).
fn weight_of(weight: i32) -> CGFloat {
    match weight {
        ..=150 => -0.8,
        151..=250 => -0.6,
        251..=350 => -0.4,
        351..=450 => 0.0,
        451..=550 => 0.23,
        551..=650 => 0.3,
        651..=750 => 0.4,
        751..=850 => 0.56,
        _ => 0.62,
    }
}

/// The system's font at a size, weight and family (`sans`, `mono`, `serif`), italic or not, its
/// digits tabular or not.
pub fn font(size: f64, weight: i32, italic: bool, family: &str, tabular: bool) -> Retained<UIFont> {
    let key = (size.to_bits(), weight, italic, family.to_string(), tabular);
    if let Some(font) = FONTS.with(|fonts| fonts.borrow().get(&key).cloned()) {
        return font;
    }
    let w = weight_of(weight);
    let mut made = match family {
        "mono" => UIFont::monospacedSystemFontOfSize_weight(size, w),
        _ if tabular => UIFont::monospacedDigitSystemFontOfSize_weight(size, w),
        _ => UIFont::systemFontOfSize_weight(size, w),
    };
    if family == "serif" || italic {
        // SAFETY: shell.rs's objc2 rule: a font's descriptor, on the main thread.
        let mut descriptor = unsafe { made.fontDescriptor() };
        // SAFETY: UIKit's constant, set before any code runs and never changed.
        let serif_design = unsafe { UIFontDescriptorSystemDesignSerif };
        if family == "serif"
            && let Some(serif) = descriptor.fontDescriptorWithDesign(serif_design)
        {
            descriptor = serif;
        }
        if italic
            && let Some(slanted) = descriptor.fontDescriptorWithSymbolicTraits(
                // SAFETY: shell.rs's objc2 rule: a descriptor's traits, on the main thread.
                unsafe { descriptor.symbolicTraits() }
                    | UIFontDescriptorSymbolicTraits::TraitItalic,
            )
        {
            descriptor = slanted;
        }
        made = UIFont::fontWithDescriptor_size(&descriptor, size);
    }
    FONTS.with(|fonts| fonts.borrow_mut().insert(key, made.clone()));
    made
}

/// How the host measures: a width to wrap at, on one line, or as narrow as the words let it.
pub use rocx_native::layout::Width;

#[derive(Default)]
pub struct Text {
    /// Each property the host set (`text`, `runs`, `style.fontSize`, `style.inset`…).
    pub props: HashMap<String, String>,
    built: Option<Built>,
    laid: Option<Laid>,
}

struct Built {
    attributed: CFRetained<CFMutableAttributedString>,
    typesetter: CFRetained<CTTypesetter>,
    length: usize,
    utf16: Vec<u16>,
    /// The runs that are links: their range and the element a tap on them goes to.
    links: Vec<(usize, usize, u64)>,
    /// The ranges struck through (CoreText draws underlines, not strikes), with their colour.
    strikes: Vec<(usize, usize, String, f64)>,
    /// Each run's font size, for a unitless line-height.
    sizes: Vec<(usize, usize, f64)>,
    size: f64,
}

struct Line {
    line: CFRetained<CTLine>,
    start: usize,
    length: usize,
    width: f64,
    height: f64,
    baseline: f64,
}

struct Laid {
    width: Option<f64>,
    lines: Vec<Line>,
    height: f64,
    widest: f64,
}

/// A gap run's width, its run delegate's (an inline element's margin, border and padding).
unsafe extern "C-unwind" fn gap_width(at: NonNull<c_void>) -> CGFloat {
    f64::from_bits(at.as_ptr() as usize as u64 >> 1 << 1) / 1.0
}
unsafe extern "C-unwind" fn gap_zero(_: NonNull<c_void>) -> CGFloat {
    0.0
}
static GAP: CTRunDelegateCallbacks = CTRunDelegateCallbacks {
    version: 1,
    dealloc: None,
    getAscent: Some(gap_zero),
    getDescent: Some(gap_zero),
    getWidth: Some(gap_width),
};

fn num(value: Option<&json::Value>) -> Option<f64> {
    match value? {
        json::Value::Number(json::Number::Whole(n)) => Some(*n as f64),
        json::Value::Number(json::Number::Negative(n)) => Some(*n as f64),
        json::Value::Number(json::Number::Fraction(n)) => Some(*n),
        json::Value::String(s) => s.parse().ok(),
        _ => None,
    }
}

fn text_of(value: Option<&json::Value>) -> Option<&str> {
    value.and_then(|value| value.as_str()).filter(|text| !text.is_empty())
}

impl Text {
    /// The host changed a property: the text is styled again, and laid out again, on its next use.
    pub fn set(&mut self, key: &str, value: &str) {
        if value.is_empty() {
            self.props.remove(key);
        } else {
            self.props.insert(key.to_string(), value.to_string());
        }
        // What doesn't change the text's layout keeps it.
        let paint_only = matches!(
            key,
            "style.background"
                | "style.gradient"
                | "style.border"
                | "style.borderStyle"
                | "style.radius"
                | "style.shadow"
                | "style.ring"
                | "style.outline"
                | "style.opacity"
                | "style.transform"
                | "style.visibility"
                | "style.clip"
                | "style.sticky"
                | "style.untouchable"
                | "style.inset"
                | "style.textAlign"
        );
        if !paint_only {
            self.built = None;
            self.laid = None;
        }
    }

    fn prop(&self, key: &str) -> Option<&str> {
        self.props.get(key).map(String::as_str)
    }

    fn nowrap(&self) -> bool {
        self.prop("style.nowrap") == Some("true")
    }

    fn ellipsis(&self) -> bool {
        self.prop("style.ellipsis") == Some("true")
    }

    /// Its padding and border (top right bottom left), which the text is drawn inside.
    pub fn inset(&self) -> [f64; 4] {
        let parts: Vec<f64> = self
            .prop("style.inset")
            .unwrap_or("")
            .split(' ')
            .filter_map(|p| p.parse().ok())
            .collect();
        if parts.len() == 4 { [parts[0], parts[1], parts[2], parts[3]] } else { [0.0; 4] }
    }

    fn build(&mut self) -> &Built {
        if self.built.is_none() {
            self.built = Some(self.make());
        }
        self.built.as_ref().unwrap()
    }

    fn make(&self) -> Built {
        let raw = self.prop("text").unwrap_or("");
        let utf16: Vec<u16> = raw.encode_utf16().collect();
        let length = utf16.len();
        let attributed = CFMutableAttributedString::new(None, 0).expect("an attributed string");
        // SAFETY: the empty range of a new string, replaced by a CFString alive for the call.
        unsafe {
            CFMutableAttributedString::replace_string(
                Some(&attributed),
                CFRange { location: 0, length: 0 },
                Some(&CFString::from_str(raw)),
            )
        };
        let size = self.prop("style.fontSize").and_then(|s| s.parse().ok()).unwrap_or(16.0);
        let weight = self.prop("style.fontWeight").and_then(|w| w.parse().ok()).unwrap_or(400);
        let italic = self.prop("style.italic") == Some("true");
        let family = self.prop("style.fontFamily").unwrap_or("sans").to_string();
        let tabular = self.prop("style.tabular") == Some("true");
        let all = CFRange { location: 0, length: length as CFIndex };
        // SAFETY: each call below passes a range inside the string (`all`, or a run's, clamped to
        // `length`) and a value of the type CoreText documents for the name: a CTFont for the
        // font, a CGColor for colours, a CFNumber for kerning and underline, a CTRunDelegate.
        let set = |range: CFRange, name: &CFString, value: &CFType| unsafe {
            CFMutableAttributedString::set_attribute(
                Some(&attributed),
                range,
                Some(name),
                Some(value),
            )
        };
        // SAFETY: CoreText's attribute names, constants it sets before any code runs and never
        // changes.
        let (font_name, colour_name, kern_name, underline_name, background_name, delegate_name) = unsafe {
            (
                kCTFontAttributeName, kCTForegroundColorAttributeName, kCTKernAttributeName,
                kCTUnderlineStyleAttributeName, kCTBackgroundColorAttributeName,
                kCTRunDelegateAttributeName,
            )
        };
        let base_font = font(size, weight, italic, &family, tabular);
        let colour = paint::cg(self.prop("style.color").unwrap_or("#ff000000"))
            .unwrap_or_else(|| objc2_core_graphics::CGColor::new_srgb(0.0, 0.0, 0.0, 1.0));
        let mut strikes = Vec::new();
        if length > 0 {
            set(all, font_name, font_cf(&base_font));
            set(all, colour_name, cf(&*colour));
            if let Some(spacing) =
                self.prop("style.letterSpacing").and_then(|s| s.parse::<f64>().ok())
            {
                set(all, kern_name, cf(&*CFNumber::new_f64(spacing)));
            }
            let decoration = self.prop("style.decoration").unwrap_or("");
            if decoration.contains("underline") {
                set(all, underline_name, cf(&*CFNumber::new_i32(1)));
            }
            if decoration.contains("line-through") {
                let colour = decoration
                    .split(' ')
                    .find(|word| word.starts_with('#'))
                    .unwrap_or(self.prop("style.color").unwrap_or("#ff000000"));
                strikes.push((0, length, colour.to_string(), size));
            }
        }
        let mut links = Vec::new();
        let mut sizes = Vec::new();
        if let Some(runs) =
            self.prop("runs").and_then(json::parse).and_then(|runs| runs.into_array())
        {
            for run in &runs {
                let start = (num(run.get("s")).unwrap_or(0.0) as usize).min(length);
                let end = (num(run.get("e")).unwrap_or(0.0) as usize).clamp(start, length);
                if start == end {
                    continue;
                }
                let range =
                    CFRange { location: start as CFIndex, length: (end - start) as CFIndex };
                let run_size = num(run.get("size"));
                let run_weight = num(run.get("weight")).map(|w| w as i32);
                let run_italic = run.get("italic").is_some();
                let run_family = text_of(run.get("family"));
                let run_tabular = text_of(run.get("tabular")) == Some("true");
                if run_size.is_some()
                    || run_weight.is_some()
                    || run_italic
                    || run_family.is_some()
                    || run_tabular
                {
                    let made = font(
                        run_size.unwrap_or(size),
                        run_weight.unwrap_or(weight),
                        run_italic || italic,
                        run_family.unwrap_or(&family),
                        run_tabular || tabular,
                    );
                    set(range, font_name, font_cf(&made));
                }
                if let Some(run_size) = run_size {
                    sizes.push((start, end, run_size));
                }
                if let Some(spacing) = num(run.get("spacing")) {
                    set(range, kern_name, cf(&*CFNumber::new_f64(spacing)));
                }
                if let Some(colour) = text_of(run.get("color")).and_then(paint::cg) {
                    set(range, colour_name, cf(&*colour));
                }
                if let Some(background) = text_of(run.get("bg")).and_then(paint::cg) {
                    set(range, background_name, cf(&*background));
                }
                if let Some(deco) = text_of(run.get("deco")) {
                    if deco.contains("underline") {
                        set(range, underline_name, cf(&*CFNumber::new_i32(1)));
                    }
                    if deco.contains("line-through") {
                        let colour = deco
                            .split(' ')
                            .find(|word| word.starts_with('#'))
                            .map(str::to_string)
                            .or_else(|| text_of(run.get("color")).map(str::to_string))
                            .unwrap_or_else(|| {
                                self.prop("style.color").unwrap_or("#ff000000").to_string()
                            });
                        strikes.push((start, end, colour, run_size.unwrap_or(size)));
                    }
                }
                if let Some(link) = run.get("k").and_then(|k| k.as_u64()) {
                    links.push((start, end, link));
                }
                if let Some(gap) = num(run.get("gap")) {
                    // Room in the line, drawn as nothing: the run delegate's width is the gap (its
                    // bits are the delegate's reference, a pointer never followed).
                    let bits = (gap.max(0.0).to_bits() >> 1 << 1).max(2) as usize;
                    if let Some(delegate) =
                        // SAFETY: `GAP` is a static's callbacks (version 1, no dealloc), alive for
                        // good; the reference is the gap's bits, which the callbacks read as a
                        // number and never follow.
                        unsafe {
                            CTRunDelegate::new(NonNull::from(&GAP), bits as *mut c_void)
                        }
                    {
                        set(range, delegate_name, cf(&*delegate));
                    }
                }
            }
        }
        // SAFETY: a typesetter of the attributed string, alive for the call (the typesetter keeps
        // its own copy).
        let typesetter = unsafe { CTTypesetter::with_attributed_string(&attributed) };
        Built { attributed, typesetter, length, utf16, links, strikes, sizes, size }
    }

    /// The lines at a width (none: only hard breaks break), as CSS stacks them.
    fn lay(&mut self, width: Option<f64>) -> &Laid {
        if self.laid.as_ref().is_some_and(|laid| laid.width == width) {
            return self.laid.as_ref().unwrap();
        }
        let line_height = self.prop("style.lineHeight").and_then(|l| l.parse::<f64>().ok());
        let line_scale = self.prop("style.lineScale").and_then(|l| l.parse::<f64>().ok());
        let max_lines = self
            .prop("style.maxLines")
            .and_then(|m| m.parse::<usize>().ok())
            .or(if self.nowrap() && self.ellipsis() { Some(1) } else { None });
        let ellipsis = self.ellipsis();
        let built = self.build();
        let mut lines = Vec::new();
        let mut start = 0usize;
        let wrap = width.unwrap_or(1.0e7).max(1.0);
        while start < built.length {
            // SAFETY: `start` is inside the string (`< length`).
            let mut count =
                unsafe { built.typesetter.suggest_line_break(start as CFIndex, wrap) } as usize;
            if count == 0 {
                count = 1;
            }
            // SAFETY: the range CoreText suggested from `start` (at least one unit), inside the string.
            let mut line = unsafe {
                built
                    .typesetter
                    .line(CFRange { location: start as CFIndex, length: count as CFIndex })
            };
            let last =
                max_lines.is_some_and(|max| lines.len() + 1 == max) && start + count < built.length;
            if (last || (ellipsis && width.is_some())) && ellipsis {
                // What doesn't fit is cut with an ellipsis, in the look of the line's first run.
                // SAFETY: from `start` to the string's end, inside it.
                let rest = unsafe {
                    built.typesetter.line(CFRange {
                        location: start as CFIndex,
                        length: (built.length - start) as CFIndex,
                    })
                };
                let mut range = CFRange { location: 0, length: 0 };
                // SAFETY: `start` is inside the string; `range` is a local, written by the call.
                let attributes =
                    unsafe { built.attributed.attributes(start as CFIndex, &mut range) };
                // SAFETY: a new attributed string of a CFString and the attributes just read (a
                // dictionary CoreText made, alive for the call).
                let dots = unsafe {
                    CFAttributedString::new(
                        None,
                        Some(&CFString::from_str("\u{2026}")),
                        attributes.as_deref(),
                    )
                };
                // SAFETY: a line of the attributed string, alive for the call.
                let token = dots.map(|dots| unsafe { CTLine::with_attributed_string(&dots) });
                // SAFETY: a line, a width and an ellipsis line (or none), all alive for the call.
                if let Some(cut) = unsafe {
                    rest.truncated_line(
                        width.unwrap_or(wrap),
                        CTLineTruncationType::End,
                        token.as_deref(),
                    )
                } {
                    line = cut;
                    if last {
                        count = built.length - start;
                    }
                }
            }
            let (mut ascent, mut descent, mut leading) = (0.0, 0.0, 0.0);
            // SAFETY: out-pointers to three locals.
            let full = unsafe { line.typographic_bounds(&mut ascent, &mut descent, &mut leading) };
            // SAFETY: a line alive for the call.
            let trailing = unsafe { line.trailing_whitespace_width() };
            let biggest = built
                .sizes
                .iter()
                .filter(|(s, e, _)| *s < start + count && *e > start)
                .map(|(_, _, size)| *size)
                .fold(built.size, f64::max);
            let height = match (line_height, line_scale) {
                (Some(px), _) => px,
                (None, Some(scale)) => scale * biggest,
                _ => ascent + descent + leading,
            };
            let baseline = (height - (ascent + descent)) / 2.0 + ascent;
            lines.push(Line {
                line,
                start,
                length: count,
                width: (full - trailing).max(0.0),
                height,
                baseline,
            });
            start += count;
            if max_lines.is_some_and(|max| lines.len() >= max) {
                break;
            }
        }
        let empty_height = line_height.unwrap_or_else(|| {
            line_scale.map(|scale| scale * built.size).unwrap_or(built.size * 1.2)
        });
        let height = if lines.is_empty() {
            empty_height
        } else {
            lines.iter().map(|line| line.height).sum()
        };
        let widest = lines.iter().map(|line| line.width).fold(0.0, f64::max);
        self.laid = Some(Laid { width, lines, height, widest });
        self.laid.as_ref().unwrap()
    }

    /// The widest word.
    fn min_content(&mut self) -> f64 {
        let built = self.build();
        let mut widest: f64 = 0.0;
        let mut at = 0;
        let space = |unit: u16| unit == b' ' as u16 || unit == b'\n' as u16 || unit == b'\t' as u16;
        while at < built.length {
            while at < built.length && space(built.utf16[at]) {
                at += 1;
            }
            let start = at;
            while at < built.length && !space(built.utf16[at]) {
                at += 1;
            }
            if at > start {
                // SAFETY: a word's range, `start..at`, inside the string.
                let line = unsafe {
                    built.typesetter.line(CFRange {
                        location: start as CFIndex,
                        length: (at - start) as CFIndex,
                    })
                };
                // SAFETY: null out-pointers, which CoreText takes as "not wanted".
                let width = unsafe {
                    line.typographic_bounds(
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                    )
                };
                widest = widest.max(width);
            }
        }
        widest
    }

    /// The text's size at a width, its padding left out (D-137's `Platform::measure`), in points.
    pub fn measure(&mut self, width: Width) -> (f32, f32) {
        let nowrap = self.nowrap();
        let ellipsis = self.ellipsis();
        let max_content = self.lay(None).widest;
        let (lay_at, reported) = match width {
            Width::MaxContent => (None, max_content.ceil() + 1.0),
            Width::MinContent => {
                if nowrap {
                    (None, max_content.ceil() + 1.0)
                } else {
                    let narrow = self.min_content().ceil() + 1.0;
                    (Some(narrow), narrow)
                }
            }
            Width::AtMost(room) => {
                let room = (room as f64).max(1.0);
                if nowrap && !ellipsis {
                    (None, max_content.ceil() + 1.0)
                } else if nowrap {
                    (Some(room), room)
                } else {
                    (Some(room), (max_content.ceil() + 1.0).min(room))
                }
            }
        };
        let height = self.lay(lay_at).height;
        (reported as f32, height.ceil() as f32)
    }

    /// Drawn in `bounds` (the view's), inside its inset, on a context whose y goes down.
    pub fn draw(&mut self, context: &CGContext, bounds: CGRect) {
        let [top, right, _bottom, left] = self.inset();
        let room = bounds.size.width - left - right;
        let nowrap = self.nowrap();
        let ellipsis = self.ellipsis();
        let align = self.prop("style.textAlign").unwrap_or("").to_string();
        let clip = self.prop("style.clip") == Some("true");
        let laid_at = if nowrap && !ellipsis { None } else { Some(room.max(1.0)) };
        let strikes = self.build().strikes.clone();
        let laid = self.lay(laid_at);
        let c = Some(context);
        CGContext::save_g_state(c);
        if clip {
            CGContext::clip_to_rect(c, bounds);
        }
        // CoreText's glyphs are drawn up: the text matrix flips them for UIKit's y-down context.
        CGContext::set_text_matrix(
            c,
            CGAffineTransform { a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 0.0, ty: 0.0 },
        );
        let mut y = top;
        for line in &laid.lines {
            let x = left
                + match align.as_str() {
                    "center" | "-webkit-center" => (room - line.width) / 2.0,
                    "right" | "end" | "-webkit-right" => room - line.width,
                    _ => 0.0,
                };
            let baseline = y + line.baseline;
            CGContext::set_text_position(c, x, baseline);
            // SAFETY: the drawing's context, alive while the view draws (its `drawRect:`).
            unsafe { line.line.draw(context) };
            for (start, end, colour, size) in &strikes {
                let (from, to) = ((*start).max(line.start), (*end).min(line.start + line.length));
                if from >= to {
                    continue;
                }
                // SAFETY: an index inside the line's range; a null secondary offset, not wanted.
                let x1 = x + unsafe {
                    line.line.offset_for_string_index(from as CFIndex, std::ptr::null_mut())
                };
                // SAFETY: as above.
                let x2 = x + unsafe {
                    line.line.offset_for_string_index(to as CFIndex, std::ptr::null_mut())
                };
                let through = baseline - size * 0.28;
                CGContext::set_stroke_color_with_color(c, paint::cg(colour).as_deref());
                CGContext::set_line_width(c, (size / 14.0).max(1.0));
                CGContext::move_to_point(c, x1, through);
                CGContext::add_line_to_point(c, x2, through);
                CGContext::stroke_path(c);
            }
            y += line.height;
        }
        CGContext::restore_g_state(c);
    }

    /// The link a point of the view is on (the element a tap there goes to), if any.
    pub fn link_at(&mut self, point: CGPoint, width: f64) -> Option<u64> {
        if self.prop("runs").is_none_or(|runs| !runs.contains("\"k\"")) {
            return None;
        }
        let [top, right, _, left] = self.inset();
        let room = width - left - right;
        let laid_at = if self.nowrap() && !self.ellipsis() { None } else { Some(room.max(1.0)) };
        let links = self.build().links.clone();
        let laid = self.lay(laid_at);
        let mut y = top;
        for line in &laid.lines {
            if point.y >= y && point.y < y + line.height {
                // SAFETY: a point, by value; the line alive for the call.
                let index = unsafe {
                    line.line.string_index_for_position(CGPoint::new(point.x - left, 0.0))
                } as usize;
                let found = links
                    .iter()
                    .find(|(s, e, _)| index >= *s && index < *e)
                    .or_else(|| links.iter().find(|(s, e, _)| index > *s && index <= *e));
                return found.map(|(_, _, link)| *link);
            }
            y += line.height;
        }
        None
    }

    /// Where the middle of `part` of its text is drawn, in the view's coordinates (a step's tap on
    /// a link inside a paragraph lands on the link's run).
    pub fn point_of(&mut self, part: &str, width: f64) -> Option<CGPoint> {
        let said = self.prop("text").unwrap_or("");
        let at = said.find(part)?;
        let start = said[..at].encode_utf16().count();
        let middle = start + part.encode_utf16().count() / 2;
        let [top, right, _, left] = self.inset();
        let room = width - left - right;
        let laid_at = if self.nowrap() && !self.ellipsis() { None } else { Some(room.max(1.0)) };
        let align = self.prop("style.textAlign").unwrap_or("").to_string();
        let laid = self.lay(laid_at);
        let mut y = top;
        for line in &laid.lines {
            if middle >= line.start && middle < line.start + line.length.max(1) {
                let shift = match align.as_str() {
                    "center" | "-webkit-center" => (room - line.width) / 2.0,
                    "right" | "end" | "-webkit-right" => room - line.width,
                    _ => 0.0,
                };
                let x = left
                    + shift
                    // SAFETY: an index inside the string; a null secondary offset, not wanted.
                    + unsafe {
                        line.line.offset_for_string_index(middle as CFIndex, std::ptr::null_mut())
                    };
                return Some(CGPoint::new(x, y + line.height / 2.0));
            }
            y += line.height;
        }
        None
    }

    /// Its text, for steps that find a view by what it says.
    pub fn said(&self) -> &str {
        self.prop("text").unwrap_or("")
    }
}
