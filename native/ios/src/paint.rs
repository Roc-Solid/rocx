//! A view's CSS paint (D-137's `style.*` properties, native/core/src/native.rs's `paint`), on its
//! CALayer, as Android's `CssPaint` draws it: the background colour, gradients (a CAGradientLayer a
//! layer, the bottom one first), borders (the layer's own when every side is alike, else a shape
//! layer of the four sides), the corners' radii (px or a percentage of the box), the first outer
//! `box-shadow` (the layer's shadow), an inset ring and the outline (shape layers). Core Animation
//! draws it all; nothing is drawn by the CPU.

use objc2::rc::Retained;
use objc2_core_foundation::{CGPoint, CGRect, CGSize};
use objc2_core_graphics::{CGColor, CGMutablePath, CGPath};
use objc2_foundation::{NSArray, NSNumber};
use objc2_quartz_core::{
    CACornerMask, CAGradientLayer, CALayer, CAShapeLayer, kCAGradientLayerAxial,
    kCAGradientLayerConic, kCAGradientLayerRadial,
};
use objc2_ui_kit::UIView;

/// A colour the host sent (`#aarrggbb`): red, green, blue and alpha in 0..1.
pub fn rgba(value: &str) -> Option<[f64; 4]> {
    let hex = value.strip_prefix('#')?;
    let bits = u32::from_str_radix(hex, 16).ok()?;
    let (a, r, g, b) = match hex.len() {
        8 => (bits >> 24, (bits >> 16) & 0xff, (bits >> 8) & 0xff, bits & 0xff),
        6 => (0xff, bits >> 16, (bits >> 8) & 0xff, bits & 0xff),
        _ => return None,
    };
    Some([r as f64 / 255.0, g as f64 / 255.0, b as f64 / 255.0, a as f64 / 255.0])
}

pub fn cg(value: &str) -> Option<objc2_core_foundation::CFRetained<CGColor>> {
    rgba(value).map(|[r, g, b, a]| CGColor::new_srgb(r, g, b, a))
}

#[derive(Default)]
pub struct Paint {
    background: Option<String>,
    gradient: Option<String>,
    /// Each side's width (top right bottom left) and colour.
    border: Option<([f64; 4], [String; 4])>,
    border_style: Option<String>,
    /// Each corner's radius (top-left, top-right, bottom-right, bottom-left), and whether it is a
    /// percentage of the box.
    radius: [(f64, bool); 4],
    /// x y blur spread, and the colour.
    shadow: Option<([f64; 4], String)>,
    ring: Option<(f64, String)>,
    /// width offset colour style
    outline: Option<(f64, f64, String, String)>,
    gradients: Vec<Retained<CAGradientLayer>>,
    sides: Option<Retained<CAShapeLayer>>,
    ring_layer: Option<Retained<CAShapeLayer>>,
    outline_layer: Option<Retained<CAShapeLayer>>,
}

impl Paint {
    /// One of the host's paint properties set; whether it was one.
    pub fn set(&mut self, name: &str, value: &str) -> bool {
        let some = |value: &str| if value.is_empty() { None } else { Some(value.to_string()) };
        match name {
            "background" => self.background = some(value),
            "gradient" => self.gradient = some(value),
            "border" => {
                let parts: Vec<&str> = value.split(' ').collect();
                self.border = if parts.len() == 8 {
                    let widths = [0, 1, 2, 3].map(|at| parts[at].parse().unwrap_or(0.0));
                    Some((widths, [4, 5, 6, 7].map(|at| parts[at].to_string())))
                } else {
                    None
                };
            }
            "borderStyle" => self.border_style = some(value),
            "radius" => {
                let parts: Vec<&str> = value.split(' ').collect();
                self.radius = if parts.len() == 4 {
                    [0, 1, 2, 3].map(|at| {
                        (
                            parts[at].trim_end_matches('%').parse().unwrap_or(0.0),
                            parts[at].ends_with('%'),
                        )
                    })
                } else {
                    [(0.0, false); 4]
                };
            }
            "shadow" => {
                let parts: Vec<&str> = value.split(' ').collect();
                self.shadow = if parts.len() == 5 {
                    Some((
                        [0, 1, 2, 3].map(|at| parts[at].parse().unwrap_or(0.0)),
                        parts[4].to_string(),
                    ))
                } else {
                    None
                };
            }
            "ring" => {
                let parts: Vec<&str> = value.split(' ').collect();
                self.ring = if parts.len() == 2 {
                    Some((parts[0].parse().unwrap_or(0.0), parts[1].to_string()))
                } else {
                    None
                };
            }
            "outline" => {
                let parts: Vec<&str> = value.split(' ').collect();
                self.outline = if parts.len() >= 3 {
                    Some((
                        parts[0].parse().unwrap_or(0.0),
                        parts[1].parse().unwrap_or(0.0),
                        parts[2].to_string(),
                        parts.get(3).unwrap_or(&"solid").to_string(),
                    ))
                } else {
                    None
                };
            }
            _ => return false,
        }
        true
    }

