// GPU path tracer: the same scene and lighting as the CPU renderer
// (shade.rs / scene.rs), written as compute shaders.

struct Params {
    board: vec4<f32>,   // board width, height, thickness, floor z
    eye: vec4<f32>,
    fwd: vec4<f32>,
    right: vec4<f32>,   // already scaled by half width of the view
    up: vec4<f32>,      // already scaled by half height of the view
    mask: vec4<f32>,    // mask colour rgb, gold (1) or silver (0)
    dims: vec4<u32>,    // picture width, height, first sample, samples to add
    offs: vec4<u32>,    // node offset, node count, material offset, hole offset (vec4 units)
    cnt: vec4<u32>,     // hole count, floor on, samples so far (resolve), shape count
    prim: vec4<u32>,    // shape offset (vec4 units)
    layer_a: array<vec4<u32>, 5>, // byte offset, width, height
    layer_b: array<vec4<f32>, 5>, // pixels per mm
}

@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var<storage, read> S: array<vec4<f32>>;
@group(0) @binding(2) var<storage, read> TEX: array<u32>;
@group(0) @binding(3) var<storage, read_write> ACC: array<vec4<f32>>;
@group(0) @binding(4) var<storage, read_write> GB: array<vec4<f32>>;
@group(0) @binding(5) var<storage, read_write> OUT: array<u32>;

const PI: f32 = 3.14159265;
const EPS: f32 = 1e-3;
const BIG: f32 = 1e30;

// ---------------------------------------------------------------- random

var<private> rs: u32;

fn pcg(v: u32) -> u32 {
    let s = v * 747796405u + 2891336453u;
    let w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}

fn rnd() -> f32 {
    rs = pcg(rs);
    return f32(rs >> 8u) * (1.0 / 16777216.0);
}

// ---------------------------------------------------------------- helpers

