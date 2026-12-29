//! GPU renderer: the same path tracer as the CPU one, run as wgpu compute
//! shaders (Vulkan, Metal, DirectX 12 or OpenGL, whatever the machine has).

use std::time::Instant;

use crate::math::*;
use crate::render::{Camera, Engine};
use crate::scene::*;

const SHADER: &str = include_str!("trace.wgsl");

pub struct GpuRenderer {
    scene: Scene,
    style: Style,
    cam: Camera,
    w: usize,
    h: usize,
    samples: u32,
    name: String,

    device: wgpu::Device,
    queue: wgpu::Queue,
    trace_pipe: wgpu::ComputePipeline,
    resolve_pipe: wgpu::ComputePipeline,
    layout: wgpu::BindGroupLayout,
    params: wgpu::Buffer,
    scene_buf: wgpu::Buffer,
    tex_buf: wgpu::Buffer,
    // Offsets (in vec4 units) inside the scene buffer.
    node_off: u32,
    node_count: u32,
    mat_off: u32,
    hole_off: u32,
    prim_count: u32,
    layer_info: [[u32; 4]; 5],
    layer_ppm: [f32; 5],
    // Size dependent.
    acc: Option<wgpu::Buffer>,
    gb: Option<wgpu::Buffer>,
    out: Option<wgpu::Buffer>,
    stage: Option<wgpu::Buffer>,
    bind: Option<wgpu::BindGroup>,
    /// Samples per dispatch; adapts so one dispatch stays short.
    batch: u32,
    max_dim: usize,
}

fn bytes_of_f32(v: &[[f32; 4]]) -> Vec<u8> {
    let mut out = Vec::with_capacity(v.len() * 16);
    for q in v {
        for x in q {
            out.extend_from_slice(&x.to_le_bytes());
        }
    }
    out
}

