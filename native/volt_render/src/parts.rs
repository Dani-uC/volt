//! 3D models of the parts, built from simple solids. They match the
//! footprints the board editor uses.

use serde::Deserialize;

use crate::math::*;
use crate::prims::*;
use crate::scene::Mat;

#[derive(Deserialize, Clone)]
pub struct PartIn {
    #[serde(rename = "ref", default)]
    pub reference: String,
    #[serde(default)]
    pub fp: String,
    #[serde(default)]
    pub value: String,
    #[serde(default)]
    pub rot: i32,
    #[serde(default)]
    pub x: f32,
    #[serde(default)]
    pub y: f32,
    /// [x, y, drill, width, height] in the editor's frame, already turned.
    #[serde(default)]
    pub pads: Vec<[f32; 5]>,
    /// Printed text as strokes [ax, ay, bx, by], letters 1 unit high,
    /// centred on 0,0 with y down.
    #[serde(default)]
    pub mark: Vec<[f32; 4]>,
}

pub struct Builder {
    pub prims: Vec<Prim>,
    pub mats: Vec<Mat>,
    /// Board height in mm (z of the top face).
    pub zt: f32,
    /// Board size in the editor's frame, to flip y into the 3D frame.
    pub board_h: f32,
}

const UP: V3 = v3(0.0, 0.0, 1.0);

fn turn(rot: i32, px: f32, py: f32) -> (f32, f32) {
    match ((rot % 360) + 360) % 360 {
        90 => (-py, px),
        180 => (-px, -py),
        270 => (py, -px),
        _ => (px, py),
    }
}

impl Builder {
    pub fn new(zt: f32, board_h: f32) -> Builder {
        Builder { prims: Vec::new(), mats: Vec::new(), zt, board_h }
    }

    pub fn mat(&mut self, m: Mat) -> u16 {
        self.mats.push(m);
        (self.mats.len() - 1) as u16
    }

    fn world(&self, x: f32, y: f32) -> V3 {
        v3(x, self.board_h - y, 0.0)
    }

    fn cyl(&mut self, a: V3, b: V3, r: f32, mat: u16) {
        let d = b - a;
        let l = d.len();
        if l < 1e-5 {
            return;
        }
        self.prims.push(Prim {
            shape: Shape::Cyl { c: (a + b) * 0.5, a: d / l, r, hl: l * 0.5 },
            mat,
        });
    }

    fn sphere(&mut self, c: V3, r: f32, mat: u16) {
        self.prims.push(Prim { shape: Shape::Sphere { c, r }, mat });
    }

    fn ellipsoid(&mut self, c: V3, r: V3, mat: u16) {
        self.prims.push(Prim { shape: Shape::Ellipsoid { c, r }, mat });
    }

    fn boxy(&mut self, c: V3, ax: [V3; 3], h: V3, mat: u16) {
        self.prims.push(Prim { shape: Shape::Box { c, ax, h }, mat });
    }
}

// ----------------------------------------------------------------------
// materials
// ----------------------------------------------------------------------

fn metal(c: V3, rough: f32) -> Mat {
    Mat { base: c, metallic: 1.0, rough, emit: V3::ZERO }
}
fn plastic(c: V3, rough: f32) -> Mat {
    Mat { base: c, metallic: 0.0, rough, emit: V3::ZERO }
}

// ----------------------------------------------------------------------
// resistor colour code
// ----------------------------------------------------------------------

/// Number from text such as "4.7k", "100", "2M2" or "10 kΩ".
pub fn parse_value(s: &str) -> Option<f64> {
    let t: String = s.chars().filter(|c| !c.is_whitespace()).collect();
    let mut num = String::new();
    let mut rest = String::new();
    let mut seen_unit = false;
    for c in t.chars() {
        if !seen_unit && (c.is_ascii_digit() || c == '.') {
            num.push(c);
        } else {
            seen_unit = true;
            rest.push(c);
        }
    }
    if num.is_empty() {
        return None;
    }
    let base: f64 = num.parse().ok()?;
    let mult = match rest.chars().next() {
        Some('k') | Some('K') => 1e3,
        Some('M') => 1e6,
        Some('G') => 1e9,
        Some('m') => 1e-3,
        Some('u') | Some('µ') | Some('μ') => 1e-6,
        Some('n') => 1e-9,
        Some('p') => 1e-12,
        _ => 1.0,
    };
    let v = base * mult;
    if v.is_finite() && v > 0.0 {
        Some(v)
    } else {
        None
    }
}