fn lum(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

fn maxc(c: vec3<f32>) -> f32 {
    return max(c.x, max(c.y, c.z));
}

fn lin1(c: f32) -> f32 {
    if (c <= 0.04045) {
        return c / 12.92;
    }
    return pow((c + 0.055) / 1.055, 2.4);
}

fn srgb(r: f32, g: f32, b: f32) -> vec3<f32> {
    return vec3<f32>(lin1(r / 255.0), lin1(g / 255.0), lin1(b / 255.0));
}

fn onb_t(n: vec3<f32>) -> vec3<f32> {
    let sg = select(-1.0, 1.0, n.z >= 0.0);
    let a = -1.0 / (sg + n.z);
    let b = n.x * n.y * a;
    return vec3<f32>(1.0 + sg * n.x * n.x * a, sg * b, -sg * n.x);
}

fn onb_b(n: vec3<f32>) -> vec3<f32> {
    let sg = select(-1.0, 1.0, n.z >= 0.0);
    let a = -1.0 / (sg + n.z);
    let b = n.x * n.y * a;
    return vec3<f32>(b, sg + n.y * n.y * a, -n.y);
}

// ---------------------------------------------------------------- materials

struct Mat {
    base: vec3<f32>,
    metallic: f32,
    rough: f32,
    emit: vec3<f32>,
}

fn mat_lerp(a: Mat, b: Mat, tt: f32) -> Mat {
    let t = clamp(tt, 0.0, 1.0);
    return Mat(mix(a.base, b.base, t), a.metallic + (b.metallic - a.metallic) * t,
               a.rough + (b.rough - a.rough) * t, mix(a.emit, b.emit, t));
}

fn mk(base: vec3<f32>, metallic: f32, rough: f32) -> Mat {
    return Mat(base, metallic, rough, vec3<f32>(0.0));
}

// ---------------------------------------------------------------- environment

fn softbox(d: vec3<f32>, dir: vec3<f32>, rad: f32, le: vec3<f32>) -> vec3<f32> {
    let cos_a = clamp(dot(d, normalize(dir)), -1.0, 1.0);
    let a = acos(cos_a);
    if (a < rad) {
        var f = clamp((rad - a) / (rad * 0.35), 0.0, 1.0);
        f = f * f * (3.0 - 2.0 * f);
        return le * f;
    }
    return vec3<f32>(0.0);
}

fn environment(d: vec3<f32>) -> vec3<f32> {
    let up = clamp(d.z, -1.0, 1.0);
    let sky = vec3<f32>(0.10, 0.11, 0.14) * (0.3 + 0.7 * max(up, 0.0));
    let floor_c = vec3<f32>(0.16, 0.16, 0.18) * (1.0 + min(up, 0.0));
    var c = select(floor_c, sky, up >= 0.0);
    c = c + softbox(d, vec3<f32>(-0.55, -0.45, 0.70), 0.36, vec3<f32>(10.0, 9.6, 9.0));
    c = c + softbox(d, vec3<f32>(0.80, 0.15, 0.58), 0.50, vec3<f32>(1.6, 1.8, 2.2));
    c = c + softbox(d, vec3<f32>(0.0, 0.0, 1.0), 0.60, vec3<f32>(1.4, 1.4, 1.45));
    c = c + softbox(d, vec3<f32>(0.20, 0.90, 0.35), 0.32, vec3<f32>(4.5, 4.6, 5.0));
    return c;
}

fn backdrop(d: vec3<f32>) -> vec3<f32> {
    let t = clamp(d.z * 0.5 + 0.5, 0.0, 1.0);
    return vec3<f32>(0.0) * t;
}

// ---------------------------------------------------------------- shapes

struct H {
    t: f32,
    n: vec3<f32>,
}

fn miss() -> H {
    return H(-1.0, vec3<f32>(0.0));
}

fn hit_sphere(o: vec3<f32>, d: vec3<f32>, c: vec3<f32>, r: f32) -> H {
    let oc = o - c;
    let b = dot(oc, d);
    let cc = dot(oc, oc) - r * r;
    let disc = b * b - cc;
    if (disc < 0.0) { return miss(); }
    let t = -b - sqrt(disc);
    if (t > EPS) {
        let p = o + d * t;
        return H(t, (p - c) / r);
    }
    return miss();
}

fn hit_ellipsoid(ray_o: vec3<f32>, ray_d: vec3<f32>, c: vec3<f32>, r: vec3<f32>) -> H {
    let inv = vec3<f32>(1.0) / r;
    let o = (ray_o - c) * inv;
    let d = ray_d * inv;
    let a = dot(d, d);
    let b = dot(o, d);
    let cc = dot(o, o) - 1.0;
    let disc = b * b - a * cc;
    if (disc < 0.0 || a < 1e-20) { return miss(); }
    let t = (-b - sqrt(disc)) / a;
    if (t > EPS) {
        let p = o + d * t;
        return H(t, normalize(p * inv));
    }
    return miss();
}

fn hit_box(o: vec3<f32>, d: vec3<f32>, c: vec3<f32>, a0: vec3<f32>, a1: vec3<f32>, a2: vec3<f32>, h: vec3<f32>) -> H {
    let rel = o - c;
    var tin = -BIG;
    var tout = BIG;
    var nin = vec3<f32>(0.0);
    for (var i = 0; i < 3; i = i + 1) {
        var ax = a0;
        var hh = h.x;
        if (i == 1) { ax = a1; hh = h.y; }
        if (i == 2) { ax = a2; hh = h.z; }
        let oo = dot(rel, ax);
        let dd = dot(d, ax);
        if (abs(dd) < 1e-9) {
            if (abs(oo) > hh) { return miss(); }
            continue;
        }
        var t0 = (-hh - oo) / dd;
        var t1 = (hh - oo) / dd;
        var sgn = -1.0;
        if (t0 > t1) {
            let tmp = t0; t0 = t1; t1 = tmp;
            sgn = 1.0;
        }
        if (t0 > tin) { tin = t0; nin = ax * sgn; }
        if (t1 < tout) { tout = t1; }
        if (tin > tout) { return miss(); }
    }
    if (tin > EPS) {
        // Rounded edge: bend the normal near the box's edges.
        let q = rel + d * tin;
        let br = min(0.3 * min(h.x, min(h.y, h.z)), 0.14);
        let s = vec3<f32>(dot(q, a0), dot(q, a1), dot(q, a2));
        let e = max(abs(s) - (h - vec3<f32>(br)), vec3<f32>(0.0)) * sign(s);
        let soft = a0 * e.x + a1 * e.y + a2 * e.z;
        var n = nin;
        if (dot(soft, soft) > 1e-12) { n = normalize(soft); }
        if (dot(n, d) >= 0.0) { n = nin; }
        return H(tin, n);
    }
    return miss();
}

fn hit_cyl(o: vec3<f32>, d: vec3<f32>, c: vec3<f32>, a: vec3<f32>, r: f32, hl: f32,
           has_clip: bool, cn: vec3<f32>, cd: f32) -> H {
    let rel = o - c;
    let oa = dot(rel, a);
    let da = dot(d, a);
    let op = rel - a * oa;
    let dp = d - a * da;

    var ts0 = -BIG;
    var ts1 = BIG;
    let aa = dot(dp, dp);
    let cc = dot(op, op) - r * r;
    if (aa < 1e-12) {
        if (cc > 0.0) { return miss(); }
    } else {
        let b = dot(op, dp);
        let disc = b * b - aa * cc;
        if (disc < 0.0) { return miss(); }
        let s = sqrt(disc);
        ts0 = (-b - s) / aa;
        ts1 = (-b + s) / aa;
    }

    var tc0 = -BIG;
    var tc1 = BIG;
    var cap_n = a;
    if (abs(da) < 1e-9) {
        if (abs(oa) > hl) { return miss(); }
    } else {
        let t0 = (-hl - oa) / da;
        let t1 = (hl - oa) / da;
        if (t0 < t1) {
            tc0 = t0; tc1 = t1; cap_n = -a;
        } else {
            tc0 = t1; tc1 = t0; cap_n = a;
        }
    }

    var tin = max(ts0, tc0);
    var tout = min(ts1, tc1);
    let side = ts0 >= tc0;
    var plane = false;

    if (has_clip) {
        let nd = dot(cn, d);
        let no = dot(cn, o) - cd;
        if (abs(nd) < 1e-9) {
            if (no > 0.0) { return miss(); }
        } else {
            let tp = -no / nd;
            if (nd > 0.0) {
                if (tp < tout) { tout = tp; }
            } else if (tp > tin) {
                tin = tp;
                plane = true;
            }
        }
    }
    if (tin > tout || tin <= EPS) { return miss(); }
    if (plane) { return H(tin, cn); }
    if (side) {
        let p = o + d * tin - c;
        let radial = p - a * dot(p, a);
        return H(tin, normalize(radial));
    }
    return H(tin, cap_n);
}

fn prim_hit(pi: u32, o: vec3<f32>, d: vec3<f32>) -> H {
    let b = P.prim.x + pi * 6u;
    let kind = u32(S[b].x);
    let v1 = S[b + 1u];
    let v2 = S[b + 2u];
    let v3 = S[b + 3u];
    if (kind == 0u) { return hit_sphere(o, d, v1.xyz, v1.w); }
    if (kind == 1u) { return hit_ellipsoid(o, d, v1.xyz, v2.xyz); }
    if (kind == 2u) { return hit_box(o, d, v1.xyz, v2.xyz, v3.xyz, S[b + 4u].xyz, S[b + 5u].xyz); }
    if (kind == 3u) { return hit_cyl(o, d, v1.xyz, v2.xyz, v1.w, v2.w, false, vec3<f32>(0.0), 0.0); }
    return hit_cyl(o, d, v1.xyz, v2.xyz, v1.w, v2.w, true, v3.xyz, v3.w);
}

struct BH {
    t: f32,
    n: vec3<f32>,
    m: u32,
}

fn bvh_hit(o: vec3<f32>, d: vec3<f32>, tmax: f32) -> BH {
    var best = BH(-1.0, vec3<f32>(0.0), 0u);
    if (P.offs.y == 0u) { return best; }
    var dd = d;
    if (abs(dd.x) < 1e-12) { dd.x = 1e-12; }
    if (abs(dd.y) < 1e-12) { dd.y = 1e-12; }
    if (abs(dd.z) < 1e-12) { dd.z = 1e-12; }
    let inv = vec3<f32>(1.0) / dd;
    var tbest = tmax;
    var stack: array<u32, 64>;
    var sp = 0u;
    stack[0] = 0u;
    sp = 1u;
    loop {
        if (sp == 0u) { break; }
        sp = sp - 1u;
        let ni = stack[sp];
        let lo4 = S[P.offs.x + ni * 2u];
        let hi4 = S[P.offs.x + ni * 2u + 1u];
        let t1 = (lo4.xyz - o) * inv;
        let t2 = (hi4.xyz - o) * inv;
        let tn = min(t1, t2);
        let tf = max(t1, t2);
        let t0 = max(max(tn.x, max(tn.y, tn.z)), 0.0);
        let te = min(min(tf.x, min(tf.y, tf.z)), tbest);
        if (t0 > te) { continue; }
        let cnt = u32(hi4.w);
        if (cnt > 0u) {
            let first = u32(lo4.w);
            for (var k = 0u; k < cnt; k = k + 1u) {
                let h = prim_hit(first + k, o, d);
                if (h.t > 0.0 && h.t < tbest) {
                    tbest = h.t;
                    best = BH(h.t, h.n, u32(S[P.prim.x + (first + k) * 6u].y));
                }
            }
        } else if (sp + 2u <= 64u) {
            stack[sp] = u32(lo4.w);
            sp = sp + 1u;
            stack[sp] = ni + 1u;
            sp = sp + 1u;
        }
    }
    return best;
}

// ---------------------------------------------------------------- the board

// surface ids
const SURF_TOP: u32 = 0u;
const SURF_BOTTOM: u32 = 1u;
const SURF_EDGE: u32 = 2u;
const SURF_HOLE: u32 = 3u;
const SURF_GROUND: u32 = 4u;
const SURF_PRIM: u32 = 5u;
const SURF_NONE: u32 = 9u;

struct Hit {
    t: f32,
    n: vec3<f32>,
    surf: u32,
    m: u32,
}

fn hole(i: u32) -> vec4<f32> {
    return S[P.offs.w + i];
}

fn in_hole(x: f32, y: f32) -> bool {
    for (var i = 0u; i < P.cnt.x; i = i + 1u) {
        let hh = hole(i);
        let dx = x - hh.x;
        let dy = y - hh.y;
        if (dx * dx + dy * dy < hh.z * hh.z) { return true; }
    }
    return false;
}

fn on_board(x: f32, y: f32) -> bool {
    var inside = false;
    var b = S[P.prim.z + P.prim.w - 1u];
    for (var i = 0u; i < P.prim.w; i = i + 1u) {
        let a = S[P.prim.z + i];
        if ((a.y > y) != (b.y > y)) {
            if (x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) { inside = !inside; }
        }
        b = a;
    }
    return inside;
}

fn board_hit(o: vec3<f32>, d: vec3<f32>) -> Hit {
    let bw = P.board.x;
    let bh = P.board.y;
    let bt = P.board.z;
    var tb = BIG;
    var bn = vec3<f32>(0.0);
    var bs = SURF_NONE;

    if (abs(d.z) > 1e-9) {
        // top face
        if (d.z * 1.0 < 0.0) {
            let t = (bt - o.z) / d.z;
            if (t > EPS) {
                let p = o + d * t;
                if (on_board(p.x, p.y) && !in_hole(p.x, p.y) && t < tb) {
                    tb = t; bn = vec3<f32>(0.0, 0.0, 1.0); bs = SURF_TOP;
                }
            }
        }
        // bottom face
        if (d.z * -1.0 < 0.0) {
            let t = (0.0 - o.z) / d.z;
            if (t > EPS) {
                let p = o + d * t;
                if (on_board(p.x, p.y) && !in_hole(p.x, p.y) && t < tb) {
                    tb = t; bn = vec3<f32>(0.0, 0.0, -1.0); bs = SURF_BOTTOM;
                }
            }
        }
    }

    // walls along the outline
    for (var i = 0u; i < P.prim.w; i = i + 1u) {
        let a = S[P.prim.z + i];
        let c = S[P.prim.z + (i + 1u) % P.prim.w];
        let ex = c.x - a.x;
        let ey = c.y - a.y;
        let den = d.x * ey - d.y * ex;
        if (abs(den) < 1e-9) { continue; }
        let ax = a.x - o.x;
        let ay = a.y - o.y;
        let t = (ax * ey - ay * ex) / den;
        let u = (ax * d.y - ay * d.x) / den;
        if (t <= EPS || u < 0.0 || u > 1.0) { continue; }
        let z = o.z + d.z * t;
        if (z >= 0.0 && z <= bt && t < tb) {
            tb = t;
            bn = vec3<f32>(normalize(vec2<f32>(ey, -ex)), 0.0);
            bs = SURF_EDGE;
        }
    }

    // hole walls, seen from inside the hole
    if (P.cnt.x > 0u) {
        var ts_a = -BIG;
        var ts_b = BIG;
        if (abs(d.z) < 1e-9) {
            if (o.z < 0.0 || o.z > bt) { ts_a = 1.0; ts_b = 0.0; }
        } else {
            let a = (0.0 - o.z) / d.z;
            let b = (bt - o.z) / d.z;
            ts_a = min(a, b);
            ts_b = max(a, b);
        }
        if (ts_a <= ts_b && ts_b > EPS) {
            let aa = d.x * d.x + d.y * d.y;
            if (aa > 1e-12) {
                for (var i = 0u; i < P.cnt.x; i = i + 1u) {
                    let hh = hole(i);
                    let ox = o.x - hh.x;
                    let oy = o.y - hh.y;
                    let bb = ox * d.x + oy * d.y;
                    let cc = ox * ox + oy * oy - hh.z * hh.z;
                    let disc = bb * bb - aa * cc;
                    if (disc < 0.0) { continue; }
                    let s = sqrt(disc);
                    let tc0 = (-bb - s) / aa;
                    let tc1 = (-bb + s) / aa;
                    if (tc1 <= EPS || tc1 > ts_b || max(tc0, ts_a) > tc1) { continue; }
                    if (tc1 < tb) {
                        let p = o + d * tc1;
                        tb = tc1;
                        bn = vec3<f32>(normalize(vec2<f32>(hh.x - p.x, hh.y - p.y)), 0.0);
                        bs = SURF_HOLE;
                    }
                }
            }
        }
    }
    return Hit(select(-1.0, tb, bs != SURF_NONE), bn, bs, 0u);
}

fn intersect(o: vec3<f32>, d: vec3<f32>, ground: bool) -> Hit {
    var best = board_hit(o, d);
    var tmax = BIG;
    if (best.surf != SURF_NONE) { tmax = best.t; }
    let bh = bvh_hit(o, d, tmax);
    if (bh.t > 0.0) {
        tmax = bh.t;
        best = Hit(bh.t, bh.n, SURF_PRIM, bh.m);
    }
    if (ground && d.z < -1e-6 && o.z > P.board.w) {
        let t = (P.board.w - o.z) / d.z;
        if (t > EPS && t < tmax) {
            best = Hit(t, vec3<f32>(0.0, 0.0, 1.0), SURF_GROUND, 0u);
        }
    }
    return best;
}

fn texel(l: u32, ix: i32, iy: i32) -> f32 {
    let la = P.layer_a[l];
    let x = clamp(ix, 0, i32(la.y) - 1);
    let y = clamp(iy, 0, i32(la.z) - 1);
    let idx = la.x + u32(y) * la.y + u32(x);
    return f32((TEX[idx >> 2u] >> ((idx & 3u) * 8u)) & 255u) * (1.0 / 255.0);
}

fn sample_layer(l: u32, x: f32, y: f32) -> f32 {
    let ppm = P.layer_b[l].x;
    let fx = x * ppm - 0.5;
    let fy = y * ppm - 0.5;
    let fxl = floor(fx);
    let fyl = floor(fy);
    let ix = i32(fxl);
    let iy = i32(fyl);
    let tx = fx - fxl;
    let ty = fy - fyl;
    let a = texel(l, ix, iy) * (1.0 - tx) + texel(l, ix + 1, iy) * tx;
    let b = texel(l, ix, iy + 1) * (1.0 - tx) + texel(l, ix + 1, iy + 1) * tx;
    return a * (1.0 - ty) + b * ty;
}

struct MS {
    m: Mat,
    n: vec3<f32>,
}

fn material(hit: Hit, p: vec3<f32>, n: vec3<f32>) -> MS {
    if (hit.surf == SURF_PRIM) {
        let b = P.offs.z + hit.m * 2u;
        let a = S[b];
        let c = S[b + 1u];
        return MS(Mat(a.xyz, a.w, c.w, c.xyz), n);
    }
    if (hit.surf == SURF_GROUND) {
        return MS(mk(vec3<f32>(0.05, 0.052, 0.06), 0.0, 0.85), n);
    }
    if (hit.surf == SURF_EDGE) {
        return MS(mk(srgb(150.0, 130.0, 78.0), 0.0, 0.6), n);
    }
    if (hit.surf == SURF_HOLE) {
        return MS(mk(srgb(222.0, 150.0, 120.0), 1.0, 0.38), n);
    }
    let top = hit.surf == SURF_TOP;
    let ye = P.board.y - p.y;
    var cu_l = 1u;
    var open_l = 3u;
    if (top) { cu_l = 0u; open_l = 2u; }
    let c = sample_layer(cu_l, p.x, ye);
    let o = sample_layer(open_l, p.x, ye);

    let maskc = P.mask.xyz;
    let mask = mk(maskc, 0.0, 0.2);
    let mask_cu = mk(min(maskc * 1.35 + vec3<f32>(0.004, 0.004, 0.0), vec3<f32>(1.0)), 0.0, 0.16);
    let fr4 = mk(srgb(170.0, 150.0, 95.0), 0.0, 0.55);
    var finish = mk(srgb(205.0, 208.0, 212.0), 1.0, 0.36);
    if (P.mask.w > 0.5) { finish = mk(srgb(255.0, 204.0, 92.0), 1.0, 0.26); }

    var m = mat_lerp(mask, mask_cu, c * (1.0 - o));
    let opened = mat_lerp(fr4, finish, c);
    m = mat_lerp(m, opened, o);
    if (top) {
        let s = sample_layer(4u, p.x, ye) * (1.0 - o);
        m = mat_lerp(m, mk(srgb(236.0, 236.0, 232.0), 0.0, 0.55), s);
    }

    let h = 0.6 / P.layer_b[cu_l].x;
    let gx = (sample_layer(cu_l, p.x + h, ye) - sample_layer(cu_l, p.x - h, ye)) / (2.0 * h);
    let gy = (sample_layer(cu_l, p.x, ye + h) - sample_layer(cu_l, p.x, ye - h)) / (2.0 * h);
    let k = 0.10 * (1.0 - o);
    let bump = vec3<f32>(-gx * k, gy * k, 0.0);
    return MS(m, normalize(n + bump));
}

// ---------------------------------------------------------------- light

fn schlick(f0: vec3<f32>, c: f32) -> vec3<f32> {
    let m = clamp(1.0 - c, 0.0, 1.0);
    let m5 = m * m * m * m * m;
    return f0 + (vec3<f32>(1.0) - f0) * m5;
}

fn g1(n_dot: f32, a2: f32) -> f32 {
    let c2 = n_dot * n_dot;
    return 2.0 * n_dot / (n_dot + sqrt(a2 + (1.0 - a2) * c2));
}

fn box_dir(i: u32) -> vec3<f32> {
    var a = array<vec3<f32>, 4>(vec3<f32>(-0.55, -0.45, 0.70), vec3<f32>(0.80, 0.15, 0.58), vec3<f32>(0.0, 0.0, 1.0), vec3<f32>(0.20, 0.90, 0.35));
    return normalize(a[i]);
}

fn box_rad(i: u32) -> f32 {
    var a = array<f32, 4>(0.36, 0.50, 0.60, 0.32);
    return a[i];
}

fn box_le(i: u32) -> vec3<f32> {
    var a = array<vec3<f32>, 4>(vec3<f32>(10.0, 9.6, 9.0), vec3<f32>(1.6, 1.8, 2.2), vec3<f32>(1.4, 1.4, 1.45), vec3<f32>(4.5, 4.6, 5.0));
    return a[i];
}

fn box_light(d: vec3<f32>) -> vec3<f32> {
    var c = vec3<f32>(0.0);
    for (var i = 0u; i < 4u; i = i + 1u) { c = c + softbox(d, box_dir(i), box_rad(i), box_le(i)); }
    return c;
}

fn box_solid(i: u32) -> f32 {
    return 2.0 * PI * (1.0 - cos(box_rad(i)));
}

fn box_power(i: u32) -> f32 {
    return lum(box_le(i)) * box_solid(i);
}

fn all_power() -> f32 {
    return box_power(0u) + box_power(1u) + box_power(2u) + box_power(3u);
}

fn light_pdf(d: vec3<f32>) -> f32 {
    let total = all_power();
    var pdf = 0.0;
    for (var i = 0u; i < 4u; i = i + 1u) {
        if (dot(d, box_dir(i)) >= cos(box_rad(i))) { pdf = pdf + box_power(i) / total / box_solid(i); }
    }
    return pdf;
}

fn light_sample() -> vec3<f32> {
    let total = all_power();
    var u = rnd();
    var i = 0u;
    loop {
        if (i >= 3u) { break; }
        let p = box_power(i) / total;
        if (u < p) { break; }
        u = u - p;
        i = i + 1u;
    }
    let axis = box_dir(i);
    let cos_t = 1.0 - rnd() * (1.0 - cos(box_rad(i)));
    let sin_t = sqrt(max(1.0 - cos_t * cos_t, 0.0));
    let phi = 2.0 * PI * rnd();
    return normalize(onb_t(axis) * (sin_t * cos(phi)) + onb_b(axis) * (sin_t * sin(phi)) + axis * cos_t);
}

fn spec_chance(m: Mat, n_dot_v: f32) -> f32 {
    let f0 = vec3<f32>(0.04) * (1.0 - m.metallic) + m.base * m.metallic;
    let spec_w = clamp(lum(schlick(f0, n_dot_v)), 0.0, 1.0);
    let diff_w = lum(m.base * (1.0 - m.metallic)) * (1.0 - spec_w);
    let total = spec_w + diff_w;
    if (total < 1e-6) { return -1.0; }
    return clamp(spec_w / total, 0.05, 1.0);
}

struct Eval {
    f: vec3<f32>,
    pdf: f32,
}

fn eval(m: Mat, n: vec3<f32>, v: vec3<f32>, l: vec3<f32>) -> Eval {
    let n_dot_v = max(dot(n, v), 1e-4);
    let n_dot_l = dot(n, l);
    let p_spec = spec_chance(m, n_dot_v);
    if (n_dot_l <= 0.0 || p_spec < 0.0) { return Eval(vec3<f32>(0.0), 0.0); }
    let f0 = vec3<f32>(0.04) * (1.0 - m.metallic) + m.base * m.metallic;
    let h = normalize(v + l);
    let n_dot_h = max(dot(n, h), 0.0);
    let v_dot_h = max(dot(v, h), 1e-4);
    let alpha = max(m.rough * m.rough, 0.0015);
    let a2 = alpha * alpha;
    // 1 - n_dot_h^2 taken from the cross product keeps precision on the GPU.
    let cr = cross(n, h);
    let k = dot(cr, cr) + a2 * n_dot_h * n_dot_h;
    let dist = a2 / max(PI * k * k, 1e-12);
    let spec = schlick(f0, v_dot_h) * (dist * g1(n_dot_l, a2) * g1(n_dot_v, a2) / (4.0 * n_dot_v));
    let diffuse = m.base * (1.0 - m.metallic) * ((1.0 - lum(schlick(f0, n_dot_v))) * n_dot_l / PI);
    let pdf = p_spec * dist * n_dot_h / (4.0 * v_dot_h) + (1.0 - p_spec) * n_dot_l / PI;
    return Eval(spec + diffuse, pdf);
}

struct Bounce {
    ok: bool,
    dir: vec3<f32>,
    w: vec3<f32>,
    pdf: f32,
}

fn bounce(m: Mat, n: vec3<f32>, v: vec3<f32>) -> Bounce {
    let none = Bounce(false, vec3<f32>(0.0), vec3<f32>(0.0), 0.0);
    let n_dot_v = max(dot(n, v), 1e-4);
    let p_spec = spec_chance(m, n_dot_v);
    if (p_spec < 0.0) { return none; }
    let t = onb_t(n);
    let b = onb_b(n);
    var l: vec3<f32>;
    if (rnd() < p_spec) {
        let alpha = max(m.rough * m.rough, 0.0015);
        let a2 = alpha * alpha;
        let u1 = rnd();
        let u2 = rnd();
        let phi = 2.0 * PI * u1;
        let cos_t = sqrt(max((1.0 - u2) / (1.0 + (a2 - 1.0) * u2), 0.0));
        let sin_t = sqrt(max(1.0 - cos_t * cos_t, 0.0));
        let h = normalize(t * (sin_t * cos(phi)) + b * (sin_t * sin(phi)) + n * cos_t);
        if (dot(v, h) <= 0.0) { return none; }
        l = normalize(h * (2.0 * dot(v, h)) - v);
    } else {
        let u1 = rnd();
        let u2 = rnd();
        let r = sqrt(u1);
        let phi = 2.0 * PI * u2;
        l = normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(1.0 - u1, 0.0)));
    }
    let e = eval(m, n, v, l);
    if (e.pdf <= 1e-8) { return none; }
    return Bounce(true, l, e.f / e.pdf, e.pdf);
}

