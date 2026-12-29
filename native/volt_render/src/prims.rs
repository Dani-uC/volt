//! Solid shapes the part models are built from, and a BVH to find the
//! nearest one a ray hits. All shapes are convex, so a ray enters each at
//! most once; only entering hits are reported.

use crate::math::*;

pub const EPS: f32 = 1e-3;

#[derive(Clone, Copy, Debug)]
pub enum Shape {
    Sphere { c: V3, r: f32 },
    Ellipsoid { c: V3, r: V3 },
    /// Oriented box: centre, three unit axes, half sizes along them.
    Box { c: V3, ax: [V3; 3], h: V3 },
    /// Capped cylinder: centre, unit axis, radius, half length.
    Cyl { c: V3, a: V3, r: f32, hl: f32 },
    /// Cylinder cut by a plane; keeps the side where n.x <= d.
    CylClip { c: V3, a: V3, r: f32, hl: f32, n: V3, d: f32 },
}

#[derive(Clone, Copy, Debug)]
pub struct Prim {
    pub shape: Shape,
    pub mat: u16,
}

#[derive(Clone, Copy, Debug)]
pub struct Aabb {
    pub lo: V3,
    pub hi: V3,
}

impl Aabb {
    pub fn empty() -> Aabb {
        Aabb {
            lo: v3(f32::MAX, f32::MAX, f32::MAX),
            hi: v3(f32::MIN, f32::MIN, f32::MIN),
        }
    }
    pub fn grow(&mut self, o: &Aabb) {
        self.lo = self.lo.min(o.lo);
        self.hi = self.hi.max(o.hi);
    }
    pub fn centre(&self) -> V3 {
        (self.lo + self.hi) * 0.5
    }
    /// Slab test; returns the entry distance if the ray reaches the box
    /// before `tmax`.
    #[inline]
    pub fn hit(&self, o: V3, inv: V3, tmax: f32) -> Option<f32> {
        let t1 = (self.lo - o).mul(inv);
        let t2 = (self.hi - o).mul(inv);
        let tn = t1.min(t2);
        let tf = t1.max(t2);
        let t0 = tn.x.max(tn.y).max(tn.z).max(0.0);
        let t1 = tf.x.min(tf.y).min(tf.z).min(tmax);
        if t0 <= t1 {
            Some(t0)
        } else {
            None
        }
    }
}

fn cyl_aabb(c: V3, a: V3, r: f32, hl: f32) -> Aabb {
    let e = |i: usize| {
        let ai = a.axis(i);
        hl * ai.abs() + r * (1.0 - ai * ai).max(0.0).sqrt()
    };
    let h = v3(e(0), e(1), e(2));
    Aabb { lo: c - h, hi: c + h }
}

impl Shape {
    pub fn aabb(&self) -> Aabb {
        match *self {
            Shape::Sphere { c, r } => Aabb {
                lo: c - V3::ONE * r,
                hi: c + V3::ONE * r,
            },
            Shape::Ellipsoid { c, r } => Aabb { lo: c - r, hi: c + r },
            Shape::Box { c, ax, h } => {
                let e = ax[0].abs() * h.x + ax[1].abs() * h.y + ax[2].abs() * h.z;
                Aabb { lo: c - e, hi: c + e }
            }
            Shape::Cyl { c, a, r, hl } => cyl_aabb(c, a, r, hl),
            Shape::CylClip { c, a, r, hl, .. } => cyl_aabb(c, a, r, hl),
        }
    }