    /// The corners' radii in points for a box of `w` by `h`, scaled down as CSS does when they
    /// don't fit.
    fn radii(&self, w: f64, h: f64) -> [f64; 4] {
        let r = self.radius.map(|(r, percent)| if percent { r / 100.0 * w.min(h) } else { r });
        let mut scale: f64 = 1.0;
        let fit = |a: f64, b: f64, room: f64| {
            if a + b > room && a + b > 0.0 { room / (a + b) } else { 1.0 }
        };
        scale = scale
            .min(fit(r[0], r[1], w))
            .min(fit(r[3], r[2], w))
            .min(fit(r[0], r[3], h))
            .min(fit(r[1], r[2], h));
        r.map(|r| r * scale)
    }

    /// The paint applied to `view`'s layer, for its size (`w` by `h` points): again after each
    /// change and each new frame.
    pub fn apply(&mut self, view: &UIView, w: f64, h: f64) {
        let layer = view.layer();
        layer.setBackgroundColor(self.background.as_deref().and_then(cg).as_deref());
        // Corners: Core Animation rounds every masked corner alike, so unequal ones take the
        // biggest (most boxes round all four alike, or two).
        let radii = self.radii(w, h);
        let biggest = radii.iter().cloned().fold(0.0, f64::max);
        layer.setCornerRadius(biggest);
        let mut corners = CACornerMask::empty();
        for (at, corner) in [
            CACornerMask::LayerMinXMinYCorner,
            CACornerMask::LayerMaxXMinYCorner,
            CACornerMask::LayerMaxXMaxYCorner,
            CACornerMask::LayerMinXMaxYCorner,
        ]
        .into_iter()
        .enumerate()
        {
            if radii[at] > 0.0 {
                corners |= corner;
            }
        }
        layer.setMaskedCorners(if corners.is_empty() { CACornerMask::all() } else { corners });
        self.borders(&layer, w, h, biggest);
        // The shadow: the layer's own, its path the box grown by the spread and moved.
        match &self.shadow {
            Some(([x, y, blur, spread], colour)) => {
                let [r, g, b, a] = rgba(colour).unwrap_or([0.0, 0.0, 0.0, 0.0]);
                layer.setShadowColor(Some(&CGColor::new_srgb(r, g, b, 1.0)));
                layer.setShadowOpacity(a as f32);
                layer.setShadowOffset(CGSize::new(*x, *y));
                layer.setShadowRadius(blur / 2.0);
                let rect = CGRect::new(
                    CGPoint::new(-spread, -spread),
                    CGSize::new((w + 2.0 * spread).max(0.0), (h + 2.0 * spread).max(0.0)),
                );
                let corner = (biggest + spread)
                    .max(0.0)
                    .min(rect.size.width / 2.0)
                    .min(rect.size.height / 2.0);
                // SAFETY: shell.rs's objc2 rule: a rectangle and corners, and no transform (null).
                let path =
                    unsafe { CGPath::with_rounded_rect(rect, corner, corner, std::ptr::null()) };
                layer.setShadowPath(Some(&path));
            }
            None => {
                layer.setShadowOpacity(0.0);
                layer.setShadowPath(None);
            }
        }
        self.gradients(&layer, w, h, biggest);
        self.ring_and_outline(&layer, w, h, biggest);
    }