fn trace(o0: vec3<f32>, d0: vec3<f32>, ground: bool) -> vec3<f32> {
    var o = o0;
    var d = d0;
    var through = vec3<f32>(1.0);
    var light = vec3<f32>(0.0);
    var last_pdf = 0.0;
    for (var depth = 0; depth < i32(P.prim.y); depth = depth + 1) {
        let hit = intersect(o, d, ground);
        if (hit.t <= 0.0) {
            var e = backdrop(d);
            if (depth > 0) {
                let pl = light_pdf(d);
                let w = last_pdf * last_pdf / (last_pdf * last_pdf + pl * pl);
                let boxes = box_light(d);
                e = environment(d) - boxes + boxes * w;
            }
            light = light + through * e;
            break;
        }
        let p = o + d * hit.t;
        var n = hit.n;
        if (dot(n, d) > 0.0) { n = -n; }
        let ms = material(hit, p, n);
        var sn = ms.n;
        if (dot(sn, n) < 0.2) { sn = n; }
        if (maxc(ms.m.emit) > 0.0) { light = light + through * ms.m.emit; }

        let l = light_sample();
        if (dot(l, n) > 0.0) {
            let ev = eval(ms.m, sn, -d, l);
            let pl = light_pdf(l);
            if (ev.pdf > 0.0 && pl > 0.0) {
                if (intersect(p + n * 2e-3, l, ground).t <= 0.0) {
                    let w = pl * pl / (pl * pl + ev.pdf * ev.pdf);
                    light = light + through * ev.f * box_light(l) * (w / pl);
                }
            }
        }

        let bo = bounce(ms.m, sn, -d);
        if (!bo.ok) { break; }
        if (dot(bo.dir, n) <= 0.0) { break; }
        last_pdf = bo.pdf;
        through = through * bo.w;
        if (!(maxc(abs(through)) < 1e20)) { break; }
        if (depth >= 2) {
            let q = clamp(maxc(through), 0.1, 0.95);
            if (rnd() > q) { break; }
            through = through / q;
        }
        o = p + n * 2e-3;
        d = bo.dir;
    }
    return light;
}


