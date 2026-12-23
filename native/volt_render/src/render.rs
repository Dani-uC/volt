//! The renderer object: holds the scene, camera and the running average of
//! samples, and renders passes on several threads.

use rayon::prelude::*;

use crate::math::*;
use crate::scene::*;
use crate::shade;

#[derive(Clone, Copy, Debug)]
pub struct Camera {
    pub eye: V3,
    pub target: V3,
    /// Vertical field of view in degrees.
    pub fov: f32,
}

/// What the C interface needs from a renderer (CPU or GPU).
pub trait Engine {
    fn width(&self) -> usize;
    fn height(&self) -> usize;
    fn scene_info(&self) -> (V3, f32);
    fn set_view(&mut self, w: usize, h: usize, cam: Camera);
    fn set_style(&mut self, mask: i32, gold: bool);
    /// Fewer bounces for a quick, clean picture while the view is moving.
    fn set_preview(&mut self, _on: bool) {}
    fn pass(&mut self, spp: u32, out: &mut [u8]) -> u32;
    fn name(&self) -> String;
}

impl Engine for Renderer {
    fn width(&self) -> usize {
        Renderer::width(self)
    }
    fn height(&self) -> usize {
        Renderer::height(self)
    }
    fn scene_info(&self) -> (V3, f32) {
        Renderer::scene_info(self)
    }
    fn set_view(&mut self, w: usize, h: usize, cam: Camera) {
        Renderer::set_view(self, w, h, cam)
    }
    fn set_style(&mut self, mask: i32, gold: bool) {
        Renderer::set_style(self, mask, gold)
    }
    fn pass(&mut self, spp: u32, out: &mut [u8]) -> u32 {
        Renderer::pass(self, spp, out)
    }
    fn set_preview(&mut self, on: bool) {
        self.style.depth = if on { 0 } else { 6 };
    }
    fn name(&self) -> String {
        "CPU".into()
    }
}

pub struct Renderer {
    scene: Scene,
    style: Style,
    cam: Camera,
    w: usize,
    h: usize,
    sum: Vec<f32>,
    /// Per pixel: normal xyz, distance, colour rgb of what the camera sees
    /// first. Guides the noise filter so it does not blur edges.
    gbuf: Vec<[f32; 7]>,
    samples: u32,
    pool: rayon::ThreadPool,
}