    fn borders(&mut self, layer: &CALayer, w: f64, h: f64, corner: f64) {
        let Some((widths, colours)) = &self.border else {
            layer.setBorderWidth(0.0);
            if let Some(sides) = self.sides.take() {
                sides.removeFromSuperlayer();
            }
            return;
        };
        let same_width = widths.iter().all(|width| (width - widths[0]).abs() < 0.01);
        let same_colour = colours.iter().all(|colour| colour == &colours[0]);
        let dashed = self.border_style.is_some();
        if same_width && same_colour && !dashed {
            layer.setBorderWidth(widths[0]);
            layer.setBorderColor(cg(&colours[0]).as_deref());
            if let Some(sides) = self.sides.take() {
                sides.removeFromSuperlayer();
            }
            return;
        }
        layer.setBorderWidth(0.0);
        let sides = self.sides.get_or_insert_with(|| {
            let shape = CAShapeLayer::new();
            layer.addSublayer(&shape);
            shape
        });
        sides.setFrame(CGRect::new(CGPoint::new(0.0, 0.0), CGSize::new(w, h)));
        if dashed && same_width && same_colour {
            // A dashed or dotted line around the box, along the border's middle.
            let inset = widths[0] / 2.0;
            let rect = CGRect::new(
                CGPoint::new(inset, inset),
                CGSize::new((w - widths[0]).max(0.0), (h - widths[0]).max(0.0)),
            );
            let r =
                (corner - inset).max(0.0).min(rect.size.width / 2.0).min(rect.size.height / 2.0);
            // SAFETY: shell.rs's objc2 rule: a rectangle and corners, and no transform (null).
            let path = unsafe { CGPath::with_rounded_rect(rect, r, r, std::ptr::null()) };
            sides.setPath(Some(&path));
            sides.setFillColor(None);
            sides.setStrokeColor(cg(&colours[0]).as_deref());
            sides.setLineWidth(widths[0]);
            let dash = if self.border_style.as_deref() == Some("dotted") {
                [widths[0], widths[0]]
            } else {
                [widths[0] * 3.0, widths[0] * 2.0]
            };
            let pattern = NSArray::from_retained_slice(&dash.map(NSNumber::new_f64));
            sides.setLineDashPattern(Some(&pattern));
            return;
        }
        // Sides apart: each a band along its edge, in its own colour (the first side's colour for
        // all, a shape layer having one fill; most boxes with sides apart draw one side).
        let path = CGMutablePath::new();
        let bands = [
            CGRect::new(CGPoint::new(0.0, 0.0), CGSize::new(w, widths[0])),
            CGRect::new(CGPoint::new(w - widths[1], 0.0), CGSize::new(widths[1], h)),
            CGRect::new(CGPoint::new(0.0, h - widths[2]), CGSize::new(w, widths[2])),
            CGRect::new(CGPoint::new(0.0, 0.0), CGSize::new(widths[3], h)),
        ];
        let mut colour = None;
        for (at, band) in bands.iter().enumerate() {
            if widths[at] > 0.0 && rgba(&colours[at]).is_some_and(|[_, _, _, a]| a > 0.0) {
                // SAFETY: shell.rs's objc2 rule: a path of ours, a rectangle, and no transform.
                unsafe { CGMutablePath::add_rect(Some(&path), std::ptr::null(), *band) };
                colour.get_or_insert_with(|| colours[at].clone());
            }
        }
        sides.setPath(Some(&path));
        sides.setFillColor(colour.as_deref().and_then(cg).as_deref());
        sides.setStrokeColor(None);
        sides.setLineDashPattern(None);
        // Rounded with the box.
        sides.setCornerRadius(corner);
        sides.setMasksToBounds(corner > 0.0);
    }

    fn gradients(&mut self, layer: &CALayer, w: f64, h: f64, corner: f64) {
        let specs: Vec<String> = self
            .gradient
            .as_deref()
            .map(|g| g.split(" | ").map(str::to_string).collect())
            .unwrap_or_default();
        while self.gradients.len() > specs.len() {
            if let Some(gone) = self.gradients.pop() {
                gone.removeFromSuperlayer();
            }
        }
        while self.gradients.len() < specs.len() {
            let added = CAGradientLayer::new();
            // Below what the view holds, above its background.
            layer.insertSublayer_atIndex(&added, self.gradients.len() as u32);
            self.gradients.push(added);
        }
        for (gradient, spec) in self.gradients.iter().zip(&specs) {
            gradient.setFrame(CGRect::new(CGPoint::new(0.0, 0.0), CGSize::new(w, h)));
            gradient.setCornerRadius(corner);
            gradient.setMasksToBounds(corner > 0.0);
            shade(gradient, spec, w, h);
        }
    }

    fn ring_and_outline(&mut self, layer: &CALayer, w: f64, h: f64, corner: f64) {
        let stroke =
            |slot: &mut Option<Retained<CAShapeLayer>>,
             rect: Option<(CGRect, f64, f64, String, Option<&str>)>| match rect {
                None => {
                    if let Some(gone) = slot.take() {
                        gone.removeFromSuperlayer();
                    }
                }
                Some((rect, r, width, colour, style)) => {
                    let shape = slot.get_or_insert_with(|| {
                        let shape = CAShapeLayer::new();
                        layer.addSublayer(&shape);
                        shape
                    });
                    shape.setFrame(CGRect::new(CGPoint::new(0.0, 0.0), CGSize::new(w, h)));
                    let r = r
                        .max(0.0)
                        .min(rect.size.width.max(0.0) / 2.0)
                        .min(rect.size.height.max(0.0) / 2.0);
                    // SAFETY: shell.rs's objc2 rule: a rectangle and corners, and no transform.
                    let path = unsafe { CGPath::with_rounded_rect(rect, r, r, std::ptr::null()) };
                    shape.setPath(Some(&path));
                    shape.setFillColor(None);
                    shape.setStrokeColor(cg(&colour).as_deref());
                    shape.setLineWidth(width);
                    let dash = match style {
                        Some("dotted") => Some([width, width]),
                        Some("dashed") => Some([width * 3.0, width * 2.0]),
                        _ => None,
                    };
                    shape.setLineDashPattern(
                        dash.map(|dash| NSArray::from_retained_slice(&dash.map(NSNumber::new_f64)))
                            .as_deref(),
                    );
                }
            };
        let ring = self.ring.as_ref().map(|(width, colour)| {
            let inset = width / 2.0;
            (
                CGRect::new(CGPoint::new(inset, inset), CGSize::new(w - width, h - width)),
                corner - inset,
                *width,
                colour.clone(),
                None,
            )
        });
        stroke(&mut self.ring_layer, ring);
        let outline = self.outline.as_ref().map(|(width, offset, colour, style)| {
            let grow = offset + width / 2.0;
            (
                CGRect::new(
                    CGPoint::new(-grow, -grow),
                    CGSize::new(w + 2.0 * grow, h + 2.0 * grow),
                ),
                if corner > 0.0 { corner + grow } else { 0.0 },
                *width,
                colour.clone(),
                Some(style.as_str()),
            )
        });
        stroke(&mut self.outline_layer, outline);
    }
}