// ---------------------------------------------------------------- instant preview
// One camera ray per pixel, lit straight from the studio lights (no bounces).
// Clean and fast; used while the view is moving.

fn box_cos(n: vec3<f32>, dir: vec3<f32>) -> f32 {
    return max(dot(n, normalize(dir)), 0.0);
}

fn irradiance(n: vec3<f32>) -> vec3<f32> {
    // radiance-weighted: ambient + softboxes (L * solid angle * cos / pi)
    var e = mix(vec3<f32>(0.144, 0.144, 0.162), vec3<f32>(0.065, 0.072, 0.091), clamp(n.z * 0.5 + 0.5, 0.0, 1.0));
    e = e + vec3<f32>(10.0, 9.6, 9.0) * (0.36 * 0.36 * 0.75) * box_cos(n, vec3<f32>(-0.55, -0.45, 0.70));
    e = e + vec3<f32>(1.6, 1.8, 2.2) * (0.50 * 0.50 * 0.75) * box_cos(n, vec3<f32>(0.80, 0.15, 0.58));
    e = e + vec3<f32>(1.4, 1.4, 1.45) * (0.60 * 0.60 * 0.75) * box_cos(n, vec3<f32>(0.0, 0.0, 1.0));
    e = e + vec3<f32>(4.5, 4.6, 5.0) * (0.32 * 0.32 * 0.75) * box_cos(n, vec3<f32>(0.20, 0.90, 0.35));
    return e;
}

