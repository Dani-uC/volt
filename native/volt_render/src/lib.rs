//! Ray-traced 3D board renderer for VoltSim Desktop.
//!
//! Flutter calls it through a small C interface (see the `vr_*` functions):
//! create a renderer from a scene description (JSON), set the camera and
//! picture size, then ask for passes. Every pass adds samples to a running
//! average, so the picture gets cleaner the longer you wait.

pub mod gpu;
pub mod math;
pub mod parts;
pub mod prims;
pub mod render;
pub mod scene;
pub mod shade;
pub mod tex;

pub use gpu::GpuRenderer;
pub use render::{Camera, Engine, Renderer};

use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};

pub const VERSION: u32 = 2;

/// What the C side holds on to.
pub struct Handle {
    engine: Box<dyn Engine>,
}

/// Picks a renderer. `mode`: 0 = graphics card if there is one, otherwise
/// the processor; 1 = processor only; 2 = graphics card only.
pub fn make_engine(json: &str, mode: i32) -> Result<Box<dyn Engine>, String> {
    let soft = std::env::var("VOLT_RENDER_ALLOW_SOFT").map(|v| v == "1").unwrap_or(false);
    let force_cpu = std::env::var("VOLT_RENDER_CPU").map(|v| v == "1").unwrap_or(false);
    if mode != 1 && !force_cpu {
        match catch_unwind(AssertUnwindSafe(|| GpuRenderer::new(json, soft))) {
            Ok(Ok(g)) => return Ok(Box::new(g)),
            Ok(Err(e)) => {
                if mode == 2 {
                    return Err(e);
                }
            }
            Err(_) => {
                if mode == 2 {
                    return Err("the graphics renderer stopped unexpectedly".into());
                }
            }
        }
    }
    Ok(Box::new(Renderer::new(json)?))
}

#[no_mangle]
pub extern "C" fn vr_version() -> u32 {
    VERSION
}

/// Memory the caller can fill and pass back (so Dart does not need a
/// separate allocator package).
#[no_mangle]
pub extern "C" fn vr_alloc(size: usize) -> *mut u8 {
    let mut v = vec![0u8; size.max(1)];
    let p = v.as_mut_ptr();
    std::mem::forget(v);
    p
}

#[no_mangle]
pub unsafe extern "C" fn vr_free(ptr: *mut u8, size: usize) {
    if !ptr.is_null() {
        drop(Vec::from_raw_parts(ptr, size.max(1), size.max(1)));
    }
}

/// Builds a renderer from scene JSON. `mode`: 0 graphics card if available
/// (else processor), 1 processor only, 2 graphics card only. Returns null on
/// failure and writes a message (NUL-terminated) into `err` if it is not null.
#[no_mangle]
pub unsafe extern "C" fn vr_create_ex(
    json: *const u8,
    len: usize,
    mode: i32,
    err: *mut c_char,
    err_cap: usize,
) -> *mut Handle {
    let write_err = |msg: &str| {
        if !err.is_null() && err_cap > 0 {
            let bytes = msg.as_bytes();
            let n = bytes.len().min(err_cap - 1);
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), err as *mut u8, n);
            *err.add(n) = 0;
        }
    };
    if json.is_null() {
        write_err("no scene given");
        return std::ptr::null_mut();
    }
    let text = match std::str::from_utf8(std::slice::from_raw_parts(json, len)) {
        Ok(t) => t,
        Err(_) => {
            write_err("scene is not valid text");
            return std::ptr::null_mut();
        }
    };
    match catch_unwind(|| make_engine(text, mode)) {
        Ok(Ok(e)) => Box::into_raw(Box::new(Handle { engine: e })),
        Ok(Err(e)) => {
            write_err(&e);
            std::ptr::null_mut()
        }
        Err(_) => {
            write_err("the renderer stopped unexpectedly while reading the scene");
            std::ptr::null_mut()
        }
    }
}