/// A gradient layer set as the host's spec says: `linear <deg>`, `radial cx cy rx ry` or `conic
/// <deg>`, then `#aarrggbb@<0..1>` stops.
fn shade(layer: &CAGradientLayer, spec: &str, w: f64, h: f64) {
    let words: Vec<&str> = spec.split(' ').collect();
    let kind = words.first().copied().unwrap_or("linear");
    let head = match kind {
        "radial" => 5,
        "linear" | "conic" => 2,
        _ => 1,
    };
    let mut colours = Vec::new();
    let mut places = Vec::new();
    for stop in words.iter().skip(head) {
        let Some((colour, at)) = stop.split_once('@') else { continue };
        let Some(colour) = cg(colour) else { continue };
        colours.push(colour);
        places.push(NSNumber::new_f64(at.parse::<f64>().unwrap_or(0.0).clamp(0.0, 1.0)));
    }
    if colours.len() < 2 {
        // SAFETY: shell.rs's objc2 rule: no colours.
        unsafe { layer.setColors(None) };
        return;
    }
    let objects: Vec<&objc2::runtime::AnyObject> =
        colours.iter().map(|colour| -> &objc2::runtime::AnyObject { colour.as_ref() }).collect();
    let array = NSArray::from_slice(&objects);
    // SAFETY: shell.rs's objc2 rule: an array of CGColors, which a gradient layer's colours are.
    unsafe { layer.setColors(Some(&array)) };
    layer.setLocations(Some(&NSArray::from_retained_slice(&places)));
    match kind {
        "linear" => {
            // CSS's angle: 0 is up, clockwise; the line reaches the corners.
            let angle =
                words.get(1).and_then(|a| a.parse::<f64>().ok()).unwrap_or(180.0).to_radians();
            let (dx, dy) = (angle.sin(), -angle.cos());
            let half = (w / 2.0 * dx).abs() + (h / 2.0 * dy).abs();
            let (cx, cy) = (w / 2.0, h / 2.0);
            let unit = |x: f64, y: f64| {
                CGPoint::new(if w > 0.0 { x / w } else { 0.5 }, if h > 0.0 { y / h } else { 0.5 })
            };
            // SAFETY: Core Animation's constant, set before any code runs and never changed.
            layer.setType(unsafe { kCAGradientLayerAxial });
            layer.setStartPoint(unit(cx - dx * half, cy - dy * half));
            layer.setEndPoint(unit(cx + dx * half, cy + dy * half));
        }
        "radial" => {
            let cx = words.get(1).and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.5);
            let cy = words.get(2).and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.5);
            // Farthest corner, as CSS's default; the radii as shares of the box.
            let rx = (cx.max(1.0 - cx)) * std::f64::consts::SQRT_2;
            let ry = (cy.max(1.0 - cy)) * std::f64::consts::SQRT_2;
            // SAFETY: Core Animation's constant, set before any code runs and never changed.
            layer.setType(unsafe { kCAGradientLayerRadial });
            layer.setStartPoint(CGPoint::new(cx, cy));
            layer.setEndPoint(CGPoint::new(cx + rx, cy + ry));
        }
        _ => {
            let angle =
                words.get(1).and_then(|a| a.parse::<f64>().ok()).unwrap_or(0.0).to_radians();
            // SAFETY: Core Animation's constant, set before any code runs and never changed.
            layer.setType(unsafe { kCAGradientLayerConic });
            layer.setStartPoint(CGPoint::new(0.5, 0.5));
            layer.setEndPoint(CGPoint::new(0.5 + angle.sin() * 0.5, 0.5 - angle.cos() * 0.5));
        }
    }
}