fn softbox_rough(d: vec3<f32>, dir: vec3<f32>, rad: f32, le: vec3<f32>, rough: f32) -> vec3<f32> {
    let a = acos(clamp(dot(d, normalize(dir)), -1.0, 1.0));
    let blur = rough * 0.9;
    let width = rad * 0.35 + blur;
    var f = clamp((rad + blur * 0.5 - a) / width, 0.0, 1.0);
    f = f * f * (3.0 - 2.0 * f);
    let k = rad / (rad + blur);
    return le * f * k * k;
}

fn env_rough(d: vec3<f32>, rough: f32) -> vec3<f32> {
    let up = clamp(d.z, -1.0, 1.0);
    let sky = vec3<f32>(0.10, 0.11, 0.14) * (0.3 + 0.7 * max(up, 0.0));
    let floor_c = vec3<f32>(0.16, 0.16, 0.18) * (1.0 + min(up, 0.0));
    var c = select(floor_c, sky, up >= 0.0);
    c = c + softbox_rough(d, vec3<f32>(-0.55, -0.45, 0.70), 0.36, vec3<f32>(10.0, 9.6, 9.0), rough);
    c = c + softbox_rough(d, vec3<f32>(0.80, 0.15, 0.58), 0.50, vec3<f32>(1.6, 1.8, 2.2), rough);
    c = c + softbox_rough(d, vec3<f32>(0.0, 0.0, 1.0), 0.60, vec3<f32>(1.4, 1.4, 1.45), rough);
    c = c + softbox_rough(d, vec3<f32>(0.20, 0.90, 0.35), 0.32, vec3<f32>(4.5, 4.6, 5.0), rough);
    return c;
}