/// Same as `vr_create_ex` with mode 0.
#[no_mangle]
pub unsafe extern "C" fn vr_create(json: *const u8, len: usize, err: *mut c_char, err_cap: usize) -> *mut Handle {
    vr_create_ex(json, len, 0, err, err_cap)
}

/// Writes the name of the renderer in use ("CPU" or "GPU: ...") into `buf`
/// (NUL-terminated).
#[no_mangle]
pub unsafe extern "C" fn vr_backend_name(r: *const Handle, buf: *mut c_char, cap: usize) -> i32 {
    if r.is_null() || buf.is_null() || cap == 0 {
        return -1;
    }
    let name = (*r).engine.name();
    let bytes = name.as_bytes();
    let n = bytes.len().min(cap - 1);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf as *mut u8, n);
    *buf.add(n) = 0;
    0
}

#[no_mangle]
pub unsafe extern "C" fn vr_destroy(r: *mut Handle) {
    if !r.is_null() {
        drop(Box::from_raw(r));
    }
}

/// `cam` points to 7 floats: eye x,y,z, target x,y,z, vertical field of view
/// in degrees. Clears the picture. Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn vr_set_view(r: *mut Handle, width: u32, height: u32, cam: *const f32) -> i32 {
    if r.is_null() || cam.is_null() {
        return -1;
    }
    let c = std::slice::from_raw_parts(cam, 7);
    (*r).engine.set_view(
        width as usize,
        height as usize,
        Camera {
            eye: math::v3(c[0], c[1], c[2]),
            target: math::v3(c[3], c[4], c[5]),
            fov: c[6],
        },
    );
    0
}

/// Board look: `mask` 0 green, 1 blue, 2 red, 3 black, 4 white, 5 yellow,
/// 6 purple; `gold` non-zero for gold pads, zero for silver. Clears the picture.
#[no_mangle]
pub unsafe extern "C" fn vr_set_style(r: *mut Handle, mask: i32, gold: i32) -> i32 {
    if r.is_null() {
        return -1;
    }
    (*r).engine.set_style(mask, gold != 0);
    0
}

/// Preview mode on (non-zero): fewer light bounces, so a moving view is
/// quick and clean. Takes effect at the next `vr_set_view`.
#[no_mangle]
pub unsafe extern "C" fn vr_set_preview(r: *mut Handle, on: i32) -> i32 {
    if r.is_null() {
        return -1;
    }
    (*r).engine.set_preview(on != 0);
    0
}

/// Adds `spp` samples per pixel and writes the picture (RGBA, 8 bits, top row
/// first) into `out`, which must hold width * height * 4 bytes. Returns the
/// samples per pixel so far, or 0 on error.
#[no_mangle]
pub unsafe extern "C" fn vr_pass(r: *mut Handle, spp: u32, out: *mut u8) -> u32 {
    if r.is_null() || out.is_null() {
        return 0;
    }
    let rr = &mut (*r).engine;
    let n = rr.width() * rr.height() * 4;
    let buf = std::slice::from_raw_parts_mut(out, n);
    catch_unwind(AssertUnwindSafe(|| rr.pass(spp.max(1), buf))).unwrap_or(0)
}

