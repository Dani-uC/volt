//! Light and materials: a studio environment and a path tracer that
//! follows light bouncing off glossy and rough surfaces.

use std::f32::consts::PI;

use crate::math::*;
use crate::scene::*;

/// Soft studio light: a dim room with big softboxes. Used for everything a
/// ray sees after it has bounced.
pub fn environment(d: V3) -> V3 {
    // Room: darker below, a cool glow above.
    let up = d.z.clamp(-1.0, 1.0);
    let sky = v3(0.10, 0.11, 0.14) * (0.3 + 0.7 * up.max(0.0));
    let floor = v3(0.16, 0.16, 0.18) * (1.0 + up.min(0.0));
    let mut c = if up >= 0.0 { sky } else { floor };

    // Softboxes: (direction, angular radius in radians, radiance).
    let boxes: [(V3, f32, V3); 4] = [
        (v3(-0.55, -0.45, 0.70), 0.36, v3(10.0, 9.6, 9.0)),  // key, warm
        (v3(0.80, 0.15, 0.58), 0.50, v3(1.6, 1.8, 2.2)),     // fill, cool
        (v3(0.00, 0.00, 1.00), 0.60, v3(1.4, 1.4, 1.45)),    // overhead
        (v3(0.20, 0.90, 0.35), 0.32, v3(4.5, 4.6, 5.0)),     // rim
    ];
    for (dir, rad, le) in boxes {
        let cos_a = d.dot(dir.norm()).clamp(-1.0, 1.0);
        let a = cos_a.acos();
        if a < rad {
            let f = ((rad - a) / (rad * 0.35)).clamp(0.0, 1.0);
            let f = f * f * (3.0 - 2.0 * f);
            c = c + le * f;
        }
    }
    c
}

/// What the camera sees where nothing is hit.
pub fn backdrop(d: V3) -> V3 {
    let t = (d.z * 0.5 + 0.5).clamp(0.0, 1.0);
    let _ = t;
    V3::ZERO
}

#[inline]
fn schlick(f0: V3, cos: f32) -> V3 {
    let m = (1.0 - cos).clamp(0.0, 1.0);
    let m5 = m * m * m * m * m;
    f0 + (V3::ONE - f0) * m5
}

#[inline]
fn g1(n_dot: f32, a2: f32) -> f32 {
    let c2 = n_dot * n_dot;
    2.0 * n_dot / (n_dot + (a2 + (1.0 - a2) * c2).sqrt())
}

/// Light from the softboxes alone, seen in direction `d`.
fn box_light(d: V3) -> V3 {
    let mut c = V3::ZERO;
    for (dir, rad, le) in BOXES {
        let cos_a = d.dot(v3(dir[0], dir[1], dir[2]).norm()).clamp(-1.0, 1.0);
        let a = cos_a.acos();
        if a < rad {
            let f = ((rad - a) / (rad * 0.35)).clamp(0.0, 1.0);
            c = c + v3(le[0], le[1], le[2]) * (f * f * (3.0 - 2.0 * f));
        }
    }
    c
}

/// Chance of picking each softbox (brighter and bigger ones more often),
/// with the solid angle it covers.
fn box_pick() -> [(f32, f32); 4] {
    let mut out = [(0.0f32, 0.0f32); 4];
    let mut total = 0.0;
    for (i, (_, rad, le)) in BOXES.iter().enumerate() {
        let solid = 2.0 * PI * (1.0 - rad.cos());
        let power = v3(le[0], le[1], le[2]).lum() * solid;
        out[i] = (power, solid);
        total += power;
    }
    for o in &mut out {
        o.0 /= total;
    }
    out
}

/// Probability density of `light_sample` giving direction `d`.
fn light_pdf(d: V3) -> f32 {
    let mut pdf = 0.0;
    for (i, (p, solid)) in box_pick().iter().enumerate() {
        let (dir, rad, _) = BOXES[i];
        if d.dot(v3(dir[0], dir[1], dir[2]).norm()) >= rad.cos() {
            pdf += p / solid;
        }
    }
    pdf
}

/// A random direction towards one of the softboxes.
fn light_sample(rng: &mut Rng) -> V3 {
    let pick = box_pick();
    let mut u = rng.f32();
    let mut i = 0;
    while i < 3 && u >= pick[i].0 {
        u -= pick[i].0;
        i += 1;
    }
    let (dir, rad, _) = BOXES[i];
    let axis = v3(dir[0], dir[1], dir[2]).norm();
    let (t, b) = frame(axis);
    let cos_t = 1.0 - rng.f32() * (1.0 - rad.cos());
    let sin_t = (1.0 - cos_t * cos_t).max(0.0).sqrt();
    let phi = 2.0 * PI * rng.f32();
    (t * (sin_t * phi.cos()) + b * (sin_t * phi.sin()) + axis * cos_t).norm()
}

