//! The scene: the board (a slab with holes and printed layers), the part
//! models, a backdrop, and how a ray finds what it hits.

use serde::Deserialize;

use crate::math::*;
use crate::parts::{self, Builder, PartIn};
use crate::prims::*;
use crate::tex::{Layer, Shapes};

#[derive(Clone, Copy, Debug)]
pub struct Mat {
    pub base: V3,
    pub metallic: f32,
    pub rough: f32,
    pub emit: V3,
}

impl Mat {
    pub fn lerp(a: Mat, b: Mat, t: f32) -> Mat {
        let t = t.clamp(0.0, 1.0);
        Mat {
            base: a.base.lerp(b.base, t),
            metallic: a.metallic + (b.metallic - a.metallic) * t,
            rough: a.rough + (b.rough - a.rough) * t,
            emit: a.emit.lerp(b.emit, t),
        }
    }
}

#[derive(Deserialize)]
pub struct SceneIn {
    pub w: f32,
    pub h: f32,
    #[serde(default = "default_t")]
    pub t: f32,
    #[serde(default)]
    pub cu_top: Shapes,
    #[serde(default)]
    pub cu_bot: Shapes,
    #[serde(default)]
    pub open_top: Shapes,
    #[serde(default)]
    pub open_bot: Shapes,
    #[serde(default)]
    pub silk: Shapes,
    /// [x, y, drill diameter]
    #[serde(default)]
    pub holes: Vec<[f32; 3]>,
    #[serde(default)]
    pub parts: Vec<PartIn>,
    /// Board edge corners (editor frame). Empty means a w x h rectangle.
    #[serde(default)]
    pub outline: Vec<[f32; 2]>,
}

fn default_t() -> f32 {
    1.6
}

/// Looks that can change without rebuilding the scene.
#[derive(Clone, Copy, Debug)]
pub struct Style {
    pub mask: V3,
    pub gold: bool,
    /// The backdrop floor exists only when looking from above.
    pub ground: bool,
    /// Light bounces followed (fewer while the view is moving).
    pub depth: u32,
}