    /// Distance and outward normal where the ray enters the shape.
    pub fn hit(&self, ray: &Ray) -> Option<(f32, V3)> {
        match *self {
            Shape::Sphere { c, r } => {
                let oc = ray.o - c;
                let b = oc.dot(ray.d);
                let cc = oc.dot(oc) - r * r;
                let disc = b * b - cc;
                if disc < 0.0 {
                    return None;
                }
                let t = -b - disc.sqrt();
                if t > EPS {
                    let p = ray.o + ray.d * t;
                    Some((t, (p - c) / r))
                } else {
                    None
                }
            }
            Shape::Ellipsoid { c, r } => {
                let inv = v3(1.0 / r.x, 1.0 / r.y, 1.0 / r.z);
                let o = (ray.o - c).mul(inv);
                let d = ray.d.mul(inv);
                let a = d.dot(d);
                let b = o.dot(d);
                let cc = o.dot(o) - 1.0;
                let disc = b * b - a * cc;
                if disc < 0.0 || a < 1e-20 {
                    return None;
                }
                let t = (-b - disc.sqrt()) / a;
                if t > EPS {
                    let p = o + d * t;
                    Some((t, p.mul(inv).norm()))
                } else {
                    None
                }
            }
            Shape::Box { c, ax, h } => {
                let rel = ray.o - c;
                let mut tin = f32::MIN;
                let mut tout = f32::MAX;
                let mut nin = V3::ZERO;
                for i in 0..3 {
                    let o = rel.dot(ax[i]);
                    let d = ray.d.dot(ax[i]);
                    let hh = h.axis(i);
                    if d.abs() < 1e-9 {
                        if o.abs() > hh {
                            return None;
                        }
                        continue;
                    }
                    let mut t0 = (-hh - o) / d;
                    let mut t1 = (hh - o) / d;
                    let mut sgn = -1.0;
                    if t0 > t1 {
                        std::mem::swap(&mut t0, &mut t1);
                        sgn = 1.0;
                    }
                    if t0 > tin {
                        tin = t0;
                        nin = ax[i] * sgn;
                    }
                    if t1 < tout {
                        tout = t1;
                    }
                    if tin > tout {
                        return None;
                    }
                }
                if tin > EPS {
                    // Rounded edge: bend the normal near the box's edges.
                    let q = rel + ray.d * tin;
                    let br = (0.3 * h.x.min(h.y).min(h.z)).min(0.14);
                    let mut soft = V3::ZERO;
                    for i in 0..3 {
                        let s = q.dot(ax[i]);
                        let e = (s.abs() - (h.axis(i) - br)).max(0.0);
                        soft = soft + ax[i] * (e * s.signum());
                    }
                    let n = if soft.dot(soft) > 1e-12 { soft.norm() } else { nin };
                    Some((tin, if n.dot(ray.d) < 0.0 { n } else { nin }))
                } else {
                    None
                }
            }
            Shape::Cyl { c, a, r, hl } => cyl_hit(ray, c, a, r, hl, None),
            Shape::CylClip { c, a, r, hl, n, d } => cyl_hit(ray, c, a, r, hl, Some((n, d))),
        }
    }
}

fn cyl_hit(ray: &Ray, c: V3, a: V3, r: f32, hl: f32, clip: Option<(V3, f32)>) -> Option<(f32, V3)> {
    let rel = ray.o - c;
    let oa = rel.dot(a);
    let da = ray.d.dot(a);
    let op = rel - a * oa;
    let dp = ray.d - a * da;

    let (mut ts0, mut ts1) = (f32::MIN, f32::MAX);
    let aa = dp.dot(dp);
    let cc = op.dot(op) - r * r;
    if aa < 1e-12 {
        if cc > 0.0 {
            return None;
        }
    } else {
        let b = op.dot(dp);
        let disc = b * b - aa * cc;
        if disc < 0.0 {
            return None;
        }
        let s = disc.sqrt();
        ts0 = (-b - s) / aa;
        ts1 = (-b + s) / aa;
    }

    let (mut tc0, mut tc1) = (f32::MIN, f32::MAX);
    let mut cap_n = a;
    if da.abs() < 1e-9 {
        if oa.abs() > hl {
            return None;
        }
    } else {
        let t0 = (-hl - oa) / da;
        let t1 = (hl - oa) / da;
        if t0 < t1 {
            tc0 = t0;
            tc1 = t1;
            cap_n = -a;
        } else {
            tc0 = t1;
            tc1 = t0;
            cap_n = a;
        }
    }

    let mut tin = ts0.max(tc0);
    let mut tout = ts1.min(tc1);
    let mut side = ts0 >= tc0;
    let mut plane_n: Option<V3> = None;

    if let Some((n, d)) = clip {
        let nd = n.dot(ray.d);
        let no = n.dot(ray.o) - d;
        if nd.abs() < 1e-9 {
            if no > 0.0 {
                return None;
            }
        } else {
            let tp = -no / nd;
            if nd > 0.0 {
                if tp < tout {
                    tout = tp;
                }
            } else if tp > tin {
                tin = tp;
                plane_n = Some(n);
            }
        }
    }
    if tin > tout || tin <= EPS {
        return None;
    }
    if let Some(n) = plane_n {
        return Some((tin, n));
    }
    if side {
        let p = ray.o + ray.d * tin - c;
        let radial = p - a * p.dot(a);
        Some((tin, radial.norm()))
    } else {
        side = false;
        let _ = side;
        Some((tin, cap_n))
    }
}

// ----------------------------------------------------------------------
// BVH
// ----------------------------------------------------------------------

#[derive(Clone, Copy)]
struct Node {
    bb: Aabb,
    /// Leaf: first primitive; inner: index of the right child (left = i + 1).
    a: u32,
    /// Leaf: primitive count (>0); inner: 0.
    n: u32,
}

pub struct Bvh {
    prims: Vec<Prim>,
    nodes: Vec<Node>,
}

