//! Board layers (copper, solder-mask openings, silkscreen) drawn into
//! grey-scale pictures, which the renderer reads like textures.
//! Coordinates are board millimetres in the editor's frame (y down).

use serde::Deserialize;

#[derive(Deserialize, Default, Clone)]
pub struct Shapes {
    /// Rounded lines: [ax, ay, bx, by, radius].
    #[serde(default)]
    pub caps: Vec<[f32; 5]>,
    /// Rectangles: [x0, y0, x1, y1].
    #[serde(default)]
    pub rects: Vec<[f32; 4]>,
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
    fn capsule_and_rect_are_drawn() {
        let mut l = Layer::new(10.0, 10.0, 20.0);
        l.draw(&Shapes {
            caps: vec![[2.0, 2.0, 8.0, 2.0, 0.5]],
            rects: vec![[3.0, 5.0, 6.0, 7.0]],
        });
        assert!(l.sample(5.0, 2.0) > 0.99);
        assert!(l.sample(5.0, 3.0) < 0.01);
        assert!(l.sample(4.5, 6.0) > 0.99);
        assert!(l.sample(7.5, 6.0) < 0.01);
    }
}