fn preview(o: vec3<f32>, d: vec3<f32>) -> vec3<f32> {
    let hit = intersect(o, d, P.cnt.y != 0u);
    if (hit.t <= 0.0) { return vec3<f32>(0.0); }
    let p = o + d * hit.t;
    var n = hit.n;
    if (dot(n, d) > 0.0) { n = -n; }
    let ms = material(hit, p, n);
    var sn = ms.n;
    if (dot(sn, n) < 0.2) { sn = n; }
    let m = ms.m;
    let v = -d;
    let n_dot_v = max(dot(sn, v), 1e-4);
    let f0 = vec3<f32>(0.04) * (1.0 - m.metallic) + m.base * m.metallic;
    let f = schlick(f0, n_dot_v);
    let diffuse = m.base * (1.0 - m.metallic);

    // Key light shadow: one ray towards a random point of the big softbox.
    let key = normalize(vec3<f32>(-0.55, -0.45, 0.70));
    let kt = onb_t(key);
    let kb = onb_b(key);
    let ur = sqrt(rnd()) * 0.36;
    let ph = 6.2831853 * rnd();
    let kdir = normalize(key + kt * (ur * cos(ph)) + kb * (ur * sin(ph)));
    var lit = 1.0;
    let so = p + n * 2e-3;
    if (dot(kdir, n) > 0.0) {
        let sh = intersect(so, kdir, false);
        if (sh.t > 0.0) { lit = 0.0; }
    } else {
        lit = 0.0;
    }
    var irr = irradiance(sn);
    // take the key light's share out and put it back, shadowed
    let key_e = vec3<f32>(10.0, 9.6, 9.0) * (0.36 * 0.36 * 0.75) * box_cos(sn, key);
    irr = irr - key_e * (1.0 - lit);

    let r = reflect(d, sn);
    var spec = env_rough(r, m.rough);
    if (dot(r, n) < 0.0) { spec = spec * 0.0; }
    return diffuse * (1.0 - lum(f)) * irr + f * spec;
}

