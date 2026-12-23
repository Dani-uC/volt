//! Renders a scene file to a PNG, for checking the renderer without Flutter.
//!   cargo run --release --example render -- scene.json out.png 960 600 64 20 35 140 [mask] [gold]
//! Arguments: scene out width height samples yaw pitch distance [mask 0-6] [gold 0/1]
use std::time::Instant;
use volt_render::math::*;
use volt_render::{make_engine, Camera};

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 3 {
        eprintln!("usage: render scene.json out.png [w h spp yaw pitch dist mask gold]");
        std::process::exit(2);
    }
    let num = |i: usize, d: f32| a.get(i).and_then(|s| s.parse::<f32>().ok()).unwrap_or(d);
    let (w, h) = (num(3, 960.0) as usize, num(4, 600.0) as usize);
    let spp = num(5, 32.0) as u32;
    let (yaw, pitch, dist) = (num(6, 20.0).to_radians(), num(7, 35.0).to_radians(), num(8, 120.0));
    let mask = num(9, 0.0) as i32;
    let gold = num(10, 1.0) != 0.0;

    let json = std::fs::read_to_string(&a[1]).expect("read scene");
    let mode = std::env::var("VOLT_MODE").ok().and_then(|v| v.parse().ok()).unwrap_or(1);
    let mut r = make_engine(&json, mode).expect("scene");
    println!("backend: {}", r.name());
    let (c, _) = r.scene_info();
    let eye = c + v3(yaw.sin() * pitch.cos(), -yaw.cos() * pitch.cos(), pitch.sin()) * dist;
    r.set_style(mask, gold);
    if std::env::var("VOLT_PREVIEW").is_ok() { r.set_preview(true); }
    r.set_view(w, h, Camera { eye, target: c, fov: 35.0 });
    let mut buf = vec![0u8; w * h * 4];
    let t0 = Instant::now();
    let mut done = 0;
    while done < spp {
        let step = (spp - done).min(8);
        done = r.pass(step, &mut buf);
    }
    println!("{} spp in {:.1}s", done, t0.elapsed().as_secs_f32());

    let file = std::fs::File::create(&a[2]).unwrap();
    let mut enc = png::Encoder::new(std::io::BufWriter::new(file), w as u32, h as u32);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(&buf).unwrap();
}