impl GpuRenderer {
    /// `allow_software`: accept a CPU "GPU" (only useful for testing).
    pub fn new(json: &str, allow_software: bool) -> Result<GpuRenderer, String> {
        // Validate the scene text first so a bad scene gives a clear message.
        Scene::from_json(json)?;

        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor {
            backends: wgpu::Backends::all(),
            ..Default::default()
        });
        let mut adapters: Vec<wgpu::Adapter> = instance.enumerate_adapters(wgpu::Backends::all());
        adapters.retain(|a| allow_software || a.get_info().device_type != wgpu::DeviceType::Cpu);
        if adapters.is_empty() {
            return Err("no graphics card found".into());
        }
        // Prefer a real card, discrete first, then the better API.
        let score = |a: &wgpu::Adapter| {
            let i = a.get_info();
            let t = match i.device_type {
                wgpu::DeviceType::DiscreteGpu => 40,
                wgpu::DeviceType::IntegratedGpu => 30,
                wgpu::DeviceType::VirtualGpu => 20,
                wgpu::DeviceType::Other => 10,
                wgpu::DeviceType::Cpu => 0,
            };
            let b = match i.backend {
                wgpu::Backend::Vulkan | wgpu::Backend::Metal | wgpu::Backend::Dx12 => 5,
                _ => 0,
            };
            t + b
        };
        adapters.sort_by_key(|a| std::cmp::Reverse(score(a)));
        let mut last_err = String::from("no usable graphics adapter");
        for adapter in adapters {
            match Self::with_adapter(json, adapter) {
                Ok(r) => return Ok(r),
                Err(e) => last_err = e,
            }
        }
        Err(last_err)
    }

    fn with_adapter(json: &str, adapter: wgpu::Adapter) -> Result<GpuRenderer, String> {
        let scene = Scene::from_json(json)?;
        let info = adapter.get_info();
        let name = format!("GPU: {} ({:?})", info.name, info.backend);
        let limits = adapter.limits();
        if limits.max_storage_buffers_per_shader_stage < 5 {
            return Err("graphics card supports too few buffers".into());
        }
        let (device, queue) = pollster::block_on(adapter.request_device(
            &wgpu::DeviceDescriptor {
                label: Some("volt"),
                required_features: wgpu::Features::empty(),
                required_limits: limits.clone(),
                memory_hints: wgpu::MemoryHints::Performance,
            },
            None,
        ))
        .map_err(|e| format!("graphics device: {e}"))?;

        // Catch shader / validation problems as errors instead of aborts.
        device.push_error_scope(wgpu::ErrorFilter::Validation);
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("trace"),
            source: wgpu::ShaderSource::Wgsl(SHADER.into()),
        });

        // ---- scene data
        let (prims, nodes) = scene.bvh.export();
        let mut vecs: Vec<[f32; 4]> = Vec::new();
        let prim_off = 0u32;
        vecs.extend_from_slice(&prims);
        let prim_count = (prims.len() / 6) as u32;
        let node_off = vecs.len() as u32;
        vecs.extend_from_slice(&nodes);
        let node_count = (nodes.len() / 2) as u32;
        let mat_off = vecs.len() as u32;
        for m in &scene.mats {
            vecs.push([m.base.x, m.base.y, m.base.z, m.metallic]);
            vecs.push([m.emit.x, m.emit.y, m.emit.z, m.rough]);
        }
        // The outline goes first so its place and length are easy to find.
        for &(x, y) in &scene.outline {
            vecs.push([x, y, 0.0, 0.0]);
        }
        let hole_off = vecs.len() as u32;
        for &(x, y, r) in &scene.holes {
            vecs.push([x, y, r, 0.0]);
        }
        if vecs.is_empty() {
            vecs.push([0.0; 4]);
        }
        let _ = prim_off;

        // ---- layer pictures, 4 bytes per word
        let layers = [&scene.cu_top, &scene.cu_bot, &scene.open_top, &scene.open_bot, &scene.silk];
        let mut tex_bytes: Vec<u8> = Vec::new();
        let mut layer_info = [[0u32; 4]; 5];
        let mut layer_ppm = [1.0f32; 5];
        for (i, l) in layers.iter().enumerate() {
            while tex_bytes.len() % 4 != 0 {
                tex_bytes.push(0);
            }
            layer_info[i] = [tex_bytes.len() as u32, l.w as u32, l.h as u32, 0];
            layer_ppm[i] = l.ppm;
            tex_bytes.extend_from_slice(&l.data);
        }
        while tex_bytes.len() % 4 != 0 {
            tex_bytes.push(0);
        }
        if tex_bytes.len() as u64 > limits.max_storage_buffer_binding_size as u64
            || (vecs.len() * 16) as u64 > limits.max_storage_buffer_binding_size as u64
        {
            return Err("board is too big for this graphics card".into());
        }

        use wgpu::util::DeviceExt;
        let scene_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("scene"),
            contents: &bytes_of_f32(&vecs),
            usage: wgpu::BufferUsages::STORAGE,
        });
        let tex_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("layers"),
            contents: &tex_bytes,
            usage: wgpu::BufferUsages::STORAGE,
        });
        let params = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("params"),
            size: 320,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        let entry = |binding: u32, ty: wgpu::BufferBindingType| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::COMPUTE,
            ty: wgpu::BindingType::Buffer { ty, has_dynamic_offset: false, min_binding_size: None },
            count: None,
        };
        let ro = wgpu::BufferBindingType::Storage { read_only: true };
        let rw = wgpu::BufferBindingType::Storage { read_only: false };
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("volt layout"),
            entries: &[
                entry(0, wgpu::BufferBindingType::Uniform),
                entry(1, ro),
                entry(2, ro),
                entry(3, rw),
                entry(4, rw),
                entry(5, rw),
            ],
        });
        let pl = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("volt pl"),
            bind_group_layouts: &[&layout],
            push_constant_ranges: &[],
        });
        let mk = |entry: &str| {
            device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label: Some(entry),
                layout: Some(&pl),
                module: &module,
                entry_point: Some(entry),
                compilation_options: Default::default(),
                cache: None,
            })
        };
        let trace_pipe = mk("trace_main");
        let resolve_pipe = mk("resolve_main");
        if let Some(e) = pollster::block_on(device.pop_error_scope()) {
            return Err(format!("graphics shader: {e}"));
        }

        let c = scene.centre;
        let cam = Camera { eye: c + v3(0.0, -scene.radius * 2.2, scene.radius * 1.8), target: c, fov: 35.0 };
        let max_dim = ((limits.max_storage_buffer_binding_size as usize / 32).max(1) as f64).sqrt() as usize;
        Ok(GpuRenderer {
            scene,
            style: Style::new(0, true),
            cam,
            w: 0,
            h: 0,
            samples: 0,
            name,
            device,
            queue,
            trace_pipe,
            resolve_pipe,
            layout,
            params,
            scene_buf,
            tex_buf,
            node_off,
            node_count,
            mat_off,
            hole_off,
            prim_count,
            layer_info,
            layer_ppm,
            acc: None,
            gb: None,
            out: None,
            stage: None,
            bind: None,
            batch: 1,
            max_dim,
        })
    }

    fn make_size_buffers(&mut self) {
        let n = (self.w * self.h) as u64;
        let mk = |label: &str, size: u64, usage: wgpu::BufferUsages| {
            self.device.create_buffer(&wgpu::BufferDescriptor { label: Some(label), size, usage, mapped_at_creation: false })
        };
        let acc = mk("acc", n * 16, wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST);
        let gb = mk("gbuf", n * 32, wgpu::BufferUsages::STORAGE);
        let out = mk("out", n * 4, wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC);
        let stage = mk("stage", n * 4, wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST);
        let bind = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("volt bind"),
            layout: &self.layout,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: self.params.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: self.scene_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 2, resource: self.tex_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 3, resource: acc.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 4, resource: gb.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 5, resource: out.as_entire_binding() },
            ],
        });
        self.acc = Some(acc);
        self.gb = Some(gb);
        self.out = Some(out);
        self.stage = Some(stage);
        self.bind = Some(bind);
    }

    fn clear_acc(&mut self) {
        if let Some(acc) = &self.acc {
            let mut enc = self.device.create_command_encoder(&Default::default());
            enc.clear_buffer(acc, 0, None);
            self.queue.submit([enc.finish()]);
        }
        self.samples = 0;
    }

    /// Fills the parameter block for a dispatch.
    fn write_params(&self, first: u32, count: u32, total: u32) {
        let cam = self.cam;
        let fwd = (cam.target - cam.eye).norm();
        let up_hint = if fwd.z.abs() > 0.999 { v3(0.0, 1.0, 0.0) } else { v3(0.0, 0.0, 1.0) };
        let right = fwd.cross(up_hint).norm();
        let up = right.cross(fwd).norm();
        let half_h = (cam.fov.to_radians() * 0.5).tan();
        let half_w = half_h * self.w as f32 / self.h as f32;
        let right = right * half_w;
        let up = up * half_h;

        let mut words: Vec<u32> = Vec::with_capacity(80);
        let mut f4 = |a: f32, b: f32, c: f32, d: f32| {
            words.extend_from_slice(&[a.to_bits(), b.to_bits(), c.to_bits(), d.to_bits()]);
        };
        f4(self.scene.w, self.scene.h, self.scene.t, self.scene.ground_z);
        f4(cam.eye.x, cam.eye.y, cam.eye.z, 0.0);
        f4(fwd.x, fwd.y, fwd.z, 0.0);
        f4(right.x, right.y, right.z, 0.0);
        f4(up.x, up.y, up.z, 0.0);
        f4(self.style.mask.x, self.style.mask.y, self.style.mask.z, if self.style.gold { 1.0 } else { 0.0 });
        words.extend_from_slice(&[self.w as u32, self.h as u32, first, count]);
        words.extend_from_slice(&[self.node_off, self.node_count, self.mat_off, self.hole_off]);
        words.extend_from_slice(&[self.scene.holes.len() as u32, self.style.ground as u32, total, self.prim_count]);
        let n = self.scene.outline.len() as u32;
        words.extend_from_slice(&[0, self.style.depth, self.hole_off - n, n]);
        for l in &self.layer_info {
            words.extend_from_slice(l);
        }
        for p in &self.layer_ppm {
            words.extend_from_slice(&[p.to_bits(), 0, 0, 0]);
        }
        let mut bytes = Vec::with_capacity(words.len() * 4);
        for w in &words {
            bytes.extend_from_slice(&w.to_le_bytes());
        }
        self.queue.write_buffer(&self.params, 0, &bytes);
    }
}

