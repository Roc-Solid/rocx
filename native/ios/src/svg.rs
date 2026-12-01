//! An `<svg>` (D-137's `svg` property): the shapes native/core/src/svg.rs made of it, drawn by Core
//! Graphics, as Android's SvgView draws them on a canvas. `{"box":[x,y,w,h],"items":[…]}`: each
//! item a plain path (`M`, `L`, `C`, `Q`, `Z`, absolute) with its fill and stroke (`#aarrggbb`),
//! stroke width, cap, join, dashes and matrix, or a text at a point. The viewBox is fitted to the
//! view and centred (`xMidYMid meet`); with none, a user unit is a point.

use crate::paint;
use objc2_core_foundation::{
    CFIndex, CFMutableAttributedString, CFRange, CFString, CGAffineTransform, CGFloat, CGRect,
};
use objc2_core_graphics::{CGContext, CGLineCap, CGLineJoin, CGMutablePath, CGPath};
use objc2_core_text::{CTLine, kCTFontAttributeName, kCTForegroundColorAttributeName};
use rocx_native::json;

enum Item {
    Shape {
        path: objc2_core_foundation::CFRetained<CGMutablePath>,
        fill: Option<String>,
        stroke: Option<String>,
        width: f64,
        cap: CGLineCap,
        join: CGLineJoin,
        dash: Vec<f64>,
        offset: f64,
        matrix: Option<CGAffineTransform>,
    },
    Text {
        text: String,
        x: f64,
        y: f64,
        fill: String,
        size: f64,
        weight: i32,
        tabular: bool,
        anchor: String,
        matrix: Option<CGAffineTransform>,
    },
}

#[derive(Default)]
pub struct Drawing {
    said: String,
    view_box: Option<[f64; 4]>,
    items: Vec<Item>,
}

fn num(value: Option<&json::Value>) -> Option<f64> {
    match value? {
        json::Value::Number(json::Number::Whole(n)) => Some(*n as f64),
        json::Value::Number(json::Number::Negative(n)) => Some(*n as f64),
        json::Value::Number(json::Number::Fraction(n)) => Some(*n),
        json::Value::String(s) => s.parse().ok(),
        _ => None,
    }
}

fn path(d: &str) -> objc2_core_foundation::CFRetained<CGMutablePath> {
    let made = CGMutablePath::new();
    let p = Some(&*made);
    let tokens: Vec<&str> = d.split(' ').filter(|t| !t.is_empty()).collect();
    let number =
        |at: usize| -> CGFloat { tokens.get(at).and_then(|t| t.parse().ok()).unwrap_or(0.0) };
    let mut at = 0;
    let null = std::ptr::null();
    while at < tokens.len() {
        let op = tokens[at];
        let n = |k: usize| number(at + 1 + k);
        // SAFETY: shell.rs's objc2 rule: a path of ours, points by value, and no transform (null).
        unsafe {
            match op {
                "M" => CGMutablePath::move_to_point(p, null, n(0), n(1)),
                "L" => CGMutablePath::add_line_to_point(p, null, n(0), n(1)),
                "C" => {
                    CGMutablePath::add_curve_to_point(p, null, n(0), n(1), n(2), n(3), n(4), n(5))
                }
                "Q" => CGMutablePath::add_quad_curve_to_point(p, null, n(0), n(1), n(2), n(3)),
                "Z" => CGMutablePath::close_subpath(p),
                _ => {}
            }
        }
        at += 1 + match op {
            "M" | "L" => 2,
            "C" => 6,
            "Q" => 4,
            _ => 0,
        };
    }
    made
}

impl Drawing {
    pub fn set(&mut self, said: &str) {
        if said == self.said {
            return;
        }
        self.said = said.to_string();
        let drawing = json::parse(said).unwrap_or_default();
        self.view_box = drawing
            .get("box")
            .and_then(|b| b.as_array())
            .filter(|b| b.len() == 4)
            .map(|b| [0, 1, 2, 3].map(|at| num(b.get(at)).unwrap_or(0.0)));
        self.items = drawing
            .get("items")
            .and_then(|items| items.as_array())
            .map(|items| items.iter().filter_map(item).collect())
            .unwrap_or_default();
    }