// ---------------------------------------------------------------- entry points

@compute @workgroup_size(8, 8, 1)
fn trace_main(@builtin(global_invocation_id) gid: vec3<u32>) {
    let w = P.dims.x;
    let h = P.dims.y;
    if (gid.x >= w || gid.y >= h) { return; }
    let idx = gid.y * w + gid.x;
    let ground = P.cnt.y != 0u;
    let eye = P.eye.xyz;

    if (P.dims.z == 0u) {
        // First batch: remember what the camera sees at the pixel centre.
        let sx = (f32(gid.x) + 0.5) / f32(w) * 2.0 - 1.0;
        let sy = 1.0 - (f32(gid.y) + 0.5) / f32(h) * 2.0;
        let d = normalize(P.fwd.xyz + P.right.xyz * sx + P.up.xyz * sy);
        let hit = intersect(eye, d, ground);
        if (hit.t > 0.0) {
            let p = eye + d * hit.t;
            let ms = material(hit, p, hit.n);
            GB[idx * 2u] = vec4<f32>(hit.n, hit.t);
            GB[idx * 2u + 1u] = vec4<f32>(ms.m.base, 0.0);
        } else {
            GB[idx * 2u] = vec4<f32>(0.0, 0.0, 0.0, 1e9);
            GB[idx * 2u + 1u] = vec4<f32>(0.0);
        }
    }

    var acc = vec3<f32>(0.0);
    for (var s = 0u; s < P.dims.w; s = s + 1u) {
        rs = pcg(idx ^ pcg((P.dims.z + s) * 9781u + 1u));
        rs = pcg(rs + 77u);
        let sx = (f32(gid.x) + rnd()) / f32(w) * 2.0 - 1.0;
        let sy = 1.0 - (f32(gid.y) + rnd()) / f32(h) * 2.0;
        let d = normalize(P.fwd.xyz + P.right.xyz * sx + P.up.xyz * sy);
        var c = vec3<f32>(0.0);
        if (P.prim.y == 0u) { c = preview(eye, d); } else { c = trace(eye, d, ground); }
        let l = lum(c);
        if (l > 8.0) { c = c * (8.0 / l); }
        if (maxc(abs(c)) < 1e20) { acc = acc + c; }
    }
    ACC[idx] = ACC[idx] + vec4<f32>(acc, 0.0);
}