/// First digit, second digit and multiplier exponent (-2 = silver,
/// -1 = gold) for a 4-band resistor.
pub fn bands(value: f64) -> (u8, u8, i32) {
    let mut exp = value.log10().floor() as i32 - 1;
    let mut mant = (value / 10f64.powi(exp)).round() as i32;
    if mant >= 100 {
        mant /= 10;
        exp += 1;
    }
    if mant < 10 {
        mant = 10;
    }
    (((mant / 10) % 10) as u8, (mant % 10) as u8, exp.clamp(-2, 9))
}

fn band_colour(i: i32) -> V3 {
    match i {
        0 => srgb(20, 20, 20),
        1 => srgb(110, 60, 25),
        2 => srgb(200, 30, 30),
        3 => srgb(235, 120, 20),
        4 => srgb(240, 210, 30),
        5 => srgb(40, 160, 60),
        6 => srgb(40, 80, 200),
        7 => srgb(140, 60, 190),
        8 => srgb(130, 130, 130),
        9 => srgb(240, 240, 240),
        -1 => srgb(212, 175, 55),
        _ => srgb(192, 192, 192),
    }
}

// ----------------------------------------------------------------------
// models
// ----------------------------------------------------------------------

struct Pad {
    p: V3,
    drill: f32,
    w: f32,
    h: f32,
}

pub fn add_part(b: &mut Builder, part: &PartIn) {
    let pads: Vec<Pad> = part
        .pads
        .iter()
        .map(|p| Pad { p: b.world(p[0], p[1]), drill: p[2], w: p[3], h: p[4] })
        .collect();
    if pads.is_empty() {
        return;
    }
    let centre = b.world(part.x, part.y);
    // Local axes in the 3D frame.
    let (lx, ly) = turn(part.rot, 1.0, 0.0);
    let ux = v3(lx, -ly, 0.0).norm();
    let (mx, my) = turn(part.rot, 0.0, 1.0);
    let uy = v3(mx, -my, 0.0).norm();

    let solder = b.mat(metal(srgb(214, 216, 220), 0.2));
    let zt = b.zt;
    for p in &pads {
        if p.drill > 0.0 {
            let r = 0.36 * p.w.max(p.h);
            b.ellipsoid(v3(p.p.x, p.p.y, zt + 0.05), v3(r, r, 0.42), solder);
            b.ellipsoid(v3(p.p.x, p.p.y, -0.05), v3(r, r, 0.42), solder);
        }
    }

    let name = part.fp.as_str();
    if name.starts_with("R_Axial") || name.starts_with("L_Axial") {
        axial(b, part, &pads, name.starts_with("L_Axial"));
    } else if name.starts_with("D_DO-35") {
        diode(b, &pads);
    } else if name.starts_with("C_Disc") {
        disc_cap(b, &pads);
        let (p1, p2) = (pads[0].p, pads[pads.len() - 1].p);
        let axis = (p2 - p1).norm().cross(UP).norm();
        let mid = (p1 + p2) * 0.5;
        // Both faces, so it can be read from either side.
        for side in [axis, -axis] {
            mark(b, &part.mark, v3(mid.x, mid.y, b.zt + 3.6) + side * 1.0, side, 3.8, 1.3);
        }
    } else if name.starts_with("LED") {
        led(b, part, &pads, centre);
    } else if name.starts_with("TO-92") {
        to92(b, &pads, ux, uy);
        // On the flat face.
        let m = if pads.len() >= 3 { pads[1].p } else { pads[0].p };
        let face = v3(m.x, m.y, b.zt + 2.9) + uy * 1.35;
        mark(b, &part.mark, face, uy, 4.0, 1.0);
    } else if name.starts_with("TO-220") {
        to220(b, &pads, ux, uy);
        let m = if pads.len() >= 3 { pads[1].p } else { pads[0].p };
        let face = v3(m.x, m.y, b.zt + 8.5) + uy * 2.25;
        mark(b, &part.mark, face, uy, 8.0, 1.8);
    } else {
        header(b, &pads, ux, uy);
    }
}