impl Bvh {
    pub fn build(mut prims: Vec<Prim>) -> Bvh {
        let mut nodes = Vec::with_capacity(prims.len() * 2 + 1);
        if !prims.is_empty() {
            let len = prims.len();
            Self::split(&mut prims, 0, len, &mut nodes);
        }
        Bvh { prims, nodes }
    }

    fn split(prims: &mut [Prim], lo: usize, hi: usize, nodes: &mut Vec<Node>) -> usize {
        let mut bb = Aabb::empty();
        let mut cb = Aabb::empty();
        for p in &prims[lo..hi] {
            let b = p.shape.aabb();
            bb.grow(&b);
            let c = b.centre();
            cb.grow(&Aabb { lo: c, hi: c });
        }
        let me = nodes.len();
        nodes.push(Node { bb, a: lo as u32, n: (hi - lo) as u32 });
        if hi - lo <= 3 {
            return me;
        }
        let ext = cb.hi - cb.lo;
        let axis = if ext.x >= ext.y && ext.x >= ext.z {
            0
        } else if ext.y >= ext.z {
            1
        } else {
            2
        };
        if ext.axis(axis) < 1e-6 {
            return me;
        }
        prims[lo..hi].sort_by(|a, b| {
            let ca = a.shape.aabb().centre().axis(axis);
            let cb = b.shape.aabb().centre().axis(axis);
            ca.partial_cmp(&cb).unwrap_or(std::cmp::Ordering::Equal)
        });
        let mid = (lo + hi) / 2;
        Self::split(prims, lo, mid, nodes);
        let right = Self::split(prims, mid, hi, nodes);
        nodes[me].a = right as u32;
        nodes[me].n = 0;
        me
    }

    /// Flat copies for the GPU: shapes (6 x vec4 each, in tree order) and
    /// tree nodes (2 x vec4 each: box low corner + first/right index, box
    /// high corner + count). Whole numbers are stored as plain floats.
    pub fn export(&self) -> (Vec<[f32; 4]>, Vec<[f32; 4]>) {
        let mut pr: Vec<[f32; 4]> = Vec::with_capacity(self.prims.len() * 6);
        for p in &self.prims {
            let z = [0.0f32; 4];
            let q = |v: V3, w: f32| [v.x, v.y, v.z, w];
            let m = p.mat as f32;
            let (kind, a, b, c, d, e) = match p.shape {
                Shape::Sphere { c: ce, r } => (0.0, q(ce, r), z, z, z, z),
                Shape::Ellipsoid { c: ce, r } => (1.0, q(ce, 0.0), q(r, 0.0), z, z, z),
                Shape::Box { c: ce, ax, h } => (2.0, q(ce, 0.0), q(ax[0], 0.0), q(ax[1], 0.0), q(ax[2], 0.0), q(h, 0.0)),
                Shape::Cyl { c: ce, a, r, hl } => (3.0, q(ce, r), q(a, hl), z, z, z),
                Shape::CylClip { c: ce, a, r, hl, n, d } => (4.0, q(ce, r), q(a, hl), q(n, d), z, z),
            };
            pr.push([kind, m, 0.0, 0.0]);
            pr.extend_from_slice(&[a, b, c, d, e]);
        }
        let mut nd: Vec<[f32; 4]> = Vec::with_capacity(self.nodes.len() * 2);
        for n in &self.nodes {
            nd.push([n.bb.lo.x, n.bb.lo.y, n.bb.lo.z, n.a as f32]);
            nd.push([n.bb.hi.x, n.bb.hi.y, n.bb.hi.z, n.n as f32]);
        }
        (pr, nd)
    }

    /// Nearest hit closer than `tmax`: (distance, normal, material).
    pub fn hit(&self, ray: &Ray, tmax: f32) -> Option<(f32, V3, u16)> {
        if self.nodes.is_empty() {
            return None;
        }
        let inv = v3(1.0 / nz(ray.d.x), 1.0 / nz(ray.d.y), 1.0 / nz(ray.d.z));
        let mut best: Option<(f32, V3, u16)> = None;
        let mut tbest = tmax;
        let mut stack = [0usize; 64];
        let mut sp = 0;
        stack[sp] = 0;
        sp += 1;
        while sp > 0 {
            sp -= 1;
            let ni = stack[sp];
            let node = &self.nodes[ni];
            if node.bb.hit(ray.o, inv, tbest).is_none() {
                continue;
            }
            if node.n > 0 {
                for p in &self.prims[node.a as usize..(node.a + node.n) as usize] {
                    if let Some((t, n)) = p.shape.hit(ray) {
                        if t < tbest {
                            tbest = t;
                            best = Some((t, n, p.mat));
                        }
                    }
                }
            } else if sp + 2 <= stack.len() {
                stack[sp] = node.a as usize; // right child
                sp += 1;
                stack[sp] = ni + 1; // left child follows its parent
                sp += 1;
            }
        }
        best
    }
}

