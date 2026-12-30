//! Board layers (copper, solder-mask openings, silkscreen) drawn into
//! grey-scale pictures, which the renderer reads like textures.
//! Coordinates are board millimetres in the editor's frame (y down).

use rayon::prelude::*;
use serde::Deserialize;

#[derive(Deserialize, Default, Clone)]
pub struct Shapes {
    /// Rounded lines: [ax, ay, bx, by, radius].
    #[serde(default)]
    pub caps: Vec<[f32; 5]>,
    /// Rectangles: [x0, y0, x1, y1].
    #[serde(default)]
    pub rects: Vec<[f32; 4]>,
    /// Copper pour, as non-overlapping strips [x0, y0, x1, y1]. Drawn as one
    /// area, so no lines show where strips meet.
    #[serde(default)]
    pub pour: Vec<[f32; 4]>,
    /// Grid step (mm) the pour was filled on: the size of its stair steps.
    #[serde(default)]
    pub pour_cell: f32,
}

pub struct Layer {
    pub w: usize,
    pub h: usize,
    pub ppm: f32,
    pub data: Vec<u8>,
}

impl Layer {
    pub fn new(board_w: f32, board_h: f32, ppm: f32) -> Layer {
        let w = ((board_w * ppm).ceil() as usize).max(1);
        let h = ((board_h * ppm).ceil() as usize).max(1);
        Layer { w, h, ppm, data: vec![0; w * h] }
    }

    pub fn draw(&mut self, s: &Shapes) {
        for c in &s.caps {
            self.cap(c[0], c[1], c[2], c[3], c[4]);
        }
        for r in &s.rects {
            self.rect(r[0], r[1], r[2], r[3]);
        }
        self.pour(&s.pour, s.pour_cell);
    }

    /// Draws a pour. The strips' exact pixel areas are added together, the
    /// picture is softened by about half a grid step to round off the stairs,
    /// then sharpened back to a crisp edge in the same place.
    fn pour(&mut self, strips: &[[f32; 4]], cell: f32) {
        if strips.is_empty() {
            return;
        }
        let (w, h, ppm) = (self.w, self.h, self.ppm);
        let mut area = vec![0.0f32; w * h];
        for r in strips {
            let (x0, y0, x1, y1) = (r[0] * ppm, r[1] * ppm, r[2] * ppm, r[3] * ppm);
            let (ax, bx) = (x0.floor().max(0.0) as usize, (x1.ceil().max(0.0) as usize).min(w));
            let (ay, by) = (y0.floor().max(0.0) as usize, (y1.ceil().max(0.0) as usize).min(h));
            for iy in ay..by {
                let cy = (y1.min(iy as f32 + 1.0) - y0.max(iy as f32)).max(0.0);
                for ix in ax..bx {
                    let cx = (x1.min(ix as f32 + 1.0) - x0.max(ix as f32)).max(0.0);
                    area[iy * w + ix] += cx * cy;
                }
            }
        }

        let sigma = (cell * ppm * 0.6).clamp(0.6, 6.0);
        let reach = (sigma * 2.5).ceil() as i64;
        let mut kernel: Vec<f32> = (-reach..=reach)
            .map(|i| (-((i * i) as f32) / (2.0 * sigma * sigma)).exp())
            .collect();
        let sum: f32 = kernel.iter().sum();
        kernel.iter_mut().for_each(|k| *k /= sum);

        // Blur along the rows, then down the columns.
        let mut rows = vec![0.0f32; w * h];
        rows.par_chunks_mut(w).zip(area.par_chunks(w)).for_each(|(out, line)| {
            for (x, o) in out.iter_mut().enumerate() {
                for (k, weight) in kernel.iter().enumerate() {
                    let sx = (x as i64 + k as i64 - reach).clamp(0, w as i64 - 1) as usize;
                    *o += line[sx].min(1.0) * weight;
                }
            }
        });
        // A blurred straight edge changes by 1 / (2.5 sigma) per pixel.
        let sharpen = sigma * 2.5;
        self.data.par_chunks_mut(w).enumerate().for_each(|(y, out)| {
            for (x, o) in out.iter_mut().enumerate() {
                let mut v = 0.0;
                for (k, weight) in kernel.iter().enumerate() {
                    let sy = (y as i64 + k as i64 - reach).clamp(0, h as i64 - 1) as usize;
                    v += rows[sy * w + x] * weight;
                }
                let cov = (0.5 + (v - 0.5) * sharpen).clamp(0.0, 1.0);
                *o = (*o).max((cov * 255.0) as u8);
            }
        });
    }

    #[inline]
    fn put(&mut self, ix: usize, iy: usize, d_mm: f32) {
        let cov = (0.5 - d_mm * self.ppm).clamp(0.0, 1.0);
        let v = (cov * 255.0) as u8;
        let p = &mut self.data[iy * self.w + ix];
        if v > *p {
            *p = v;
        }
    }

