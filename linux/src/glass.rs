//! Cristal líquido: el fondo se desenfoca una sola vez y cada panel recorta su trozo,
//! con un borde que lo amplía un poco, como una lente.

use std::path::Path;

use gtk4::gdk_pixbuf::{InterpType, Pixbuf};
use gtk4::prelude::*;
use gtk4::subclass::prelude::*;
use gtk4::{gdk, glib, graphene, gsk};

mod imp {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    pub struct Backdrop {
        pub sharp: RefCell<Option<gdk::Texture>>,
        pub soft: RefCell<Option<gdk::Texture>>,
        pub tint: Cell<f32>,
        /// Barra de arriba, barra lateral, panel y pestañas, en ese orden.
        pub parts: RefCell<Vec<gtk4::Widget>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Backdrop {
        const NAME: &'static str = "UranioBackdrop";
        type Type = super::Backdrop;
        type ParentType = gtk4::Widget;
    }

    impl ObjectImpl for Backdrop {
        fn dispose(&self) {
            for part in self.parts.borrow_mut().drain(..) {
                part.unparent();
            }
        }
    }

    impl WidgetImpl for Backdrop {
        fn measure(&self, orientation: gtk4::Orientation, _for_size: i32) -> (i32, i32, i32, i32) {
            match orientation {
                gtk4::Orientation::Horizontal => (760, 1200, -1, -1),
                _ => (520, 800, -1, -1),
            }
        }

        fn size_allocate(&self, width: i32, height: i32, _baseline: i32) {
            let parts = self.parts.borrow();
            let [top, side, panel, bottom] = parts.as_slice() else { return };
            let natural = |w: &gtk4::Widget, o, size| w.measure(o, size).1;
            let place = |w: &gtk4::Widget, x, y, wide, tall| {
                w.size_allocate(&gtk4::Allocation::new(x, y, wide, tall), -1);
            };

            let top_height = natural(top, gtk4::Orientation::Vertical, -1);
            place(top, 14, 12, width - 28, top_height);
            let below = 12 + top_height + 12;

            let side_width = natural(side, gtk4::Orientation::Horizontal, -1);
            let side_height = natural(side, gtk4::Orientation::Vertical, -1);
            place(side, 14, below + 20, side_width, side_height);

            let left = 14 + side_width + 14;
            panel.measure(gtk4::Orientation::Horizontal, -1);
            place(panel, left, below, width - left - 14, height - below - 14);

            let bottom_width = natural(bottom, gtk4::Orientation::Horizontal, -1);
            let bottom_height = natural(bottom, gtk4::Orientation::Vertical, -1);
            let center = left + (width - left - 14) / 2;
            place(bottom, center - bottom_width / 2, height - bottom_height - 28, bottom_width, bottom_height);
        }

        fn snapshot(&self, snapshot: &gtk4::Snapshot) {
            let widget = self.obj();
            let (width, height) = (widget.width() as f32, widget.height() as f32);
            let window = graphene::Rect::new(0.0, 0.0, width, height);
            match self.sharp.borrow().as_ref() {
                Some(texture) => {
                    snapshot.push_clip(&window);
                    snapshot.append_texture(texture, &cover(texture, width, height, 1.0));
                    snapshot.pop();
                }
                None => gradient(snapshot, &window),
            }
            for (index, part) in self.parts.borrow().iter().enumerate() {
                if let Some(bounds) = part.compute_bounds(&*widget) {
                    let radius = if index == 2 { 30.0 } else { bounds.height().min(bounds.width()) / 2.0 };
                    self.pane(snapshot, &bounds, radius.min(30.0), width, height);
                }
                widget.snapshot_child(part, snapshot);
            }
        }
    }

    impl Backdrop {
        fn pane(&self, snapshot: &gtk4::Snapshot, bounds: &graphene::Rect, radius: f32, width: f32, height: f32) {
            let shape = gsk::RoundedRect::from_rect(*bounds, radius);
            let shade = gdk::RGBA::new(0.08, 0.05, 0.02, 0.30);
            snapshot.append_outset_shadow(&shape, &shade, 0.0, 12.0, 0.0, 34.0);
            let white = |alpha: f32| gdk::RGBA::new(1.0, 1.0, 1.0, alpha);
            let tint = self.tint.get();

            let soft = self.soft.borrow();
            snapshot.push_rounded_clip(&shape);
            match soft.as_ref() {
                Some(texture) => {
                    // Borde: el fondo ampliado, como visto a través del canto del cristal.
                    snapshot.append_texture(texture, &cover(texture, width, height, 1.07));
                    snapshot.append_color(&white(tint * 0.82), bounds);
                    let inner = bounds.inset_r(5.0, 5.0);
                    snapshot.push_rounded_clip(&gsk::RoundedRect::from_rect(inner, (radius - 5.0).max(4.0)));
                    snapshot.append_texture(texture, &cover(texture, width, height, 1.0));
                    snapshot.append_color(&white(tint), bounds);
                    snapshot.pop();
                }
                None => snapshot.append_color(&white(tint), bounds),
            }
            snapshot.pop();

            // Brillo arriba, reflejo abajo y un filo claro alrededor.
            snapshot.append_inset_shadow(&shape, &white(0.90), 0.0, 1.5, 0.0, 1.0);
            snapshot.append_inset_shadow(&shape, &white(0.35), 0.0, -1.5, 0.0, 2.0);
            snapshot.append_border(&shape, &[1.0; 4], &[white(0.55); 4]);
        }
    }