/// Chance that a bounce follows the shiny part of the material.
fn spec_chance(m: &Mat, n_dot_v: f32) -> f32 {
    let f0 = V3::ONE * 0.04 * (1.0 - m.metallic) + m.base * m.metallic;
    let spec_w = schlick(f0, n_dot_v).lum().clamp(0.0, 1.0);
    let diff_w = (m.base * (1.0 - m.metallic)).lum() * (1.0 - spec_w);
    let total = spec_w + diff_w;
    if total < 1e-6 {
        return -1.0;
    }
    (spec_w / total).clamp(0.05, 1.0)
}

/// Light the surface passes from `l` to `v` (times the cosine), and the
/// density with which `bounce` would have picked `l`.
fn eval(m: &Mat, n: V3, v: V3, l: V3) -> (V3, f32) {
    let n_dot_v = n.dot(v).max(1e-4);
    let n_dot_l = n.dot(l);
    let p_spec = spec_chance(m, n_dot_v);
    if n_dot_l <= 0.0 || p_spec < 0.0 {
        return (V3::ZERO, 0.0);
    }
    let f0 = V3::ONE * 0.04 * (1.0 - m.metallic) + m.base * m.metallic;
    let h = (v + l).norm();
    let n_dot_h = n.dot(h).max(0.0);
    let v_dot_h = v.dot(h).max(1e-4);
    let alpha = (m.rough * m.rough).max(0.0015);
    let a2 = alpha * alpha;
    let k = n_dot_h * n_dot_h * (a2 - 1.0) + 1.0;
    let dist = a2 / (PI * k * k).max(1e-12);
    let spec = schlick(f0, v_dot_h) * (dist * g1(n_dot_l, a2) * g1(n_dot_v, a2) / (4.0 * n_dot_v));
    let diffuse = m.base * (1.0 - m.metallic) * ((1.0 - schlick(f0, n_dot_v).lum()) * n_dot_l / PI);
    let pdf = p_spec * dist * n_dot_h / (4.0 * v_dot_h) + (1.0 - p_spec) * n_dot_l / PI;
    (spec + diffuse, pdf)
}

/// Picks a bounce direction and returns it with the weight the light gets
/// multiplied by and its density. `v` points from the surface to the viewer.
fn bounce(m: &Mat, n: V3, v: V3, rng: &mut Rng) -> Option<(V3, V3, f32)> {
    let n_dot_v = n.dot(v).max(1e-4);
    let p_spec = spec_chance(m, n_dot_v);
    if p_spec < 0.0 {
        return None;
    }
    let (t, b) = frame(n);
    let l = if rng.f32() < p_spec {
        let alpha = (m.rough * m.rough).max(0.0015);
        let a2 = alpha * alpha;
        let u1 = rng.f32();
        let u2 = rng.f32();
        let phi = 2.0 * PI * u1;
        let cos_t = ((1.0 - u2) / (1.0 + (a2 - 1.0) * u2)).max(0.0).sqrt();
        let sin_t = (1.0 - cos_t * cos_t).max(0.0).sqrt();
        let h = (t * (sin_t * phi.cos()) + b * (sin_t * phi.sin()) + n * cos_t).norm();
        if v.dot(h) <= 0.0 {
            return None;
        }
        (h * (2.0 * v.dot(h)) - v).norm()
    } else {
        let u1 = rng.f32();
        let u2 = rng.f32();
        let r = u1.sqrt();
        let phi = 2.0 * PI * u2;
        (t * (r * phi.cos()) + b * (r * phi.sin()) + n * (1.0 - u1).max(0.0).sqrt()).norm()
    };
    let (f, pdf) = eval(m, n, v, l);
    if pdf <= 1e-8 {
        return None;
    }
    Some((l, f / pdf, pdf))
}

/// Follows one ray of light backwards and returns the colour it carries.
/// At every surface it also aims one ray straight at a softbox; the two ways
/// of finding a light are weighted so it is not counted twice.
pub fn trace(scene: &Scene, style: &Style, mut ray: Ray, rng: &mut Rng) -> V3 {
    let mut through = V3::ONE;
    let mut light = V3::ZERO;
    let mut last_pdf = 0.0f32;
    for depth in 0..style.depth as usize {
        let hit = match scene.intersect(&ray, style.ground) {
            Some(h) => h,
            None => {
                let e = if depth == 0 {
                    backdrop(ray.d)
                } else {
                    let pl = light_pdf(ray.d);
                    let w = last_pdf * last_pdf / (last_pdf * last_pdf + pl * pl);
                    let boxes = box_light(ray.d);
                    environment(ray.d) - boxes + boxes * w
                };
                light = light + through.mul(e);
                break;
            }
        };
        let p = ray.o + ray.d * hit.t;
        let mut n = hit.n;
        if n.dot(ray.d) > 0.0 {
            n = -n;
        }
        let (mat, shade_n) = scene.material(&hit, p, n, style);
        // Keep a bumped normal close to the real one.
        let sn = if shade_n.dot(n) < 0.2 { n } else { shade_n };
        if mat.emit.max_comp() > 0.0 {
            light = light + through.mul(mat.emit);
        }
        let v = -ray.d;

        let l = light_sample(rng);
        if l.dot(n) > 0.0 {
            let (f, pb) = eval(&mat, sn, v, l);
            let pl = light_pdf(l);
            if pb > 0.0 && pl > 0.0 && scene.intersect(&Ray { o: p + n * 2e-3, d: l }, style.ground).is_none() {
                let w = pl * pl / (pl * pl + pb * pb);
                light = light + through.mul(f).mul(box_light(l)) * (w / pl);
            }
        }

        let (dir, w, pdf) = match bounce(&mat, sn, v, rng) {
            Some(x) => x,
            None => break,
        };
        // Do not let a bent normal send light into the surface.
        if dir.dot(n) <= 0.0 {
            break;
        }
        last_pdf = pdf;
        through = through.mul(w);
        if !through.is_finite() {
            break;
        }
        if depth >= 2 {
            let q = through.max_comp().clamp(0.1, 0.95);
            if rng.f32() > q {
                break;
            }
            through = through / q;
        }
        ray = Ray { o: p + n * 2e-3, d: dir };
    }
    light
}