/// Prints `strokes` on an upright face that points along `out`, shrinking
/// the text if it is wider than `max_w` mm.
fn mark(b: &mut Builder, strokes: &[[f32; 4]], face: V3, out: V3, max_w: f32, height: f32) {
    let half = strokes.iter().fold(0.0f32, |a, s| a.max(s[0].abs()).max(s[2].abs()));
    if half <= 0.0 {
        return;
    }
    let k = height.min(max_w * 0.5 / half);
    // Left to right for someone looking at the face.
    let right = UP.cross(out).norm();
    let ink = b.mat(plastic(srgb(205, 205, 200), 0.55));
    let at = |x: f32, y: f32| face + right * (x * k) - UP * (y * k);
    for s in strokes {
        let (p, q) = (at(s[0], s[1]), at(s[2], s[3]));
        let d = q - p;
        let len = d.len();
        if len < 1e-4 {
            continue;
        }
        let along = d / len;
        let across = out.cross(along).norm();
        let w = 0.07 * k;
        b.boxy((p + q) * 0.5, [along, across, out], v3(len * 0.5 + w, w, 0.012), ink);
    }
}

/// A wire from the part to the pad, bent down into the hole.
fn bent_lead(b: &mut Builder, from: V3, pad: V3, zc: f32, mat: u16) {
    let r = 0.32;
    let corner = v3(pad.x, pad.y, zc);
    b.cyl(from, corner, r, mat);
    b.sphere(corner, r, mat);
    b.cyl(corner, v3(pad.x, pad.y, -1.0), r, mat);
}

fn axial(b: &mut Builder, part: &PartIn, pads: &[Pad], inductor: bool) {
    if pads.len() < 2 {
        return;
    }
    let (p1, p2) = (pads[0].p, pads[1].p);
    let u = (p2 - p1).norm();
    let mid = (p1 + p2) * 0.5;
    let zc = b.zt + 1.55;
    let at = |s: f32| v3(mid.x, mid.y, zc) + u * s;
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));

    let body = if inductor {
        b.mat(plastic(srgb(30, 85, 110), 0.28))
    } else {
        b.mat(plastic(srgb(205, 170, 120), 0.42))
    };
    let r = 1.12;
    b.cyl(at(-2.45), at(2.45), r, body);
    let cap_r = 1.26;
    b.cyl(at(-3.15), at(-2.45), cap_r, body);
    b.cyl(at(2.45), at(3.15), cap_r, body);

    let (d1, d2, ex) = parse_value(&part.value).map(bands).unwrap_or((1, 0, 2));
    let bandmats: Vec<u16> = [d1 as i32, d2 as i32, ex, -1]
        .iter()
        .map(|&i| b.mat(plastic(band_colour(i), 0.4)))
        .collect();
    for (i, off) in [-1.85f32, -1.05, -0.25, 1.75].iter().enumerate() {
        b.cyl(at(off - 0.25), at(off + 0.25), r + 0.03, bandmats[i]);
    }

    bent_lead(b, at(-3.15), p1, zc, lead);
    bent_lead(b, at(3.15), p2, zc, lead);
}

fn diode(b: &mut Builder, pads: &[Pad]) {
    if pads.len() < 2 {
        return;
    }
    // Pad 1 is the cathode (the banded end).
    let (p1, p2) = (pads[0].p, pads[1].p);
    let u = (p2 - p1).norm();
    let mid = (p1 + p2) * 0.5;
    let zc = b.zt + 1.25;
    let at = |s: f32| v3(mid.x, mid.y, zc) + u * s;
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));
    let glass = b.mat(plastic(srgb(175, 85, 25), 0.1));
    let band = b.mat(plastic(srgb(15, 15, 15), 0.3));
    b.cyl(at(-1.95), at(1.95), 0.95, glass);
    b.cyl(at(-1.95), at(-1.35), 0.97, band);
    bent_lead(b, at(-1.95), p1, zc, lead);
    bent_lead(b, at(1.95), p2, zc, lead);
}

fn disc_cap(b: &mut Builder, pads: &[Pad]) {
    if pads.len() < 2 {
        return;
    }
    let (p1, p2) = (pads[0].p, pads[1].p);
    let u = (p2 - p1).norm();
    let mid = (p1 + p2) * 0.5;
    let zc = b.zt + 3.6;
    let axis = u.cross(UP).norm();
    let body = b.mat(plastic(srgb(225, 140, 30), 0.3));
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));
    let c = v3(mid.x, mid.y, zc);
    b.cyl(c - axis * 1.0, c + axis * 1.0, 2.6, body);
    for p in [p1, p2] {
        b.cyl(v3(p.x, p.y, -1.0), v3(p.x, p.y, zc), 0.28, lead);
    }
}