    pub fn draw(&self, context: &CGContext, bounds: CGRect, inset: [f64; 4]) {
        let c = Some(context);
        let [top, right, bottom, left] = inset;
        let (w, h) = (bounds.size.width - left - right, bounds.size.height - top - bottom);
        if w <= 0.0 || h <= 0.0 {
            return;
        }
        CGContext::save_g_state(c);
        CGContext::clip_to_rect(
            c,
            CGRect::new(
                objc2_core_foundation::CGPoint::new(left, top),
                objc2_core_foundation::CGSize::new(w, h),
            ),
        );
        CGContext::translate_ctm(c, left, top);
        if let Some([x, y, bw, bh]) = self.view_box.filter(|b| b[2] > 0.0 && b[3] > 0.0) {
            let scale = (w / bw).min(h / bh);
            CGContext::translate_ctm(c, (w - bw * scale) / 2.0, (h - bh * scale) / 2.0);
            CGContext::scale_ctm(c, scale, scale);
            CGContext::translate_ctm(c, -x, -y);
        }
        for item in &self.items {
            CGContext::save_g_state(c);
            match item {
                Item::Shape { path, fill, stroke, width, cap, join, dash, offset, matrix } => {
                    if let Some(m) = matrix {
                        CGContext::concat_ctm(c, *m);
                    }
                    let shape: &CGPath = path;
                    if let Some(fill) = fill.as_deref().and_then(paint::cg) {
                        CGContext::add_path(c, Some(shape));
                        CGContext::set_fill_color_with_color(c, Some(&fill));
                        CGContext::fill_path(c);
                    }
                    if let Some(stroke) = stroke.as_deref().and_then(paint::cg) {
                        CGContext::add_path(c, Some(shape));
                        CGContext::set_stroke_color_with_color(c, Some(&stroke));
                        CGContext::set_line_width(c, *width);
                        CGContext::set_line_cap(c, *cap);
                        CGContext::set_line_join(c, *join);
                        if dash.len() >= 2 {
                            // SAFETY: `dash.len()` lengths at `dash.as_ptr()`, read during the call.
                            unsafe {
                                CGContext::set_line_dash(c, *offset, dash.as_ptr(), dash.len())
                            };
                        }
                        CGContext::stroke_path(c);
                    }
                }
                Item::Text { text, x, y, fill, size, weight, tabular, anchor, matrix } => {
                    if let Some(m) = matrix {
                        CGContext::concat_ctm(c, *m);
                    }
                    let font = crate::text::font(*size, *weight, false, "sans", *tabular);
                    let colour = paint::cg(fill).unwrap_or_else(|| {
                        objc2_core_graphics::CGColor::new_srgb(0.0, 0.0, 0.0, 1.0)
                    });
                    let attributed =
                        CFMutableAttributedString::new(None, 0).expect("an attributed string");
                    let length = text.encode_utf16().count() as CFIndex;
                    // SAFETY: shell.rs's objc2 rule: the new string's empty range replaced by the
                    // text, then its whole range (`length`, in UTF-16 units) given CoreText's
                    // attribute names (constants it never changes) with values of their types: the
                    // font, a UIFont, toll-free bridged with CTFont, and a CGColor.
                    unsafe {
                        CFMutableAttributedString::replace_string(
                            Some(&attributed),
                            CFRange { location: 0, length: 0 },
                            Some(&CFString::from_str(text)),
                        );
                        CFMutableAttributedString::set_attribute(
                            Some(&attributed),
                            CFRange { location: 0, length },
                            Some(kCTFontAttributeName),
                            Some(
                                &*(objc2::rc::Retained::as_ptr(&font)
                                    as *const objc2_core_foundation::CFType),
                            ),
                        );
                        CFMutableAttributedString::set_attribute(
                            Some(&attributed),
                            CFRange { location: 0, length },
                            Some(kCTForegroundColorAttributeName),
                            Some(&colour),
                        );
                    }
                    // SAFETY: shell.rs's objc2 rule: a line of the attributed string.
                    let line = unsafe { CTLine::with_attributed_string(&attributed) };
                    // SAFETY: null out-pointers, which CoreText takes as "not wanted".
                    let width = unsafe {
                        line.typographic_bounds(
                            std::ptr::null_mut(),
                            std::ptr::null_mut(),
                            std::ptr::null_mut(),
                        )
                    };
                    let dx = match anchor.as_str() {
                        "middle" => -width / 2.0,
                        "end" => -width,
                        _ => 0.0,
                    };
                    CGContext::set_text_matrix(
                        c,
                        CGAffineTransform { a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 0.0, ty: 0.0 },
                    );
                    CGContext::set_text_position(c, x + dx, *y);
                    // SAFETY: the drawing's context, alive while the view draws.
                    unsafe { line.draw(context) };
                }
            }
            CGContext::restore_g_state(c);
        }
        CGContext::restore_g_state(c);
    }
}