// ----------------------------------------------------------------------
// Instant preview (no bounces); mirrors `preview` in trace.wgsl.
// ----------------------------------------------------------------------

const BOXES: [([f32; 3], f32, [f32; 3]); 4] = [
    ([-0.55, -0.45, 0.70], 0.36, [10.0, 9.6, 9.0]),
    ([0.80, 0.15, 0.58], 0.50, [1.6, 1.8, 2.2]),
    ([0.00, 0.00, 1.00], 0.60, [1.4, 1.4, 1.45]),
    ([0.20, 0.90, 0.35], 0.32, [4.5, 4.6, 5.0]),
];

fn irradiance(n: V3) -> V3 {
    let t = (n.z * 0.5 + 0.5).clamp(0.0, 1.0);
    let mut e = v3(0.144, 0.144, 0.162).lerp(v3(0.065, 0.072, 0.091), t);
    for (dir, rad, le) in BOXES {
        let c = n.dot(v3(dir[0], dir[1], dir[2]).norm()).max(0.0);
        e = e + v3(le[0], le[1], le[2]) * (rad * rad * 0.75 * c);
    }
    e
}

fn env_rough(d: V3, rough: f32) -> V3 {
    let up = d.z.clamp(-1.0, 1.0);
    let sky = v3(0.10, 0.11, 0.14) * (0.3 + 0.7 * up.max(0.0));
    let floor = v3(0.16, 0.16, 0.18) * (1.0 + up.min(0.0));
    let mut c = if up >= 0.0 { sky } else { floor };
    for (dir, rad, le) in BOXES {
        let a = d.dot(v3(dir[0], dir[1], dir[2]).norm()).clamp(-1.0, 1.0).acos();
        let blur = rough * 0.9;
        let width = rad * 0.35 + blur;
        let f = ((rad + blur * 0.5 - a) / width).clamp(0.0, 1.0);
        let f = f * f * (3.0 - 2.0 * f);
        let k = rad / (rad + blur);
        c = c + v3(le[0], le[1], le[2]) * (f * k * k);
    }
    c
}

pub fn preview(scene: &Scene, style: &Style, ray: Ray, rng: &mut Rng) -> V3 {
    let hit = match scene.intersect(&ray, style.ground) {
        Some(h) => h,
        None => return V3::ZERO,
    };
    let p = ray.o + ray.d * hit.t;
    let mut n = hit.n;
    if n.dot(ray.d) > 0.0 {
        n = -n;
    }
    let (m, shade_n) = scene.material(&hit, p, n, style);
    let sn = if shade_n.dot(n) < 0.2 { n } else { shade_n };
    let v = -ray.d;
    let n_dot_v = sn.dot(v).max(1e-4);
    let f0 = V3::ONE * 0.04 * (1.0 - m.metallic) + m.base * m.metallic;
    let f = schlick(f0, n_dot_v);
    let diffuse = m.base * (1.0 - m.metallic);

    let key = v3(-0.55, -0.45, 0.70).norm();
    let (kt, kb) = frame(key);
    let ur = rng.f32().sqrt() * 0.36;
    let ph = 2.0 * PI * rng.f32();
    let kdir = (key + kt * (ur * ph.cos()) + kb * (ur * ph.sin())).norm();
    let mut lit = 1.0;
    if kdir.dot(n) > 0.0 {
        if scene.intersect(&Ray { o: p + n * 2e-3, d: kdir }, false).is_some() {
            lit = 0.0;
        }
    } else {
        lit = 0.0;
    }
    let mut irr = irradiance(sn);
    let key_e = v3(10.0, 9.6, 9.0) * (0.36 * 0.36 * 0.75 * sn.dot(key).max(0.0));
    irr = irr - key_e * (1.0 - lit);

    let r = ray.d - sn * (2.0 * ray.d.dot(sn));
    let spec = if r.dot(n) < 0.0 { V3::ZERO } else { env_rough(r, m.rough) };
    diffuse.mul(irr) * (1.0 - f.lum()) + f.mul(spec)
}