    /// El fondo cubre la ventana sin deformarse.
    fn cover(texture: &gdk::Texture, width: f32, height: f32, zoom: f32) -> graphene::Rect {
        let (tw, th) = (texture.width() as f32, texture.height() as f32);
        let scale = (width / tw).max(height / th) * zoom;
        graphene::Rect::new((width - tw * scale) / 2.0, (height - th * scale) / 2.0, tw * scale, th * scale)
    }

    fn gradient(snapshot: &gtk4::Snapshot, window: &graphene::Rect) {
        let stops = [
            gsk::ColorStop::new(0.0, gdk::RGBA::new(0.55, 0.40, 0.27, 1.0)),
            gsk::ColorStop::new(0.55, gdk::RGBA::new(0.86, 0.73, 0.55, 1.0)),
            gsk::ColorStop::new(1.0, gdk::RGBA::new(0.33, 0.40, 0.58, 1.0)),
        ];
        let start = graphene::Point::new(0.0, 0.0);
        let end = graphene::Point::new(window.width(), window.height());
        snapshot.append_linear_gradient(window, &start, &end, &stops);
    }
}

glib::wrapper! {
    pub struct Backdrop(ObjectSubclass<imp::Backdrop>)
        @extends gtk4::Widget,
        @implements gtk4::Accessible, gtk4::Buildable, gtk4::ConstraintTarget;
}

impl Backdrop {
    pub fn new(top: &impl IsA<gtk4::Widget>, side: &impl IsA<gtk4::Widget>,
               panel: &impl IsA<gtk4::Widget>, bottom: &impl IsA<gtk4::Widget>) -> Self {
        let backdrop: Self = glib::Object::new();
        for part in [top.upcast_ref(), side.upcast_ref(), panel.upcast_ref(), bottom.upcast_ref()] {
            let part: &gtk4::Widget = part;
            part.set_parent(&backdrop);
            backdrop.imp().parts.borrow_mut().push(part.clone());
        }
        backdrop
    }

    /// `tint`: cuánto blanco lleva el cristal. `blur`: radio del desenfoque.
    pub fn set_look(&self, image: Option<&Path>, tint: f32, blur: usize) {
        let pixbuf = image.and_then(|path| Pixbuf::from_file_at_scale(path, 2200, 2200, true).ok());
        let soft = pixbuf.as_ref().and_then(|full| blurred(full, blur));
        // Sobre fondos oscuros hace falta más blanco para que el texto se lea.
        let lift = soft.as_ref().map_or(0.0, |(_, light)| (0.6 - light).max(0.0) * 0.45);
        self.imp().tint.set((tint + lift).min(0.92));
        self.imp().sharp.replace(pixbuf.as_ref().map(|p| texture(p, p.read_pixel_bytes())));
        self.imp().soft.replace(soft.map(|(texture, _)| texture));
        self.queue_draw();
    }
}

fn texture(pixbuf: &Pixbuf, pixels: glib::Bytes) -> gdk::Texture {
    let format = if pixbuf.has_alpha() { gdk::MemoryFormat::R8g8b8a8 } else { gdk::MemoryFormat::R8g8b8 };
    gdk::MemoryTexture::new(pixbuf.width(), pixbuf.height(), format, &pixels, pixbuf.rowstride() as usize).upcast()
}

/// Copia pequeña desenfocada (tres pasadas de caja ≈ gaussiana) y su luminosidad media.
fn blurred(full: &Pixbuf, radius: usize) -> Option<(gdk::Texture, f32)> {
    let width = 420.min(full.width());
    let height = (full.height() * width / full.width()).max(1);
    let small = full.scale_simple(width, height, InterpType::Bilinear)?;
    let (w, h) = (small.width() as usize, small.height() as usize);
    let (channels, stride) = (small.n_channels() as usize, small.rowstride() as usize);
    let mut pixels = small.read_pixel_bytes().to_vec();
    pixels.resize(stride * h, 0);
    for _ in 0..3 {
        for y in 0..h {
            box_line(&mut pixels, y * stride, channels, w, channels, radius);
        }
        for x in 0..w {
            box_line(&mut pixels, x * channels, stride, h, channels, radius);
        }
    }
    let mut light = 0.0;
    for y in 0..h {
        for x in 0..w {
            let p = &pixels[y * stride + x * channels..];
            light += 0.2126 * f32::from(p[0]) + 0.7152 * f32::from(p[1]) + 0.0722 * f32::from(p[2]);
        }
    }
    light /= 255.0 * (w * h) as f32;
    Some((texture(&small, glib::Bytes::from_owned(pixels)), light))
}

/// Media móvil sobre una fila o columna: `step` separa un píxel del siguiente.
fn box_line(pixels: &mut [u8], start: usize, step: usize, length: usize, channels: usize, radius: usize) {
    for channel in 0..channels {
        let line: Vec<u32> = (0..length).map(|i| u32::from(pixels[start + i * step + channel])).collect();
        let at = |i: isize| line[i.clamp(0, length as isize - 1) as usize];
        let r = radius as isize;
        let mut sum: u32 = (-r..=r).map(at).sum();
        for i in 0..length as isize {
            pixels[start + i as usize * step + channel] = (sum / (2 * radius as u32 + 1)) as u8;
            sum = sum + at(i + r + 1) - at(i - r);
        }
    }
}