impl Engine for GpuRenderer {
    fn width(&self) -> usize {
        self.w
    }
    fn height(&self) -> usize {
        self.h
    }
    fn scene_info(&self) -> (V3, f32) {
        (self.scene.centre, self.scene.radius)
    }
    fn name(&self) -> String {
        self.name.clone()
    }

    fn set_view(&mut self, w: usize, h: usize, cam: Camera) {
        let w = w.clamp(16, self.max_dim.min(4096));
        let h = h.clamp(16, self.max_dim.min(4096));
        let resized = w != self.w || h != self.h;
        self.w = w;
        self.h = h;
        self.cam = cam;
        self.style.ground = false; // plain black background
        if resized || self.acc.is_none() {
            self.make_size_buffers();
        }
        self.clear_acc();
    }

    fn set_preview(&mut self, on: bool) {
        self.style.depth = if on { 0 } else { 6 };
    }

    fn set_style(&mut self, mask: i32, gold: bool) {
        let (ground, depth) = (self.style.ground, self.style.depth);
        self.style = Style::new(mask, gold);
        self.style.ground = ground;
        self.style.depth = depth;
        self.clear_acc();
    }

    fn pass(&mut self, spp: u32, out: &mut [u8]) -> u32 {
        let (w, h) = (self.w, self.h);
        if w == 0 || h == 0 || out.len() < w * h * 4 || self.bind.is_none() {
            return 0;
        }
        let gx = (w as u32 + 7) / 8;
        let gy = (h as u32 + 7) / 8;
        let mut done = 0u32;
        while done < spp {
            let n = self.batch.min(spp - done).max(1);
            let t0 = Instant::now();
            self.write_params(self.samples, n, self.samples + n);
            let mut enc = self.device.create_command_encoder(&Default::default());
            {
                let mut cp = enc.begin_compute_pass(&Default::default());
                cp.set_pipeline(&self.trace_pipe);
                cp.set_bind_group(0, self.bind.as_ref(), &[]);
                cp.dispatch_workgroups(gx, gy, 1);
            }
            self.queue.submit([enc.finish()]);
            self.device.poll(wgpu::Maintain::Wait);
            self.samples += n;
            done += n;
            // Keep each dispatch short so the desktop stays responsive.
            let ms = t0.elapsed().as_secs_f32() * 1000.0;
            if ms < 25.0 {
                self.batch = (self.batch * 2).min(64);
            } else if ms > 120.0 {
                self.batch = (self.batch / 2).max(1);
            }
        }

        // Average, filter, tone map and copy back.
        self.write_params(self.samples, 0, self.samples);
        let mut enc = self.device.create_command_encoder(&Default::default());
        {
            let mut cp = enc.begin_compute_pass(&Default::default());
            cp.set_pipeline(&self.resolve_pipe);
            cp.set_bind_group(0, self.bind.as_ref(), &[]);
            cp.dispatch_workgroups(gx, gy, 1);
        }
        let size = (w * h * 4) as u64;
        enc.copy_buffer_to_buffer(self.out.as_ref().unwrap(), 0, self.stage.as_ref().unwrap(), 0, size);
        self.queue.submit([enc.finish()]);

        let stage = self.stage.as_ref().unwrap();
        let slice = stage.slice(..);
        let (tx, rx) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |r| {
            let _ = tx.send(r);
        });
        self.device.poll(wgpu::Maintain::Wait);
        match rx.recv() {
            Ok(Ok(())) => {}
            _ => return 0,
        }
        {
            let data = slice.get_mapped_range();
            out[..w * h * 4].copy_from_slice(&data[..w * h * 4]);
        }
        stage.unmap();
        self.samples
    }
}