fn led(b: &mut Builder, part: &PartIn, pads: &[Pad], centre: V3) {
    let v = part.value.to_lowercase();
    let colour = if v.contains("green") {
        srgb(30, 200, 60)
    } else if v.contains("blue") {
        srgb(30, 80, 230)
    } else if v.contains("yellow") {
        srgb(250, 210, 30)
    } else if v.contains("white") {
        srgb(240, 240, 235)
    } else {
        srgb(225, 25, 25)
    };
    let zt = b.zt;
    let body = b.mat(plastic(colour, 0.08));
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));
    let c = v3(centre.x, centre.y, 0.0);
    b.cyl(c + UP * (zt + 0.5), c + UP * (zt + 1.4), 2.95, body);
    b.cyl(c + UP * (zt + 0.5), c + UP * (zt + 5.4), 2.5, body);
    b.sphere(c + UP * (zt + 5.4), 2.5, body);
    for p in pads {
        b.cyl(v3(p.p.x, p.p.y, -1.0), v3(p.p.x, p.p.y, zt + 1.4), 0.28, lead);
    }
}

fn to92(b: &mut Builder, pads: &[Pad], ux: V3, uy: V3) {
    let _ = ux;
    let mid = if pads.len() >= 3 { pads[1].p } else { pads[0].p };
    let zt = b.zt;
    let body = b.mat(plastic(srgb(22, 22, 26), 0.35));
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));
    let c = v3(mid.x, mid.y, zt + 2.9);
    b.prims.push(Prim {
        shape: Shape::CylClip {
            c,
            a: UP,
            r: 2.4,
            hl: 2.2,
            n: uy,
            d: uy.dot(c) + 1.35,
        },
        mat: body,
    });
    for p in pads {
        b.cyl(v3(p.p.x, p.p.y, -1.0), v3(p.p.x, p.p.y, zt + 0.8), 0.25, lead);
    }
}

fn to220(b: &mut Builder, pads: &[Pad], ux: V3, uy: V3) {
    let mid = if pads.len() >= 3 { pads[1].p } else { pads[0].p };
    let zt = b.zt;
    let body = b.mat(plastic(srgb(20, 20, 24), 0.32));
    let tab = b.mat(metal(srgb(200, 202, 206), 0.3));
    let lead = b.mat(metal(srgb(190, 192, 196), 0.3));
    let ax = [ux, uy, UP];
    let c = v3(mid.x, mid.y, 0.0);
    b.boxy(c + uy * 0.65 + UP * (zt + 8.5), ax, v3(5.0, 1.6, 4.5), body);
    b.boxy(c - uy * 1.6 + UP * (zt + 10.5), ax, v3(5.0, 0.65, 6.5), tab);
    for p in pads {
        b.boxy(
            v3(p.p.x, p.p.y, (zt + 4.0 - 1.0) * 0.5),
            ax,
            v3(0.4, 0.25, (zt + 4.0 + 1.0) * 0.5),
            lead,
        );
    }
}

fn header(b: &mut Builder, pads: &[Pad], ux: V3, uy: V3) {
    let zt = b.zt;
    let first = pads[0].p;
    let last = pads[pads.len() - 1].p;
    let along = if pads.len() > 1 { (last - first).norm() } else { ux };
    let side = along.cross(UP).norm();
    let mid = (first + last) * 0.5;
    let len = (last - first).len() + 2.54;
    let plast = b.mat(plastic(srgb(18, 18, 20), 0.35));
    let gold = b.mat(metal(srgb(255, 200, 80), 0.25));
    let _ = uy;
    b.boxy(
        v3(mid.x, mid.y, zt + 1.25),
        [along, side, UP],
        v3(len * 0.5, 1.27, 1.25),
        plast,
    );
    let zlo = -3.0;
    let zhi = zt + 6.0;
    for p in pads {
        b.boxy(
            v3(p.p.x, p.p.y, (zlo + zhi) * 0.5),
            [along, side, UP],
            v3(0.32, 0.32, (zhi - zlo) * 0.5),
            gold,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn values_parse() {
        assert_eq!(parse_value("1k"), Some(1000.0));
        assert_eq!(parse_value("4.7 kΩ"), Some(4700.0));
        assert_eq!(parse_value("100"), Some(100.0));
        assert_eq!(parse_value("2.2M"), Some(2.2e6));
        assert_eq!(parse_value("abc"), None);
    }

    #[test]
    fn colour_bands() {
        assert_eq!(bands(1000.0), (1, 0, 2)); // brown black red
        assert_eq!(bands(4700.0), (4, 7, 2)); // yellow violet red
        assert_eq!(bands(220.0), (2, 2, 1)); // red red brown
        assert_eq!(bands(10.0), (1, 0, 0)); // brown black black
    }
}