/// Scene centre and a good viewing distance: writes cx, cy, cz, radius.
#[no_mangle]
pub unsafe extern "C" fn vr_scene_info(r: *const Handle, out4: *mut f32) -> i32 {
    if r.is_null() || out4.is_null() {
        return -1;
    }
    let (c, rad) = (*r).engine.scene_info();
    let o = std::slice::from_raw_parts_mut(out4, 4);
    o[0] = c.x;
    o[1] = c.y;
    o[2] = c.z;
    o[3] = rad;
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCENE: &str = r#"{"w":20,"h":10,"holes":[[5,5,1.0]],
      "cu_top":{"caps":[[5,5,5,5,1.0]]},"open_top":{"caps":[[5,5,5,5,1.05]]},
      "parts":[{"ref":"R1","fp":"R_Axial","value":"1k","rot":0,"x":10,"y":5,
        "pads":[[4.92,5,0.9,1.8,1.8],[15.08,5,0.9,1.8,1.8]]}]}"#;

    #[test]
    fn renders_and_accumulates() {
        let mut r = Renderer::new(SCENE).unwrap();
        r.set_view(64, 40, Camera { eye: math::v3(10.0, -20.0, 25.0), target: math::v3(10.0, 5.0, 1.0), fov: 35.0 });
        let mut buf = vec![0u8; 64 * 40 * 4];
        assert_eq!(r.pass(2, &mut buf), 2);
        assert_eq!(r.pass(3, &mut buf), 5);
        assert!(buf.chunks(4).all(|p| p[3] == 255));
        assert!(buf.chunks(4).any(|p| p[0] > 20 || p[1] > 20 || p[2] > 20));
    }

    #[test]
    fn bad_scene_is_an_error() {
        assert!(Renderer::new("{not json").is_err());
        assert!(Renderer::new(r#"{"w":0,"h":0}"#).is_err());
    }

    #[test]
    fn c_interface_round_trip() {
        unsafe {
            let mut err = [0i8; 128];
            let r = vr_create(SCENE.as_ptr(), SCENE.len(), err.as_mut_ptr(), err.len());
            assert!(!r.is_null());
            let cam = [10.0f32, -20.0, 25.0, 10.0, 5.0, 1.0, 35.0];
            assert_eq!(vr_set_view(r, 32, 20, cam.as_ptr()), 0);
            assert_eq!(vr_set_style(r, 3, 1), 0);
            let out = vr_alloc(32 * 20 * 4);
            assert_eq!(vr_pass(r, 1, out), 1);
            vr_free(out, 32 * 20 * 4);
            let mut info = [0f32; 4];
            assert_eq!(vr_scene_info(r, info.as_mut_ptr()), 0);
            assert!(info[3] > 5.0);
            vr_destroy(r);

            let bad = b"{oops";
            let r2 = vr_create(bad.as_ptr(), bad.len(), err.as_mut_ptr(), err.len());
            assert!(r2.is_null());
            assert!(err[0] != 0);
        }
    }

    /// Runs only where a (possibly software) graphics adapter exists and
    /// VOLT_TEST_GPU=1 is set: the GPU picture must be close to the CPU one.
    #[test]
    fn gpu_matches_cpu() {
        if std::env::var("VOLT_TEST_GPU").map(|v| v != "1").unwrap_or(true) {
            return;
        }
        let cam = Camera { eye: math::v3(10.0, -20.0, 25.0), target: math::v3(10.0, 5.0, 1.0), fov: 35.0 };
        let mut cpu = Renderer::new(SCENE).unwrap();
        cpu.set_view(96, 60, cam);
        let mut a = vec![0u8; 96 * 60 * 4];
        cpu.pass(64, &mut a);
        let mut gpu = GpuRenderer::new(SCENE, true).expect("gpu");
        gpu.set_view(96, 60, cam);
        let mut b = vec![0u8; 96 * 60 * 4];
        assert_eq!(gpu.pass(64, &mut b), 64);
        let mean = |v: &[u8]| v.chunks(4).map(|p| p[0] as f32 + p[1] as f32 + p[2] as f32).sum::<f32>() / (v.len() / 4) as f32;
        let (ma, mb) = (mean(&a), mean(&b));
        assert!((ma - mb).abs() < ma * 0.08 + 4.0, "cpu {ma} gpu {mb}");
        // A second pass keeps accumulating and resizing works.
        assert_eq!(gpu.pass(3, &mut b), 67);
        gpu.set_view(64, 40, cam);
        let mut c = vec![0u8; 64 * 40 * 4];
        assert_eq!(gpu.pass(2, &mut c), 2);
    }
}