impl Style {
    pub fn mask_colour(id: i32) -> V3 {
        match id {
            1 => srgb(18, 60, 150),
            2 => srgb(170, 28, 28),
            3 => srgb(28, 28, 30),
            4 => srgb(232, 232, 228),
            5 => srgb(216, 180, 32),
            6 => srgb(88, 40, 132),
            _ => srgb(10, 108, 50),
        }
    }
    pub fn new(mask_id: i32, gold: bool) -> Style {
        Style { mask: Style::mask_colour(mask_id), gold, ground: false, depth: 6 }
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Surface {
    BoardTop,
    BoardBottom,
    BoardEdge,
    HoleWall,
    Ground,
    Prim(u16),
}

pub struct Hit {
    pub t: f32,
    pub n: V3,
    pub surf: Surface,
}

pub struct Scene {
    pub w: f32,
    pub h: f32,
    pub t: f32,
    pub cu_top: Layer,
    pub cu_bot: Layer,
    pub open_top: Layer,
    pub open_bot: Layer,
    pub silk: Layer,
    /// Hole centres in the 3D frame (y up) and radii.
    pub holes: Vec<(f32, f32, f32)>,
    /// Board edge corners in the 3D frame.
    pub outline: Vec<(f32, f32)>,
    pub bvh: Bvh,
    pub mats: Vec<Mat>,
    pub ground_z: f32,
    pub centre: V3,
    pub radius: f32,
}

impl Scene {
    pub fn from_json(text: &str) -> Result<Scene, String> {
        let input: SceneIn = serde_json::from_str(text).map_err(|e| format!("scene: {e}"))?;
        if !(input.w > 1.0 && input.h > 1.0 && input.w < 2000.0 && input.h < 2000.0) {
            return Err("scene: board size out of range".into());
        }
        Ok(Scene::build(input))
    }

    pub fn build(input: SceneIn) -> Scene {
        let (w, h, t) = (input.w, input.h, input.t.clamp(0.4, 3.2));
        let ppm = (4096.0 / w.max(h)).min(32.0).max(4.0);
        let make = |s: &Shapes| {
            let mut l = Layer::new(w, h, ppm);
            l.draw(s);
            l
        };
        let cu_top = make(&input.cu_top);
        let cu_bot = make(&input.cu_bot);
        let open_top = make(&input.open_top);
        let open_bot = make(&input.open_bot);
        let silk = make(&input.silk);

        let holes: Vec<(f32, f32, f32)> = input
            .holes
            .iter()
            .filter(|p| p[2] > 0.05)
            .map(|p| (p[0], h - p[1], p[2] * 0.5))
            .collect();

        let outline: Vec<(f32, f32)> = if input.outline.len() >= 3 {
            input.outline.iter().map(|p| (p[0], h - p[1])).collect()
        } else {
            vec![(0.0, 0.0), (w, 0.0), (w, h), (0.0, h)]
        };

        let mut b = Builder::new(t, h);
        for p in &input.parts {
            parts::add_part(&mut b, p);
        }
        let mats = b.mats;
        let bvh = Bvh::build(b.prims);

        let radius = (w * w + h * h).sqrt() * 0.5;
        Scene {
            w,
            h,
            t,
            cu_top,
            cu_bot,
            open_top,
            open_bot,
            silk,
            holes,
            outline,
            bvh,
            mats,
            ground_z: -5.0,
            centre: v3(w * 0.5, h * 0.5, t * 0.5),
            radius,
        }
    }

    fn in_hole(&self, x: f32, y: f32) -> bool {
        for &(hx, hy, r) in &self.holes {
            let (dx, dy) = (x - hx, y - hy);
            if dx * dx + dy * dy < r * r {
                return true;
            }
        }
        false
    }

    fn on_board(&self, x: f32, y: f32) -> bool {
        let mut inside = false;
        let mut b = self.outline[self.outline.len() - 1];
        for &a in &self.outline {
            if (a.1 > y) != (b.1 > y) && x < (b.0 - a.0) * (y - a.1) / (b.1 - a.1) + a.0 {
                inside = !inside;
            }
            b = a;
        }
        inside
    }

    fn board_hit(&self, ray: &Ray) -> Option<(f32, V3, Surface)> {
        let mut best: Option<(f32, V3, Surface)> = None;
        let mut tb = f32::MAX;
        let mut consider = |t: f32, n: V3, s: Surface| {
            if t > EPS && t < tb {
                tb = t;
                best = Some((t, n, s));
            }
        };

        // Top and bottom faces.
        if ray.d.z.abs() > 1e-9 {
            for (z, n, s) in [
                (self.t, v3(0.0, 0.0, 1.0), Surface::BoardTop),
                (0.0, v3(0.0, 0.0, -1.0), Surface::BoardBottom),
            ] {
                if ray.d.z * n.z >= 0.0 {
                    continue;
                }
                let t = (z - ray.o.z) / ray.d.z;
                if t <= EPS {
                    continue;
                }
                let p = ray.o + ray.d * t;
                if self.on_board(p.x, p.y) && !self.in_hole(p.x, p.y) {
                    consider(t, n, s);
                }
            }
        }

        // Walls along the outline.
        for i in 0..self.outline.len() {
            let a = self.outline[i];
            let c = self.outline[(i + 1) % self.outline.len()];
            let (ex, ey) = (c.0 - a.0, c.1 - a.1);
            let den = ray.d.x * ey - ray.d.y * ex;
            if den.abs() < 1e-9 {
                continue;
            }
            let (ax, ay) = (a.0 - ray.o.x, a.1 - ray.o.y);
            let t = (ax * ey - ay * ex) / den;
            let u = (ax * ray.d.y - ay * ray.d.x) / den;
            if t <= EPS || !(0.0..=1.0).contains(&u) {
                continue;
            }
            let z = ray.o.z + ray.d.z * t;
            if z >= 0.0 && z <= self.t {
                consider(t, v3(ey, -ex, 0.0).norm(), Surface::BoardEdge);
            }
        }

        // Hole walls, seen from inside the hole.
        if !self.holes.is_empty() {
            let (ts_a, ts_b) = if ray.d.z.abs() < 1e-9 {
                if ray.o.z < 0.0 || ray.o.z > self.t {
                    (1.0, 0.0)
                } else {
                    (f32::MIN, f32::MAX)
                }
            } else {
                let a = (0.0 - ray.o.z) / ray.d.z;
                let b = (self.t - ray.o.z) / ray.d.z;
                (a.min(b), a.max(b))
            };
            if ts_a <= ts_b && ts_b > EPS {
                let aa = ray.d.x * ray.d.x + ray.d.y * ray.d.y;
                if aa > 1e-12 {
                    for &(hx, hy, r) in &self.holes {
                        let (ox, oy) = (ray.o.x - hx, ray.o.y - hy);
                        let bb = ox * ray.d.x + oy * ray.d.y;
                        let cc = ox * ox + oy * oy - r * r;
                        let disc = bb * bb - aa * cc;
                        if disc < 0.0 {
                            continue;
                        }
                        let s = disc.sqrt();
                        let (tc0, tc1) = ((-bb - s) / aa, (-bb + s) / aa);
                        if tc1 <= EPS || tc1 > ts_b || tc0.max(ts_a) > tc1 {
                            continue;
                        }
                        let p = ray.o + ray.d * tc1;
                        let n = v3(hx - p.x, hy - p.y, 0.0).norm();
                        consider(tc1, n, Surface::HoleWall);
                    }
                }
            }
        }
        best
    }

    pub fn intersect(&self, ray: &Ray, ground: bool) -> Option<Hit> {
        let mut best: Option<Hit> = None;
        let mut tmax = f32::MAX;
        if let Some((t, n, s)) = self.board_hit(ray) {
            tmax = t;
            best = Some(Hit { t, n, surf: s });
        }
        if let Some((t, n, m)) = self.bvh.hit(ray, tmax) {
            tmax = t;
            best = Some(Hit { t, n, surf: Surface::Prim(m) });
        }
        // Backdrop floor: only seen from above.
        if ground && ray.d.z < -1e-6 && ray.o.z > self.ground_z {
            let t = (self.ground_z - ray.o.z) / ray.d.z;
            if t > EPS && t < tmax {
                best = Some(Hit { t, n: v3(0.0, 0.0, 1.0), surf: Surface::Ground });
            }
        }
        best
    }

    /// Material and (possibly bumped) shading normal at a hit.
    pub fn material(&self, hit: &Hit, p: V3, n: V3, style: &Style) -> (Mat, V3) {
        match hit.surf {
            Surface::Prim(i) => (self.mats[i as usize], n),
            Surface::Ground => (
                Mat { base: v3(0.05, 0.052, 0.06), metallic: 0.0, rough: 0.85, emit: V3::ZERO },
                n,
            ),
            Surface::BoardEdge => (
                Mat { base: srgb(150, 130, 78), metallic: 0.0, rough: 0.6, emit: V3::ZERO },
                n,
            ),
            Surface::HoleWall => (
                Mat { base: srgb(222, 150, 120), metallic: 1.0, rough: 0.38, emit: V3::ZERO },
                n,
            ),
            Surface::BoardTop | Surface::BoardBottom => {
                let top = matches!(hit.surf, Surface::BoardTop);
                let ye = self.h - p.y;
                let (cu, open) = if top {
                    (&self.cu_top, &self.open_top)
                } else {
                    (&self.cu_bot, &self.open_bot)
                };
                let c = cu.sample(p.x, ye);
                let o = open.sample(p.x, ye);

                let mask = Mat { base: style.mask, metallic: 0.0, rough: 0.2, emit: V3::ZERO };
                let mask_cu = Mat {
                    base: (style.mask * 1.35 + v3(0.004, 0.004, 0.0)).min(V3::ONE),
                    metallic: 0.0,
                    rough: 0.16,
                    emit: V3::ZERO,
                };
                let fr4 = Mat { base: srgb(170, 150, 95), metallic: 0.0, rough: 0.55, emit: V3::ZERO };
                let finish = if style.gold {
                    Mat { base: srgb(255, 204, 92), metallic: 1.0, rough: 0.26, emit: V3::ZERO }
                } else {
                    Mat { base: srgb(205, 208, 212), metallic: 1.0, rough: 0.36, emit: V3::ZERO }
                };

                let mut m = Mat::lerp(mask, mask_cu, c * (1.0 - o));
                let opened = Mat::lerp(fr4, finish, c);
                m = Mat::lerp(m, opened, o);
                if top {
                    let s = self.silk.sample(p.x, ye) * (1.0 - o);
                    let ink = Mat { base: srgb(236, 236, 232), metallic: 0.0, rough: 0.55, emit: V3::ZERO };
                    m = Mat::lerp(m, ink, s);
                }

                // Copper under the mask stands a little proud: bend the normal
                // where its edge is.
                let (gx, gy) = cu.gradient(p.x, ye);
                let k = 0.10 * (1.0 - o);
                let bump = v3(-gx * k, gy * k, 0.0); // ye runs opposite to y
                let _ = top;
                (m, (n + bump).norm())
            }
        }
    }
}