    fn range(&self, lo: f32, hi: f32, n: usize) -> (usize, usize) {
        let a = ((lo * self.ppm).floor() as i64 - 1).clamp(0, n as i64 - 1) as usize;
        let b = ((hi * self.ppm).ceil() as i64 + 1).clamp(0, n as i64 - 1) as usize;
        (a, b)
    }

    fn cap(&mut self, ax: f32, ay: f32, bx: f32, by: f32, r: f32) {
        let (x0, x1) = self.range(ax.min(bx) - r, ax.max(bx) + r, self.w);
        let (y0, y1) = self.range(ay.min(by) - r, ay.max(by) + r, self.h);
        let (dx, dy) = (bx - ax, by - ay);
        let len2 = dx * dx + dy * dy;
        for iy in y0..=y1 {
            let py = (iy as f32 + 0.5) / self.ppm;
            for ix in x0..=x1 {
                let px = (ix as f32 + 0.5) / self.ppm;
                let t = if len2 < 1e-12 {
                    0.0
                } else {
                    (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0.0, 1.0)
                };
                let (qx, qy) = (ax + dx * t, ay + dy * t);
                let d = ((px - qx).powi(2) + (py - qy).powi(2)).sqrt() - r;
                self.put(ix, iy, d);
            }
        }
    }

    fn rect(&mut self, x0m: f32, y0m: f32, x1m: f32, y1m: f32) {
        let (x0, x1) = self.range(x0m, x1m, self.w);
        let (y0, y1) = self.range(y0m, y1m, self.h);
        for iy in y0..=y1 {
            let py = (iy as f32 + 0.5) / self.ppm;
            for ix in x0..=x1 {
                let px = (ix as f32 + 0.5) / self.ppm;
                let dx = (x0m - px).max(px - x1m);
                let dy = (y0m - py).max(py - y1m);
                let d = if dx > 0.0 || dy > 0.0 {
                    (dx.max(0.0).powi(2) + dy.max(0.0).powi(2)).sqrt()
                } else {
                    dx.max(dy)
                };
                self.put(ix, iy, d);
            }
        }
    }

    #[inline]
    fn px(&self, ix: i64, iy: i64) -> f32 {
        let x = ix.clamp(0, self.w as i64 - 1) as usize;
        let y = iy.clamp(0, self.h as i64 - 1) as usize;
        self.data[y * self.w + x] as f32 * (1.0 / 255.0)
    }

    /// Smooth value 0..1 at a board position (mm).
    pub fn sample(&self, x: f32, y: f32) -> f32 {
        let fx = x * self.ppm - 0.5;
        let fy = y * self.ppm - 0.5;
        let (ix, iy) = (fx.floor() as i64, fy.floor() as i64);
        let (tx, ty) = (fx - ix as f32, fy - iy as f32);
        let a = self.px(ix, iy) * (1.0 - tx) + self.px(ix + 1, iy) * tx;
        let b = self.px(ix, iy + 1) * (1.0 - tx) + self.px(ix + 1, iy + 1) * tx;
        a * (1.0 - ty) + b * ty
    }

    /// Slope of the picture at a position, per mm (for a raised-edge look).
    pub fn gradient(&self, x: f32, y: f32) -> (f32, f32) {
        let h = 0.6 / self.ppm;
        (
            (self.sample(x + h, y) - self.sample(x - h, y)) / (2.0 * h),
            (self.sample(x, y + h) - self.sample(x, y - h)) / (2.0 * h),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pour_strips_join_without_lines() {
        let mut l = Layer::new(10.0, 10.0, 32.0);
        // Strips 0.11 mm tall, so their edges fall inside pixels.
        let pour = (0..40).map(|i| [2.0, 2.0 + i as f32 * 0.11, 8.0, 2.0 + (i + 1) as f32 * 0.11]).collect();
        l.draw(&Shapes { pour, pour_cell: 0.11, ..Default::default() });
        for i in 0..300 {
            assert!(l.sample(5.0, 2.3 + i as f32 * 0.012) > 0.99);
        }
        assert!(l.sample(1.8, 4.0) < 0.01);
        assert!(l.sample(8.2, 4.0) < 0.01);
    }

    #[test]
    fn capsule_and_rect_are_drawn() {
        let mut l = Layer::new(10.0, 10.0, 20.0);
        l.draw(&Shapes {
            caps: vec![[2.0, 2.0, 8.0, 2.0, 0.5]],
            rects: vec![[3.0, 5.0, 6.0, 7.0]],
            ..Default::default()
        });
        assert!(l.sample(5.0, 2.0) > 0.99);
        assert!(l.sample(5.0, 3.0) < 0.01);
        assert!(l.sample(4.5, 6.0) > 0.99);
        assert!(l.sample(7.5, 6.0) < 0.01);
    }
}