fn avg_at(x: i32, y: i32, inv: f32) -> vec3<f32> {
    return ACC[u32(y) * P.dims.x + u32(x)].xyz * inv;
}

fn film(v0: f32) -> f32 {
    let v1 = v0 * 0.9;
    var v = (v1 * (2.51 * v1 + 0.03)) / (v1 * (2.43 * v1 + 0.59) + 0.14);
    v = clamp(v, 0.0, 1.0);
    if (v <= 0.0031308) { return v * 12.92; }
    return 1.055 * pow(v, 1.0 / 2.4) - 0.055;
}

@compute @workgroup_size(8, 8, 1)
fn resolve_main(@builtin(global_invocation_id) gid: vec3<u32>) {
    let w = i32(P.dims.x);
    let h = i32(P.dims.y);
    let x = i32(gid.x);
    let y = i32(gid.y);
    if (x >= w || y >= h) { return; }
    let total = max(P.cnt.z, 1u);
    let inv = 1.0 / f32(total);
    var radius = 0;
    if (P.prim.y == 0u) { radius = 0; }
    else if (total < 16u) { radius = 3; }
    else if (total < 64u) { radius = 2; }
    else if (total < 320u) { radius = 1; }

    var col = avg_at(x, y, inv);
    if (radius > 0) {
        let sigma = f32(radius) * 0.65;
        let i0 = u32(y * w + x);
        let g0 = GB[i0 * 2u];
        let a0 = GB[i0 * 2u + 1u].xyz;
        var acc = vec3<f32>(0.0);
        var wsum = 0.0;
        for (var dy = -radius; dy <= radius; dy = dy + 1) {
            let yy = y + dy;
            if (yy < 0 || yy >= h) { continue; }
            for (var dx = -radius; dx <= radius; dx = dx + 1) {
                let xx = x + dx;
                if (xx < 0 || xx >= w) { continue; }
                let i = u32(yy * w + xx);
                let g = GB[i * 2u];
                let a = GB[i * 2u + 1u].xyz;
                let sp = f32(dx * dx + dy * dy) / (2.0 * sigma * sigma);
                let wn = pow(max(dot(g0.xyz, g.xyz), 0.0), 12.0);
                let dd = abs(g.w - g0.w) / max(g0.w, 1.0);
                let wd = exp(-dd * 60.0);
                let da = a - a0;
                let wa = exp(-dot(da, da) * 80.0);
                let wt = exp(-sp) * wn * wd * wa;
                acc = acc + avg_at(xx, yy, inv) * wt;
                wsum = wsum + wt;
            }
        }
        if (wsum > 1e-6) { col = acc / wsum; }
    }
    let r = u32(film(col.x) * 255.0 + 0.5);
    let g = u32(film(col.y) * 255.0 + 0.5);
    let b = u32(film(col.z) * 255.0 + 0.5);
    OUT[u32(y * w + x)] = r | (g << 8u) | (b << 16u) | (255u << 24u);
}