fn item(json: &json::Value) -> Option<Item> {
    let matrix = json.get("m").and_then(|m| m.as_array()).filter(|m| m.len() == 6).map(|m| {
        let v = [0, 1, 2, 3, 4, 5].map(|at| num(m.get(at)).unwrap_or(0.0));
        // SVG's matrix(a b c d e f) is Core Graphics' affine transform as it is.
        CGAffineTransform { a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5] }
    });
    let text = |key: &str| {
        json.get(key).and_then(|v| v.as_str()).filter(|s| !s.is_empty()).map(str::to_string)
    };
    if let Some(said) = json.get("text").and_then(|t| t.as_str()) {
        return Some(Item::Text {
            text: said.to_string(),
            x: num(json.get("x")).unwrap_or(0.0),
            y: num(json.get("y")).unwrap_or(0.0),
            fill: text("fill").unwrap_or_else(|| "#ff000000".into()),
            size: num(json.get("size")).unwrap_or(16.0),
            weight: num(json.get("weight")).unwrap_or(400.0) as i32,
            tabular: json.get("tabular").and_then(|t| t.as_bool()).unwrap_or(false),
            anchor: text("anchor").unwrap_or_default(),
            matrix,
        });
    }
    let (fill, stroke) = (text("fill"), text("stroke"));
    if fill.is_none() && stroke.is_none() {
        return None;
    }
    let cap = match text("cap").as_deref() {
        Some("round") => CGLineCap::Round,
        Some("square") => CGLineCap::Square,
        _ => CGLineCap::Butt,
    };
    let join = match text("join").as_deref() {
        Some("round") => CGLineJoin::Round,
        Some("bevel") => CGLineJoin::Bevel,
        _ => CGLineJoin::Miter,
    };
    let dash: Vec<f64> = json
        .get("dash")
        .and_then(|d| d.as_array())
        .map(|d| d.iter().filter_map(|v| num(Some(v))).collect())
        .unwrap_or_default();
    // A pathLength's dashes are in its units: scaled by the path's own length, roughly its
    // bounding box's perimeter (Core Graphics has no path length).
    let d = text("d").unwrap_or_default();
    let shape = path(&d);
    let mut offset = num(json.get("offset")).unwrap_or(0.0);
    let mut dash = dash;
    if let Some(length) = num(json.get("length")).filter(|l| *l > 0.0) {
        let bounds = CGPath::bounding_box(Some(&shape));
        let real = std::f64::consts::PI * (bounds.size.width + bounds.size.height) / 2.0;
        let scale = real / length;
        dash = dash.iter().map(|d| d * scale).collect();
        offset *= scale;
    }
    Some(Item::Shape {
        path: shape,
        fill,
        stroke,
        width: num(json.get("width")).unwrap_or(1.0),
        cap,
        join,
        dash,
        offset,
        matrix,
    })
}