impl Renderer {
    pub fn new(json: &str) -> Result<Renderer, String> {
        let scene = Scene::from_json(json)?;
        let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);
        let threads = if cores > 2 { cores - 1 } else { cores };
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .build()
            .map_err(|e| format!("threads: {e}"))?;
        let c = scene.centre;
        let cam = Camera {
            eye: c + v3(0.0, -scene.radius * 2.2, scene.radius * 1.8),
            target: c,
            fov: 35.0,
        };
        Ok(Renderer {
            scene,
            style: Style::new(0, true),
            cam,
            w: 0,
            h: 0,
            sum: Vec::new(),
            gbuf: Vec::new(),
            samples: 0,
            pool,
        })
    }

    pub fn width(&self) -> usize {
        self.w
    }
    pub fn height(&self) -> usize {
        self.h
    }

    pub fn scene_info(&self) -> (V3, f32) {
        (self.scene.centre, self.scene.radius)
    }

    pub fn set_view(&mut self, w: usize, h: usize, cam: Camera) {
        let w = w.clamp(16, 4096);
        let h = h.clamp(16, 4096);
        if w != self.w || h != self.h {
            self.w = w;
            self.h = h;
            self.sum = vec![0.0; w * h * 3];
            self.gbuf = vec![[0.0; 7]; w * h];
        } else {
            self.sum.iter_mut().for_each(|v| *v = 0.0);
        }
        self.cam = cam;
        self.style.ground = false; // plain black background
        self.samples = 0;
    }

    pub fn set_style(&mut self, mask: i32, gold: bool) {
        let (ground, depth) = (self.style.ground, self.style.depth);
        self.style = Style::new(mask, gold);
        self.style.ground = ground;
        self.style.depth = depth;
        self.sum.iter_mut().for_each(|v| *v = 0.0);
        self.samples = 0;
    }

    /// Adds `spp` samples per pixel, then writes the average as an 8-bit
    /// RGBA picture into `out`. Returns the samples per pixel so far.
    pub fn pass(&mut self, spp: u32, out: &mut [u8]) -> u32 {
        if self.w == 0 || self.h == 0 || out.len() < self.w * self.h * 4 {
            return 0;
        }
        let (w, h) = (self.w, self.h);
        let scene = &self.scene;
        let style = self.style;
        let first = self.samples;

        // Camera frame.
        let cam = self.cam;
        let fwd = (cam.target - cam.eye).norm();
        let up_hint = if fwd.z.abs() > 0.999 { v3(0.0, 1.0, 0.0) } else { v3(0.0, 0.0, 1.0) };
        let right = fwd.cross(up_hint).norm();
        let up = right.cross(fwd).norm();
        let half_h = (cam.fov.to_radians() * 0.5).tan();
        let half_w = half_h * w as f32 / h as f32;

        self.pool.install(|| {
            self.sum.par_chunks_mut(w * 3).enumerate().for_each(|(y, row)| {
                for x in 0..w {
                    let mut rng = Rng::new(((y * w + x) as u64) << 20 | first as u64, 77);
                    let mut acc = V3::ZERO;
                    for _ in 0..spp {
                        let sx = (x as f32 + rng.f32()) / w as f32 * 2.0 - 1.0;
                        let sy = 1.0 - (y as f32 + rng.f32()) / h as f32 * 2.0;
                        let d = (fwd + right * (sx * half_w) + up * (sy * half_h)).norm();
                        let c = if style.depth == 0 {
                            shade::preview(scene, &style, Ray { o: cam.eye, d }, &mut rng)
                        } else {
                            shade::trace(scene, &style, Ray { o: cam.eye, d }, &mut rng)
                        };
                        // Tame rare very bright samples ("fireflies").
                        let l = c.lum();
                        let c = if l > 8.0 { c * (8.0 / l) } else { c };
                        if c.is_finite() {
                            acc = acc + c;
                        }
                    }
                    row[x * 3] += acc.x;
                    row[x * 3 + 1] += acc.y;
                    row[x * 3 + 2] += acc.z;
                }
            });
        });
        if first == 0 {
            let gb = &mut self.gbuf;
            self.pool.install(|| {
                gb.par_chunks_mut(w).enumerate().for_each(|(y, row)| {
                    for x in 0..w {
                        let sx = (x as f32 + 0.5) / w as f32 * 2.0 - 1.0;
                        let sy = 1.0 - (y as f32 + 0.5) / h as f32 * 2.0;
                        let d = (fwd + right * (sx * half_w) + up * (sy * half_h)).norm();
                        let ray = Ray { o: cam.eye, d };
                        row[x] = match scene.intersect(&ray, style.ground) {
                            Some(hit) => {
                                let p = ray.o + ray.d * hit.t;
                                let (m, _) = scene.material(&hit, p, hit.n, &style);
                                [hit.n.x, hit.n.y, hit.n.z, hit.t, m.base.x, m.base.y, m.base.z]
                            }
                            None => [0.0, 0.0, 0.0, 1e9, 0.0, 0.0, 0.0],
                        };
                    }
                });
            });
        }
        self.samples += spp;

        // Average so far.
        let inv = 1.0 / self.samples as f32;
        let avg: Vec<V3> = self
            .sum
            .chunks(3)
            .map(|s| v3(s[0] * inv, s[1] * inv, s[2] * inv))
            .collect();

        // Noise filter: strong while few samples exist, gone once there are many.
        let radius: i32 = if self.style.depth == 0 {
            0
        } else {
            match self.samples {
                0..=15 => 3,
                16..=63 => 2,
                64..=319 => 1,
                _ => 0,
            }
        };
        let gb = &self.gbuf;
        let filtered: Vec<V3> = if radius == 0 {
            avg
        } else {
            let sigma = radius as f32 * 0.65;
            let mut outv = vec![V3::ZERO; w * h];
            self.pool.install(|| {
                outv.par_chunks_mut(w).enumerate().for_each(|(y, row)| {
                    for x in 0..w {
                        let g0 = &gb[y * w + x];
                        let n0 = v3(g0[0], g0[1], g0[2]);
                        let a0 = v3(g0[4], g0[5], g0[6]);
                        let mut acc = V3::ZERO;
                        let mut wsum = 0.0;
                        for dy in -radius..=radius {
                            let yy = y as i32 + dy;
                            if yy < 0 || yy >= h as i32 {
                                continue;
                            }
                            for dx in -radius..=radius {
                                let xx = x as i32 + dx;
                                if xx < 0 || xx >= w as i32 {
                                    continue;
                                }
                                let i = yy as usize * w + xx as usize;
                                let g = &gb[i];
                                let n = v3(g[0], g[1], g[2]);
                                let a = v3(g[4], g[5], g[6]);
                                let sp = ((dx * dx + dy * dy) as f32) / (2.0 * sigma * sigma);
                                let wn = n0.dot(n).max(0.0).powi(12);
                                let dd = (g[3] - g0[3]).abs() / g0[3].max(1.0);
                                let wd = (-dd * 60.0).exp();
                                let da = a - a0;
                                let wa = (-da.dot(da) * 80.0).exp();
                                let wt = (-sp).exp() * wn * wd * wa;
                                acc = acc + avg[i] * wt;
                                wsum += wt;
                            }
                        }
                        row[x] = if wsum > 1e-6 { acc / wsum } else { avg[y * w + x] };
                    }
                });
            });
            outv
        };

        out[..w * h * 4]
            .par_chunks_mut(4)
            .zip(filtered.par_iter())
            .for_each(|(px, c)| {
                let t = |v: f32| {
                    // ACES-style film curve, then sRGB.
                    let v = v * 0.9;
                    let v = (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14);
                    let v = v.clamp(0.0, 1.0);
                    let g = if v <= 0.0031308 { v * 12.92 } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 };
                    (g * 255.0 + 0.5) as u8
                };
                px[0] = t(c.x);
                px[1] = t(c.y);
                px[2] = t(c.z);
                px[3] = 255;
            });
        self.samples
    }
}