#[inline]
fn nz(v: f32) -> f32 {
    if v.abs() < 1e-12 {
        1e-12
    } else {
        v
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ray(o: V3, d: V3) -> Ray {
        Ray { o, d: d.norm() }
    }

    #[test]
    fn sphere_front_hit() {
        let s = Shape::Sphere { c: v3(0.0, 0.0, 0.0), r: 1.0 };
        let (t, n) = s.hit(&ray(v3(0.0, 0.0, 5.0), v3(0.0, 0.0, -1.0))).unwrap();
        assert!((t - 4.0).abs() < 1e-4);
        assert!((n.z - 1.0).abs() < 1e-4);
        assert!(s.hit(&ray(v3(3.0, 0.0, 5.0), v3(0.0, 0.0, -1.0))).is_none());
    }

    #[test]
    fn box_top_face() {
        let s = Shape::Box {
            c: v3(0.0, 0.0, 0.0),
            ax: [v3(1.0, 0.0, 0.0), v3(0.0, 1.0, 0.0), v3(0.0, 0.0, 1.0)],
            h: v3(1.0, 1.0, 1.0),
        };
        let (t, n) = s.hit(&ray(v3(0.2, 0.3, 4.0), v3(0.0, 0.0, -1.0))).unwrap();
        assert!((t - 3.0).abs() < 1e-4);
        assert!((n.z - 1.0).abs() < 1e-4);
        let (t, n) = s.hit(&ray(v3(-4.0, 0.0, 0.0), v3(1.0, 0.0, 0.0))).unwrap();
        assert!((t - 3.0).abs() < 1e-4);
        assert!((n.x + 1.0).abs() < 1e-4);
    }

    #[test]
    fn cylinder_side_and_cap() {
        let s = Shape::Cyl { c: v3(0.0, 0.0, 0.0), a: v3(0.0, 0.0, 1.0), r: 1.0, hl: 2.0 };
        let (t, n) = s.hit(&ray(v3(5.0, 0.0, 0.5), v3(-1.0, 0.0, 0.0))).unwrap();
        assert!((t - 4.0).abs() < 1e-4);
        assert!((n.x - 1.0).abs() < 1e-4);
        let (t, n) = s.hit(&ray(v3(0.2, 0.0, 6.0), v3(0.0, 0.0, -1.0))).unwrap();
        assert!((t - 4.0).abs() < 1e-4);
        assert!((n.z - 1.0).abs() < 1e-4);
    }

    #[test]
    fn clipped_cylinder_has_a_flat() {
        // Keep x <= 0.5: a ray from +x meets the flat first.
        let s = Shape::CylClip {
            c: v3(0.0, 0.0, 0.0),
            a: v3(0.0, 0.0, 1.0),
            r: 1.0,
            hl: 2.0,
            n: v3(1.0, 0.0, 0.0),
            d: 0.5,
        };
        let (t, n) = s.hit(&ray(v3(5.0, 0.0, 0.0), v3(-1.0, 0.0, 0.0))).unwrap();
        assert!((t - 4.5).abs() < 1e-4);
        assert!((n.x - 1.0).abs() < 1e-4);
        // A chord that lies entirely on the cut-away side is missed.
        let cut = Shape::CylClip {
            c: v3(0.0, 0.0, 0.0),
            a: v3(0.0, 0.0, 1.0),
            r: 1.0,
            hl: 2.0,
            n: v3(1.0, 0.0, 0.0),
            d: -0.5,
        };
        assert!(cut.hit(&ray(v3(5.0, 0.9, 0.0), v3(-1.0, 0.0, 0.0))).is_none());
    }

    #[test]
    fn bvh_finds_nearest() {
        let mut prims = Vec::new();
        for i in 0..20 {
            prims.push(Prim {
                shape: Shape::Sphere { c: v3(i as f32 * 3.0, 0.0, 0.0), r: 1.0 },
                mat: i as u16,
            });
        }
        let bvh = Bvh::build(prims);
        let (t, _, m) = bvh.hit(&ray(v3(-5.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)), 1e9).unwrap();
        assert_eq!(m, 0);
        assert!((t - 4.0).abs() < 1e-3);
        let (_, _, m) = bvh.hit(&ray(v3(100.0, 0.0, 0.0), v3(-1.0, 0.0, 0.0)), 1e9).unwrap();
        assert_eq!(m, 19);
        assert!(bvh.hit(&ray(v3(0.0, 5.0, 0.0), v3(1.0, 0.0, 0.0)), 1e9).is_none());
    }
}
